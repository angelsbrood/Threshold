@testable import Bench
import Foundation
import Local
import Testing

/// Milestone 9, D: the labelled periods, and how their question's scores are read.
struct PeriodSetTests {
    static let calendar = Grounding.calendar(in: TimeZone(identifier: "America/Los_Angeles")!)

    @Test("The development periods load, half wanted whole and half any time in them, and each is one a run asks about")
    func set() async throws {
        let (today, cases) = try PeriodCase.set(Data(contentsOf: AskSetTests.development.appending(path: "dev/whole-or-any.json")), calendar: Self.calendar)
        #expect(cases.count == 48 && cases.count(where: \.whole) == 24 && Set(cases.map(\.ask)).count == 48)
        for one in cases {
            let settled = try await ScriptedPeriodReader().settled(one.kept(today: today, calendar: Self.calendar), ask: one.ask, notes: one.notes, today: today, calendar: Self.calendar)
            #expect(settled.asked == 1, "\(one.id)")
        }
    }

    @Test("A set is refused with an id twice, or a period code doesn't find in the words")
    func refused() throws {
        func set(_ id: String = "b", value: String = "2026-12-14 to 2026-12-18") -> Data {
            func one(_ id: String, _ value: String) -> String {
                #"{"id":"\#(id)","ask":"Hire a boat from 14 December to 18 December","notes":[],"whole":true,"fact":{"label":"Hire","relation":"within","type":"window","value":"\#(value)","source":"ask"}}"#
            }
            return Data(#"{"today":"2026-12-09","cases":[\#(one("a", "2026-12-14 to 2026-12-18")),\#(one(id, value))]}"#.utf8)
        }
        #expect(try PeriodCase.set(set(), calendar: Self.calendar).cases.count == 2)
        for bad in [set("a"), set(value: "2026-12-14 to 2026-12-21")] { #expect(throws: PeriodCase.Unusable.self) { try PeriodCase.set(bad, calendar: Self.calendar) } }
    }

    @Test("The report counts what's split on each side of the line, and names what's on the wrong one")
    func report() {
        func line(_ id: String, _ whole: Bool, _ score: Double?) -> PeriodLine {
            var line = PeriodLine(PeriodCase(id: id, ask: "", notes: [], fact: WrittenFact(label: "", relation: .within, type: .window, value: ""), whole: whole))
            line.score = score
            line.error = score == nil ? "x" : nil
            return line
        }
        let said = PeriodReport.lines([line("a", true, 0.9), line("b", true, 0.3), line("c", false, 0.6), line("d", false, 0.1), line("e", true, nil)], line: 0.5).joined(separator: "\n")
        #expect(said.contains("periods: 5, errors 1") && said.contains("wanted whole, and split: 1 of 2") && said.contains("any time in it, and split all the same: 1 of 2"))
        #expect(said.contains("on the wrong side: 2\n  b: whole, 0.300\n  c: any time, 0.600") && said.contains("0.20  whole 2 of 2, any time 1 of 2"))
    }
}
