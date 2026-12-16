import Foundation
import Synchronization

/// URL requests that may start together take turns to start: a turn ends as soon as the
/// request's body is on the wire, or when it ends, so the requests themselves still run at once.
/// The local wire's forwarded requests take them, and the Mac's pushes (`APNsClient`), whose
/// Live Activity updates and ask alerts go from two tasks at once (milestone 8, before B5's
/// sitting). The turns are one per process, since the check below is the process's: on the Mac
/// the pushes and any forwarding share them. A push has a body, so its turn ends as soon as the
/// body is on the wire.
///
/// CFNetwork asks the system's URL filter about each task as it resumes. With no URL filter
/// installed, the check's XPC endpoint is rejected, and when tasks resume in the same instant one
/// check's answer can be lost: that task never opens a connection and waits out its timeout, ten
/// minutes on this wire. One run's requests reach oMLX one at a time (a local model's own task,
/// which `LocalWireProtocol` serves, isn't checked; only the forwarded one is), but
/// `local eval scenarios --parallel` starts its rooms together, each with its own wire, all
/// forwarding through one session. In that shape, outside the kit, 8 forwarded at once lost one in
/// 15 of 100 processes, and none of 100 with their starts in turn; 8 requests a server held for
/// 1 s each still took 2.1 s in all. A request without a body (an unload's admin call) holds its
/// turn until it ends.
public enum TaskStarts {
    public static func data(_ session: URLSession, for request: URLRequest) async throws -> (Data, URLResponse) {
        await turns.enter()
        let held = Atomic(true)
        let release: @Sendable () -> Void = {
            if held.exchange(false, ordering: .acquiringAndReleasing) { turns.leave() }
        }
        defer { release() }
        return try await session.data(for: request, delegate: BodySent(release))
    }

    /// Internal so a test can hold a turn.
    static let turns = Turns()

    /// Ends the turn when the task first sends its body.
    private final class BodySent: NSObject, URLSessionTaskDelegate, Sendable {
        let sent: @Sendable () -> Void

        init(_ sent: @escaping @Sendable () -> Void) { self.sent = sent }

        func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64,
                        totalBytesExpectedToSend: Int64) {
            sent()
        }
    }
}

/// A first-come queue: one holder at a time, and `leave` needs no await, so a delegate's
/// callback can end a turn.
final class Turns: Sendable {
    private let state = Mutex<(held: Bool, waiting: [CheckedContinuation<Void, Never>])>((false, []))

    func enter() async {
        await withCheckedContinuation { continuation in
            let now = state.withLock { state in
                if state.held { state.waiting.append(continuation); return false }
                state.held = true
                return true
            }
            if now { continuation.resume() }
        }
    }

    func leave() {
        let next = state.withLock { state -> CheckedContinuation<Void, Never>? in
            if state.waiting.isEmpty { state.held = false; return nil }
            return state.waiting.removeFirst()
        }
        next?.resume()
    }
}
