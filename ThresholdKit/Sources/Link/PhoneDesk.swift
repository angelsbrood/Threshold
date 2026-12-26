import Envelope
import Fields
import Foundation
import Grants
import Household

/// The phone's side of the session protocol (work item 5). It builds for macOS too, so
/// it's tested on the Mac, against a fake Mac and over loopback.
///
/// - A submitted task is kept until its `TaskAccepted` (or a card for it), and sent again
///   on each new session. The id is the phone's, so that never runs it twice.
/// - Cards are held by revision: a higher one replaces a lower, and anything else is
///   ignored. Each new session starts with `CardsSubscribe`, naming what's held.
/// - A request (an ask for authorization or for the context, a draw question, a grant or a choice) is kept by
///   its id (one sent again is the same request) until it's answered, withdrawn or past its
///   expiry. One sent again after it was answered is a new request to the phone: the answer
///   may not have arrived, and the Mac drops a second one.
public actor PhoneDesk {
    public enum Event: Sendable, Equatable {
        case accepted(UUID)
        case card(LinkWire.Card)
        case ask(LinkWire.AuthorizationAsk)
        /// The Mac asks for the context: the app grants it with no prompt.
        case contextAsk(LinkWire.ContextAsk)
        /// A draw question for the person.
        case question(LinkWire.DrawQuestion)
        /// A grant for the person to allow or not (milestone 6).
        case grant(LinkWire.GrantAsk)
        /// A choice for the person (milestone 7, A5), its rows screened by the phone's own
        /// tripwire: one that trips is dropped and counted.
        case choice(LinkWire.ChoiceAsk)
        /// What a site's form needs and nobody said (milestone 9).
        case boxes(LinkWire.BoxAsk)
        case withdrawn(UUID, LinkWire.WithdrawnBecause)
        case cleared(LinkWire.ReleaseCleared)
    }

    /// An open request from the Mac.
    private enum Open {
        case ask(LinkWire.AuthorizationAsk)
        case context(LinkWire.ContextAsk)
        case question(LinkWire.DrawQuestion)
        case grant(LinkWire.GrantAsk)
        /// The choice as screened here, and how many rows the phone's tripwire dropped.
        case choice(LinkWire.ChoiceAsk, droppedHere: Int)
        case boxes(LinkWire.BoxAsk)

        var expires: Date {
            switch self {
            case .ask(let ask): ask.expires
            case .context(let ask): ask.expires
            case .question(let question): question.expires
            case .grant(let ask): ask.expires
            case .choice(let ask, _): ask.expires
            case .boxes(let ask): ask.expires
            }
        }
    }

    public enum DeskError: Error, Sendable, Equatable, CustomStringConvertible {
        /// No session: the Mac can't be reached now.
        case notConnected
        /// The request isn't open: it was answered, withdrawn or expired, or never came.
        case notOpen

        public var description: String {
            switch self {
            case .notConnected: "the Mac can't be reached"
            case .notOpen: "the request isn't open any more"
            }
        }
    }

    /// What changed, as it arrives. One reader.
    public nonisolated let events: AsyncStream<Event>
    private let continuation: AsyncStream<Event>.Continuation
    private let tripwire: LinkTripwire
    private let now: @Sendable () -> Date
    private var pending: [LinkWire.TaskSubmit] = []
    private var cards: [UUID: LinkWire.Card] = [:]
    /// Finished cards the person deleted from the phone (milestone 6, item 5), by the revision
    /// they had: still named as held, so the Mac doesn't send them again.
    private var deleted: [UUID: Int] = [:]
    private var requests: [UUID: Open] = [:]
    /// Each task's Live Activity's push token (milestone 6, item 7), sent again on each session
    /// while its task runs.
    private var activities: [UUID: Data] = [:]
    private var current: (id: Int, send: LinkSend)?
    private var sessions = 0

    /// `cards` are the ones the phone kept from before, and `deleted` the cards it deleted. A
    /// task whose text trips `tripwire` is refused before it's queued.
    public init(cards: [LinkWire.Card] = [], deleted: [LinkWire.Held] = [], tripwire: LinkTripwire = .profile,
                now: @escaping @Sendable () -> Date = Date.init) {
        (events, continuation) = AsyncStream<Event>.makeStream()
        self.tripwire = tripwire
        self.now = now
        for card in cards where card.revision > self.cards[card.id]?.revision ?? 0 {
            self.cards[card.id] = card
        }
        for held in deleted where self.cards[held.id] == nil {
            self.deleted[held.id] = max(held.revision, self.deleted[held.id] ?? 0)
        }
    }

    // MARK: - Sessions

    /// Makes `send` the desk's way to the Mac, in place of any session before. It sends
    /// `CardsSubscribe` with the cards held, then every task not yet accepted, then the Live
    /// Activities' tokens of the tasks still running. Returns the session's id, for `detach`.
    public func attach(_ send: @escaping LinkSend) -> Int {
        sessions += 1
        current = (sessions, send)
        let held = (cards.values.map { LinkWire.Held(id: $0.id, revision: $0.revision) } + deletedCards).sorted { $0.id.uuidString < $1.id.uuidString }
        send(LinkWire.CardsSubscribe(held: held))
        for submit in pending {
            send(submit)
        }
        for (task, token) in activities.sorted(by: { $0.key.uuidString < $1.key.uuidString }) where cards[task]?.state.isFinal != true {
            send(LinkWire.ActivityToken(task: task, token: token))
        }
        return sessions
    }

    /// Session `id` ended. If a later session replaced it, nothing changes.
    public func detach(_ id: Int) {
        if current?.id == id { current = nil }
    }

    /// Serves `session` until it ends: attaches, hands the desk every frame the session
    /// passes on, and refuses the session on a frame the desk refuses.
    public func serve(_ session: LinkSession) async {
        let (outbox, post) = AsyncStream<any WireFrame<LinkWire.FrameType>>.makeStream()
        let writer = Task {
            for await frame in outbox {
                try? await session.send(frame)
            }
        }
        let id = attach { post.yield($0) }
        for await raw in session.incoming {
            if case .refuse(let code, let message) = receive(raw) {
                await session.refuse(code: code, message)
                break
            }
        }
        detach(id)
        post.finish()
        await writer.value
    }

    /// True while a session is attached.
    public var isConnected: Bool {
        current != nil
    }

    /// The attached session's number, nil while none is. Each session's number is above every
    /// one before it, and an older session's detach leaves a newer one attached, so a number
    /// above one read earlier is a session that started since.
    public var session: Int? {
        current?.id
    }

    // MARK: - From the Mac

    /// One frame from the Mac, after the session's checks (the wire's rules, the tripwire).
    public func receive(_ raw: RawFrame<LinkWire.FrameType>) -> LinkDeskOutcome {
        do {
            switch raw.type {
            case .taskAccepted:
                let id = try raw.decode(LinkWire.TaskAccepted.self).id
                if accept(id) { continuation.yield(.accepted(id)) }
            case .card:
                let card = tripwire.screened(try raw.decode(LinkWire.Card.self))
                guard card.revision > cards[card.id]?.revision ?? deleted[card.id] ?? 0 else { break }
                if accept(card.id) { continuation.yield(.accepted(card.id)) }
                cards[card.id] = card
                // A later revision of a deleted card, should one come, is held again.
                deleted[card.id] = nil
                continuation.yield(.card(card))
            case .authorizationAsk:
                let ask = try raw.decode(LinkWire.AuthorizationAsk.self)
                if hold(ask.request, .ask(ask)) { continuation.yield(.ask(ask)) }
            case .contextAsk:
                let ask = try raw.decode(LinkWire.ContextAsk.self)
                if hold(ask.request, .context(ask)) { continuation.yield(.contextAsk(ask)) }
            case .drawQuestion:
                let question = try raw.decode(LinkWire.DrawQuestion.self)
                guard hold(question.request, .question(question)) else { break }
                if question.asksForAProfile {
                    try? decline(question.request, reason: "this iPhone asks whose details on the approval")
                } else {
                    continuation.yield(.question(question))
                }
            case .grantAsk:
                let ask = try raw.decode(LinkWire.GrantAsk.self)
                if hold(ask.request, .grant(ask)) { continuation.yield(.grant(ask)) }
            case .choiceAsk:
                let sent = try raw.decode(LinkWire.ChoiceAsk.self)
                let ask = tripwire.screened(sent)
                guard hold(ask.request, .choice(ask, droppedHere: ask.dropped - sent.dropped)) else { break }
                if ask.options.isEmpty {
                    // Every row held a value: nothing to show, so no pick, said at once.
                    try? choose(ask.request, pick: nil)
                } else {
                    continuation.yield(.choice(ask))
                }
            case .boxAsk:
                let ask = try raw.decode(LinkWire.BoxAsk.self)
                guard hold(ask.request, .boxes(ask)) else { break }
                // One the card couldn't show whole gets no answer, said at once.
                if ask.isShowable { continuation.yield(.boxes(ask)) } else { try? answer(ask.request, boxes: nil) }
            case .authorizationWithdrawn:
                let withdrawn = try raw.decode(LinkWire.AuthorizationWithdrawn.self)
                guard requests.removeValue(forKey: withdrawn.request) != nil else { break }
                continuation.yield(.withdrawn(withdrawn.request, withdrawn.because))
            case .releaseCleared:
                continuation.yield(.cleared(try raw.decode(LinkWire.ReleaseCleared.self)))
            default:
                return .refuse(code: LinkWire.Code.unexpectedFrame, message: "the phone's desk doesn't take \(raw.type)")
            }
        } catch {
            return .refuse(code: LinkWire.Code.unexpectedFrame, message: "a \(raw.type) frame didn't decode")
        }
        return .handled
    }

    /// Holds a request until it's answered. False if it's held already or past its expiry.
    private func hold(_ request: UUID, _ open: Open) -> Bool {
        guard requests[request] == nil, open.expires > now() else { return false }
        requests[request] = open
        return true
    }

    /// Drops task `id` from the ones waiting for `TaskAccepted`. True if it was waiting.
    private func accept(_ id: UUID) -> Bool {
        guard let index = pending.firstIndex(where: { $0.id == id }) else { return false }
        pending.remove(at: index)
        return true
    }

    // MARK: - From the person

    /// Queues a task for the Mac, and sends it now if there's a session. Throws
    /// `LinkTripwire.Tripped` if its text holds a value the vault could release.
    @discardableResult
    public func submit(_ text: String, source: LinkWire.TaskSource, id: UUID = UUID(), thread: UUID? = nil) throws -> UUID {
        let frame = LinkWire.TaskSubmit(id: id, text: text, source: source, thread: thread)
        try tripwire.check(frame)
        guard !pending.contains(where: { $0.id == id }), cards[id] == nil else { return id }
        pending.append(frame)
        current?.send(frame)
        return id
    }

    /// Drops task `id` if the Mac hasn't accepted it, so it isn't sent again on a later
    /// session. True if it was waiting. The App Intent uses it when no `TaskAccepted` came in
    /// time, so a task it said wasn't sent never leaves later (decided 2026-12-05).
    @discardableResult
    public func forget(_ id: UUID) -> Bool {
        accept(id)
    }

    /// Deletes finished card `id` from the phone: it's no longer held, but still named in
    /// `CardsSubscribe`, so the Mac, which keeps its own record, doesn't send it again. A card
    /// that hasn't finished can't be deleted (cancel it). True if it was deleted.
    @discardableResult
    public func delete(_ id: UUID) -> Bool {
        guard let card = cards[id], card.state.isFinal else { return false }
        cards[id] = nil
        deleted[id] = card.revision
        return true
    }

    /// Gives the Mac task `task`'s Live Activity's push token (milestone 6, item 7): now, if
    /// there's a session, and on each session after while the task runs.
    public func activity(_ task: UUID, token: Data) {
        guard activities[task] != token else { return }
        activities[task] = token
        current?.send(LinkWire.ActivityToken(task: task, token: token))
    }

    /// Asks the Mac to cancel task `id`. A task not yet sent is dropped here.
    public func cancel(_ id: UUID) throws {
        guard let current else { throw DeskError.notConnected }
        _ = accept(id)
        current.send(LinkWire.TaskCancel(id: id))
    }

    /// Answers an open ask with the approved values, from `profile` with `fromDefault` from
    /// the default's. Item 6 makes the signature, over both.
    ///
    /// With `content`, the person's own note and summary the ask's commitment makes (milestone 8,
    /// C5), which the signature covers by its label and kind (`Commitment.made`, milestone 9, A1).
    public func release(_ request: UUID, profile: UUID, fromDefault: [AutofillField], approvedAt: Date, signature: Data,
                        values: [LinkWire.ReleasedValue], content: [ReleasedContent] = []) throws {
        let current = try answering(request)
        current.send(LinkWire.Release(request: request, profile: profile, fromDefault: fromDefault, approvedAt: approvedAt,
                                      signature: signature, values: values, content: content.isEmpty ? nil : content))
    }

    /// Answers an open ask or question with no: nothing is released, or the question goes
    /// unanswered and the run stops.
    public func decline(_ request: UUID, reason: String) throws {
        let frame = LinkWire.AuthorizationDecline(request: request, reason: reason)
        try tripwire.check(frame)
        let current = try answering(request)
        current.send(frame)
    }

    /// Grants the context for an open ask. A grant the tripwire refuses, or one too large for
    /// a frame, isn't sent: the Mac gets the reason instead, so a grant never goes missing.
    /// Returns that reason, or nil if the compartment went.
    @discardableResult
    public func grant(_ request: UUID, compartment: Compartment) throws -> Unavailability? {
        let frame = LinkWire.ContextGrant(request: request, compartment: compartment)
        let refused: Unavailability?
        if !tripwire.admits(frame) {
            refused = .tripwire
        } else if (try? FrameCodec.encode(frame).count).map({ $0 - 4 > Int(LinkWire.maxFrameLength) }) ?? true {
            // The encoding's first 4 bytes are its length; the cap counts the type byte and the body.
            refused = .tooLarge
        } else {
            refused = nil
        }
        let current = try answering(request)
        current.send(refused.map { LinkWire.ContextGrant(request: request, unavailable: $0) } ?? frame)
        return refused
    }

    /// Answers an open ask for the context with why there's none.
    public func grant(_ request: UUID, unavailable: Unavailability) throws {
        let current = try answering(request)
        current.send(LinkWire.ContextGrant(request: request, unavailable: unavailable))
    }

    /// Answers an open draw question.
    public func answer(_ request: UUID, _ answer: Household.DrawAnswer) throws {
        let frame = LinkWire.DrawAnswer(request: request, answer: answer)
        try tripwire.check(frame)
        let current = try answering(request)
        current.send(frame)
    }

    /// Answers an open grant with how it ended. The outcome holds no text, and the tripwire
    /// checks it all the same.
    public func answer(_ request: UUID, grant outcome: GrantOutcome) throws {
        let frame = LinkWire.GrantAnswer(request: request, outcome: outcome)
        try tripwire.check(frame)
        let current = try answering(request)
        current.send(frame)
    }

    /// Answers an open choice with the person's pick, by the option's id, or nil for Not Now,
    /// with the rows the phone's tripwire dropped. A pick the choice didn't show isn't sent.
    public func choose(_ request: UUID, pick: ChoiceOption.ID?) throws {
        guard case .choice(let ask, let droppedHere)? = requests[request] else { throw DeskError.notOpen }
        guard pick.map(ask.offers) ?? true else { throw DeskError.notOpen }
        let frame = LinkWire.ChoiceAnswer(request: request, pick: pick, dropped: droppedHere)
        try tripwire.check(frame)
        let current = try answering(request)
        current.send(frame)
    }

    /// Answers a site's open boxes with what the person gave, or nil where they stopped the task, with how many numbers were too
    /// long to send. An answer the ask doesn't admit isn't sent.
    public func answer(_ request: UUID, boxes answers: [Int]?, tooLong: Int = 0) throws {
        guard case .boxes(let ask)? = requests[request] else { throw DeskError.notOpen }
        guard answers.map(ask.admits) ?? true else { throw DeskError.notOpen }
        let frame = LinkWire.BoxAnswer(request: request, answers: answers, tooLong: tooLong)
        try tripwire.check(frame)
        let current = try answering(request)
        current.send(frame)
    }

    /// True while `request` is open here: held, not answered, withdrawn or past its expiry.
    public func isOpen(_ request: UUID) -> Bool {
        requests[request].map { $0.expires > now() } ?? false
    }

    /// Closes request `request` for an answer, if it's open and there's a session to send
    /// the answer on. A request past its expiry is dropped.
    private func answering(_ request: UUID) throws -> (id: Int, send: LinkSend) {
        guard let open = requests[request] else { throw DeskError.notOpen }
        guard open.expires > now() else {
            requests[request] = nil
            throw DeskError.notOpen
        }
        guard let current else { throw DeskError.notConnected }
        requests[request] = nil
        return current
    }

    // MARK: - State

    /// The open asks, soonest to expire first.
    public var openAsks: [LinkWire.AuthorizationAsk] {
        let now = now()
        return requests.values.compactMap { if case .ask(let ask) = $0, ask.expires > now { ask } else { nil } }.sorted { $0.expires < $1.expires }
    }

    /// The open draw questions, soonest to expire first.
    public var openQuestions: [LinkWire.DrawQuestion] {
        let now = now()
        return requests.values.compactMap { if case .question(let question) = $0, question.expires > now { question } else { nil } }
            .sorted { $0.expires < $1.expires }
    }

    /// The open choices, as screened here, soonest to expire first.
    public var openChoices: [LinkWire.ChoiceAsk] {
        let now = now()
        return requests.values.compactMap { if case .choice(let ask, _) = $0, ask.expires > now { ask } else { nil } }.sorted { $0.expires < $1.expires }
    }

    /// The sites' open boxes, soonest to expire first.
    public var openBoxes: [LinkWire.BoxAsk] {
        let now = now()
        return requests.values.compactMap { if case .boxes(let ask) = $0, ask.expires > now { ask } else { nil } }.sorted { $0.expires < $1.expires }
    }

    /// The open grants, soonest to expire first.
    public var openGrants: [LinkWire.GrantAsk] {
        let now = now()
        return requests.values.compactMap { if case .grant(let ask) = $0, ask.expires > now { ask } else { nil } }.sorted { $0.expires < $1.expires }
    }

    /// The cards held.
    public var heldCards: [LinkWire.Card] {
        cards.values.sorted { $0.id.uuidString < $1.id.uuidString }
    }

    /// The cards deleted, by the revision each had, for the phone to keep.
    public var deletedCards: [LinkWire.Held] {
        deleted.map { LinkWire.Held(id: $0.key, revision: $0.value) }.sorted { $0.id.uuidString < $1.id.uuidString }
    }

    /// The tasks waiting for `TaskAccepted`, in the order they were submitted.
    public var pendingTasks: [UUID] {
        pending.map(\.id)
    }
}
