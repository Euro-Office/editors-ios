// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// A socket.io v4 client as far as the Document Server's co-editing socket needs it: the
/// websocket transport (Engine.IO v4), the default namespace, events without acks or binary
/// attachments. It reconnects as socket.io's manager does.
///
/// Events come to `onEvent` on the client's own queue, in order, with their arguments as a JSON
/// array: `connect`, `disconnect` [reason], `connect_error` [{message, data?}], `reconnect_failed`
/// and the server's events (`message` [data]).
public final class SocketIOClient: @unchecked Sendable {

    /// socket.io's reconnection settings (sdkjs sends its own, see `EditorSession.coTakeOutbox`).
    public struct Reconnection: Equatable {
        public var attempts = 15
        public var delay: TimeInterval = 0.5
        public var delayMax: TimeInterval = 10
        public var randomization = 0.5

        public init() {}

        /// socket.io's backoff before reconnection `attempt` (0, 1, ...).
        func backoff(attempt: Int) -> TimeInterval {
            let base = delay * pow(2, Double(min(attempt, 30)))
            return min(base * (1 + randomization * Double.random(in: -1...1)), delayMax)
        }
    }

    let url: URL
    private let session: URLSession
    private let onEvent: (_ name: String, _ args: String) -> Void
    private let queue = DispatchQueue(label: "SocketIOClient")

    // On `queue`
    private var auth: [String: String] = [:]
    private var reconnection = Reconnection()
    private var task: URLSessionWebSocketTask?
    private var generation = 0
    private var wantsConnection = false
    private var connected = false
    private var attempts = 0
    private var sendBuffer: [String] = []
    private var pingWait: TimeInterval = 45
    private var pingTimeout: DispatchWorkItem?
    private var reconnectTimer: DispatchWorkItem?

    /// `url`: the socket's http(s) URL with its path, e.g. `https://server/doc/<key>/c/`, and the query.
    public init(url: URL, session: URLSession = .shared, onEvent: @escaping (_ name: String, _ args: String) -> Void) {
        self.url = Self.websocketURL(url)
        self.session = session
        self.onEvent = onEvent
    }

    static func websocketURL(_ url: URL) -> URL {
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        components.scheme = components.scheme == "https" || components.scheme == "wss" ? "wss" : "ws"
        components.percentEncodedQueryItems = (components.percentEncodedQueryItems ?? []) + [URLQueryItem(name: "EIO", value: "4"), URLQueryItem(name: "transport", value: "websocket")]
        return components.url!
    }

    /// What the socket.io connect packet carries (sdkjs' `token` and `session`), sent at each (re)connection.
    public func setAuth(_ auth: [String: String]) { queue.async { self.auth = auth } }

    public func setReconnection(_ reconnection: Reconnection) { queue.async { self.reconnection = reconnection } }

    public func connect() {
        queue.async {
            guard !self.wantsConnection else { return }
            self.wantsConnection = true
            self.attempts = 0
            self.open()
        }
    }

    /// Sends an event; while not connected it waits, as in socket.io, and goes out on connecting.
    /// `data`: JSON.
    public func emit(_ name: String, _ data: String) {
        queue.async {
            let packet = "42[\(JSON.quote(name)),\(data)]"
            if self.connected { self.send(packet) } else { self.sendBuffer.append(packet) }
        }
    }

    public func disconnect() {
        queue.async {
            guard self.wantsConnection else { return }
            self.wantsConnection = false
            self.sendBuffer = []
            self.reconnectTimer?.cancel()
            if self.connected { self.send("41") }
            self.closeTransport(reason: "io client disconnect")
        }
    }

    // MARK: - Engine.IO

    private func open() {
        generation += 1
        let task = session.webSocketTask(with: url)
        self.task = task
        task.resume()
        receive(task, generation)
    }

    private func receive(_ task: URLSessionWebSocketTask, _ generation: Int) {
        task.receive { [weak self] result in
            guard let self else { return }
            self.queue.async {
                guard generation == self.generation else { return }
                switch result {
                case .success(.string(let text)):
                    self.handle(text)
                case .success:
                    // ponytail: binary frames (socket.io attachments) are dropped; the Document Server sends JSON
                    break
                case .failure(let error):
                    self.closeTransport(reason: self.connected ? "transport close" : error.localizedDescription)
                    return
                }
                if generation == self.generation { self.receive(task, generation) }
            }
        }
    }

    private func handle(_ packet: String) {
        switch packet.first {
        case "0":
            let handshake = (try? JSONSerialization.jsonObject(with: Data(packet.dropFirst().utf8))) as? [String: Any]
            pingWait = ((handshake?["pingInterval"] as? Double ?? 25000) + (handshake?["pingTimeout"] as? Double ?? 20000)) / 1000
            resetPingTimeout()
            send(auth.isEmpty ? "40" : "40" + JSON.string(auth))
        case "1":
            closeTransport(reason: "transport close")
        case "2":
            send("3")
            resetPingTimeout()
        case "4":
            handleSocketIO(packet.dropFirst())
        default:
            break
        }
    }

    // The server pings each pingInterval; without one for pingInterval + pingTimeout the connection is gone
    private func resetPingTimeout() {
        pingTimeout?.cancel()
        let timeout = DispatchWorkItem { [weak self] in self?.closeTransport(reason: "ping timeout") }
        pingTimeout = timeout
        queue.asyncAfter(deadline: .now() + pingWait, execute: timeout)
    }

    private func send(_ packet: String) {
        task?.send(.string(packet)) { _ in }
    }

    // The transport ended: by the client, the server or the network; socket.io's manager reconnects
    // unless the client or the server ended the session
    private func closeTransport(reason: String) {
        guard let task else { return }
        task.cancel(with: .normalClosure, reason: nil)
        self.task = nil
        generation += 1
        pingTimeout?.cancel()
        if connected {
            connected = false
            onEvent("disconnect", JSON.string([reason]))
        } else if reason != "io client disconnect" && reason != "io server disconnect" {
            onEvent("connect_error", JSON.string([["message": reason]]))
        }
        if wantsConnection { reconnect() }
    }

    private func reconnect() {
        guard attempts < reconnection.attempts else {
            wantsConnection = false
            onEvent("reconnect_failed", "[]")
            return
        }
        let timer = DispatchWorkItem { [weak self] in
            guard let self, self.wantsConnection else { return }
            self.open()
        }
        reconnectTimer = timer
        queue.asyncAfter(deadline: .now() + reconnection.backoff(attempt: attempts), execute: timer)
        attempts += 1
    }

    // MARK: - socket.io

    private func handleSocketIO(_ packet: Substring) {
        let type = packet.first
        // An ack id may follow the type; acks aren't used
        let payload = packet.dropFirst().drop { $0.isNumber }
        switch type {
        case "0":
            connected = true
            attempts = 0
            let buffered = sendBuffer
            sendBuffer = []
            buffered.forEach(send)
            onEvent("connect", "[]")
        case "1":
            wantsConnection = false
            closeTransport(reason: "io server disconnect")
        case "2":
            if let (name, args) = Self.event(payload) { onEvent(name, args) }
        case "4":
            // The server refused the connection (authorization): no reconnecting
            wantsConnection = false
            closeTransport(reason: "io server disconnect")
            onEvent("connect_error", "[\(payload.isEmpty ? "{}" : String(payload))]")
        default:
            break
        }
    }

    /// An event packet's payload, `["name",arg,...]`: its name and its arguments as a JSON array,
    /// as the server wrote them.
    static func event(_ payload: Substring) -> (name: String, args: String)? {
        guard payload.first == "[", payload.dropFirst().first == "\"" else { return nil }
        var escaped = false
        var end = payload.index(payload.startIndex, offsetBy: 2)
        while end < payload.endIndex {
            let character = payload[end]
            if escaped { escaped = false } else if character == "\\" { escaped = true } else if character == "\"" { break }
            end = payload.index(after: end)
        }
        guard end < payload.endIndex, let name = JSON.stringValue(String(payload[payload.index(after: payload.startIndex)...end])) else { return nil }
        let rest = payload[payload.index(after: end)...].drop { $0.isWhitespace }
        return (name, rest.first == "," ? "[" + rest.dropFirst() : "[]")
    }
}
