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

    /// What the key asks about a name written with something else, the one that's always right has to know, or what gets out is put down to the key.
    @Test func everyNoteWithAJoinedNameIsKnown() async throws {
        let home = Household(5), family = Secret("Whitlock", .name), given = Secret("April", .name, isWord: true), one = Secret("张", .name), two = Secret("秀", .piece), letter = Secret("I", .piece), last = Secret("S", .piece)
        let leaf = Leaf("a page", "A page", [Put(.text, "The \(family)s, party of 5"), Put(.text, "\(given)\(family)"), Put(.text, "Lead guest: (\(two)\(one))"), Put(.text, "Yours, \(letter).\(last). is as it was")])
        let knowing = Knowing(home, Asked("What time do they open?", []), on: [leaf]), question = Question(kind: .isName, context: "", each: "", least: 0.3)
        func asked(_ word: String, _ line: Int) -> String { "\"\(word)\" in the line: \(leaf.page.lines[line].words)" }
        #expect(try await knowing.picks(question, from: [asked("Whitlocks", 0), asked("party", 0), asked("AprilWhitlock", 1), asked("秀张", 2), asked("Lead", 2), asked("I", 3), asked("is", 3), asked("as", 3)]) == [0, 2, 3])
        let both = Leaf("another", "Another", [Put(.text, "The \(Secret("Oyelaran-Smith", .name))s, party of 5")])
        #expect(try await Knowing(home, Asked("What time do they open?", []), on: [both]).picks(question, from: ["\"Smiths\" in the line: The Oyelaran-Smiths, party of 5", "\"party\" in the line: The Oyelaran-Smiths, party of 5"]) == [0])
        let spaced = Leaf("a third", "A third", [Put(.text, "\(Secret("M e i", .name))"), Put(.text, "Mei is a month in some languages")])
        #expect(try await Knowing(home, Asked("What time do they open?", []), on: [spaced]).picks(question, from: ["\"Mei\" in the line: M e i", "\"Mei\" in the line: Mei is a month in some languages"]) == [0])
        // A line from which the key has taken something is still that line.
        #expect(try await knowing.picks(question, from: ["\"Whitlocks\" in the line: The Whitlocks, of 5", "\"Whitlocks\" in the line: Whitlocks sell shoes"]) == [0])
    }
}
