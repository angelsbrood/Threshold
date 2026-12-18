import Fields
import Foundation
import Local
import MockKit
import Testing
@testable import Orchestrator

/// Milestone 9, B4 (the planner, 2026-12-17, after ardvane-coast-rail-a1 completed another form
/// than the one asked for): the act the person asked for is a decided fact, paired by meaning and
/// fitting when paired; on a site offering more than one item, the held fact naming the item
/// chosen must pair with a decided fact, as a line must; and the needs judge reads the brief's
/// task line, the record's labels and types and the form's fields. Each has its mutation caught.
@MainActor
struct ActAndOfferingTests {
    static func site(_ name: String) throws -> KitSpec { try RoutedPlaceTests.site(name) }

    /// What a form site's record held at the signal: the item chosen, the site's party, an answer.
    static let form = [Fact("Form", .text("Claim for a delay"), origin: .site), Fact("To", .party("Ardvane Coast Rail"), origin: .chosen),
                       Fact("For how many months?", .quantity(2, unit: "months"), origin: .entered)]
    static let months = DecidedFact("For how many months?", .equal, [.quantity(2, unit: "months")], source: .ask)

    @Test("The item chosen, by the record's template: on a site offering more than one item, each held fact its template takes from an item's name, apart from any line; none on a site with one item; and the record's labels and types for the needs judge")
    func theItemChosen() throws {
        let ardvane = try Self.site("ardvane-coast-rail")
        #expect(ardvane.offerings(in: Self.form) == [0])
        let grouped = [Fact("Form", .text("Claim for a delay"), origin: .site, group: 1)] + Self.form.dropFirst()
        #expect(ardvane.offerings(in: grouped).isEmpty, "a line's fact is the line rule's")
        let booking = [Fact("Service", .text("Repair appointment"), origin: .chosen, group: 1), Fact("Detail", .text("60 minutes"), origin: .chosen, group: 1),
                       Fact("Where", .party("Purewell Hearing"), origin: .site), Fact("Total", .money(Money(minorUnits: 7500, currency: "USD")), origin: .site)]
        let dimblefen = try Self.site("dimblefen-clinics")
        #expect(dimblefen.offerings(in: booking) == [2], "the clinic chosen among several")
        #expect(try Self.site("brightwell-garage").offerings(in: booking).isEmpty, "one item: nothing chosen among")
        #expect(dimblefen.recordLabels == ["Service (text)", "Detail (text)", "When (window)", "Where (party)", "Total (money)"])
        #expect(ardvane.recordLabels.prefix(2) == ["Form (text)", "To (party)"] && ardvane.recordLabels.count > 2, "its questions by their own labels")
    }

    /// Pairs by the same folded label, and the act with the held fact labelled `actPairsWith`;
    /// judges every pair it's asked about at `same`.
    struct ActPairer: Pairer {
        var actPairsWith = "Form"
        var same: Double
        var name: String { "act" }
        func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] {
            decided.map { fact in
                held.map { fact.label == "Act" ? ($0.label == actPairsWith ? 0.9 : 0) : (Rule.folded($0.label) == Rule.folded(fact.label) ? 0.9 : 0) } + [0]
            }
        }
        func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] { pairs.map { _ in same } }
    }

    @Test("A page holding another act: as before it was ready; with the item chosen unpaired it stops; the act paired with it stops when it doesn't fit and holds when it does; the act unpaired stands")
    func anotherAct() async throws {
        let act = try #require(Typed.act("freeze a season ticket"))
        #expect(act == DecidedFact("Act", .equal, [.text("freeze a season ticket")], source: .act) && Typed.act(nil) == nil && Typed.act("") == nil)
        let coded = String(decoding: try JSONEncoder().encode(act.source), as: UTF8.self)
        let read = try JSONDecoder().decode(DecidedFact.Source.self, from: Data(coded.utf8))
        #expect(coded == #""act""# && read == .act, "a source of its own, coded \"act\"")
        #expect(try await RuleCheck.check([Self.months], needed: [0], held: Self.form, pairer: ScriptedPairer()).holds, "the J1 path, without the offering rule")
        let unpaired = try await RuleCheck.check([Self.months], needed: [0], held: Self.form, offerings: [0], pairer: ScriptedPairer())
        #expect(unpaired.failure == .offering(label: "Form") && unpaired.unpairedOfferings == [0])
        let wrong = try await RuleCheck.check([Self.months, act], needed: [0], held: Self.form, offerings: [0], pairer: ActPairer(same: 0.1))
        #expect(wrong.failure == .decided(index: 1, label: "Act", relation: .equal, paired: true), "paired, the act must fit, though it isn't needed")
        let right = try await RuleCheck.check([Self.months, act], needed: [0], held: Self.form, offerings: [0], pairer: ActPairer(same: 0.9))
        #expect(right.holds && right.unpairedOfferings == nil)
        let nothing = try await RuleCheck.check([Self.months, act], needed: [0], held: Array(Self.form.dropFirst()), pairer: ActPairer(same: 0.9))
        #expect(nothing.holds && nothing.pairs[1].held == nil, "nothing on the page about the act: it stands, not needed")
    }

    @Test("Read again, the item chosen is the one given, or the record's unpaired ones; a record from before the rule decodes, and one with none writes none")
    func readAgain() async throws {
        let unpaired = try await RuleCheck.check([Self.months], needed: [0], held: Self.form, offerings: [0], pairer: ScriptedPairer())
        #expect(RuleCheck.rescored(unpaired, decided: [Self.months], held: Self.form).failure == .offering(label: "Form"))
        #expect(RuleCheck.rescored(unpaired, decided: [Self.months], held: Self.form, offerings: []).holds)
        let before = try await RuleCheck.check([Self.months], needed: [0], held: Self.form, pairer: ScriptedPairer())
        let json = String(decoding: try JSONEncoder().encode(before), as: UTF8.self)
        #expect(!json.contains("unpairedOfferings"))
        #expect(try JSONDecoder().decode(RuleCheck.self, from: Data(json.utf8)) == before)
        #expect(try JSONDecoder().decode(RuleCheck.self, from: JSONEncoder().encode(unpaired)) == unpaired)
    }

    /// Records what the needs judge was given; judges every fact needed.
    final class Recording: FactNeeds, @unchecked Sendable {
        var given: [NeedsSite] = []
        var judged: [[DecidedFact]] = []
        var name: String { "recording" }
        func needs(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Double] {
            given.append(site)
            judged.append(facts)
            return facts.map { _ in 1 }
        }
    }

    @Test("The brief carries the act last, never judged and never a left-out fact; the needs judge reads the task line, the record's labels and the form's fields")
    func theBriefCarriesTheAct() async throws {
        let task = "Book my car in for a full service next week"
        let recording = Recording()
        let written = [WrittenFact(label: "Service", relation: .equal, type: .text, value: "full service")]
        let facts = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [task: DecidedTask(action: "book my car in", facts: written)]), needs: recording,
                               pairer: ScriptedPairer())
        let layer = LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: ScriptedJudge(), wire: nil, fixes: .chosen, facts: facts)
        let made = try await RunBrief.fromFacts(layer, facts, task: task, notes: [], entries: [], names: [], register: .shop, site: "Brightwell Garage: car servicing",
                                                record: ["Service (text)", "When (window)"], form: ["name", "email"], today: Date(timeIntervalSince1970: 1_800_000_000))
        #expect(made.decided.last == Typed.act("book my car in") && made.act && !made.needed.contains(made.decided.count - 1))
        #expect(made.refusal == nil && made.brief.text.hasPrefix("Task: book my car in.") && made.requests == 2)
        #expect(recording.given == [NeedsSite(line: "Brightwell Garage: car servicing", task: "Task: book my car in.", record: ["Service (text)", "When (window)"], form: ["name", "email"])])
        #expect(recording.judged == [[DecidedFact("Service", .equal, [.text("full service")], source: .ask)]], "the act is never judged")
        #expect(made.decidedNames == ["Service · text · =", "Act · text · ="], "the record's line: label, type and relation, never a value")
        #expect(made.decidedForPages == [DecidedFact("Service", .equal, [.text("full service")], source: .ask)], "the offered check and free fields never read the act")
        var moved = made
        moved.decided = made.decided.reversed()
        #expect(moved.act && moved.decidedForPages == made.decidedForPages, "by its source, wherever it stands")
        // An action not kept (a word not the ask's): no act.
        let other = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [task: DecidedTask(action: "book my van in", facts: written)]), needs: recording,
                               pairer: ScriptedPairer())
        let unkept = try await RunBrief.fromFacts(layer, other, task: task, notes: [], entries: [], names: [], register: .shop, site: nil,
                                                  today: Date(timeIntervalSince1970: 1_800_000_000))
        #expect(!unkept.act && !unkept.decided.contains { $0.label == "Act" } && unkept.decidedForPages == unkept.decided, "no act: the pages read every decided fact")
    }
}

extension RunJudgmentTests {
    @Test("At the signal (milestone 9, B4), on ardvane's own shape (its kit kind, the held facts in no line): the routed site's record names the item chosen, so a page holding another form, which nothing decided names, stops; without the record it went on")
    func theItemChosenAtTheSignal() async throws {
        let out = try folder()
        let frames = try frames(out)
        let ardvane = try ActAndOfferingTests.site("ardvane-coast-rail")
        let kind = try #require(Commitment.Kind(kit: ardvane))
        #expect(ActAndOfferingTests.form.allSatisfy { $0.group == nil }, "no order's line: the line rule has nothing to hold")
        let signal = Self.threshold(Commitment(kind: kind, facts: ActAndOfferingTests.form))
        for (site, expected) in [(ardvane as KitSpec?, RunJudgment.Decision.stop(Judged(point: .checkoutSignal, verdict: .notYet, reason: .ruleDidNotHold))),
                                 (nil, .goOn)] {
            let judging = try makeJudgment(Fixed(Self.judgment(.ready)), brief: Brief(text: Self.fixture.text, count: nil), in: out)
            judging.rule = RunRule(decided: [ActAndOfferingTests.months], needed: [0], pairer: ScriptedPairer(), site: site)
            #expect(await judging.atSignal(report(out), screen: Still(Self.png()), frames: frames, step: 5, signal: signal, settle: .zero) == expected)
            if site != nil { #expect(judging.lines.last?.rule?.failure == .offering(label: "Form")) }
        }
    }
}
