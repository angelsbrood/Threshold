import Facts
import Foundation
@testable import Local
import MockKit
@testable import Orchestrator
import Outlined
import Testing

/// Milestone 9, F7: a line the check refuses the brief over goes and the run goes on without it, the fact
/// still held to at the last page; a task line that holds what mustn't cross still ends the run. And what the
/// brief leaves out marks nothing on a page.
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

    @Test("A fact the brief left out marks no option and leaves the group to the person; what the brief says of the group still rules out what it did; an option nothing holds still stops")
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

    @Test("Each switch that keeps a fact out of the brief keeps the marks quiet by itself: with mend-lines alone, the line that went marks no option either")
    func marksHoldEachOther() async throws {
        for fix in [BriefFix.mendLines, .askPrivate, .quietMarks] { #expect(LocalFixes(brief: [.facts, fix]).marksAreQuiet, "\(fix.rawValue)") }
        #expect(!LocalFixes.chosen.marksAreQuiet && !LocalFixes(brief: [.facts]).marksAreQuiet && !LocalFixes.stock.marksAreQuiet)

        // The note's own word is the option's, so the line goes and the fact stays.
        let ask = "Book me on the ridge walk", note = "[health] Slow, for my heart.", fixes = LocalFixes(brief: [.facts, .mendLines]), pace = WrittenFact(label: "Group", relation: .equal, type: .option, value: "Slow", source: "note 1")
        let layer = LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: ScriptedJudge(), wire: nil, fixes: fixes, facts: .scripted())
        let made = try await RunBrief.fromFacts(layer, FactsLayer(decided: ScriptedDecidedWriter(fixtures: [ask: DecidedTask(action: "book", facts: [pace])]), needs: ScriptedFactNeeds(), pairer: ScriptedPairer()), task: ask, notes: [note], entries: [UUID()],
                                                names: [], register: .general(asked: [], commits: true), site: "Walks: Guided walks", today: RunHomeNotesTests.today, zone: .gmt)
        #expect(made.refusal == nil && made.mended == 1 && !made.providerText.contains("Slow") && made.quiet.count == 1)
        #expect(try await Self.check(made.decidedForPages, quiet: layer.fixes.marksAreQuiet ? made.quiet : []).check(Self.group) == .narrowed([0, 1, 2]))
        #expect(try await Self.check(made.decidedForPages).check(Self.group) == .one(0), "the control: the mark that would have told it")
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
