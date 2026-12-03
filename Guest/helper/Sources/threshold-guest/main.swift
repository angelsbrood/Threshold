// threshold-guest: the guest helper, which runs as a systemd service inside the
// clean room.
//
// It listens on an AF_VSOCK port, sends Ready, and answers Screenshot and Act
// frames by calling xdotool and the screenshot tool under Xvfb. Nothing listens
// on the guest's network.
//
//   threshold-guest          the helper, on vsock port 6000
//   threshold-guest egress   the egress forwarder (Egress.swift)
//
// Milestone 1, work item 4 builds the frames. Until then (work item 2) the helper
// answers each connection with one line once Chromium's window is mapped.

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

enum Helper {
    static let port: UInt32 = 6000
    /// How long to wait for Chromium's window before answering "not ready".
    static let windowTimeout: Duration = .seconds(60)

    static func run() -> Never {
        signal(SIGPIPE, SIG_IGN)
        let listener = socket(AF_VSOCK, Int32(SOCK_STREAM), 0)
        guard listener >= 0 else { fail("socket") }
        let bound = withSocketAddress(vsockAddress(port: port, cid: anyCID)) { bind(listener, $0, $1) }
        guard bound == 0 else { fail("bind") }
        guard listen(listener, 8) == 0 else { fail("listen") }
        print("threshold-guest: listening on vsock port \(port)")

        // One connection at a time: the host is the only client.
        while true {
            let connection = accept(listener, nil, nil)
            guard connection >= 0 else { continue }
            if let window = chromiumWindow(within: windowTimeout) {
                _ = writeAll(connection, "threshold-guest ready window=\(window)\n")
            } else {
                _ = writeAll(connection, "threshold-guest not ready: no Chromium window after \(windowTimeout)\n")
            }
            close(connection)
        }
    }

    /// Chromium's window, once it's mapped. Keys sent before then are lost (probe 3).
    static func chromiumWindow(within timeout: Duration) -> String? {
        let deadline = ContinuousClock.now + timeout
        repeat {
            if let window = run("/usr/bin/xdotool", ["search", "--onlyvisible", "--class", "chromium"])?
                .split(separator: "\n").first {
                return String(window)
            }
            Thread.sleep(forTimeInterval: 0.1)
        } while ContinuousClock.now < deadline
        return nil
    }

    /// Runs a tool and returns its standard output, or nil if it failed.
    static func run(_ executable: String, _ arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}
#else
print("threshold-guest runs inside the Linux guest only")
#endif
