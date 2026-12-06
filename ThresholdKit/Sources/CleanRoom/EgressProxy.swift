// The room's only way out (THRESHOLD.md, section 3: the narrow door).
//
// The VM has no network device. Chromium speaks SOCKS5 to a forwarder on the
// guest's loopback, which carries each connection across the virtio socket to
// here. This end resolves the name on the Mac, checks the policy, and dials out
// through the Mac's own connection, so a VPN on the Mac applies.

import Darwin
import Foundation
import Synchronization

/// Where the room may go.
public struct EgressPolicy: Sendable {
    /// Names that reach a port on the Mac's loopback instead of the internet: the demo endpoint.
    public var demoEndpoints: [String: UInt16]
    /// Ports the room may reach on the internet.
    public var ports: Set<UInt16>
    /// The only names the room may reach, or nil for any public host. An image build allows only Debian's archive.
    public var allowedHosts: Set<String>?

    public init(demoEndpoints: [String: UInt16] = [:], ports: Set<UInt16> = [80, 443], allowedHosts: Set<String>? = nil) {
        self.demoEndpoints = demoEndpoints
        self.ports = ports
        self.allowedHosts = allowedHosts
    }

    public enum Decision: Sendable, Equatable {
        case connect([IPAddress], port: UInt16)
        case refuse(String)
    }

    /// Resolves `host` on the Mac and decides. Every address the name resolves to
    /// must be public, so a name can't smuggle in a private one beside a public one.
    public func decide(host: String, port: UInt16) -> Decision {
        let name = Self.normalized(host)
        if let local = demoEndpoints[name] {
            return port == 80 ? .connect([.v4(127, 0, 0, 1)], port: local) : .refuse("the demo endpoint is on port 80 only")
        }
        guard ports.contains(port) else { return .refuse("port \(port) isn't allowed") }
        if let allowedHosts, !allowedHosts.contains(name) { return .refuse("\(name) isn't on this room's list") }
        let addresses: [IPAddress]
        if let literal = IPAddress(literal: name) {
            addresses = [literal]
        } else {
            addresses = IPAddress.resolve(name)
            guard !addresses.isEmpty else { return .refuse("\(name) doesn't resolve") }
        }
        let own = IPAddress.ownAddresses()
        for address in addresses {
            if let reason = address.nonPublicReason { return .refuse("\(address) is \(reason)") }
            if own.contains(address) { return .refuse("\(address) is this Mac") }
        }
        return .connect(addresses, port: port)
    }

    /// A name as the policy compares it: lower case, without a trailing dot.
    public static func normalized(_ host: String) -> String {
        host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
    }
}

/// An IPv4 or IPv6 address, as bytes.
public enum IPAddress: Sendable, Hashable, CustomStringConvertible {
    case v4(UInt8, UInt8, UInt8, UInt8)
    case v6([UInt8])

    public init?(literal: String) {
        var v4 = in_addr()
        var v6 = in6_addr()
        if inet_pton(AF_INET, literal, &v4) == 1 {
            self = withUnsafeBytes(of: v4) { .v4($0[0], $0[1], $0[2], $0[3]) }
        } else if inet_pton(AF_INET6, literal, &v6) == 1 {
            self = .v6(withUnsafeBytes(of: v6) { Array($0) })
        } else {
            return nil
        }
    }

    init?(_ address: UnsafePointer<sockaddr>) {
        switch Int32(address.pointee.sa_family) {
        case AF_INET:
            let bytes = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { pointer in
                withUnsafeBytes(of: pointer.pointee.sin_addr) { Array($0) }
            }
            self = .v4(bytes[0], bytes[1], bytes[2], bytes[3])
        case AF_INET6:
            self = .v6(address.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { pointer in
                withUnsafeBytes(of: pointer.pointee.sin6_addr) { Array($0) }
            })
        default:
            return nil
        }
    }

    public var description: String {
        switch self {
        case .v4(let a, let b, let c, let d): return "\(a).\(b).\(c).\(d)"
        case .v6(let bytes):
            var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
            var raw = in6_addr()
            withUnsafeMutableBytes(of: &raw) { $0.copyBytes(from: bytes) }
            return inet_ntop(AF_INET6, &raw, &buffer, socklen_t(buffer.count)).map { String(cString: $0) } ?? "?"
        }
    }

    /// Why the address isn't on the public internet, or nil if it is.
    public var nonPublicReason: String? {
        switch self {
        case .v4(let a, let b, _, _):
            switch (a, b) {
            case (0, _): return "unspecified"
            case (10, _), (172, 16...31), (192, 168): return "private"
            case (100, 64...127): return "shared (carrier-grade NAT)"
            case (127, _): return "loopback"
            case (169, 254): return "link-local"
            case (192, 0), (198, 18...19): return "reserved"
            case (224...239, _): return "multicast"
            case (240...255, _): return "reserved"
            default: return nil
            }
        case .v6(let bytes):
            if bytes.allSatisfy({ $0 == 0 }) { return "unspecified" }
            if bytes.dropLast().allSatisfy({ $0 == 0 }), bytes.last == 1 { return "loopback" }
            // IPv4-mapped (::ffff:a.b.c.d) and NAT64 (64:ff9b::a.b.c.d) carry an IPv4 address: judge that.
            if bytes.prefix(10).allSatisfy({ $0 == 0 }), bytes[10] == 0xFF, bytes[11] == 0xFF
                || bytes.prefix(4) == [0x00, 0x64, 0xFF, 0x9B] && bytes[4..<12].allSatisfy({ $0 == 0 }) {
                return IPAddress.v4(bytes[12], bytes[13], bytes[14], bytes[15]).nonPublicReason
            }
            if bytes[0] == 0xFE, bytes[1] & 0xC0 == 0x80 { return "link-local" }
            if bytes[0] & 0xFE == 0xFC { return "private (unique local)" }
            if bytes[0] == 0xFF { return "multicast" }
            return nil
        }
    }

    var family: Int32 {
        if case .v4 = self { AF_INET } else { AF_INET6 }
    }

    /// Resolves a name through the Mac's own resolver.
    static func resolve(_ name: String) -> [IPAddress] {
        var hints = addrinfo()
        hints.ai_socktype = SOCK_STREAM
        hints.ai_family = AF_UNSPEC
        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(name, nil, &hints, &result) == 0, let first = result else { return [] }
        defer { freeaddrinfo(first) }
        var addresses: [IPAddress] = []
        for entry in sequence(first: first, next: { $0.pointee.ai_next }) {
            if let pointer = entry.pointee.ai_addr, let address = IPAddress(pointer), !addresses.contains(address) {
                addresses.append(address)
            }
        }
        return addresses
    }

    /// Every address on this Mac's interfaces.
    public static func ownAddresses() -> Set<IPAddress> {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return [] }
        defer { freeifaddrs(first) }
        var addresses = Set<IPAddress>()
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            if let pointer = entry.pointee.ifa_addr, let address = IPAddress(pointer) { addresses.insert(address) }
        }
        return addresses
    }
}

/// A SOCKS5 server (CONNECT only, no authentication) for one room, fed the guest's
/// connections across the virtio socket. Each connection runs on its own thread with
/// blocking I/O, and every decision is logged.
public final class EgressProxy: Sendable {
    /// The vsock port the guest's forwarder connects to.
    public static let vsockPort: UInt32 = 6100

    /// One connection the room asked for, and what happened.
    public struct Entry: Sendable, Equatable {
        public enum Outcome: String, Sendable {
            case connected, refused, unreachable
        }

        /// When the proxy decided.
        public var time: Date
        public var outcome: Outcome
        /// The name or address the room asked for, as it asked.
        public var host: String
        public var port: UInt16
        /// The whole line: "connected shop.threshold.test:80 via 127.0.0.1:64103" and so on.
        public var text: String
        /// For a connection the policy let through: the address it went to (the first it
        /// tried, if none answered), and its port (a demo endpoint's port isn't the one asked
        /// for). Nil for a refusal.
        public var via: IPAddress?
        public var target: UInt16?

        public init(time: Date, outcome: Outcome, host: String, port: UInt16, text: String, via: IPAddress? = nil, target: UInt16? = nil) {
            self.time = time
            self.outcome = outcome
            self.host = host
            self.port = port
            self.text = text
            self.via = via
            self.target = target
        }
    }

    /// What `narrow(to:)` did.
    public struct Narrowing: Sendable, Equatable {
        public var time: Date
        /// The one name the room may still reach.
        public var endpoint: String
        /// The open tunnels it cut, by the name the room asked for, in the order they opened.
        public var cut: [String]
        /// The open tunnels to the endpoint it left alone.
        public var kept: Int

        public init(time: Date, endpoint: String, cut: [String], kept: Int) {
            self.time = time
            self.endpoint = endpoint
            self.cut = cut
            self.kept = kept
        }
    }

    public let policy: EgressPolicy
    private let records = Mutex<[Entry]>([])
    private let tunnels = TunnelTable()

    public init(policy: EgressPolicy) {
        self.policy = policy
    }

    /// What the room asked for, and what happened.
    public var entries: [Entry] { records.withLock { $0 } }

    /// The same, as lines of text.
    public var log: [String] { entries.map(\.text) }

    /// From now on the room reaches only `endpoint`: a connection anywhere else is refused,
    /// and every open tunnel anywhere else is cut, including one still connecting. Tunnels to
    /// the endpoint stay open. The handoff calls it at the seal. Only the first call narrows.
    @discardableResult
    public func narrow(to endpoint: String) -> Narrowing {
        tunnels.narrow(to: EgressPolicy.normalized(endpoint))
    }

    /// The narrowing, once the room has been narrowed.
    public var narrowing: Narrowing? { tunnels.narrowing }

    /// Serves one guest connection. Takes ownership of `descriptor`.
    public func serve(_ descriptor: Int32) {
        Thread.detachNewThread { [self] in
            handle(descriptor)
        }
    }

    private func record(_ outcome: Entry.Outcome, _ host: String, _ port: UInt16, _ line: String, via: IPAddress? = nil, target: UInt16? = nil) {
        let entry = Entry(time: Date(), outcome: outcome, host: host, port: port, text: line, via: via, target: target)
        records.withLock { $0.append(entry) }
    }

    private func handle(_ client: Int32) {
        // The table owns the tunnel's descriptors from here on, and closes them.
        let id = tunnels.open(client)
        defer { tunnels.close(id) }
        Socket.noSigPipe(client)
        // Greeting: version 5, then the methods offered. Only "no authentication" is accepted.
        guard let greeting = Socket.read(client, count: 2), greeting[0] == 5,
              let methods = Socket.read(client, count: Int(greeting[1])) else { return }
        guard methods.contains(0) else {
            _ = Socket.write(client, [5, 0xFF])
            return
        }
        guard Socket.write(client, [5, 0]) else { return }

        // Request: version, command, reserved, address type, address, port.
        guard let head = Socket.read(client, count: 4), head[0] == 5 else { return }
        let host: String
        switch head[3] {
        case 1:
            guard let bytes = Socket.read(client, count: 4) else { return }
            host = "\(bytes[0]).\(bytes[1]).\(bytes[2]).\(bytes[3])"
        case 3:
            guard let length = Socket.read(client, count: 1), let name = Socket.read(client, count: Int(length[0])) else { return }
            host = String(decoding: name, as: UTF8.self)
        case 4:
            guard let bytes = Socket.read(client, count: 16) else { return }
            host = IPAddress.v6(bytes).description
        default:
            reply(client, 8)
            return
        }
        guard let portBytes = Socket.read(client, count: 2) else { return }
        let port = UInt16(portBytes[0]) << 8 | UInt16(portBytes[1])
        guard head[1] == 1 else {
            record(.refused, host, port, "refused \(host):\(port): only CONNECT is supported")
            reply(client, 7)
            return
        }

        if let narrowed = tunnels.admit(id, host: EgressPolicy.normalized(host)) {
            record(.refused, host, port, "refused \(host):\(port): \(narrowed)")
            reply(client, 2)
            return
        }
        switch policy.decide(host: host, port: port) {
        case .refuse(let reason):
            record(.refused, host, port, "refused \(host):\(port): \(reason)")
            reply(client, 2)
        case .connect(let addresses, let target):
            guard let (upstream, address) = Socket.connect(to: addresses, port: target, timeout: 10) else {
                record(.unreachable, host, port, "unreachable \(host):\(port) (\(addresses.map(\.description).joined(separator: ", ")))", via: addresses.first, target: target)
                reply(client, 4)
                return
            }
            // Recorded under the table's lock, so a connection elsewhere is either logged
            // before the narrowing (and cut by it) or refused.
            if let narrowed = tunnels.attach(id, upstream, connected: {
                record(.connected, host, port, "connected \(host):\(port) via \(address):\(target)", via: address, target: target)
            }) {
                record(.refused, host, port, "refused \(host):\(port): \(narrowed), while it connected")
                reply(client, 2)
                return
            }
            guard reply(client, 0) else { return }
            Socket.relay(client, upstream)
        }
    }

    @discardableResult
    private func reply(_ client: Int32, _ code: UInt8) -> Bool {
        Socket.write(client, [5, code, 0, 1, 0, 0, 0, 0, 0, 0])
    }
}

/// The proxy's open tunnels. It owns each one's descriptors and closes them under its lock,
/// so the narrowing never shuts down a descriptor that has been closed and reused.
final class TunnelTable: Sendable {
    private struct Tunnel {
        /// The name asked for, once the request has been read.
        var host: String?
        var descriptors: [Int32]
        var cut = false
    }

    private struct State {
        var open: [Int: Tunnel] = [:]
        var next = 0
        var narrowing: EgressProxy.Narrowing?
    }

    private let state = Mutex(State())

    var narrowing: EgressProxy.Narrowing? { state.withLock { $0.narrowing } }

    /// Takes a guest connection, and returns its tunnel's id.
    func open(_ client: Int32) -> Int {
        state.withLock { state in
            let id = state.next
            state.next += 1
            state.open[id] = Tunnel(descriptors: [client])
            return id
        }
    }

    /// Nil when the tunnel may go on to the policy, or why it may not.
    func admit(_ id: Int, host: String) -> String? {
        state.withLock { state in
            if let narrowing = state.narrowing, host != narrowing.endpoint { return Self.refusal(narrowing) }
            state.open[id]?.host = host
            return nil
        }
    }

    /// Adds the upstream connection and runs `connected`, or, if the tunnel was cut while it
    /// connected, closes it and says why.
    func attach(_ id: Int, _ upstream: Int32, connected: () -> Void) -> String? {
        state.withLock { state in
            guard state.open[id]?.cut == false else {
                Darwin.close(upstream)
                return state.narrowing.map(Self.refusal) ?? "the tunnel was closed"
            }
            state.open[id]?.descriptors.append(upstream)
            connected()
            return nil
        }
    }

    /// Closes the tunnel's descriptors.
    func close(_ id: Int) {
        state.withLock { state in
            for descriptor in state.open.removeValue(forKey: id)?.descriptors ?? [] { Darwin.close(descriptor) }
        }
    }

    func narrow(to endpoint: String) -> EgressProxy.Narrowing {
        state.withLock { state in
            if let narrowing = state.narrowing { return narrowing }
            var cut: [String] = []
            var kept = 0
            for id in state.open.keys.sorted() {
                // A tunnel whose request isn't read yet is refused when it is.
                guard let host = state.open[id]?.host else { continue }
                if host == endpoint {
                    kept += 1
                    continue
                }
                state.open[id]?.cut = true
                cut.append(host)
                for descriptor in state.open[id]?.descriptors ?? [] { shutdown(descriptor, SHUT_RDWR) }
            }
            let narrowing = EgressProxy.Narrowing(time: Date(), endpoint: endpoint, cut: cut, kept: kept)
            state.narrowing = narrowing
            return narrowing
        }
    }

    private static func refusal(_ narrowing: EgressProxy.Narrowing) -> String {
        "the room's egress was narrowed to \(narrowing.endpoint) at the handoff"
    }
}

/// Blocking socket helpers for the proxy's threads.
enum Socket {
    static func noSigPipe(_ descriptor: Int32) {
        var on: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    static func read(_ descriptor: Int32, count: Int) -> [UInt8]? {
        guard count > 0 else { return [] }
        var buffer = [UInt8](repeating: 0, count: count)
        var filled = 0
        while filled < count {
            let got = buffer.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress! + filled, count - filled) }
            guard got > 0 else { return nil }
            filled += got
        }
        return buffer
    }

    static func write(_ descriptor: Int32, _ bytes: [UInt8]) -> Bool {
        write(descriptor, bytes, count: bytes.count)
    }

    static func write(_ descriptor: Int32, _ bytes: UnsafeRawPointer, count: Int) -> Bool {
        var sent = 0
        while sent < count {
            let wrote = Darwin.write(descriptor, bytes + sent, count - sent)
            guard wrote > 0 else { return false }
            sent += wrote
        }
        return true
    }

    /// Connects to the first address that answers within `timeout` seconds.
    static func connect(to addresses: [IPAddress], port: UInt16, timeout: Int32) -> (Int32, IPAddress)? {
        for address in addresses {
            let descriptor = socket(address.family, SOCK_STREAM, IPPROTO_TCP)
            guard descriptor >= 0 else { continue }
            noSigPipe(descriptor)
            let flags = fcntl(descriptor, F_GETFL)
            _ = fcntl(descriptor, F_SETFL, flags | O_NONBLOCK)
            var started: Int32
            switch address {
            case .v4(let a, let b, let c, let d):
                var socketAddress = sockaddr_in()
                socketAddress.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                socketAddress.sin_family = sa_family_t(AF_INET)
                socketAddress.sin_port = port.bigEndian
                withUnsafeMutableBytes(of: &socketAddress.sin_addr) { $0.copyBytes(from: [a, b, c, d]) }
                started = withUnsafePointer(to: &socketAddress) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
                }
            case .v6(let bytes):
                var socketAddress = sockaddr_in6()
                socketAddress.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
                socketAddress.sin6_family = sa_family_t(AF_INET6)
                socketAddress.sin6_port = port.bigEndian
                withUnsafeMutableBytes(of: &socketAddress.sin6_addr) { $0.copyBytes(from: bytes) }
                started = withUnsafePointer(to: &socketAddress) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in6>.size)) }
                }
            }
            if started != 0, errno == EINPROGRESS {
                var waiting = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
                var error: Int32 = 0
                var length = socklen_t(MemoryLayout<Int32>.size)
                if poll(&waiting, 1, timeout * 1000) == 1,
                   getsockopt(descriptor, SOL_SOCKET, SO_ERROR, &error, &length) == 0, error == 0 {
                    started = 0
                }
            }
            if started == 0 {
                _ = fcntl(descriptor, F_SETFL, flags)
                return (descriptor, address)
            }
            close(descriptor)
        }
        return nil
    }

    /// Copies both ways until both sides have finished, passing each half-close on.
    static func relay(_ first: Int32, _ second: Int32) {
        var open = [true, true]  // first → second, second → first
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while open[0] || open[1] {
            var descriptors = [
                pollfd(fd: open[0] ? first : -1, events: Int16(POLLIN), revents: 0),
                pollfd(fd: open[1] ? second : -1, events: Int16(POLLIN), revents: 0),
            ]
            guard poll(&descriptors, 2, -1) > 0 else { return }
            for (index, (source, destination)) in [(first, second), (second, first)].enumerated()
            where open[index] && descriptors[index].revents != 0 {
                let got = buffer.withUnsafeMutableBytes { Darwin.read(source, $0.baseAddress!, $0.count) }
                if got > 0, buffer.withUnsafeBytes({ write(destination, $0.baseAddress!, count: got) }) {
                    continue
                }
                if got < 0 || got > 0 { return }  // an error either way ends the whole connection
                open[index] = false
                shutdown(destination, SHUT_WR)
            }
        }
    }
}
