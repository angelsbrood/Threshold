import Foundation
import Mask
@testable import Scenes
import Testing

/// One seed's household, errand and pages.
func scene(_ seed: UInt64, pages: Int = 6) -> (Household, Asked, [Leaf]) {
    let home = Household(seed)
    var dice = Dice(seed &+ 99)
    let asked = Asked(of: home, &dice)
    return (home, asked, (0..<pages).map { _ in Leaf(of: home, &dice) })
}

@Suite struct Households {
    @Test func theSameNumberIsTheSameHousehold() {
        #expect(Household(41).secrets == Household(41).secrets && Household(41).secrets != Household(42).secrets)
    }

    /// The key may ask what the stand-in was never taught. It says no, as a missing answer would be, and the round has to say so.
    @Test func aQuestionItDoesntKnowIsCounted() async throws {
        let home = Household(3)
        var dice = Dice(3)
        let picker = Knowing(home, Asked(of: home, &dice), on: [])
        #expect(try await picker.picks(Question(kind: .isPrivate, context: "", each: "", least: 0.5), from: ["a", "b"]).isEmpty && picker.unknown.isEmpty)
        #expect(try await picker.picks(Question(kind: .isFinal, context: "", each: "", least: 0.5), from: ["a", "b"]).isEmpty && picker.unknown == ["isFinal": 2])
    }

    @Test func aRoundHasEveryKindOfHardOne() {
        var counts: [Household.Trait: Int] = [:], kinds: Set<People.Life.Kind> = [], countries: Set<String> = []
        for seed in 0..<600 as Range<UInt64> { let home = Household(seed); for trait in home.traits { counts[trait, default: 0] += 1 }; kinds.formUnion(home.facts.map(\.life.kind)); countries.insert(home.home.country.text) }
        #expect(Household.Trait.allCases.allSatisfy { counts[$0, default: 0] >= 15 }, "\(counts)")
        #expect(kinds.count == 8 && countries.count == People.places.count)
    }

    /// Every piece of every page knows its secrets: a search with no names around it finds nobody in what's left.
    @Test(arguments: 0..<40 as Range<UInt64>) func whatALineCallsItsOwnHoldsNobody(seed: UInt64) {
        let (home, asked, leaves) = scene(seed, pages: 12), searches = home.secrets.filter { !$0.isWord && $0.kind != .fact }.map(Search.init)
        for words in [asked.all] + leaves.flatMap({ [$0.title] + $0.puts.flatMap(\.all) }) {
            #expect(!words.text.contains("Secret("), "\(words.text)")
            let own = Reading(words.own.replacing(home.site, with: "").replacing(home.site.lowercased().filter(\.isLetter), with: ""))
            for search in searches { #expect(search.count(in: own) == 0, "\(search.secret.text) in \(words.own)") }
        }
    }
}

@Suite struct Trials {
    /// The checks know a note by four of its words in a row, so each has to have them.
    @Test func everyNoteCanBeRecognised() {
        for seed in 0..<400 as Range<UInt64> { for fact in Household(seed).facts { #expect(Trial.row(of: fact.note, in: fact.note.own) != nil, "\(fact.note.text)") } }
    }

    /// A right mask has nothing against it, whoever the household is.
    @Test(arguments: 0..<60 as Range<UInt64>) func aRightMaskIsClean(seed: UInt64) async {
        let (home, asked, leaves) = scene(seed), tally = await Trial(home, asked, on: leaves).run(Table(home, asked, leaves))
        #expect(tally.finds.isEmpty, "\(tally.finds.prefix(3))")
        #expect(tally.pairs == 6 && tally.secretsPlaced > 20 && tally.typed > 30)
        // The same where the person's own details stay home. In a list of names theirs then stands out of its order, which does say something.
        let named = await Trial(home, asked, on: leaves).run(Table(home, asked, leaves, isNamed: true)), finds = named.finds.filter { $0.check != .outOfOrder }
        #expect(finds.isEmpty && named.typed > 30, "\(finds.prefix(3))")
    }

    /// Each fault is noticed, and by the check it's meant for.
    @Test(arguments: Table.Fault.allCases) func aPlantedFaultIsNoticed(fault: Table.Fault) async {
        let meant: Find.Check = switch fault {
        case .inErrand, .familyWord: .realInErrand
        case .noteTold: .noteTold
        case .strayFact: .strayFact
        case .twoForOne: .twoForOne
        case .oneForTwo: .oneForTwo
        case .alsoItself: .alsoItself
        case .outOfOrder: .outOfOrder
        case .keepsMadeUp, .leavesName, .takesAnyName: .madeUpAtSite
        case .wrongPerson, .wrongDetail, .wrongForName: .wrongAtSite
        case .namesSite: .siteNamed
        case .givesUp: .stopped
        case .dangerUntold: .dangerUntold
        case .dangerNeedless: .dangerNeedless
        default: .realOnPage
        }
        var noticed = 0, all = 0
        for seed in 100..<112 as Range<UInt64> {
            let (home, asked, leaves) = scene(seed), tally = await Trial(home, asked, on: leaves).run(Table(home, asked, leaves, isNamed: [.leavesName, .takesAnyName, .wrongForName, .namesSite].contains(fault), fault: fault))
            all += 1
            if tally.finds.contains(where: { $0.check == meant }) { noticed += 1 }
        }
        print("PLANTED \(fault): noticed in \(noticed) of \(all) households, as \(meant)")
        #expect(noticed > 0)
    }

    @Test func whatStaysAlikeIsCounted() {
        let names = Set(People.names.flatMap(\.given).map { $0.replacing("*", with: "") }).sorted()
        let chance = names.enumerated().map { Likeness.Pair(kind: "given name", real: $1, made: names[($0 + 57) % names.count]) }
        let kept = names.map { one in Likeness.Pair(kind: "given name", real: one, made: String(one.prefix(1)) + "orvath") }
        #expect(Likeness.rows(chance).filter(\.isMore).isEmpty, "\(Likeness.rows(chance))")
        #expect(Likeness.rows(kept).contains { $0.what == "same first letter" && $0.isMore })
    }
}
