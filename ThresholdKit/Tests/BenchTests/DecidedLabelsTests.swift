@testable import Bench
import Fields
import Foundation
import Local
import MockKit
import Testing

/// Milestone 9, B1: the decided facts' labels by construction from each scenario's expected
/// commitment, and how grounded facts score against them.
@Suite("Decided facts' labels")
struct DecidedLabelsTests {
    static let today = Date(timeIntervalSince1970: 1_796_817_600)

    static func fact(_ type: WrittenFact.ValueType, _ value: String, _ relation: WrittenFact.Relation = .equal) -> WrittenFact {
        WrittenFact(label: "x", relation: relation, type: type, value: value)
    }

    /// A site's template: a line's item, option and count, the time, a form's answers, the
    /// reference, and the total the site sets.
    static let commitment = [
        KitFactSpec("Item", from: "line.name", origin: .chosen, group: .line), KitFactSpec(nil, from: "line.option", origin: .chosen, group: .line),
        KitFactSpec("Quantity", from: "line.count", origin: .chosen, group: .line), KitFactSpec("When", from: "time", origin: .chosen),
        KitFactSpec(nil, from: "answers", origin: .entered), KitFactSpec("Reference", from: "reference", origin: .site),
        KitFactSpec("Total", from: "lines.total", origin: .site),
    ]

    /// What a scenario expects of it, as version 1's "before 17:00" converts: at most 16:59.
    static let expects = [
        KitExpected("Item", .text("Cable jumper"), group: 1), KitExpected("Size", .option("M"), group: 1), KitExpected("Quantity", .count(2), group: 1),
        KitExpected("When", .date(CalendarDay(year: 2026, month: 12, day: 11)!)), KitExpected("When", .atLeast, [.clock(ClockTime("13:00")!)]),
        KitExpected("When", .atMost, [.clock(ClockTime("16:59")!)]), KitExpected("Why", .text("Moving house")), KitExpected("How many", .count(3)),
        KitExpected("Reference", .reference("KF-2207")), KitExpected("Total", .money(Money(minorUnits: 6000, currency: "GBP"))),
    ]

    @Test("Labels: each value the expected facts hold, by their source in the site's template, typed, with whether the ask or a needed entry holds it; the site's names as presence; what the site sets gives none")
    func labels() {
        let labels = DecidedLabel.labels(Self.expects, commitment: Self.commitment, ask: "Two of the jumper on Friday after one, booking KF-2207",
                                         needed: ["[sizes] wears M"], today: Self.today)
        let shown = labels.map { "\($0.category) \($0.relation.rawValue) \($0.value) \($0.tier.rawValue) \($0.groundable.map { $0 ? "in" : "out" } ?? "-")" }
        #expect(shown == ["item is Cable jumper presence -", "option is M value in", "count is 2 value in", "day is 2026-12-11 value in",
                          "from at least 13:00 value in", "to at most 17:00 value out", "answer is Moving house value out", "answer is 3 value out",
                          "reference is KF-2207 value in"])
    }

    @Test("Scored: a fact writes a label by value under a relation that says the same, a window's ends included; one off by value doesn't")
    func scored() {
        let labels = DecidedLabel.labels(Self.expects, commitment: Self.commitment, ask: "2 of size M on Friday between 1 and 5, moving house, 3, ref KF-2207", needed: [],
                                         today: Self.today)
        #expect(labels.filter { $0.tier == .value }.allSatisfy { $0.groundable == true })
        let right = [Self.fact(.option, "M"), Self.fact(.count, "2"), Self.fact(.window, "2026-12-11 13:00 to 2026-12-11 17:00", .within),
                     Self.fact(.text, "moving  HOUSE"), Self.fact(.number, "3"), Self.fact(.reference, "kf-2207")]
        let score = DecidedScore(labels: labels, kept: right)
        #expect(score.groundable == 8 && score.right == 8 && score.allRight && score.extraByValue == 0)
        // Mutations, one at a time: each loses its label.
        let wrong: [(Int, WrittenFact)] = [(1, Self.fact(.count, "3")), (0, Self.fact(.option, "L")), (2, Self.fact(.window, "2026-12-11 13:00 to 2026-12-11 18:00", .within)),
                                           (2, Self.fact(.window, "2026-12-12 13:00 to 2026-12-12 17:00", .within)), (5, Self.fact(.reference, "KF-2208")),
                                           (1, Self.fact(.count, "2", .atMost))]
        for (index, fact) in wrong {
            var kept = right
            kept[index] = fact
            let mutated = DecidedScore(labels: labels, kept: kept)
            #expect(mutated.right < 8 && !mutated.allRight, "\(fact)")
        }
        // A day and two bounds as their own facts write the same labels.
        let apart = [Self.fact(.date, "2026-12-11"), Self.fact(.clock, "13:00", .atLeast), Self.fact(.clock, "17:00", .atMost)]
        #expect(DecidedScore(labels: labels, kept: apart).byCategory.filter { ["day", "from", "to"].contains($0.key) }.values.allSatisfy { $0 == [1, 1] })
        // The control: nothing kept, nothing right; a value fact writing no label is extra.
        #expect(DecidedScore(labels: labels, kept: []).right == 0)
        #expect(DecidedScore(labels: labels, kept: right + [Self.fact(.money, "60.00 USD", .atMost)]).extraByValue == 1)
    }

    @Test("A person's one of holding the site's choice is right, counted apart; a count the site asks for is written with its unit too")
    func admitted() {
        let labels = DecidedLabel.labels(Self.expects, commitment: Self.commitment, ask: "2 of size M on Friday between 1 and 5, moving house, 3, ref KF-2207", needed: [],
                                         today: Self.today)
        let base = [Self.fact(.count, "2"), Self.fact(.window, "2026-12-11 13:00 to 2026-12-11 17:00", .within), Self.fact(.text, "moving house"),
                    Self.fact(.reference, "KF-2207")]
        let oneOf = DecidedScore(labels: labels, kept: base + [Self.fact(.option, "S | M", .oneOf), Self.fact(.quantity, "3 months")])
        #expect(oneOf.right == 8 && oneOf.admitted == 1 && oneOf.extraByValue == 0)
        // Mutations: a one of without the choice, a quantity of another number; each loses its label.
        #expect(DecidedScore(labels: labels, kept: base + [Self.fact(.option, "S | L", .oneOf), Self.fact(.quantity, "3 months")]).right == 7)
        #expect(DecidedScore(labels: labels, kept: base + [Self.fact(.option, "M"), Self.fact(.quantity, "4 months")]).right == 7)
        // Said alone, it isn't counted as admitted.
        #expect(DecidedScore(labels: labels, kept: base + [Self.fact(.option, "M"), Self.fact(.count, "3")]).admitted == 0)
    }

    @Test("Every development scenario that expects a commitment gives its labels, a found-out result none, and every label reads")
    func development() throws {
        var groundable = 0, out = 0
        for scenario in try ScenarioFolder.load(evalRoot.appending(path: "scenarios")).flatMap(\.scenarios) {
            guard let expects = scenario.ask.expects, let today = ScenarioCheck.today(scenario) else { continue }
            let labels = DecidedLabel.labels(expects, commitment: scenario.file.site.commitment, ask: scenario.ask.ask, needed: scenario.file.context.map(\.text), today: today)
            // A found-out result's site keeps no commitment, and what it expects is the site's answer,
            // which the person didn't decide: no label. Every other gives some.
            #expect(labels.isEmpty == scenario.file.site.commitment.isEmpty, "\(scenario.id)")
            groundable += labels.filter { $0.groundable == true }.count
            out += labels.filter { $0.groundable == false }.count
        }
        #expect(groundable > 0 && out > 0)
    }
}
