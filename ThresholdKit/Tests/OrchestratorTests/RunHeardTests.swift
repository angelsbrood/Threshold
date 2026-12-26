import Fields
import Foundation
import Local
@testable import Loop
import MockKit
@testable import Orchestrator
import Providers
import Synchronization
import Testing

/// The web agent is heard (milestone 9): what it said stays with it, and an answer is replied to as one.
extension RunJudgmentTests {
    /// A judgment on an answer's site whose judge finds the page not finished yet.
    func unfinished(_ check: RunAnswerCheck?, in out: URL) throws -> (RunJudgment, Fixed) {
        let judge = Fixed(Self.judgment(.notYet))
        let judging = try RunJudgment(LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: judge, wire: nil), brief: Self.fixture, log: out.appending(path: "judgment.jsonl"), commits: false)
        judging.answerCheck = check
        return (judging, judge)
    }

    @Test("Where the picture doesn't look finished, a page the agent gave an answer on is read, and one read as answering doesn't end the run: no card has it, and the agent is told to go on")
    func givenAnswer() async throws {
        let ended = Self.outcome(.modelEnded("It's taken on the 1st."), last: Self.png())
        let out = try folder(), run = report(out), (judging, _) = try unfinished(Self.answerCheck(ScriptedAnswerReader()), in: out)
        #expect(await judging.atModelEnd(run, outcome: ended, frames: try frames(out), stepsLeft: 5, answers: { true }) == .goBack)
        #expect(judging.answer == nil && judging.answerReadings.isEmpty && judging.lines.map(\.answer?.page) == [nil] && judging.lines.map(\.given?.page) == [.answers] && judging.lines.map(\.verdict) == [.notYet])
        #expect(RunHeard.reply(to: judging.lines.last?.given?.page, told: true) == .notFinished)
        for answers in [nil, { @MainActor in false }] as [(@MainActor () async -> Bool)?] {
            let (unheard, _) = try unfinished(Self.answerCheck(FailingReader()), in: try folder())
            #expect(await unheard.atModelEnd(report(out), outcome: ended, frames: try frames(out), stepsLeft: 5, answers: answers) == .goBack)
            #expect(unheard.answer == nil && unheard.answerReadings.isEmpty && unheard.lines.last?.given == nil)
        }
    }

    @Test("Whatever the page is read as, answering or not, one that can't be read and no page at all change nothing: the run goes back and stops exactly when it would have, and its one time back over a page the judge finds is still there")
    func givenOtherwise() async throws {
        let frames = (0..<4).map { Self.outcome(.modelEnded("It's the 1st."), last: Self.png(0.1 * Double($0 + 1))) }
        let checks = [Self.answerCheck(ScriptedAnswerReader(silent: ["Tariffs"])), Self.answerCheck(ScriptedAnswerReader()), Self.answerCheck(ScriptedAnswerReader(another: ["Tariffs"])), Self.answerCheck(FailingReader()), Self.answerCheck(FailingReader()) { nil }, nil]
        for (place, check) in checks.enumerated() {
            for same in [false, true] {
                let out = try folder(), (heard, _) = try unfinished(check, in: out), (before, _) = try unfinished(check, in: try folder())
                for judging in [heard, before] { judging.rule = RunRule(decided: [], needed: [], pairer: ScriptedPairer()) }
                for step in 0..<4 {
                    let outcome = same ? frames[0] : frames[step], run = report(out), log = try self.frames(out)
                    let now = await heard.atModelEnd(run, outcome: outcome, frames: log, stepsLeft: 5, answers: { true })
                    #expect(now == (await before.atModelEnd(run, outcome: outcome, frames: log, stepsLeft: 5)), "case \(place), \(same), \(step)")
                    // A reading that failed is a failed check of the run's, though it changes no decision.
                    #expect(run.report.contains { $0.hasPrefix("FAIL") } == (check?.reader is FailingReader && check?.page() != nil), "case \(place), \(same), \(step): \(run.report)")
                }
                #expect(heard.answer == nil && heard.answerReadings.isEmpty && heard.wentBackCount == before.wentBackCount)
            }
        }
        // Read as silent under "not yet", then found by the judge: that page still gets its own time back.
        let out = try folder(), (heard, judge) = try unfinished(checks[0], in: out)
        #expect(await heard.atModelEnd(report(out), outcome: frames[0], frames: try self.frames(out), stepsLeft: 5, answers: { true }) == .goBack)
        #expect(heard.lines.last?.given?.page == .silent && heard.lines.last?.answer == nil && judge.asked.withLock { $0.count } == 1)
    }

    @Test("Sent back unread, then an answer on the same screen: the page is read once, not judged again, and never a second time")
    func givenOnTheSameScreen() async throws {
        let ended = Self.outcome(.modelEnded("It's the 1st."), last: Self.png())
        let out = try folder(), (judging, judge) = try unfinished(Self.answerCheck(ScriptedAnswerReader()), in: out)
        #expect(await judging.atModelEnd(report(out), outcome: ended, frames: try frames(out), stepsLeft: 5, answers: { false }) == .goBack)
        // Then it does what the same run unheard does: it goes back once more, and stops as unfinished.
        let unheard = try unfinished(Self.answerCheck(ScriptedAnswerReader()), in: try folder()).0
        for one in [judging, unheard] { one.rule = RunRule(decided: [], needed: [], pairer: ScriptedPairer()) }
        _ = await unheard.atModelEnd(report(out), outcome: ended, frames: try frames(out), stepsLeft: 5)
        for decision in [.goBack, .stop(Judged(point: .modelEnded, verdict: .notYet, reason: .notFinished))] as [RunJudgment.Decision] {
            #expect(await unheard.atModelEnd(report(out), outcome: ended, frames: try frames(out), stepsLeft: 5) == decision)
            #expect(await judging.atModelEnd(report(out), outcome: ended, frames: try frames(out), stepsLeft: 5, answers: { true }) == decision)
        }
        #expect(judge.asked.withLock { $0.count } == 1 && judging.answer == nil && judging.lines.map(\.made) == [1, 0] && judging.lines.last?.given?.page == .answers)
        #expect(judging.wentBackCount == unheard.wentBackCount && judging.lines.last?.verdict == .notYet)
        let counts = Counts(), (silent, _) = try unfinished(Self.answerCheck(counts), in: try folder())
        silent.rule = RunRule(decided: [], needed: [], pairer: ScriptedPairer())
        for _ in 0..<3 { _ = await silent.atModelEnd(report(out), outcome: ended, frames: try frames(out), stepsLeft: 5, answers: { true }) }
        #expect(counts.read.withLock { $0 } == 1)
    }

    /// Reads every page as silent, and counts.
    final class Counts: AnswerReader {
        let name = "counts"
        let read = Mutex(0)
        func read(_ question: AnswerQuestion) async throws -> AnswerReading {
            read.withLock { $0 += 1 }
            return AnswerReading(answers: 0.1, another: 0.1, silent: 0.8)
        }
    }

    @Test("Row 14 counts the reading of the agent's words, once a step, beside the page's; the report names it, and left out of the count the row fails naming the gap")
    func rowFourteenCountsTheWords() async throws {
        let out = try folder(), models = OMLXModels()
        let transport: LocalWire.Transport = { request in
            let words = String(decoding: request.httpBody ?? Data(), as: UTF8.self).contains(WordsSpec.question)
            return (Data((words ? #"{"model":"clef-oQ4e","answers":{"words":{"type":"choice","choice":"answer","confidence":0.9,"probabilities":{"answer":0.9,"question":0.02,"cannot":0.05,"finished":0.03}}}}"#
                            : #"{"model":"clef-oQ4e","answers":{"page":{"type":"choice","choice":"silent","confidence":0.9,"probabilities":{"answers":0.05,"another":0.05,"silent":0.9}}}}"#).utf8),
                    HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!)
        }
        let wire = try LocalWire(endpoint: models.endpoint, log: out.appending(path: "local.jsonl"), transport: transport)
        let facts = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [:]), needs: ScriptedFactNeeds(), pairer: ScriptedPairer(), words: OMLXWordsReader(models: models, key: "k", wire: wire))
        let judging = try RunJudgment(LocalLayer(mode: .omlx, briefs: ScriptedBriefWriter(), judge: Fixed(Self.judgment(.notYet)), wire: wire, facts: facts),
                                      brief: Self.fixture, log: out.appending(path: "judgment.jsonl"), commits: false)
        judging.answerCheck = Self.answerCheck(OMLXAnswerReader(models: models, key: "k", wire: wire))
        let heard = RunHeard(judging, asked: "the brief"), run = report(out), ended = Self.outcome(.modelEnded("It's the 1st."), last: Self.png())
        #expect(await judging.atModelEnd(run, outcome: ended, frames: try frames(out), stepsLeft: 5, answers: heard.answers(run, ended)) == .goBack)
        // Asked for again to pick the reply: the reading stands.
        #expect(await heard.words(run, ended) == .answer)
        #expect(judging.wordsRequests == 1 && judging.answerRequests == 1 && wire.records.count == 2)
        judging.close()
        judging.noteWire(run, briefs: 0)
        #expect(run.report.joined().contains(", the answer's 1, the agent's words' 1)"), "\(run.report)")
        // The stand-in judge's line says a request it never sent: the gap is that alone.
        let made = try #require(judging.boundary(briefs: 0).wire?.made), judged = judging.lines.map(\.made).reduce(0, +)
        #expect(made == 2 + judged)
    }

    @Test("Only words read as an answer have the page read: not that it can't go on, a question, that it's done, or words that aren't clear")
    func onlyAnAnswer() async throws {
        for (words, reads) in [(AgentsWords.answer, 1), (.cannot, 0), (.question, 0), (.finished, 0), (nil, 0)] as [(AgentsWords?, Int)] {
            let said = "It's the 1st.", out = try folder(), counts = Counts()
            let facts = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [:]), needs: ScriptedFactNeeds(), pairer: ScriptedPairer(), words: ScriptedWordsReader(words.map { [said: $0] } ?? [:]))
            let judging = try RunJudgment(LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: Fixed(Self.judgment(.notYet)), wire: nil, facts: facts),
                                          brief: Self.fixture, log: out.appending(path: "judgment.jsonl"), commits: false)
            judging.answerCheck = Self.answerCheck(counts)
            let ended = Self.outcome(.modelEnded(said), last: Self.png()), run = report(out)
            #expect(await judging.atModelEnd(run, outcome: ended, frames: try frames(out), stepsLeft: 5, answers: RunHeard(judging, asked: "the brief").answers(run, ended)) == .goBack)
            #expect(counts.read.withLock { $0 } == reads, "\(words?.rawValue ?? "not clear")")
        }
    }

    @Test("On a site that commits to something the agent's words settle nothing: the page isn't read")
    func givenWhereItCommits() async throws {
        let out = try folder(), judging = try makeJudgment(Fixed(Self.judgment(.notYet)), in: out), counts = Counts()
        judging.answerCheck = Self.answerCheck(counts)
        #expect(await judging.atModelEnd(report(out), outcome: Self.outcome(.modelEnded("Done: it's £4."), last: Self.png()), frames: try frames(out), stepsLeft: 5, answers: { true }) == .goBack)
        #expect(counts.read.withLock { $0 } == 0 && judging.lines.last?.given == nil && judging.answer == nil)
    }
}

@Suite("The web agent is heard (milestone 9)", .serialized)
@MainActor
struct RunHeardTests {
    @Test("An answer's reply says why home didn't take it only where the agent was told all the page's reader had; what isn't read as an answer gets the sentence every end of turn gets")
    func replies() {
        #expect(RunHeard.reply(to: .silent, told: true) == .notOnThePage && RunHeard.reply(to: .another, told: true) == .anotherThing)
        for page in AnswerReading.Page.allCases { #expect(RunHeard.reply(to: page, told: false) == .notFinished) }
        #expect(RunHeard.reply(to: nil, told: true) == .notFinished && RunHeard.reply(to: .answers, told: true) == .notFinished)
        #expect(RunHeard.sentence(RunJudgment.toTheAnswer("The brief."), after: "The brief.").hasPrefix("The page you stopped on doesn't answer"))
        #expect(RunHeard.sentence("Another brief.", after: "The brief.") == RunHeard.Reply.notFinished.rawValue, "never a brief that isn't the agent's")
    }

    @Test("The replies are Threshold's own words: a detail they hold is set aside only in a run that hears its agent")
    func ownWords() {
        for reply in RunHeard.Reply.allCases { #expect(RunHeard.own.contains(reply.rawValue)) }
        for line in [Saying.intro, Rounds.line, RunJudgment.nothingMoved] { #expect(RunHeard.own.contains(line)) }
        // "opened" is a word of the replies' alone.
        let brief = RunBrief(brief: Brief(text: "Find a shirt.", dropped: ["opened", "Tomasz"]), mode: .scripted, writer: "w", took: .zero, task: "t", notes: 0, names: [], unshown: false, register: .general)
        #expect(RunScreen(brief: brief, startURL: nil).leftOut == ["opened", "Tomasz"])
        #expect(RunScreen(brief: brief, startURL: nil, hears: true).leftOut == ["Tomasz"])
        // The same for the two sentences a run that holds its forms adds: "looked" is theirs alone.
        let other = RunBrief(brief: Brief(text: "Find a shirt.", dropped: ["looked", "Tomasz"]), mode: .scripted, writer: "w", took: .zero, task: "t", notes: 0, names: [], unshown: false, register: .general)
        #expect(RunScreen(brief: other, startURL: nil).leftOut == ["looked", "Tomasz"] && RunScreen(brief: other, startURL: nil, holds: true).leftOut == ["Tomasz"])
    }

    /// The stand-in's run, whose agent ends its turn with `words` and is judged by `judge`.
    static func run(_ reader: any AnswerReader, words: any WordsReader, hears: Bool = true) async throws -> (RunRecord, String, [StepRequest]) {
        let family = try GroundFamily.kit(GroundKitTests.help, expect: GroundKitTests.expect(GroundKitTests.help, KitTarget(item: "direct-debit", fact: "day", value: "The 1st of each month")))
        let task = "Find out which day Brook Energy takes the direct debit."
        var hearsAll: Hears?
        let (record, report, _) = try await GeneralityTests.run(family, task: task, ground: Ground.standard.adding(family)) {
            $0.executors = {
                let made = Hears($0.standIn)
                hearsAll = made
                return made
            }
            $0.local = .scripted
            $0.hearsAgent = hears
            $0.facts = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [task: DecidedTask(action: "find out the day", question: task, facts: [])]), needs: ScriptedFactNeeds(), pairer: ScriptedPairer(),
                                  answers: reader, words: words)
        }
        return (record, report, hearsAll?.requests ?? [])
    }

    final class Hears: StepProvider {
        let standIn: any StepProvider
        private(set) var requests: [StepRequest] = []
        var name: String { standIn.name }
        init(_ standIn: any StepProvider) { self.standIn = standIn }
        func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
            requests.append(request)
            return try await standIn.step(request, log: log)
        }
    }

    /// Reads any words as one thing.
    struct Always: WordsReader {
        let name = "always"
        var words: AgentsWords
        func read(_ text: String, asked: String) async throws -> WordsReading {
            WordsReading(answer: words == .answer ? 1 : 0, question: words == .question ? 1 : 0, cannot: words == .cannot ? 1 : 0, finished: words == .finished ? 1 : 0)
        }
    }

    @Test("Orchestrator: sent back, the agent has its own words and the reply in its history from then on, and its brief never changes; off, the brief changes and its words are gone, as before")
    func inARun() async throws {
        let another = ScriptedAnswerReader(another: ["Direct debit"])
        let (record, report, requests) = try await Self.run(another, words: Always(words: .answer))
        #expect(record.bounced && Set(requests.map(\.brief)).count == 1, "\(report)")
        let from = try #require(requests.firstIndex { !$0.said.isEmpty })
        #expect(from > 0 && requests[from...].allSatisfy { $0.said.first?.reply == RunHeard.Reply.anotherThing.rawValue && $0.historyText.contains(Saying.intro) })
        #expect(report.contains("read by always: answer") && !report.contains("The 1st of each month"))
        let (_, _, others) = try await Self.run(another, words: Always(words: .cannot))
        #expect(others.last?.said.first?.reply == RunHeard.sentence(RunJudgment.toTheAnswer(""), after: ""))
        let (_, _, before) = try await Self.run(another, words: Always(words: .answer), hears: false)
        #expect(before.allSatisfy { $0.said.isEmpty } && Set(before.map(\.brief)).count == 2 && before.last?.brief.contains(RunJudgment.toTheAnswer("")) == true)
    }
}
