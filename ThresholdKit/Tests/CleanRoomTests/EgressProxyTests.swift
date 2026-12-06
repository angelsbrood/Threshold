import Darwin
import Foundation
import Synchronization
import Testing
@testable import CleanRoom

/// A TCP echo server on 127.0.0.1, standing in for a demo endpoint.
private final class EchoServer: Sendable {
    let port: UInt16
    private let listener: Int32
    private let stopped = Mutex(false)

    init() throws {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(descriptor, $0, size) } }
        guard bound == 0, listen(descriptor, 8) == 0 else { throw POSIXError(.EADDRNOTAVAIL) }
        var length = size
        _ = withUnsafeMutablePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(descriptor, $0, &length) } }
        listener = descriptor
        port = UInt16(bigEndian: address.sin_port)
        Thread.detachNewThread { [self] in serve() }
    }

    private func serve() {
        defer { close(listener) }
        while !stopped.withLock({ $0 }) {
            var waiting = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
            guard poll(&waiting, 1, 50) == 1 else { continue }
            let connection = accept(listener, nil, nil)
            guard connection >= 0 else { return }
            Thread.detachNewThread {
                defer { close(connection) }
                var buffer = [UInt8](repeating: 0, count: 1024)
                while true {
                    let got = read(connection, &buffer, buffer.count)
                    guard got > 0, write(connection, buffer, got) == got else { return }
                }
            }
        }
    }

    func stop() { stopped.withLock { $0 = true } }
}

/// The guest's end of one connection through the proxy.
private struct Guest {
    let descriptor: Int32
    /// The SOCKS reply's code: 0 when the proxy connected.
    private(set) var reply: UInt8 = 0xFF

    struct Failure: Error, CustomStringConvertible { let description: String }

    /// Opens a connection the way the guest's forwarder does, and asks for `host`.
    init(_ proxy: EgressProxy, to host: String, port: UInt16 = 80) throws {
        var pair: [Int32] = [0, 0]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0 else { throw Failure(description: "socketpair failed") }
        var on: Int32 = 1
        setsockopt(pair[1], SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        proxy.serve(pair[0])
        descriptor = pair[1]
        try send([5, 1, 0])
        guard try receive(2) == [5, 0] else { throw Failure(description: "no greeting") }
        try send([5, 1, 0, 3, UInt8(host.utf8.count)] + Array(host.utf8) + [UInt8(port >> 8), UInt8(port & 0xFF)])
        guard let answer = try receive(10) else { throw Failure(description: "no reply") }
        reply = answer[1]
    }

    func send(_ bytes: [UInt8]) throws {
        guard write(descriptor, bytes, bytes.count) == bytes.count else { throw Failure(description: "write failed: \(errno)") }
    }

    /// Exactly `count` bytes, or nil if the stream ends first. Throws after 2 s without a byte.
    func receive(_ count: Int) throws -> [UInt8]? {
        var bytes: [UInt8] = []
        while bytes.count < count {
            var waiting = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            guard poll(&waiting, 1, 2000) == 1 else { throw Failure(description: "nothing arrived in 2 s") }
            var buffer = [UInt8](repeating: 0, count: count - bytes.count)
            let got = read(descriptor, &buffer, buffer.count)
            if got <= 0 { return nil }
            bytes += buffer.prefix(got)
        }
        return bytes
    }

    /// Whether what's sent comes back.
    func echoes() throws -> Bool {
        try send(Array("ping".utf8))
        return try receive(4) == Array("ping".utf8)
    }

    func close() { Darwin.close(descriptor) }
}

@Suite("The egress proxy's narrowing")
struct EgressProxyTests {
    @Test("Narrowing cuts every open tunnel but the endpoint's, and refuses new ones elsewhere")
    func narrowingCutsTunnelsElsewhere() throws {
        let shop = try EchoServer()
        let collector = try EchoServer()
        defer { shop.stop(); collector.stop() }
        let proxy = EgressProxy(policy: EgressPolicy(demoEndpoints: ["shop.threshold.test": shop.port, "collector.threshold.test": collector.port]))

        let toShop = try Guest(proxy, to: "shop.threshold.test")
        let toCollector = try Guest(proxy, to: "collector.threshold.test")
        defer { toShop.close(); toCollector.close() }
        #expect(toShop.reply == 0 && toCollector.reply == 0)
        #expect(try toShop.echoes())
        #expect(try toCollector.echoes())

        let narrowing = proxy.narrow(to: "Shop.Threshold.Test.")
        #expect(narrowing.endpoint == "shop.threshold.test")
        #expect(narrowing.cut == ["collector.threshold.test"] && narrowing.kept == 1)
        #expect(proxy.narrowing == narrowing)

        // The tunnel elsewhere ends; the endpoint's carries on.
        #expect(try toCollector.receive(1) == nil)
        #expect(try toShop.echoes())

        let again = try Guest(proxy, to: "collector.threshold.test")
        defer { again.close() }
        #expect(again.reply == 2)
        #expect(proxy.entries.last?.outcome == .refused && proxy.entries.last?.text.contains("narrowed to shop.threshold.test") == true)
        let newToShop = try Guest(proxy, to: "shop.threshold.test")
        defer { newToShop.close() }
        #expect(newToShop.reply == 0)
        #expect(try newToShop.echoes())

        // The connection that was cut was logged before the narrowing, and only the first narrowing counts.
        let connected = proxy.entries.filter { $0.outcome == .connected && $0.host == "collector.threshold.test" }
        #expect(connected.count == 1 && connected[0].time <= narrowing.time)
        // Each connection records where it went, the demo endpoint's loopback port (item 8),
        // and a refusal records nowhere.
        #expect(connected[0].via == IPAddress(literal: "127.0.0.1") && connected[0].target == collector.port)
        #expect(proxy.entries.filter { $0.outcome == .refused }.allSatisfy { $0.via == nil && $0.target == nil })
        #expect(proxy.narrow(to: "collector.threshold.test") == narrowing)
    }

    @Test("A tunnel cut while it connects is refused, and one not yet asking is refused when it asks")
    func narrowingMidConnection() throws {
        func pair() -> (Int32, Int32) {
            var fds: [Int32] = [0, 0]
            socketpair(AF_UNIX, SOCK_STREAM, 0, &fds)
            return (fds[0], fds[1])
        }
        let table = TunnelTable()
        let (connecting, connectingPeer) = pair()
        let (waiting, waitingPeer) = pair()
        let (upstream, upstreamPeer) = pair()
        defer { [connectingPeer, waitingPeer, upstreamPeer].forEach { close($0) } }

        let first = table.open(connecting)
        #expect(table.admit(first, host: "collector.threshold.test") == nil)
        let second = table.open(waiting)
        let narrowing = table.narrow(to: "shop.threshold.test")
        // The first was asking for elsewhere; the second hadn't asked yet.
        #expect(narrowing.cut == ["collector.threshold.test"] && narrowing.kept == 0)

        var logged = false
        #expect(table.attach(first, upstream) { logged = true } == "the room's egress was narrowed to shop.threshold.test at the handoff")
        #expect(!logged)
        // The upstream connection was closed, so its peer reads the end. The read is bounded,
        // so an upstream left open fails the test rather than hanging it.
        var limit = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(upstreamPeer, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        var byte: UInt8 = 0
        #expect(read(upstreamPeer, &byte, 1) == 0)

        #expect(table.admit(second, host: "collector.threshold.test") == "the room's egress was narrowed to shop.threshold.test at the handoff")
        #expect(table.admit(second, host: "shop.threshold.test") == nil)
        table.close(first)
        table.close(second)
    }
}
