import Foundation
import Testing
@testable import Local

/// What a text says of a day, by the words beside it (milestone 9, D). Today is Wednesday 9 December 2026.
struct SaidTests {
    private static let today = Grounding.calendar.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 12))!

    typealias Row = (type: WrittenFact.ValueType, relation: WrittenFact.Relation, value: String, ask: String)

    private static func fact(_ row: Row) -> WrittenFact { WrittenFact(label: "Label", relation: row.relation, type: row.type, value: row.value) }

    /// Whether the first of `rows`' facts is kept, the others written beside it.
    private static func isKept(_ row: Row, beside others: [Row] = []) -> Bool {
        Grounding.ground([fact(row)] + others.map(fact), ask: row.ask, notes: [], today: today).kept.contains { $0.fact.type == row.type && $0.fact.value == row.value }
    }

    private static func check(_ found: [Row], _ not: [Row]) {
        for row in found { #expect(isKept(row), "\(row.value) in \(row.ask)") }
        for row in not { #expect(!isKept(row), "\(row.value) in \(row.ask)") }
    }

    @Test("A day the words beside its name move is that day, exactly, and no longer the nearer one")
    func movedDays() {
        Self.check([
            (.date, .equal, "2026-12-19", "Our party is a week on Saturday"), (.date, .equal, "2026-12-19", "Saturday week, please"), (.date, .equal, "2026-12-26", "a fortnight on Saturday"),
            (.date, .equal, "2026-12-28", "two weeks from Monday"), (.date, .equal, "2026-12-11", "the day after tomorrow"), (.date, .equal, "2026-12-07", "It broke the day before yesterday"),
            (.date, .equal, "2026-12-17", "a week tomorrow"), (.date, .equal, "2026-12-19", "exactly ten days from today"), (.date, .atMost, "2026-12-10", "the day before Friday"),
            (.date, .equal, "2026-12-05", "last Saturday's match"), (.date, .equal, "2027-01-02", "the first Saturday of next month"), (.date, .equal, "2027-03-26", "the last Friday in March"),
            // Nothing moves it here: how often, how long from, and the last one of something.
            (.date, .equal, "2026-12-12", "once a week on Saturday"), (.date, .equal, "2026-12-12", "a van for a week from Saturday"), (.date, .equal, "2026-12-12", "on Saturday, for a week"),
            (.date, .equal, "2026-12-12", "the last Saturday before we fly"), (.date, .equal, "2026-12-12", "next Saturday"), (.date, .equal, "2026-12-19", "next Saturday"),
            (.date, .equal, "2026-12-12", "Our party is a week on Saturday, so come this Saturday"), (.date, .equal, "2026-12-19", "a table for 4 a week on Saturday"), (.date, .equal, "2026-12-12", "three times a week on Saturday"),
            (.date, .equal, "2026-12-14", "a van for a week Monday to Sunday"), (.date, .equal, "2026-12-12", "our last Saturday here"), (.date, .equal, "2026-12-14", "Monday week 3"),
        ], [
            (.date, .equal, "2026-12-12", "Our party is a week on Saturday"), (.date, .equal, "2026-12-12", "Saturday week, please"), (.date, .equal, "2026-12-19", "a fortnight on Saturday"),
            (.date, .equal, "2026-12-14", "two weeks from Monday"), (.date, .equal, "2026-12-10", "the day after tomorrow"), (.date, .equal, "2026-12-10", "a week tomorrow"),
            (.date, .atMost, "2026-12-11", "the day before Friday"), (.date, .equal, "2026-12-12", "last Saturday's match"), (.date, .equal, "2026-12-12", "the second Saturday in January"),
            (.date, .equal, "2026-12-12", "the Saturday after next"), (.date, .equal, "2026-12-19", "the Saturday after next"), (.date, .equal, "2026-12-12", "a table for 4 a week on Saturday"),
            // Six people a week on Saturday, or six a week: which day isn't settled.
            (.date, .equal, "2026-12-12", "dinner for 6 people a week on Saturday"), (.date, .equal, "2026-12-19", "dinner for 6 people a week on Saturday"), (.date, .equal, "2026-12-15", "a week yesterday"),
        ])
    }
}
