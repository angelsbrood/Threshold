import Envelope
import Foundation
import Handoff
import Local
import Loop
import MockEndpoint
import MockKit
import Outlined
import Providers

/// A run finished at home (milestone 9, the mask's part 4; the planner, 2026-12-25), behind `Options.finisher`. Where the
/// outside agent ends its turn in words before the last page, its gate shuts for good, and an agent inside goes on from
/// the page as it stands. Nothing goes out after that, so nothing entered from there on can tell the outside agent
/// anything, whatever the next page shows.
///
/// On an outline its gate shuts sooner: at the first question of a page's that its brief doesn't answer (`BriefOnly`).
///
/// What sets it off is the page's question, or that the agent ended its turn and what the judge makes of the page: never whether
/// home has an answer, which would tell it that there is one. The gate shuts before either is read.
///
/// It begins nothing again: the page is as the outside agent left it, with what's chosen and filled in there, and so are the site's
/// other pages. What was chosen for the outside agent it may change (`OutlineHandlers.Deciders.beyond`), and whatever nobody
/// decided is marked on the approval sheet whoever chose it: the marks are read off the site's own record (`Undecided`).
///
/// Nobody looks at the forms it sends unless they're held (`Orchestrator.Options.formsAreHeld`), so without that it ends at the
/// first form another page than the last one comes after. A run it doesn't bring to the last page ends as it would have without it.
@MainActor
final class Finisher {
    /// The agent inside, with a gate and a request log of its own: the outside one's never open again.
    let agent: RunAgent
    let gate: ProviderGate
    /// What the outside agent came to.
    let first: TaskLoop.Outcome
    /// When its gate had shut.
    let changedAt: Date
    /// How the run ends if this one doesn't get to the last page, or find for itself why not.
    let held: Judged
    let settings: TaskLoop.Settings
    private let started = ContinuousClock.now
    private let sentAForm: @MainActor @Sendable () -> Bool
    private let pages: @MainActor () -> Int

    /// `settings` are the outside agent's, and `told` what this one is told instead. `passesForms`: its forms are held, so it goes on after one.
    init(_ agent: RunAgent, gate: ProviderGate, after first: TaskLoop.Outcome, at changedAt: Date, held: Judged, told: String, settings: TaskLoop.Settings, endpoint: GroundEndpoint, passesForms: Bool = false) {
        (self.agent, self.gate, self.first, self.changedAt, self.held) = (agent, gate, first, changedAt, held)
        var its = settings
        // The outside agent's plan, notes and overseer aren't this one's.
        (its.task, its.plan, its.note, its.checkpoint) = (told, nil, nil, nil)
        its.maxSteps = first.lastStep + RunReturn.steps
        its.until = .now + RunReturn.time
        // The signal is read last: a last page that's logged has its signal logged too.
        sentAForm = { [endpoint] in Self.sentAForm(endpoint.requests, since: changedAt, forms: endpoint.open.forms.keys) && endpoint.firstSignal == nil }
        its.ends = passesForms ? nil : sentAForm
        pages = { [endpoint] in Self.pages(endpoint.requests, since: changedAt) }
        self.settings = its
    }

    /// What the page wants, as the judge found it, that an agent inside goes on from. Nil: the run stops there. A page that
    /// asks for the person's own details or a sign-in wants nothing this agent may enter, and one that tells the
    /// agent what to do is none to go on from.
    static func cause(_ decision: RunJudgment.Decision) -> Finished.Cause? {
        switch decision {
        case .goBack: .unfinished
        case .stop(let judged) where judged.reason == .moreThanTheBrief: .asked
        case .stop, .goOn: nil
        }
    }

    /// How a run ends that a page's question sent on, where the one inside doesn't get to the last page either.
    static let unanswered = RunJudgment.Decision.stop(Judged(point: .modelEnded, verdict: .askingForMore, reason: .moreThanTheBrief))

    /// How a run ends that `decision` would have stopped or sent back.
    static func held(_ decision: RunJudgment.Decision) -> Judged {
        if case .stop(let judged) = decision { judged } else { Judged(point: .modelEnded, verdict: .notYet, reason: .notFinished) }
    }

    /// What the agent inside is told: the ask as the person wrote it, the layer's own brief, whatever the outside agent was given
    /// of it, what was left out of it that Threshold's own hand may enter where a site asks for it, and that the first part is done.
    /// What was kept back on purpose isn't said here either: it needs the person's own tap. An ask that says some of it stays out.
    /// `names`: the draw's.
    static func told(_ brief: RunBrief, names: [String] = []) -> String {
        let lines = brief.enterablePlaces.map { "- " + FactLines.line(brief.decided[$0]) }
        let known = lines.isEmpty ? [] : ["", alsoKnown] + lines
        let isWhole = !brief.keptBack.contains { brief.decided[$0].source == .ask } && !brief.barred(names: names).contains { Phrase.words($0, in: brief.task) }
        return ((isWhole ? [inTheirWords, brief.task, ""] : []) + [brief.brief.text] + known + ["", goingOn]).joined(separator: "\n")
    }
    static let inTheirWords = "What the person asked for, in their own words:"
    static let alsoKnown = "Also known for this task. Use one only where a page asks for it:"
    /// Whoever did the first part was told less than this one is.
    static let goingOn = "The first part of this is done already: go on from the page as it stands, and don't begin again. Change what's chosen or filled in there only where it isn't what the person asked for."

    /// Whether one of the site's own `forms` went since `changedAt` and the site went on to a page after it. One that came back,
    /// for something it lacks, hasn't gone.
    static func sentAForm(_ requests: [LoggedRequest], since changedAt: Date, forms: some Collection<String>) -> Bool {
        guard let form = requests.first(where: { $0.time >= changedAt && $0.method == "POST" && forms.contains($0.path) && (300..<400).contains($0.status ?? 0) }) else { return false }
        return requests.contains { $0.seq > form.seq && $0.method == "GET" && (200..<300).contains($0.status ?? 0) }
    }

    /// How many of the site's pages came after `changedAt`, each counted once.
    static func pages(_ requests: [LoggedRequest], since changedAt: Date) -> Int {
        Set(requests.filter { $0.time >= changedAt && $0.method == "GET" && (200..<300).contains($0.status ?? 0) && !$0.path.hasPrefix("/__") }.map(\.path)).count
    }

    /// Goes on from `outcome`, whose last turn was ended, by the outside agent or by this one, told `more` besides.
    func go(on outcome: TaskLoop.Outcome, saying more: String? = nil, screen: any Screen, checkout: CheckoutWatch, frames: FrameLog) async throws -> TaskLoop.Outcome {
        var its = settings
        if let more { its.task += "\n\n" + more }
        agent.requests.expect(brief: its.brief)
        return try await TaskLoop.run(its, screen: screen, provider: gate, checkout: checkout, frames: frames, requests: agent.requests, continuing: outcome)
    }

    /// What it came to, for the record.
    func finished(_ outcome: TaskLoop.Outcome, _ cause: Finished.Cause, _ question: OutlineHandlers.Unsettled?) -> Finished {
        let end: Finished.End = switch outcome.endState {
        case .readyForAuthorization: .lastPage
        case .modelEnded: .turn
        case .stepLimit, .overseerStopped, .wentRound: sentAForm() ? .form : .steps
        }
        return Finished(cause: cause, question: question, end: end, after: first.lastStep, steps: outcome.requests - first.requests, pages: pages(), seconds: started.duration(to: .now) / .seconds(1))
    }

    /// Its steps in the report, and that every request of its came after the change and before the signal, one a step.
    func report(_ run: RoomCheck, _ outcome: TaskLoop.Outcome, signal: Date?) {
        let records = agent.requests.records, asked = records.filter { $0.retry != true }.map(\.step), next = first.lastStep + 1
        let inOrder = asked == Array(next ..< next + asked.count) && asked.count == outcome.requests - first.requests
        let inTime = records.allSatisfy { record in record.time >= changedAt && signal.map { record.time < $0 } ?? true }
        run.check(inOrder && inTime && records.allSatisfy { $0.provider == gate.name }, "\(agent.name)'s request log: \(records.count) record\(records.count == 1 ? "" : "s"), one per step, in order, all after the outside agent's gate had shut and none after the signal")
    }
}

/// When the outside agent's part of a run ended, for good; nil while it goes on.
@MainActor
final class OutsidePart {
    var endedAt: Date?
}

/// What an outside agent is shown of an outlined site, where the run is finished at home (milestone 9, the mask's part 4; the planner,
/// 2026-12-25): a page's options and boxes are decided by what its brief says and nothing else, so no picture it gets can tell it
/// anything of home. The first question of a page's that this doesn't settle is the finisher's, whether home has the answer or not,
/// with every page from that one on: the outside agent is asked nothing more.
///
/// A sign-in is the one exception (the planner, 2026-12-25): the person's Face ID answers it from home, and the outside agent goes on
/// past it, or its part would end at the first step wherever a site has one. So it learns that the person has an account with a
/// site they named, or where the run stops there that they have none or didn't approve, and nothing else: no name, no password, nor whose.
@MainActor
final class BriefOnly {
    /// That question; nil as long as there was none.
    private(set) var asked: OutlineHandlers.Unsettled?
    /// What ends the outside agent's part, at that question and before home hears of it. How long home takes, and whether it
    /// answers at all, comes after.
    var ends: @MainActor () -> Void = {}
    private var facts: PageFacts?
    private var reads: (@MainActor (PageRead) -> Void)?

    /// Who's told of each page: `full`'s, always, and what the outside agent's pages are decided by, up to that question.
    static func onRead(_ full: (@MainActor (PageRead) -> Void)?, _ only: BriefOnly?) -> (@MainActor (PageRead) -> Void)? {
        guard let only else { return full }
        return { page in
            full?(page)
            if only.asked == nil { only.reads?(page) }
        }
    }

    /// The deciders for the outside agent's pages. `full`: the run's own, which take over at that question, and `check` and `boxes` theirs.
    /// `picks`: whether the local layer may pick what `brief` answers, which it may not where the pick is the person's.
    func deciders(before full: OutlineHandlers.Deciders, brief: RunBrief, check: OfferedCheck?, boxes: PageFacts?, chooser: RunChooser?, picks: Bool, asksFree: Bool) -> OutlineHandlers.Deciders {
        var its = full
        (its.pick, its.value, its.offered) = (nil, nil, { _ in .unchecked })
        if let check {
            let all = brief.saidPlaces.sorted().map { brief.decided[$0] }, said = asksFree ? RunFreeTime.forPages(all, quiet: [], told: []).decided : all, text = brief.providerText
            // Its requests are counted with the run's own check's.
            let own = OfferedCheck(decided: said, pairer: check.pairer, spec: check.spec, calendar: check.calendar, lost: brief.lostOfTheAsk, namesApart: check.namesApart)
            its.offered = { try await own.check($0) }
            if let chooser {
                let facts = PageFacts(decided: said, ask: text, chooser: chooser)
                (self.facts, reads) = (facts, OfferedCheck.onRead(facts, own))
                let value = FreeFields.decider(facts, zone: check.calendar.timeZone) { [spec = check.spec] in FreeFields.measure($0, spec: spec) }
                // A value that can't go in its box settles nothing here either.
                its.value = { do { return try await value($0, $1, $2) } catch is OutlineHandlers.Stop { return nil } }
                if picks {
                    // Never one of the page's times: which is the earliest that suits is home's to say.
                    let pick: @MainActor (OutlineHandlers.Choice) async throws -> OutlineHandlers.Pick? = { choice in
                        guard choice.kind != .dateAndTime, let pick = try await chooser.pick(ask: text, decided: said, choice), try await own.stands(pick, of: choice) else { return nil }
                        return pick
                    }
                    // The run's own check is to know of it too: what it proves later is never beside another, unless the person
                    // named it, who may have said more than the brief does.
                    its.pick = check.remembering(own.remembering(pick), byABrief: true)
                }
            }
        }
        its.beyond = { [self] question in
            asked = question
            ends()
            if let facts { boxes?.goOn(from: facts) }
            return full
        }
        return its
    }
}

/// How a run was finished at home (`Finisher`), for the record: kinds and counts, never a word.
public struct Finished: Codable, Sendable, Equatable {
    /// A page's question its brief doesn't answer, or what the judge made of the page the outside agent ended its turn on.
    public enum Cause: String, Codable, Sendable { case question, unfinished, asked }
    public enum End: String, Codable, Sendable {
        case lastPage = "the last page"
        /// Another page than the last one came after a form it sent, and nobody holds its forms.
        case form = "a form that wasn't the last"
        case turn = "it ended its turn"
        case steps = "its steps or its time ran out"
        case failed = "a step failed"
    }

    public var cause: Cause
    /// How the page asked that question; nil for the other causes, and where a held form asked it.
    public var question: OutlineHandlers.Unsettled? = nil
    public var end: End
    /// The outside agent's steps before it, and its own.
    public var after: Int
    public var steps: Int
    /// The site's pages that came after the change.
    public var pages: Int
    public var seconds: Double
}
