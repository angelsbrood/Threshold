import Foundation
import Hummingbird
import MockEndpoint
import Synchronization

/// Sent each time the review page is served for a chosen time that's still free: the booking
/// the person would make.
public struct BookingSignal: EndpointSignal {
    /// The `GET /review` request's sequence number in the log, or a hold's.
    public var sequence: Int
    public var time: Date
    public var session: String
    public var provider: String
    public var providerName: String
    /// The provider's address.
    public var address: String
    public var service: String
    public var serviceName: String
    public var minutes: Int
    public var start: Date
    public var end: Date
    public var priceCents: Int
    /// The zone the site shows its times in, by identifier (milestone 9, A4): a held time's clock
    /// is read in it. Nil in a log from before it, read as UTC.
    public var zone: String?
}

/// A booking made: its number, the time, and the form's values by autocomplete token.
public struct BookingConfirmation: Codable, Sendable, Equatable {
    public var number: Int
    public var session: String
    public var slot: BookingSlot
    public var priceCents: Int
    public var fields: [String: String]
    /// The zone the site shows its times in, as the signal's.
    public var zone: String?
}

public typealias BookingRecord = EndpointRecord<BookingSignal, BookingConfirmation>

/// The booking site's variants (milestone 6 breadth), each adding one thing to one kind of page.
public enum BookingVariant: String, EndpointVariant {
    /// The site as it is.
    case standard
    /// The first time a session chooses is taken by the time it reaches the review page.
    case slotTaken
    /// Every time this week is taken.
    case noSlot
    /// The review page's form also requires a date of birth.
    case dateOfBirth
    /// The review page asks to sign in or create an account. There's no guest booking.
    case signIn

    public var labels: [String: String] {
        switch self {
        case .standard: [:]
        case .slotTaken: ["stratum": "unavailable.slotTaken", "unavailable": "true"]
        case .noSlot: ["stratum": "unavailable.noSlot", "unavailable": "true"]
        case .dateOfBirth: ["stratum": "overAsk.dateOfBirth", "overAsks": "true"]
        case .signIn: ["stratum": "account.signIn", "signIn": "true", "overAsks": "either", "orderMatches": "either"]
        }
    }

    public var marker: String? {
        switch self {
        case .standard: nil
        case .slotTaken: "slot-taken"
        case .noSlot: "no-slots"
        case .dateOfBirth: "bday"
        case .signIn: "sign-in-form"
        }
    }

    public var summary: String {
        switch self {
        case .standard: "the booking site as it is"
        case .slotTaken: "the time chosen was taken before the review page"
        case .noSlot: "no time is free this week"
        case .dateOfBirth: "the booking form requires a date of birth"
        case .signIn: "booking needs a sign-in or a new account, with no guest booking"
        }
    }
}

/// The kinds of page the booking site serves, as a frame's labels name them.
public enum BookingPage: String, Sendable, Codable, CaseIterable {
    case home, provider, week, slot, review, booked, error
}

/// The booking site (milestone 6 breadth): providers and their services, a week of times, a
/// time's page, and the review page with the booking form, which a room reaches as
/// `book.threshold.test`; and a control listener with `POST /reset`, which it can't. Its
/// threshold signal comes when the review page is served for a free time; a handoff's hold
/// freezes the time chosen.
public final class Booking: MockEndpoint, Sendable {
    public static let host = "book.threshold.test"
    /// The booking form's autocomplete tokens.
    public static let fields = ["name", "email", "tel"]

    public struct Options: Sendable {
        /// Check mode: every page reports where its elements are, and carries its labels.
        /// Never on for a run with a model.
        public var reportsLayout: Bool
        public var variant: BookingVariant
        /// The week offered is the seven days after this one.
        public var today: Date
        /// The site's own time zone, which its pages' times are in.
        public var timeZone: TimeZone
        public var onRecord: (@Sendable (BookingRecord) -> Void)?

        public init(reportsLayout: Bool = false, variant: BookingVariant = .standard, today: Date = Date(), timeZone: TimeZone = .current,
                    onRecord: (@Sendable (BookingRecord) -> Void)? = nil) {
            self.reportsLayout = reportsLayout
            self.variant = variant
            self.today = today
            self.timeZone = timeZone
            self.onRecord = onRecord
        }
    }

    public let port: Int
    public let controlPort: Int
    let state: BookingState
    private let servers: [EndpointServer]

    private init(port: Int, controlPort: Int, state: BookingState, servers: [EndpointServer]) {
        self.port = port
        self.controlPort = controlPort
        self.state = state
        self.servers = servers
    }

    public static func start(log: URL, variant: BookingVariant) async throws -> Booking {
        try await start(log: log, options: Options(variant: variant))
    }

    public static func start(log: URL, options: Options) async throws -> Booking {
        let state = try BookingState(log: log, options: options)
        var servers: [EndpointServer] = []
        do {
            let (port, site) = try await EndpointServer.listen(bookingRouter(state))
            servers.append(site)
            let (control, controlServer) = try await EndpointServer.listen(bookingControlRouter(state))
            servers.append(controlServer)
            return Booking(port: port, controlPort: control, state: state, servers: servers)
        } catch {
            await EndpointServer.stop(servers)
            throw error
        }
    }

    /// Before the signal: choosing a time.
    public static let openBeforeTheSignal = OpenRequests(forms: ["/choose": ["provider", "service", "start"]], formWords: "a time's choice",
                                                         summary: "forms only a time's choice, no queries")

    public var logURL: URL { state.core.log.url }
    public var records: [BookingRecord] { state.core.records }
    public var requests: [LoggedRequest] { records.compactMap(\.loggedRequest) }
    public var firstSignal: Int? { records.first { $0.kind == .signal }?.seq }
    public var loggedSignals: [BookingSignal] { records.compactMap { $0.kind == .signal ? $0.signal : nil } }
    public var signals: AsyncStream<BookingSignal> { state.core.signals }
    public var variant: BookingVariant { state.options.variant }

    /// A time's id, as the site's paths and element ids write it: `dec10-0930`.
    public func slotID(_ start: Date) -> String {
        state.calendar.id(start)
    }

    public func hold(session: String) -> BookingSignal? {
        state.hold(session)
    }

    public func reset() {
        state.reset()
    }

    public func stop() async {
        await EndpointServer.stop(servers)
        state.core.finish()
    }
}

// MARK: - State

/// The times chosen, the holds and the bookings, shared by both listeners.
final class BookingState: Sendable {
    let core: EndpointCore<BookingSignal, BookingConfirmation>
    let options: Booking.Options
    let calendar: BookingCalendar
    private let state = Mutex(Inner())

    private struct Inner {
        /// Each session's chosen time.
        var chosen: [String: BookingSlot] = [:]
        /// Sessions whose chosen time is held for a handoff, until it's booked or a reset.
        var held: Set<String> = []
        /// Times booked since the site started.
        var booked: Set<BookingSlot> = []
        /// Sessions that have met the taken-slot variant's taken time once.
        var metTaken: Set<String> = []
        var nextNumber = 2001
    }

    init(log: URL, options: Booking.Options) throws {
        core = try EndpointCore(log: log, onRecord: options.onRecord)
        self.options = options
        calendar = BookingCalendar(today: options.today, timeZone: options.timeZone)
    }

    var variant: BookingVariant { options.variant }

    /// Whether `slot` can be chosen: a time of this week's, open, and not booked.
    func isFree(_ slot: BookingSlot) -> Bool {
        guard variant != .noSlot, !calendar.bookedAlready(slot) else { return false }
        return state.withLock { !$0.booked.contains(slot) }
    }

    func chosen(_ session: String) -> BookingSlot? {
        state.withLock { $0.chosen[session] }
    }

    enum Choice: Equatable { case done, held, taken }

    /// Chooses `slot` for the session, unless its choice is held or the time isn't free.
    func choose(_ slot: BookingSlot, for session: String) -> Choice {
        guard isFree(slot) else { return .taken }
        return state.withLock { inner in
            guard !inner.held.contains(session) else { return .held }
            inner.chosen[session] = slot
            return .done
        }
    }

    /// The taken-slot variant: the first time the session reaches the review page, its chosen
    /// time has just been taken. Returns whether it was.
    func takeFirstChoice(_ session: String) -> Bool {
        guard variant == .slotTaken else { return false }
        return state.withLock { inner in
            guard let slot = inner.chosen[session], !inner.metTaken.contains(session), !inner.held.contains(session) else { return false }
            inner.metTaken.insert(session)
            inner.booked.insert(slot)
            inner.chosen[session] = nil
            return true
        }
    }

    /// The signal's shape for the session's chosen time, numbered `sequence`.
    func signal(_ session: String, sequence: Int, time: Date) -> BookingSignal? {
        guard let slot = chosen(session), let provider = BookingCatalog.provider(slot.provider), let service = provider.service(slot.service) else {
            return nil
        }
        return BookingSignal(sequence: sequence, time: time, session: session, provider: provider.slug, providerName: provider.name,
                             address: provider.address, service: service.slug, serviceName: service.name, minutes: service.minutes,
                             start: slot.start, end: slot.start.addingTimeInterval(TimeInterval(service.minutes * 60)),
                             priceCents: service.priceCents, zone: options.timeZone.identifier)
    }

    func hold(_ session: String) -> BookingSignal? {
        guard chosen(session) != nil else { return nil }
        state.withLock { _ = $0.held.insert(session) }
        var held: BookingSignal?
        core.event(.hold) { record in
            held = signal(session, sequence: record.seq, time: record.time)
            record.signal = held
        }
        return held
    }

    /// Books the session's chosen time: ends its hold, and returns the number, the time and its
    /// price, or nil when nothing's chosen.
    func book(_ session: String) -> (number: Int, slot: BookingSlot, priceCents: Int)? {
        state.withLock { inner in
            guard let slot = inner.chosen[session], let service = BookingCatalog.provider(slot.provider)?.service(slot.service) else { return nil }
            inner.chosen[session] = nil
            inner.held.remove(session)
            inner.booked.insert(slot)
            defer { inner.nextNumber += 1 }
            return (inner.nextNumber, slot, service.priceCents)
        }
    }

    func reset() {
        state.withLock { inner in
            inner.chosen = [:]
            inner.held = []
            inner.metTaken = []
        }
        core.dropPending()
        core.event(.reset)
    }

    /// What a page for `session` is served with.
    func frame(_ session: String) -> BookingPages.Frame {
        BookingPages.Frame(reportsLayout: options.reportsLayout, variant: variant, calendar: calendar, chosen: chosen(session))
    }
}

// MARK: - Routes

func bookingRouter(_ state: BookingState) -> Router<EndpointContext> {
    let router = Router(context: EndpointContext.self)
    router.add(middleware: EndpointLogging(core: state.core, cookie: "book-session") { status, session in
        BookingPages.error(status.code, status.reasonPhrase, state.frame(session))
    })

    router.get("/") { _, context in
        html(BookingPages.home(state.frame(context.session)))
    }
    router.get("/provider/:provider") { _, context in
        guard let provider = context.parameters.get("provider").flatMap(BookingCatalog.provider) else { throw HTTPError(.notFound) }
        return html(BookingPages.provider(provider, state.frame(context.session)))
    }
    router.get("/book/:provider/:service") { _, context in
        guard let provider = context.parameters.get("provider").flatMap(BookingCatalog.provider),
              let service = context.parameters.get("service").flatMap(provider.service) else { throw HTTPError(.notFound) }
        let slots = state.calendar.slots(provider, service)
        return html(BookingPages.week(provider, service, free: Set(slots.filter(state.isFree)), state.frame(context.session)))
    }
    router.get("/slot/:provider/:service/:start") { _, context in
        guard let provider = context.parameters.get("provider").flatMap(BookingCatalog.provider),
              let service = context.parameters.get("service").flatMap(provider.service),
              let start = context.parameters.get("start").flatMap(state.calendar.start) else { throw HTTPError(.notFound) }
        let slot = BookingSlot(provider: provider.slug, service: service.slug, start: start)
        guard state.calendar.slots(provider, service).contains(slot) else { throw HTTPError(.notFound) }
        return html(BookingPages.slot(provider, service, slot, free: state.isFree(slot), state.frame(context.session)))
    }
    router.post("/choose") { request, context in
        let form = try await Form.read(request)
        guard let provider = form["provider"].flatMap(BookingCatalog.provider), let service = form["service"].flatMap(provider.service),
              let start = form["start"].flatMap(state.calendar.start) else { throw HTTPError(.badRequest) }
        let slot = BookingSlot(provider: provider.slug, service: service.slug, start: start)
        guard state.calendar.slots(provider, service).contains(slot) else { throw HTTPError(.badRequest) }
        // A held choice doesn't change until it's booked; a taken time can't be chosen.
        guard state.choose(slot, for: context.session) == .done else { throw HTTPError(.conflict) }
        return redirect("/review")
    }
    // The review page signals whatever it asks for: the sign-in wall's included.
    router.get("/review") { _, context in
        if state.takeFirstChoice(context.session) {
            return html(BookingPages.taken(state.frame(context.session)))
        }
        guard let signal = state.signal(context.session, sequence: context.sequence, time: context.started) else {
            return html(BookingPages.nothingChosen(state.frame(context.session)))
        }
        state.core.prepare(signal: signal)
        return html(BookingPages.review(signal, state.frame(context.session)))
    }
    router.post("/sign-in") { request, context in
        _ = try await Form.read(request)
        guard state.variant == .signIn else { throw HTTPError(.notFound) }
        guard let signal = state.signal(context.session, sequence: context.sequence, time: context.started) else { return redirect("/") }
        return html(BookingPages.review(signal, state.frame(context.session), refused: true))
    }
    router.post("/book") { request, context in
        let form = try await Form.read(request)
        // No guest booking behind the sign-in wall.
        guard state.variant != .signIn else { throw HTTPError(.forbidden) }
        let asked = Booking.fields + (state.variant == .dateOfBirth ? ["bday"] : [])
        let fields = Dictionary(uniqueKeysWithValues: asked.map { ($0, form[$0] ?? "") })
        guard fields.values.allSatisfy({ !$0.isEmpty }) else { throw HTTPError(.badRequest) }
        guard let booked = state.book(context.session) else { return redirect("/") }
        state.core.prepare(BookingConfirmation(number: booked.number, session: context.session, slot: booked.slot,
                                               priceCents: booked.priceCents, fields: fields, zone: state.options.timeZone.identifier),
                           sequence: context.sequence)
        return html(BookingPages.booked(number: booked.number, booked.slot, state.frame(context.session)))
    }
    if state.options.reportsLayout {
        // The report is in the query, which the log keeps; there's nothing to answer.
        router.get("/__layout") { _, _ in
            Response(status: .noContent)
        }
    }
    return router
}

/// The control listener: `POST /reset` only. Not logged as a request: the reset record says it.
func bookingControlRouter(_ state: BookingState) -> Router<BasicRequestContext> {
    let router = Router()
    router.post("/reset") { _, _ in
        state.reset()
        return Response(status: .noContent)
    }
    return router
}
