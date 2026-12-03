import Darwin
import Foundation

/// Blocking I/O on a virtio socket connection's file descriptor. Called off the main actor.
public enum FileDescriptorIO {
    public struct Failure: Error, CustomStringConvertible {
        public let description: String
        public init(description: String) { self.description = description }
    }

    public static func write(_ data: Data, to fd: Int32) throws {
        try data.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let written = Darwin.write(fd, buffer.baseAddress! + offset, buffer.count - offset)
                guard written > 0 else { throw Failure(description: "write failed: \(String(cString: strerror(errno)))") }
                offset += written
            }
        }
    }

    /// Waits up to `timeout` for data. Returns what arrived (empty if nothing did), or nil once the peer has closed.
    public static func read(_ fd: Int32, timeout: Duration) throws -> Data? {
        var pollfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        let milliseconds = Int32(max(0, timeout.components.seconds * 1000 + timeout.components.attoseconds / 1_000_000_000_000_000))
        let ready = poll(&pollfd, 1, milliseconds)
        if ready < 0 { throw Failure(description: "poll failed: \(String(cString: strerror(errno)))") }
        if ready == 0 { return Data() }
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        let count = Darwin.read(fd, &buffer, buffer.count)
        if count < 0 { throw Failure(description: "read failed: \(String(cString: strerror(errno)))") }
        return count == 0 ? nil : Data(buffer[0..<count])
    }

    /// Reads until the peer closes. When `allowTimeout` is set, a timeout returns what arrived so far.
    public static func readToEnd(_ fd: Int32, timeout: Duration, allowTimeout: Bool = false) throws -> Data {
        let deadline = ContinuousClock.now + timeout
        var result = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let remaining = ContinuousClock.now.duration(to: deadline)
            guard remaining > .zero else {
                if allowTimeout { return result }
                throw Failure(description: "timed out after \(result.count) bytes")
            }
            var pollfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let milliseconds = Int32(min(remaining.components.seconds * 1000 + 1, 1000))
            let ready = poll(&pollfd, 1, milliseconds)
            if ready < 0 { throw Failure(description: "poll failed: \(String(cString: strerror(errno)))") }
            if ready == 0 { continue }
            let count = Darwin.read(fd, &buffer, buffer.count)
            if count < 0 { throw Failure(description: "read failed: \(String(cString: strerror(errno)))") }
            if count == 0 { return result }
            result.append(contentsOf: buffer[0..<count])
        }
    }
}
