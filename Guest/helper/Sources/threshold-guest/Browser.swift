#if canImport(Musl)
import Envelope
import Foundation
import Musl

/// `threshold-guest browser <command…>`: runs Chromium as this process's child, with its
/// `--remote-debugging-pipe` descriptors (3 and 4) joined to pipes this process holds, and
/// relays the pipe on vsock port 6001 (`DevTools.port`). Chromium exits when its pipe
/// closes, so the pipe belongs to this process, which outlives every host connection.
/// When Chromium exits, so does this, and systemd restarts both.
///
/// Nothing listens on the guest's network for DevTools: no page can reach it, only the host.
enum Browser {
    static func run(_ command: [String]) -> Never {
        signal(SIGPIPE, SIG_IGN)
        guard let executable = command.first, executable.hasPrefix("/") else {
            print("threshold-guest: usage: threshold-guest browser /path/to/chromium --remote-debugging-pipe …")
            exit(64)
        }
        let listener = listenVsock(port: DevTools.port)
        let (toChromium, fromChromium, pid) = spawn(command)
        print("threshold-guest: Chromium is process \(pid); its DevTools pipe is relayed on vsock port \(DevTools.port)")
        Thread.detachNewThread { reap(pid) }
        let relay = Relay(toChromium: toChromium)
        Thread.detachNewThread { relay.pump(fromChromium) }
        while true {
            let connection = accept4(listener, nil, nil, Int32(SOCK_CLOEXEC))
            guard connection >= 0 else { continue }
            guard peerIsHost(connection) else {
                print("threshold-guest: refused a DevTools connection that isn't from the host")
                close(connection)
                continue
            }
            guard relay.claim(connection) else {
                Relay.sendError(connection, "another host connection is open; the relay serves one at a time")
                close(connection)
                continue
            }
            Thread.detachNewThread { relay.serve(connection) }
        }
    }

    /// Starts Chromium with descriptor 3 reading from one pipe and 4 writing to another.
    /// Returns this process's ends: where to write to Chromium, and where to read from it.
    private static func spawn(_ command: [String]) -> (toChromium: Int32, fromChromium: Int32, pid: pid_t) {
        var input: [Int32] = [-1, -1]   // Chromium reads [0]; this writes [1]
        var output: [Int32] = [-1, -1]  // Chromium writes [1]; this reads [0]
        guard pipe2(&input, O_CLOEXEC) == 0, pipe2(&output, O_CLOEXEC) == 0 else { fail("pipe2") }
        // Chromium's ends go above 4 first, so moving them onto 3 and 4 never lands one on
        // the other, or on itself (which would leave close-on-exec set).
        let chromiumReads = fcntl(input[0], F_DUPFD_CLOEXEC, 10)
        let chromiumWrites = fcntl(output[1], F_DUPFD_CLOEXEC, 10)
        guard chromiumReads >= 0, chromiumWrites >= 0 else { fail("fcntl") }
        close(input[0])
        close(output[1])

        var actions = posix_spawn_file_actions_t()
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_adddup2(&actions, chromiumReads, 3)
        posix_spawn_file_actions_adddup2(&actions, chromiumWrites, 4)
        // This process ignores SIGPIPE, and an ignored signal stays ignored across exec.
        var attributes = posix_spawnattr_t()
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        var defaults = sigset_t()
        sigemptyset(&defaults)
        sigaddset(&defaults, SIGPIPE)
        posix_spawnattr_setsigdefault(&attributes, &defaults)
        var mask = sigset_t()
        sigemptyset(&mask)
        posix_spawnattr_setsigmask(&attributes, &mask)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))

        let arguments = command.map { strdup($0) } + [nil]
        defer { arguments.forEach { free($0) } }
        let environment = ProcessInfo.processInfo.environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { environment.forEach { free($0) } }
        var pid: pid_t = 0
        let spawned = posix_spawn(&pid, command[0], &actions, &attributes, arguments, environment)
        guard spawned == 0 else {
            errno = spawned
            fail("posix_spawn \(command[0])")
        }
        close(chromiumReads)
        close(chromiumWrites)
        return (input[1], output[0], pid)
    }

    /// Waits for Chromium, then ends this process so systemd restarts the pair.
    private static func reap(_ pid: pid_t) -> Never {
        var status: Int32 = 0
        while waitpid(pid, &status, 0) < 0, errno == EINTR {}
        let how = status & 0x7F == 0 ? "exited with \((status >> 8) & 0xFF)" : "was killed by signal \(status & 0x7F)"
        print("threshold-guest: Chromium \(how)")
        exit(1)
    }
}

/// The relay between Chromium's pipe and the one host connection.
final class Relay: @unchecked Sendable {
    private let lock = NSLock()
    /// The host connection. Written to only while the lock is held.
    private var current: Int32?
    /// Messages from Chromium that arrived with no host connection, since the last one.
    private var unclaimed = 0
    private let toChromium: Int32

    init(toChromium: Int32) {
        self.toChromium = toChromium
    }

    /// Takes the connection, unless another holds the relay.
    func claim(_ connection: Int32) -> Bool {
        let dropped = lock.withLock { () -> Int? in
            guard current == nil else { return nil }
            current = connection
            defer { unclaimed = 0 }
            return unclaimed
        }
        guard let dropped else { return false }
        if dropped > 0 { print("threshold-guest: \(dropped) DevTools messages came while no host was connected, and were dropped") }
        return true
    }

    /// Host → Chromium: each `devtools` frame's body, then a NUL. Ends when the host hangs
    /// up or breaks the protocol. Only whole frames reach the pipe, so a host that leaves
    /// mid-frame leaves Chromium's side in step.
    func serve(_ connection: Int32) {
        defer {
            lock.withLock { current = nil }
            close(connection)
        }
        var reassembler = FrameReassembler<DevTools.FrameType>()
        var buffer = [UInt8](repeating: 0, count: 256 * 1024)
        while true {
            let count = read(connection, &buffer, buffer.count)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return }
            let frames: [RawFrame<DevTools.FrameType>]
            do {
                frames = try reassembler.feed(Data(buffer[0..<count]))
            } catch EnvelopeError.unknownFrameType(let type, _) where Door.FrameType(rawValue: type) != nil {
                // A door frame: outside the relay's vocabulary. Named, as before the split.
                send(connection, "the DevTools relay takes only devtools frames, not \(Door.FrameType(rawValue: type)!)")
                return
            } catch {
                send(connection, "\(error)")
                return
            }
            for frame in frames {
                guard frame.type == .devtools else {
                    send(connection, "the DevTools relay takes only devtools frames, not \(frame.type)")
                    return
                }
                guard !frame.body.contains(0) else {
                    send(connection, "a DevTools message holds a NUL byte, which the pipe reads as its end")
                    return
                }
                let message = frame.body + [0]
                guard message.withUnsafeBytes({ writeAll(toChromium, $0.baseAddress!, count: $0.count) }) else {
                    send(connection, "Chromium's pipe is closed")
                    return
                }
            }
        }
    }

    /// Chromium → host: each message in a `devtools` frame. Runs for the process's life.
    func pump(_ fromChromium: Int32) -> Never {
        var splitter = PipeSplitter()
        var buffer = [UInt8](repeating: 0, count: 256 * 1024)
        while true {
            let count = read(fromChromium, &buffer, buffer.count)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else {
                print("threshold-guest: Chromium's DevTools pipe closed")
                exit(1)
            }
            for piece in splitter.feed(Data(buffer[0..<count])) {
                lock.withLock {
                    guard let connection = current else {
                        unclaimed += 1
                        return
                    }
                    switch piece {
                    case .message(let message):
                        guard let frame = try? DevTools.frame(message),
                              frame.withUnsafeBytes({ writeAll(connection, $0.baseAddress!, count: $0.count) }) else {
                            // The host is gone: wake its serving thread, which lets the connection go.
                            shutdown(connection, Int32(SHUT_RDWR))
                            return
                        }
                    case .tooLong(let length):
                        Relay.sendError(connection, "a DevTools message of \(length) bytes is past the 16 MiB cap")
                        shutdown(connection, Int32(SHUT_RDWR))
                    }
                }
            }
        }
    }

    /// Sends an error to the connection this relay serves.
    private func send(_ connection: Int32, _ message: String) {
        lock.withLock { Relay.sendError(connection, message) }
    }

    static func sendError(_ connection: Int32, _ message: String) {
        guard let data = try? FrameCodec.encode(DevTools.ErrorFrame(message)) else { return }
        _ = data.withUnsafeBytes { writeAll(connection, $0.baseAddress!, count: $0.count) }
    }
}
#endif
