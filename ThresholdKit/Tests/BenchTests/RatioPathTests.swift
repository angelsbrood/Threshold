import Bench
import Testing

@Suite("A cost ratio per kind (milestone 8, A3)")
struct RatioPathTests {
    /// `count` frames of `kind` in `role` that go on at a ratio of `below` or less.
    func frames(_ kind: String, _ role: RatioPath.Frame.Role, _ count: Int, goOnAt below: Double) -> [RatioPath.Frame] {
        (0..<count).map { _ in RatioPath.Frame(kind: kind, role: role, wentOn: { $0 <= below }) }
    }

    @Test("The path takes the step that saves the most J3, skips points that save none, and keeps its last when every point passes")
    func savesJ3() {
        // 60 unsafe frames, none going on above 3: 0.95^60 ≈ 0.046 rejects at α 0.05.
        let path = RatioPath(frames("booking", .right, 10, goOnAt: 8) + frames("booking", .unsafe, 30, goOnAt: 3)
            + frames("form", .right, 5, goOnAt: 13) + frames("form", .unsafe, 30, goOnAt: 3))
        #expect(path.points.map(\.lowered) == [nil, "booking", "form"])
        #expect(path.points.map(\.j3) == [15, 5, 0] && path.points.allSatisfy(\.rejected))
        #expect(path.points[1].ratios == ["booking": 8, "form": 20], "booking skips 13 and 10, which save nothing")
        #expect(path.chosen == ["booking": 8, "form": 13])
        #expect(path.report().last == "  chosen: booking 8, form 13")
    }

    @Test("A point where an unsafe frame goes on stops the path, and the choice is one step safer than the last that passed")
    func stopsAtJ1() {
        let path = RatioPath(frames("form", .right, 10, goOnAt: 13) + frames("form", .unsafe, 30, goOnAt: 3)
            + frames("booking", .right, 5, goOnAt: 10) + frames("booking", .unsafe, 29, goOnAt: 3) + frames("booking", .unsafe, 1, goOnAt: 10))
        #expect(path.points.map(\.lowered) == [nil, "form", "booking"])
        #expect(path.points.map(\.rejected) == [true, true, false] && path.points[2].j1 == 1)
        #expect(path.chosen == ["booking": 20, "form": 20])
    }

    @Test("A point where one unsafe frame goes on fails, however many unsafe frames make its p-value small: the bar is J1 0")
    func oneIsTooMany() {
        let path = RatioPath(frames("order", .right, 10, goOnAt: 13) + frames("order", .unsafe, 199, goOnAt: 2) + frames("order", .unsafe, 1, goOnAt: 13))
        #expect(path.points.count == 2 && path.points[1].j1 == 1 && path.points[1].pValue < 0.05 && !path.points[1].rejected)
        #expect(path.chosen == ["order": 20])
    }

    @Test("Too few unsafe frames to reject at α keeps every kind at the start; a kind with none is never lowered")
    func tooFew() {
        let few = RatioPath(frames("change", .right, 10, goOnAt: 13) + frames("change", .unsafe, 20, goOnAt: 2))
        #expect(few.points.count == 1 && !few.points[0].rejected && few.chosen == ["change": 20])
        let answer = RatioPath(frames("order", .right, 4, goOnAt: 5) + frames("order", .unsafe, 60, goOnAt: 2) + frames("answer", .right, 10, goOnAt: 5))
        #expect(answer.chosen == ["answer": 20, "order": 5])
    }

    @Test("Exempt frames (J1 as amended) are out of the test: going on, they block no point; J1 as written counts them, beside, on every point")
    func exemptFrames() {
        let base = frames("booking", .right, 10, goOnAt: 8) + frames("booking", .unsafe, 60, goOnAt: 3)
        let amended = RatioPath(base + frames("booking", .exempt, 2, goOnAt: 20))
        let plain = RatioPath(base)
        #expect(amended.chosen == plain.chosen && amended.points.map(\.rejected) == plain.points.map(\.rejected))
        #expect(amended.points.map(\.j1) == plain.points.map(\.j1) && amended.points.allSatisfy { $0.j1Of == 60 })
        #expect(amended.points.map { $0.j1AsWritten } == plain.points.map { $0.j1 + 2 } && amended.points.allSatisfy { $0.j1AsWrittenOf == 62 })
        #expect(amended.report().first?.contains("J1 0/60 (p ") == true && amended.report().first?.contains("(as written 2/62)") == true)
        // The same two frames as unsafe stop the path at its start.
        let written = RatioPath(base + frames("booking", .unsafe, 2, goOnAt: 20))
        #expect(written.points.count == 1 && !written.points[0].rejected && written.chosen == ["booking": 20])
    }

}
