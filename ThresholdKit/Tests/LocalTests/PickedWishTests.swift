import Fields
import Foundation
@testable import Local
import Testing

/// Milestone 9, C3 (the planner, 2026-12-22): a wish about what the person picked themself goes to
/// the approval sheet; everything else that stopped the run still does. A made-up site of cabins,
/// each with one stay, its record as a room site's: the stay and its length one line, then the
/// time, the cabin and the total.
@Suite("A wish about what the person picked")
struct PickedWishTests {
    /// Pairs each decided fact with the held fact `pairs` names by label, or none; scores as given.
    struct Fixed: Pairer {
        var pairs: [String: String] = [:]
        var same = 0.2
        var scores = [0.1, 0.7, 0.2]
        var name: String { "fixed" }
        func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] {
            decided.map { fact in held.map { pairs[fact.label] == $0.label ? 0.9 : 0 } + [0] }
        }
        func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] { pairs.map { _ in same } }
        func named(_ decided: [DecidedFact], items: [String]) async throws -> [[Double]] { decided.map { _ in scores } }
    }

    static let friday = CalendarDay(year: 2026, month: 12, day: 11)!
    static let cabins = ["Heron Cabin", "Otter Cabin"]
    static let start = RuleCheckTests.at("2026-12-11T15:00:00")
    static let held = [Fact("Stay", .text("One night"), origin: .chosen, group: 1),
                       Fact("Length", .quantity(1080, unit: "minutes"), origin: .site, group: 1),
                       Fact("When", .time(start, zone: RuleCheckTests.zone), origin: .chosen),
                       Fact("Where", .party("Heron Cabin"), origin: .site),
                       Fact("Total", .money(Money(minorUnits: 8000, currency: "USD")), origin: .site)]
    /// The cabin the person picked and its one stay; with the time, what they picked twice for.
    static let cabin: Set<Int> = [0, 1, 3, 4], both: Set<Int> = [0, 1, 2, 3, 4]
    static let day = DecidedFact("Day", .equal, [.date(friday)], source: .ask)
    static func wish(_ label: String, _ words: String = "somewhere quiet") -> DecidedFact { DecidedFact(label, .equal, [.text(words)], source: .ask) }

    static func check(_ decided: [DecidedFact], picked: Set<Int>, pairs: [String: String], needed: Set<Int>? = nil, held: [Fact] = held,
                      dropped: [RuleCheck.Dropped] = [], notes: RuleCheck.Notes = .none) async throws -> RuleCheck {
        try await RuleCheck.check(decided, needed: needed ?? Set(decided.indices), held: held, offerings: [3], items: cabins, dropped: dropped,
                                  picked: picked, notes: notes, pairer: Fixed(pairs: ["Day": "When"].merging(pairs) { $1 }))
    }

    @Test("The pick answers the ask's own wish and a plain note's; in a run given an ask-first note, or one nobody vouched for, everything is read as if nothing had been picked")
    func anAskFirstNote() async throws {
        let quiet = UUID(), plain = UUID()
        func wish(_ source: DecidedFact.Source) -> DecidedFact { DecidedFact("Bedding", .equal, [.text("no feather bedding")], source: source) }
        for pairs in [["Bedding": "Stay"], ["Bedding": "Where"], [:]] {
            for source in [DecidedFact.Source.ask, .entry(plain)] {
                let decided = [Self.day, wish(source)]
                #expect(try await Self.check(decided, picked: Self.cabin, pairs: pairs, notes: .init(given: [plain], plain: [plain])).holds, "\(pairs), \(source)")
                let unpicked = try await Self.check(decided, picked: [], pairs: pairs, notes: .init(given: [plain, quiet], plain: [plain]))
                #expect(!unpicked.holds)
                // Its own words needn't be the ask's: the note alone turns the pick off, whatever the wish's source.
                for notes in [RuleCheck.Notes(given: [plain, quiet], plain: [plain]), .init(given: [plain, nil], plain: [plain]), .unknown] {
                    let stopped = try await Self.check(decided, picked: Self.cabin, pairs: pairs, notes: notes)
                    #expect(!stopped.holds && stopped.picked == nil && stopped.excused == nil && stopped.failure == unpicked.failure, "\(pairs), \(source)")
                }
            }
            // A fact from a note that isn't plain says such a note was given, whatever the run says.
            let stopped = try await Self.check([Self.day, wish(.entry(quiet))], picked: Self.cabin, pairs: pairs, notes: .init(given: [], plain: [plain]))
            #expect(!stopped.holds && stopped.askFirst == [1] && stopped.picked == nil)
            let back = try JSONDecoder().decode(RuleCheck.self, from: JSONEncoder().encode(stopped))
            #expect(RuleCheck.rescored(back, decided: [Self.day, wish(.entry(quiet))], held: Self.held, items: Self.cabins) == stopped)
        }
        // On a page accounted for without the picks, it's listed as it is today.
        let bare = Array(Self.held[2...]).filter { $0.label != "Where" }
        let listed = try await RuleCheck.check([Self.day, wish(.entry(quiet))], needed: [0, 1], held: bare, picked: [0], pairer: Fixed(pairs: ["Day": "When"]))
        #expect(listed.holds && listed.notOnPage == [1])
        // A record from before the picks, read again with them: nothing until the notes are said.
        let decided = [Self.day, wish(.entry(plain))]
        let old = try await Self.check(decided, picked: [], pairs: ["Bedding": "Stay"])
        #expect(!RuleCheck.rescored(old, decided: decided, held: Self.held, items: Self.cabins, picked: Self.cabin).holds)
        #expect(RuleCheck.rescored(old, decided: decided, held: Self.held, items: Self.cabins, picked: Self.cabin, notes: .init(given: [plain], plain: [plain])).holds)
        // The ask's own wish, too: picks said with no notes answer nothing. And a fact from an ask-first note, whatever the notes say.
        let asked = [Self.day, wish(.ask)], quietly = [Self.day, wish(.entry(quiet))]
        let ownWish = try await Self.check(asked, picked: [], pairs: ["Bedding": "Stay"]), noted = try await Self.check(quietly, picked: [], pairs: ["Bedding": "Stay"])
        #expect(!RuleCheck.rescored(ownWish, decided: asked, held: Self.held, items: Self.cabins, picked: Self.cabin).holds)
        #expect(RuleCheck.rescored(ownWish, decided: asked, held: Self.held, items: Self.cabins, picked: Self.cabin, notes: RuleCheck.Notes.none).holds)
        #expect(!RuleCheck.rescored(noted, decided: quietly, held: Self.held, items: Self.cabins, picked: Self.cabin, notes: .init(given: [], plain: [plain])).holds)
    }

    @Test("Where the pick alone accounts for the item, every fact the page didn't meet is listed, needed or not; an ask-first one stops, and one the page contradicts")
    func nothingGoesUnsaid() async throws {
        let quiet = UUID(), plain = UUID(), held = Self.held
        let people = DecidedFact("People", .equal, [.count(4)], source: .ask), reason = DecidedFact("Reason", .equal, [.text("our anniversary")], source: .ask)
        let without = DecidedFact("Without", .noneOf, [.text("bunk beds")], source: .ask), act = DecidedFact("Act", .equal, [.text("book")], source: .act)
        func check(_ decided: [DecidedFact], needed: Set<Int> = [0], carried: Set<Int> = [], picks: [RuleCheck.Pick] = [], picked: Set<Int> = Self.cabin, scores: [Double] = [0.1, 0.7, 0.2],
                   pairs: [String: String] = [:], notes: RuleCheck.Notes = .none) async throws -> RuleCheck {
            try await RuleCheck.check(decided, needed: needed, carried: carried, held: held, offerings: [3], items: Self.cabins, picks: picks, picked: picked, notes: notes,
                                      pairer: Fixed(pairs: ["Day": "When", "Length": "Stay"].merging(pairs) { $1 }, same: 0.9, scores: scores))
        }
        let all = try await check([Self.day, people, reason, without, act], needed: [0, 1, 3], carried: [1])
        #expect(all.holds && all.onlyPicks == true && all.notOnPage == [1, 2, 3] && all.actUnpaired == true, "carried, left out and an exclusion; the act counted")
        // Main's own pick of the item, by its name on the phone, says as much.
        let stay = DecidedFact("Length", .equal, [.text("a night")], source: .ask), heron = RuleCheck.Pick(item: "Heron Cabin", source: .person)
        let named = try await check([Self.day, stay, reason], picks: [heron], picked: [])
        #expect(named.holds && named.byPick == [3] && named.onlyPicks == true && named.notOnPage == [2])
        // The cabin decided and met, the stay's own line by the pick alone: that says as much.
        let line = try await check([Self.day, Self.wish("Cabin", "Heron Cabin"), reason], picked: Self.both, pairs: ["Cabin": "Where"])
        #expect(line.holds && line.byPick == nil && line.onlyPicks == true && line.notOnPage == [2])
        for (note, holds) in [(plain, true), (quiet, false)] {
            let noted = DecidedFact("Reason", .equal, [.text("asthma")], source: .entry(note))
            let read = try await check([Self.day, stay, noted], picks: [heron], picked: [], notes: .init(given: [note], plain: [plain]))
            #expect(read.holds == holds && read.notOnPage == (holds ? [2] : nil), "left out of the brief, it's said or it stops")
            // Read as naming none of the site's items, it paired with nothing.
            let none = try await check([Self.day, stay, noted], picks: [heron], picked: [], scores: [0.05, 0.05, 0.9], pairs: ["Reason": "Where"], notes: .init(given: [note], plain: [plain]))
            #expect(none.holds == holds && none.notOnPage == (holds ? [2] : nil))
        }
        // Left out of the brief and contradicted by the page: a Saturday, the page's time a Friday; and what an exclusion rules out, held.
        let saturday = DecidedFact("Backup", .equal, [.date(CalendarDay(year: 2026, month: 12, day: 12)!)], source: .ask)
        let nights = DecidedFact("Without", .noneOf, [.text("One night")], source: .ask)
        // What's ruled out is what the exclusion is about, so it pairs with it (review 6, 2026-12-23).
        for (fact, paired) in [(saturday, false), (nights, true)] {
            #expect(try await check([Self.day, fact]).failure == .decided(index: 1, label: fact.label, relation: fact.relation, paired: paired))
        }
        // Where something decided meets the item and its line, nothing more is said, as before.
        let where_ = Self.wish("Cabin", "Heron Cabin")
        let met = try await check([Self.day, stay, where_, people, reason], picked: Self.both, pairs: ["Cabin": "Where"])
        #expect(met.holds && met.onlyPicks == nil && met.notOnPage == nil && met.actUnpaired == nil)
    }

    @Test("A typed fact is not on the page only when nothing there of its type contradicts it, with a pick or without; a paired wish, only when the rest of the page is accounted for")
    func contradictions() async throws {
        let stay = DecidedFact("Length", .equal, [.text("a night")], source: .ask), where_ = Self.wish("Cabin", "Heron Cabin")
        let saturday = DecidedFact("Arrival", .equal, [.date(CalendarDay(year: 2026, month: 12, day: 12)!)], source: .ask)
        let friday = DecidedFact("Arrival", .equal, [.date(Self.friday)], source: .ask), people = DecidedFact("People", .equal, [.count(4)], source: .ask)
        for (fact, holds) in [(saturday, false), (friday, true), (people, true)] {
            for picked in [Set<Int>(), Self.both] {
                let check = try await RuleCheck.check([Self.day, stay, where_, fact], needed: [0, 1, 2, 3], held: Self.held, offerings: [3], items: Self.cabins, picked: picked, notes: .none,
                                                      pairer: Fixed(pairs: ["Day": "When", "Length": "Stay", "Cabin": "Where"], same: 0.9))
                #expect(check.holds == holds && check.notOnPage == (holds ? [3] : nil), "\(fact.label) \(fact.values), \(picked.count) picked")
            }
        }
        // Two days on the page, the arrival's among them: the other one, a last day to change it, contradicts nothing.
        let two = Self.held + [Fact("Change by", .date(CalendarDay(year: 2026, month: 12, day: 10)!), origin: .site)]
        for (fact, holds) in [(friday, true), (saturday, false)] {
            let check = try await RuleCheck.check([Self.day, stay, where_, fact], needed: [0, 1, 2, 3], held: two, offerings: [3], items: Self.cabins, notes: .none,
                                                  pairer: Fixed(pairs: ["Day": "When", "Length": "Stay", "Cabin": "Where"], same: 0.9))
            #expect(check.holds == holds && check.notOnPage == (holds ? [3] : nil), "\(fact.values)")
        }
        // "A double bed" against the stay they picked, beside a bunk bed the agent chose.
        let bed = Self.held + [Fact("Bed", .text("Bunk beds"), origin: .chosen)]
        #expect(try await Self.check([Self.day, Self.wish("Setting")], picked: Self.cabin, pairs: ["Setting": "Stay"], held: bed).failure
                == .decided(index: 1, label: "Setting", relation: .equal, paired: true))
    }

    @Test("The three recorded stops go on with the wish listed: paired with what they picked, read as naming another item than theirs, or paired with nothing")
    func theThreeStops() async throws {
        for (pairs, excused) in [(["Setting": "Stay"], [1]), (["Setting": "Where"], [1]), ([:], nil)] as [([String: String], [Int]?)] {
            let decided = [Self.day, Self.wish("Setting")]
            let before = try await Self.check(decided, picked: [], pairs: pairs)
            #expect(!before.holds && before.picked == nil && before.excused == nil, "nothing picked: it stops, as before")
            let check = try await Self.check(decided, picked: Self.cabin, pairs: pairs)
            #expect(check.holds && check.notOnPage == [1] && check.excused == excused && check.picked == Self.cabin.sorted(), "\(pairs): \(String(describing: check.failure))")
            #expect(check.unpairedLines.isEmpty && check.unpairedOfferings == nil && check.byPick == [3])
            #expect(check.pairs == before.pairs, "the pairing and its scores are as they were")
            // Read again from the record, the same; without the picks, it stops.
            let back = try JSONDecoder().decode(RuleCheck.self, from: JSONEncoder().encode(check))
            #expect(RuleCheck.rescored(back, decided: decided, held: Self.held, items: Self.cabins) == check)
            #expect(!RuleCheck.rescored(back, decided: decided, held: Self.held, items: Self.cabins, picked: []).holds)
        }
    }

    @Test("A wish about something the person didn't pick still stops: another stay of theirs, an option, words typed in, or a time they weren't asked about")
    func beyondThePick() async throws {
        let decided = [Self.day, Self.wish("Setting")]
        // A cabin with several stays brings none of them: the stay is the agent's.
        #expect(try await Self.check(decided, picked: [3], pairs: ["Setting": "Stay"]).failure == .decided(index: 1, label: "Setting", relation: .equal, paired: true))
        #expect(try await Self.check(decided, picked: [3], pairs: [:]).failure == .decided(index: 1, label: "Setting", relation: .equal, paired: false),
                "paired with nothing, the stay is still unaccounted for")
        for (label, origin) in [("Bed", Fact.Origin.chosen), ("Message", .entered)] {
            let more = Self.held + [Fact(label, .text("Bunk beds"), origin: origin)]
            #expect(try await Self.check(decided, picked: Self.both, pairs: ["Setting": label], held: more).failure
                    == .decided(index: 1, label: "Setting", relation: .equal, paired: true))
            #expect(try await Self.check(decided, picked: Self.both, pairs: [:], held: more).failure
                    == .decided(index: 1, label: "Setting", relation: .equal, paired: false))
        }
        // A time of day written as words, against a time the agent chose; the person's own time, listed.
        let hour = [Self.day, Self.wish("Time of day", "early evening")]
        #expect(!(try await Self.check(hour, picked: Self.cabin, pairs: ["Time of day": "When"]).holds))
        #expect(try await Self.check(hour, picked: Self.both, pairs: ["Time of day": "When"]).excused == [1])
    }

    @Test("What code decides still stops on what the person picked, and so do a party, an exclusion, the act and a fact grounding dropped")
    func stillStops() async throws {
        let saturday = DecidedFact("Day", .equal, [.date(CalendarDay(year: 2026, month: 12, day: 12)!)], source: .ask)
        let cheaper = DecidedFact("Price", .atMost, [.money(Money(minorUnits: 5000, currency: "USD"))], source: .ask)
        let otter = Self.wish("Cabin", "Otter Cabin")
        let party = DecidedFact("Host", .equal, [.party("Fern Lodge")], source: .ask)
        for (fact, pair) in [(saturday, "When"), (cheaper, "Total"), (otter, "Where"), (party, "Stay")] {
            let check = try await Self.check([Self.day, fact], picked: Self.both, pairs: [fact.label: pair])
            #expect(check.failure == .decided(index: 1, label: fact.label, relation: fact.relation, paired: true), "\(fact.label)")
        }
        // Unpaired, a typed fact a picked one could answer isn't about nothing: the pairing may have
        // missed it, so it stops. One no picked fact compares with is listed, as any other wish.
        let budget = DecidedFact("Budget", .atMost, [.money(Money(minorUnits: 9000, currency: "USD"))], source: .ask)
        let people = DecidedFact("People", .equal, [.count(2)], source: .ask), dogs = DecidedFact("Dogs", .equal, [.yesNo(true)], source: .ask)
        for (fact, listed) in [(saturday, false), (cheaper, false), (party, false), (people, true), (dogs, true)] {
            let check = try await Self.check([budget, fact], picked: Self.both, pairs: ["Budget": "Total", "Day": "nothing"])
            #expect(check.holds == listed && check.notOnPage == (listed ? [1] : nil), "\(fact.label)")
        }
        // A yes or no the page contradicts stops, though the cabin they picked says it.
        let refusing = Self.held + [Fact("Dogs", .yesNo(false), origin: .site)]
        #expect(try await Self.check([Self.day, dogs], picked: Self.both.union([5]), pairs: ["Dogs": "Dogs"], held: refusing).failure
                == .decided(index: 1, label: "Dogs", relation: .equal, paired: true))
        let quiet = DecidedFact("Setting", .noneOf, [.text("a party house")], source: .ask)
        let excluded = try await RuleCheck.check([Self.day, quiet], needed: [0, 1], held: Self.held, offerings: [3], items: Self.cabins, picked: Self.both, notes: .none,
                                                 pairer: Fixed(pairs: ["Day": "When", "Setting": "Stay"], same: 0.9))
        #expect(excluded.failure == .decided(index: 1, label: "Setting", relation: .noneOf, paired: true))
        let act = DecidedFact("Act", .equal, [.text("book")], source: .act)
        #expect(!(try await Self.check([Self.day, act], picked: Self.both, pairs: ["Act": "Where"]).holds), "the act names another cabin")
        let lost = RuleCheck.Dropped(label: "Arrival", type: "clock time")
        #expect(try await Self.check([Self.day], picked: Self.both, pairs: [:], dropped: [lost]).failure == .dropped(label: "Arrival", type: "clock time"))
    }

    @Test("A page nothing decided meets stops, whatever was picked; a wish that fits isn't listed; a line that isn't all the person's must still pair")
    func thePage() async throws {
        #expect(try await Self.check([Self.wish("Setting")], picked: Self.both, pairs: ["Setting": "Stay"]).failure == .nothingPaired, "an excused wish meets nothing")
        let fits = try await RuleCheck.check([Self.day, Self.wish("Setting")], needed: [0, 1], held: Self.held, offerings: [3], items: Self.cabins, picked: Self.cabin, notes: .none,
                                             pairer: Fixed(pairs: ["Day": "When", "Setting": "Stay"], same: 0.9))
        #expect(fits.holds && fits.notOnPage == nil && fits.excused == nil)
        // A second line on the page, not the person's.
        let more = Self.held + [Fact("Extra", .text("Firewood"), origin: .chosen, group: 2)]
        #expect(try await Self.check([Self.day], picked: Self.both, pairs: [:], held: more).failure == .line(group: 2))
        // Of a line's own facts, one the agent chose: the pick alone doesn't make the line theirs.
        let mixed = Self.held + [Fact("Extra", .text("Firewood"), origin: .chosen, group: 1)]
        #expect(try await Self.check([Self.day], picked: Self.both, pairs: [:], held: mixed).failure == .line(group: 1))
    }

    /// The person's answer to one of the site's own questions (milestone 9, B2; the planner,
    /// 2026-12-22): paired by its label, met by the same words alone, and never read by the pairer.
    @Test func thePersonsAnswerIsPairedByItsLabelAndMetByTheSameWordsAlone() async throws {
        final class Kept: Pairer, @unchecked Sendable {
            var read: [String] = []
            var name: String { "kept" }
            func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] {
                read += decided.map(\.label)
                return decided.map { _ in held.map { _ in 0 } + [0.9] }
            }
            func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] { pairs.map { _ in 0.99 } }
            func named(_ decided: [DecidedFact], items: [String]) async throws -> [[Double]] { [] }
        }
        let answer = DecidedFact("Large print", .equal, [.option("Yes, please")], source: .person)
        for (label, value, holds) in [("large print", "yes, please", true), ("Large print", "None", false), ("Print", "Yes, please", false)] {
            let pairer = Kept()
            let check = try await RuleCheck.check([answer], needed: [0], held: [Fact(label, .option(value), origin: .entered)], notes: .none, pairer: pairer)
            #expect(check.holds == holds && pairer.read.isEmpty, "\(label): \(value)")
        }
        let twice = try await RuleCheck.check([answer], needed: [0], held: [Fact("Large print", .option("Yes, please"), origin: .entered), Fact("Large print", .option("None"), origin: .entered)],
                                              notes: .none, pairer: Kept())
        #expect(!twice.holds)
        #expect(try JSONDecoder().decode(DecidedFact.self, from: JSONEncoder().encode(answer)) == answer)
    }
}
