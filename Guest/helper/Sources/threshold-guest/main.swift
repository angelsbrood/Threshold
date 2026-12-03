// threshold-guest: the guest helper, which runs as a systemd service inside the
// clean room.
//
//   threshold-guest          the narrow door, on vsock port 6000 (Door.swift):
//                            Ready once Chromium's window is up, then Screenshot
//                            and Act frames, answered with scrot and xdotool
//   threshold-guest egress   the egress forwarder (Egress.swift)
//
// Nothing listens on the guest's network.

#if canImport(Musl)
import Foundation
import Musl

switch CommandLine.arguments.dropFirst().first {
case "egress":
    Egress.run()
case nil:
    Helper.run()
case let other?:
    print("threshold-guest: unknown mode \(other). Usage: threshold-guest [egress]")
    exit(64)
}
#else
print("threshold-guest runs inside the Linux guest only")
#endif
