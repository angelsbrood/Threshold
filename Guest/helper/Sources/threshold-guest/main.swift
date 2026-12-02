// threshold-guest: the guest helper, which runs as a systemd service inside the
// clean room.
//
// It listens on an AF_VSOCK port, sends Ready, and answers Screenshot and Act
// frames by calling xdotool and the screenshot tool under Xvfb. Nothing listens
// on the guest's network.
//
// Milestone 1, work item 4. For now this is probe 5: open an AF_VSOCK listener,
// and greet each connection with one line.

import Envelope

#if canImport(Musl)
import Musl

let helperPort: UInt32 = 6000

/// `struct sockaddr_vm` from <linux/vm_sockets.h>, written out byte by byte:
/// family (u16), reserved (u16), port (u32), cid (u32), flags and padding (4 bytes).
func vsockAddress(port: UInt32, cid: UInt32) -> [UInt8] {
    var bytes = [UInt8](repeating: 0, count: 16)
    bytes.withUnsafeMutableBytes { raw in
        raw.storeBytes(of: UInt16(40), toByteOffset: 0, as: UInt16.self)  // AF_VSOCK
        raw.storeBytes(of: port, toByteOffset: 4, as: UInt32.self)
        raw.storeBytes(of: cid, toByteOffset: 8, as: UInt32.self)
    }
    return bytes
}

func fail(_ what: String) -> Never {
    print("threshold-guest: \(what) failed: \(String(cString: strerror(errno)))")
    exit(1)
}

let listener = socket(40, Int32(SOCK_STREAM), 0)  // AF_VSOCK
guard listener >= 0 else { fail("socket") }
let address = vsockAddress(port: helperPort, cid: 0xFFFF_FFFF)  // VMADDR_CID_ANY
let bound = address.withUnsafeBytes { raw in
    bind(listener, raw.baseAddress!.assumingMemoryBound(to: sockaddr.self), socklen_t(raw.count))
}
guard bound == 0 else { fail("bind") }
guard listen(listener, 8) == 0 else { fail("listen") }
print("threshold-guest: listening on vsock port \(helperPort)")

while true {
    let connection = accept(listener, nil, nil)
    guard connection >= 0 else { continue }
    let greeting = Array("threshold-guest ready on vsock port \(helperPort)\n".utf8)
    _ = greeting.withUnsafeBytes { write(connection, $0.baseAddress, $0.count) }
    close(connection)
}
#else
print("threshold-guest runs inside the Linux guest only")
#endif
