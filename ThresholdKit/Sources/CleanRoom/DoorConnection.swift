import Darwin
import Envelope
import Foundation
import Synchronization

/// One connection to the guest helper across the narrow door. Each request gets one
/// answer, one exchange at a time, on a serial queue that keeps the blocking socket I/O
/// off Swift's cooperative threads. A timeout or broken framing closes the connection,
/// because after either the stream can no longer be trusted.
public final class DoorConnection: @unchecked Sendable {
    private let queue = DispatchQueue(label: "threshold.door")
    // Touched only on `queue`.
    private var descriptor: Int32
    private var reassembler = FrameReassembler<Door.FrameType>()
    private var received: [RawFrame<Door.FrameType>] = []
    private let state = Mutex<(broken: Bool, cancelled: Bool)>((false, false))

    /// Takes ownership of `descriptor`.
    init(descriptor: Int32) {
        self.descriptor = descriptor
        Socket.noSigPipe(descriptor)
    }

    deinit {
        if descriptor >= 0 { Darwin.close(descriptor) }
    }

    /// Whether the connection has failed or been closed. A broken door is reopened, not reused.
    public var isBroken: Bool { state.withLock { $0.broken } }

    /// Waits for the next frame from the helper.
    public func receive(timeout: Duration) async throws -> RawFrame<Door.FrameType> {
        try await onQueue { [self] in try receiveNow(until: .now + timeout) }
    }

    /// Sends a request and waits for its answer. `watch`, if given, sees the frame's bytes as they're sent.
    public func exchange(_ request: some WireFrame<Door.FrameType>, timeout: Duration, watch: TrafficWatch? = nil) async throws -> RawFrame<Door.FrameType> {
        let data = try FrameCodec.encode(request)
        return try await onQueue { [self] in
            watch?.observe(data)
            try sendNow(data)
            return try receiveNow(until: .now + timeout)
        }
    }

    /// Sends raw bytes, for checking how the helper treats a broken peer.
    public func sendRaw(_ data: Data) async throws {
        try await onQueue { [self] in try sendNow(data) }
    }

    public func close() {
        state.withLock { $0.broken = true }
        queue.async { [self] in closeNow() }
    }

    private func onQueue<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.async {
                    continuation.resume(with: Result { try work() })
                }
            }
        } onCancel: {
            state.withLock { $0.cancelled = true }
        }
    }

    // MARK: - On the queue

    private func sendNow(_ data: Data) throws {
        guard descriptor >= 0, !isBroken else { throw CleanRoomError.closed }
        let sent = data.withUnsafeBytes { Socket.write(descriptor, $0.baseAddress!, count: $0.count) }
        guard sent else { closeNow(); throw CleanRoomError.helper("the connection to the helper broke while sending") }
    }

    private func receiveNow(until deadline: ContinuousClock.Instant) throws -> RawFrame<Door.FrameType> {
        state.withLock { $0.cancelled = false }
        var buffer = [UInt8](repeating: 0, count: 256 * 1024)
        while received.isEmpty {
            guard descriptor >= 0, !isBroken else { throw CleanRoomError.closed }
            if state.withLock({ $0.cancelled }) { closeNow(); throw CancellationError() }
            let remaining = ContinuousClock.now.duration(to: deadline)
            guard remaining > .zero else { closeNow(); throw CleanRoomError.timedOut("the helper's answer") }
            // In short slices, so cancellation is noticed.
            var pollfd = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let slice = Int32(min(250, remaining.components.seconds * 1000 + remaining.components.attoseconds / 1_000_000_000_000_000 + 1))
            let ready = poll(&pollfd, 1, slice)
            if ready < 0, errno == EINTR { continue }
            if ready < 0 { closeNow(); throw CleanRoomError.helper("poll failed: \(String(cString: strerror(errno)))") }
            if ready == 0 { continue }
            let count = Darwin.read(descriptor, &buffer, buffer.count)
            if count <= 0 { closeNow(); throw CleanRoomError.helper("the helper closed the connection") }
            do {
                received += try reassembler.feed(Data(buffer[0..<count]))
            } catch {
                closeNow()
                throw error
            }
        }
        return received.removeFirst()
    }

    private func closeNow() {
        state.withLock { $0.broken = true }
        if descriptor >= 0 {
            Darwin.close(descriptor)
            descriptor = -1
        }
    }
}

/// Opening the door: connect to the helper and wait for its `Ready`.
public enum HelperDoor {
    /// Connects to the helper's port and waits for `Ready`, retrying the connection until
    /// `deadline` while the guest boots. The returned connection is the room's door.
    @MainActor
    public static func open(_ vm: CleanRoom, port: UInt32, until deadline: ContinuousClock.Instant) async throws -> (DoorConnection, Door.Ready) {
        while true {
            try Task.checkCancellation()
            if vm.isStopped { throw CleanRoomError.stopped(vm.stopError.map { "\($0)" } ?? "the guest shut down before it was ready") }
            if let connection = try? await vm.connect(port: port) {
                // A duplicate the door owns: the connection object closes its own descriptor when it goes.
                let descriptor = dup(connection.fileDescriptor)
                connection.close()
                guard descriptor >= 0 else { throw CleanRoomError.helper("dup failed: \(String(cString: strerror(errno)))") }
                let door = DoorConnection(descriptor: descriptor)
                let remaining = ContinuousClock.now.duration(to: deadline)
                let frame: RawFrame<Door.FrameType>
                do {
                    frame = try await door.receive(timeout: max(remaining, .milliseconds(1)))
                } catch CleanRoomError.helper {
                    // The helper wasn't listening yet, or hung up: try again.
                    door.close()
                    guard ContinuousClock.now < deadline else { throw CleanRoomError.timedOut("the guest helper on vsock port \(port)") }
                    try await Task.sleep(for: .milliseconds(100))
                    continue
                } catch CleanRoomError.timedOut {
                    throw CleanRoomError.timedOut("the guest helper on vsock port \(port)")
                }
                switch frame.type {
                case .ready:
                    return (door, try frame.decode(Door.Ready.self))
                case .errorFrame:
                    door.close()
                    throw CleanRoomError.notReady((try? frame.decode(Door.ErrorFrame.self).message) ?? "an unreadable error")
                default:
                    door.close()
                    throw EnvelopeError.unexpectedFrame("\(frame.type)")
                }
            }
            guard ContinuousClock.now < deadline else { throw CleanRoomError.timedOut("the guest helper on vsock port \(port)") }
            try await Task.sleep(for: .milliseconds(100))
        }
    }
}
