#if canImport(Musl)
import Envelope
import Foundation
import Musl

/// `threshold-guest lift`: lifts the DevTools lockdown for the handoff. systemd starts it as
/// root for each connection to vsock port 6002 (`threshold-lift.socket`), with the
/// connection as its standard input and output. It removes the managed policy file that
/// holds `DeveloperToolsAvailability`, answers with one line, and exits.
///
/// While the model drives, that policy closes DevTools to the keyboard, and to the pipe as
/// well (probe 1). The handoff lifts it once the provider is sealed, and Chromium allows
/// the pipe's attach once its policy settles, about 5 s later. The file is root's, so
/// neither Chromium nor anything it saves can lift it, and only the host can reach this port.
enum Lift {
    static let lockdown = "/etc/chromium/policies/managed/lockdown.json"

    static func run() -> Never {
        guard peerIsHost(0) else {
            log("refused a connection that isn't from the host")
            exit(1)
        }
        let answer: String
        if unlink(lockdown) == 0 {
            answer = "lifted"
        } else if errno == ENOENT {
            answer = "already lifted"
        } else {
            answer = "failed: unlink \(lockdown): \(String(cString: strerror(errno)))"
        }
        log(answer)
        // Standard output is the connection: nothing else is written to it.
        _ = writeAll(1, answer + "\n")
        exit(answer.hasPrefix("failed") ? 1 : 0)
    }

    private static func log(_ line: String) {
        _ = writeAll(2, "threshold-guest lift: \(line)\n")
    }
}
#endif
