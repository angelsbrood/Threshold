import Foundation
import Orchestrator
import Synchronization
import Testing

/// One run at a time (work item 7): the iPhone's tasks and the development switch's runs
/// take turns, in the order they asked, and a waiter that's cancelled leaves the line. Each
/// wait on a waiter is bounded: one that's never let go fails the test rather than hanging it.
struct RunQueueTests {
    @Test func runsTakeTurnsInTheOrderTheyAsked() async throws {
        let queue = RunQueue()
        let log = Mutex<[Int]>([])
        let active = Mutex((now: 0, most: 0))
        try await queue.acquire()
        var runs: [Task<Void, any Error>] = []
        for index in 1...3 {
            runs.append(Task {
                try await queue.acquire()
                active.withLock { $0.now += 1; $0.most = max($0.most, $0.now) }
                try? await Task.sleep(for: .milliseconds(20))
                log.withLock { $0.append(index) }
                active.withLock { $0.now -= 1 }
                await queue.release()
            })
            #expect(await until { await queue.count == index }, "run \(index) waits its turn")
        }
        #expect(log.withLock { $0 }.isEmpty, "none starts while the first runs")
        await queue.release()
        for run in runs {
            #expect(await ending(of: run) == .returned)
        }
        #expect(log.withLock { $0 } == [1, 2, 3])
        #expect(active.withLock { $0.most } == 1, "never two at once")
    }

    /// A caller told when it waits its turn (milestone 8, B1: its card then says so): never when
    /// its turn is at once, and once, after it's in line, when another run goes first.
    @Test func aWaiterIsToldOnceItWaitsAndOnlyThen() async throws {
        let queue = RunQueue()
        let told = Mutex<[Int]>([])
        try await queue.acquire(onWait: { told.withLock { $0.append(0) } })
        #expect(told.withLock { $0 }.isEmpty, "a turn at once tells nothing")
        let second = Task {
            try await queue.acquire(onWait: { told.withLock { $0.append(1) } })
        }
        #expect(await until { await queue.count == 1 })
        #expect(told.withLock { $0 } == [1], "the waiter was told once it was in line")
        await queue.release()
        #expect(await ending(of: second) == .returned)
        #expect(told.withLock { $0 } == [1])
        await queue.release()
    }

    @Test func aCancelledWaiterLeavesTheLineAndTheNextMovesUp() async throws {
        let queue = RunQueue()
        try await queue.acquire()
        let first = Task { try await queue.acquire() }
        #expect(await until { await queue.count == 1 })
        let second = Task { try await queue.acquire() }
        #expect(await until { await queue.count == 2 })

        first.cancel()
        #expect(await ending(of: first) == .cancelled)
        #expect(await until { await queue.count == 1 }, "the cancelled waiter left the line")

        await queue.release()
        #expect(await ending(of: second) == .returned, "the next in line moved up")
        #expect(await queue.count == 0)
        await queue.release()
        let again = Task { try await queue.acquire() }
        #expect(await ending(of: again) == .returned, "the queue is free again")
        await queue.release()
    }

    @Test func aWaiterCancelledBeforeItAsksNeverWaits() async throws {
        let queue = RunQueue()
        try await queue.acquire()
        let late = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await queue.acquire()
        }
        #expect(await ending(of: late) == .cancelled)
        #expect(await queue.count == 0)
        await queue.release()
    }

    @Test func aFreeQueueStartsAtOnce() async throws {
        let queue = RunQueue()
        try await queue.acquire()
        await queue.release()
        try await queue.acquire()
        #expect(await queue.count == 0)
        await queue.release()
    }

    private enum Ending: Equatable {
        case returned
        case cancelled
        case threw
        /// Still waiting after the bound: never let go.
        case waiting
    }

    /// How `task` ended, or `.waiting` after `seconds`. A waiter that's never resumed doesn't
    /// answer cancellation, so this races it with a timer and leaves it behind if it loses.
    private func ending(of task: Task<Void, any Error>, within seconds: Double = 5) async -> Ending {
        let answer = Mutex<CheckedContinuation<Ending, Never>?>(nil)
        return await withCheckedContinuation { continuation in
            answer.withLock { $0 = continuation }
            Task {
                let ending: Ending = switch await task.result {
                case .success: .returned
                case .failure(let error): error is CancellationError ? .cancelled : .threw
                }
                answer.withLock { $0?.resume(returning: ending); $0 = nil }
            }
            Task {
                try? await Task.sleep(for: .seconds(seconds))
                answer.withLock { $0?.resume(returning: .waiting); $0 = nil }
            }
        }
    }

    private func until(_ seconds: Double = 5, _ condition: () async -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while ContinuousClock.now < deadline {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return await condition()
    }
}
