// Socket plumbing shared by the helper and the egress forwarder.

#if canImport(Musl)
import Musl

/// Not in Musl's headers.
let AF_VSOCK: Int32 = 40
/// The host's address on the virtio socket (VMADDR_CID_HOST).
let hostCID: UInt32 = 2
/// Any address on the guest's side (VMADDR_CID_ANY).
let anyCID: UInt32 = 0xFFFF_FFFF

/// `struct sockaddr_vm` from <linux/vm_sockets.h>, written out byte by byte:
/// family (u16), reserved (u16), port (u32), cid (u32), flags and padding (4 bytes).
func vsockAddress(port: UInt32, cid: UInt32) -> [UInt8] {
    var bytes = [UInt8](repeating: 0, count: 16)
    bytes.withUnsafeMutableBytes { raw in
        raw.storeBytes(of: UInt16(AF_VSOCK), toByteOffset: 0, as: UInt16.self)
        raw.storeBytes(of: port, toByteOffset: 4, as: UInt32.self)
        raw.storeBytes(of: cid, toByteOffset: 8, as: UInt32.self)
    }
    return bytes
}

/// Calls `body` with `address` as a `sockaddr` pointer and its length.
func withSocketAddress<T>(_ address: [UInt8], _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
    address.withUnsafeBytes { raw in
        body(raw.baseAddress!.assumingMemoryBound(to: sockaddr.self), socklen_t(raw.count))
    }
}

func fail(_ what: String) -> Never {
    print("threshold-guest: \(what) failed: \(String(cString: strerror(errno)))")
    exit(1)
}

/// Writes all of `count` bytes, or returns false.
func writeAll(_ descriptor: Int32, _ bytes: UnsafeRawPointer, count: Int) -> Bool {
    var sent = 0
    while sent < count {
        let wrote = Musl.write(descriptor, bytes + sent, count - sent)
        guard wrote > 0 else { return false }
        sent += wrote
    }
    return true
}

func writeAll(_ descriptor: Int32, _ text: String) -> Bool {
    Array(text.utf8).withUnsafeBytes { writeAll(descriptor, $0.baseAddress!, count: $0.count) }
}

/// Copies both ways until both sides have finished, passing each half-close on.
/// The same loop as the host's egress proxy (ThresholdKit's `Socket.relay`).
func relay(_ first: Int32, _ second: Int32) {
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
            let got = buffer.withUnsafeMutableBytes { Musl.read(source, $0.baseAddress!, $0.count) }
            if got > 0, buffer.withUnsafeBytes({ writeAll(destination, $0.baseAddress!, count: got) }) {
                continue
            }
            if got != 0 { return }  // an error either way ends the whole connection
            open[index] = false
            shutdown(destination, Int32(SHUT_WR))
        }
    }
}
#endif
