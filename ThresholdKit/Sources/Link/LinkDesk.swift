import CryptoKit
import Envelope
import Fields
import Foundation
import Grants
import Household
import Phases
import Synchronization

/// Queues one frame for a session's writer, which sends the frames in order. It never
/// waits, so neither desk suspends in the middle of a change.
public typealias LinkSend = @Sendable (any WireFrame<LinkWire.FrameType>) -> Void

/// What a desk did with a frame it was handed: nothing more, or refuse it with an
/// `ErrorFrame`, which ends the stream.
public enum LinkDeskOutcome: Sendable, Equatable {
    case handled
    case refuse(code: String, message: String)
}

/// The Mac's side of the session protocol (work item 5): tasks, their cards, and the asks
/// for authorization. It has no transport of its own: `LinkHost` attaches each session's
/// sender and hands it the session's frames, so it's tested without a network too.
///
/// - A task id is the phone's: a `TaskSubmit` with a known id is answered `TaskAccepted`
///   again, and runs nothing.
/// - A card is a whole snapshot with a revision. Each change goes to the current session;
///   `CardsSubscribe` gets every card newer than the phone holds. Nothing is replayed.
/// - An open request (an ask for authorization, for the context, a draw question or a grant) is
///   sent again on every new session until it's answered, withdrawn or expired.
/// - The phone races its routes, so two sessions can open at once, and the one it drops
///   ends a moment later (2026-12-05: the desk was left with none, and a task's
///   `TaskAccepted` went nowhere). The current session is the one the phone last spoke on,
///   or else the newest still open. A session that becomes current any other way than by
///   opening gets every card and open ask again; the phone keeps only what's newer.
/// - A `Release` for a request that isn't open is refused, and its values are never decoded.
///   A context grant or an answer for one is dropped, and a grant's entries are never decoded.
///   So is a grant's answer (milestone 6), whose outcome is decoded only for an open grant.
public actor LinkDesk {
    /// One task's run, as the runner sees it.
    public struct Run: Sendable {
        public let task: LinkWire.TaskSubmit
        let desk: LinkDesk

        /// The fields the phone's vault answers, from its latest `Hello` (or the record the
        /// Mac kept, before any session).
        public var answerable: [AutofillField] {
            desk.vaultFields
        }

        /// Changes the card: the state, and any of the rest that's given.
        public func update(_ state: LinkWire.CardState, provider: String? = nil, plan: String? = nil, result: String? = nil, detail: String? = nil,
                           reason: StopReason? = nil) async {
            await desk.update(task.id) { card in
                card.state = state
                // Waiting its turn is a state's own: any other leaves it behind.
                if state != .accepted { card.queued = nil }
                card.provider = provider ?? card.provider
                card.plan = plan ?? card.plan
                card.result = result ?? card.result
                card.detail = detail ?? card.detail
                card.reason = reason ?? card.reason
            }
        }

        /// Puts the draw's line on the card.
        public func update(draw: DrawLine) async {
            await desk.update(task.id) { $0.draw = draw }
        }

        /// Puts who learned what on the card, once the run has ended (milestone 6, item 5).
        public func update(footprint: Footprint) async {
            await desk.update(task.id) { $0.footprint = footprint }
        }

        /// A task split between agents: which part runs now (milestone 7, A5).
        public func update(split: Split) async {
            await desk.update(task.id) { $0.split = split }
        }

        /// The task waits its turn behind another run (milestone 8, B1): its card says so while
        /// its run hasn't started. A word that comes after the run started changes nothing.
        public func update(queued: Bool) async {
            await desk.update(task.id) { card in
                card.queued = queued && card.state == .accepted ? true : nil
            }
        }

        /// Asks the phone to authorize `fields` for `endpoint`, from `choice`'s profile with
        /// `fromDefault` from the default's (no `choice`: the person must choose), or from another of
        /// `whose` if the person changes it, for `commitment` and what the person decided that
        /// its page has no place for (`notHeld`), marking what nobody decided (`undecided`) and what a note did (`noted`), and
        /// waits for its answer, or the ask's expiry.
        public func ask(endpoint: String, fields: [AutofillField], choice: ReleaseChoice?, fromDefault: [AutofillField],
                        commitment: Commitment, notHeld: [DecidedFact] = [], undecided: [Int] = [], noted: [Int] = [],
                        whose: [ReleaseRow] = [], beside: SheetLines? = nil) async throws -> Answer {
            try await desk.ask(task: task.id, endpoint: endpoint, fields: fields, choice: choice, fromDefault: fromDefault, commitment: commitment,
                               notHeld: notHeld, undecided: undecided, noted: noted, whose: whose, beside: beside)
        }

        /// Asks the phone for the context compartment, and waits for it, or the ask's expiry
        /// (30 seconds: the phone answers without the person).
        public func context() async throws -> Compartment {
            try await desk.context(task: task.id)
        }

        /// Asks the person `question` on the phone, and waits for an answer it admits, or the
        /// question's expiry.
        public func question(_ question: Household.DrawQuestion) async throws -> Household.DrawAnswer {
            try await desk.question(task: task.id, question)
        }

        /// Asks the person "Which one?" on the phone (milestone 7, A5), and waits for their pick,
        /// Not Now, or the choice's expiry. Each option's row is screened first: one the
        /// tripwire refuses is dropped and counted, and with none left nothing is asked. With a
        /// `question`, the options are the site's own words, shown as such (`ChoiceAsk.question`).
        /// `marks` are the options the person's own notes point to, by id; `more`, how many others the
        /// choice has, where it's asked in parts.
        public func choose(_ options: [ChoiceOption], question: String? = nil, marks: [LinkWire.ChoiceAsk.NoteMark] = [], more: Int = 0) async throws -> ChoiceReply {
            try await desk.choose(task: task.id, options, question: question, marks: marks, more: more)
        }

        /// Asks the person what `site`'s form needs and nobody said (milestone 9), and waits for their answers, for them to
        /// stop, or for the ask's expiry. Nothing is asked that the card couldn't show or a tripwire refuses.
        public func answers(to boxes: [LinkWire.BoxAsk.Box], of site: String) async throws -> BoxReply {
            try await desk.answers(task: task.id, to: boxes, of: site)
        }

        /// Whether the phone shows such a card, from its latest `Hello`.
        public var asksBoxes: Bool { desk.asksBoxes }

        /// The sources the phone runs grants on, from its latest `Hello` (milestone 6).
        public var sources: [GrantSource] {
            desk.grantSources
        }

        /// Whether the phone can say which of a site's times the person is free for first, from its
        /// latest `Hello` (milestone 9).
        public var checksSiteTimes: Bool {
            desk.checksSiteTimes
        }

        /// Asks the phone to run `grant`, which must be for this task, and waits for an outcome
        /// the grant admits, or the ask's expiry (5 minutes: the person answers on the sheet).
        public func grant(_ grant: Grant) async throws -> GrantReply {
            try await desk.grant(task: task.id, grant)
        }

        /// The release's values are gone from the Mac, after `held`.
        public func cleared(_ request: UUID, held: Duration) async {
            await desk.cleared(request, held: held)
        }
    }

    /// Runs one task. Cancelling it cancels the run.
    public typealias Runner = @Sendable (Run) async -> Void

    /// A release, for an open ask.
    public struct Answer: Sendable, Equatable {
        public let ask: LinkWire.AuthorizationAsk
        /// The profile and split the release says it came from, and its signature covers.
        public let profile: UUID
        public let fromDefault: [AutofillField]
        public let approvedAt: Date
        public let signature: Data
        public let values: [LinkWire.ReleasedValue]
        /// The person's own content the ask named, made on the phone (milestone 8, C5).
        public let content: [ReleasedContent]

        public init(ask: LinkWire.AuthorizationAsk, profile: UUID, fromDefault: [AutofillField], approvedAt: Date, signature: Data,
                    values: [LinkWire.ReleasedValue], content: [ReleasedContent] = []) {
            self.content = content
            self.ask = ask
            self.profile = profile
            self.fromDefault = fromDefault
            self.approvedAt = approvedAt
            self.signature = signature
            self.values = values
        }
    }

    /// How a choice ended (milestone 7, A5): the ask as the phone was sent it, the person's
    /// pick (nil for Not Now, a decline, the choice's expiry or its withdrawal, or nothing left
    /// to show), and the options both ends' tripwires dropped.
    public struct ChoiceReply: Sendable, Equatable {
        public let ask: LinkWire.ChoiceAsk
        public let pick: ChoiceOption.ID?
        public let dropped: Int
        /// Whether there's no pick because none came in time: the person neither picked nor said no.
        public let expired: Bool

        public init(ask: LinkWire.ChoiceAsk, pick: ChoiceOption.ID?, dropped: Int, expired: Bool = false) {
            self.ask = ask
            self.pick = pick
            self.dropped = dropped
            self.expired = expired
        }
    }

    /// How a site's open boxes were answered (milestone 9): the person's answers in the boxes' order, or nil where they stopped
    /// the task, the ask expired or was withdrawn, or it couldn't be shown; and how many numbers were too long to send.
    public struct BoxReply: Sendable, Equatable {
        public let answers: [Int]?
        public let tooLong: Int

        public init(answers: [Int]?, tooLong: Int = 0) { (self.answers, self.tooLong) = (answers, tooLong) }
    }

    public enum AskError: Error, Sendable, Equatable, CustomStringConvertible {
        case declined(String)
        case expired
        case withdrawn(LinkWire.WithdrawnBecause)

        public var description: String {
            switch self {
            case .declined(let reason): "the person declined on the iPhone (\(reason))"
            case .expired: "no answer came from the iPhone before the ask expired"
            case .withdrawn(let because): "the ask was withdrawn (\(because.rawValue))"
            }
        }
    }

    /// What the desk tells its owner as it happens.
    public enum Notice: Sendable, Equatable {
        /// A session's `Hello`: the fields the vault answers, and the phone's push token.
        case greeted(fields: [AutofillField], push: Data?)
        /// An ask is open, for a task with no Live Activity, and no session is up to show it: for
        /// the notification, which names nothing of it (2026-12-09). A task with one hears of it
        /// on the activity (`phase`); a linked iPhone, in the sheet or in Siri (item 10).
        case asked(LinkWire.AuthorizationAsk)
        /// A draw question is open, likewise.
        case questioned(LinkWire.DrawQuestion)
        /// A grant waits for the person, likewise (milestone 6).
        case granting(LinkWire.GrantAsk)
        /// A choice waits for the person, likewise (milestone 7, A5).
        case choosing(LinkWire.ChoiceAsk)
        /// A site's open boxes wait for the person, likewise (milestone 9).
        case boxes(LinkWire.BoxAsk)
        /// Task `task`'s phase changed, and its Live Activity has `token` (milestone 6, item 7):
        /// for the activity's push, which carries the phase alone.
        case phase(task: UUID, token: Data, state: TaskActivityState)
    }

    private struct Entry {
        var card: LinkWire.Card
        var run: Task<Void, Never>?
        var cancelled = false
        /// Its Live Activity's push token, from the phone, and the state last pushed to it.
        var activity: Data?
        var shown: TaskActivityState?
    }

    /// Who waits on an open request, and what for.
    private enum Waiter {
        case authorization(CheckedContinuation<Answer, Error>, LinkWire.AuthorizationAsk)
        case context(CheckedContinuation<Compartment, Error>)
        case question(CheckedContinuation<Household.DrawAnswer, Error>, Household.DrawQuestion)
        case grant(CheckedContinuation<GrantReply, Error>, Grant)
        case choice(CheckedContinuation<LinkWire.ChoiceAnswer, Error>, LinkWire.ChoiceAsk)
        case boxes(CheckedContinuation<LinkWire.BoxAnswer, Error>, LinkWire.BoxAsk)

        /// Ends the wait unanswered, with the error its kind throws for `because`.
        func fail(_ because: LinkWire.WithdrawnBecause) {
            switch (self, because) {
            case (_, .cancelled): fail(CancellationError())
            case (.authorization, .expired): fail(AskError.expired)
            case (.authorization, .taskEnded): fail(AskError.withdrawn(.taskEnded))
            case (_, .expired): fail(ContextError.expired)
            case (_, .taskEnded): fail(ContextError.withdrawn)
            }
        }

        func fail(_ error: Error) {
            switch self {
            case .authorization(let waiter, _): waiter.resume(throwing: error)
            case .context(let waiter): waiter.resume(throwing: error)
            case .question(let waiter, _): waiter.resume(throwing: error)
            case .grant(let waiter, _): waiter.resume(throwing: error)
            case .choice(let waiter, _): waiter.resume(throwing: error)
            case .boxes(let waiter, _): waiter.resume(throwing: error)
            }
        }
    }

    private struct OpenRequest {
        let frame: any WireFrame<LinkWire.FrameType>
        let task: UUID
        let expires: Date
        let waiter: Waiter
        let expiry: Task<Void, Never>
        /// The notification's notice, until it goes or isn't needed (`noticeWhenAway`).
        var notice: Notice?
    }

    private let runner: Runner
    private let window: Duration
    private let contextWindow: Duration
    private let awayGrace: Duration
    private let tripwire: LinkTripwire
    private let notify: @Sendable (Notice) -> Void
    private let known: Mutex<[AutofillField]>
    private let offered = Mutex<[GrantSource]>([])
    private let checks = Mutex(false)
    private let shows = Mutex(false)
    private var tasks: [UUID: Entry] = [:]
    private var order: [UUID] = []
    private var requests: [UUID: OpenRequest] = [:]
    /// The sessions attached, oldest first. The last is current.
    private var attached: [(id: Int, send: LinkSend)] = []
    private var sessions = 0
    /// Since when no session has been up; nil while one is.
    private var away: ContinuousClock.Instant? = .now

    private var current: (id: Int, send: LinkSend)? {
        attached.last
    }

    /// `window` is how long an ask or a question stays open: 5 minutes (the plan's rule);
    /// `contextWindow`, an ask for the context, which the phone answers on its own. A card
    /// whose text trips `tripwire` goes out with its text withheld. `fields` are the vault's,
    /// as last known (the Mac keeps them with its record of the phone), until a `Hello` says.
    /// `awayGrace` is how long no session must be up before a request's notification goes.
    public init(window: Duration = .seconds(300), contextWindow: Duration = .seconds(30), awayGrace: Duration = .seconds(5),
                tripwire: LinkTripwire = .profile, fields: [AutofillField] = [], notify: @escaping @Sendable (Notice) -> Void = { _ in },
                runner: @escaping Runner) {
        self.window = window
        self.contextWindow = contextWindow
        self.awayGrace = awayGrace
        self.tripwire = tripwire
        self.notify = notify
        self.known = Mutex(fields)
        self.runner = runner
    }

    /// The fields the phone's vault answers, as last known.
    public nonisolated var vaultFields: [AutofillField] {
        known.withLock { $0 }
    }

    /// The sources the phone runs grants on, from its latest `Hello`; none before one.
    public nonisolated var grantSources: [GrantSource] {
        offered.withLock { $0 }
    }

    /// Whether the phone's latest `Hello` says it can check a site's times (milestone 9); no before one.
    public nonisolated var checksSiteTimes: Bool {
        checks.withLock { $0 }
    }

    /// Whether the phone's latest `Hello` says it shows what a site's form needs (milestone 9); no before one.
    public nonisolated var asksBoxes: Bool { shows.withLock { $0 } }

    // MARK: - Sessions

    /// Makes `send` the desk's way to the phone, ahead of any session before, and sends
    /// every open request on it. `fields`, `push`, `sources`, `siteTimes` and `boxes` are the session's `Hello`'s.
    /// Returns the session's id, for `receive` and `detach`.
    public func attach(_ send: @escaping LinkSend, fields: [AutofillField], push: Data? = nil, sources: [GrantSource] = [], siteTimes: Bool = false, boxes: Bool = false) -> Int {
        sessions += 1
        attached.append((sessions, send))
        away = nil
        known.withLock { $0 = fields }
        offered.withLock { $0 = sources }
        checks.withLock { $0 = siteTimes }
        shows.withLock { $0 = boxes }
        notify(.greeted(fields: fields, push: push))
        for request in requests.values.sorted(by: { $0.expires < $1.expires }) {
            send(request.frame)
        }
        return sessions
    }

    /// Session `id` ended. If it was current, the newest session still open takes over. If it
    /// was the last, each request still open gets the notification it held back, unless a
    /// session is up again within `awayGrace`.
    public func detach(_ id: Int) {
        let wasCurrent = current?.id == id
        attached.removeAll { $0.id == id }
        if wasCurrent { catchUp(cards: true) }
        if attached.isEmpty {
            away = .now
            noticeWhenAway()
        }
    }

    /// One alert per request (2026-12-09): the Live Activity's, when the task has one
    /// (`ActivityPush`), else the notification's notice. The notice goes only once no session
    /// has been up for `awayGrace`: a linked iPhone shows the request itself, in the sheet or in
    /// Siri (milestone 6, item 10), and a phone that only connects again is back within it. At
    /// the Siri sitting, the notification went in the moment between the old session and the
    /// one Siri's answer came on. Once.
    private func noticeWhenAway() {
        guard let away else { return }
        let left = awayGrace - (.now - away)
        guard left > .zero else { return noticeAway() }
        Task {
            try? await Task.sleep(for: left)
            await self.noticeAway()
        }
    }

    private func noticeAway() {
        guard let away, ContinuousClock.now - away >= awayGrace else { return }
        for (request, open) in requests.sorted(by: { $0.value.expires < $1.value.expires }) {
            guard let notice = open.notice else { continue }
            requests[request]?.notice = nil
            if tasks[open.task]?.activity == nil { notify(notice) }
        }
    }

    /// The phone spoke on session `id`, so that's the one it kept: it becomes current.
    private func spoke(on id: Int, cards: Bool) {
        guard current?.id != id, let index = attached.firstIndex(where: { $0.id == id }) else { return }
        attached.append(attached.remove(at: index))
        catchUp(cards: cards)
    }

    /// The current session changed, and it may have missed what went to another: it gets
    /// every open request again, and every card unless a `CardsSubscribe` is about to send them.
    private func catchUp(cards: Bool) {
        guard current != nil else { return }
        if cards {
            for id in order {
                if let card = tasks[id]?.card { send(card) }
            }
        }
        for request in requests.values.sorted(by: { $0.expires < $1.expires }) {
            send(request.frame)
        }
    }

    /// One frame from session `session` (the id `attach` gave it), after the host's checks
    /// (the wire's rules, the tripwire). Without a session, the frame is taken as the current
    /// session's.
    public func receive(_ raw: RawFrame<LinkWire.FrameType>, session: Int? = nil) -> LinkDeskOutcome {
        if let session { spoke(on: session, cards: raw.type != .cardsSubscribe) }
        do {
            switch raw.type {
            case .taskSubmit:
                let task = try raw.decode(LinkWire.TaskSubmit.self)
                // Only the Mac starts a task of its own (`perform`); a phone can't say it did.
                guard task.source != .mac else {
                    return .refuse(code: LinkWire.Code.unexpectedFrame, message: "a task from the phone can't say the Mac started it")
                }
                submit(task)
            case .taskCancel:
                cancel(try raw.decode(LinkWire.TaskCancel.self).id)
            case .cardsSubscribe:
                subscribe(try raw.decode(LinkWire.CardsSubscribe.self).held)
            case .authorizationDecline:
                decline(try raw.decode(LinkWire.AuthorizationDecline.self))
            case .release:
                return release(raw.body)
            case .contextGrant:
                return grant(raw.body)
            case .drawAnswer:
                return answer(raw.body)
            case .grantAnswer:
                return answerGrant(raw.body)
            case .choiceAnswer:
                return answerChoice(raw.body)
            case .boxAnswer:
                return answerBoxes(raw.body)
            case .activityToken:
                activity(try raw.decode(LinkWire.ActivityToken.self))
            default:
                return .refuse(code: LinkWire.Code.unexpectedFrame, message: "the Mac's desk doesn't take \(raw.type)")
            }
        } catch {
            return .refuse(code: LinkWire.Code.unexpectedFrame, message: "a \(raw.type) frame didn't decode")
        }
        return .handled
    }

    // MARK: - Tasks and cards

    private func submit(_ submit: LinkWire.TaskSubmit) {
        send(LinkWire.TaskAccepted(id: submit.id))
        guard tasks[submit.id] == nil else { return }
        open(submit)
        let run = Run(task: submit, desk: self)
        let runner = runner
        tasks[submit.id]?.run = Task {
            await runner(run)
            self.ended(submit.id)
        }
    }

    /// Runs a task the Mac started (its development switch) as a submitted one runs: with a
    /// card, asks through `body`'s `Run`, and the phone's `TaskCancel`. Returns when `body`
    /// does; cancelling the caller cancels `body`.
    public func perform(_ text: String, id: UUID = UUID(), _ body: @escaping Runner) async {
        let submit = LinkWire.TaskSubmit(id: id, text: text, source: .mac)
        guard tasks[id] == nil else { return }
        open(submit)
        let run = Run(task: submit, desk: self)
        let task = Task { await body(run) }
        tasks[id]?.run = task
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        ended(id)
    }

    /// A new task's card, at revision 1, sent to the current session.
    private func open(_ submit: LinkWire.TaskSubmit) {
        var card = LinkWire.Card(id: submit.id, revision: 1, state: .accepted, text: submit.text)
        if !tripwire.admits(card) {
            card.text = nil
            card.detail = Self.withheld
        }
        tasks[submit.id] = Entry(card: card)
        order.append(submit.id)
        send(card)
    }

    static let withheld = "withheld: the card's text held a value the vault could release"

    private func cancel(_ id: UUID) {
        guard let entry = tasks[id], !entry.card.state.isFinal, !entry.cancelled else { return }
        tasks[id]?.cancelled = true
        entry.run?.cancel()
    }

    /// The runner returned. Its open requests are withdrawn, and a card it left open ends
    /// cancelled (if the phone cancelled it) or failed.
    private func ended(_ id: UUID) {
        for (request, open) in requests where open.task == id {
            close(request, because: .taskEnded)
        }
        guard let entry = tasks[id], !entry.card.state.isFinal else { return }
        update(id) { card in
            if entry.cancelled {
                card.state = .cancelled
            } else {
                card.state = .failed
                card.detail = card.detail ?? "the run ended without an end state"
                card.reason = card.reason ?? .noEndState
            }
        }
    }

    private func subscribe(_ held: [LinkWire.Held]) {
        let revisions = Dictionary(held.map { ($0.id, $0.revision) }, uniquingKeysWith: max)
        for id in order {
            guard let card = tasks[id]?.card, card.revision > revisions[id, default: 0] else { continue }
            send(card)
        }
    }

    fileprivate func update(_ id: UUID, _ change: (inout LinkWire.Card) -> Void) {
        guard let before = tasks[id]?.card else { return }
        var card = before
        change(&card)
        card = tripwire.screened(card)
        guard card != before else { return }
        card.revision = before.revision + 1
        if !tripwire.admits(card) {
            card.text = nil
            card.provider = nil
            card.plan = nil
            card.result = nil
            card.draw = nil
            card.footprint = nil
            card.detail = Self.withheld
        }
        tasks[id]?.card = card
        send(card)
        showPhase(id)
    }

    /// Keeps task `token.task`'s Live Activity's token, and pushes the task's phase to it. A
    /// token for a task the desk doesn't hold (the Mac started again) is let go.
    private func activity(_ token: LinkWire.ActivityToken) {
        guard tasks[token.task] != nil, tasks[token.task]?.activity != token.token else { return }
        tasks[token.task]?.activity = token.token
        tasks[token.task]?.shown = nil
        showPhase(token.task)
    }

    /// Task `id`'s phase, for its Live Activity's push, when it changed since the last.
    private func showPhase(_ id: UUID) {
        guard let entry = tasks[id], let token = entry.activity else { return }
        // A grant, a choice or a site's open boxes wait for the person as a question does, never as Face ID.
        let asking = requests.values.contains { open in
            guard open.task == id else { return false }
            switch open.waiter {
            case .question, .grant, .choice, .boxes: return true
            default: return false
            }
        }
        let state = TaskActivityState(phase: TaskPhase(entry.card.state, asking: asking), split: entry.card.split, queued: entry.card.queued)
        guard state != entry.shown else { return }
        tasks[id]?.shown = state
        notify(.phase(task: id, token: token, state: state))
    }

    /// Task `id`'s card, as the desk holds it.
    public func card(_ id: UUID) -> LinkWire.Card? {
        tasks[id]?.card
    }

    // MARK: - Requests

    fileprivate func ask(task: UUID, endpoint: String, fields: [AutofillField], choice: ReleaseChoice?, fromDefault: [AutofillField],
                         commitment: Commitment, notHeld: [DecidedFact], undecided: [Int], noted: [Int], whose: [ReleaseRow], beside: SheetLines?) async throws -> Answer {
        let nonce = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        let frame = LinkWire.AuthorizationAsk(request: UUID(), task: task, endpoint: endpoint, fields: fields.sorted(),
                                              profile: choice?.profile, label: choice?.label, fromDefault: fromDefault.sorted(), commitment: commitment,
                                              notHeld: notHeld, undecided: undecided, noted: noted, whose: whose, beside: beside, nonce: nonce,
                                              expires: Date().addingTimeInterval(window / .seconds(1)))
        return try await open(frame, request: frame.request, task: task, expires: frame.expires, window: window, waits: true,
                              notice: .asked(frame)) { .authorization($0, frame) }
    }

    fileprivate func context(task: UUID) async throws -> Compartment {
        let frame = LinkWire.ContextAsk(request: UUID(), task: task, expires: Date().addingTimeInterval(contextWindow / .seconds(1)))
        return try await open(frame, request: frame.request, task: task, expires: frame.expires, window: contextWindow, waits: false,
                              notice: nil) { .context($0) }
    }

    fileprivate func question(task: UUID, _ question: Household.DrawQuestion) async throws -> Household.DrawAnswer {
        let frame = LinkWire.DrawQuestion(request: UUID(), task: task, question: question, expires: Date().addingTimeInterval(window / .seconds(1)))
        return try await open(frame, request: frame.request, task: task, expires: frame.expires, window: window, waits: true,
                              notice: .questioned(frame)) { .question($0, question) }
    }

    fileprivate func grant(task: UUID, _ grant: Grant) async throws -> GrantReply {
        guard grant.task == task else { throw ContextError.malformed("the grant is for another task") }
        if let breach = grant.breach { throw ContextError.malformed("the grant \(breach)") }
        let frame = LinkWire.GrantAsk(grant: grant, expires: Date().addingTimeInterval(window / .seconds(1)))
        return try await open(frame, request: frame.request, task: task, expires: frame.expires, window: window, waits: true,
                              notice: .granting(frame)) { .grant($0, grant) }
    }

    fileprivate func choose(task: UUID, _ options: [ChoiceOption], question: String?, marks: [LinkWire.ChoiceAsk.NoteMark], more: Int) async throws -> ChoiceReply {
        let ask = tripwire.screened(LinkWire.ChoiceAsk(task: task, options: options, expires: Date().addingTimeInterval(window / .seconds(1)),
                                                       question: question, marks: marks, more: more))
        guard !ask.options.isEmpty else { return ChoiceReply(ask: ask, pick: nil, dropped: ask.dropped) }
        do {
            let answer: LinkWire.ChoiceAnswer = try await open(ask, request: ask.request, task: task, expires: ask.expires, window: window, waits: true,
                                                               notice: .choosing(ask)) { .choice($0, ask) }
            return ChoiceReply(ask: ask, pick: answer.pick, dropped: ask.dropped + answer.dropped)
        } catch let error as ContextError {
            // The person didn't choose: no pick, and the task goes on without a buyer.
            switch error {
            case .declined, .withdrawn: return ChoiceReply(ask: ask, pick: nil, dropped: ask.dropped)
            case .expired: return ChoiceReply(ask: ask, pick: nil, dropped: ask.dropped, expired: true)
            default: throw error
            }
        }
    }

    fileprivate func answers(task: UUID, to boxes: [LinkWire.BoxAsk.Box], of site: String) async throws -> BoxReply {
        let ask = LinkWire.BoxAsk(task: task, site: site, boxes: boxes, expires: Date().addingTimeInterval(window / .seconds(1)))
        // A site that writes one of the person's own details in its question isn't passed on.
        guard asksBoxes, ask.isShowable, tripwire.admits(ask) else { return BoxReply(answers: nil) }
        do {
            let answer: LinkWire.BoxAnswer = try await open(ask, request: ask.request, task: task, expires: ask.expires, window: window, waits: true,
                                                            notice: .boxes(ask)) { .boxes($0, ask) }
            return BoxReply(answers: answer.answers, tooLong: answer.tooLong)
        } catch ContextError.declined, ContextError.expired, ContextError.withdrawn {
            return BoxReply(answers: nil)
        }
    }

    /// Opens a request, sends `frame`, and waits for its answer, its expiry after `window`, or
    /// the caller's cancellation. A request the person must answer (`waits`) puts the card at
    /// "waiting for you" until it's answered.
    private func open<T>(_ frame: some WireFrame<LinkWire.FrameType>, request: UUID, task: UUID, expires: Date, window: Duration,
                         waits: Bool, notice: Notice?, waiter: @escaping (CheckedContinuation<T, Error>) -> Waiter) async throws -> T {
        try Task.checkCancellation()
        let answer = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
                let expiry = Task {
                    try? await Task.sleep(for: window)
                    guard !Task.isCancelled else { return }
                    self.close(request, because: .expired)
                }
                requests[request] = OpenRequest(frame: frame, task: task, expires: expires, waiter: waiter(continuation), expiry: expiry,
                                                notice: notice)
                if waits { update(task) { $0.state = .waitingForYou } }
                send(frame)
                noticeWhenAway()
            }
        } onCancel: {
            Task { await self.close(request, because: .cancelled) }
        }
        if waits { update(task) { $0.state = .working } }
        return answer
    }

    /// Closes an open request unanswered: tells the phone, and throws to its waiter.
    private func close(_ request: UUID, because: LinkWire.WithdrawnBecause) {
        guard let open = requests.removeValue(forKey: request) else { return }
        open.expiry.cancel()
        open.waiter.fail(because)
        send(LinkWire.AuthorizationWithdrawn(request: request, because: because))
    }

    /// Takes the open request `id`, if `kind` matches it.
    private func take(_ id: UUID, if kind: (Waiter) -> Bool) -> OpenRequest? {
        guard let open = requests[id], kind(open.waiter) else { return nil }
        requests[id] = nil
        open.expiry.cancel()
        return open
    }

    /// The phone said no to an open request: the person declined an ask or a question, or
    /// the app couldn't take an ask for the context (it grants a reason instead, as a rule).
    private func decline(_ decline: LinkWire.AuthorizationDecline) {
        guard let open = take(decline.request, if: { _ in true }) else { return }
        switch open.waiter {
        case .authorization: open.waiter.fail(AskError.declined(decline.reason))
        default: open.waiter.fail(ContextError.declined(decline.reason))
        }
    }

    /// Reads the request id alone, and the values only if that request is open.
    private func release(_ body: Data) -> LinkDeskOutcome {
        guard let header = try? JSONDecoder().decode(LinkWire.ReleaseHeader.self, from: body) else {
            return .refuse(code: LinkWire.Code.unexpectedFrame, message: "a release frame didn't decode")
        }
        guard let open = requests[header.request], case .authorization(let waiter, let ask) = open.waiter else {
            return .refuse(code: LinkWire.Code.releaseNotOpen, message: "no open ask has the release's request id, so its values weren't read")
        }
        guard let release = try? JSONDecoder().decode(LinkWire.Release.self, from: body) else {
            return .refuse(code: LinkWire.Code.unexpectedFrame, message: "a release frame didn't decode")
        }
        _ = take(header.request) { _ in true }
        waiter.resume(returning: Answer(ask: ask, profile: release.profile, fromDefault: release.fromDefault, approvedAt: release.approvedAt,
                                        signature: release.signature, values: release.values, content: release.content ?? []))
        return .handled
    }

    /// Reads the request id alone, and the entries only if that ask for the context is open.
    /// A grant for one that isn't (answered already, withdrawn, expired) is dropped: the phone
    /// may have granted a re-sent ask.
    private func grant(_ body: Data) -> LinkDeskOutcome {
        guard let header = try? JSONDecoder().decode(LinkWire.RequestHeader.self, from: body) else {
            return .refuse(code: LinkWire.Code.unexpectedFrame, message: "a contextGrant frame didn't decode")
        }
        guard let open = take(header.request, if: { if case .context = $0 { true } else { false } }),
              case .context(let waiter) = open.waiter else { return .handled }
        guard let grant = try? JSONDecoder().decode(LinkWire.ContextGrant.self, from: body) else {
            waiter.resume(throwing: ContextError.malformed("the grant didn't decode"))
            return .refuse(code: LinkWire.Code.unexpectedFrame, message: "a contextGrant frame didn't decode")
        }
        switch (grant.compartment, grant.unavailable) {
        case (let compartment?, nil):
            if let why = compartment.malformation {
                waiter.resume(throwing: ContextError.malformed(why))
            } else {
                waiter.resume(returning: compartment)
            }
        case (nil, let unavailable?):
            waiter.resume(throwing: ContextError.unavailable(unavailable))
        default:
            waiter.resume(throwing: ContextError.malformed("the grant holds both a compartment and a reason, or neither"))
        }
        return .handled
    }

    /// The person's answer to an open question; one for a question that isn't open is dropped.
    private func answer(_ body: Data) -> LinkDeskOutcome {
        guard let frame = try? JSONDecoder().decode(LinkWire.DrawAnswer.self, from: body) else {
            return .refuse(code: LinkWire.Code.unexpectedFrame, message: "a drawAnswer frame didn't decode")
        }
        guard let open = take(frame.request, if: { if case .question = $0 { true } else { false } }),
              case .question(let waiter, let question) = open.waiter else { return .handled }
        if question.admits(frame.answer) {
            waiter.resume(returning: frame.answer)
        } else {
            waiter.resume(throwing: ContextError.answerOutOfRange)
        }
        return .handled
    }

    /// The person's pick for an open choice; one for a choice that isn't open is dropped, and
    /// one the choice doesn't admit (an option it didn't show) fails the wait.
    private func answerChoice(_ body: Data) -> LinkDeskOutcome {
        guard let frame = try? JSONDecoder().decode(LinkWire.ChoiceAnswer.self, from: body) else {
            return .refuse(code: LinkWire.Code.unexpectedFrame, message: "a choiceAnswer frame didn't decode")
        }
        guard let open = take(frame.request, if: { if case .choice = $0 { true } else { false } }),
              case .choice(let waiter, let ask) = open.waiter else { return .handled }
        if ask.admits(frame) {
            waiter.resume(returning: frame)
        } else {
            waiter.resume(throwing: ContextError.answerOutOfRange)
        }
        return .handled
    }

    /// The person's answers to a site's open boxes; one for an ask that isn't open is dropped, and one the ask doesn't admit
    /// fails the wait.
    private func answerBoxes(_ body: Data) -> LinkDeskOutcome {
        guard let frame = try? JSONDecoder().decode(LinkWire.BoxAnswer.self, from: body) else {
            return .refuse(code: LinkWire.Code.unexpectedFrame, message: "a boxAnswer frame didn't decode")
        }
        guard let open = take(frame.request, if: { if case .boxes = $0 { true } else { false } }), case .boxes(let waiter, let ask) = open.waiter else { return .handled }
        if frame.answers.map(ask.admits) ?? true, 0...ask.boxes.count ~= frame.tooLong {
            waiter.resume(returning: frame)
        } else {
            waiter.resume(throwing: ContextError.answerOutOfRange)
        }
        return .handled
    }

    /// The phone's answer to an open grant: the request id alone first, and the outcome only if
    /// that grant is open. One for a grant that isn't open is dropped; an outcome the grant
    /// doesn't admit (a date outside its window, more free times than it gives back) fails the
    /// wait, whatever the phone did.
    private func answerGrant(_ body: Data) -> LinkDeskOutcome {
        guard let header = try? JSONDecoder().decode(LinkWire.RequestHeader.self, from: body) else {
            return .refuse(code: LinkWire.Code.unexpectedFrame, message: "a grantAnswer frame didn't decode")
        }
        guard let open = take(header.request, if: { if case .grant = $0 { true } else { false } }),
              case .grant(let waiter, let grant) = open.waiter else { return .handled }
        guard let frame = try? JSONDecoder().decode(LinkWire.GrantAnswer.self, from: body) else {
            waiter.resume(throwing: ContextError.malformed("the grant's answer didn't decode"))
            return .refuse(code: LinkWire.Code.unexpectedFrame, message: "a grantAnswer frame didn't decode")
        }
        if grant.admits(frame.outcome) {
            waiter.resume(returning: GrantReply(outcome: frame.outcome, wire: body))
        } else {
            waiter.resume(throwing: ContextError.answerOutOfRange)
        }
        return .handled
    }

    fileprivate func cleared(_ request: UUID, held: Duration) {
        send(LinkWire.ReleaseCleared(request: request, heldMilliseconds: Int((held / .milliseconds(1)).rounded())))
    }

    /// The open asks for authorization.
    public var openAsks: [LinkWire.AuthorizationAsk] {
        requests.values.compactMap { if case .authorization(_, let ask) = $0.waiter { ask } else { nil } }.sorted { $0.expires < $1.expires }
    }

    /// How many requests of every kind are open.
    public var openRequests: Int {
        requests.count
    }

    // MARK: - Sending

    /// Queues a frame on the current session, if there is one. A frame with no session to
    /// go to isn't lost: the next session's `CardsSubscribe`, and the asks sent again on
    /// it, catch the phone up.
    private func send(_ frame: some WireFrame<LinkWire.FrameType>) {
        current?.send(frame)
    }
}
