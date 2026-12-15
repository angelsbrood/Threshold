import Foundation

/// One run at a time, in the order they asked (the person, 2026-12-05: the iPhone's tasks and
/// the Mac's development switch take turns). A waiter that's cancelled leaves the line, and
/// the one after it moves up.
public actor RunQueue {
    private var busy = false
    private var waiting: [(id: UUID, turn: CheckedContinuation<Void, any Error>)] = []

    public init() {}

    /// Returns when it's the caller's turn; throws `CancellationError` if the caller is
    /// cancelled while it waits. Every return must be matched by a `release()`. `onWait` is
    /// called once the caller is in line behind another run, and never when its turn is at once
    /// (milestone 8, B1: a phone task's card then says it waits its turn).
    public func acquire(onWait: (@Sendable () -> Void)? = nil) async throws {
        guard busy else {
            busy = true
            return
        }
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (turn: CheckedContinuation<Void, any Error>) in
                if Task.isCancelled {
                    turn.resume(throwing: CancellationError())
                } else {
                    waiting.append((id, turn))
                    onWait?()
                }
            }
        } onCancel: {
            Task { await self.leave(id) }
        }
    }

    /// The caller's run is over: the next in line goes.
    public func release() {
        if waiting.isEmpty {
            busy = false
        } else {
            waiting.removeFirst().turn.resume()
        }
    }

    /// How many wait.
    public var count: Int {
        waiting.count
    }

    private func leave(_ id: UUID) {
        guard let index = waiting.firstIndex(where: { $0.id == id }) else { return }
        waiting.remove(at: index).turn.resume(throwing: CancellationError())
    }
}
