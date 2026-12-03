// threshold-guest egress: the room's only way out.
//
// The VM has no network device. Chromium is started with
// --proxy-server=socks5://127.0.0.1:1080, and this forwarder carries each
// connection on that port across the virtio socket to Threshold's egress proxy
// on the host (vsock port 6100), which speaks the SOCKS5 and decides where the
// room may go. The forwarder only moves bytes.

#if canImport(Musl)
import Foundation
import Musl

enum Egress {
    static let listenPort: UInt16 = 1080
    static let hostPort: UInt32 = 6100

    static func run() -> Never {
        signal(SIGPIPE, SIG_IGN)
        let listener = socket(AF_INET, Int32(SOCK_STREAM), 0)
        guard listener >= 0 else { fail("socket") }
        var on: Int32 = 1
        setsockopt(listener, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))

        // Loopback only: nothing listens on the guest's network.
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = listenPort.bigEndian
        address.sin_addr.s_addr = UInt32(0x7F00_0001).bigEndian
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(listener, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else { fail("bind 127.0.0.1:\(listenPort)") }
        guard listen(listener, 64) == 0 else { fail("listen") }
        print("threshold-guest egress: 127.0.0.1:\(listenPort) → vsock \(hostCID):\(hostPort)")

        while true {
            let client = accept(listener, nil, nil)
            guard client >= 0 else { continue }
            Thread.detachNewThread { forward(client) }
        }
    }

    private static func forward(_ client: Int32) {
        defer { close(client) }
        let upstream = socket(AF_VSOCK, Int32(SOCK_STREAM), 0)
        guard upstream >= 0 else { return }
        defer { close(upstream) }
        let connected = withSocketAddress(vsockAddress(port: hostPort, cid: hostCID)) { connect(upstream, $0, $1) }
        guard connected == 0 else {
            print("threshold-guest egress: connecting to the host failed: \(String(cString: strerror(errno)))")
            return
        }
        relay(client, upstream)
    }
}
#endif
