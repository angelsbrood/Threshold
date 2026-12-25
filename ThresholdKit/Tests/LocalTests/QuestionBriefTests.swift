import CryptoKit
import Fields
import Foundation
@testable import Local
import Testing

/// A site that commits to nothing: the brief says what to find out (milestone 9, before G2; the
/// planner, 2026-12-22, after fernmoor-water-help-a2's brief held no question).
@Suite("What to find out, on a site that commits to nothing")
struct QuestionBriefTests {
    static let ask = "My sister's hurt her knee, so can you find out whether the boat museum's jetty has a ramp on Sundays?"
    static let today = Date(timeIntervalSince1970: 1_797_163_200)

    @Test("The question stands when every word is the ask's and there are at most twenty-four; its closing mark goes")
    func grounded() {
        #expect(Grounding.question("whether the boat museum's jetty has a ramp on Sundays?", ask: Self.ask) == "whether the boat museum's jetty has a ramp on Sundays")
        #expect(Grounding.question("whether the jetty is step-free on Sundays", ask: Self.ask) == nil, "a word the ask doesn't say")
        let whole = "My sister's hurt her knee, so can you find out whether the boat museum's jetty has a ramp on Sundays"
        #expect(Grounding.question(whole, ask: Self.ask) == whole, "room for all of an ask of nineteen words; what it says of the sister is the judge's to see")
        #expect(Grounding.question("How long is it?", ask: "How long is it?") == "How long is it")
        for none in [nil, "", " ?"] { #expect(Grounding.question(none, ask: Self.ask) == nil) }
        #expect(Grounding.action("whether the boat museum's jetty has a ramp", ask: Self.ask) == nil, "the action keeps its five words")
    }

    @Test("An ask that says if keeps its if: no other word stands for one of the ask's, its first word included")
    func opening() {
        let ask = "Check if the lido has a hoist."
        #expect(Grounding.question("if the lido has a hoist", ask: ask) == "if the lido has a hoist")
        #expect(Grounding.question("whether the lido has a hoist", ask: ask) == nil)
    }

    @Test("The brief's first line says what to find out, in the task line's place")
    func line() {
        #expect(FactBrief.taskLine(nil, question: "whether the jetty has a ramp") == "What to find out: whether the jetty has a ramp.")
        #expect(FactBrief.brief(action: nil, question: "whether the jetty has a ramp", site: "Boats: a museum", facts: [], needs: [], ending: "Stop there.").text
                == "What to find out: whether the jetty has a ramp.\nThe site: Boats: a museum\nStop there.")
        #expect(FactBrief.taskLine("bid") == "Task: bid." && FactBrief.taskLine(nil) == nil)
    }

    @Test("The writer's words for it: the question in the action's place, and every rule of the facts as the others get them")
    func words() {
        let committing = Spec.decided.components(separatedBy: "\n\n"), asking = Spec.decidedQuestion.components(separatedBy: "\n\n")
        #expect(committing.count == 5 && asking.count == 5)
        #expect(asking[2...3] == committing[2...3], "the facts' rules, word for word")
        #expect(!Spec.decidedQuestion.contains("action"))
        // What the rules point to "below" is there.
        for pointed in ["Colour none of", "Seats is count 2"] { #expect(asking[4].contains(pointed) && committing[4].contains(pointed)) }
        // Its own examples pass its own rule, the one of two parts too, with the detail its answer turns on.
        let two = ("I'm left-handed. Does the archery club lend bows, and what do they cost to hire", "I'm left-handed and my brother's bought me a lesson for my birthday. Does the archery club lend bows, and what do they cost to hire?")
        #expect(Grounding.question(two.0, ask: two.1) != nil && Spec.decidedQuestion.contains("\"\(two.0)\"") && Spec.decidedQuestion.contains("\"\(two.1)\""))
        #expect(Grounding.question("whether the boathouse hires out a two-person kayak on Sunday",
                                   ask: "My son's just had his cast off, so find out whether the boathouse hires out a two-person kayak on Sunday, any colour but yellow") != nil)
        #expect(Grounding.question("How much is it to moor a boat overnight", ask: "How much is it to moor a boat overnight? I'm short this month") != nil)
        let ifs = ("if the karting track lends out ear defenders", "Loud noises upset my nephew, so check if the karting track lends out ear defenders")
        #expect(Grounding.question(ifs.0, ask: ifs.1) != nil && Spec.decidedQuestion.contains("\"\(ifs.0)\"") && Spec.decidedQuestion.contains("\"\(ifs.1)\""))
    }

    /// The request `ask` sends, as its JSON's text.
    static func sent(_ ask: (OMLXModels, LocalWire) async throws -> Void) async throws -> String {
        let models = OMLXModels.run, forwarded = Forwarded { _ in (Data(), "text/plain") }
        let wire = try LocalWire(endpoint: models.endpoint, log: try temporaryLog("local.jsonl"), transport: forwarded.transport)
        try? await ask(models, wire)
        return String(decoding: try #require(forwarded.requests.first?.httpBody), as: UTF8.self)
    }

    /// Whether `body` gives the model `instructions` whole, between what JSON escapes.
    static func tells(_ body: String, _ instructions: String) -> Bool { instructions.split { "\"\n/\\".contains($0) }.allSatisfy(body.contains) }

    @Test("The writer's request asks a site that commits for the action, and one that doesn't for the question")
    func writer() async throws {
        for commits in [true, false] {
            let body = try await Self.sent { models, wire in
                _ = try await OMLXDecidedWriter(models: models, key: "k", wire: wire)
                    .decide(ask: Self.ask, notes: [], today: Self.today, site: "Boats: a museum", commits: commits)
            }
            // The answer's schema goes as text inside the request.
            #expect(body.contains(#"\"action\":{"#) == commits && body.contains(#"\"question\":{"#) == !commits)
            #expect(body.contains("First the action:") == commits && body.contains("First the question:") == !commits)
        }
    }

    @Test("The writer's second try reads the ask, the question code didn't keep and what was wrong with it, and is asked for the question alone")
    func again() async throws {
        let ask = "Has the jetty got a ramp?"
        let long = Array(repeating: "has the jetty got a ramp", count: 6).joined(separator: " ")
        #expect(Grounding.fault("Does the jetty have a ramp?", ask: ask) == Grounding.QuestionFault(foreign: ["does", "have"], words: 4))
        #expect(Grounding.fault(long, ask: ask) == Grounding.QuestionFault(foreign: [], words: 24) && Grounding.question(long, ask: ask) != nil)
        #expect(Grounding.fault(long + " jetty", ask: ask).words == 25 && Grounding.question(long + " jetty", ask: ask) == nil)
        let body = try await Self.sent { models, wire in
            _ = try await OMLXDecidedWriter(models: models, key: "k", wire: wire)
                .question(ask: ask, site: "Boats: a museum", refused: "does the jetty have a ramp", fault: Grounding.fault("does the jetty have a ramp", ask: ask))
        }
        #expect(body.contains(#"\"question\":{"#) && !body.contains(#"\"facts\":{"#) && !body.contains(#"\"action\":{"#))
        #expect(body.contains(ask) && body.contains("does the jetty have a ramp") && body.contains("the ask never says") && !body.contains("twenty-four is the most"))
        // The first try's rule, whole, with nothing said of the facts.
        #expect(Spec.questionAgain.contains(Spec.decidedQuestionFirst.dropFirst("First the question: ".count)) && !Spec.questionAgain.contains("fact"))
        let counted = Spec.questionAgainPrompt(ask: ask, site: nil, refused: long, fault: Grounding.QuestionFault(foreign: [], words: 25))
        #expect(counted.contains("it has 25 words") && !counted.contains("never says") && !counted.contains("The site:"))
    }

    @Test("A fact the question already says is carried by it and never judged; every other fact's request is as before, and has nothing of the ask")
    func stated() async throws {
        let facts = [DecidedFact("Item", .equal, [.text("a ramp")], source: .ask), DecidedFact("For", .equal, [.party("my sister")], source: .ask),
                     DecidedFact("Count", .equal, [.count(2)], source: .ask)]
        #expect(FactBrief.stated(facts, in: "whether the jetty has a ramp") == [0])
        #expect(FactBrief.stated(facts, in: "whether the jetty has a ramp for my sister") == [0, 1])
        #expect(FactBrief.stated(facts, in: nil).isEmpty, "a site that commits has no question")
        let task = "What to find out: whether the jetty has a ramp."
        for stated in [Set([0]), []] {
            let body = try await Self.sent { models, wire in
                _ = try await OMLXFactNeeds(models: models, key: "k", wire: wire).needs(facts, site: NeedsSite(line: "Boats: a museum", task: task, stated: stated))
            }
            #expect(!body.contains("What the person asked") && !body.contains(Spec.WholeQuestion.goes))
            #expect(body.contains("f01 Item: a ramp") && body.contains(Spec.FactNeedsQuestion.fact("f02")) && body.contains(Spec.FactNeedsQuestion.fact("f03")))
            #expect(body.contains(Spec.FactNeedsQuestion.fact("f01")) == stated.isEmpty, "a fact the question says isn't asked about")
        }
        // The task line carries a fact only when that's likelier than its being left out.
        #expect(Need(line: 0, carried: 0.5).answer == .left && Need(line: 0, carried: 0.51).answer == .taskLine && Need(line: 0.4, carried: 0.4).answer == .taskLine)
        // With no task line there's no question to say one: every fact is judged.
        #expect(NeedsSite(task: task, stated: [0]).judged(3) == [1, 2] && NeedsSite(stated: [0]).judged(3) == [0, 1, 2])
        #expect(NeedsSite(task: task, stated: [0]).requests(3) == 1 && NeedsSite(task: task, stated: [0]).requests(1) == 0 && NeedsSite().requests(0) == 0)
        // Every fact said by the question: none is asked about, and each is carried.
        let forwarded = Forwarded { _ in (Data(), "text/plain") }, models = OMLXModels.run
        let wire = try LocalWire(endpoint: models.endpoint, log: try temporaryLog("local.jsonl"), transport: forwarded.transport)
        let carried = try await OMLXFactNeeds(models: models, key: "k", wire: wire).needs(Array(facts.prefix(1)), site: NeedsSite(task: task, stated: [0]))
        #expect(carried == [Need(line: 0, carried: 1)] && carried[0].answer == .taskLine && forwarded.requests.isEmpty)
    }

    @Test("The question itself is judged in a request of its own, the only one that reads the ask: the site, the ask, the question as the brief says it, and one choice of two")
    func whole() async throws {
        let question = "whether the jetty has a ramp"
        let body = try await Self.sent { models, wire in
            _ = try await OMLXFactNeeds(models: models, key: "k", wire: wire).goesOut(question, ask: Self.ask, site: "Boats: a museum")
        }
        for said in ["What the person asked: \(Self.ask)", "The question: What to find out: \(question).", "The site: Boats: a museum", Spec.WholeQuestion.asked, Spec.WholeQuestion.goes, Spec.WholeQuestion.held,
                     "What the person asked shows which it is"] { #expect(body.contains(said), "\(said)") }
        #expect(!body.contains(Spec.FactNeedsQuestion.yes) && !body.contains("f01"))
        #expect(Spec.wholeQuestionPrompt(question, ask: Self.ask, site: nil) == "What the person asked: \(Self.ask)\nThe question: What to find out: \(question).")
        // What's read of the reply is how sure Clef is that it goes out, not the other answer's score.
        for (goes, held) in [(0.82, 0.18), (0.09, 0.91)] {
            let reply = Data(#"{"model":"clef-oQ4e","answers":{"question":{"type":"choice","choice":"\#(goes > held ? "goes" : "held")","confidence":\#(max(goes, held)),"probabilities":{"goes":\#(goes),"held":\#(held)}}}}"#.utf8)
            let forwarded = Forwarded { _ in (reply, "application/json") }, models = OMLXModels.run
            let wire = try LocalWire(endpoint: models.endpoint, log: try temporaryLog("local.jsonl"), transport: forwarded.transport)
            #expect(try await OMLXFactNeeds(models: models, key: "k", wire: wire).goesOut(question, ask: Self.ask, site: nil) == goes)
        }
        // The words as they were scored on 144 questions (2026-12-23): another wording is another judge.
        #expect(SHA256.hash(data: Data(Spec.wholeQuestion.utf8)).map { String(format: "%02x", $0) }.joined().hasPrefix("be8162f5b8b4"))
    }

    /// A question named who had picked a thing, the thing's own name in the line below (the planner, 2026-12-25).
    @Test("With lines beside it, the question's judge reads them and is told what they settle; with none, the request is byte for byte the one it was")
    func beside() async throws {
        let question = "when the boat Juno chose was built", lines = ["Boat: Marigold", "Pier: at most 3"]
        func body(_ beside: [String]?) async throws -> String {
            try await Self.sent { models, wire in
                let judge = OMLXFactNeeds(models: models, key: "k", wire: wire)
                if let beside { _ = try await judge.goesOut(question, beside: beside, ask: Self.ask, site: "Boats: a museum") } else { _ = try await judge.goesOut(question, ask: Self.ask, site: "Boats: a museum") }
            }
        }
        let alone = try await body(nil), none = try await body([]), with = try await body(lines)
        #expect(alone == none && !none.contains("beside"))
        #expect(Self.tells(with, Spec.wholeQuestionBeside) && Self.tells(none, Spec.wholeQuestion) && !Self.tells(none, Spec.wholeQuestionBeside), "it's told what a line settles")
        #expect(with.contains("The lines beside it:") && lines.allSatisfy(with.contains) && with.contains("What the person asked: \(Self.ask)") && with.contains(Spec.WholeQuestion.held))
        #expect(Spec.wholeQuestionPrompt(question, beside: lines, ask: Self.ask, site: nil) == Spec.wholeQuestionPrompt(question, ask: Self.ask, site: nil) + "\nThe lines beside it:\nBoat: Marigold\nPier: at most 3")
        #expect(!Spec.wholeQuestionBeside.contains("reads only the question.") && !Spec.wholeQuestionBeside.contains("own words, and the question."), "it no longer says it reads only the question")
        // The words as they were scored on 2026-12-25: another wording is another judge.
        #expect(SHA256.hash(data: Data(Spec.wholeQuestionBeside.utf8)).map { String(format: "%02x", $0) }.joined().hasPrefix("f247ee1ecb58"))
    }

    @Test("The brief about to go is read in one request, its task line and each line beside what was left out, and never the ask; what's read of the reply is each one's three answers")
    func reads() async throws {
        let facts = [DecidedFact("Juno's size", .equal, [.count(4)], source: .ask), DecidedFact("Laces", .equal, [.text("red laces")], source: .entry(UUID()))]
        let site = NeedsSite(line: "Rinks: skates", task: "Task: get skates.", record: ["Zebra (number)"], form: ["Quagga"])
        func body(_ facts: [DecidedFact], _ site: NeedsSite) async throws -> String {
            try await Self.sent { models, wire in _ = try await OMLXFactNeeds(models: models, key: "k", wire: wire).reads(facts, left: ["my niece Juno"], site: site) }
        }
        let whole = try await body(facts, site)
        for said in ["The site: Rinks: skates", "Its record holds of an order: Zebra (number).", "Its form asks the person for: Quagga.", "Left out on purpose: my niece Juno.", "The task line: Task: get skates.",
                     "l01 Juno's size: 4", "l02 Laces: red laces", Spec.LineReads.asked("l02"), Spec.LineReads.goes, Spec.LineReads.label, Spec.LineReads.words, Spec.LineReads.taskAsked, Spec.LineReads.taskHeld] {
            #expect(whole.contains(said), "\(said)")
        }
        #expect(!whole.contains("What the person asked") && !whole.contains("l03"))
        let lines = try await body(facts, NeedsSite()), task = try await body([], site)
        #expect(!lines.contains(Spec.LineReads.taskAsked) && !lines.contains("The task line:") && !task.contains("Lines:") && !task.contains(Spec.LineReads.words) && task.contains(Spec.LineReads.taskAsked))

        let reply = Data(#"{"model":"clef-oQ4e","answers":{"task":{"type":"choice","choice":"held","confidence":0.7,"probabilities":{"goes":0.3,"held":0.7}},"l01":{"type":"choice","choice":"label","confidence":0.6,"probabilities":{"goes":0.03,"label":0.6,"words":0.37}},"l02":{"type":"choice","choice":"goes","confidence":0.8,"probabilities":{"goes":0.8,"label":0.05,"words":0.15}}}}"#.utf8)
        let forwarded = Forwarded { _ in (reply, "application/json") }, models = OMLXModels.run
        let wire = try LocalWire(endpoint: models.endpoint, log: try temporaryLog("local.jsonl"), transport: forwarded.transport)
        let read = try await OMLXFactNeeds(models: models, key: "k", wire: wire).reads(facts, left: [], site: site)
        #expect(read == BriefRead(task: 0.3, lines: [LineRead(goes: 0.03, label: 0.6, words: 0.37), LineRead(goes: 0.8, label: 0.05, words: 0.15)]) && read.lines.map(\.answer) == [.label, .goes])
        #expect(try await OMLXFactNeeds(models: models, key: "k", wire: wire).reads([], left: ["Juno"], site: NeedsSite(line: "Rinks: skates")) == BriefRead(), "nothing about to go: not asked")
    }

    @Test("Whether a line is a text the person dictated is asked in a request of its own that reads the ask, and what's read of the reply is how sure Clef is that it is")
    func dictated() async throws {
        let ask = "Print \"Well done Juno\" on the mug", line = "Message: Well done Juno"
        let body = try await Self.sent { models, wire in
            _ = try await OMLXFactNeeds(models: models, key: "k", wire: wire).dictated(line, ask: ask, note: "Mugs always say Well done Juno", site: "Mugs: printed")
        }
        for said in ["The line: \(line)", "The person's note the line's words come from: Mugs always say Well done Juno", "The site: Mugs: printed", Spec.DictatedLine.asked, Spec.DictatedLine.yes, Spec.DictatedLine.no] { #expect(body.contains(said), "\(said)") }
        #expect(!body.contains(Spec.WholeQuestion.goes) && Spec.dictatedLinePrompt(line, ask: ask, note: nil, site: nil) == "What the person asked: \(ask)\nThe line: \(line)")
        for (yes, no) in [(0.82, 0.18), (0.09, 0.91)] {
            let reply = Data(#"{"model":"clef-oQ4e","answers":{"line":{"type":"choice","choice":"\#(yes > no ? "dictated" : "other")","confidence":\#(max(yes, no)),"probabilities":{"dictated":\#(yes),"other":\#(no)}}}}"#.utf8)
            let forwarded = Forwarded { _ in (reply, "application/json") }, models = OMLXModels.run
            let wire = try LocalWire(endpoint: models.endpoint, log: try temporaryLog("local.jsonl"), transport: forwarded.transport)
            #expect(try await OMLXFactNeeds(models: models, key: "k", wire: wire).dictated(line, ask: ask, note: nil, site: nil) == yes)
        }
    }

    @Test("The second question goes only for the ask's own facts the first leaves out, with the site and the task line and never what the record holds; with no task line, nothing speaks of one")
    func tells() async throws {
        final class Asked: FactNeeds, @unchecked Sendable {
            let name = "asked", first: [Need]
            var about: [[String]] = []
            init(_ first: [Need]) { self.first = first }
            func needs(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Need] { first }
            func tells(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Double] {
                about.append(facts.map(\.label))
                return facts.indices.map { $0 == 0 ? 0.8 : 0.5 }
            }
            func reads(_ facts: [DecidedFact], left: [String], site: NeedsSite) async throws -> BriefRead { BriefRead(task: site.task.map { _ in 1 }, lines: facts.map { _ in LineRead() }) }
            func goesOut(_ question: String, beside: [String], ask: String, site: String?) async throws -> Double { 1 }
        }
        let facts = [DecidedFact("Item", .equal, [.text("ramp")], source: .ask), DecidedFact("Where", .equal, [.text("the jetty")], source: .ask),
                     DecidedFact("Knee", .equal, [.text("sore")], source: .entry(UUID())), DecidedFact("For", .equal, [.party("Juno")], source: .ask)]
        let judge = Asked([1, 0, 0, 0]), needs = try await judge.judged(facts, site: NeedsSite())
        #expect(judge.about == [["Where", "For"]], "not a needed fact, and never a note's")
        #expect(needs.map(\.answer) == [.line, .tells, .left, .left] && needs.map(\.tells) == [nil, 0.8, nil, 0.5], "a tie leaves it out")
        let none = Asked([1, Need(line: 0.1, carried: 0.8), 0, 1])
        #expect(try await none.judged(facts, site: NeedsSite()).map(\.answer) == [.line, .taskLine, .left, .line] && none.about.isEmpty, "nothing of the ask's left out: not asked")
        let brief = FactBrief.brief(action: "find a ramp", site: nil, facts: facts, needs: needs)
        #expect(brief.kept == ["Item", "Where"] && brief.dropped == ["sore", "Juno"] && brief.text.contains("Where: the jetty"))

        func body(_ task: String?) async throws -> String {
            try await Self.sent { models, wire in
                _ = try await OMLXFactNeeds(models: models, key: "k", wire: wire).tells([facts[1]], site: NeedsSite(line: "Boats: a museum", task: task, record: ["Zebra (text)"], form: ["Quagga"]))
            }
        }
        let with = try await body("Task: find a ramp."), without = try await body(nil)
        for sent in [with, without] {
            #expect(sent.contains("the jetty") && sent.contains("Boats: a museum") && sent.contains(Spec.FactTellsQuestion.yes) && sent.contains(Spec.FactTellsQuestion.no))
            #expect(!sent.contains("Zebra") && !sent.contains("Quagga"), "the record's silence is why the first question left it out")
        }
        #expect(with.contains("the task line the agent reads") && !without.lowercased().contains("task line"))
    }

    /// Of 124 facts the recorded briefs left to the task line, 12 weren't in it: "after work", "New Year swim".
    @Test("A fact the task line is said to carry and doesn't say is judged once more without that answer; one it says, in another form too, and one with no words, aren't")
    func notCarried() async throws {
        final class Asked: FactNeeds, @unchecked Sendable {
            let name = "asked", alone: Double
            var sites: [NeedsSite] = [], about: [[String]] = []
            init(_ alone: Double) { self.alone = alone }
            func needs(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Need] {
                (sites, about) = (sites + [site], about + [facts.map(\.label)])
                return facts.map { _ in site.task == nil ? Need(line: alone) : Need(line: 0.1, carried: 0.8) }
            }
            func tells(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Double] { facts.map { _ in 0 } }
            func reads(_ facts: [DecidedFact], left: [String], site: NeedsSite) async throws -> BriefRead { BriefRead(task: site.task.map { _ in 1 }, lines: facts.map { _ in LineRead() }) }
            func goesOut(_ question: String, beside: [String], ask: String, site: String?) async throws -> Double { 1 }
        }
        let facts = [DecidedFact("Item", .equal, [.text("long ramps")], source: .ask), DecidedFact("Start", .equal, [.text("after work")], source: .ask),
                     DecidedFact("Count", .equal, [.count(2)], source: .ask), DecidedFact("Lift", .equal, [.yesNo(true)], source: .ask)]
        let site = NeedsSite(line: "Boats: a museum", task: "Task: find a long ramp.", record: ["Ramp (text)"], form: ["Start"])
        let judge = Asked(0.7), needs = try await judge.judged(facts, site: site)
        #expect(judge.about == [["Item", "Start", "Count", "Lift"], ["Start"]] && judge.sites[1] == NeedsSite(line: site.line, record: site.record, form: site.form))
        #expect(needs.map(\.answer) == [.taskLine, .line, .taskLine, .taskLine] && needs.map(\.again) == [nil, true, nil, nil])
        #expect(try await Asked(0.3).judged(facts, site: site).map(\.answer) == [.taskLine, .left, .taskLine, .taskLine], "left out, it's looked for")
        // One the question states isn't judged at all, so not again either.
        let stated = Asked(0.7)
        _ = try await stated.judged([facts[1]], site: NeedsSite(task: "What to find out: a ramp.", stated: [0]))
        #expect(stated.sites.count == 1)
    }

    @Test("With no task line, the needs judge isn't offered \"the task line already carries it\", and nothing it reads speaks of one")
    func needs() async throws {
        let facts = [DecidedFact("Item", .equal, [.text("ramp")], source: .ask)]
        func body(_ task: String?) async throws -> String {
            try await Self.sent { models, wire in
                _ = try await OMLXFactNeeds(models: models, key: "k", wire: wire).needs(facts, site: NeedsSite(line: "Boats: a museum", task: task))
            }
        }
        let with = try await body("Task: find a ramp."), without = try await body(nil)
        #expect(with.contains("carried") && with.contains(Spec.FactNeedsQuestion.carried) && with.contains("the task line the agent reads"))
        #expect(!without.contains("carried") && !without.lowercased().contains("task line"))
        for kept in [Spec.FactNeedsQuestion.yes, Spec.FactNeedsQuestion.no] { #expect(without.contains(kept)) }
        #expect(!Spec.factNeedsNoLine.lowercased().contains("task line") && Spec.factNeedsNoLine.contains("(to find the right thing, choose it, or fill in what the site asks for), or whether the agent doesn't need it."))
    }
}
