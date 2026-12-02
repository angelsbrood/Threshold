import Darwin

/// The host side of Virtualization's NAT network.
///
/// The framework exposes no API for the NAT gateway, and its subnet has moved
/// between macOS releases. So it's read off the machine (rule R4): the host's
/// `bridgeN` interfaces exist while a NAT VM runs, and the guest's default route
/// says which of them is its gateway.
public enum VMNetwork {
    public struct Interface: Sendable, CustomStringConvertible {
        public let name: String
        public let address: String
        public var description: String { "\(name) \(address)" }
    }

    /// The IPv4 addresses on the host's bridge interfaces.
    public static func bridgeAddresses() -> [Interface] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0 else { return [] }
        defer { freeifaddrs(head) }
        var found: [Interface] = []
        var cursor = head
        while let entry = cursor?.pointee {
            defer { cursor = entry.ifa_next }
            let name = String(cString: entry.ifa_name)
            guard name.hasPrefix("bridge"), let address = entry.ifa_addr,
                  address.pointee.sa_family == UInt8(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count),
                              nil, 0, NI_NUMERICHOST) == 0 else { continue }
            found.append(Interface(name: name, address: String(decoding: host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)))
        }
        return found
    }
}
