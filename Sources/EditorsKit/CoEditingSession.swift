// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// Co-editing through a Document Server (editors-android's `startCoEditing` and
/// `CoEditingConnection`): sdkjs' co-authoring client in the engine talks through a
/// `SocketIOClient`. The server's events go to the engine in their order (`coReceive`, the
/// converted document downloaded first), sdkjs' timers run every `tickInterval` (`coTick`), and
/// what sdkjs sends goes out after each of these commands (`coTakeOutbox`). The Document Server
/// saves the document into the integration: the editor saves nothing.
///
/// Engine commands run through `engine`, which runs a block on the engine's thread, and their
/// states come to `onState` there; `reloaded` says the engine started again on the server's
/// version of the document (pages, translations and languages are to be read and set again).
/// The session's connection, participants and others' cursors are in `EditorState.coEditing`.
public final class CoEditingSession: @unchecked Sendable {

    public static let tickInterval: Duration = .milliseconds(100)
    static let tickBudgetMs = 20
    static let flushTimeout: Duration = .seconds(5)

    private let config: String
    let socketURL: URL
    private let session: EditorSession
    private let engine: (@escaping () -> Void) -> Void
    private let directory: URL
    private let urlSession: URLSession
    private let onState: (_ state: EditorState, _ reloaded: Bool) -> Void
    private let events: AsyncStream<(name: String, args: String)>
    private let eventsInput: AsyncStream<(name: String, args: String)>.Continuation
    private var tasks: [Task<Void, Never>] = []

    // On the engine's thread
    private(set) var socket: SocketIOClient?
    private var auth: [String: String] = [:]
    private var reconnection = SocketIOClient.Reconnection()
    private var imagesDirectory: URL?

    private let lock = NSLock()
    private var closed = false
    private var tickQueued = false

    /// `config`: the integration's editor configuration (JSON with documentServerUrl, document,
    /// editorConfig, token), nil without a server or document key. `directory`: where the
    /// documents the server converted are downloaded.
    public init?(
        config: String, session: EditorSession, engine: @escaping (@escaping () -> Void) -> Void,
        directory: URL, urlSession: URLSession = .shared, onState: @escaping (_ state: EditorState, _ reloaded: Bool) -> Void
    ) {
        guard let json = try? JSONSerialization.jsonObject(with: Data(config.utf8)) as? [String: Any],
              let server = json["documentServerUrl"] as? String, !server.isEmpty,
              let key = (json["document"] as? [String: Any])?["key"] as? String, !key.isEmpty,
              let socketURL = URL(string: server.replacingOccurrences(of: "/+$", with: "", options: .regularExpression) + "/doc/\(Self.encode(key))/c/")
        else { return nil }
        self.config = config
        self.socketURL = socketURL
        self.session = session
        self.engine = engine
        self.directory = directory
        self.urlSession = urlSession
        self.onState = onState
        (events, eventsInput) = AsyncStream.makeStream()
    }

    /// Joins the session (`coOpen`) and starts the timer.
    public func start() {
        tasks = [Task { await receiveEvents() }, Task { await tick() }]
        engine { [self] in
            imagesDirectory = URL(fileURLWithPath: session.imagesDirectory())
            run { try $0.coOpen(self.config) }
        }
    }

    /// Sends the changes not sent yet and waits for the server's answer (at most 5 s), then closes.
    public func leave() async {
        let end = ContinuousClock.now + Self.flushTimeout
        while ContinuousClock.now < end, await flush() {
            try? await Task.sleep(for: Self.tickInterval)
        }
        close()
    }

    /// Ends the connection for good (the editor closes).
    public func close() {
        guard lock.withLock({ () -> Bool in defer { closed = true }; return !closed }) else { return }
        eventsInput.finish()
        tasks.forEach { $0.cancel() }
        engine { [self] in
            socket?.disconnect()
            socket = nil
        }
    }

    /// Carries out what sdkjs sent; on the engine's thread. The session does after its own
    /// commands; the editor may after its commands too, else their messages wait for the next tick.
    public func sendOutbox() {
        let outbox = session.coTakeOutbox()
        guard outbox != "[]", !isClosed,
              let messages = try? JSONSerialization.jsonObject(with: Data(outbox.utf8)) as? [[String: Any]]
        else { return }
        for message in messages {
            switch message["type"] as? String {
            case "connect": if socket == nil { connect(message["options"] as? [String: Any] ?? [:]) }
            case "emit": socket?.emit(message["name"] as? String ?? "", Self.json(message["data"]))
            case "disconnect": socket?.disconnect(); socket = nil
            case "auth": setAuth(message["auth"])
            case "reconnection": setReconnection(message["name"] as? String, message["value"] as? Double)
            case "fetch": fetch(message["url"] as? String ?? "", name: message["name"] as? String ?? "")
            default: break
            }
        }
    }

    private var isClosed: Bool { lock.withLock { closed } }

    // A command on the engine's thread, then what sdkjs sends goes out
    private func run(_ command: (EditorSession) throws -> EditorState) {
        guard !isClosed else { return }
        let state = try? command(session)
        sendOutbox()
        let reloaded = session.coTakeReloaded()
        if let state { onState(state, reloaded) }
    }

    // MARK: - Socket

    // sdkjs' socket.io options: the tokens to authenticate with and the query
    private func connect(_ options: [String: Any]) {
        setAuth(options["auth"])
        var components = URLComponents(url: socketURL, resolvingAgainstBaseURL: false)!
        let query = (options["query"] as? [String: Any] ?? [:]).sorted { $0.key < $1.key }
        if !query.isEmpty {
            components.percentEncodedQueryItems = query.map { URLQueryItem(name: Self.encode($0.key), value: Self.encode("\($0.value)")) }
        }
        let socket = SocketIOClient(url: components.url!, session: urlSession) { [weak self] name, args in
            self?.eventsInput.yield((name, args))
        }
        socket.setAuth(auth)
        socket.setReconnection(reconnection)
        self.socket = socket
        socket.connect()
    }

    // sdkjs' tokens; the socket sends them again when it reconnects
    private func setAuth(_ value: Any?) {
        let json = value as? [String: Any] ?? [:]
        auth = [:]
        for key in ["token", "session"] {
            if let token = json[key] as? String, !token.isEmpty, token != "null" { auth[key] = token }
        }
        socket?.setAuth(auth)
    }

    // sdkjs' reconnection settings, delays in milliseconds
    private func setReconnection(_ name: String?, _ value: Double?) {
        guard let value else { return }
        switch name {
        case "attempts": reconnection.attempts = Int(value)
        case "delay": reconnection.delay = value / 1000
        case "delayMax": reconnection.delayMax = value / 1000
        default: return
        }
        socket?.setReconnection(reconnection)
    }

    // The server's events in their order; a message that opens the document waits for its download
    private func receiveEvents() async {
        var downloads = 0
        for await event in events {
            var file: (url: String, path: String)?
            if event.name == "message", let url = Self.documentURL(event.args) {
                downloads += 1
                let path = directory.appendingPathComponent("Editor-\(downloads).bin")
                if await download(url, to: path) { file = (url, path.path) }
            }
            engine { [self] in
                if let file { session.coSetFile(url: file.url, path: file.path) }
                run { try $0.coReceive(event.name, args: event.args) }
            }
        }
    }

    // sdkjs' timers; a tick waits while the one before hasn't run yet
    private func tick() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: Self.tickInterval)
            let queue = lock.withLock { () -> Bool in
                guard !closed, !tickQueued else { return false }
                tickQueued = true
                return true
            }
            guard queue else { continue }
            engine { [self] in
                lock.withLock { tickQueued = false }
                run { try $0.coTick(Self.tickBudgetMs) }
            }
        }
    }

    private func flush() async -> Bool {
        await withCheckedContinuation { continuation in
            engine { [self] in
                guard !isClosed else { return continuation.resume(returning: false) }
                let pending = session.coFlush()
                sendOutbox()
                continuation.resume(returning: pending)
            }
        }
    }

    // MARK: - Downloads

    /// The document as the server converted it (documentOpen; PDFs: the file itself), from a
    /// message event's arguments.
    static func documentURL(_ args: String) -> String? {
        guard args.contains("\"documentOpen\""),
              let message = (try? JSONSerialization.jsonObject(with: Data(args.utf8)) as? [Any])?.first as? [String: Any],
              message["type"] as? String == "documentOpen",
              let urls = (message["data"] as? [String: Any])?["data"] as? [String: Any]
        else { return nil }
        return ["Editor.bin", "origin.pdf"].lazy.compactMap { urls[$0] as? String }.first { !$0.isEmpty }
    }

    // A picture of the document; one the engine has (from the copy it opened, or uploaded) stays
    private func fetch(_ url: String, name: String) {
        guard let imagesDirectory, !url.isEmpty, !name.isEmpty, !name.contains("/"), !name.contains("..") else { return }
        let file = imagesDirectory.appendingPathComponent(name)
        guard !FileManager.default.fileExists(atPath: file.path) else { return }
        Task {
            guard await download(url, to: file) else { return }
            engine { [self] in run { try $0.coImageLoaded(name) } }
        }
    }

    private func download(_ url: String, to file: URL) async -> Bool {
        guard let source = URL(string: url) else { return false }
        do {
            let (downloaded, response) = try await urlSession.download(from: source)
            if let response = response as? HTTPURLResponse, response.statusCode != 200 {
                throw URLError(.badServerResponse)
            }
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: file)
            try FileManager.default.moveItem(at: downloaded, to: file)
            return true
        } catch {
            // The engine reports the document it misses (asc_onError); a picture stays empty
            return false
        }
    }

    // MARK: - JSON

    private static func json(_ value: Any?) -> String {
        guard let value, let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed]) else { return "null" }
        return String(decoding: data, as: UTF8.self)
    }

    private static func encode(_ string: String) -> String {
        string.addingPercentEncoding(withAllowedCharacters: unreserved) ?? string
    }

    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
}
