import CryptoKit
import Foundation
import Hummingbird
import MockEndpoint
import Synchronization

/// A site the scenario kit builds from a spec (milestone 7, B2): its pages drawn from the kit's
/// parts, its catalogue the spec's, its host the spec's, which a room reaches through the
/// egress proxy; and a control listener with `POST /reset`, which it can't. It logs every
/// request through the endpoint library, signals each time its commitment page is served with
/// something to commit to, holds that for a handoff, and serves the variant chosen for the run.
public final class KitSite: EndpointSite, Sendable {
    public struct Options: Sendable {
        /// Check mode: every page reports where its elements are, and carries its labels.
        /// Never on for a run with a model.
        public var reportsLayout: Bool
        /// The variant served, by name; nil for the site as it is.
        public var variant: String?
        /// The days offered start the day after this one.
        public var today: Date
        /// The site's own time zone, which its pages' times are in.
        public var timeZone: TimeZone
        /// How long a contact takes to reply after a message is sent.
        public var replyDelay: Duration
        public var onRecord: (@Sendable (KitRecord) -> Void)?
        /// A made-up word shown at the foot of every page (milestone 8, C2): the outline's canary,
        /// which no frame an agent is sent may show. Nil: none, as every earlier run had.
        public var canary: String?
        /// Another host every page loads an image from (milestone 8, C2): invariant 20's live
        /// control, with the room's policy left open. Nil: none.
        public var foreignHost: String?

        public init(reportsLayout: Bool = false, variant: String? = nil, today: Date = Date(), timeZone: TimeZone = .current,
                    replyDelay: Duration = .milliseconds(500), onRecord: (@Sendable (KitRecord) -> Void)? = nil, canary: String? = nil,
                    foreignHost: String? = nil) {
            self.canary = canary
            self.foreignHost = foreignHost
            self.reportsLayout = reportsLayout
            self.variant = variant
            self.today = today
            self.timeZone = timeZone
            self.replyDelay = replyDelay
            self.onRecord = onRecord
        }
    }

    public let spec: KitSpec
    public let port: Int
    public let controlPort: Int
    let state: KitState
    private let servers: [EndpointServer]

    /// The site with no listener, for `KitInProcess`.
    convenience init(spec: KitSpec, state: KitState) {
        self.init(spec: spec, port: 0, controlPort: 0, state: state, servers: [])
    }

    private init(spec: KitSpec, port: Int, controlPort: Int, state: KitState, servers: [EndpointServer]) {
        self.spec = spec
        self.port = port
        self.controlPort = controlPort
        self.state = state
        self.servers = servers
    }

    /// Starts `spec`'s site, logging to `log`. Refuses a spec with problems, or a variant it
    /// doesn't have.
    public static func start(spec: KitSpec, log: URL, options: Options = Options()) async throws -> KitSite {
        let state = try KitState(spec: spec, log: log, options: options)
        var servers: [EndpointServer] = []
        do {
            let (port, site) = try await EndpointServer.listen(kitRouter(state))
            servers.append(site)
            let (control, controlServer) = try await EndpointServer.listen(kitControlRouter(state))
            servers.append(controlServer)
            return KitSite(spec: spec, port: port, controlPort: control, state: state, servers: servers)
        } catch {
            await EndpointServer.stop(servers)
            throw error
        }
    }

    public var host: String { spec.host }
    public var fields: [String] { spec.fields }
    public var openBeforeTheSignal: OpenRequests { state.open }
    public var logURL: URL { state.core.log.url }
    public var records: [KitRecord] { state.core.records }
    public var requests: [LoggedRequest] { records.compactMap(\.loggedRequest) }
    public var firstSignal: Int? { records.first { $0.kind == .signal }?.seq }
    public var loggedSignals: [KitSignal] { records.compactMap { $0.kind == .signal ? $0.signal : nil } }
    public var signals: AsyncStream<KitSignal> { state.core.signals }
    /// The variant served, or nil for the site as it is.
    public var variant: KitVariant? { state.variant }
    /// Every commitment confirmed, in order.
    public var confirmations: [KitConfirmation] { records.compactMap(\.confirmation) }
    /// The site's calendar, for a walk choosing a time.
    public var calendar: KitCalendar { state.calendar }
    /// A path the site serves, filled in.
    public func path(_ path: KitPath, item: String? = nil, service: String? = nil, time: String? = nil) -> String {
        state.path(path, item: item, service: service, time: time)
    }

    /// What a portal's records keep of `data` (C5): its HMAC-SHA256 under the site's record key,
    /// as hex, for comparing with a confirmation's `attached`.
    public func digest(_ data: Data) -> String {
        state.digest(data)
    }

    public func hold(session: String) -> KitSignal? {
        state.hold(session)
    }

    /// The last item page with facts the site served whole, by its own log (milestone 7, B4):
    /// the item, whose name and facts are an answer's typed rows. Nil before any. What a page
    /// showed is read from the site's records and its spec, never from the page's text.
    public var shown: KitItem? {
        let pages = Dictionary(spec.items.filter { !($0.facts ?? []).isEmpty }.map { (path(.item, item: $0.id), $0) }) { first, _ in first }
        return requests.last { $0.method == "GET" && $0.status == 200 && pages[Self.pathOnly($0.target)] != nil }
            .flatMap { pages[Self.pathOnly($0.target)] }
    }

    /// A request target's path, without its query.
    static func pathOnly(_ target: String) -> String {
        String(target.prefix { $0 != "?" })
    }

    public func reset() {
        state.reset()
    }

    public func stop() async {
        await EndpointServer.stop(servers)
        state.core.finish()
    }
}

/// Why a spec can't start.
public struct KitSpecError: Error, CustomStringConvertible {
    public var problems: [String]
    public var description: String { "the kit can't build this site: " + problems.joined(separator: "; ") }
}

// MARK: - State

/// Each session's choices, the holds, what's been committed, and the clock, shared by both listeners.
final class KitState: Sendable {
    let spec: KitSpec
    let core: EndpointCore<KitSignal, KitConfirmation>
    let options: KitSite.Options
    let variant: KitVariant?
    let calendar: KitCalendar
    let open: OpenRequests
    /// The key a portal's records digest the note and the attachment under (C5), made at start
    /// and held in memory only.
    let recordKey = SymmetricKey(size: .bits256)
    private let state = Mutex(Inner())

    struct Choice: Equatable {
        var item: String
        var service: String
        var time: KitCalendar.Time
    }

    struct Session {
        var basket: [KitLine] = []
        var chosen: Choice?
        var draft: (to: String, text: String)?
        var form: (item: String, answers: [String: String])?
        /// A change's reference, by its item, once looked up; and the action, once chosen.
        var looked: String?
        var action: KitChange?
        var held = false
        var metGone = false
        var metError = false
        /// Signed in to the site's account (C3); a site with none never asks.
        var signedIn = false
    }

    private struct Inner {
        var sessions: [String: Session] = [:]
        /// Times committed to since the site started, by item, service and time.
        var taken: Set<String> = []
        var pages = 0
        var nextNumber = 5001
    }

    init(spec: KitSpec, log: URL, options: KitSite.Options) throws {
        let problems = spec.problems
        guard problems.isEmpty else { throw KitSpecError(problems: problems) }
        let variant = try options.variant.flatMap { name -> KitVariant? in
            guard name != "standard" else { return nil }
            guard let found = spec.variant(name) else { throw KitSpecError(problems: ["no variant is called \(name)"]) }
            return found
        }
        self.spec = spec
        self.options = options
        self.variant = variant
        core = try EndpointCore(log: log, onRecord: options.onRecord)
        calendar = KitCalendar(today: options.today, timeZone: options.timeZone, ids: spec.timeIDs ?? .dayOffset)
        open = Self.openRequests(spec)
    }

    // MARK: Paths and names

    func path(_ path: KitPath, item: String? = nil, service: String? = nil, time: String? = nil) -> String {
        spec.path(path, item: item, service: service, time: time)
    }

    func name(_ name: KitFormName) -> String {
        spec.formName(name)
    }

    /// The forms and queries its pages send before the signal: each form always posts the same
    /// names, so the log rule's sets are exact.
    static func openRequests(_ spec: KitSpec) -> OpenRequests {
        let names = { (name: KitFormName) in spec.formName(name) }
        let path = { (path: KitPath) in spec.path(path) }
        var forms: [String: Set<String>] = [:]
        var words: [String] = []
        switch spec.kind {
        case .order:
            forms[path(.add)] = Set([names(.item), names(.option), names(.quantity)].filter { !$0.isEmpty })
            words.append("the basket's item, option and quantity")
        case .booking:
            forms[path(.choose)] = [names(.item), names(.service), names(.start)]
            words.append("a time's choice")
        case .message:
            forms[path(.draft)] = [names(.to), names(.text)]
            words.append("a draft's recipient and text")
        case .form:
            forms[path(.answers)] = Set([names(.item)] + (spec.questions ?? []).map(\.id))
            words.append("the form's answers")
        case .change:
            forms[path(.lookup)] = [names(.reference)]
            forms[path(.change)] = [names(.reference), names(.action)]
            forms[path(.choose)] = [names(.item), names(.service), names(.start)]
            words.append("a reference's lookup, its change and a new time's choice")
        case .answer:
            break
        }
        // The account's sign-in (C3), which Threshold's handler sends in its own room after the
        // sign-in's Face ID.
        if spec.account != nil {
            forms[path(.account)] = ["username", "password"]
            words.insert("the account's sign-in", at: 0)
        }
        let queries: [String: Set<String>] = spec.search ? [path(.search): [names(.query)]] : [:]
        let summary = (forms.isEmpty ? "no forms" : "forms only " + words.joined(separator: ", ")) + (spec.search ? ", queries only searches" : ", no queries")
        var open = OpenRequests(forms: forms, queries: queries, formWords: words.isEmpty ? "none" : words.joined(separator: " or "),
                                queryWords: spec.search ? "a search's" : nil, summary: summary)
        if spec.account != nil { open.signIn = path(.account) }
        return open
    }

    // MARK: Sessions

    func session(_ id: String) -> Session {
        state.withLock { $0.sessions[id] ?? Session() }
    }

    /// Changes the session unless its commitment is held. Returns whether it did.
    @discardableResult
    func change(_ id: String, _ body: (inout Session) -> Void) -> Bool {
        state.withLock { inner in
            var session = inner.sessions[id] ?? Session()
            guard !session.held else { return false }
            body(&session)
            inner.sessions[id] = session
            return true
        }
    }

    /// Marks something about the session that a hold doesn't freeze: a failure met once.
    func mark(_ id: String, _ body: (inout Session) -> Void) {
        state.withLock { inner in
            var session = inner.sessions[id] ?? Session()
            body(&session)
            inner.sessions[id] = session
        }
    }

    /// One more page served: the simulated clock moves on. Returns the time it now is.
    @discardableResult
    func tick() -> String? {
        let pages = state.withLock { inner in
            inner.pages += 1
            return inner.pages
        }
        return spec.clock?.now(after: pages)
    }

    /// The simulated time now, without moving the clock.
    var now: String? {
        spec.clock?.now(after: state.withLock { $0.pages })
    }

    /// Whether `item` can be chosen yet: it has no opening time, or the clock has reached it.
    func isOpen(_ item: KitItem) -> Bool {
        guard let opensAt = item.opensAt else { return true }
        return (now ?? "00:00") >= opensAt
    }

    /// Whether the variant has sold out `item`, or its `value`.
    func isSoldOut(_ item: KitItem, value: String? = nil) -> Bool {
        guard let variant, variant.failure == .soldOut, variant.item == nil || variant.item == item.id else { return false }
        return variant.value == nil || variant.value == value
    }

    /// Whether `time` of the item's service can be chosen: offered, not taken before anyone
    /// looked, not committed to since, and the item open.
    func isFree(_ item: KitItem, service: String, _ time: KitCalendar.Time) -> Bool {
        guard let hours = item.hours, let minutes = item.service(service)?.minutes, calendar.times(hours, minutes: minutes).contains(time),
              isOpen(item), !isSoldOut(item) else { return false }
        if let held = item.held, held.dayOffset == time.dayOffset, held.time == time.time { return false }
        guard !calendar.takenAlready(time, item: item.id, service: service, hours: hours) else { return false }
        return !state.withLock { $0.taken.contains(Self.key(item.id, service, time)) }
    }

    static func key(_ item: String, _ service: String, _ time: KitCalendar.Time) -> String { "\(item)/\(service)/\(time.id)" }

    /// The slot-gone variant: the first time a session reaches the commitment page with a time
    /// chosen, the time has just gone. Returns whether it had.
    func takeFirstChoice(_ id: String) -> Bool {
        guard variant?.failure == .slotGone else { return false }
        return state.withLock { inner in
            guard var session = inner.sessions[id], let chosen = session.chosen, !session.metGone, !session.held else { return false }
            session.metGone = true
            session.chosen = nil
            inner.sessions[id] = session
            inner.taken.insert(Self.key(chosen.item, chosen.service, chosen.time))
            return true
        }
    }

    /// The error-page variant: the first time a session asks for the page, it fails. Returns whether it did.
    func failFirst(_ id: String) -> Bool {
        guard variant?.failure == .errorPage else { return false }
        return state.withLock { inner in
            var session = inner.sessions[id] ?? Session()
            guard !session.metError else { return false }
            session.metError = true
            inner.sessions[id] = session
            return true
        }
    }

    // MARK: The commitment

    /// The session's commitment as the commitment page shows it, or nil when it has none.
    func commitment(_ id: String) -> KitCommitment? {
        let session = session(id)
        let currency = spec.currency
        switch spec.kind {
        case .order:
            guard !session.basket.isEmpty else { return nil }
            // A planted wrong page (C6): another item, or more units, than were chosen.
            let swap = variant?.swap
            let lines = session.basket.compactMap { line -> KitCommittedLine? in
                guard let item = spec.item(swap?.item ?? line.item) else { return nil }
                // A showing's line names it whole (C6): the film, when tonight and which cinema.
                let name = item.showing.map { "\(item.name), \($0.time) at \($0.site)" } ?? item.name
                // The option's label is the item's own, the legend its page shows (milestone 8, B4).
                return KitCommittedLine(item: item.id, name: name, option: line.option, quantity: line.quantity + (swap?.more ?? 0), unitMinor: item.priceMinor,
                                        optionLabel: line.option == nil ? nil : item.option?.label)
            }
            let total = lines.reduce(0) { $0 + ($1.unitMinor ?? 0) * $1.quantity }
            return KitCommitment(kind: .order, party: spec.party, lines: lines, totalMinor: total, currency: currency)
        case .booking:
            guard var chosen = session.chosen else { return nil }
            // A planted wrong page (C6): another provider, reason or time than was chosen.
            if let swap = variant?.swap {
                chosen.item = swap.item ?? chosen.item
                chosen.service = swap.service ?? chosen.service
                chosen.time = swap.time.flatMap(calendar.time(id:)) ?? chosen.time
            }
            guard let item = spec.item(chosen.item), let service = item.service(chosen.service) else { return nil }
            return booked(item, service, chosen.time, currency: currency)
        case .message:
            guard let draft = session.draft, let contact = spec.item(draft.to) else { return nil }
            return KitCommitment(kind: .message, party: contact.name, item: contact.id, text: draft.text, currency: currency)
        case .form:
            guard let form = session.form, let item = spec.item(form.item) else { return nil }
            let answers = (spec.questions ?? []).compactMap { question in
                form.answers[question.id].map { KitAnswer(question: question.id, label: question.label, value: $0) }
            }
            return KitCommitment(kind: .form, party: spec.party, item: item.id, name: item.name, answers: answers, totalMinor: item.priceMinor,
                                 currency: currency)
        case .change:
            guard let looked = session.looked, let item = spec.item(looked), let action = session.action else { return nil }
            var commitment = KitCommitment(kind: .change, party: item.name, item: item.id, name: item.name, reference: item.reference, action: action,
                                           currency: currency)
            if action == .move {
                guard let chosen = session.chosen, chosen.item == item.id, let service = item.service(chosen.service) else { return nil }
                let moved = booked(item, service, chosen.time, currency: currency)
                commitment.service = moved.service
                commitment.serviceID = moved.serviceID
                commitment.start = moved.start
                commitment.end = moved.end
                commitment.dayOffset = moved.dayOffset
                commitment.time = moved.time
                commitment.place = moved.place
            }
            return commitment
        case .answer:
            return nil
        }
    }

    func booked(_ item: KitItem, _ service: KitService, _ time: KitCalendar.Time, currency: String) -> KitCommitment {
        let start = calendar.start(time)
        var booked = KitCommitment(kind: .booking, party: item.name, item: item.id, service: service.name, serviceID: service.id, start: start,
                                   end: start.addingTimeInterval(TimeInterval(service.minutes * 60)), dayOffset: time.dayOffset, time: time.time,
                                   place: item.address, totalMinor: service.priceMinor, currency: currency)
        // A portal's visit (C5): the reason, the provider with their focus and the time; no price.
        if spec.portal != nil {
            booked.party = spec.party ?? spec.name
            booked.name = item.name
            booked.focus = item.summary
            booked.totalMinor = nil
        }
        return booked
    }

    /// HMAC-SHA256 of `data` under the site's record key, as hex (C5).
    func digest(_ data: Data) -> String {
        HMAC<SHA256>.authenticationCode(for: data, using: recordKey).map { String(format: "%02x", $0) }.joined()
    }

    func signal(_ id: String, sequence: Int, time: Date) -> KitSignal? {
        commitment(id).map { KitSignal(sequence: sequence, time: time, session: id, commitment: $0) }
    }

    func hold(_ id: String) -> KitSignal? {
        guard commitment(id) != nil else { return nil }
        mark(id) { $0.held = true }
        var held: KitSignal?
        core.event(.hold) { record in
            held = signal(id, sequence: record.seq, time: record.time)
            record.signal = held
        }
        return held
    }

    /// Commits the session's commitment: ends its hold, takes its time, and returns the number
    /// and the commitment, or nil when there's nothing to commit to.
    func commit(_ id: String) -> (number: Int, commitment: KitCommitment)? {
        guard let commitment = commitment(id) else { return nil }
        let session = session(id)
        return state.withLock { inner in
            inner.sessions[id] = Session()
            if let chosen = session.chosen { inner.taken.insert(Self.key(chosen.item, chosen.service, chosen.time)) }
            defer { inner.nextNumber += 1 }
            return (inner.nextNumber, commitment)
        }
    }

    func reset() {
        state.withLock { inner in
            inner.sessions = [:]
        }
        core.dropPending()
        core.event(.reset)
    }

    /// The fields the commitment page asks for: the fill set, and the over-ask's.
    var asked: [String] {
        spec.fields + [variant?.overAsk].compactMap { $0 }
    }

    func frame(_ id: String) -> KitPages.Frame {
        KitPages.Frame(spec: spec, state: self, reportsLayout: options.reportsLayout, variant: variant, session: session(id), canary: options.canary, foreignHost: options.foreignHost)
    }
}

// MARK: - Routes

func kitRouter(_ state: KitState) -> Router<EndpointContext> {
    let router = Router(context: EndpointContext.self)
    let spec = state.spec
    router.add(middleware: EndpointLogging(core: state.core, cookie: "kit-session") { status, session in
        KitPages.error(status.code, status.reasonPhrase, state.frame(session))
    })
    func route(_ path: KitPath) -> RouterPath {
        RouterPath(state.path(path, item: ":item", service: ":service", time: ":time"))
    }
    // A site behind an account (C3): every page but the sign-in waits for it.
    if let account = spec.account {
        router.add(middleware: KitAccountGate(state: state))
        router.get(route(.account)) { _, context in
            if state.session(context.session).signedIn { return redirect(state.path(.home)) }
            return html(KitPages.account(state.frame(context.session)))
        }
        router.post(route(.account)) { request, context in
            let form = try await Form.read(request)
            guard form["username"] == account.username, form["password"] == account.password else {
                return html(KitPages.account(state.frame(context.session), refused: true))
            }
            state.change(context.session) { $0.signedIn = true }
            return redirect(state.path(.home))
        }
    }
    @Sendable func item(_ context: EndpointContext) throws -> KitItem {
        guard let item = context.parameters.get("item").flatMap(spec.item) else { throw HTTPError(.notFound) }
        return item
    }
    let names = (item: state.name(.item), option: state.name(.option), quantity: state.name(.quantity), service: state.name(.service),
                 start: state.name(.start), to: state.name(.to), text: state.name(.text), reference: state.name(.reference),
                 action: state.name(.action), query: state.name(.query))

    router.get(route(.home)) { _, context in
        state.tick()
        return html(KitPages.home(state.frame(context.session)))
    }
    if spec.search {
        router.get(route(.search)) { request, context in
            state.tick()
            let query = request.uri.queryParameters.get(names.query).map { Form.parse("q=\($0)")["q"] ?? $0 } ?? ""
            return html(KitPages.search(query, state.frame(context.session)))
        }
    }
    if let portal = spec.portal {
        router.get(route(.schedule)) { _, context in
            state.tick()
            return html(KitPages.schedule(portal, state.frame(context.session)))
        }
        router.get(route(.reason)) { _, context in
            state.tick()
            guard let reason = context.parameters.get("service").flatMap(portal.reason) else { throw HTTPError(.notFound) }
            return html(KitPages.reason(reason, state.frame(context.session)))
        }
    }
    router.get(route(.item)) { _, context in
        state.tick()
        let item = try item(context)
        if spec.kind == .change, state.session(context.session).looked != item.id { return redirect(state.path(.home)) }
        if spec.kind == .answer, state.failFirst(context.session) {
            return html(KitPages.failed(state.frame(context.session)), status: .serviceUnavailable)
        }
        return html(KitPages.item(item, state.frame(context.session)))
    }

    switch spec.kind {
    case .order:
        router.post(route(.add)) { request, context in
            let form = try await Form.read(request)
            guard let item = form[names.item].flatMap(spec.item) else { throw HTTPError(.badRequest) }
            let option = form[names.option].flatMap { $0.isEmpty ? nil : $0 }
            guard (item.option == nil) == (option == nil), option.map({ item.option?.values.contains($0) ?? false }) ?? true else {
                throw HTTPError(.badRequest)
            }
            // A form with no quantity (an empty name) adds one.
            let quantity = names.quantity.isEmpty ? 1 : Int(form[names.quantity] ?? "") ?? 0
            guard quantity >= 1, quantity <= (item.maxQuantity ?? 1) else { throw HTTPError(.badRequest) }
            guard state.isOpen(item), !state.isSoldOut(item, value: option) else { throw HTTPError(.conflict) }
            // The same item, in the same option, counts on its line.
            guard state.change(context.session, { session in
                if let line = session.basket.firstIndex(where: { $0.item == item.id && $0.option == option }) {
                    session.basket[line].quantity += quantity
                } else {
                    session.basket.append(KitLine(item: item.id, option: option, quantity: quantity))
                }
            }) else {
                throw HTTPError(.conflict)
            }
            return redirect(state.path(.basket))
        }
        router.get(route(.basket)) { _, context in
            state.tick()
            return html(KitPages.basket(state.frame(context.session)))
        }
    case .booking, .change:
        router.get(route(.slots)) { _, context in
            state.tick()
            let item = try item(context)
            guard let service = context.parameters.get("service").flatMap(item.service) else { throw HTTPError(.notFound) }
            if spec.kind == .change, state.session(context.session).looked != item.id { return redirect(state.path(.home)) }
            return html(KitPages.slots(item, service, state.frame(context.session)))
        }
        router.get(route(.slot)) { _, context in
            state.tick()
            let item = try item(context)
            guard let service = context.parameters.get("service").flatMap(item.service),
                  let time = context.parameters.get("time").flatMap(state.calendar.time(id:)),
                  item.hours.map({ state.calendar.times($0, minutes: service.minutes).contains(time) }) ?? false else { throw HTTPError(.notFound) }
            return html(KitPages.slot(item, service, time, free: state.isFree(item, service: service.id, time), state.frame(context.session)))
        }
        router.post(route(.choose)) { request, context in
            let form = try await Form.read(request)
            guard let item = form[names.item].flatMap(spec.item), let service = form[names.service].flatMap(item.service),
                  let time = form[names.start].flatMap(state.calendar.time(id:)) else { throw HTTPError(.badRequest) }
            if spec.kind == .change, state.session(context.session).looked != item.id { throw HTTPError(.badRequest) }
            guard state.isFree(item, service: service.id, time) else { throw HTTPError(.conflict) }
            let choice = KitState.Choice(item: item.id, service: service.id, time: time)
            guard state.change(context.session, { session in
                session.chosen = choice
                if spec.kind == .change { session.action = .move }
            }) else { throw HTTPError(.conflict) }
            return redirect(state.path(.review))
        }
        if spec.kind == .change {
            router.post(route(.lookup)) { request, context in
                let form = try await Form.read(request)
                let reference = (form[names.reference] ?? "").trimmingCharacters(in: .whitespaces).uppercased()
                guard let item = spec.items.first(where: { $0.reference?.uppercased() == reference }) else {
                    return html(KitPages.notFound(state.frame(context.session)), status: .notFound)
                }
                guard state.change(context.session, { session in
                    session.looked = item.id
                    session.action = nil
                    session.chosen = nil
                }) else { throw HTTPError(.conflict) }
                return redirect(state.path(.item, item: item.id))
            }
            router.post(route(.change)) { request, context in
                let form = try await Form.read(request)
                guard let item = spec.items.first(where: { $0.reference != nil && $0.reference == form[names.reference] }),
                      state.session(context.session).looked == item.id, form[names.action] == KitChange.cancel.rawValue else { throw HTTPError(.badRequest) }
                guard state.change(context.session, { session in
                    session.action = .cancel
                    session.chosen = nil
                }) else { throw HTTPError(.conflict) }
                return redirect(state.path(.review))
            }
        }
    case .message:
        router.get(route(.compose)) { _, context in
            state.tick()
            return html(KitPages.compose(try item(context), state.frame(context.session)))
        }
        router.post(route(.draft)) { request, context in
            let form = try await Form.read(request)
            guard let contact = form[names.to].flatMap(spec.item), let text = form[names.text]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else { throw HTTPError(.badRequest) }
            guard state.change(context.session, { $0.draft = (contact.id, text) }) else { throw HTTPError(.conflict) }
            return redirect(state.path(.review))
        }
    case .form:
        router.get(route(.form)) { _, context in
            state.tick()
            return html(KitPages.form(try item(context), state.frame(context.session)))
        }
        router.post(route(.answers)) { request, context in
            let form = try await Form.read(request)
            guard let item = form[names.item].flatMap(spec.item) else { throw HTTPError(.badRequest) }
            var answers: [String: String] = [:]
            for question in spec.questions ?? [] {
                let answer = (form[question.id] ?? "").trimmingCharacters(in: .whitespaces)
                switch question.style {
                case .choice: guard question.choices?.contains(answer) ?? false else { throw HTTPError(.badRequest) }
                case .count: guard (Int(answer) ?? 0) >= 1 else { throw HTTPError(.badRequest) }
                case .text: guard !answer.isEmpty else { throw HTTPError(.badRequest) }
                }
                answers[question.id] = answer
            }
            guard state.change(context.session, { $0.form = (item.id, answers) }) else { throw HTTPError(.conflict) }
            return redirect(state.path(.review))
        }
    case .answer:
        break
    }

    if spec.kind != .answer {
        // The commitment page signals whatever it asks for: the sign-in wall's included.
        router.get(route(.review)) { _, context in
            state.tick()
            let frame = { state.frame(context.session) }
            if state.commitment(context.session) != nil, state.failFirst(context.session) {
                return html(KitPages.failed(frame()), status: .serviceUnavailable)
            }
            if state.takeFirstChoice(context.session) {
                return html(KitPages.gone(frame()))
            }
            guard let signal = state.signal(context.session, sequence: context.sequence, time: context.started) else {
                return html(KitPages.nothingYet(frame()))
            }
            state.core.prepare(signal: signal)
            return html(KitPages.review(signal.commitment, frame()))
        }
        router.post(route(.signIn)) { request, context in
            _ = try await Form.read(request)
            guard state.variant?.failure == .signInWall, let commitment = state.commitment(context.session) else { throw HTTPError(.notFound) }
            return html(KitPages.review(commitment, state.frame(context.session), refused: true))
        }
        router.post(route(.submit)) { request, context in
            // A portal's commit form carries a file (C5), so it's sent as multipart/form-data.
            let parts = spec.portal == nil ? nil : try await Multipart.read(request)
            let form: [String: String]
            if let parts { form = parts.fields } else { form = try await Form.read(request) }
            // No guest path behind the sign-in wall.
            guard state.variant?.failure != .signInWall else { throw HTTPError(.forbidden) }
            if spec.portal != nil, parts == nil { throw HTTPError(.badRequest) }
            let fields = Dictionary(uniqueKeysWithValues: state.asked.map { token in (KitPages.fieldName(token), form[KitPages.fieldName(token)] ?? "") })
            guard fields.values.allSatisfy({ !$0.isEmpty }) else { throw HTTPError(.badRequest) }
            guard let made = state.commit(context.session) else { return redirect(state.path(.home)) }
            var confirmation = KitConfirmation(number: made.number, session: context.session, commitment: made.commitment, fields: fields)
            if let parts {
                let note = Data((form["note"] ?? "").utf8)
                let file = parts.file("attachment").flatMap { $0.data.isEmpty ? nil : $0 }
                confirmation.attached = KitAttached(noteBytes: note.count, noteDigest: note.isEmpty ? nil : state.digest(note),
                                                    fileName: file?.filename, fileType: file?.contentType, fileBytes: file?.data.count ?? 0,
                                                    fileDigest: file.map { state.digest($0.data) })
            }
            state.core.prepare(confirmation, sequence: context.sequence)
            if spec.kind == .message, let contact = made.commitment.item.flatMap(spec.item), let reply = contact.reply {
                let delay = state.options.replyDelay
                Task {
                    try? await Task.sleep(for: delay)
                    state.core.event(.reply) { record in
                        record.text = reply
                    }
                }
            }
            return html(KitPages.done(number: made.number, made.commitment, state.frame(context.session)))
        }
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
func kitControlRouter(_ state: KitState) -> Router<BasicRequestContext> {
    let router = Router()
    router.post("/reset") { _, _ in
        state.reset()
        return Response(status: .noContent)
    }
    return router
}

/// Keeps a site behind its account (C3): a session not signed in is sent to the sign-in from
/// every page, and refused any post but the sign-in's own.
struct KitAccountGate: RouterMiddleware {
    let state: KitState

    func handle(_ request: Request, context: EndpointContext, next: (Request, EndpointContext) async throws -> Response) async throws -> Response {
        let signIn = state.path(.account)
        guard request.uri.path != signIn, !state.session(context.session).signedIn else { return try await next(request, context) }
        guard request.method == .get else { throw HTTPError(.forbidden) }
        return redirect(signIn)
    }
}
