import Foundation
import Network

/// A Threshold listener seen on the local network.
public struct LinkService: Sendable {
    public let name: String
    public let endpoint: NWEndpoint
    public let txt: [String: String]
    /// The CA hash it advertises, if any.
    public var caHash: String? { txt[LinkWire.txtCAKey] }
}

/// Browses for Threshold listeners (Reach's `ClusterBrowser`). Peer-to-peer Wi-Fi stays off.
public final class LinkBrowser: Sendable {
    private let browser: NWBrowser
    /// Everything seen so far, each time it changes.
    public let services: AsyncStream<[LinkService]>

    public init(type: String = LinkWire.bonjourType) {
        browser = NWBrowser(for: .bonjourWithTXTRecord(type: type, domain: nil), using: NWParameters())
        let (stream, continuation) = AsyncStream<[LinkService]>.makeStream()
        services = stream
        browser.browseResultsChangedHandler = { results, _ in
            continuation.yield(results.compactMap { result in
                guard case .service(let name, _, _, _) = result.endpoint else { return nil }
                var txt: [String: String] = [:]
                if case .bonjour(let record) = result.metadata {
                    txt = record.dictionary
                }
                return LinkService(name: name, endpoint: result.endpoint, txt: txt)
            })
        }
        browser.stateUpdateHandler = { state in
            switch state {
            case .failed, .cancelled: continuation.finish()
            default: break
            }
        }
        continuation.onTermination = { [browser] _ in browser.cancel() }
        browser.start(queue: linkQueue)
    }

    /// The first service advertising `caHash`, or nil after `timeout`.
    public static func find(caHash: String, type: String = LinkWire.bonjourType, timeout: Double) async -> LinkService? {
        let browser = LinkBrowser(type: type)
        defer { browser.cancel() }
        return try? await within(timeout, or: CancellationError()) {
            for await services in browser.services {
                if let match = services.first(where: { $0.caHash == caHash }) { return match }
            }
            return nil
        }
    }

    public func cancel() {
        browser.cancel()
    }
}

/// The addresses the Mac answers on, for `HelloAck`.
public enum Roads {
    public struct Interface: Sendable, Equatable {
        public var name: String
        public var address: String
        public var up: Bool

        public init(name: String, address: String, up: Bool) {
            self.name = name
            self.address = address
            self.up = up
        }
    }

    /// The up IPv4 addresses of Wi-Fi and Ethernet, which on a Mac are the `en` interfaces.
    /// Never loopback, tunnels (`utun`), peer-to-peer Wi-Fi (`awdl`, `llw`), the cable link to
    /// a phone (`anpi`), bridges, or a self-assigned (169.254) address.
    public static func select(_ interfaces: [Interface], port: UInt16) -> [LinkWire.Road] {
        var seen = Set<String>()
        return interfaces.compactMap { interface in
            guard interface.up, interface.name.hasPrefix("en"),
                  !interface.address.hasPrefix("169.254."), !interface.address.hasPrefix("127."),
                  seen.insert(interface.address).inserted
            else { return nil }
            return LinkWire.Road(host: interface.address, port: port)
        }
    }

    /// Roads a dialler can use: loopback ones would point at the dialler itself.
    public static func dialable(_ roads: [LinkWire.Road]) -> [LinkWire.Road] {
        roads.filter { !$0.host.hasPrefix("127.") && $0.host != "::1" && $0.host != "localhost" }
    }

    public static func current(port: UInt16) -> [LinkWire.Road] {
        select(interfaces(), port: port)
    }

    /// Every IPv4 interface address, through `getifaddrs`.
    public static func interfaces() -> [Interface] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(head) }
        return sequence(first: first, next: { $0.pointee.ifa_next }).compactMap { pointer in
            let entry = pointer.pointee
            guard let address = entry.ifa_addr, address.pointee.sa_family == UInt8(AF_INET) else { return nil }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { return nil }
            let up = entry.ifa_flags & UInt32(IFF_UP) != 0 && entry.ifa_flags & UInt32(IFF_RUNNING) != 0
            let numeric = String(decoding: host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            return Interface(name: String(cString: entry.ifa_name), address: numeric, up: up)
        }
    }
}
