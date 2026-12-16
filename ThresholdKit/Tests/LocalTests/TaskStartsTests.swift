import Foundation
@testable import Local
import Network
import Synchronization
import Testing

/// The wire's forwarded requests start in turn, and a turn ends when the body is on the wire.
@Suite("The wire's starts in turn")
struct TaskStartsTests {
    /// A loopback HTTP server that answers each request only once `needed` have arrived, or after
    /// `failSafe`, noting which.
    final class HoldingServer: @unchecked Sendable {
        private(set) var port = 0
        private let listener: NWListener
        private let queue = DispatchQueue(label: "TaskStartsTests.HoldingServer")
        private let needed: Int
        private let failSafe: TimeInterval
        private var held: [NWConnection] = []
        private var arrived: [String] = []
        private var failSafeUsed = false

        private init(listener: NWListener, needed: Int, failSafe: TimeInterval) {
            self.listener = listener
            self.needed = needed
            self.failSafe = failSafe
        }

        static func start(needed: Int, failSafe: TimeInterval) async throws -> HoldingServer {
            let parameters = NWParameters.tcp
            parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
            let server = HoldingServer(listener: try NWListener(using: parameters), needed: needed, failSafe: failSafe)
            let ready = AsyncStream<Int?>.makeStream()
            server.listener.stateUpdateHandler = { [listener = server.listener] state in
                switch state {
                case .ready: ready.continuation.yield(listener.port.map { Int($0.rawValue) })
                case .failed, .cancelled: ready.continuation.yield(nil)
                default: break
                }
            }
            server.listener.newConnectionHandler = { [weak server] connection in server?.accept(connection) }
            server.listener.start(queue: server.queue)
            var iterator = ready.stream.makeAsyncIterator()
            guard let port = await iterator.next() ?? nil else { throw URLError(.cannotConnectToHost) }
            server.queue.sync { server.port = port }
            return server
        }

        /// The methods of the requests, as they arrived, and whether the fail-safe answered one.
        var seen: (arrived: [String], failSafeUsed: Bool) { queue.sync { (arrived, failSafeUsed) } }

        func stop() { listener.cancel() }

        private func accept(_ connection: NWConnection) {
            connection.start(queue: queue)
            read(connection, Data())
        }

        private func read(_ connection: NWConnection, _ so: Data) {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [self] data, _, done, error in
                var buffer = so
                if let data { buffer.append(data) }
                if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                    let head = String(decoding: buffer[..<end.lowerBound], as: UTF8.self)
                    let length = head.split(separator: "\r\n").first { $0.lowercased().hasPrefix("content-length:") }
                        .flatMap { Int($0.split(separator: ":")[1].trimmingCharacters(in: .whitespaces)) } ?? 0
                    if buffer.count - end.upperBound >= length {
                        arrive(connection, method: String(head.prefix { $0 != " " }))
                        return
                    }
                }
                if done || error != nil { connection.cancel(); return }
                read(connection, buffer)
            }
        }

        private func arrive(_ connection: NWConnection, method: String) {
            arrived.append(method)
            held.append(connection)
            if arrived.count >= needed {
                held.forEach(answer)
                held = []
            } else {
                queue.asyncAfter(deadline: .now() + failSafe) { [self] in
                    guard let index = held.firstIndex(where: { $0 === connection }) else { return }
                    held.remove(at: index)
                    failSafeUsed = true
                    answer(connection)
                }
            }
        }

        private func answer(_ connection: NWConnection) {
            let reply = "HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{}"
            connection.send(content: Data(reply.utf8), completion: .contentProcessed { _ in connection.cancel() })
        }
    }

    static func request(_ method: String, port: Int) -> URLRequest {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/v1/chat/completions")!)
        request.httpMethod = method
        if method == "POST" { request.httpBody = Data(#"{"model":"m","messages":[]}"#.utf8) }
        request.timeoutInterval = 20
        return request
    }

    @Test("A turn ends when the body is on the wire: a second request reaches the server while the first is still held")
    func aTurnEndsAtTheBody() async throws {
        let server = try await HoldingServer.start(needed: 2, failSafe: 10)
        defer { server.stop() }
        let session = URLSession(configuration: .ephemeral)
        async let first = TaskStarts.data(session, for: Self.request("POST", port: server.port))
        async let second = TaskStarts.data(session, for: Self.request("POST", port: server.port))
        let answers = try await [first, second]
        #expect(answers.allSatisfy { ($0.1 as? HTTPURLResponse)?.statusCode == 200 })
        // Both arrived before either was answered: the first's turn ended as its body went.
        #expect(server.seen.arrived == ["POST", "POST"] && !server.seen.failSafeUsed)
    }

    @Test("A request without a body holds its turn until it ends: the next starts only after its answer")
    func aBodilessTurnLastsToTheEnd() async throws {
        let server = try await HoldingServer.start(needed: 2, failSafe: 0.3)
        defer { server.stop() }
        let session = URLSession(configuration: .ephemeral)
        async let first = TaskStarts.data(session, for: Self.request("GET", port: server.port))
        try await Task.sleep(for: .milliseconds(50))
        async let second = TaskStarts.data(session, for: Self.request("POST", port: server.port))
        _ = try await [first, second]
        // The GET waited alone until the fail-safe answered it, and only then the POST went.
        #expect(server.seen.arrived == ["GET", "POST"] && server.seen.failSafeUsed)
    }

    @Test("Turns go first come, first served, one holder at a time")
    func turnsInOrder() async {
        let turns = Turns()
        let order = Mutex<[Int]>([])
        await turns.enter()
        await withTaskGroup(of: Void.self) { group in
            for index in 1...3 {
                group.addTask {
                    await turns.enter()
                    order.withLock { $0.append(index) }
                    turns.leave()
                }
                // Each waiter is queued before the next is added.
                try? await Task.sleep(for: .milliseconds(20))
            }
            order.withLock { #expect($0.isEmpty) }
            turns.leave()
        }
        #expect(order.withLock { $0 } == [1, 2, 3])
    }
}
