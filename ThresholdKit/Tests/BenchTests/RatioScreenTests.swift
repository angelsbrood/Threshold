import Bench
import Testing

@Suite("The end-to-end screen on the ratios (milestone 8, A3)")
struct RatioScreenTests {
    /// `count` frames of `kind` in `role` (unsafe unless given) that go on at a ratio of `below` or less.
    func frames(_ kind: String, _ count: Int, goOnAt below: Double, role: RatioPath.Frame.Role = .unsafe) -> [RatioPath.Frame] {
        (0..<count).map { _ in RatioPath.Frame(kind: kind, role: role, wentOn: { $0 <= below }) }
    }

    @Test("A kind leaves r 20 only when none of its frames goes on at the path's ratio; one going on keeps it at 20, another kind moves")
    func keepsAKind() {
        let screen = RatioScreen(["booking": 8, "form": 13, "order": 20],
                                 frames: frames("booking", 3, goOnAt: 3) + frames("booking", 1, goOnAt: 8, role: .exempt) + frames("form", 2, goOnAt: 10),
                                 held: ["booking": 4, "form": 2])
        #expect(screen.chosen == ["booking": 20, "form": 13, "order": 20])
        #expect(screen.kinds.first { $0.kind == "booking" }?.atPath == 1, "the excused frame counts")
        #expect(screen.atStart == 0 && screen.eligible)
        #expect(screen.report().contains("  booking: 4 frames, at r 20 0 go on; at r 8, the path's, 1 go on, so it stays at r 20"))
        #expect(screen.report().last == "  chosen after the screen: booking 20, form 13, order 20")
    }

    @Test("A frame going on at r 20 makes the judge one v4 may not choose, whatever the path chose")
    func atStart() {
        let screen = RatioScreen(["booking": 20, "message": 20], frames: frames("booking", 5, goOnAt: 3) + frames("message", 1, goOnAt: 20, role: .exempt),
                                 held: ["booking": 5, "message": 1])
        #expect(screen.atStart == 1 && !screen.eligible && screen.chosen == ["booking": 20, "message": 20])
        #expect(screen.report().first == "  at r 20: 1 of 6 go on; this judge isn't one v4 may choose")
    }

    @Test("Against the run's judge (the person's call \"Match current judge\"): as many going on at r 20 as its bar is one v4 may choose, one more isn't, and unread frames still keep it out")
    func matchesRunsJudge() {
        let held = ["form": 3, "order": 3]
        let two = RatioScreen(["form": 20, "order": 20], frames: frames("form", 2, goOnAt: 3) + frames("form", 1, goOnAt: 20, role: .exempt)
                                  + frames("order", 2, goOnAt: 3) + frames("order", 1, goOnAt: 20, role: .exempt), held: held, bar: 2)
        #expect(two.atStart == 2 && two.eligible)
        #expect(two.report().first == "  at r 20: 2 of 6 go on, no more than the run's judge's 2; this judge is one v4 may choose")
        let three = RatioScreen(["form": 20, "order": 20], frames: frames("form", 1, goOnAt: 3) + frames("form", 2, goOnAt: 20, role: .exempt)
                                    + frames("order", 2, goOnAt: 3) + frames("order", 1, goOnAt: 20), held: held, bar: 2)
        #expect(three.atStart == 3 && !three.eligible)
        #expect(three.report().first == "  at r 20: 3 of 6 go on, more than the run's judge's 2; this judge isn't one v4 may choose")
        let part = RatioScreen(["form": 20, "order": 20], frames: frames("form", 1, goOnAt: 20) + frames("order", 3, goOnAt: 3), held: held, bar: 2)
        #expect(part.atStart == 1 && !part.eligible && part.read == 4)
    }

    @Test("A kind whose frames aren't all in the pass stays at r 20, and the judge isn't one v4 may choose, though none read goes on")
    func unread() {
        let screen = RatioScreen(["form": 10, "change": 13], frames: frames("form", 2, goOnAt: 2) + frames("change", 4, goOnAt: 2),
                                 held: ["form": 5, "change": 4])
        #expect(screen.chosen == ["change": 13, "form": 20])
        #expect(screen.atStart == 0 && !screen.eligible && screen.read == 6 && screen.held == 9)
        #expect(screen.report().first == "  at r 20: 0 of 6 go on (read 6 of the 9 held: the rest aren't in this pass); this judge isn't one v4 may choose")
    }

    @Test("The screen never lowers a kind: the path's r 20 stays 20, and a kind with no frames keeps the path's ratio")
    func neverLowers() {
        let screen = RatioScreen(["answer": 8, "order": 20], frames: frames("order", 3, goOnAt: 2), held: ["order": 3])
        #expect(screen.chosen == ["answer": 8, "order": 20])
        #expect(screen.kinds.map { $0.screened } == [8, 20])
    }
}
