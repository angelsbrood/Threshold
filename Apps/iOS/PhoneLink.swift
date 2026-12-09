import Fields
import Foundation
import Household
import LocalAuthentication
import Link
import Network
import Observation
import os
@preconcurrency import Security
import UIKit

/// The phone's link to its Mac: pairing (work item 4) and, while the app is open, the
/// standing connection (item 3's `LinkConnection`), with the identity the Mac granted. Each
/// session is served by the phone's desk (item 5), and the Mac's asks are answered here with
/// the vault's values and the release key's signature (item 6). Tasks go out here, typed or
/// from the App Intent, and their cards come back (item 7). The Mac's asks for the context
/// are granted here with no prompt, and its draw questions go to the person (milestone 5,
/// item 2).
@MainActor
@Observable
final class PhoneLink {
    /// The app's one link: the views', the push delegate's and the App Intent's.
    static let shared = PhoneLink()

    enum Status: Equatable {
        case unpaired
        case connecting
        case linked
        /// Paired, but the connection keeps failing; `reason` is the last failure.
        case unreachable(String)
    }

    enum Pairing: Equatable {
        case idle
        case pairing
        case paired
        case failed(String)
    }

    private(set) var status: Status = .unpaired
    private(set) var pairing: Pairing = .idle
    private(set) var mac: PairedMac?
    /// Debug builds' checks after the last pairing, one line each (`PairingChecks`).
    private(set) var checks: [String] = []
    /// The Mac's open asks, soonest to expire first. The release sheet shows the first.
    private(set) var asks: [LinkWire.AuthorizationAsk] = [] {
        didSet {
            guard review?.id != asks.first?.request else { return }
            review?.finish()
            review = asks.first.map { ReleaseReview(ask: $0, link: self) }
        }
    }
    /// The first ask's review, which the release sheet shows.
    private(set) var review: ReleaseReview?
    /// The Mac's open draw questions, soonest to expire first. The question sheet shows the
    /// first while no ask is open.
    private(set) var questions: [LinkWire.DrawQuestion] = []

    /// What the sheet shows: an ask's review first, else a question.
    var prompt: Prompt? {
        review.map(Prompt.release) ?? questions.first.map(Prompt.question)
    }

    enum Prompt: Identifiable {
        case release(ReleaseReview)
        case question(LinkWire.DrawQuestion)

        var id: UUID {
            switch self {
            case .release(let review): review.id
            case .question(let question): question.request
            }
        }
    }
    /// The tasks, newest first: each one sent from here, and each card the Mac sent. An ask's
    /// sheet takes its task's text from them.
    private(set) var tasks: [TaskEntry] = []
    /// Each ask the Mac closed before it was answered here, and why.
    private(set) var withdrawn: [UUID: LinkWire.WithdrawnBecause] = [:]
    /// The last release the Mac cleared, with how long it held the values.
    private(set) var cleared: LinkWire.ReleaseCleared?
    /// The default profile's fields, which `Hello` names. No value is read to list them.
    private(set) var vaultFields: [AutofillField] = []
    /// The APNs device token, which `Hello` carries so the Mac can push an ask. A new one
    /// starts the connection again, so the Mac has it.
    var pushToken: Data? {
        didSet {
            guard pushToken != oldValue, connection != nil else { return }
            connect()
        }
    }

    @ObservationIgnored private let keychain = PhoneKeychain()
    /// The vault's compartments (milestone 5, item 1): the editor's, and the checks' digest.
    @ObservationIgnored let vault: PhoneVault
    @ObservationIgnored private let store: CardStore
    @ObservationIgnored private let desk: PhoneDesk
    @ObservationIgnored private var connection: LinkConnection?
    @ObservationIgnored private var watching: Task<Void, Never>?
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private let log = Logger(subsystem: "moon.Threshold", category: "link")

    var isPaired: Bool { mac != nil }

    #if DEBUG && targetEnvironment(simulator)
    /// The UI tests' stand-in for the Mac, when the app was launched with one.
    @ObservationIgnored private let fixture = Fixture.launched
    #endif

    /// Loads the paired Mac, if there is one, and the cards kept, and opens the vault (seeding
    /// it at first launch). The desk starts with the cards, so the first `CardsSubscribe` names
    /// them, and checks what it sends with the vault's digest as well as the canaries.
    private init() {
        var store = CardStore.standard
        #if DEBUG && targetEnvironment(simulator)
        if let fixture { store = fixture.store }
        #endif
        self.store = store
        let kept = store.load()
        let vault = PhoneVault()
        self.vault = vault
        desk = PhoneDesk(cards: kept.compactMap(\.card), tripwire: .phone(vault.digest))
        tasks = kept
        do {
            mac = try keychain.pairedMac()
        } catch {
            log.error("link: the paired Mac's record can't be read: \(String(describing: error), privacy: .public)")
            mac = nil
        }
        #if DEBUG && targetEnvironment(simulator)
        if fixture != nil { mac = Fixture.mac }
        #endif
        status = mac == nil ? .unpaired : .connecting
        vaultFields = vault.defaultFields
        vault.onDefaultFields = { [weak self] fields in self?.defaultFieldsChanged(fields) }
        let events = desk.events
        reading = Task { [weak self] in
            for await event in events {
                self?.take(event)
            }
        }
    }

    /// The app is open: connect to the paired Mac, unless the connection is up already.
    func resume() {
        guard connection == nil else { return }
        connect()
    }

    /// The app is in the background: end the connection until it's open again.
    func pause() {
        watching?.cancel()
        watching = nil
        connection?.stop()
        connection = nil
        if mac != nil { status = .connecting }
    }

    /// Pairs with the Mac whose QR gave `payload`, replacing the Mac paired before. The old
    /// keys and certificate go only once the Mac has confirmed the new pairing.
    func pair(_ payload: PairingPayload) async {
        guard pairing != .pairing else { return }
        pairing = .pairing
        checks = []
        let id = UUID()
        let keychain = keychain
        do {
            let keys = try PhoneKeys.make(for: id)
            let grant = try await LinkPairing.pair(payload, keys: keys, deviceName: UIDevice.current.name) { @Sendable grant in
                // The Mac admits the leaf only once this returns: the identity has to work.
                _ = try keychain.install(leaf: grant.leafDER)
            }
            let previous = mac
            let paired = PairedMac(pairing: id, name: payload.name, ca: payload.ca, caDER: grant.caDER, sport: payload.sport,
                                   addrs: payload.addrs, leaf: grant.leafDER, pairedAt: Date())
            try keychain.keep(paired)
            #if DEBUG
            checks = await PairingChecks.run(paired: paired, previous: previous, keychain: keychain, token: payload.token)
            for line in checks {
                log.notice("pairing check: \(line, privacy: .public)")
            }
            #endif
            keychain.removePairings(except: (id, grant.leafDER))
            // A new face makes the seed's items unreadable as it does the old release key, and
            // pairing again is the remedy for both: the seed is written anew, and what the
            // person wrote is kept (milestone 5, item 1).
            vault.pairAgain()
            mac = paired
            pairing = .paired
            log.notice("link: paired\(previous == nil ? "" : "; the Mac paired before is forgotten", privacy: .public)")
            connect()
        } catch {
            keychain.removePairings(except: mac.map { ($0.pairing, $0.leaf) })
            pairing = .failed("\(error)")
            log.error("link: pairing failed: \(String(describing: error), privacy: .public)")
        }
    }

    func dismissPairing() {
        if pairing != .pairing { pairing = .idle }
    }

    /// The default profile's fields changed: `Hello` names them, so the connection starts again.
    private func defaultFieldsChanged(_ fields: [AutofillField]) {
        vaultFields = fields
        if connection != nil { connect() }
    }

    /// Starts the standing connection to the paired Mac, replacing any before.
    private func connect() {
        pause()
        guard let mac else {
            status = .unpaired
            return
        }
        #if DEBUG && targetEnvironment(simulator)
        if let fixture {
            status = fixture.connect(desk, fields: vaultFields)
            return
        }
        #endif
        guard let identity = try? keychain.identity(leaf: mac.leaf), let ca = try? LinkIdentity.certificate(der: mac.caDER) else {
            status = .unreachable("this phone's certificate is missing; pair again")
            return
        }
        status = .connecting
        let connection = LinkConnection(
            candidates: { await Self.candidates(mac) },
            parameters: { LinkTLS.parameters(LinkTLS.clientOptions(identity: identity, serverAnchors: [ca])) },
            client: "Threshold for iPhone",
            fields: vaultFields,
            push: pushToken,
            tripwire: .phone(vault.digest))
        self.connection = connection
        let desk = desk
        watching = Task { [weak self] in
            for await event in connection.events {
                guard let self else { return }
                switch event {
                case .connected(let session):
                    // The desk serves the session until it ends; the Mac sends its open asks again.
                    Task { await desk.serve(session) }
                    status = .linked
                case .lost:
                    status = .connecting
                case .failed(let why):
                    status = .unreachable(why)
                }
            }
        }
        connection.start()
    }

    // MARK: - Asks

    private func take(_ event: PhoneDesk.Event) {
        switch event {
        case .ask(let ask):
            if let why = refusal(of: ask) {
                log.notice("ask: declined on arrival: \(why, privacy: .public)")
                let desk = desk
                Task { try? await desk.decline(ask.request, reason: why) }
                return
            }
            asks.removeAll { $0.request == ask.request }
            asks.append(ask)
            asks.sort { $0.expires < $1.expires }
            log.notice("ask: the Mac asks for \(ask.fields.count) field(s)")
        case .contextAsk(let ask):
            grant(ask)
        case .question(let question):
            questions.removeAll { $0.request == question.request }
            questions.append(question)
            questions.sort { $0.expires < $1.expires }
            log.notice("question: \(question.profiles.count) profile(s), \(question.sensitive.count) entry(ies) marked to ask first")
        case .withdrawn(let request, let because):
            asks.removeAll { $0.request == request }
            questions.removeAll { $0.request == request }
            withdrawn[request] = because
            log.notice("ask: withdrawn (\(because.rawValue, privacy: .public))")
        case .cleared(let release):
            cleared = release
            log.notice("ask: the Mac cleared the release after \(release.heldMilliseconds) ms")
        case .card(let card):
            if let index = tasks.firstIndex(where: { $0.id == card.id }) {
                tasks[index].card = card
            } else {
                tasks.insert(TaskEntry(id: card.id, seen: Date(), card: card), at: 0)
            }
            keep()
            log.notice("card: \(card.state.rawValue, privacy: .public) (revision \(card.revision))")
        case .accepted:
            break
        }
    }

    /// The task an ask is for, as its card says, if the card holds its text.
    func task(of ask: LinkWire.AuthorizationAsk) -> String? {
        task(ask.task)
    }

    /// Task `id`'s text, as its card says, if the card holds it.
    func task(_ id: UUID) -> String? {
        tasks.first { $0.id == id }?.text
    }

    /// Why this iPhone declines `ask` before it's shown, or nil: an order it can't show, a
    /// profile it doesn't hold, or fields split between that profile and the default otherwise
    /// than it would split them (an address is never put together from two profiles).
    func refusal(of ask: LinkWire.AuthorizationAsk) -> String? {
        // The sheet shows the order before Face ID, and the release signs it: never review one
        // it can't show (2026-12-08).
        guard ask.order.isShowable else { return "the ask names no order this iPhone can show" }
        guard let directory = vault.state?.directory else { return "this iPhone's vault can't be read" }
        guard let choice = directory.choice(ask.profile) else { return "this iPhone holds no such profile" }
        guard choice.admits(ask.fields, fromDefault: ask.fromDefault) else {
            return "the ask splits its fields between the profiles otherwise than this iPhone would"
        }
        return nil
    }

    // MARK: - The context (milestone 5, item 2)

    /// Grants the context for a task, with no prompt: the vault read again, every entry but
    /// those that hold a particular now (left out and counted), and the profiles by label and
    /// fields. It reads no value. A grant that can't go (a label that holds a value, the
    /// tripwire, too large) goes as its reason, so the Mac's run stops with it.
    private func grant(_ ask: LinkWire.ContextAsk) {
        let granted = vault.grant()
        let desk = desk
        Task { [weak self] in
            do {
                switch granted {
                case .success(let compartment):
                    if let refused = try await desk.grant(ask.request, compartment: compartment) {
                        self?.log.notice("context: not granted (\(refused.rawValue, privacy: .public))")
                    } else {
                        self?.log.notice("context: granted \(compartment.entries.count) entries, \(compartment.heldBack) held back")
                    }
                case .failure(let reason):
                    try await desk.grant(ask.request, unavailable: reason)
                    self?.log.notice("context: not granted (\(reason.rawValue, privacy: .public))")
                }
                self?.contextRead(ask.task)
            } catch {
                self?.log.error("context: no answer sent: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// Notes on task `id`'s entry when its context was read.
    private func contextRead(_ id: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[index].contextRead = Date()
        keep()
    }

    /// Waits up to `limit` for task `id`'s context to be read: the App Intent waits so, before
    /// the link goes with the app to the background.
    func contextRead(of id: UUID, within limit: Duration) async -> Bool {
        await within(limit) { self.tasks.first { $0.id == id }?.contextRead != nil }
    }

    /// Answers a draw question.
    func answer(_ question: LinkWire.DrawQuestion, _ answer: DrawAnswer) async throws {
        try await desk.answer(question.request, answer)
        questions.removeAll { $0.request == question.request }
        log.notice("question: answered")
    }

    /// Closes `question`'s sheet: it's past its expiry, and the Mac closes it too.
    func drop(_ question: LinkWire.DrawQuestion) {
        questions.removeAll { $0.request == question.request }
        withdrawn[question.request] = .expired
    }

    /// The card's draw line, as this iPhone words it: the entries drawn by their kinds, the
    /// profile by its own label, the counts, and when the ask and the vault disagreed, that the
    /// ask was followed. "Home · 13 stayed".
    func words(for line: DrawLine) -> String {
        let context = vault.state?.context ?? []
        var kinds: [String] = []
        for id in line.drawn {
            guard let kind = context.first(where: { $0.id == id })?.kind else { continue }
            let title = String(localized: kind.title)
            if !kinds.contains(title) { kinds.append(title) }
        }
        var parts: [String] = []
        if !line.drawn.isEmpty {
            parts.append(kinds.isEmpty ? String(localized: "Drew \(line.drawn.count)") : String(localized: "Drew \(kinds.joined(separator: ", "))"))
        }
        if let profile = line.profile {
            parts.append(vault.labels[profile] ?? String(localized: "A profile not on this iPhone"))
        }
        parts.append(String(localized: "\(line.stayed) stayed"))
        if line.heldBack > 0 { parts.append(String(localized: "\(line.heldBack) held back")) }
        if line.followedTheAsk { parts.append(String(localized: "Followed your ask")) }
        return parts.joined(separator: " · ")
    }

    // MARK: - Tasks

    /// How sending a task went.
    enum Sent: Equatable {
        case sent(UUID)
        /// The task holds the value of a vault field (nil: the link's tripwire caught it), so
        /// it never left the phone.
        case holds(AutofillField?)
        case unpaired
        /// The Mac can't be reached, or didn't accept the task in time: nothing was sent, and
        /// nothing will be later.
        case unreachable
        /// The vault's check can't be read, so nothing is sent (it fails closed).
        case vaultUnreadable
    }

    /// Sends `text` to the Mac, typed or from the App Intent (work item 7). The phone's check
    /// comes first: a task that holds a value of any of the vault's profiles is refused here,
    /// naming the field, never the value (milestone 3, question 7). It runs on the vault's
    /// digest, so values behind Face ID are checked without it (milestone 5, item 1). Then the
    /// link has 6 seconds to come up, if it isn't, and the Mac 4 more to accept the task. A
    /// task it hasn't accepted by then is forgotten, so it never leaves later (decided
    /// 2026-12-05).
    func send(_ text: String, source: LinkWire.TaskSource) async -> Sent {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let digest = vault.digest.current else {
            log.error("task: not sent; the vault's check can't be read")
            return .vaultUnreadable
        }
        if let held = digest.held(in: text) {
            log.notice("task: refused on the phone; it holds the vault's \(held.field.rawValue, privacy: .public)")
            return .holds(held.field)
        }
        guard isPaired else { return .unpaired }
        if status != .linked {
            resume()
            guard await within(.seconds(6), { self.status == .linked }) else {
                log.notice("task: not sent; the Mac can't be reached")
                return .unreachable
            }
        }
        let id = UUID()
        tasks.insert(TaskEntry(id: id, seen: Date(), sent: text), at: 0)
        do {
            try await desk.submit(text, source: source, id: id)
        } catch {
            tasks.removeAll { $0.id == id }
            log.error("task: refused by the link's tripwire after the phone's check passed it")
            return .holds(nil)
        }
        let desk = desk
        var accepted = await within(.seconds(4)) { await !desk.pendingTasks.contains(id) }
        if !accepted {
            // Accepted in the moment between: then it isn't forgotten, and it was sent.
            accepted = !(await desk.forget(id))
        }
        if accepted {
            log.notice("task: sent (\(source.rawValue, privacy: .public)), and the Mac accepted it")
            return .sent(id)
        }
        tasks.removeAll { $0.id == id }
        // The Mac may have it after all, with only its answer lost: cancel it there too, so
        // "nothing was sent" holds. A Mac that never had it ignores the cancel.
        try? await desk.cancel(id)
        log.notice("task: not sent; the Mac didn't accept it in time")
        return .unreachable
    }

    /// Asks the Mac to cancel task `id` (the person, 2026-12-05: a running task can be
    /// cancelled; a finished card stays).
    func cancel(_ id: UUID) async {
        do {
            try await desk.cancel(id)
            log.notice("task: cancel asked")
        } catch {
            log.error("task: cancel not sent: \(String(describing: error), privacy: .public)")
        }
    }

    /// Writes the cards to `cards.json`.
    private func keep() {
        do {
            try store.save(tasks)
        } catch {
            log.error("cards: not kept: \(String(describing: error), privacy: .public)")
        }
    }

    /// Waits up to `limit` for `condition`, looking every 100 ms.
    private func within(_ limit: Duration, _ condition: () async -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + limit
        while ContinuousClock.now < deadline {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return await condition()
    }

    /// The values `ask` asks for, with `context`, which Face ID has evaluated: from the profile
    /// it names, and the fields it lists from the default from the default, in the ask's order.
    /// One Face ID reads both.
    func values(for ask: LinkWire.AuthorizationAsk, context: LAContext) throws -> [LinkWire.ReleasedValue] {
        guard let directory = vault.state?.directory else { throw VaultStore.Failure.unreadable("directory") }
        guard refusal(of: ask) == nil else { throw VaultStore.Failure.noSuchProfile }
        let fromDefault = Set(ask.fromDefault)
        var values = try vault.values(ask.fields.filter { !fromDefault.contains($0) }, of: ask.profile, context: context)
        if !fromDefault.isEmpty {
            values += try vault.values(ask.fromDefault, of: directory.defaultProfile, context: context)
        }
        return ask.fields.compactMap { field in values.first { $0.field == field } }
    }

    /// Signs the release of `values` for `ask` with the release key, through `context`
    /// (evaluated by Face ID), and sends it. The signature covers the ask, the profile it
    /// names and the split, the order the sheet showed, and the approval's time, never a value
    /// (`ReleaseProof`).
    func release(_ ask: LinkWire.AuthorizationAsk, values: [LinkWire.ReleasedValue], context: LAContext) async throws {
        guard let mac, status == .linked else { throw PhoneDesk.DeskError.notConnected }
        let approvedAt = ReleaseProof.truncated(Date())
        let message = ReleaseProof.message(request: ask.request, profile: ask.profile, nonce: ask.nonce, endpoint: ask.endpoint, fields: ask.fields,
                                           fromDefault: ask.fromDefault, order: ask.order, approvedAt: approvedAt)
        let signature = try keychain.signRelease(message, pairing: mac.pairing, context: context)
        try await desk.release(ask.request, profile: ask.profile, fromDefault: ask.fromDefault, approvedAt: approvedAt, signature: signature, values: values)
        asks.removeAll { $0.request == ask.request }
        log.notice("ask: released \(values.count) value(s)")
    }

    /// Answers `ask` with no. Nothing is read or signed.
    func decline(_ ask: LinkWire.AuthorizationAsk, reason: String) async throws {
        try await desk.decline(ask.request, reason: reason)
        asks.removeAll { $0.request == ask.request }
        log.notice("ask: declined")
    }

    /// Answers `question` with no: the run stops before its room.
    func decline(_ question: LinkWire.DrawQuestion, reason: String) async throws {
        try await desk.decline(question.request, reason: reason)
        questions.removeAll { $0.request == question.request }
        log.notice("question: declined")
    }

    /// Closes `ask`'s sheet: it's past its expiry, and the Mac closes it too.
    func drop(_ ask: LinkWire.AuthorizationAsk) {
        asks.removeAll { $0.request == ask.request }
        withdrawn[ask.request] = .expired
    }

    /// The Mac's Bonjour service, found by its CA's hash, and the addresses the QR named.
    nonisolated static func candidates(_ mac: PairedMac) async -> [NWEndpoint] {
        var endpoints: [NWEndpoint] = []
        if let service = await LinkBrowser.find(caHash: mac.ca, timeout: 3) {
            endpoints.append(service.endpoint)
        }
        if let port = NWEndpoint.Port(rawValue: mac.sport) {
            endpoints += mac.addrs.map { .hostPort(host: .init($0), port: port) }
        }
        return endpoints
    }
}
