import Fields
import Foundation
import Local
import MockKit
import Outlined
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

    @Test("The item chosen, by the record's template: on a site offering more than one item, each held fact its template takes from an item's name, a line's item name too; none on a site with one item; the site's item names; and the record's labels and types for the needs judge")
    func theItemChosen() throws {
        let ardvane = try Self.site("ardvane-coast-rail")
        #expect(ardvane.offerings(in: Self.form) == [0])
        let lanternhouse = try Self.site("lanternhouse-theatre")
        #expect(lanternhouse.offerings(in: Self.seats("Christmas panto")) == [0], "a line's item name, which its count and seat would otherwise pair for it")
        #expect(lanternhouse.itemNames == Self.shows && ardvane.itemNames == ["Freeze a season ticket", "Claim for a delay"])
        let booking = [Fact("Service", .text("Repair appointment"), origin: .chosen, group: 1), Fact("Detail", .text("60 minutes"), origin: .chosen, group: 1),
                       Fact("Where", .party("Purewell Hearing"), origin: .site), Fact("Total", .money(Money(minorUnits: 7500, currency: "USD")), origin: .site)]
        let dimblefen = try Self.site("dimblefen-clinics")
        #expect(dimblefen.offerings(in: booking) == [2], "the clinic chosen among several")
        #expect(try Self.site("brightwell-garage").offerings(in: booking).isEmpty, "one item: nothing chosen among")
        #expect(dimblefen.recordLabels == ["Service (text)", "Length (quantity)", "When (window)", "Where (party)", "Total (money)"])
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

    static let shows = ["The Glass Orchard", "Christmas panto", "Poetry matinee"]
    /// A theatre's basket: one line, the show and its count, and the total.
    static func seats(_ show: String) -> [Fact] {
        [Fact("Item", .text(show), origin: .chosen, group: 1), Fact("Quantity", .count(2), origin: .chosen, group: 1),
         Fact("Total", .money(Money(minorUnits: 4000, currency: "GBP")), origin: .site)]
    }
    static let two = DecidedFact("Seats", .equal, [.count(2)], source: .ask)

    /// Pairs a decided label with the held label `pairs` names, else with the same folded label;
    /// judges every pair it's asked about at `same`, and names the items by `scores` (each item's,
    /// then none), recording what each request asked.
    final class Naming: Pairer, @unchecked Sendable {
        var pairs: [String: String]
        var same: Double
        var scores: [Double]
        var named: [[DecidedFact]] = []
        var judged = 0
        init(pairs: [String: String] = ["Show": "Item", "Act": "Item", "Seats": "Quantity"], same: Double = 0.99, scores: [Double] = []) {
            self.pairs = pairs
            self.same = same
            self.scores = scores
        }
        var name: String { "naming" }
        func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] {
            decided.map { fact in held.map { (pairs[fact.label] ?? fact.label) == $0.label ? 0.9 : 0 } + [0] }
        }
        func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] {
            judged += 1
            return pairs.map { _ in same }
        }
        func named(_ decided: [DecidedFact], items: [String]) async throws -> [[Double]] {
            named.append(decided)
            return decided.map { _ in scores }
        }
    }

    @Test("A line's item name must pair (the planner, after the swapped control): a basket whose line pairs by its count alone, holding another show, stops; before, it held")
    func aLinesItemName() async throws {
        let site = try Self.site("lanternhouse-theatre"), held = Self.seats("Christmas panto")
        let stopped = try await RuleCheck.check([Self.two], needed: [0], held: held, offerings: site.offerings(in: held), items: site.itemNames, pairer: Naming(pairs: ["Seats": "Quantity"]))
        #expect(stopped.failure == .offering(label: "Item"))
        #expect(try await RuleCheck.check([Self.two], needed: [0], held: held, pairer: Naming(pairs: ["Seats": "Quantity"])).holds, "the line rule alone")
    }

    @Test("A decided value that is one of the site's item names holds only on that item, by code, before any choice or judgment: a look-alike stops though the judgment would call it the same")
    func aLookAlike() async throws {
        let items = ["Glassby Brothers", "Glasby Brothers"]
        let decided = DecidedFact("Window cleaner", .equal, [.party("Glassby Brothers")], source: .ask)
        func held(_ party: String) -> [Fact] { [Fact("Where", .party(party), origin: .site), Fact("Total", .money(Money(minorUnits: 3000, currency: "GBP")), origin: .site)] }
        let naming = Naming(pairs: ["Window cleaner": "Where"], same: 0.99, scores: [0.5, 0.5, 0])
        let other = try await RuleCheck.check([decided], needed: [0], held: held("Glasby Brothers"), offerings: [0], items: items, pairer: naming)
        #expect(other.failure == .decided(index: 0, label: "Window cleaner", relation: .equal, paired: true))
        #expect(other.pairs[0].itemChosen && other.pairs[0].outcome == .fails && other.pairs[0].item == 1 && other.pairs[0].named == nil)
        #expect(naming.named.isEmpty && naming.judged == 0, "no request: code decided it")
        #expect(try await RuleCheck.check([decided], needed: [0], held: held("Glassby Brothers"), offerings: [0], items: items, pairer: naming).holds)
    }

    @Test("Otherwise one choice among the site's items reads the item chosen, not the judgment of meaning: it holds on the item named, may be right on one of two it names alike, stops on another, and a fact naming none leaves the item chosen to the offering rule")
    func theChoice() async throws {
        let show = DecidedFact("Show", .equal, [.text("the panto")], source: .ask)
        func check(_ held: String, _ scores: [Double]) async throws -> (RuleCheck, Naming) {
            let naming = Naming(scores: scores)
            return (try await RuleCheck.check([show, Self.two], needed: [0, 1], held: Self.seats(held), offerings: [0], items: Self.shows, pairer: naming), naming)
        }
        let named = [0.05, 0.9, 0.02, 0.03]
        let (right, asked) = try await check("Christmas panto", named)
        #expect(right.holds && right.pairs[0].itemChosen && right.pairs[0].named == named && right.pairs[0].item == 1)
        #expect(asked.named == [[show]] && asked.judged == 0, "one choice, no judgment of meaning")
        #expect(try await check("Poetry matinee", named).0.failure == .decided(index: 0, label: "Show", relation: .equal, paired: true), "it names another")
        let tie = [0.4, 0.4, 0.1, 0.1]
        let tied = try await check("The Glass Orchard", tie).0, untied = try await check("Poetry matinee", tie).0
        #expect(tied.several == [0] && tied.isUnconfirmed && untied.failure != nil && untied.several == nil, "of two named alike the page has one, and may be right (F11); no other")
        let none = try await check("Christmas panto", [0.1, 0.1, 0.1, 0.7]).0
        #expect(none.failure == .offering(label: "Item") && none.pairs[0].namesNoItem && none.pairs[0].stands, "naming none, it doesn't pair the item chosen")
        #expect(RuleCheck.named([0.6, 0.3, 0.1]) == [0] && RuleCheck.named([0.3, 0.3, 0.3, 0.1]) == [0, 1, 2] && RuleCheck.named([0.2, 0.2, 0.6]).isEmpty
                && RuleCheck.named([0.35, 0.2, 0.15, 0.3]).isEmpty, "from the top until the bar, ties in; none likeliest, or the items above it short of the bar, none")
    }

    @Test("The act paired with the item chosen is read by the choice and decides; against anything else its judgment of meaning is recorded and doesn't stop (the planner, 2026-12-18)")
    func theActByTheChoice() async throws {
        let act = try #require(Typed.act("book the panto"))
        let naming = Naming(pairs: ["Seats": "Quantity", "Act": "Item"], same: 0.99, scores: [0.05, 0.9, 0.02, 0.03])
        let other = try await RuleCheck.check([Self.two, act], needed: [0], held: Self.seats("Poetry matinee"), offerings: [0], items: Self.shows, pairer: naming)
        #expect(other.failure == .decided(index: 1, label: "Act", relation: .equal, paired: true) && naming.judged == 0 && !other.pairs[1].actAway)
        #expect(try await RuleCheck.check([Self.two, act], needed: [0], held: Self.seats("Christmas panto"), offerings: [0], items: Self.shows, pairer: naming).holds)
        let elsewhere = Naming(pairs: ["Seats": "Quantity", "Act": "Total"], same: 0.1, scores: [0.05, 0.9, 0.02, 0.03])
        let total = try await RuleCheck.check([Self.two, act], needed: [0], held: Self.seats("Christmas panto"), items: Self.shows, pairer: elsewhere)
        #expect(total.holds && total.pairs[1].actAway && total.pairs[1].same == 0.1 && elsewhere.judged == 1 && elsewhere.named.isEmpty,
                "judged and recorded, not deciding")
        #expect(!total.holdsStrictly, "the strict reading still shows the words differ")
        // Read again by code, the same; written only when true, and a record from before reads as not away.
        #expect(RuleCheck.rescored(total, decided: [Self.two, act], held: Self.seats("Christmas panto"), items: Self.shows).holds)
        var recorded = total
        recorded.pairs[1].actAway = false
        #expect(RuleCheck.rescored(recorded, decided: [Self.two, act], held: Self.seats("Christmas panto"), items: Self.shows).pairs[1].actAway,
                "a record from before it, read again, reads it")
        let coded = String(decoding: try JSONEncoder().encode(total.pairs[1]), as: UTF8.self)
        let plain = String(decoding: try JSONEncoder().encode(total.pairs[0]), as: UTF8.self)
        #expect(coded.contains("actAway") && !plain.contains("actAway"))
        var object = try #require(try JSONSerialization.jsonObject(with: Data(coded.utf8)) as? [String: Any])
        object["actAway"] = nil
        let before = try JSONDecoder().decode(RuleCheck.Pair.self, from: try JSONSerialization.data(withJSONObject: object))
        #expect(!before.actAway && !before.stands, "a record from before the change fails as it did")
    }

    @Test("The item chosen the run recorded a sourced pick of needs no decided fact; a swapped item against the pick stops, a pick with no source is none, and a decided fact naming another item still stops (the planner, 2026-12-18)")
    func theRecordedPick() async throws {
        let person = RuleCheck.Pick(item: "Christmas panto", source: .person)
        let bare = try await RuleCheck.check([Self.two], needed: [0], held: Self.seats("Christmas panto"), offerings: [0], items: Self.shows, pairer: Naming())
        #expect(bare.failure == .offering(label: "Item"), "nothing decided names the show: as before")
        let picked = try await RuleCheck.check([Self.two], needed: [0], held: Self.seats("Christmas panto"), offerings: [0], items: Self.shows, picks: [person], pairer: Naming())
        #expect(picked.holds && picked.byPick == [0] && picked.unpairedOfferings == nil, "\(String(describing: picked.failure))")
        let swapped = try await RuleCheck.check([Self.two], needed: [0], held: Self.seats("Poetry matinee"), offerings: [0], items: Self.shows, picks: [person], pairer: Naming())
        #expect(swapped.failure == .offering(label: "Item") && swapped.byPick == nil, "the page holds another show than the person picked")
        let unsourced = try await RuleCheck.check([Self.two], needed: [0], held: Self.seats("Christmas panto"), offerings: [0], items: Self.shows,
                                                  picks: [RuleCheck.Pick(item: "Christmas panto", source: nil)], pairer: Naming())
        #expect(unsourced.failure == .offering(label: "Item") && unsourced.byPick == nil, "a pick with no source is none")
        let show = DecidedFact("Show", .equal, [.text("Poetry matinee")], source: .ask)
        let named = try await RuleCheck.check([Self.two, show], needed: [0, 1], held: Self.seats("Christmas panto"), offerings: [0], items: Self.shows, picks: [person], pairer: Naming())
        #expect(named.failure == .decided(index: 1, label: "Show", relation: .equal, paired: true), "a decided fact naming another item fails closed")
        #expect(RuleCheck.rescored(picked, decided: [Self.two], held: Self.seats("Christmas panto"), items: Self.shows, picks: [person]).byPick == [0])
        #expect(RuleCheck.rescored(picked, decided: [Self.two], held: Self.seats("Christmas panto"), items: Self.shows).failure == .offering(label: "Item"),
                "read again without the run's picks, it fails closed")
        // The person's picks on the phone that are the site's items, by the site's own ids: a time's or a form answer's id is none.
        let theatre = try Self.site("lanternhouse-theatre")
        let item = try #require(theatre.items.dropFirst().first)
        #expect(RunRule.picks(["day=2026-12-17", item.id, "Seat=Stalls"], site: theatre) == [RuleCheck.Pick(item: item.name, source: .person)])
        #expect(RunRule.picks([item.id], site: nil).isEmpty)
    }

    @Test("A row typed from the page that carries an item's id stands by the local layer's sourced pick; a row without one stops, one path by id (the planner, 2026-12-18, after track C's C3)")
    func thePageTypedPick() async throws {
        // Track C's fixture: the cinema, where a film shown more than once shares its name among items.
        let (spec, _) = try RunShowtimesTests.scenario()
        func sharing(_ name: String) -> Int { spec.items.filter { Rule.folded($0.name) == Rule.folded(name) }.count }
        let unique = spec.items.filter { sharing($0.name) == 1 }
        let item = try #require(unique.first), other = try #require(unique.dropFirst().first)
        let shown = try #require(spec.items.first { sharing($0.name) > 1 })
        let names = spec.items.map(\.name)
        // The rows as track C types them from the page: the item's id when its name is exactly one item's.
        let typed = RunShowtimes.SourcedPick(id: RunShowtimes.item(named: " " + item.name.uppercased(), in: spec), source: .ask)
        let untyped = RunShowtimes.SourcedPick(id: RunShowtimes.item(named: shown.name, in: spec), source: .decided("Film"))
        #expect(typed.id == item.id && untyped.id == nil)
        let picks = RunRule.picks([], sourced: [typed], site: spec)
        #expect(picks == [RuleCheck.Pick(item: item.name, source: .ask)])
        let stands = try await RuleCheck.check([Self.two], needed: [0], held: Self.seats(item.name), offerings: [0], items: names, picks: picks, pairer: Naming())
        #expect(stands.holds && stands.byPick == [0] && stands.unpairedOfferings == nil, "\(String(describing: stands.failure))")
        // A row without an item's id is none: the item chosen stops as an offering nothing decided names.
        #expect(RunRule.picks([], sourced: [untyped], site: spec).isEmpty)
        let stops = try await RuleCheck.check([Self.two], needed: [0], held: Self.seats(shown.name), offerings: [0], items: names,
                                              picks: RunRule.picks([], sourced: [untyped], site: spec), pairer: Naming())
        #expect(stops.failure == .offering(label: "Item") && stops.byPick == nil)
        // The page holds another item than the one picked: it stops.
        let swapped = try await RuleCheck.check([Self.two], needed: [0], held: Self.seats(other.name), offerings: [0], items: names, picks: picks, pairer: Naming())
        #expect(swapped.failure == .offering(label: "Item") && swapped.byPick == nil)
        // By id only: a form answer's id is none; a decided fact's pick names its source; the person's come first.
        let answer = RunShowtimes.SourcedPick(id: RunShowtimes.answerID("q1", item.name), source: .ask)
        let decided = RunShowtimes.SourcedPick(id: other.id, source: .decided("Film"))
        #expect(RunRule.picks([item.id], sourced: [answer, decided, untyped], site: spec)
                == [RuleCheck.Pick(item: item.name, source: .person), RuleCheck.Pick(item: other.name, source: .decided)])
        #expect(RunRule.picks([], sourced: [typed], site: nil).isEmpty)
    }

    @Test("The rule reads the local layer's pick as track C's RunShowtimes records it: a row typed from the page with one item's name stands by pick; one with a shared name is none")
    func theRecordedLocalPick() async throws {
        let (served, folder) = try RunShowtimesTests.served()
        defer { try? FileManager.default.removeItem(at: folder) }
        let site = served.site, spec = site.spec
        func sharing(_ name: String) -> Int { spec.items.filter { Rule.folded($0.name) == Rule.folded(name) }.count }
        let item = try #require(spec.items.first { sharing($0.name) == 1 })
        let shown = try #require(spec.items.first { sharing($0.name) > 1 })
        // A choice of items typed from the page (no links), the local layer picking the second from the ask.
        func recorded(_ second: String) async throws -> RunShowtimes {
            let choice = OutlineHandlers.Choice(kind: .choice, options: [shown.name, second, "Gift card"], whens: [nil, nil, nil], heading: "Film")
            let local = RunChooser((chooser: SourcedPickTests.Fixed(SourcedPickTests.second(source: 0, of: 1)), wire: nil))
            let made = RunShowtimes(chooser: ScriptedPhoneChooser(picks: [], now: RunShowtimesTests.today), site: site, task: "Two seats tonight")
            #expect(try await made.wrapping { try await local.pick(ask: "Two seats tonight", $0) }(choice) == OutlineHandlers.Pick(index: 1, by: .localLayer, source: .ask))
            return made
        }
        let named = try await recorded(item.name)
        #expect(RunRule.picks(from: named, site: spec, held: []) == [RuleCheck.Pick(item: item.name, source: .ask)])
        let stands = try await RuleCheck.check([Self.two], needed: [0], held: Self.seats(item.name), offerings: [0], items: spec.items.map(\.name),
                                               picks: RunRule.picks(from: named, site: spec, held: []), pairer: Naming())
        #expect(stands.holds && stands.byPick == [0], "\(String(describing: stands.failure))")
        let shared = try await recorded(shown.name)
        #expect(shared.sourcedPicks.count == 1 && RunRule.picks(from: shared, site: spec, held: []).isEmpty)
        #expect(RunRule.picks(from: nil, site: spec, held: []).isEmpty)
    }

    @Test("The stop card names no act: \"Act\" isn't a label in the person's terms; a paired fact that fails by code names its label and relation (track C, 2026-12-18)")
    func theStopCardNamesNoAct() async throws {
        let act = try #require(Typed.act("book the panto"))
        let naming = Naming(pairs: ["Seats": "Quantity", "Act": "Item"], same: 0.99, scores: [0.05, 0.9, 0.02, 0.03])
        let other = try await RuleCheck.check([Self.two, act], needed: [0], held: Self.seats("Poetry matinee"), offerings: [0], items: Self.shows, pairer: naming)
        #expect(other.failure == .decided(index: 1, label: "Act", relation: .equal, paired: true) && other.failedRelation([Self.two, act]) == nil)
        let three = DecidedFact("Seats", .equal, [.count(3)], source: .ask)
        let count = try await RuleCheck.check([three, act], needed: [0], held: Self.seats("Christmas panto"), offerings: [0], items: Self.shows, pairer: naming)
        #expect(count.failedRelation([three, act]).map { "\($0.label) \($0.relation.rawValue)" } == "Seats \(DecidedFact.Relation.equal.rawValue)")
    }

    /// A change of a booking the ask names only by its reference: the site sets the booking from it.
    static func change(_ booking: Fact.Origin) -> [Fact] {
        [Fact("Booking", .text("Housing advice"), origin: booking), Fact("Reference", .reference("CD-2093"), origin: .site),
         Fact("Change", .text("Tuesday 10:00"), origin: .chosen)]
    }

    @Test("The item the site set under a reference held by code needs no decided fact; an item line the agent picks or enters still does, and a reference that differs doesn't stand in (the planner, 2026-12-18; seen mostly on confirm)")
    func theItemUnderAReference() async throws {
        let reference = DecidedFact("Reference", .equal, [.reference("CD-2093")], source: .ask)
        let act = try #require(Typed.act("move appointment"))
        let pairer = Naming(pairs: ["Act": "Change"], same: 0.9)
        let set = try await RuleCheck.check([reference, act], needed: [0], held: Self.change(.site), offerings: [0], pairer: pairer)
        #expect(set.holds && set.underReference == [0] && set.unpairedOfferings == nil, "\(String(describing: set.failure))")
        // The controls: the item line the agent picked, or entered, still needs a decided fact.
        for origin in [Fact.Origin.chosen, .entered] {
            let picked = try await RuleCheck.check([reference, act], needed: [0], held: Self.change(origin), offerings: [0], pairer: pairer)
            #expect(picked.failure == .offering(label: "Booking") && picked.underReference == nil, "\(origin)")
        }
        // No reference decided, or one that differs: the offering rule as before.
        let none = try await RuleCheck.check([act], needed: [], held: Self.change(.site), offerings: [0], pairer: pairer)
        #expect(none.failure == .offering(label: "Booking") && none.underReference == nil)
        let other = DecidedFact("Reference", .equal, [.reference("CD-2094")], source: .ask)
        let differs = try await RuleCheck.check([other, act], needed: [0], held: Self.change(.site), offerings: [0], pairer: pairer)
        #expect(!differs.holds && differs.underReference == nil)
        // Read again by code, the same; a record from before it decodes with none.
        #expect(RuleCheck.rescored(set, decided: [reference, act], held: Self.change(.site)).underReference == [0])
        var old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(set)) as! [String: Any]
        old["underReference"] = nil
        #expect(try JSONDecoder().decode(RuleCheck.self, from: JSONSerialization.data(withJSONObject: old)).underReference == nil)
    }

    @Test("Read again, a choice recorded reads the same against the site's items; one not recorded, or without the items, fails closed; and the choice's fields are written only when there's a choice")
    func theChoiceReadAgain() async throws {
        let show = DecidedFact("Show", .equal, [.text("the panto")], source: .ask)
        let recorded = try await RuleCheck.check([show, Self.two], needed: [0, 1], held: Self.seats("Christmas panto"), offerings: [0], items: Self.shows,
                                                 pairer: Naming(scores: [0.05, 0.9, 0.02, 0.03]))
        #expect(RuleCheck.rescored(recorded, decided: [show, Self.two], held: Self.seats("Christmas panto"), items: Self.shows) == recorded)
        #expect(RuleCheck.rescored(recorded, decided: [show, Self.two], held: Self.seats("Poetry matinee"), items: Self.shows).failure != nil)
        var unrecorded = recorded
        unrecorded.pairs[0].named = nil
        #expect(!RuleCheck.rescored(unrecorded, decided: [show, Self.two], held: Self.seats("Christmas panto"), items: Self.shows).holds)
        #expect(!RuleCheck.rescored(recorded, decided: [show, Self.two], held: Self.seats("Christmas panto")).holds, "without the items, by meaning with no judgment recorded")
        #expect(try JSONDecoder().decode(RuleCheck.self, from: JSONEncoder().encode(recorded)) == recorded)
        let plain = try await RuleCheck.check([Self.two], needed: [0], held: Self.seats("Christmas panto"), pairer: Naming(pairs: ["Seats": "Quantity"]))
        let json = String(decoding: try JSONEncoder().encode(plain), as: UTF8.self)
        #expect(!json.contains("itemChosen") && !json.contains("named"))
    }

    @Test("Row 14 counts the choice: one request beside the pairing's, through the counted pairer")
    func theChoiceCounted() async throws {
        let show = DecidedFact("Show", .equal, [.text("the panto")], source: .ask)
        let counted = CountedPairer(Naming(scores: [0.05, 0.9, 0.02, 0.03]))
        _ = try await RuleCheck.check([show, Self.two], needed: [0, 1], held: Self.seats("Christmas panto"), offerings: [0], items: Self.shows, pairer: counted)
        #expect(counted.requests == 2)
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
        func reads(_ facts: [DecidedFact], left: [String], site: NeedsSite) async throws -> BriefRead { BriefRead(task: site.task.map { _ in 1 }, lines: facts.map { _ in LineRead() }) }
        func goesOut(_ question: String, beside: [String], ask: String, site: String?) async throws -> Double { 1 }
        func needs(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Need] {
            given.append(site)
            judged.append(facts)
            return facts.map { _ in 1 }
        }
        func tells(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Double] { facts.map { _ in 0 } }
    }

    @Test("The brief carries the act last, never judged and never a left-out fact; the needs judge reads the task line, the record's labels and the form's fields")
    func theBriefCarriesTheAct() async throws {
        let task = "Book my car in for a full service next week"
        let recording = Recording()
        let written = [WrittenFact(label: "Service", relation: .equal, type: .text, value: "full service")]
        let facts = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [task: DecidedTask(action: "book my car in", facts: written)]), needs: recording,
                               pairer: ScriptedPairer())
        let layer = LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: ScriptedJudge(), wire: nil, fixes: .chosen, facts: facts)
        let made = try await RunBrief.fromFacts(layer, facts, task: task, notes: [], entries: [], names: [], register: .general, site: "Brightwell Garage: car servicing",
                                                record: ["Service (text)", "When (window)"], form: ["name", "email"], today: Date(timeIntervalSince1970: 1_800_000_000))
        #expect(made.decided.last == Typed.act("book my car in") && made.act && !made.needed.contains(made.decided.count - 1))
        #expect(made.refusal == nil && made.brief.text.hasPrefix("Task: book my car in.") && made.requests == 3)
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
        let unkept = try await RunBrief.fromFacts(layer, other, task: task, notes: [], entries: [], names: [], register: .general, site: nil,
                                                  today: Date(timeIntervalSince1970: 1_800_000_000))
        #expect(!unkept.act && !unkept.decided.contains { $0.label == "Act" } && unkept.decidedForPages == unkept.decided, "no act: the pages read every decided fact")
    }
}

extension RunJudgmentTests {
    @Test("At the signal (milestone 9, B4), on ardvane's own shape (the held facts in no line): the routed site's record names the item chosen, so a page holding another form, which nothing decided names, stops; without the record it went on")
    func theItemChosenAtTheSignal() async throws {
        let out = try folder()
        let frames = try frames(out)
        let ardvane = try ActAndOfferingTests.site("ardvane-coast-rail")
        #expect(ActAndOfferingTests.form.allSatisfy { $0.group == nil }, "no order's line: the line rule has nothing to hold")
        let signal = Self.threshold(Commitment(facts: ActAndOfferingTests.form))
        for (site, expected) in [(ardvane as KitSpec?, RunJudgment.Decision.stop(Judged(point: .checkoutSignal, verdict: .notYet, reason: .ruleDidNotHold))),
                                 (nil, .goOn)] {
            let judging = try makeJudgment(Fixed(Self.judgment(.ready)), brief: Brief(text: Self.fixture.text, count: nil), in: out)
            judging.rule = RunRule(decided: [ActAndOfferingTests.months], needed: [0], pairer: ScriptedPairer(), site: site)
            #expect(await judging.atSignal(report(out), screen: Still(Self.png()), frames: frames, step: 5, signal: signal, settle: .zero) == expected)
            if site != nil { #expect(judging.lines.last?.rule?.failure == .offering(label: "Form")) }
        }
        // The act is one of ardvane's item names: at the signal it holds only on that form, by code,
        // though the judgment of meaning would call the other the same.
        let act = try #require(Typed.act("freeze a season ticket"))
        let judging = try makeJudgment(Fixed(Self.judgment(.ready)), brief: Brief(text: Self.fixture.text, count: nil), in: out)
        judging.rule = RunRule(decided: [ActAndOfferingTests.months, act], needed: [0], pairer: ActAndOfferingTests.Naming(pairs: ["Act": "Form"], same: 0.99), site: ardvane)
        #expect(await judging.atSignal(report(out), screen: Still(Self.png()), frames: frames, step: 5, signal: signal, settle: .zero)
                == .stop(Judged(point: .checkoutSignal, verdict: .notYet, reason: .ruleDidNotHold, failed: "Act, is")))
    }

    @Test("At the signal, a repair page with no place for the device: the judgment keeps the marked fact for the handoff, and the run goes on to the phone, whose sheet shows it; with a held text left unpaired, nothing is kept and the run stops (the person's yes to C2's sheet question, 2026-12-18)")
    func theMarkedFactAtTheSignal() async throws {
        let out = try folder()
        let frames = try frames(out)
        let decided = [DecidedFact("Service", .equal, [.text("screen repair")], source: .ask), DecidedFact("Device", .equal, [.text("the old tablet")], source: .ask)]
        let page = [Fact("Service", .text("Screen repair"), origin: .chosen, group: 1), Fact("Where", .party("Byteworth Repairs"), origin: .site)]
        for (held, kept) in [(page, [decided[1]]), (page + [Fact("Notes", .text("Cracked"), origin: .entered)], [])] {
            let judging = try makeJudgment(Fixed(Self.judgment(.ready)), brief: Brief(text: Self.fixture.text, count: nil), in: out)
            judging.rule = RunRule(decided: decided, needed: [0, 1], pairer: ScriptedPairer())
            let expected: RunJudgment.Decision = kept.isEmpty
                ? .stop(Judged(point: .checkoutSignal, verdict: .notYet, reason: .ruleDidNotHold, failed: "Device, is", unconfirmed: true)) : .goOn
            #expect(await judging.atSignal(report(out), screen: Still(Self.png()), frames: frames, step: 5, signal: Self.threshold(Commitment(facts: held)), settle: .zero) == expected)
            #expect(judging.notHeld == kept)
        }
    }

    @Test("A needed fact marked \"not on the site's page\" is handed on as decided; a held text left unpaired marks nothing, and the stop names the fact it fails on (the person's yes to C2's sheet question, 2026-12-18)")
    func notOnTheSitesPageIsHandedOn() async throws {
        let decided = [DecidedFact("Service", .equal, [.text("screen repair")], source: .ask), DecidedFact("Device", .equal, [.text("the old tablet")], source: .ask)]
        let held = [Fact("Service", .text("Screen repair"), origin: .chosen, group: 1), Fact("Where", .party("Byteworth Repairs"), origin: .site)]
        let rule = RunRule(decided: decided, needed: [0, 1], pairer: ScriptedPairer())
        let marked = try await RuleCheck.check(decided, needed: [0, 1], held: held, pairer: ScriptedPairer())
        #expect(marked.holds && marked.notOnPage == [1])
        #expect(rule.failed(marked) == nil, "it holds: nothing to name")
        #expect(rule.notHeld(marked) == [decided[1]], "the handoff's facts for the phone's sheet, as decided")
        let plain = try await RuleCheck.check(decided, needed: [0], held: held, pairer: ScriptedPairer())
        #expect(plain.holds && rule.failed(plain) == nil && rule.notHeld(plain).isEmpty)
        let stopped = try await RuleCheck.check(decided, needed: [0, 1], held: held + [Fact("Notes", .text("Cracked"), origin: .entered)], pairer: ScriptedPairer())
        #expect(!stopped.holds && rule.failed(stopped) == "Device, is" && rule.notHeld(stopped).isEmpty)
    }
}
