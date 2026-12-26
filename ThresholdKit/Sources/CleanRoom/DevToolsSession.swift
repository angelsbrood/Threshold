import Darwin
import Envelope
import Foundation
import Synchronization

public enum DevToolsError: Error, Sendable, Equatable, CustomStringConvertible {
    /// Chromium answered with an error. Its `data` field is never kept: it can echo parameters.
    case protocolError(method: String, code: Int, message: String)
    case timedOut(method: String, after: Duration)
    /// The session is closed, and why.
    case closed(String)

    public var description: String {
        switch self {
        case .protocolError(let method, let code, let message): "\(method): Chromium refused it (\(code)): \(message)"
        case .timedOut(let method, let after): "\(method): no answer within \(after)"
        case .closed(let why): "the DevTools session is closed: \(why)"
        }
    }
}

/// The host's end of the DevTools relay (`Envelope`'s `DevTools`): commands with ids, their
/// answers matched by id, events, and flattened target sessions. Commands may overlap,
/// and each has its own timeout. A command that times out fails alone, and the session
/// stays open: its answer, if it ever comes, is dropped. Closing fails whatever is pending.
///
/// After the handoff, parameters and results carry the person's values, so the session's
/// log holds only each command's method, target session, timing and outcome.
public final class DevToolsSession: Sendable {
    public struct Event: Sendable {
        public let method: String
        public let params: JSONValue
        /// The flattened target session it came from, or nil for the browser's own.
        public let session: String?
        public let received: Date
    }

    /// One command, as the log records it. Never its parameters or its result.
    public struct LogEntry: Sendable, Equatable, Codable {
        public enum Outcome: Sendable, Equatable, Codable {
            case answered
            /// Chromium's error code and message.
            case refused(code: Int, message: String)
            case timedOut
            case cancelled
            case closed
            /// The command couldn't be sent (too large, say).
            case notSent
        }

        public let method: String
        public let session: String?
        public let sent: Date
        public let milliseconds: Int
        public let outcome: Outcome
    }

    /// A target, as `Target.getTargets` lists it.
    public struct Target: Sendable, Equatable {
        public let id: String
        public let type: String
        public let url: String
        public let title: String
        public let attached: Bool
    }

    private struct Pending {
        let method: String
        let session: String?
        let sent: Date
        let started: ContinuousClock.Instant
        var continuation: CheckedContinuation<JSONValue, any Error>?
        /// The outcome, when it came before the continuation was in place.
        var early: Result<JSONValue, any Error>?
    }

    private struct State {
        var nextID: Int
        var pending: [Int: Pending] = [:]
        var subscribers: [UUID: AsyncStream<Event>.Continuation] = [:]
        var closed: DevToolsError?
        var log: [LogEntry] = []
        var events = 0
        var strays = 0
    }

    private let descriptor: Int32
    private let watch: TrafficWatch?
    private let writes = DispatchQueue(label: "threshold.devtools.write")
    private let state: Mutex<State>

    /// Takes ownership of `descriptor`, a connection to the relay. Ids start at a random
    /// point, so a reply meant for an earlier connection's command can't be taken for one
    /// of this session's.
    /// `watch`, if given, sees every frame as it's sent.
    public init(descriptor: Int32, firstID: Int = Int.random(in: 1...(1 << 30)), watch: TrafficWatch? = nil) {
        self.descriptor = descriptor
        self.watch = watch
        state = Mutex(State(nextID: firstID))
        Socket.noSigPipe(descriptor)
        Thread.detachNewThread { [self] in readLoop() }
    }

    deinit {
        Darwin.close(descriptor)
    }

    /// Commands answered, refused, timed out or abandoned so far, in the order they ended.
    public var log: [LogEntry] { state.withLock { $0.log } }
    /// Events received so far.
    public var eventCount: Int { state.withLock { $0.events } }
    /// Answers that matched no waiting command: late, or meant for an earlier connection.
    public var strayAnswers: Int { state.withLock { $0.strays } }
    /// Why the session closed, or nil while it's open.
    public var closedReason: DevToolsError? { state.withLock { $0.closed } }

    /// Sends one command and waits for its answer. `session` sends it to a flattened target
    /// session instead of the browser.
    @discardableResult
    public func send(_ method: String, _ params: JSONValue = [:], session: String? = nil, timeout: Duration = .seconds(30)) async throws -> JSONValue {
        let id = try state.withLock { state throws(DevToolsError) -> Int in
            if let closed = state.closed { throw closed }
            let id = state.nextID
            state.nextID += 1
            state.pending[id] = Pending(method: method, session: session, sent: Date(), started: .now)
            return id
        }
        var message: [String: JSONValue] = ["id": .int(id), "method": .string(method), "params": params]
        if let session { message["sessionId"] = .string(session) }
        let frame: Data
        do {
            frame = try DevTools.frame(JSONEncoder().encode(JSONValue.object(message)))
        } catch {
            state.withLock { state in
                if let pending = state.pending.removeValue(forKey: id) { state.log.append(Self.entry(pending, .notSent)) }
            }
            throw error
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let early = state.withLock { state -> Result<JSONValue, any Error>? in
                    guard var pending = state.pending[id] else { return .failure(DevToolsError.closed("lost track of \(method)")) }
                    if let early = pending.early {
                        state.pending[id] = nil
                        return early
                    }
                    pending.continuation = continuation
                    state.pending[id] = pending
                    return nil
                }
                if let early {
                    continuation.resume(with: early)
                    return
                }
                writes.async { [self] in
                    watch?.observe(frame)
                    let sent = frame.withUnsafeBytes { Socket.write(descriptor, $0.baseAddress!, count: $0.count) }
                    if !sent { close(because: "the connection to the relay broke while sending") }
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout.timeInterval) { [weak self] in
                    self?.finish(id, .failure(DevToolsError.timedOut(method: method, after: timeout)), outcome: .timedOut)
                }
            }
        } onCancel: {
            finish(id, .failure(CancellationError()), outcome: .cancelled)
        }
    }

    /// Every event from now on, until the session closes.
    public func events() -> AsyncStream<Event> {
        let (stream, continuation) = AsyncStream.makeStream(of: Event.self)
        let key = UUID()
        let open = state.withLock { state -> Bool in
            guard state.closed == nil else { return false }
            state.subscribers[key] = continuation
            return true
        }
        guard open else {
            continuation.finish()
            return stream
        }
        continuation.onTermination = { [weak self] _ in
            _ = self?.state.withLock { $0.subscribers.removeValue(forKey: key) }
        }
        return stream
    }

    /// Starts listening for an event now, before the command that causes it is sent.
    /// `wait` then returns the first that matches.
    public func expect(_ method: String, session: String? = nil) -> Expectation {
        Expectation(stream: events(), method: method, session: session, owner: self)
    }

    public struct Expectation: Sendable {
        fileprivate let stream: AsyncStream<Event>
        fileprivate let method: String
        fileprivate let session: String?
        fileprivate let owner: DevToolsSession

        public func wait(timeout: Duration = .seconds(30)) async throws -> Event {
            let (stream, method, session, owner) = (stream, method, session, owner)
            return try await withThrowingTaskGroup(of: Event.self) { group in
                group.addTask {
                    for await event in stream where event.method == method && (session == nil || event.session == session) {
                        return event
                    }
                    try Task.checkCancellation()
                    throw owner.closedReason ?? DevToolsError.closed("the events ended")
                }
                group.addTask {
                    try await Task.sleep(for: timeout)
                    throw DevToolsError.timedOut(method: method, after: timeout)
                }
                defer { group.cancelAll() }
                return try await group.next()!
            }
        }
    }

    /// The browser's targets: pages, workers, DevTools front ends and the rest. The filter is the protocol's own default, said
    /// each time: where a request says none, Chromium takes the one the session's target discovery was turned on with, and a hold
    /// that hears of service workers alone listed no page at all (found in whole runs, 2026-12-25).
    public func targets() async throws -> [Target] {
        let every: JSONValue = [["type": "browser", "exclude": true], ["type": "tab", "exclude": true], [:]]
        let infos = try await send("Target.getTargets", ["filter": every])["targetInfos"]?.array ?? []
        return infos.compactMap { info in
            guard let id = info["targetId"]?.string, let type = info["type"]?.string else { return nil }
            return Target(id: id, type: type, url: info["url"]?.string ?? "", title: info["title"]?.string ?? "", attached: info["attached"]?.bool ?? false)
        }
    }

    /// Attaches to a target with a flattened session, and returns the session's id.
    public func attach(to target: String, timeout: Duration = .seconds(30)) async throws -> String {
        let result = try await send("Target.attachToTarget", ["targetId": .string(target), "flatten": true], timeout: timeout)
        guard let session = result["sessionId"]?.string else {
            throw DevToolsError.closed("Target.attachToTarget answered without a session id")
        }
        return session
    }

    /// Closes the session. Every pending command fails, and so does every later one.
    public func close() {
        close(because: "closed by the host")
    }

    // MARK: - Internals

    private func finish(_ id: Int, _ result: Result<JSONValue, any Error>, outcome: LogEntry.Outcome) {
        let continuation = state.withLock { state -> CheckedContinuation<JSONValue, any Error>? in
            // A command ends once: the first of its answer, its timeout, a cancel or the close.
            guard var pending = state.pending[id], pending.early == nil else { return nil }
            state.log.append(Self.entry(pending, outcome))
            guard let continuation = pending.continuation else {
                // Not waiting yet: `send` picks this up when it is.
                pending.early = result
                state.pending[id] = pending
                return nil
            }
            state.pending[id] = nil
            return continuation
        }
        continuation?.resume(with: result)
    }

    private static func entry(_ pending: Pending, _ outcome: LogEntry.Outcome) -> LogEntry {
        LogEntry(
            method: pending.method,
            session: pending.session,
            sent: pending.sent,
            milliseconds: pending.started.duration(to: .now).milliseconds,
            outcome: outcome
        )
    }

    private func close(because why: String) {
        close(with: .closed(why))
    }

    private func close(with error: DevToolsError) {
        let (ids, subscribers) = state.withLock { state -> ([Int], [AsyncStream<Event>.Continuation]) in
            guard state.closed == nil else { return ([], []) }
            state.closed = error
            let subscribers = Array(state.subscribers.values)
            state.subscribers = [:]
            return (Array(state.pending.keys), subscribers)
        }
        for id in ids { finish(id, .failure(error), outcome: .closed) }
        for subscriber in subscribers { subscriber.finish() }
        // Wakes the reader. The descriptor itself is closed when the session goes.
        shutdown(descriptor, SHUT_RDWR)
    }

    private func readLoop() {
        // Door frames aren't in the relay's vocabulary: the reassembler throws on them.
        var reassembler = FrameReassembler<DevTools.FrameType>()
        var buffer = [UInt8](repeating: 0, count: 256 * 1024)
        while true {
            let count = Darwin.read(descriptor, &buffer, buffer.count)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else {
                close(because: count == 0 ? "the relay closed the connection" : "read failed: \(String(cString: strerror(errno)))")
                return
            }
            let frames: [RawFrame<DevTools.FrameType>]
            do {
                frames = try reassembler.feed(Data(buffer[0..<count]))
            } catch {
                close(because: "the relay broke the protocol: \(error)")
                return
            }
            for frame in frames {
                switch frame.type {
                case .devtools:
                    guard let message = try? JSONDecoder().decode(JSONValue.self, from: frame.body), case .object = message else {
                        close(because: "the relay sent a DevTools message that isn't a JSON object")
                        return
                    }
                    receive(message)
                case .errorFrame:
                    let text = (try? frame.decode(DevTools.ErrorFrame.self).message) ?? "an unreadable error"
                    close(because: "the relay: \(text)")
                    return
                }
            }
        }
    }

    private func receive(_ message: JSONValue) {
        if let id = message["id"]?.int {
            let method = state.withLock { state -> String? in
                guard let pending = state.pending[id], pending.early == nil else {
                    state.strays += 1
                    return nil
                }
                return pending.method
            }
            guard let method else { return }
            if let error = message["error"] {
                let code = error["code"]?.int ?? 0
                let text = error["message"]?.string ?? "no message"
                finish(id, .failure(DevToolsError.protocolError(method: method, code: code, message: text)), outcome: .refused(code: code, message: text))
            } else {
                finish(id, .success(message["result"] ?? [:]), outcome: .answered)
            }
        } else if let method = message["method"]?.string {
            let event = Event(method: method, params: message["params"] ?? [:], session: message["sessionId"]?.string, received: Date())
            let subscribers = state.withLock { state in
                state.events += 1
                return Array(state.subscribers.values)
            }
            for subscriber in subscribers { subscriber.yield(event) }
        }
    }
}

extension Duration {
    var timeInterval: TimeInterval {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }

    var milliseconds: Int {
        Int(components.seconds) * 1000 + Int(components.attoseconds / 1_000_000_000_000_000)
    }
}
