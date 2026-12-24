import Fields
import Foundation
import Invariants
import Local
import MockKit
@testable import Orchestrator
import Providers
import Synchronization
import Testing

/// Milestone 9, B4: on a site that commits to nothing, the page the judge found the answer on is
/// held to what was asked, from the site's records, before it reaches the card.
extension RunJudgmentTests {
    static let tariffs = Answer(host: "help.threshold.test", subject: "Tariffs", facts: [Fact("Green tariff", .text("Renewable"), origin: .site)])

    static func answerCheck(_ reader: any AnswerReader, page: @escaping @MainActor () -> Answer? = { tariffs }) -> RunAnswerCheck {
        RunAnswerCheck(ask: "Which day is it taken?", site: "Help: Answers", reader: reader, page: page)
    }

    struct FailingReader: AnswerReader {
        struct Down: Error {}
        let name = "failing"
        func read(_ question: AnswerQuestion) async throws -> AnswerReading { throw Down() }
    }

    /// A judgment on an answer's site whose judge always finds the answer.
    func finding(_ check: RunAnswerCheck?, in out: URL) throws -> RunJudgment {
        let judging = try RunJudgment(LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: Fixed(Self.judgment(.ready)), wire: nil),
                                      brief: Self.fixture, log: out.appending(path: "judgment.jsonl"), commits: false)
        judging.answerCheck = check
        return judging
    }

    @Test("A page read as another or silent sends the loop back once, then stops it with no answer, naming the reading; one read as answering ends the run with the page as it was read")
    func heldToWhatWasAsked() async throws {
        let ended = Self.outcome(.modelEnded("Found it."), last: Self.png()), moved = Self.outcome(.modelEnded("Found it."), last: Self.png(0.4))
        for (reader, page, said) in [(ScriptedAnswerReader(another: ["Tariffs"]), AnswerReading.Page.another, "it's about something else"),
                                     (ScriptedAnswerReader(silent: ["Tariffs"]), .silent, "it doesn't say")] {
            let out = try folder(), run = report(out)
            let judging = try finding(Self.answerCheck(reader), in: out)
            #expect(await judging.atModelEnd(run, outcome: ended, frames: try frames(out), stepsLeft: 5) == .goBack)
            #expect(await judging.atModelEnd(run, outcome: moved, frames: try frames(out), stepsLeft: 4)
                == .stop(Judged(point: .modelEnded, verdict: .notYet, reason: .noAnswer, failed: said)))
            #expect(judging.answerReadings.map(\.page) == [page, page] && judging.answer == nil && !judging.wentBack)
            #expect(judging.lines.map(\.answer?.page) == [page, page] && judging.lines.map(\.judged) == [.ready, .ready] && judging.lines.map(\.verdict) == [.notYet, .notYet])
            let said = run.report.joined(separator: "\n")
            #expect(said.contains("the loop goes back once, with the brief and a fixed sentence") && !said.contains("Tariffs") && !said.contains("Renewable"), "\(said)")
        }
        // A page that answers the second time ends the run, with that page and no later one.
        let out = try folder()
        var shown: Answer? = Self.tariffs
        let judging = try finding(Self.answerCheck(ScriptedAnswerReader(another: ["Tariffs"])) { shown }, in: out)
        #expect(await judging.atModelEnd(report(out), outcome: ended, frames: try frames(out), stepsLeft: 5) == .goBack)
        let right = Answer(host: "help.threshold.test", subject: "Direct debit", facts: [Fact("Payment day", .text("The 1st"), origin: .site)])
        shown = right
        #expect(await judging.atModelEnd(report(out), outcome: moved, frames: try frames(out), stepsLeft: 1)
            == .stop(Judged(point: .modelEnded, verdict: .ready, reason: .answered)))
        shown = Self.tariffs
        #expect(judging.answer == right && judging.answerReadings.map(\.page) == [.another, .answers])
    }

    @Test("On the screen it was sent back from, a page that didn't answer isn't judged or read again: the run stops with no answer, sent back no more often than before")
    func answerSameScreen() async throws {
        let ended = Self.outcome(.modelEnded("Found it."), last: Self.png()), out = try folder(), judging = try finding(Self.answerCheck(ScriptedAnswerReader(another: ["Tariffs"])), in: out)
        #expect(await judging.atModelEnd(report(out), outcome: ended, frames: try frames(out), stepsLeft: 5) == .goBack)
        #expect(await judging.atModelEnd(report(out), outcome: ended, frames: try frames(out), stepsLeft: 5)
            == .stop(Judged(point: .modelEnded, verdict: .notYet, reason: .noAnswer, failed: "it's about something else")))
        #expect(judging.answerReadings.count == 1 && judging.answer == nil)
    }

    @Test("With no steps left it stops at once; a reading that fails, and a run with nothing to hold the page to, stop as not judged; no page that states anything is no answer, and none of the three is read")
    func answerFailsClosed() async throws {
        let ended = Self.outcome(.modelEnded("Found it."), last: Self.png())
        func end(_ check: RunAnswerCheck?, stepsLeft: Int = 5) async throws -> (RunJudgment.Decision, RunJudgment, RoomCheck) {
            let out = try folder(), run = report(out), judging = try finding(check, in: out)
            return (await judging.atModelEnd(run, outcome: ended, frames: try frames(out), stepsLeft: stepsLeft), judging, run)
        }
        let last = try await end(Self.answerCheck(ScriptedAnswerReader(another: ["Tariffs"])), stepsLeft: 0)
        #expect(last.0 == .stop(Judged(point: .modelEnded, verdict: .notYet, reason: .noAnswer, failed: "it's about something else")))
        let failed = try await end(Self.answerCheck(FailingReader()))
        #expect(failed.0 == .stop(Judged(point: .modelEnded, verdict: .notYet, reason: .notJudged)) && failed.1.answerReadings.isEmpty)
        #expect(failed.2.report.contains { $0.hasPrefix("FAIL") && $0.contains("read whether the page answers what was asked: Down") }, "\(failed.2.report)")
        let unheld = try await end(nil)
        #expect(unheld.0 == .stop(Judged(point: .modelEnded, verdict: .notYet, reason: .notJudged)) && unheld.1.answer == nil)
        let nothing = try await end(Self.answerCheck(FailingReader()) { nil })
        #expect(nothing.0 == .stop(Judged(point: .modelEnded, verdict: .ready, reason: .noAnswer)) && !nothing.2.report.contains { $0.hasPrefix("FAIL") })
    }

    @Test("Going back over a page that didn't answer, the provider gets its brief and one fixed sentence, with nothing from the page, and so too for a page not yet reached where nothing is committed to; where something is, the brief's own")
    func backToTheAnswer() async throws {
        let ended = Self.outcome(.modelEnded("Found it."), last: Self.png())
        let brief = RunBrief(brief: Self.fixture, mode: .scripted, writer: "w", took: .zero, task: "t", notes: 0, names: [], unshown: false, register: .general(asked: [], commits: false))
        let out = try folder(), judging = try finding(Self.answerCheck(ScriptedAnswerReader(another: ["Tariffs"])), in: out)
        #expect(await judging.atModelEnd(report(out), outcome: ended, frames: try frames(out), stepsLeft: 5) == .goBack)
        #expect(judging.goBackText(brief) == brief.providerText
            + "\n\nThe page you stopped on doesn't answer what you were asked to find out. Go on from the screen as it is now to the page that does, or say in one sentence why it can't be found here.")
        let notYet = try makeJudgment(Fixed(Self.judgment(.notYet)), in: try folder())
        #expect(await notYet.atModelEnd(report(out), outcome: ended, frames: try frames(out), stepsLeft: 5) == .goBack)
        #expect(notYet.goBackText(brief) == brief.sharperText && brief.sharperText != judging.goBackText(brief))
        let early = try RunJudgment(LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: Fixed(Self.judgment(.notYet)), wire: nil), brief: Self.fixture,
                                    log: try folder().appending(path: "judgment.jsonl"), commits: false)
        #expect(await early.atModelEnd(report(out), outcome: ended, frames: try frames(out), stepsLeft: 5) == .goBack)
        #expect(early.goBackText(brief) == RunJudgment.toTheAnswer(brief.providerText))
    }

    @Test("What the notes settled goes with the question, and the names of the site's pages; what the ask or its act says doesn't, being in the ask")
    func noted() {
        let note = DecidedFact("Pass", .equal, [.text("the monthly one")], source: .entry(UUID()))
        let decided = [DecidedFact("Fee", .equal, [.text("joining fee")], source: .ask), note, DecidedFact("Act", .equal, [.text("find out")], source: .act)]
        #expect(RunAnswerCheck.noted(decided) == [note])
        var check = Self.answerCheck(ScriptedAnswerReader())
        check.noted = RunAnswerCheck.noted(decided)
        check.pages = ["Tariffs", "Direct debit"]
        #expect(check.question(Self.tariffs) == AnswerQuestion(ask: "Which day is it taken?", noted: [note], site: "Help: Answers", page: Self.tariffs, pages: ["Tariffs", "Direct debit"]))
    }

    @Test("Row 14 counts each reading of a page's answer; the report names it, and left out of the count the row fails naming the gap")
    func rowFourteenCountsTheAnswer() async throws {
        let out = try folder()
        let transport: LocalWire.Transport = { request in
            (Data(#"{"model":"clef-oQ4e","answers":{"page":{"type":"choice","choice":"another","confidence":0.9,"probabilities":{"answers":0.05,"another":0.9,"silent":0.05}}}}"#.utf8),
             HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!)
        }
        let models = OMLXModels()
        let wire = try LocalWire(endpoint: models.endpoint, log: out.appending(path: "local.jsonl"), transport: transport)
        // The judge is a stand-in that makes no request; its two lines each say one, with a frame.
        let judging = try RunJudgment(LocalLayer(mode: .omlx, briefs: ScriptedBriefWriter(), judge: Fixed(Self.judgment(.ready)), wire: wire),
                                      brief: Self.fixture, log: out.appending(path: "judgment.jsonl"), commits: false)
        judging.answerCheck = Self.answerCheck(OMLXAnswerReader(models: models, key: "k", wire: wire))
        let ended = Self.outcome(.modelEnded("Found it."), last: Self.png())
        let run = report(out), frames = try frames(out)
        _ = await judging.atModelEnd(run, outcome: ended, frames: frames, stepsLeft: 5)
        _ = await judging.atModelEnd(run, outcome: Self.outcome(.modelEnded("Found it."), last: Self.png(0.4)), frames: frames, stepsLeft: 4)
        #expect(judging.answerRequests == 2 && wire.records.count == 2)
        judging.close()
        judging.noteWire(run, briefs: 0)
        #expect(run.report.joined().contains(", the answer's 2)"), "\(run.report)")
        // The two judgments are counted as sent though the stand-in judge sent none: the gap is those alone.
        let made = try #require(judging.boundary(briefs: 0).wire?.made)
        #expect(made == 2 + judging.lines.map(\.made).reduce(0, +))
    }
}

/// The same in a whole run, in the fake room with the stand-ins.
@Suite("An answer held to what was asked, in a run (milestone 9, B4)", .serialized)
@MainActor
struct AnswerCheckRunTests {
    /// The run's stand-in, keeping each step's brief as the provider gets it.
    final class Hears: StepProvider {
        let standIn: any StepProvider
        private(set) var briefs: [String] = []
        var name: String { standIn.name }
        init(_ standIn: any StepProvider) { self.standIn = standIn }
        func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
            briefs.append(request.brief)
            return try await standIn.step(request, log: log)
        }
    }

    static func run(_ reader: any AnswerReader) async throws -> (RunRecord, String, briefs: [String]) {
        let family = try GroundFamily.kit(GroundKitTests.help, expect: GroundKitTests.expect(GroundKitTests.help, KitTarget(item: "direct-debit", fact: "day", value: "The 1st of each month")))
        let task = "Find out which day Brook Energy takes the direct debit."
        var hears: Hears?
        let (record, report, _) = try await GeneralityTests.run(family, task: task, ground: Ground.standard.adding(family)) {
            $0.executors = {
                let made = Hears($0.standIn)
                hears = made
                return made
            }
            $0.local = .scripted
            $0.facts = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [task: DecidedTask(action: "find out the day", question: task, facts: [])]), needs: ScriptedFactNeeds(), pairer: ScriptedPairer(),
                                  answers: reader)
        }
        return (record, report, hears?.briefs ?? [])
    }

    @Test("Orchestrator: a run that stops on a page read as another goes back once, then stops with no answer, nothing on its card, and only from then on is the provider told the page doesn't answer; one read as answering ends answered. Both keep their reading, and the report holds nothing of the page's")
    func orchestratorHoldsTheAnswer() async throws {
        let (wrong, report, told) = try await Self.run(ScriptedAnswerReader(another: ["Direct debit"]))
        #expect(wrong.endState == .judged(Judged(point: .modelEnded, verdict: .notYet, reason: .noAnswer, failed: "it's about something else")), "\(report)")
        // It ends its turn again on the same page, which isn't read a second time.
        #expect(wrong.answerReadings.map(\.page) == [.another] && wrong.bounced && wrong.footprint?.answer == nil)
        #expect(!report.contains("The 1st of each month"))
        let sentence = RunJudgment.toTheAnswer(""), from = try #require(told.firstIndex { $0.contains(sentence) })
        #expect(from > 0 && told[from...].allSatisfy { $0.contains(sentence) })
        let (right, answered, unsent) = try await Self.run(ScriptedAnswerReader())
        #expect(right.endState == .answered(GroundKitTests.directDebit) && right.answerReadings.map(\.page) == [.answers] && !right.bounced, "\(answered)")
        #expect(!unsent.isEmpty && !unsent.contains { $0.contains(sentence) })
        #expect(answered.contains("held to what was asked by the stand-in (every page but those it's told): it answers it; answers 1.00, another 0.00, silent 0.00"))
    }

    /// Keeps each question, and reads every page as answering.
    final class Keeps: AnswerReader {
        let name = "keeps"
        let asked = Mutex<[AnswerQuestion]>([])
        func read(_ question: AnswerQuestion) async throws -> AnswerReading {
            asked.withLock { $0.append(question) }
            return AnswerReading(answers: 1, another: 0, silent: 0)
        }
    }

    @Test("Orchestrator: the question holds the ask, the site's line, which a run given no book has from the site itself, the page it stopped on and its site's pages by name; nothing another page states")
    func orchestratorNamesThePages() async throws {
        let keeps = Keeps()
        _ = try await Self.run(keeps)
        let asked = keeps.asked.withLock { $0 }, names = GroundKitTests.help.items.map(\.name)
        #expect(asked.count == 1 && asked.first?.page == GroundKitTests.directDebit && asked.first?.pages == names && names.count > 1)
        #expect(asked.first?.ask == "Find out which day Brook Energy takes the direct debit.")
        #expect(asked.first?.site == "\(GroundKitTests.help.name): \(GroundKitTests.help.tagline)")
    }

    @Test("Orchestrator: a reading that fails stops the run as not judged, and nothing reaches the card")
    func orchestratorStopsOnAFailedReading() async throws {
        let (record, report, _) = try await Self.run(RunJudgmentTests.FailingReader())
        #expect(record.endState == .judged(Judged(point: .modelEnded, verdict: .notYet, reason: .notJudged)) && record.footprint?.answer == nil && !record.passed, "\(report)")
    }
}
