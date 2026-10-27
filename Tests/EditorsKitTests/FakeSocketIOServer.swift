// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Network

/// Things that arrive on other threads, for tests to wait for.
final class Recorder<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [T] = []

    var all: [T] { lock.withLock { items } }

    func append(_ item: T) { lock.withLock { items.append(item) } }

    /// Waits until `condition` holds for the items, at most 5 s.
    @discardableResult
    func wait(_ condition: ([T]) -> Bool) async -> Bool {
        for _ in 0..<500 {
            if condition(all) { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }
}

/// A socket.io server on localhost as far as the Document Server's is used: the Engine.IO
/// handshake, then `connectReply` to the socket.io connect packet. Received packets are recorded
/// with the number of the connection they came on.
final class FakeSocketIOServer: @unchecked Sendable {
    let received = Recorder<(connection: Int, packet: String)>()
    var connectReply = #"40{"sid":"socket"}"#
    private(set) var connections: [NWConnection] = []
    private let listener: NWListener
    private let queue = DispatchQueue(label: "FakeSocketIOServer")

    init() async throws {
        let parameters = NWParameters.tcp
        parameters.defaultProtocolStack.applicationProtocols.insert(NWProtocolWebSocket.Options(), at: 0)
        listener = try NWListener(using: parameters, on: .any)
        listener.newConnectionHandler = { [unowned self] connection in
            connections.append(connection)
            let number = connections.count
            connection.start(queue: queue)
            send(#"0{"sid":"engine","upgrades":[],"pingInterval":25000,"pingTimeout":20000,"maxPayload":1000000}"#, on: number)
            receive(connection, number)
        }
        let ready = Recorder<Void>()
        listener.stateUpdateHandler = { if case .ready = $0 { ready.append(()) } }
        listener.start(queue: queue)
        await ready.wait { !$0.isEmpty }
    }

    var url: URL { URL(string: "http://127.0.0.1:\(listener.port!.rawValue)/")! }

    /// Sends a packet on connection `number` (1, 2, ...).
    func send(_ packet: String, on number: Int) {
        queue.async { [self] in
            let context = NWConnection.ContentContext(identifier: "text", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)])
            connections[number - 1].send(content: Data(packet.utf8), contentContext: context, completion: .idempotent)
        }
    }

    /// Drops connection `number`, as a network failure would.
    func drop(_ number: Int) { queue.async { [self] in connections[number - 1].cancel() } }

    func stop() { queue.async { [self] in listener.cancel(); connections.forEach { $0.cancel() } } }

    private func receive(_ connection: NWConnection, _ number: Int) {
        connection.receiveMessage { [weak self] data, _, _, error in
            guard let self, error == nil, let data else { return }
            let packet = String(decoding: data, as: UTF8.self)
            received.append((number, packet))
            if packet.hasPrefix("40") { send(connectReply, on: number) }
            receive(connection, number)
        }
    }
}
