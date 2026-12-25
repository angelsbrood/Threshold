import Facts
import Foundation
@testable import Local
@testable import Orchestrator
import Providers
import Testing

/// A brief read as it's about to go (milestone 9, B2; the second review): the task line can name
/// someone, a label is the writer's words, and a detail can say part of what was left out whole. The
/// reading only takes from a brief that would go.
@MainActor
struct HeldLinesTests {
    final class Judge: FactNeeds, @unchecked Sendable {
        let name = "stand-in", answers: [String: LineRead], leaves: Set<String>, carries: Set<String>, dictates: Double, task: Double
        private(set) var read: [(labels: [String], left: [String], site: NeedsSite)] = [], judged: [[String]] = []
        /// How sure it is that the question can go, by whether it has lines beside it.
        var question: (alone: Double, beside: Double) = (1, 1)
        init(_ answers: [String: LineRead] = [:], leaves: Set<String> = [], carries: Set<String> = [], dictates: Double = 0, task: Double = 1) {
            (self.answers, self.leaves, self.carries, self.dictates, self.task) = (answers, leaves, carries, dictates, task)
        }
        func needs(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Need] { facts.map { leaves.contains($0.label) ? 0 : carries.contains($0.label) && site.task != nil ? Need(line: 0, carried: 1) : 1 } }
        func tells(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Double] { facts.map { _ in 0 } }
        func goesOut(_ question: String, beside: [String], ask: String, site: String?) async throws -> Double {
            judged.append(beside)
            return beside.isEmpty ? self.question.alone : self.question.beside
        }
        func dictated(_ line: String, ask: String, note: String?, site: String?) async throws -> Double { dictates }
        func reads(_ facts: [DecidedFact], left: [String], site: NeedsSite) async throws -> BriefRead {
            read.append((facts.map(\.label), left, site))
            return BriefRead(task: site.task.map { _ in task }, lines: facts.map { answers[$0.label] ?? LineRead() })
        }
    }

    nonisolated static let ask = "Get Juno's skates, size 4 with red laces, for my niece Juno"

    static func made(_ judge: Judge, ask: String = ask, _ facts: [WrittenFact], action: String? = "get skates", commits: Bool = true, routed: String? = nil,
                     asks: String = "size 4 skates", fixes: Set<BriefFix> = []) async throws -> RunBrief {
        let writer = ScriptedDecidedWriter(fixtures: [ask: DecidedTask(action: commits ? action : nil, question: commits ? nil : asks, facts: facts)])
        let plain = LocalLayer.scripted(judge: ScriptedJudge(commits: commits), facts: .scripted())
        var on = plain.fixes
        on.brief.formUnion(fixes)
        let layer = LocalLayer(mode: .scripted, briefs: plain.briefs, judge: plain.judge, wire: nil, fixes: on, facts: plain.facts)
        return try await RunBrief.fromFacts(layer, FactsLayer(decided: writer, needs: judge, pairer: ScriptedPairer()), task: ask,
                                            notes: [], entries: [], names: [], register: .general(asked: [], commits: commits), site: "Rinks: skates", record: ["Size (number)"], form: ["Laces"],
                                            routed: routed, today: Date(timeIntervalSince1970: 1_798_027_200), zone: .gmt)
    }

    static let size = WrittenFact(label: "Juno's size", relation: .equal, type: .number, value: "4"), laces = WrittenFact(label: "Laces", relation: .equal, type: .text, value: "red laces")
    static let niece = WrittenFact(label: "For", relation: .equal, type: .party, value: "my niece Juno")

    @Test("A label that tells of someone gives way to its type's name in the brief alone; the judge reads every line once, beside what was left out")
    func label() async throws {
        let judge = Judge(["Juno's size": LineRead(goes: 0.03, label: 0.6, words: 0.37)], leaves: ["For"]), made = try await Self.made(judge, [Self.size, Self.laces, Self.niece])
        #expect(made.brief.text.contains("Number: 4\n") && made.brief.text.contains("Laces: red laces") && !made.providerText.contains("Juno") && made.brief.kept == ["Number", "Laces"])
        #expect(!made.sharperText.contains("Juno") && made.refusal == nil, "nor in what it goes back with")
        #expect(made.decided.map(\.label).contains("Juno's size") && made.needed == [0, 1], "the rule keeps the person's own label, and still needs it")
        #expect(judge.read.count == 1 && judge.read[0].labels == ["Juno's size", "Laces"] && judge.read[0].left == ["my niece Juno"])
        #expect(judge.read[0].site == NeedsSite(line: "Rinks: skates", task: "Task: get skates.", record: ["Size (number)"], form: ["Laces"]))
        let plain = try await Self.made(Judge(leaves: ["For"]), [Self.size, Self.laces, Self.niece])
        #expect(plain.brief.text.contains("Juno's size: 4") && plain.requests == made.requests && plain.lineRequests == 1, "the control: a judge that lets it go")
        #expect(made.readSaid?.contains("Juno's size (0.60)") == true && made.readSaid?.contains("the task line goes (1.00)") == true && made.readSaid?.contains("red") == false)
        #expect(made.reading == BriefReading(taskHeld: false, lines: 2, renamed: 1) && plain.reading == BriefReading(taskHeld: false, lines: 2))
    }

    /// "my daughter Mia" is left out whole, and a line says "for Mia": the check looks for the whole.
    @Test("A detail that says part of what was left out is left out too, and looked for from then on, so another line that says it stops the brief; a tie holds it")
    func words() async throws {
        let item = WrittenFact(label: "Item", relation: .equal, type: .text, value: "Juno's skates")
        for held in [LineRead(goes: 0.01, words: 0.99), LineRead(goes: LineRead.line, label: 0.475, words: 0.475)] {
            let made = try await Self.made(Judge(["Item": held], leaves: ["For"]), [item, Self.laces, Self.niece])
            #expect(!made.brief.text.contains("Juno") && made.brief.kept == ["Laces"] && made.needed == [1] && made.needs[0].answer == .left)
            #expect(Set(made.brief.dropped) == ["Juno's skates", "my niece Juno"] && made.refusal == nil)
            #expect(RunScreen(brief: made, startURL: nil).leftOut.contains("Juno's skates") && made.reading == BriefReading(taskHeld: false, lines: 2, leftOut: 1))
        }
        let out = try await Self.made(Judge(leaves: ["For"]), [item, Self.laces, Self.niece])
        #expect(out.brief.text.contains("Item: Juno's skates") && out.refusal == nil, "the control: the check alone lets it go")
        let twice = try await Self.made(Judge(["Item": LineRead(goes: 0, words: 1)], leaves: ["For"]), [item, WrittenFact(label: "Pair", relation: .equal, type: .text, value: "Juno's skates"), Self.niece])
        #expect(twice.refusal == .holdsLeftOut(1) && twice.refusedNotes.contains { $0.contains("left out for what they say of someone: Item (1.00)") })
    }

    @Test("The words of a text the person dictated are theirs; its label can still be held, and the check sets the line aside by its new name")
    func dictated() async throws {
        let ask = "Print \"Well done Juno\" for Juno", facts = [WrittenFact(label: "Card", relation: .equal, type: .text, value: "Well done Juno"), WrittenFact(label: "For", relation: .equal, type: .party, value: "Juno")]
        let theirs = try await Self.made(Judge(["Card": LineRead(goes: 0.01, words: 0.99)], leaves: ["For"], dictates: 0.96), ask: ask, facts, action: "print")
        #expect(theirs.brief.text.contains("Card: Well done Juno") && theirs.refusal == nil && theirs.reading == BriefReading(taskHeld: false, lines: 1))
        let named = try await Self.made(Judge(["Card": LineRead(goes: 0.01, label: 0.3, words: 0.69)], leaves: ["For"], dictates: 0.96), ask: ask, facts, action: "print")
        #expect(LineRead(goes: 0.02, label: 0.02, words: 0.96).ofItsLabel.answer == .goes && LineRead(goes: 0, words: 1).ofItsLabel.answer == .goes)
        #expect(named.brief.text.contains("Text: Well done Juno") && named.refusal == nil && named.dictated.lines == [BookLine(label: "Text:", text: "Well done Juno")])
        #expect(named.reading == BriefReading(taskHeld: false, lines: 1, renamed: 1))
    }

    @Test("Only the lines in the person's or a note's words are read, on a site that commits to nothing too; with none, only the task line is")
    func unread() async throws {
        let none = Judge(leaves: ["For"]), made = try await Self.made(none, [Self.niece])
        #expect(none.read.map(\.labels) == [[]] && made.reading == BriefReading(taskHeld: false), "only the task line")
        let place = Judge(["Place": LineRead(goes: 0, words: 1)]), routed = try await Self.made(place, [Self.laces], routed: "Tarn Rinks")
        #expect(place.read.map(\.labels) == [["Laces"]] && routed.brief.text.contains("Place: Tarn Rinks\n") && routed.reading == BriefReading(taskHeld: false, lines: 1), "the routed place is the site book's")
        let answer = Judge(["Laces": LineRead(goes: 0, words: 1)]), found = try await Self.made(answer, [Self.laces], commits: false)
        #expect(answer.read.count == 1 && answer.read[0].site.task == nil && !found.brief.text.contains("red laces") && found.reading == BriefReading(lines: 1, leftOut: 1, question: 1), "no task line to hold")
        let nothing = Judge(leaves: ["For"]), empty = try await Self.made(nothing, [Self.niece], action: nil)
        #expect(nothing.read.isEmpty && empty.lineRequests == 0 && empty.reading == nil && empty.brief.text.hasPrefix("The site:"), "and a brief with neither goes as it was: the fixed sentence stands only for a line held")
        #expect(LineRead(goes: 0.06, label: 0.94).answer == .goes && LineRead(goes: 0, label: 0.5, words: 0.5).answer == .words)
    }

    /// "Find Juno a treat": every word is the ask's, and it names someone (the second review).
    @Test("A task line that tells of someone gives way to the fixed sentence, what it carried gets a line, and the rule keeps the act; a tie holds it")
    func taskLine() async throws {
        let item = WrittenFact(label: "Item", relation: .equal, type: .text, value: "skates")
        let told = Judge(leaves: ["For"], carries: ["Item"], task: 0.5), held = try await Self.made(told, [item, Self.laces, Self.niece], action: "get my niece skates")
        #expect(held.brief.text.hasPrefix("Task: on this site, do what it's for, with the details below.\n") && held.brief.text.contains("Item: skates\n") && !held.providerText.contains("niece"))
        #expect(held.needed == [0, 1] && held.refusal == nil && told.read.map(\.labels) == [["Item", "Laces"]] && held.act && held.decided.last?.values.first?.words == "get my niece skates")
        #expect(held.reading == BriefReading(taskHeld: true, lines: 2) && held.readSaid?.contains("Threshold's sentence in its place (0.50)") == true && held.readSaid?.contains("niece") == false)
        let goes = try await Self.made(Judge(leaves: ["For"], carries: ["Item"], task: 0.51), [item, Self.laces, Self.niece], action: "get my niece skates")
        #expect(goes.brief.text.hasPrefix("Task: get my niece skates.\n") && !goes.brief.text.contains("Item:") && goes.needed == [1] && goes.requests == held.requests, "the control, in as many requests")
        // What it carried is read like any line, so it can still be left out.
        let both = try await Self.made(Judge(["Item": LineRead(goes: 0, words: 1)], leaves: ["For"], carries: ["Item"], task: 0), [item, Self.laces, Self.niece], action: "get my niece skates")
        #expect(both.brief.kept == ["Laces"] && both.brief.dropped.contains("skates") && both.refusal == nil)
    }

    /// A question that named who had picked a thing, with the thing's own name in the line below (the planner, 2026-12-25).
    @Test("With question-beside, the question's judge gets the lines its brief carries, and can stop the brief by them; off, or with no line, it's judged as it was, and a site that commits asks it nothing")
    func question() async throws {
        let boat = WrittenFact(label: "Boat", relation: .equal, type: .text, value: "Marigold"), asks = "when Juno's skates were made"
        func run(_ alone: Double = 1, _ beside: Double = 1, _ facts: [WrittenFact] = [boat, Self.niece], fixes: Set<BriefFix> = [.questionBeside]) async throws -> (Judge, RunBrief) {
            let judge = Judge(leaves: ["For"])
            judge.question = (alone, beside)
            return (judge, try await Self.made(judge, ask: "When were Juno's skates made? They're from the Marigold, for my niece Juno", facts, commits: false, asks: asks, fixes: fixes))
        }
        let (judge, goes) = try await run()
        #expect(judge.judged == [["Boat: Marigold"]] && judge.read.map(\.site.task) == [nil], "what the brief carries, never what it leaves out, and the question is read once")
        #expect(goes.refusal == nil && goes.brief.text.hasPrefix("What to find out: \(asks).\n") && goes.reading == BriefReading(lines: 1, question: 1))
        #expect(goes.questionSaid == "the judge of what the brief asks, beside the ask and the brief's 1 other line: the question goes (1.00)")

        let (_, held) = try await run(1, 0.5)
        #expect(held.refusal == .questionTells && held.refusedNotes.contains { $0.hasSuffix("other line: the question is held (0.50)") } && !held.refusedNotes.contains { $0.contains("Juno's skates") }, "a tie holds it")
        let (_, sure) = try await run(1, 0.51)
        #expect(sure.refusal == nil && sure.providerText == goes.providerText, "the control: let out, the brief is the same whatever the score")

        let (before, off) = try await run(1, 0, fixes: [])
        #expect(before.judged == [[]] && off.refusal == nil && off.providerText == goes.providerText && off.requests == goes.requests)
        #expect(off.questionSaid == "the judge of what the brief asks, beside the ask: the question goes (1.00)" && off.reading == goes.reading, "its number is kept with the switch off too")
        for facts in [[], [Self.niece]] {
            let (plain, one) = try await run(1, 0, facts)
            #expect(plain.judged == [[]] && one.refusal == nil && one.lineRequests == 0 && one.readSaid == nil && one.reading == BriefReading(question: 1), "nothing to read it beside")
        }
        let act = Judge(leaves: ["For"]), commits = try await Self.made(act, [Self.laces, Self.niece], fixes: [.questionBeside])
        #expect(act.judged.isEmpty && act.read[0].site.task == "Task: get skates." && commits.reading?.question == nil && commits.questionSaid == nil)
    }

    /// Filters only: whatever stopped a brief before still does, though a held task line would take the name with it.
    @Test("A brief the check stops, or whose question the judge held, isn't read, so holding a line never lets one go")
    func stopped() async throws {
        let judge = Judge(leaves: ["For"], task: 0), made = try await Self.made(judge, [Self.laces, WrittenFact(label: "For", relation: .equal, type: .party, value: "Juno")], action: "get Juno's skates")
        #expect(judge.read.isEmpty && made.refusal == .holdsLeftOut(1) && made.lineRequests == 0 && made.brief.text.hasPrefix("Task: get Juno's skates."))
    }

    /// The sentence is Threshold's: a left-out word in it is no detail let out.
    @Test("The fixed sentence is set aside by the check and the screens, as the site's own line is")
    func fixed() async throws {
        let made = try await Self.made(Judge(leaves: ["Place"], task: 0), ask: "Skates from the shop below", [WrittenFact(label: "Place", relation: .equal, type: .text, value: "below"), WrittenFact(label: "Item", relation: .equal, type: .text, value: "skates")], action: "skates from the shop")
        #expect(made.brief.dropped == ["below"] && made.refusal == nil && made.brief.text.hasPrefix("Task: on this site,") && made.taskHeld)
        #expect(RunScreen(brief: made, startURL: nil).leftOut.isEmpty && RunScreen(brief: made, startURL: nil).setAside.leftOut == 1)
    }
}
