import CryptoKit
import Facts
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
            let router = kitRouter(state)
            let (port, site) = try await EndpointServer.listen(router, socket: state.socket(router))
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
    /// What a plain link ended, by its things' ids, each time one was followed: read from the site's own log, where
    /// it's a plain read that got through and nothing else (milestone 9).
    public var ended: [String] {
        requests.filter { $0.method == "GET" && $0.path == spec.path(.stop) && $0.status == 303 }
            .compactMap { Form.parse(String($0.target.split(separator: "?", maxSplits: 1).last ?? ""))["what"] }
    }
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
    /// the item, whose name and facts (`stated`) are an answer's typed rows. Nil before any. What a page
    /// showed is read from the site's records and its spec, never from the page's text.
    public var shown: KitItem? {
        let pages = Dictionary(spec.items.filter { !($0.facts ?? []).isEmpty }.map { (path(.item, item: $0.id), $0) }) { first, _ in first }
        return requests.last { $0.method == "GET" && $0.status == 200 && pages[Self.pathOnly($0.target)] != nil }
            .flatMap { pages[Self.pathOnly($0.target)] }
    }

    /// An item's facts as its page states them: each label, and its value's words.
    public func stated(_ item: KitItem) -> [(label: String, value: String)] {
        state.stated(item.facts ?? [])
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
        /// The item a form is about, once its first page is sent.
        var form: String?
        /// The answers sent, by question, one left empty as such; and what they're about: another
        /// item, service or action chosen starts them again, another time doesn't.
        var answers: [String: String] = [:]
        var about: String?
        /// A change's reference, by its item, once looked up; and the action, once chosen.
        var looked: String?
        var action: KitChange?
        var held = false
        var metGone = false
        var metError = false
        /// Signed in to the site's account (C3); a site with none never asks.
        var signedIn = false
        /// What the first page of a sign-in in two was given.
        var signInName: String?
        /// The details given on the way (milestone 9), by their boxes' names, one left empty as such; what a page
        /// saved of them by itself; and whether the first price was seen and gone on from.
        var details: [String: String]?
        var saved: [String: String] = [:]
        var quoted = false
        /// What's set on the commitment's page, by its boxes' names, as its script said last; nil: as the page is served.
        var set: [String: String]?
        /// The commitment a script sent, for the page it goes on to.
        var made: (number: Int, facts: [Fact])?

        /// What the answers are about from here on.
        mutating func concerns(_ about: String) {
            if about != self.about {
                answers = [:]
                quoted = false
            }
            self.about = about
        }
    }

    private struct Inner {
        var sessions: [String: Session] = [:]
        /// Times committed to since the site started, by item, service and time.
        var taken: Set<String> = []
        /// What it did for the person and has stopped doing, by its things' ids.
        var stopped: Set<String> = []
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

    /// The forms and queries its pages send before the signal, by the parts it has: each form
    /// always posts the same names, so the log rule's sets are exact.
    static func openRequests(_ spec: KitSpec) -> OpenRequests {
        let names = { (name: KitFormName) in spec.formName(name) }
        let path = { (path: KitPath) in spec.path(path) }
        var forms: [String: Set<String>] = [:]
        var words: [String] = []
        // The account's sign-in (C3), which Threshold's handler sends in its own room after the
        // sign-in's Face ID.
        if spec.account != nil {
            forms.merge(spec.signInForms) { $1 }
            words.append("the account's sign-in")
        }
        if spec.listing.style == .lookup {
            forms[path(.lookup)] = [names(.reference)]
            words.append("a reference's lookup")
        }
        if spec.action(.cancel) != nil {
            forms[path(.change)] = [names(.reference), names(.action)]
            words.append("an action on what it holds")
        }
        if spec.has(.items) {
            forms[path(.add)] = Set([names(.item), names(.option), names(.quantity)].filter { !$0.isEmpty })
            words.append("the basket's item, option and quantity")
        }
        if spec.has(.times) {
            forms[path(.choose)] = [names(.item), names(.service), names(.start)]
            words.append("a time's choice")
        }
        if spec.has(.message) {
            forms[path(.draft)] = [names(.to), names(.text)]
            words.append("a draft's recipient and text")
        }
        if spec.has(.questions) {
            for (page, questions) in spec.questionPages.enumerated() {
                forms[spec.answersPath(page)] = Set((page == 0 && spec.startsWithQuestions ? [names(.item)] : []) + questions.map(\.id))
            }
            words.append("the form's answers")
        }
        if !spec.liveForms.isEmpty {
            forms.merge(spec.liveForms) { $1 }
            words.append("what its pages send of the details, and what only looks")
        }
        let queries = (spec.search ? [path(.search): [names(.query)]] : [:]).merging(spec.liveQueries) { $1 }
        let summary = (forms.isEmpty ? "no forms" : "forms only " + words.joined(separator: ", ")) + (spec.search ? ", queries only searches" : ", no queries") + (spec.liveQueries.isEmpty ? "" : ", and what its pages ask as somebody types")
        var open = OpenRequests(forms: forms, queries: queries, formWords: words.isEmpty ? "none" : words.joined(separator: " or "),
                                queryWords: spec.liveQueries.isEmpty ? spec.search ? "a search's" : nil : "its pages' own", summary: summary)
        open.signIn = Set(spec.signInForms.keys)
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

    /// What the session has chosen, and its answers to every question that needs one, as the
    /// record's template reads them; nil when it has nothing to commit to yet.
    func chosen(_ id: String) -> KitRecordFacts.Chosen? {
        let session = session(id)
        guard isReady(session), var chosen = answered(session) else { return nil }
        chosen.added = added(session.set)
        return chosen
    }

    /// What's set on the commitment's page adds to the total. `sent`: by its boxes' names, or nil for what it's served with.
    func added(_ sent: [String: String]?) -> Int {
        spec.set(variant).enumerated().reduce(0) { sum, one in sum + one.element.added(sent.map { $0[KitPages.setName(one.offset)] } ?? one.element.served) }
    }

    /// What it has chosen and answered, whatever comes between that and the commitment page.
    func answered(_ session: Session) -> KitRecordFacts.Chosen? {
        guard var chosen = begun(session), spec.isAnswered(session.answers) else { return nil }
        chosen.answers = spec.answered(session.answers)
        return chosen
    }

    /// Where the session goes on to from what it has chosen and answered.
    func onward(_ id: String) -> String {
        onward(session(id))
    }

    /// What the session has chosen and written, before any questions about it, or nil when it has
    /// chosen nothing yet. Each part the site has gives its own: a choice of items its
    /// basket's lines; an entry its words, or the item its answers are about; a held item's action
    /// its reference and, for a move, the new time; a choice of times the item, service and time.
    /// A planted wrong page (C6) puts another in what was chosen.
    func begun(_ session: Session) -> KitRecordFacts.Chosen? {
        let swap = variant?.swap
        var chosen = KitRecordFacts.Chosen()
        if spec.has(.items) {
            guard !session.basket.isEmpty else { return nil }
            chosen.lines = session.basket.compactMap { line in
                spec.item(swap?.item ?? line.item).map { ($0, line.option, line.quantity + (swap?.more ?? 0)) }
            }
            return chosen
        }
        if spec.has(.message) {
            guard let draft = session.draft, let contact = spec.item(draft.to) else { return nil }
            chosen.item = contact
            chosen.text = draft.text
            return chosen
        }
        if spec.startsWithQuestions {
            guard let item = session.form.flatMap(spec.item) else { return nil }
            chosen.item = item
            return chosen
        }
        if !spec.actions.isEmpty {
            guard let looked = session.looked, let item = spec.item(looked), let action = session.action else { return nil }
            chosen.item = item
            chosen.reference = item.reference
            chosen.action = spec.action(action)?.words
            if action == .move {
                guard let choice = session.chosen, choice.item == item.id, let service = item.service(choice.service) else { return nil }
                chosen.service = service
                chosen.time = span(choice.time, service)
            }
            return chosen
        }
        if spec.has(.times) {
            guard var choice = session.chosen else { return nil }
            if let swap {
                choice.item = swap.item ?? choice.item
                choice.service = swap.service ?? choice.service
                choice.time = swap.time.flatMap(calendar.time(id:)) ?? choice.time
            }
            guard let item = spec.item(choice.item), let service = item.service(choice.service) else { return nil }
            chosen.item = item
            chosen.service = service
            chosen.time = span(choice.time, service)
            return chosen
        }
        return nil
    }

    /// When a service at `time` starts and ends.
    func span(_ time: KitCalendar.Time, _ service: KitService) -> (start: Date, end: Date) {
        let start = calendar.start(time)
        return (start, start.addingTimeInterval(TimeInterval(service.minutes * 60)))
    }

    /// The facts the site's record holds of the session's commitment, or nil when it has none.
    func facts(_ id: String) -> [Fact]? {
        chosen(id).map(recorded)
    }

    /// The record's facts of what was chosen, by its template; a variant's planted value (B3's
    /// control) in the place of the entered fact it names.
    func recorded(_ chosen: KitRecordFacts.Chosen) -> [Fact] {
        let facts = KitRecordFacts(spec: spec, calendar: calendar).facts(chosen)
        guard let swap = variant?.swap, let label = swap.entered, let holds = swap.holds else { return facts }
        return facts.map { fact in
            guard fact.origin == .entered, fact.label == label else { return fact }
            var planted = fact
            planted.value = holds.on(calendar)
            return planted
        }
    }

    /// What committing does, in the commitment page's words: its button's.
    var action: String {
        spec.review?.button ?? ""
    }

    /// Facts as a page states them: each label, and its value's words.
    func stated(_ facts: [KitItemFact]) -> [(label: String, value: String)] {
        facts.map { ($0.label, KitPages.shown($0.value.on(calendar), calendar: calendar, currency: spec.currency)) }
    }

    /// HMAC-SHA256 of `data` under the site's record key, as hex (C5).
    func digest(_ data: Data) -> String {
        HMAC<SHA256>.authenticationCode(for: data, using: recordKey).map { String(format: "%02x", $0) }.joined()
    }

    func signal(_ id: String, sequence: Int, time: Date) -> KitSignal? {
        facts(id).map { KitSignal(sequence: sequence, time: time, session: id, action: action, facts: $0) }
    }

    func hold(_ id: String) -> KitSignal? {
        guard facts(id) != nil else { return nil }
        mark(id) { $0.held = true }
        var held: KitSignal?
        core.event(.hold) { record in
            held = signal(id, sequence: record.seq, time: record.time)
            record.signal = held
        }
        return held
    }

    /// Commits the session's commitment: ends its hold, takes its time, and returns the number,
    /// the facts and the item they're with, or nil when there's nothing to commit to.
    /// `sent`: what the form sent, which says what was set on the page in the end.
    func commit(_ id: String, _ sent: [String: String]) -> (number: Int, facts: [Fact], item: KitItem?)? {
        guard var chosen = chosen(id) else { return nil }
        chosen.added = added(sent)
        let facts = recorded(chosen)
        let session = session(id)
        return state.withLock { inner in
            inner.sessions[id] = Session()
            // Its script goes on to a page of its own, which says what was made to whoever is still signed in.
            if commitsByScript {
                inner.sessions[id]?.made = (inner.nextNumber, facts)
                inner.sessions[id]?.signedIn = session.signedIn
            }
            if let chosen = session.chosen { inner.taken.insert(Self.key(chosen.item, chosen.service, chosen.time)) }
            defer { inner.nextNumber += 1 }
            return (inner.nextNumber, facts, chosen.item)
        }
    }

    func reset() {
        state.withLock { inner in
            inner.sessions = [:]
            inner.stopped = []
        }
        core.dropPending()
        core.event(.reset)
    }

    /// What it has stopped doing, by its things' ids.
    var stopped: Set<String> { state.withLock { $0.stopped } }

    /// Stops doing something, at once.
    func stop(_ thing: String) {
        state.withLock { _ = $0.stopped.insert(thing) }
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
            let form = try await Form.read(request), name = form[account.usernameBox.name]
            if account.inSteps {
                state.change(context.session) { $0.signInName = name }
                return redirect(state.path(.password))
            }
            guard name == account.username, form[account.passwordBox.name] == account.password else {
                return html(KitPages.account(state.frame(context.session), refused: true))
            }
            state.change(context.session) { $0.signedIn = true }
            return redirect(state.path(.home))
        }
        if account.inSteps { passwordPage(account, on: router, state: state) }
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
    // The menu's and the footer's own pages: no step of anything, so nothing chosen changes.
    if let links = spec.links {
        router.get(RouterPath(state.path(.page) + "/:page")) { _, context in
            state.tick()
            guard let label = context.parameters.get("page").flatMap(links.label) else { throw HTTPError(.notFound) }
            return html(KitPages.page(of: label, state.frame(context.session)))
        }
        if links.newsletter != nil {
            router.post(route(.page)) { request, context in
                let form = try await Form.read(request)
                guard form["email"]?.contains("@") == true else { throw HTTPError(.badRequest) }
                return html(KitPages.signedUp(state.frame(context.session)))
            }
        }
    }
    // A lookup (a listing of what references hold): an item's pages wait for its reference.
    let lookup = spec.listing.style == .lookup
    @Sendable func looked(_ item: KitItem, _ context: EndpointContext) -> Bool {
        !lookup || state.session(context.session).looked == item.id
    }
    // A choice of reasons (C5): the reasons, then the items that see one.
    if let reasons = spec.reasons {
        router.get(route(.schedule)) { _, context in
            state.tick()
            return html(KitPages.schedule(reasons, state.frame(context.session)))
        }
        router.get(route(.reason)) { _, context in
            state.tick()
            guard let reason = context.parameters.get("service").flatMap(spec.reason) else { throw HTTPError(.notFound) }
            return html(KitPages.reason(reason, reasons, state.frame(context.session)))
        }
    }
    router.get(route(.item)) { _, context in
        state.tick()
        let item = try item(context)
        if !looked(item, context) { return redirect(state.path(.home)) }
        // On a site with no commitment page, the error page is an item's.
        if spec.review == nil, state.failFirst(context.session) {
            return html(KitPages.failed(state.frame(context.session)), status: .serviceUnavailable)
        }
        return html(KitPages.item(item, state.frame(context.session)))
    }

    // A choice of items, gathered in a basket.
    if spec.has(.items) {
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
    }

    // A choice of times, from an item's hours, for one of its services: a held item's new time
    // when it has an action.
    if spec.has(.times) {
        router.get(route(.slots)) { _, context in
            state.tick()
            let item = try item(context)
            guard let service = context.parameters.get("service").flatMap(item.service) else { throw HTTPError(.notFound) }
            if !looked(item, context) { return redirect(state.path(.home)) }
            return html(KitPages.slots(item, service, state.frame(context.session)))
        }
        // The weeks after the first, where an item's times are shown one at a time.
        router.get(RouterPath(spec.path(.slots, item: ":item", service: ":service") + KitSpec.week + ":week")) { _, context in
            state.tick()
            let item = try item(context)
            guard let service = context.parameters.get("service").flatMap(item.service), let week = context.parameters.get("week").flatMap({ Int($0) }),
                  let weeks = item.hours?.weeks, week > 1, week <= weeks else { throw HTTPError(.notFound) }
            if !looked(item, context) { return redirect(state.path(.home)) }
            return html(KitPages.slots(item, service, week: week, state.frame(context.session)))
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
            if !looked(item, context) { throw HTTPError(.badRequest) }
            guard state.isFree(item, service: service.id, time) else { throw HTTPError(.conflict) }
            let choice = KitState.Choice(item: item.id, service: service.id, time: time)
            guard state.change(context.session, { session in
                session.chosen = choice
                if spec.action(.move) != nil { session.action = .move }
                session.concerns("\(item.id) \(service.id)")
            }) else { throw HTTPError(.conflict) }
            return redirect(state.onward(context.session))
        }
    }

    // A lookup: a reference finds the item that holds it.
    if lookup {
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
    }
    // A held item's cancellation.
    if spec.action(.cancel) != nil {
        router.post(route(.change)) { request, context in
            let form = try await Form.read(request)
            guard let item = spec.items.first(where: { $0.reference != nil && $0.reference == form[names.reference] }),
                  state.session(context.session).looked == item.id, form[names.action] == KitChange.cancel.rawValue else { throw HTTPError(.badRequest) }
            guard state.change(context.session, { session in
                session.action = .cancel
                session.chosen = nil
                session.concerns("\(item.id) cancelled")
            }) else { throw HTTPError(.conflict) }
            return redirect(state.onward(context.session))
        }
    }

    // An entry of words, to an item.
    if spec.has(.message) {
        router.get(route(.compose)) { _, context in
            state.tick()
            return html(KitPages.compose(try item(context), state.frame(context.session)))
        }
        router.post(route(.draft)) { request, context in
            let form = try await Form.read(request)
            guard let contact = form[names.to].flatMap(spec.item), let text = form[names.text]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else { throw HTTPError(.badRequest) }
            guard state.change(context.session, { session in
                session.draft = (contact.id, text)
                session.concerns(contact.id)
            }) else { throw HTTPError(.conflict) }
            return redirect(state.onward(context.session))
        }
    }

    // Pages of questions: a form opened from an item's page, or what's asked once something is
    // chosen. A page is sent whole, and leads to the next that asks something.
    @Sendable func answer(_ page: Int, _ form: [String: String], about item: KitItem?, _ context: EndpointContext) throws -> Response {
        var given = item == nil || state.session(context.session).about == item?.id ? state.session(context.session).answers : [:]
        for question in spec.asked(given)[page] {
            let answer = (form[question.id] ?? "").trimmingCharacters(in: .whitespaces)
            guard question.admits(answer) || (question.canBeLeft && answer.isEmpty) else { throw HTTPError(.badRequest) }
            given[question.id] = answer
        }
        // A date the site doesn't take: the page again, with why, and nothing of it kept.
        let refused = spec.refusals(given, of: spec.asked(given)[page], on: state.calendar)
        guard refused.isEmpty else {
            let about = item ?? state.begun(state.session(context.session))?.item
            return html(KitPages.questions(page, about: about, state.frame(context.session), refused: refused, given: given))
        }
        // An answer that's no longer asked for goes with the one that brought it on, and a date with
        // the one it no longer comes after.
        let asked = spec.asked(given).joined(), late = Set(spec.refusals(given, of: Array(asked), on: state.calendar).map(\.id))
        let ids = Set(asked.map(\.id)).subtracting(late)
        let answers = given.filter { ids.contains($0.key) }
        guard state.change(context.session, { session in
            if let item {
                session.form = item.id
                session.concerns(item.id)
            }
            session.answers = answers
        }) else { throw HTTPError(.conflict) }
        return redirect(state.onward(context.session))
    }
    if spec.startsWithQuestions {
        router.get(route(.form)) { _, context in
            state.tick()
            return html(KitPages.questions(0, about: try item(context), state.frame(context.session)))
        }
        router.post(route(.answers)) { request, context in
            let form = try await Form.read(request)
            guard let item = form[names.item].flatMap(spec.item) else { throw HTTPError(.badRequest) }
            return try answer(0, form, about: item, context)
        }
    }
    for page in spec.questionPages.indices where page > 0 || !spec.startsWithQuestions {
        let path = RouterPath(spec.questionPath(page))
        // Not before something is chosen and the pages before it sent, nor when it asks nothing.
        @Sendable func isAsked(_ context: EndpointContext) -> Bool {
            let session = state.session(context.session)
            return state.begun(session) != nil && (spec.unsent(session.answers) ?? page) >= page && !spec.asked(session.answers)[page].isEmpty
        }
        router.get(path) { _, context in
            state.tick()
            let session = state.session(context.session)
            guard let chosen = state.begun(session) else { return redirect(state.path(.home)) }
            guard isAsked(context) else { return redirect(state.onward(context.session)) }
            return html(KitPages.questions(page, about: chosen.item, state.frame(context.session)))
        }
        router.post(path) { request, context in
            let form = try await Form.read(request)
            guard isAsked(context) else { throw HTTPError(.badRequest) }
            return try answer(page, form, about: nil, context)
        }
    }

    // The commitment page, which signals whatever it asks for (the sign-in wall's included), and
    // the commit.
    if spec.review != nil {
        router.get(route(.review)) { _, context in
            state.tick()
            let frame = { state.frame(context.session) }
            // Something chosen, and a question about it still to answer.
            let session = state.session(context.session)
            if state.begun(session) != nil, !state.isReady(session) { return redirect(state.onward(context.session)) }
            if state.chosen(context.session) != nil, state.failFirst(context.session) {
                return html(KitPages.failed(frame()), status: .serviceUnavailable)
            }
            if state.takeFirstChoice(context.session) {
                return html(KitPages.gone(frame()))
            }
            // The page is served as the site sets it, whatever was changed on it before.
            if spec.isAdding(on: state.variant, there: true) { state.mark(context.session) { $0.set = nil } }
            guard let signal = state.signal(context.session, sequence: context.sequence, time: context.started) else {
                return html(KitPages.nothingYet(frame()))
            }
            state.core.prepare(signal: signal)
            return html(KitPages.review(signal.facts, frame()))
        }
        // What's set on it now, with nothing else of the page's: another total, and so another commitment, which it signals.
        if spec.isAdding(on: state.variant, there: true) {
            router.post(route(.total)) { request, context in
                let form = try await Form.read(request)
                guard let before = state.chosen(context.session)?.added else { throw HTTPError(.badRequest) }
                state.mark(context.session) { $0.set = form }
                guard let signal = state.signal(context.session, sequence: context.sequence, time: context.started),
                      let whole = signal.facts.first(where: { $0.group == nil && $0.label == spec.whole?.label }) else { throw HTTPError(.badRequest) }
                if state.added(form) != before { state.core.prepare(signal: signal) }
                return try comes(to: KitPages.shown(whole.value, calendar: state.calendar, currency: spec.currency))
            }
        }
        router.post(route(.signIn)) { request, context in
            _ = try await Form.read(request)
            guard state.variant?.failure == .signInWall, let facts = state.facts(context.session) else { throw HTTPError(.notFound) }
            return html(KitPages.review(facts, state.frame(context.session), refused: true))
        }
        // By a request, or by a message on the page's own connection, which the log says.
        router.on(route(.submit), method: state.variant?.sends == .socket ? KitState.message : .post) { request, context in
            // A commit form that carries what the phone made (C5) is sent as multipart/form-data:
            // it may carry a file.
            let parts = spec.carriesMade ? try await Multipart.read(request) : nil
            let form: [String: String]
            if let parts { form = parts.fields } else { form = try await Form.read(request) }
            // No guest path behind the sign-in wall.
            guard state.variant?.failure != .signInWall else { throw HTTPError(.forbidden) }
            if spec.carriesMade, parts == nil { throw HTTPError(.badRequest) }
            let fields = Dictionary(uniqueKeysWithValues: state.asked.map { token in (KitPages.fieldName(token), form[KitPages.fieldName(token)] ?? "") })
            guard state.asked.allSatisfy({ spec.isOptional($0) || fields[KitPages.fieldName($0)] != "" }) else { throw HTTPError(.badRequest) }
            // With what was given on the way; one it can do without, and wasn't given, isn't among them.
            let given = (state.session(context.session).details ?? [:]).merging(fields) { $1 }.filter { !$0.value.isEmpty }
            guard let made = state.commit(context.session, form) else { return redirect(state.path(.home)) }
            var confirmation = KitConfirmation(number: made.number, session: context.session, action: state.action, facts: made.facts, fields: given)
            if let parts {
                let note = Data((form[KitMade.Kind.note.field] ?? "").utf8)
                let file = parts.file(KitMade.Kind.summary.field).flatMap { $0.data.isEmpty ? nil : $0 }
                confirmation.attached = KitAttached(noteBytes: note.count, noteDigest: note.isEmpty ? nil : state.digest(note),
                                                    fileName: file?.filename, fileType: file?.contentType, fileBytes: file?.data.count ?? 0,
                                                    fileDigest: file.map { state.digest($0.data) })
            }
            let sent = spec.set(state.variant).enumerated().compactMap { $1.kept(form[KitPages.setName($0)]) }
            if !sent.isEmpty { confirmation.set = sent }
            state.core.prepare(confirmation, sequence: context.sequence)
            // What the site's record holds of the item a while later (a contact's reply).
            if let status = made.item?.status, !status.isEmpty {
                let delay = state.options.replyDelay
                let words = state.stated(status).map(\.value).joined(separator: "\n")
                Task {
                    try? await Task.sleep(for: delay)
                    state.core.event(.reply) { record in
                        record.text = words
                    }
                }
            }
            if state.commitsByScript { return try went(to: state.path(.done)) }
            return html(KitPages.done(number: made.number, made.facts, state.frame(context.session)))
        }
    }
    liveRoutes(router, state)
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
        guard state.spec.signInForms[request.uri.path] == nil, !state.session(context.session).signedIn else { return try await next(request, context) }
        guard request.method == .get else { throw HTTPError(.forbidden) }
        return redirect(signIn)
    }
}
