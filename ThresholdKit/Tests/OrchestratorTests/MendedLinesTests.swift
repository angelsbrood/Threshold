import Facts
import Foundation
@testable import Local
import MockKit
@testable import Orchestrator
import Outlined
import Testing

/// Milestone 9, F7: a line the check refuses the brief over goes and the run goes on without it, the fact
/// still held to at the last page; a task line that holds what mustn't cross still ends the run. And what was
/// kept back on purpose marks nothing on a page, where a fact the agent only didn't need does.
@MainActor @Suite("A refused line goes")
struct MendedLinesTests {
    typealias Judge = HeldLinesTests.Judge
    /// A private word three ways: a person left out by the needs judge, the condition of a health note, and
    /// a name from an entry the draw kept back.
    enum Private: String, CaseIterable, CustomTestStringConvertible {
        case left = "Juno", condition = "asthma", name = "Tobin"
        var testDescription: String { "\(self)" }
        var notes: [String] { self == .condition ? ["[health] I have asthma."] : [] }
        /// The ask says the person and the name; the condition is the note's alone.
        var ask: String { self == .condition ? "Get a kite with red laces, size 4" : "Get a kite with red laces, size 4, the tag from \(rawValue), for \(rawValue)" }
        var source: String { self == .condition ? "note 1" : "ask" }
    }
    static let laces = WrittenFact(label: "Laces", relation: .equal, type: .text, value: "red laces", source: "ask"), size = WrittenFact(label: "Size", relation: .equal, type: .number, value: "4", source: "ask")

    static func made(_ kind: Private, _ facts: [WrittenFact], action: String? = "get a kite", question: String? = nil, fixes: Set<BriefFix> = [.facts, .mendLines], judge: Judge = Judge(leaves: ["For"])) async throws -> RunBrief {
        let commits = question == nil, person = WrittenFact(label: "For", relation: .equal, type: .party, value: "Juno", source: "ask")
        let writer = ScriptedDecidedWriter(fixtures: [kind.ask: DecidedTask(action: commits ? action : nil, question: question, facts: facts + (kind == .left ? [person] : []))])
        let layer = LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: ScriptedJudge(commits: commits), wire: nil, fixes: LocalFixes(brief: fixes), facts: .scripted())
        return try await RunBrief.fromFacts(layer, FactsLayer(decided: writer, needs: judge, pairer: ScriptedPairer()), task: kind.ask, notes: kind.notes, entries: kind.notes.map { _ in UUID() },
                                            names: kind == .name ? ["Tobin"] : [], register: .general(asked: [], commits: commits), site: "Kites: kites", record: ["Size (number)"], form: ["Laces"],
                                            today: Date(timeIntervalSince1970: 1_798_027_200), zone: .gmt)
    }

    /// Where a private word can stand in a line: its value, an option's name, a label a site wrote, the
    /// middle of a longer text, an exclusion, both halves of a line, and two lines at once.
    static func lines(_ kind: Private) -> [[WrittenFact]] {
        let word = kind.rawValue, says = kind == .condition ? word : "from \(word)"
        func fact(_ label: String, _ value: String, _ type: WrittenFact.ValueType = .text, _ relation: WrittenFact.Relation = .equal, source: String? = nil) -> WrittenFact {
            WrittenFact(label: label, relation: relation, type: type, value: value, source: source ?? kind.source)
        }
        return [[fact("Tag", says)], [fact("Reason", says, .option)], [fact("Is it \(word)?", "red", source: "ask")], [fact("Tag", kind == .condition ? "have asthma" : "the tag from \(word)")],
                [fact("Tag", says, .text, .noneOf)], [fact("For \(word)?", says)], [fact("Tag", says), fact("Card", kind == .condition ? "asthma" : "for \(word)")]]
    }

    @Test("Twenty-one planted briefs: each ended the run, and now goes without its line; the word is in nothing the agent gets, the rest of the brief is, and the last page is held to the fact", arguments: Private.allCases)
    func planted(_ kind: Private) async throws {
        for (place, facts) in Self.lines(kind).enumerated() {
            let before = try await Self.made(kind, facts + [Self.size], fixes: [.facts]), made = try await Self.made(kind, facts + [Self.size])
            #expect(before.refusal?.isALine == true && before.withheld.isEmpty, "the control \(place): the run ended here")
            #expect(made.refusal == nil && made.mended == facts.count && made.withheld.count == facts.count, "\(place)")
            for text in [made.brief.text, made.providerText, made.sharperText] { #expect(!text.localizedCaseInsensitiveContains(kind.rawValue), "\(place)") }
            #expect(made.brief.text.contains("Size: 4") && made.brief.text.contains("get a kite"))
            #expect(made.withheld.isSubset(of: made.neededAtTheEnd) && made.withheld.isDisjoint(with: made.needed) && made.decided.count == before.decided.count, "held to as if the brief had said it")
            let rule = RunRule(decided: made.decided, needed: made.neededAtTheEnd, pairer: ScriptedPairer(), needs: made.needs, telling: made.tellingAtTheEnd, withheld: made.withheld)
            #expect(made.withheld.allSatisfy { !rule.inBrief.contains(made.decided[$0]) })
        }
    }

    @Test("Six more that still end the run: the word in the task line, with or without a line that holds it too, or in the question of an ask to find out", arguments: [Private.left, .name])
    func taskLine(_ kind: Private) async throws {
        let word = kind.rawValue, tag = WrittenFact(label: "Tag", relation: .equal, type: .text, value: "from \(word)", source: "ask")
        for made in try await [Self.made(kind, [Self.size], action: "get a kite for \(word)"), Self.made(kind, [tag, Self.size], action: "get a kite for \(word)"), Self.made(kind, [Self.size], question: "a kite with the tag from \(word)")] {
            #expect(made.refusal?.isALine == true && made.brief.text.contains("Size: 4"))
        }
    }

    @Test("A task line or a question can't hold a note's condition at all: its words are the ask's, and the writer's other words are dropped")
    func noConditionInTheTaskLine() async throws {
        for made in try await [Self.made(.condition, [Self.size], action: "get a kite, asthma"), Self.made(.condition, [Self.size], question: "a kite for asthma")] {
            #expect(!made.providerText.contains("asthma") && made.withheld.isEmpty)
        }
    }

    @Test("Words a gone line said take out another line that says them, and end the run where the task line does")
    func onwards() async throws {
        let tag = WrittenFact(label: "Tag for Juno", relation: .equal, type: .text, value: "red", source: "ask"), made = try await Self.made(.left, [tag, Self.laces, Self.size])
        #expect(made.refusal == nil && made.mended == 2 && !made.brief.text.contains("red") && made.brief.text.contains("Size: 4"))
        #expect(try await Self.made(.left, [tag, Self.size], action: "get a red kite").refusal == .holdsLeftOut(1))
    }

    @Test("One thing decided under two labels, one left out: the line that says it goes, and the page is held to it")
    func twice() async throws {
        let first = WrittenFact(label: "Extra", relation: .equal, type: .text, value: "laces", source: "ask"), judge = Judge(leaves: ["For", "Extra"])
        #expect(try await Self.made(.left, [first, Self.laces, Self.size], fixes: [.facts], judge: judge).refusal == .holdsLeftOut(1))
        let made = try await Self.made(.left, [first, Self.laces, Self.size], judge: judge)
        #expect(made.refusal == nil && !made.brief.text.contains("laces") && made.neededAtTheEnd.map { made.decided[$0].label }.sorted() == ["Laces", "Size"])
    }

    @Test("A brief the check lets go is the same with the switch and without")
    func untouched() async throws {
        let with = try await Self.made(.left, [Self.laces, Self.size]), without = try await Self.made(.left, [Self.laces, Self.size], fixes: [.facts])
        #expect(with.refusal == nil && with.brief == without.brief && with.needs == without.needs && with.requests == without.requests && with.withheld.isEmpty && with.providerText == without.providerText)
        #expect(LocalFixes.chosen.brief.isDisjoint(with: [.askPrivate, .mendLines, .quietMarks]))
    }

    // MARK: What a page's marks may tell

    static let group = OutlineHandlers.Choice(kind: .choice, options: ["Slow", "Steady", "Fast"], whens: [nil, nil, nil], heading: "Group")
    static func check(_ facts: [DecidedFact], quiet: Set<Int> = [], told: Set<Int> = []) -> OfferedCheck {
        OfferedCheck(decided: facts, quiet: quiet, told: told, pairer: ScriptedPairer(), spec: RunHomeNotesTests.spec, calendar: KitCalendar(today: RunHomeNotesTests.today, timeZone: .gmt))
    }

    @Test("A fact that stays quiet marks no option and leaves the group to the person; what the brief says of the group still rules out what it did; an option nothing holds still stops")
    func quietMarks() async throws {
        let slow = DecidedFact("Group", .equal, [.option("Slow")], source: .ask), notFast = DecidedFact("Group", .noneOf, [.option("Fast")], source: .ask), gone = DecidedFact("Group", .equal, [.option("Brisk")], source: .ask)
        let spoken = Self.check([slow])
        #expect(try await spoken.check(Self.group) == .one(0) && !spoken.isQuiet(Self.group), "the control: the brief says it, so it's marked")
        for (quiet, told) in [([0], []), ([], [0])] as [(Set<Int>, Set<Int>)] {
            let silent = Self.check([slow], quiet: quiet, told: told)
            #expect(try await silent.check(Self.group) == .narrowed([0, 1, 2]) && silent.isQuiet(Self.group))
            var part = Self.group
            part.options = ["Slow", "Steady"]
            #expect(silent.isQuiet(part), "the options left of the same question")
            part.heading = "Pace"
            #expect(!silent.isQuiet(part))
        }
        let both = Self.check([slow, notFast], quiet: [0])
        #expect(try await both.check(Self.group) == .narrowed([0, 1]) && both.isQuiet(Self.group), "Fast is out by what the brief says; Slow isn't in by what it doesn't")
        #expect(try await Self.check([gone], quiet: [0]).check(Self.group) == Self.check([gone]).check(Self.group))
    }

    static let places = OutlineHandlers.Choice(kind: .choice, options: ["Keswick square", "Grange"], whens: [nil, nil], heading: "Where")
    static let from = WrittenFact(label: "Where", relation: .equal, type: .option, value: "Keswick square", source: "ask")
    /// A walk from a place the ask, or the one note, says.
    static func walk(_ facts: [WrittenFact], ask: String = "Book me on the ridge walk from Keswick square", note: String? = nil, names: [String] = [], judge: Judge = Judge(), fixes: Set<BriefFix> = [.facts, .mendLines]) async throws -> RunBrief {
        let layer = LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: ScriptedJudge(), wire: nil, fixes: LocalFixes(brief: fixes), facts: .scripted())
        let writer = ScriptedDecidedWriter(fixtures: [ask: DecidedTask(action: "book", facts: facts)])
        return try await RunBrief.fromFacts(layer, FactsLayer(decided: writer, needs: judge, pairer: ScriptedPairer()), task: ask, notes: note.map { [$0] } ?? [], entries: note.map { _ in [UUID()] } ?? [], names: names,
                                            register: .general(asked: [], commits: true), site: "Walks: Guided walks", today: RunHomeNotesTests.today, zone: .gmt)
    }
    /// What a page of `made`'s run, under `fixes`, marks of `choice`.
    static func offered(_ made: RunBrief, _ choice: OutlineHandlers.Choice, _ fixes: Set<BriefFix>) async throws -> OutlineHandlers.Offered {
        try await check(made.decidedForPages, quiet: made.quiet(under: LocalFixes(brief: fixes)), told: made.toldForPages).check(choice)
    }

    @Test("A place the agent only didn't seem to need still marks its option once the site asks where, with either switch that keeps a fact back or both; quiet-marks alone keeps it quiet")
    func notNeededStillMarks() async throws {
        let made = try await Self.walk([Self.from], judge: Judge(leaves: ["Where"]))
        #expect(made.refusal == nil && made.leftOut == [0] && made.keptBack.isEmpty && !made.providerText.contains("Keswick"))
        for fixes in [[], [.mendLines], [.askPrivate], [.mendLines, .askPrivate]] as [Set<BriefFix>] { #expect(try await Self.offered(made, Self.places, fixes) == .one(0), "\(fixes.map(\.rawValue))") }
        for fixes in [[.quietMarks], [.quietMarks, .mendLines, .askPrivate]] as [Set<BriefFix>] { #expect(try await Self.offered(made, Self.places, fixes) == .narrowed([0, 1])) }
        #expect(LocalFixes.chosen.brief.isDisjoint(with: [.quietMarks, .mendLines, .askPrivate]) && made.quiet(under: .chosen).isEmpty && made.quiet(under: nil).isEmpty)
    }

    @Test("A line the check took out marks nothing: neither one that says a note's condition nor one that says a left-out detail")
    func mendedLineIsQuiet() async throws {
        // The note's own word is the option's, so the line goes and the fact stays.
        let pace = WrittenFact(label: "Group", relation: .equal, type: .option, value: "Slow", source: "note 1"), named = WrittenFact(label: "Friend", relation: .equal, type: .text, value: "Keswick", source: "ask")
        for (made, choice, all) in try await [(Self.walk([pace], note: "[health] Slow, for my heart."), Self.group, [0, 1, 2]), (Self.walk([Self.from, named], judge: Judge(leaves: ["Friend"])), Self.places, [0, 1])] {
            #expect(made.refusal == nil && made.mended == 1 && made.withheld == [0] && made.keptBack == [0] && !made.providerText.contains(choice.options[0]))
            for fix in [BriefFix.mendLines, .askPrivate, .quietMarks] { #expect(try await Self.offered(made, choice, [.facts, fix]) == .narrowed(all), "\(fix.rawValue)") }
            #expect(try await Self.offered(made, choice, [.facts]) == .one(0), "the control: the mark that would have told it")
        }
    }

    @Test("What was left out for what it says of someone marks nothing either: by the judge that read the brief, or, needed or not, for a name the draw kept back or a note's condition")
    func leftOutOnPurpose() async throws {
        let theirs = WrittenFact(label: "Where", relation: .equal, type: .option, value: "Keswick square", source: "note 1")
        for (reason, made) in try await [("the reading", Self.walk([Self.from], judge: Judge(["Where": LineRead(goes: 0.01, words: 0.99)]))),
                                         ("a name", Self.walk([Self.from], names: ["Keswick"], judge: Judge(leaves: ["Where"]))),
                                         ("a condition", Self.walk([theirs], ask: "Book me on the ridge walk", note: "[health] My Keswick square clinic days.", judge: Judge(leaves: ["Where"])))] {
            #expect(made.refusal == nil && made.withheld.isEmpty && made.leftOut == [0] && made.keptBack == [0], "\(reason)")
            for fix in [BriefFix.mendLines, .askPrivate] { #expect(try await Self.offered(made, Self.places, [.facts, fix]) == .narrowed([0, 1]), "\(reason), \(fix.rawValue)") }
            #expect(try await Self.offered(made, Self.places, [.facts]) == .one(0), "\(reason): as today without the switches")
        }
    }

    @Test("The local layer picks nothing in a group something unsaid is about, so the question is the person's")
    func thePickIsThePersons() async throws {
        let chooser = RunHomeNotesTests.Reading()
        chooser.site = RunHomeNotesTests.spec
        let picks = RunChooser((chooser: chooser, wire: nil)), ask = "Book me on the ridge walk, the slow group"
        #expect(try await picks.pick(ask: ask, Self.group)?.index == 0 && chooser.requests.count == 1)
        picks.passes = { $0.heading == "Group" }
        #expect(try await picks.pick(ask: ask, Self.group) == nil && chooser.requests.count == 1)
    }
}
