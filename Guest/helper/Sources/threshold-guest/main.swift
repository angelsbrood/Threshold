// threshold-guest: the guest helper, which runs as a systemd service inside the
// clean room.
//
//   threshold-guest          the narrow door, on vsock port 6000 (Door.swift):
//                            Ready once Chromium's window is up, then Screenshot
//                            and Act frames, answered with scrot and xdotool
//   threshold-guest egress   the egress forwarder (Egress.swift)
//   threshold-guest browser <command…>
//                            Chromium as this process's child, its DevTools pipe
//                            relayed on vsock port 6001 (Browser.swift)
//   threshold-guest lift     the DevTools lockdown's lift, run by systemd as root
//                            for each connection to vsock port 6002 (Lift.swift)
//
// Nothing listens on the guest's network.

#if canImport(Musl)
import Foundation
import Musl

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case "egress":
    Egress.run()
case "browser":
    Browser.run(Array(arguments.dropFirst()))
case "lift":
    Lift.run()
case nil:
    Helper.run()
case let other?:
    print("threshold-guest: unknown mode \(other). Usage: threshold-guest [egress | browser <command…> | lift]")
    exit(64)
}
#else
print("threshold-guest runs inside the Linux guest only")
#endif
