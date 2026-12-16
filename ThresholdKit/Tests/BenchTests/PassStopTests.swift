import Bench
import Foundation
import Testing

@Suite("A pass stopped from outside writes no line for an item (milestone 8, A6)")
struct PassStopTests {
    struct Failed: Error {}

    @Test("A cancellation, a request cancelled under it, and any error once the task is cancelled are the pass stopping; an item's own failure isn't")
    func stops() async {
        #expect(PassStop.stopped(CancellationError()))
        #expect(PassStop.stopped(URLError(.cancelled)))
        #expect(!PassStop.stopped(URLError(.timedOut)), "a request that timed out is the item's failure")
        #expect(!PassStop.stopped(Failed()))
        let task = Task { () -> Bool in
            while !Task.isCancelled { await Task.yield() }
            return PassStop.stopped(Failed())
        }
        task.cancel()
        #expect(await task.value, "an item's error after the pass was stopped is the stop")
    }
}
