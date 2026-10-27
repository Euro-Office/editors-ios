// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

import XCTest
@testable import EditorsKit

final class CoEditingSessionTests: XCTestCase {

    private static let state = #"""
        {"selection": [], "drawings": [], "dirtyPages": {}, "layoutChanged": false, "layoutPending": false,
         "currentPage": -1, "modified": false, "interface": {}}
        """#

    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("CoEditingSessionTests-\(UUID().uuidString)")
    private let scripts = Recorder<String>()
    private let outboxes = Recorder<String>()
    private let engineQueue = DispatchQueue(label: "engine")
    private var taken = 0

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    // An engine that records the scripts and hands out the outboxes in turn
    private lazy var engine = EditorSession { [unowned self] script in
        scripts.append(script)
        switch script {
        case "eoEngine.getImagesDirectory()": return directory.appendingPathComponent("images").path
        case "eoEngine.coTakeOutbox()":
            let outboxes = outboxes.all
            guard taken < outboxes.count else { return "[]" }
            taken += 1
            return outboxes[taken - 1]
        case "String(eoEngine.coTakeReloaded())", "String(eoEngine.coFlush())": return "false"
        default: return script.hasSuffix("eoEngine.getState()") ? Self.state : ""
        }
    }

    private func config(_ server: URL) -> String {
        #"{"documentServerUrl":"\#(server.absoluteString)","document":{"key":"key 1","url":"x"},"editorConfig":{},"token":"t"}"#
    }

    func testConfigWithoutServerIsNoSession() {
        XCTAssertNil(CoEditingSession(config: #"{"document":{"key":"k"}}"#, session: engine, engine: { $0() }, directory: directory) { _, _ in })
        let session = CoEditingSession(config: #"{"documentServerUrl":"https://server/ds//","document":{"key":"k"}}"#, session: engine, engine: { $0() }, directory: directory) { _, _ in }
        XCTAssertEqual(session?.socketURL.absoluteString, "https://server/ds/doc/k/c/")
    }

    func testDocumentURLOfDocumentOpen() {
        XCTAssertEqual(CoEditingSession.documentURL(#"[{"type":"documentOpen","data":{"type":"open","status":"ok","data":{"Editor.bin":"https://server/Editor.bin","media/1.png":"u"}}}]"#), "https://server/Editor.bin")
        XCTAssertEqual(CoEditingSession.documentURL(#"[{"type":"documentOpen","data":{"data":{"origin.pdf":"https://server/origin.pdf"}}}]"#), "https://server/origin.pdf")
        XCTAssertNil(CoEditingSession.documentURL(#"[{"type":"auth","data":"documentOpen"}]"#))
    }

    func testPumpCarriesEventsOutboxAndTicks() async throws {
        let server = try await FakeSocketIOServer()
        defer { server.stop() }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let converted = directory.appendingPathComponent("converted.bin")
        try Data("converted".utf8).write(to: converted)
        let picture = directory.appendingPathComponent("picture.png")
        try Data("png".utf8).write(to: picture)

        // What sdkjs sends after coOpen: the socket, with its tokens and query, and its first message
        outboxes.append(#"""
            [{"type":"connect","options":{"auth":{"data":{},"token":"jwt","session":null},"query":{"shardkey":"a+b"}}},
             {"type":"reconnection","name":"delay","value":10},
             {"type":"emit","name":"message","data":{"type":"auth","token":"jwt"}}]
            """#)
        let states = Recorder<Bool>()
        let session = try XCTUnwrap(CoEditingSession(config: config(server.url), session: engine, engine: { [engineQueue] block in engineQueue.async { block() } }, directory: directory) { _, reloaded in
            states.append(reloaded)
        })
        session.start()

        // The data goes out as JSONSerialization writes it, its keys in any order
        let sent = await server.received.wait {
            $0.map(\.packet).first == #"40{"token":"jwt"}"# && $0.count == 2 && $0[1].packet.hasPrefix(#"42["message",{"#) && $0[1].packet.contains(#""type":"auth""#)
        }
        XCTAssertTrue(sent, "\(server.received.all)")
        XCTAssertEqual(engineQueue.sync { session.socket?.url.absoluteString }, "ws://127.0.0.1:\(server.url.port!)/doc/key%201/c/?shardkey=a%2Bb&EIO=4&transport=websocket")
        let connected = await scripts.wait { $0.contains(command(#"eoEngine.coReceive("connect", "[]")"#)) }
        XCTAssertTrue(connected)

        // The document the server converted is downloaded before the message that opens it
        let open = #"{"type":"documentOpen","data":{"data":{"Editor.bin":"\#(converted.absoluteString)"}}}"#
        server.send(#"42["message",\#(open)]"#, on: 1)
        let receive = command("eoEngine.coReceive(\"message\", \(JSON.quote("[\(open)]")))")
        let opened = await scripts.wait { $0.contains(receive) }
        XCTAssertTrue(opened)
        let downloaded = directory.appendingPathComponent("Editor-1.bin")
        let setFile = "eoEngine.coSetFile(\(JSON.quote(converted.absoluteString)), \(JSON.quote(downloaded.path)))"
        XCTAssertEqual(scripts.all.firstIndex(of: setFile).map { $0 + 1 }, scripts.all.firstIndex(of: receive))
        XCTAssertEqual(try String(contentsOf: downloaded, encoding: .utf8), "converted")

        // A picture of the document, then the engine draws it
        outboxes.append(#"[{"type":"fetch","url":"\#(picture.absoluteString)","name":"image1.png"}]"#)
        let loaded = await scripts.wait { $0.contains(command(#"eoEngine.coImageLoaded("image1.png")"#)) }
        XCTAssertTrue(loaded)
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("images/image1.png").path))

        let ticked = await scripts.wait { $0.filter { $0 == command("eoEngine.tick(20); eoEngine.coTick()") }.count >= 2 }
        XCTAssertTrue(ticked)
        XCTAssertTrue(states.all.count >= 4 && !states.all.contains(true))

        await session.leave()
        let left = await server.received.wait { $0.last?.packet == "41" }
        XCTAssertTrue(left)
        XCTAssertTrue(scripts.all.contains("String(eoEngine.coFlush())"))
        let count = scripts.all.count
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(scripts.all.count, count, "no ticks after leaving")
    }

    private func command(_ script: String) -> String {
        "try { \(script); } catch (e) { eoEngine.reportError(e); } eoEngine.getState()"
    }
}
