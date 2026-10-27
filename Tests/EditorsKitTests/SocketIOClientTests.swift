// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

import XCTest
@testable import EditorsKit

final class SocketIOClientTests: XCTestCase {

    func testEventPacketsKeepTheServersArguments() {
        XCTAssertEqual(SocketIOClient.event(#"["message",{"type":"auth","n":1.50}]"#)?.name, "message")
        XCTAssertEqual(SocketIOClient.event(#"["message",{"type":"auth","n":1.50}]"#)?.args, #"[{"type":"auth","n":1.50}]"#)
        XCTAssertEqual(SocketIOClient.event(#"["ping"]"#)?.args, "[]")
        XCTAssertEqual(SocketIOClient.event(#"["a\"b]",1,"x"]"#)?.name, #"a"b]"#)
        XCTAssertEqual(SocketIOClient.event(#"["a\"b]",1,"x"]"#)?.args, #"[1,"x"]"#)
        XCTAssertNil(SocketIOClient.event(#"{"type":"auth"}"#))
        XCTAssertNil(SocketIOClient.event(#"["unterminated"#))
    }

    func testURLAsksForTheWebsocketTransport() {
        let url = SocketIOClient.websocketURL(URL(string: "https://server/ds/doc/key/c/?shardkey=a%2Bb")!)
        XCTAssertEqual(url.absoluteString, "wss://server/ds/doc/key/c/?shardkey=a%2Bb&EIO=4&transport=websocket")
        XCTAssertEqual(SocketIOClient.websocketURL(URL(string: "http://server/c/")!).absoluteString, "ws://server/c/?EIO=4&transport=websocket")
    }

    func testHandshakePingEventsAndReconnecting() async throws {
        let server = try await FakeSocketIOServer()
        defer { server.stop() }
        let events = Recorder<String>()
        let client = SocketIOClient(url: server.url) { name, args in events.append("\(name) \(args)") }
        var reconnection = SocketIOClient.Reconnection()
        reconnection.delay = 0.01
        client.setReconnection(reconnection)
        client.setAuth(["token": "jwt"])
        // Sent before connecting: goes out once connected
        client.emit("message", #"{"type":"auth"}"#)
        client.connect()

        let auth = await server.received.wait { $0.map(\.packet) == [#"40{"token":"jwt"}"#, #"42["message",{"type":"auth"}]"#] }
        XCTAssertTrue(auth, "\(server.received.all)")
        await events.wait { $0 == ["connect []"] }
        XCTAssertEqual(events.all, ["connect []"])

        server.send("2", on: 1)
        let pong = await server.received.wait { $0.last?.packet == "3" }
        XCTAssertTrue(pong)

        server.send(#"42["message",{"type":"cursor","messages":[]}]"#, on: 1)
        await events.wait { $0.count == 2 }
        XCTAssertEqual(events.all.last, #"message [{"type":"cursor","messages":[]}]"#)

        // The connection drops: the client connects again, with the tokens it has then
        client.setAuth(["token": "jwt", "session": "s"])
        server.drop(1)
        let again = await server.received.wait { $0.contains { $0.connection == 2 && $0.packet == #"40{"session":"s","token":"jwt"}"# } }
        XCTAssertTrue(again, "\(server.received.all)")
        await events.wait { $0.count == 4 }
        XCTAssertEqual(Array(events.all.dropFirst(2)), [#"disconnect ["transport close"]"#, "connect []"])

        client.disconnect()
        let left = await server.received.wait { $0.last?.packet == "41" }
        XCTAssertTrue(left)
    }

    func testRefusedConnectionIsNotRetried() async throws {
        let server = try await FakeSocketIOServer()
        defer { server.stop() }
        server.connectReply = #"44{"message":"auth","data":{"code":4001,"description":"expired"}}"#
        let events = Recorder<String>()
        let client = SocketIOClient(url: server.url) { name, args in events.append("\(name) \(args)") }
        client.connect()
        await events.wait { !$0.isEmpty }
        XCTAssertEqual(events.all, [#"connect_error [{"message":"auth","data":{"code":4001,"description":"expired"}}]"#])
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertEqual(server.connections.count, 1)
    }

    func testGivesUpAfterTheAttempts() async throws {
        let server = try await FakeSocketIOServer()
        let url = server.url
        server.stop()
        try await Task.sleep(for: .milliseconds(50))
        let events = Recorder<String>()
        let client = SocketIOClient(url: url) { name, _ in events.append(name) }
        var reconnection = SocketIOClient.Reconnection()
        reconnection.attempts = 2
        reconnection.delay = 0.01
        client.setReconnection(reconnection)
        client.connect()
        await events.wait { $0.last == "reconnect_failed" }
        XCTAssertEqual(events.all, ["connect_error", "connect_error", "connect_error", "reconnect_failed"])
    }
}
