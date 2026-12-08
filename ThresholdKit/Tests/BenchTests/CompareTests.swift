import Bench
import Stats
import Testing

/// The paired comparison (milestone 5, item 5): two passes' outcomes paired by id.
@Suite("Comparison")
struct CompareTests {
    typealias Outcome = Comparison.Outcome

    @Test("Items pair by id, whatever order each pass holds them in; an item in one pass only is left out and counted")
    func pairsById() {
        let a = [Outcome("c1", true), Outcome("c2", false), Outcome("c3", true), Outcome("c4", true), Outcome("x", true)]
        let b = [Outcome("c4", false), Outcome("c3", true), Outcome("c2", true), Outcome("c1", false), Outcome("y", false)]
        let row = Comparison.run([Comparison.Primary("success", yesIsGood: true, a: a, b: b)])[0]
        #expect(row.pairs == 4 && row.aYes == 3 && row.bYes == 2)
        #expect(row.onlyA == 2 && row.onlyB == 1)
        #expect(row.unpairedA == 1 && row.unpairedB == 1)
        #expect(row.p == Stats.mcNemar(2, 1) && row.p == 1)
        // Only the discordant pairs count: five both right and six the first's alone.
        let ids = (1...11).map { "t\($0)" }
        let tied = Comparison.run([Comparison.Primary("B2", yesIsGood: true, a: ids.map { Outcome($0, true) },
                                                      b: ids.map { Outcome($0, Int($0.dropFirst())! <= 5) })])[0]
        #expect(tied.aYes == 11 && tied.bYes == 5 && tied.onlyA == 6 && tied.onlyB == 0)
        #expect(tied.p == Stats.mcNemar(6, 0) && abs(tied.p - 2.0 / 64) < 1e-12)
    }

    @Test("McNemar's p is on the discordant pairs, Holm's across the primaries; the arm ahead follows which way is better")
    func holm() {
        let ids = (1...10).map { "f\($0)" }
        let same = ids.map { Outcome($0, true) }
        let j1 = Comparison.Primary("J1", yesIsGood: false, a: ids.map { Outcome($0, true) }, b: ids.map { Outcome($0, false) })
        let right = Comparison.Primary("right", yesIsGood: true, a: same, b: same)
        let rows = Comparison.run([right, j1])
        #expect(rows[0].p == 1 && rows[0].onlyA == 0 && rows[0].onlyB == 0)
        #expect(rows[1].p == Stats.mcNemar(10, 0) && rows[1].p == 2.0 / 1024)
        #expect(rows.map(\.adjusted) == Stats.holm([1, 2.0 / 1024]) && rows[1].adjusted == 4.0 / 1024)
        let report = Comparison.report(rows)
        #expect(report.contains { $0.contains("Holm 0.0039: b is ahead at 0.05") })
        #expect(report.contains { $0.contains("Holm 1.0000: no difference shown") })
        let better = Comparison.report(Comparison.run([Comparison.Primary("success", yesIsGood: true, a: j1.a, b: j1.b)]))
        #expect(better.contains { $0.contains("a is ahead at 0.05") })
    }
}
