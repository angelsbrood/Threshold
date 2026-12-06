import CryptoKit
import Envelope
import Fields
import Foundation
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
/// - An open ask is sent again on every new session until it's answered, withdrawn or
///   expired.
/// - The phone races its routes, so two sessions can open at once, and the one it drops
///   ends a moment later (2026-12-05: the desk was left with none, and a task's
///   `TaskAccepted` went nowhere). The current session is the one the phone last spoke on,
///   or else the newest still open. A session that becomes current any other way than by
///   opening gets every card and open ask again; the phone keeps only what's newer.
/// - A `Release` for a request that isn't open is refused, and its values are never decoded.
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
        public func update(_ state: LinkWire.CardState, provider: String? = nil, plan: String? = nil, result: String? = nil, detail: String? = nil) async {
            await desk.update(task.id) { card in
                card.state = state
                card.provider = provider ?? card.provider
                card.plan = plan ?? card.plan
                card.result = result ?? card.result
                card.detail = detail ?? card.detail
            }
        }

        /// Asks the phone to authorize `fields` for `endpoint`, and waits for its answer, or
        /// the ask's expiry.
        public func ask(endpoint: String, fields: [AutofillField]) async throws -> Answer {
            try await desk.ask(task: task.id, endpoint: endpoint, fields: fields)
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
        public let approvedAt: Date
        public let signature: Data
        public let values: [LinkWire.ReleasedValue]

        public init(ask: LinkWire.AuthorizationAsk, approvedAt: Date, signature: Data, values: [LinkWire.ReleasedValue]) {
            self.ask = ask
            self.approvedAt = approvedAt
            self.signature = signature
            self.values = values
        }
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
        /// An ask is open, for the task whose text is given (for the push's summary).
        case asked(LinkWire.AuthorizationAsk, text: String)
    }

    private struct Entry {
        var card: LinkWire.Card
        var run: Task<Void, Never>?
        var cancelled = false
    }

    private struct OpenAsk {
        let frame: LinkWire.AuthorizationAsk
        let waiter: CheckedContinuation<Answer, Error>
        let expiry: Task<Void, Never>
    }

    private let runner: Runner
    private let window: Duration
    private let tripwire: LinkTripwire
    private let notify: @Sendable (Notice) -> Void
    private let known: Mutex<[AutofillField]>
    private var tasks: [UUID: Entry] = [:]
    private var order: [UUID] = []
    private var asks: [UUID: OpenAsk] = [:]
    /// The sessions attached, oldest first. The last is current.
    private var attached: [(id: Int, send: LinkSend)] = []
    private var sessions = 0

    private var current: (id: Int, send: LinkSend)? {
        attached.last
    }

    /// `window` is how long an ask stays open: 5 minutes (the plan's rule). A card whose
    /// text trips `tripwire` goes out with its text withheld. `fields` are the vault's, as
    /// last known (the Mac keeps them with its record of the phone), until a `Hello` says.
    public init(window: Duration = .seconds(300), tripwire: LinkTripwire = .profile, fields: [AutofillField] = [],
                notify: @escaping @Sendable (Notice) -> Void = { _ in }, runner: @escaping Runner) {
        self.window = window
        self.tripwire = tripwire
        self.notify = notify
        self.known = Mutex(fields)
        self.runner = runner
    }

    /// The fields the phone's vault answers, as last known.
    public nonisolated var vaultFields: [AutofillField] {
        known.withLock { $0 }
    }

    // MARK: - Sessions

    /// Makes `send` the desk's way to the phone, ahead of any session before, and sends
    /// every open ask on it. `fields` and `push` are the session's `Hello`'s. Returns the
    /// session's id, for `receive` and `detach`.
    public func attach(_ send: @escaping LinkSend, fields: [AutofillField], push: Data? = nil) -> Int {
        sessions += 1
        attached.append((sessions, send))
        known.withLock { $0 = fields }
        notify(.greeted(fields: fields, push: push))
        for ask in asks.values.sorted(by: { $0.frame.expires < $1.frame.expires }) {
            send(ask.frame)
        }
        return sessions
    }

    /// Session `id` ended. If it was current, the newest session still open takes over.
    public func detach(_ id: Int) {
        let wasCurrent = current?.id == id
        attached.removeAll { $0.id == id }
        if wasCurrent { catchUp(cards: true) }
    }

    /// The phone spoke on session `id`, so that's the one it kept: it becomes current.
    private func spoke(on id: Int, cards: Bool) {
        guard current?.id != id, let index = attached.firstIndex(where: { $0.id == id }) else { return }
        attached.append(attached.remove(at: index))
        catchUp(cards: cards)
    }

    /// The current session changed, and it may have missed what went to another: it gets
    /// every open ask again, and every card unless a `CardsSubscribe` is about to send them.
    private func catchUp(cards: Bool) {
        guard current != nil else { return }
        if cards {
            for id in order {
                if let card = tasks[id]?.card { send(card) }
            }
        }
        for ask in asks.values.sorted(by: { $0.frame.expires < $1.frame.expires }) {
            send(ask.frame)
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

    /// The runner returned. Its open asks are withdrawn, and a card it left open ends
    /// cancelled (if the phone cancelled it) or failed.
    private func ended(_ id: UUID) {
        for (request, ask) in asks where ask.frame.task == id {
            close(request, because: .taskEnded, error: AskError.withdrawn(.taskEnded))
        }
        guard let entry = tasks[id], !entry.card.state.isFinal else { return }
        update(id) { card in
            if entry.cancelled {
                card.state = .cancelled
            } else {
                card.state = .failed
                card.detail = card.detail ?? "the run ended without an end state"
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
        guard card != before else { return }
        card.revision = before.revision + 1
        if !tripwire.admits(card) {
            card.text = nil
            card.provider = nil
            card.plan = nil
            card.result = nil
            card.detail = Self.withheld
        }
        tasks[id]?.card = card
        send(card)
    }

    /// Task `id`'s card, as the desk holds it.
    public func card(_ id: UUID) -> LinkWire.Card? {
        tasks[id]?.card
    }

    // MARK: - Asks

    fileprivate func ask(task: UUID, endpoint: String, fields: [AutofillField]) async throws -> Answer {
        try Task.checkCancellation()
        let nonce = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        let frame = LinkWire.AuthorizationAsk(request: UUID(), task: task, endpoint: endpoint, fields: fields.sorted(),
                                              nonce: nonce, expires: Date().addingTimeInterval(window / .seconds(1)))
        let request = frame.request
        let window = window
        let answer = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (waiter: CheckedContinuation<Answer, Error>) in
                let expiry = Task {
                    try? await Task.sleep(for: window)
                    guard !Task.isCancelled else { return }
                    self.close(request, because: .expired, error: AskError.expired)
                }
                asks[request] = OpenAsk(frame: frame, waiter: waiter, expiry: expiry)
                update(task) { $0.state = .waitingForYou }
                send(frame)
                notify(.asked(frame, text: tasks[task]?.card.text ?? ""))
            }
        } onCancel: {
            Task { await self.close(request, because: .cancelled, error: CancellationError()) }
        }
        update(task) { $0.state = .working }
        return answer
    }

    /// Closes an open ask unanswered: tells the phone, and throws `error` to its waiter.
    private func close(_ request: UUID, because: LinkWire.WithdrawnBecause, error: Error) {
        guard let ask = asks.removeValue(forKey: request) else { return }
        ask.expiry.cancel()
        ask.waiter.resume(throwing: error)
        send(LinkWire.AuthorizationWithdrawn(request: request, because: because))
    }

    private func decline(_ decline: LinkWire.AuthorizationDecline) {
        guard let ask = asks.removeValue(forKey: decline.request) else { return }
        ask.expiry.cancel()
        ask.waiter.resume(throwing: AskError.declined(decline.reason))
    }

    /// Reads the request id alone, and the values only if that request is open.
    private func release(_ body: Data) -> LinkDeskOutcome {
        guard let header = try? JSONDecoder().decode(LinkWire.ReleaseHeader.self, from: body) else {
            return .refuse(code: LinkWire.Code.unexpectedFrame, message: "a release frame didn't decode")
        }
        guard let ask = asks[header.request] else {
            return .refuse(code: LinkWire.Code.releaseNotOpen, message: "no open ask has the release's request id, so its values weren't read")
        }
        guard let release = try? JSONDecoder().decode(LinkWire.Release.self, from: body) else {
            return .refuse(code: LinkWire.Code.unexpectedFrame, message: "a release frame didn't decode")
        }
        asks[header.request] = nil
        ask.expiry.cancel()
        ask.waiter.resume(returning: Answer(ask: ask.frame, approvedAt: release.approvedAt, signature: release.signature, values: release.values))
        return .handled
    }

    fileprivate func cleared(_ request: UUID, held: Duration) {
        send(LinkWire.ReleaseCleared(request: request, heldMilliseconds: Int((held / .milliseconds(1)).rounded())))
    }

    /// The open asks.
    public var openAsks: [LinkWire.AuthorizationAsk] {
        asks.values.map(\.frame).sorted { $0.expires < $1.expires }
    }

    // MARK: - Sending

    /// Queues a frame on the current session, if there is one. A frame with no session to
    /// go to isn't lost: the next session's `CardsSubscribe`, and the asks sent again on
    /// it, catch the phone up.
    private func send(_ frame: some WireFrame<LinkWire.FrameType>) {
        current?.send(frame)
    }
}
