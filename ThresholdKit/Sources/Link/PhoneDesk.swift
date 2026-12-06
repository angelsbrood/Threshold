import Envelope
import Fields
import Foundation

/// The phone's side of the session protocol (work item 5). It builds for macOS too, so
/// it's tested on the Mac, against a fake Mac and over loopback.
///
/// - A submitted task is kept until its `TaskAccepted` (or a card for it), and sent again
///   on each new session. The id is the phone's, so that never runs it twice.
/// - Cards are held by revision: a higher one replaces a lower, and anything else is
///   ignored. Each new session starts with `CardsSubscribe`, naming what's held.
/// - An ask is kept by request id (one sent again is the same ask) until it's answered,
///   withdrawn or past its expiry.
public actor PhoneDesk {
    public enum Event: Sendable, Equatable {
        case accepted(UUID)
        case card(LinkWire.Card)
        case ask(LinkWire.AuthorizationAsk)
        case withdrawn(UUID, LinkWire.WithdrawnBecause)
        case cleared(LinkWire.ReleaseCleared)
    }

    public enum DeskError: Error, Sendable, Equatable, CustomStringConvertible {
        /// No session: the Mac can't be reached now.
        case notConnected
        /// The ask isn't open: it was answered, withdrawn or expired, or never came.
        case notOpen

        public var description: String {
            switch self {
            case .notConnected: "the Mac can't be reached"
            case .notOpen: "the ask isn't open any more"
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
    private var asks: [UUID: LinkWire.AuthorizationAsk] = [:]
    private var current: (id: Int, send: LinkSend)?
    private var sessions = 0

    /// `cards` are the ones the phone kept from before. A task whose text trips
    /// `tripwire` is refused before it's queued.
    public init(cards: [LinkWire.Card] = [], tripwire: LinkTripwire = .profile, now: @escaping @Sendable () -> Date = Date.init) {
        (events, continuation) = AsyncStream<Event>.makeStream()
        self.tripwire = tripwire
        self.now = now
        for card in cards where card.revision > self.cards[card.id]?.revision ?? 0 {
            self.cards[card.id] = card
        }
    }

    // MARK: - Sessions

    /// Makes `send` the desk's way to the Mac, in place of any session before. It sends
    /// `CardsSubscribe` with the cards held, then every task not yet accepted. Returns the
    /// session's id, for `detach`.
    public func attach(_ send: @escaping LinkSend) -> Int {
        sessions += 1
        current = (sessions, send)
        let held = cards.values.map { LinkWire.Held(id: $0.id, revision: $0.revision) }.sorted { $0.id.uuidString < $1.id.uuidString }
        send(LinkWire.CardsSubscribe(held: held))
        for submit in pending {
            send(submit)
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

    // MARK: - From the Mac

    /// One frame from the Mac, after the session's checks (the wire's rules, the tripwire).
    public func receive(_ raw: RawFrame<LinkWire.FrameType>) -> LinkDeskOutcome {
        do {
            switch raw.type {
            case .taskAccepted:
                let id = try raw.decode(LinkWire.TaskAccepted.self).id
                if accept(id) { continuation.yield(.accepted(id)) }
            case .card:
                let card = try raw.decode(LinkWire.Card.self)
                guard card.revision > cards[card.id]?.revision ?? 0 else { break }
                if accept(card.id) { continuation.yield(.accepted(card.id)) }
                cards[card.id] = card
                continuation.yield(.card(card))
            case .authorizationAsk:
                let ask = try raw.decode(LinkWire.AuthorizationAsk.self)
                guard asks[ask.request] == nil, ask.expires > now() else { break }
                asks[ask.request] = ask
                continuation.yield(.ask(ask))
            case .authorizationWithdrawn:
                let withdrawn = try raw.decode(LinkWire.AuthorizationWithdrawn.self)
                guard asks.removeValue(forKey: withdrawn.request) != nil else { break }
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
    public func submit(_ text: String, source: LinkWire.TaskSource, id: UUID = UUID()) throws -> UUID {
        let frame = LinkWire.TaskSubmit(id: id, text: text, source: source)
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

    /// Asks the Mac to cancel task `id`. A task not yet sent is dropped here.
    public func cancel(_ id: UUID) throws {
        guard let current else { throw DeskError.notConnected }
        _ = accept(id)
        current.send(LinkWire.TaskCancel(id: id))
    }

    /// Answers an open ask with the approved values. Item 6 makes the signature.
    public func release(_ request: UUID, approvedAt: Date, signature: Data, values: [LinkWire.ReleasedValue]) throws {
        let current = try answering(request)
        current.send(LinkWire.Release(request: request, approvedAt: approvedAt, signature: signature, values: values))
    }

    /// Answers an open ask with no: nothing is released.
    public func decline(_ request: UUID, reason: String) throws {
        let frame = LinkWire.AuthorizationDecline(request: request, reason: reason)
        try tripwire.check(frame)
        let current = try answering(request)
        current.send(frame)
    }

    /// Closes ask `request` for an answer, if it's open and there's a session to send the
    /// answer on. An ask past its expiry is dropped.
    private func answering(_ request: UUID) throws -> (id: Int, send: LinkSend) {
        guard let ask = asks[request] else { throw DeskError.notOpen }
        guard ask.expires > now() else {
            asks[request] = nil
            throw DeskError.notOpen
        }
        guard let current else { throw DeskError.notConnected }
        asks[request] = nil
        return current
    }

    // MARK: - State

    /// The open asks, soonest to expire first.
    public var openAsks: [LinkWire.AuthorizationAsk] {
        let now = now()
        return asks.values.filter { $0.expires > now }.sorted { $0.expires < $1.expires }
    }

    /// The cards held.
    public var heldCards: [LinkWire.Card] {
        cards.values.sorted { $0.id.uuidString < $1.id.uuidString }
    }

    /// The tasks waiting for `TaskAccepted`, in the order they were submitted.
    public var pendingTasks: [UUID] {
        pending.map(\.id)
    }
}
