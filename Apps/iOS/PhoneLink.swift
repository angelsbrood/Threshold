import Fields
import Foundation
import Grants
import Household
import LocalAuthentication
import Link
import Network
import Observation
import os
import Phases
@preconcurrency import Security
import UIKit
import UserNotifications
import Wording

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
            if review == nil { review = next.map { ReleaseReview(ask: $0, link: self) } }
        }
    }
    /// The review the release sheet shows: the first ask's when it opened. It stays on its ask,
    /// even when a sooner one comes, and once its ask goes the sheet says how it ended until
    /// it's closed (`close(_:)`, milestone 6).
    private(set) var review: ReleaseReview?
    /// The asks answered no here, so an ask the Mac sends again on catch-up is answered no
    /// again, unseen: the Mac may not have heard the first no.
    @ObservationIgnored private var declined: Set<UUID> = []
    /// The tasks whose ask this iPhone answered no by itself, and why (milestone 9, C2): the Mac
    /// reads any no as the person's, so the card says it was this iPhone's. Kept across launches,
    /// as the cards are.
    private(set) var ownNoes: [UUID: OwnNo] = OwnNo.kept()
    /// The person's own content each open ask names (milestone 8, C5: a visit's note and
    /// summary), by request, made by code from the headache journal on arrival: what the sheet
    /// shows word for word before Face ID and the release carries. Gone with its ask.
    private(set) var contents: [UUID: [ReleasedContent]] = [:]
    /// The journal's marks on a choice's rows (milestone 8, C6), by request and row: the
    /// standing Health grant's trigger check on each row's typed advisories, run here as the
    /// choice arrives. They stay on this iPhone: the pick goes back alone. Gone with the choice.
    private(set) var marks: [UUID: [ChoiceOption.ID: [ShowingMark]]] = [:]
    /// The Mac's open draw questions, soonest to expire first. The question sheet shows the
    /// first not put off, while no ask's review is shown.
    private(set) var questions: [LinkWire.DrawQuestion] = [] {
        didSet {
            putOff.formIntersection(questions.map(\.request))
            if asking == nil { asking = nextQuestion.map(QuestionPrompt.init) }
            showActivities()
        }
    }
    /// The question the sheet shows, when no review is: it stays on its question, and once the
    /// question ends unanswered the sheet says so until it's closed (milestone 6).
    private(set) var asking: QuestionPrompt?
    /// The questions put off with Not Now: their cards say they need an answer, and a tap
    /// opens them again (`reopen(_:)`).
    private(set) var putOff: Set<UUID> = []
    /// The questions whose task the person stopped here, on the sheet or in Siri: the
    /// withdrawal that follows closes the sheet unsaid, not with "stopped on your Mac".
    private var stopped: Set<UUID> = []
    /// The Mac's open grants (milestone 6 grants, item 5), soonest to expire first. The grant
    /// sheet shows the first not put off, while no review or question is shown.
    private(set) var grants: [LinkWire.GrantAsk] = [] {
        didSet {
            putOffGrants.formIntersection(grants.map(\.request))
            if granting == nil { granting = nextGrant.map(GrantPrompt.init) }
            showActivities()
        }
    }
    /// The grant the sheet shows: it stays on its grant, and once the grant is answered or
    /// ends unanswered the sheet says so until it's closed.
    private(set) var granting: GrantPrompt?
    /// The grants put off with Not Now: their cards say they need an answer.
    private(set) var putOffGrants: Set<UUID> = []
    /// The Mac's open choices (milestone 7, A5), soonest to expire first, each screened by the
    /// phone's tripwire. The choice sheet shows the first not put off, while no review, question
    /// or grant is shown.
    private(set) var choices: [LinkWire.ChoiceAsk] = [] {
        didSet {
            putOffChoices.formIntersection(choices.map(\.request))
            if choosing == nil { choosing = nextChoice.map(ChoicePrompt.init) }
            showActivities()
        }
    }
    /// The choice the sheet shows: it stays on its choice, and once the choice ends unanswered
    /// the sheet says so until it's closed.
    private(set) var choosing: ChoicePrompt?
    /// The choices put off with Not Now: their cards say they need an answer.
    private(set) var putOffChoices: Set<UUID> = []
    /// What sites' forms need and nobody said (milestone 9), soonest to expire first. The sheet shows the first not put off,
    /// while nothing else is shown.
    private(set) var boxes: [LinkWire.BoxAsk] = [] {
        didSet {
            putOffBoxes = putOffBoxes.filter { open in boxes.contains { $0.request == open.key } }
            if answering == nil { answering = nextBoxes }
            showActivities()
        }
    }
    /// The site's question the sheet shows: it stays on it, and once it ends unanswered the sheet says so until it's closed.
    private(set) var answering: BoxPrompt?
    /// Those put off with Not Now, each with what was typed so far: their cards say they need an answer.
    private(set) var putOffBoxes: [UUID: BoxPrompt] = [:]
    /// The person's choice of calendars Threshold may use (Settings, Sources).
    var calendarChoices: CalendarChoices {
        didSet {
            guard calendarChoices != oldValue, let data = try? JSONEncoder().encode(calendarChoices) else { return }
            UserDefaults.standard.set(data, forKey: Self.calendarChoicesKey)
        }
    }
    /// The broker's log, for the cards' detail (a line in What happened): what each grant did, by counts.
    private(set) var grantRecords: [GrantRecord] = []
    /// The standing Health grant (milestone 8, C4): given once in Settings, under Sources, on
    /// until the person stops it there. Nil until it was ever given.
    private(set) var healthGrant: StandingGrants.Entry?

    /// What the sheet shows: an ask's review first, else a question, a grant, a choice, then what a site's form needs; of
    /// each, the one a tapped push was for, else the soonest to expire.
    var prompt: Prompt? {
        // A grant the person acted on stays in front until it's closed: the date question
        // that follows a grant with no date waits behind its result (milestone 6 grants).
        if review == nil, let granting, granting.stage != .open { return .grant(granting) }
        return review.map(Prompt.release) ?? asking.map(Prompt.question) ?? granting.map(Prompt.grant) ?? choosing.map(Prompt.choice)
            ?? answering.map(Prompt.boxes)
    }

    /// The site's question the sheet opens next, likewise.
    private var nextBoxes: BoxPrompt? {
        let open = boxes.filter { putOffBoxes[$0.request] == nil }
        return (open.first { $0.request == preferred } ?? open.first).map(BoxPrompt.init)
    }

    /// The choice the sheet opens next: the one a tapped push was for, else the soonest to
    /// expire, of those not put off.
    private var nextChoice: LinkWire.ChoiceAsk? {
        let open = choices.filter { !putOffChoices.contains($0.request) }
        return open.first { $0.request == preferred } ?? open.first
    }

    /// The question the sheet opens next: the one a tapped push was for, else the soonest to
    /// expire, of those not put off.
    private var nextQuestion: LinkWire.DrawQuestion? {
        let open = questions.filter { !putOff.contains($0.request) }
        return open.first { $0.request == preferred } ?? open.first
    }

    /// The request a tapped push was for, which the sheet shows first when it's open.
    @ObservationIgnored private var preferred: UUID?

    /// Shows `request` first once the Mac sends it (a tapped push's).
    func prefer(_ request: UUID) {
        preferred = request
    }

    /// The ask the sheet opens next.
    private var next: LinkWire.AuthorizationAsk? {
        asks.first { $0.request == preferred } ?? asks.first
    }

    enum Prompt: Identifiable {
        case release(ReleaseReview)
        case question(QuestionPrompt)
        case grant(GrantPrompt)
        case choice(ChoicePrompt)
        case boxes(BoxPrompt)

        var id: UUID {
            switch self {
            case .release(let review): review.id
            case .question(let prompt): prompt.id
            case .grant(let prompt): prompt.id
            case .choice(let prompt): prompt.id
            case .boxes(let prompt): prompt.id
            }
        }
    }
    /// The tasks, newest first: each one sent from here, and each card the Mac sent. An ask's
    /// sheet takes its task's text from them.
    private(set) var tasks: [TaskEntry] = [] {
        didSet { showActivities() }
    }
    /// Each ask the Mac closed before it was answered here, and why.
    private(set) var withdrawn: [UUID: LinkWire.WithdrawnBecause] = [:]
    /// When a task's context was read before its first card made its entry here.
    @ObservationIgnored private var readBeforeCard: [UUID: Date] = [:]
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
    /// The tasks' Live Activities (milestone 6, item 7).
    @ObservationIgnored private let activities: TaskActivities
    /// The calendar on this iPhone, as the broker reads it, and the broker that runs a grant
    /// the person allows (milestone 6 grants, items 3 and 5). Its log stays on this iPhone.
    @ObservationIgnored let calendarSource: any EventSource
    @ObservationIgnored private let broker: CalendarBroker
    @ObservationIgnored private let ledger: GrantLedger
    /// The headache journal in Health, as the Health broker reads it, the standing grants given
    /// on this iPhone, and the broker that runs each use (milestone 8, C4). A use logs in the
    /// same ledger as a calendar grant.
    @ObservationIgnored let journal: any JournalSource
    @ObservationIgnored private let standing: StandingGrants
    @ObservationIgnored private let healthBroker: HealthBroker
    /// The phone's words about each ask and card (milestone 9, C1 and C2): written by Apple's
    /// on-device model on this iPhone and checked by code, else the facts' "label: value" lines.
    @ObservationIgnored let wording: PhoneWording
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
        let desk = PhoneDesk(cards: kept.compactMap(\.card), deleted: store.loadDeleted(), tripwire: .phone(vault.digest))
        self.desk = desk
        activities = TaskActivities { task, token in
            Task { await desk.activity(task, token: token) }
        }
        let choices = UserDefaults.standard.data(forKey: Self.calendarChoicesKey)
            .flatMap { try? JSONDecoder().decode(CalendarChoices.self, from: $0) } ?? CalendarChoices()
        calendarChoices = choices
        var calendar: any EventSource = EventKitSource()
        var judge: any AboutJudge = ModelJudge()
        var ledger = GrantLedger(url: .applicationSupportDirectory.appending(path: "grants.json"))
        var journal: any JournalSource = HealthKitJournal()
        var standing = StandingGrants(url: .applicationSupportDirectory.appending(path: "standing.json"))
        #if DEBUG && targetEnvironment(simulator)
        if let fixture {
            calendar = fixture.calendar ?? calendar
            if let choices = fixture.calendarChoices { calendarChoices = choices }
            judge = fixture.judge
            ledger = GrantLedger(url: Fixture.grantLog)
            journal = fixture.journal ?? journal
            standing = StandingGrants(url: Fixture.standingLog)
        }
        if ProcessInfo.processInfo.arguments.contains(Self.scriptedJudge) { judge = ScriptedJudge() }
        #endif
        calendarSource = calendar
        self.ledger = ledger
        broker = CalendarBroker(source: calendar, judge: judge, ledger: ledger, choices: { @MainActor in PhoneLink.shared.calendarChoices })
        self.journal = journal
        self.standing = standing
        let grants = standing
        var showingJudge: any ShowingJudge = ModelShowingJudge()
        #if DEBUG && targetEnvironment(simulator)
        if fixture != nil || ProcessInfo.processInfo.arguments.contains(Self.scriptedJudge) { showingJudge = ScriptedShowingJudge() }
        #endif
        healthBroker = HealthBroker(source: journal, ledger: ledger, standing: { await grants.isOn(.health) }, judge: showingJudge)
        var writer: (any WordingWriter)? = ModelWording()
        #if DEBUG
        // The fallback's lines alone, for the moments' shots of them and for tests.
        if ProcessInfo.processInfo.arguments.contains(Self.wordingFallback) { writer = nil }
        #endif
        wording = PhoneWording(writer: writer)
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
        showActivities()
        Task { [weak self] in
            await self?.loadGrantRecords()
            await self?.healthGrantChanged()
        }
    }

    /// Each task's phase, as its Live Activity shows it: by its card, and whether a question, a
    /// grant, a choice or a site's question is open for it (never Face ID's phase), with a split task's part; a task
    /// the Mac hasn't answered yet reads the notes.
    private var phases: [UUID: TaskActivityState] {
        var phases: [UUID: TaskActivityState] = [:]
        for entry in tasks {
            phases[entry.id] = entry.card.map { card in
                let asking = questions.contains { $0.task == card.id } || grants.contains { $0.task == card.id } || choices.contains { $0.task == card.id }
                    || boxes.contains { $0.task == card.id }
                return TaskActivityState(phase: TaskPhase(card.state, asking: asking), split: card.split, queued: card.queued)
            } ?? TaskActivityState(phase: .reading)
        }
        return phases
    }

    /// Brings the Live Activities to their tasks' phases.
    private func showActivities() {
        activities.show(phases)
    }

    /// The app is open: connect to the paired Mac, unless the connection is up already.
    func resume() {
        guard connection == nil else { return }
        connect()
    }

    /// The App Intents running now. While one runs, the app's scene going to the background
    /// leaves the connection up. At the Siri sitting (2026-12-09), the scene came up in the
    /// background mid-intent and its pause ended the link while Siri asked. The Mac took the
    /// iPhone for away and sent the question's notification. The last intent to end pauses the
    /// link, unless the app is open.
    @ObservationIgnored private var intents = 0

    func intentBegins() {
        intents += 1
    }

    func intentEnds() {
        intents -= 1
        if intents == 0, UIApplication.shared.applicationState != .active { pause() }
    }

    /// The app's scene went to the background: the connection ends, unless an intent runs.
    func background() {
        guard intents == 0 else {
            log.notice("link: kept up in the background for an intent")
            return
        }
        pause()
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
            status = fixture.connect(desk, fields: vaultFields, sources: sources)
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
            sources: sources,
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
            if let refusal = refusal(of: ask) {
                log.notice("ask: declined on arrival: \(refusal.why, privacy: .public)")
                keep(refusal.no, for: ask.task)
                let desk = desk
                Task { try? await desk.decline(ask.request, reason: refusal.why) }
                return
            }
            if declined.contains(ask.request) {
                log.notice("ask: sent again after a no here; no again")
                let desk = desk
                let why = ownNoes[ask.task] == nil ? "the person tapped Don't Approve" : "this iPhone answered no by itself"
                Task { try? await desk.decline(ask.request, reason: why) }
                return
            }
            var open = asks.filter { $0.request != ask.request }
            open.append(ask)
            asks = open.sorted { $0.expires < $1.expires }
            let makes = ask.commitment.makes
            log.notice("ask: the Mac asks for \(ask.fields.count) field(s)\(makes.isEmpty ? "" : " and \(makes.count) piece(s) of your own", privacy: .public)")
            if !makes.isEmpty, contents[ask.request] == nil { Task { await prepare(ask) } }
        case .contextAsk(let ask):
            grant(ask)
        case .grant(let ask):
            Task { await hold(ask) }
        case .question(let question):
            questions.removeAll { $0.request == question.request }
            questions.append(question)
            questions.sort { $0.expires < $1.expires }
            log.notice("question: \(question.sensitive.count) entry(ies) marked to ask first")
        case .choice(let choice):
            choices.removeAll { $0.request == choice.request }
            choices.append(choice)
            choices.sort { $0.expires < $1.expires }
            log.notice("choice: \(choice.options.count) option(s)\(choice.dropped > 0 ? ", \(choice.dropped) dropped by a tripwire" : "", privacy: .public)")
            if marks[choice.request] == nil, choice.options.contains(where: \.journalReads) { Task { await mark(choice) } }
        case .boxes(let ask):
            boxes.removeAll { $0.request == ask.request }
            boxes.append(ask)
            boxes.sort { $0.expires < $1.expires }
            log.notice("site's question: \(ask.boxes.count) box(es)")
        case .withdrawn(let request, let because):
            remove(request, because == .expired ? .expired : .withdrawn)
            endQuestion(request, because == .expired ? .expired : .withdrawn)
            endGrant(request, because == .expired ? .expired : .withdrawn)
            endChoice(request, because == .expired ? .expired : .withdrawn)
            endBoxes(request, because == .expired ? .expired : .withdrawn)
            withdrawn[request] = because
            log.notice("ask: withdrawn (\(because.rawValue, privacy: .public))")
        case .cleared(let release):
            cleared = release
            log.notice("ask: the Mac cleared the release after \(release.heldMilliseconds) ms")
        case .card(let card):
            TaskEntry.apply(card, at: Date(), to: &tasks, held: &readBeforeCard)
            keep()
            // The card's words start as it ends (milestone 9, C2), so they're ready when it opens.
            if card.state.isFinal, let words = CardWords(card) {
                let wording = wording
                Task { await wording.write(words.key, words.request) }
            }
            log.notice("card: \(card.state.rawValue, privacy: .public) (revision \(card.revision))")
        case .accepted:
            break
        }
    }

    /// The task an ask is for, as its card says, if the card holds its text.
    func task(of ask: LinkWire.AuthorizationAsk) -> String? {
        task(ask.task)
    }

    /// Why `card` stopped, in the person's terms: its reason's line, except a no this iPhone gave
    /// by itself, which is never worded as the person's (milestone 9, C2) and says why, and a
    /// stop on a decided fact, which says the fact's label and how it failed in fixed words, or on
    /// details the profile lacks, which are named, with where to add them. After why, in one place for
    /// every line, how far the task got with the site, where the Mac knows it (milestone 9). A handoff
    /// that failed says that alone, and a last step nobody confirmed is said whatever stopped the task
    /// after it.
    func line(of card: LinkWire.Card) -> LocalizedStringResource? {
        guard let (why, saysReached, advice) = stopped(card) else { return nil }
        // One that left the site as it was completed too, and says that nothing was sent, as the Mac read it.
        guard card.state != .completed || card.reason == .leftAlone else { return why }
        var line = why
        if let reached = card.footprint?.reached {
            if card.reason == .handoffFailed { return reached.sentence }
            if saysReached || reached == .lastStep { line = ReachedWords.after(why, reached.sentence) }
        }
        return advice.map { ReachedWords.after(line, $0) } ?? line
    }

    /// Why `card` stopped, whether its line goes on to say how far the task got, and what the person
    /// can do about it, where there's one thing.
    private func stopped(_ card: LinkWire.Card) -> (why: LocalizedStringResource, saysReached: Bool, advice: LocalizedStringResource?)? {
        guard let reason = card.reason else {
            return card.state == .cancelled ? (LocalizedStringResource("You cancelled this task.", comment: "A cancelled card's line."), true, nil) : nil
        }
        if reason == .declined, let no = ownNoes[card.id] { return (no.line, true, nil) }
        if reason != .declined, let stop = card.footprint?.stop, stop.label.hasWords {
            return (stop.line, true, nil)
        }
        if reason != .declined, let label = card.footprint?.noted, label.hasWords {
            return (LocalizedStringResource("Stopped: “\(label)” on the site's page doesn't fit something you've noted.",
                                            comment: "A card's line: something on the site's last page went against a note the person keeps, which the card never quotes. The variable is the site's own name for the thing, such as Products."), true, nil)
        }
        if reason != .declined, let label = card.footprint?.unconfirmed, label.hasWords {
            return (LocalizedStringResource("Stopped: your Mac couldn't confirm “\(label)” on the site's page.",
                                            comment: "A card's line: the Mac had no way to confirm one thing the person decided on the site's last page, which may have been right. The variable is its label in the person's terms, such as Day."), true, nil)
        }
        if reason == .detailMissing, let lacking = card.footprint?.lacking, !lacking.isEmpty, let label = card.draw?.profile.flatMap({ vault.labels[$0] }) {
            let (why, advice) = AutofillField.lacking(lacking, from: label)
            return (why, true, advice)
        }
        return (reason.line, reason.saysReached, nil)
    }

    /// Task `id`'s text, as its card says, if the card holds it.
    func task(_ id: UUID) -> String? {
        tasks.first { $0.id == id }?.text
    }

    /// Why this iPhone declines `ask` before it's shown, or nil: a commitment it can't show, a
    /// profile it doesn't hold, or fields split between that profile and the default otherwise
    /// than it would split them (an address is never put together from two profiles).
    /// `why` is the Mac's and the log's, `no` the card's.
    func refusal(of ask: LinkWire.AuthorizationAsk) -> (no: OwnNo, why: String)? {
        // The sheet shows the commitment's facts before Face ID, and the release signs them: any
        // commitment whose facts each show in words can be shown, in the model's checked words
        // or as "label: value" lines (milestone 9, C2; `Commitment.isShowable` reads facts, no
        // kind); one with none, or with a fact the person couldn't see, names nothing to approve. Nor
        // does one that marks a fact it doesn't hold as chosen for the person (C3).
        guard ask.isShowable else { return (.notShowable, "the ask names no facts this iPhone can show") }
        guard let directory = vault.state?.directory else { return (.vaultUnreadable, "this iPhone's vault can't be read") }
        // The person's own content (milestone 8, C5): what the commitment makes, signed with it
        // since dialect 5, and only from a headache journal this iPhone gives.
        if !ask.commitment.made.isEmpty {
            guard healthGrant?.isOn == true else { return (.journalOff, "this iPhone doesn't give its headache journal") }
        }
        // A sign-in (milestone 8, C3), by its fields (milestone 9, C2): it names an entry of the
        // sign-ins compartment, for its own site, and asks only for the fields it holds.
        if AutofillField.isSignIn(ask.fields) {
            guard let entry = ask.profile.flatMap(directory.signIn) else { return (.signIn, "this iPhone holds no such sign-in") }
            guard entry.origin == ask.endpoint else { return (.signIn, "the sign-in is for another site") }
            guard ask.whose == nil, ask.fromDefault.isEmpty, !ask.fields.isEmpty, Set(ask.fields).isSubset(of: Set(entry.fields)) else {
                return (.signIn, "the ask asks the sign-in for fields it doesn't hold")
            }
            return nil
        }
        let rows = rows(of: ask)
        if let profile = ask.profile {
            guard let choice = directory.choice(profile) else { return (.profile, "this iPhone holds no such profile") }
            guard choice.admits(ask.fields, fromDefault: ask.fromDefault), ask.whose == nil || rows.contains(where: { $0.profile == profile && $0.fields == ask.fields }) else {
                return (.profile, "the ask splits its fields between the profiles otherwise than this iPhone would")
            }
        } else if ask.whose == nil {
            return (.profile, "the ask names no profile, and offers none")
        }
        // Whose details go is the person's to choose (milestone 9), of those this iPhone would give as
        // the ask says; with nobody's to approve, there's nothing to show.
        guard ask.whose == nil || rows.contains(where: \.lacking.isEmpty) else {
            return (.profile, "no profile the ask offers holds what the site requires on this iPhone")
        }
        return nil
    }

    /// Of the profiles `ask` offers, those this iPhone's vault holds and would release as it says,
    /// in its order: another, as after a change to the vault since the Mac read it, isn't offered.
    func rows(of ask: LinkWire.AuthorizationAsk) -> [ReleaseRow] {
        guard let directory = vault.state?.directory else { return [] }
        return (ask.whose ?? []).filter { row in directory.choice(row.profile)?.admits(row) == true }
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

    /// Notes on task `id`'s entry when its context was read, or holds the time for the entry its
    /// first card makes: a task the Mac starts can ask for context before its card arrives
    /// (milestone 9, C2: auth-sim's first site lost its mark so).
    private func contextRead(_ id: UUID) {
        if TaskEntry.noteRead(id, at: Date(), in: &tasks, held: &readBeforeCard) { keep() }
    }

    /// Waits up to `limit` for task `id`'s context to be read: the App Intent waits so, before
    /// the link goes with the app to the background.
    func contextRead(of id: UUID, within limit: Duration) async -> Bool {
        await within(limit) { self.tasks.first { $0.id == id }?.contextRead != nil }
    }

    /// Waits up to `limit` for task `id`'s draw to end, for the App Intent (milestone 6, item
    /// 10): its question, if one comes, for Siri to ask. Nil once the draw's line is on the card
    /// (it went on without a question), once the task has ended, or after `limit`.
    func question(of id: UUID, within limit: Duration) async -> LinkWire.DrawQuestion? {
        _ = await within(limit) {
            guard !self.questions.contains(where: { $0.task == id }) else { return true }
            guard let card = self.tasks.first(where: { $0.id == id })?.card else { return false }
            return card.draw != nil || card.state.isFinal
        }
        return questions.first { $0.task == id }
    }

    /// Connects again and waits up to `limit` for the new session, for an answer given in
    /// Siri. iOS suspends the app while Siri waits for the person, so the pings stop: at the
    /// first iPhone sitting with Siri (2026-12-09), the Mac ended the session 30 s on, and the
    /// answer found none. A session that only looks up after the wait isn't trusted either.
    /// The question stays open across sessions, here and on the Mac.
    func relink(within limit: Duration) async -> Bool {
        let before = await desk.session ?? 0
        connect()
        let linked = await within(limit) { (await self.desk.session ?? 0) > before }
        log.notice("link: \(linked ? "a new session" : "no new session", privacy: .public) for Siri's answer")
        return linked
    }

    /// Answers a draw question.
    func answer(_ question: LinkWire.DrawQuestion, _ answer: DrawAnswer) async throws {
        try await desk.answer(question.request, answer)
        endQuestion(question.request, nil)
        log.notice("question: answered")
    }

    /// Answers the sheet's question; if the Mac can't be told, the sheet says so and stays.
    func answer(_ prompt: QuestionPrompt, _ answer: DrawAnswer) async {
        prompt.stage = .sending
        do {
            try await self.answer(prompt.question, answer)
        } catch {
            prompt.stage = .failed(Self.notSent(error))
        }
    }

    /// Stops `question`'s task, from the sheet or Siri: the Mac cancels it and withdraws the
    /// question, which then closes its sheet unsaid. Throws if the Mac wasn't told.
    func stop(_ question: LinkWire.DrawQuestion) async throws {
        stopped.insert(question.request)
        do {
            try await desk.cancel(question.task)
            log.notice("question: the task's stop asked")
        } catch {
            stopped.remove(question.request)
            throw error
        }
    }

    /// The sheet's Stop This Task; if the Mac can't be told, the sheet says so and stays.
    func stop(_ prompt: QuestionPrompt) async {
        prompt.stage = .sending
        do {
            try await stop(prompt.question)
        } catch {
            prompt.stage = .failed(Self.notSent(error))
        }
    }

    /// Not Now: the question waits on its card, and the sheet shows the next.
    func putOff(_ prompt: QuestionPrompt) {
        guard asking === prompt, !prompt.isEnded, prompt.stage != .sending else { return }
        putOff.insert(prompt.id)
        asking = nextQuestion.map(QuestionPrompt.init)
    }

    /// A tap on a card that needs an answer: its question, grant, choice or site's question opens again.
    func reopen(_ request: UUID) {
        if let prompt = putOffBoxes.removeValue(forKey: request) {
            preferred = request
            if answering == nil { answering = prompt }
            return
        }
        if putOffChoices.remove(request) != nil {
            preferred = request
            if choosing == nil { choosing = nextChoice.map(ChoicePrompt.init) }
            return
        }
        if putOffGrants.remove(request) != nil {
            preferred = request
            if granting == nil { granting = nextGrant.map(GrantPrompt.init) }
            return
        }
        guard putOff.remove(request) != nil else { return }
        preferred = request
        if asking == nil { asking = nextQuestion.map(QuestionPrompt.init) }
    }

    /// The question put off for `task`, if one is.
    func waiting(for task: UUID) -> LinkWire.DrawQuestion? {
        questions.first { $0.task == task && putOff.contains($0.request) }
    }

    /// The choice put off for `task`, if one is.
    func waitingChoice(for task: UUID) -> LinkWire.ChoiceAsk? {
        choices.first { $0.task == task && putOffChoices.contains($0.request) }
    }

    /// What a site's form needs, put off for `task`, if it is.
    func waitingBoxes(for task: UUID) -> LinkWire.BoxAsk? {
        boxes.first { $0.task == task && putOffBoxes[$0.request] != nil }
    }

    /// The request put off for `task`, a question, a choice, a grant or a site's question, and when it expires.
    func putOffRequest(for task: UUID) -> (request: UUID, expires: Date)? {
        if let question = waiting(for: task) { return (question.request, question.expires) }
        if let choice = waitingChoice(for: task) { return (choice.request, choice.expires) }
        if let ask = waitingBoxes(for: task) { return (ask.request, ask.expires) }
        return grants.first { $0.task == task && putOffGrants.contains($0.request) }.map { ($0.request, $0.expires) }
    }

    /// Closes an ended question's sheet, and opens the next question's.
    func close(_ prompt: QuestionPrompt) {
        guard asking === prompt, prompt.isEnded else { return }
        asking = nextQuestion.map(QuestionPrompt.init)
    }

    // MARK: - Choices (milestone 7, A5)

    /// Sends the sheet's pick; if the Mac can't be told, the sheet says so and stays.
    func choose(_ prompt: ChoicePrompt, _ pick: ChoiceOption.ID) async {
        prompt.stage = .sending
        do {
            try await desk.choose(prompt.id, pick: pick)
            endChoice(prompt.id, nil)
            log.notice("choice: \(pick == LinkWire.ChoiceAsk.others ? "asked for the others" : "picked", privacy: .public)")
        } catch {
            prompt.stage = .failed(Self.notSent(error))
        }
    }

    /// The choice sheet's Stop This Task: the Mac cancels the task and withdraws the choice,
    /// which then closes the sheet unsaid. If the Mac can't be told, the sheet says so and stays.
    func stop(_ prompt: ChoicePrompt) async {
        prompt.stage = .sending
        stopped.insert(prompt.id)
        do {
            try await desk.cancel(prompt.choice.task)
            log.notice("choice: the task's stop asked")
        } catch {
            stopped.remove(prompt.id)
            prompt.stage = .failed(Self.notSent(error))
        }
    }

    /// Not Now: the choice waits on its card, and the sheet shows the next.
    func putOff(_ prompt: ChoicePrompt) {
        guard choosing === prompt, !prompt.isEnded, prompt.stage != .sending else { return }
        putOffChoices.insert(prompt.id)
        choosing = nextChoice.map(ChoicePrompt.init)
    }

    /// Closes an ended choice's sheet, and opens the next choice's.
    func close(_ prompt: ChoicePrompt) {
        guard choosing === prompt, prompt.isEnded else { return }
        choosing = nextChoice.map(ChoicePrompt.init)
    }

    /// Ends `choice`: it's past its expiry, and the Mac closes it too.
    func drop(_ choice: LinkWire.ChoiceAsk) {
        endChoice(choice.request, .expired)
        withdrawn[choice.request] = .expired
    }

    /// The journal's marks on the choice's rows, on any site (C6; `HealthBroker.marks`): one use
    /// of the standing Health grant for each row checked, logged by counts in the grants' log, its
    /// marks kept here alone. With the grant off nothing is read, and the rows show no mark.
    private func mark(_ choice: LinkWire.ChoiceAsk) async {
        guard healthGrant?.isOn == true else { return }
        let (marked, checked) = await healthBroker.marks(for: choice)
        // Each row's check is one use, logged on this iPhone: the card's line counts them.
        await loadGrantRecords()
        guard choices.contains(where: { $0.request == choice.request }) else { return }
        marks[choice.request] = marked
        log.notice("choice: the headache journal checked \(checked) row(s) on this iPhone")
    }

    /// The notes that point to `choice`'s answers, by option, from this iPhone's own vault: the
    /// frame holds their ids alone. A note no longer in the vault marks nothing.
    func notes(for choice: LinkWire.ChoiceAsk) -> [ChoiceOption.ID: [ContextEntry]] {
        guard !choice.marks.isEmpty else { return [:] }
        let context = vault.state?.context ?? []
        return choice.marks.reduce(into: [:]) { notes, mark in
            if let entry = context.first(where: { $0.id == mark.note }) { notes[mark.option, default: []].append(entry) }
        }
    }

    /// `request`'s choice is no longer open: picked (nil), or ended unanswered. Picked or
    /// stopped here, the sheet goes on to the next; else it says how it ended.
    private func endChoice(_ request: UUID, _ ending: QuestionPrompt.Ending?) {
        marks[request] = nil
        if choices.contains(where: { $0.request == request }) {
            clearNotification(for: request)
            choices.removeAll { $0.request == request }
        }
        let stoppedHere = stopped.remove(request) != nil
        guard let choosing, choosing.id == request, !choosing.isEnded else { return }
        if let ending, !stoppedHere {
            choosing.stage = .ended(ending)
        } else {
            self.choosing = nextChoice.map(ChoicePrompt.init)
        }
    }

    // MARK: - What a site's form needs (milestone 9)

    /// Sends the person's answers, one for each box; if the Mac can't be told, the sheet says so and stays.
    func answer(_ prompt: BoxPrompt, _ answers: [Int]) async {
        prompt.stage = .sending
        do {
            try await desk.answer(prompt.id, boxes: answers)
            endBoxes(prompt.id, nil)
            log.notice("site's question: answered")
        } catch {
            prompt.stage = .failed(Self.notSent(error))
        }
    }

    /// The sheet's Stop This Task: the form isn't sent, and the Mac ends the run and says on the card what the site needed.
    func stop(_ prompt: BoxPrompt) async {
        prompt.stage = .sending
        do {
            try await desk.answer(prompt.id, boxes: nil, tooLong: prompt.tooLong)
            endBoxes(prompt.id, nil)
            log.notice("site's question: the task's stop asked")
        } catch {
            prompt.stage = .failed(Self.notSent(error))
        }
    }

    /// Not Now: it waits on its card with what was typed so far, and the sheet shows the next.
    func putOff(_ prompt: BoxPrompt) {
        guard answering === prompt, !prompt.isEnded, prompt.stage != .sending else { return }
        putOffBoxes[prompt.id] = prompt
        answering = nextBoxes
    }

    /// Closes an ended one's sheet, and opens the next's.
    func close(_ prompt: BoxPrompt) {
        guard answering === prompt, prompt.isEnded else { return }
        answering = nextBoxes
    }

    /// Ends `ask`: it's past its expiry, and the Mac closes it too.
    func drop(_ ask: LinkWire.BoxAsk) {
        endBoxes(ask.request, .expired)
        withdrawn[ask.request] = .expired
    }

    /// `request`'s boxes are no longer open: answered or stopped here (nil), or ended unanswered.
    private func endBoxes(_ request: UUID, _ ending: QuestionPrompt.Ending?) {
        if boxes.contains(where: { $0.request == request }) {
            clearNotification(for: request)
            boxes.removeAll { $0.request == request }
        }
        guard let answering, answering.id == request, !answering.isEnded else { return }
        if let ending { answering.stage = .ended(ending) } else { self.answering = nextBoxes }
    }

    /// Ends `question`: it's past its expiry, and the Mac closes it too.
    func drop(_ question: LinkWire.DrawQuestion) {
        endQuestion(question.request, .expired)
        withdrawn[question.request] = .expired
    }

    /// `request`'s question is no longer open: answered (nil), or ended unanswered. Answered
    /// or stopped here, the sheet goes on to the next; else it says how it ended.
    private func endQuestion(_ request: UUID, _ ending: QuestionPrompt.Ending?) {
        clearNotification(for: request)
        questions.removeAll { $0.request == request }
        let stoppedHere = stopped.remove(request) != nil
        guard let asking, asking.id == request, !asking.isEnded else { return }
        if let ending, !stoppedHere {
            asking.stage = .ended(ending)
        } else {
            self.asking = nextQuestion.map(QuestionPrompt.init)
        }
    }

    /// Why an answer didn't reach the Mac, in the person's words.
    private static func notSent(_ error: any Error) -> String {
        if let error = error as? PhoneDesk.DeskError, error == .notConnected {
            return String(localized: "Your Mac isn't reachable, so your answer wasn't sent.")
        }
        return String(localized: "Your answer wasn't sent. Try again.")
    }

    /// The agent, named when the task's card says which: "Claude", or else "The agent".
    func agent(for task: UUID) -> LocalizedStringResource {
        if tasks.first(where: { $0.id == task })?.card?.provider == "claude" {
            return LocalizedStringResource("Claude", comment: "The agent's name, in who sees the details or a note.")
        }
        return LocalizedStringResource("The agent", comment: "The agent, when the card doesn't name it, in who sees the details or a note.")
    }

    // MARK: - Grants (milestone 6 grants, item 5)

    static let calendarChoicesKey = "calendarChoices"
    /// Simulator Debug builds: the scripted judge in place of Apple's model, which the
    /// Simulator may not have (`scripts/build.sh grant-sim`).
    static let scriptedJudge = "-ThresholdScriptedJudge"
    /// A launch argument: every text is the facts' fallback lines, never a model's (milestone 9, C2).
    static let wordingFallback = "-ThresholdWordingFallback"

    /// The grant the sheet opens next: the one a tapped push was for, else the soonest to
    /// expire, of those not put off.
    private var nextGrant: LinkWire.GrantAsk? {
        let open = grants.filter { !putOffGrants.contains($0.request) }
        return open.first { $0.request == preferred } ?? open.first
    }

    /// Holds a grant for the sheet, unless it breaks an Always limit or was used already: then
    /// it's answered so at once, and the person isn't asked. A use of the standing Health grant
    /// runs at once, with no sheet: the person gave it once in Settings (milestone 8, C4).
    private func hold(_ ask: LinkWire.GrantAsk) async {
        if ask.grant.source == .health {
            let outcome = await healthBroker.run(ask.grant)
            log.notice("grant: the standing Health grant answered (\(outcome.kind.rawValue, privacy: .public))")
            try? await desk.answer(ask.request, grant: outcome)
            await loadGrantRecords()
            return
        }
        if let refusal = await broker.refusal(of: ask.grant) {
            log.notice("grant: answered without asking (\(refusal.rawValue, privacy: .public))")
            try? await desk.answer(ask.request, grant: .unavailable(refusal))
            return
        }
        guard await desk.isOpen(ask.request), !grants.contains(where: { $0.request == ask.request }) else { return }
        grants.append(ask)
        grants.sort { $0.expires < $1.expires }
        log.notice("grant: the Mac asks (\(ask.grant.operation.kind, privacy: .public))")
    }

    /// What the sheet shows before it's answered: whether iOS lets Threshold read the calendar,
    /// and the calendars, a switch each.
    func prepare(_ prompt: GrantPrompt) async {
        prompt.access = await calendarSource.access()
        guard prompt.access.reads else { return }
        prompt.calendars = await calendarSource.calendars()
    }

    /// Allow Once: the broker runs the grant, and the outcome goes to the Mac. The first one asks
    /// iOS: with Full Access and no calendar switched on, the sheet stays open on the switches,
    /// nothing read, until the person chooses and allows again. A grant runs once: if the answer
    /// didn't reach the Mac, Allow Once sends the same outcome again.
    func allow(_ prompt: GrantPrompt) async {
        guard !prompt.isBusy, !prompt.isEnded else { return }
        let outcome: GrantOutcome
        if let kept = prompt.outcome {
            outcome = kept
        } else {
            if prompt.access == .notDetermined {
                prompt.stage = .askingIOS
                prompt.access = await calendarSource.requestAccess()
                if prompt.access.reads {
                    prompt.calendars = await calendarSource.calendars()
                    if !prompt.calendars.isEmpty, !prompt.calendars.contains(where: calendarChoices.allows) {
                        prompt.stage = .open
                        return
                    }
                }
            }
            prompt.stage = .looking
            outcome = await broker.run(prompt.grant) { step in
                Task { @MainActor in
                    // A step heard after the run ended changes nothing.
                    guard prompt.stage == .looking || prompt.stage == .askingIOS else { return }
                    prompt.stage = step == .askingIOS ? .askingIOS : .looking
                }
            }
            prompt.outcome = outcome
            prompt.access = await calendarSource.access()
            await loadGrantRecords()
        }
        await send(prompt, outcome)
    }

    /// Don't Allow: nothing is read, and the Mac is told no.
    func deny(_ prompt: GrantPrompt) async {
        guard !prompt.isBusy, !prompt.isEnded, prompt.outcome == nil else { return }
        prompt.outcome = await broker.decline(prompt.grant)
        await loadGrantRecords()
        await send(prompt, .declined)
    }

    private func send(_ prompt: GrantPrompt, _ outcome: GrantOutcome) async {
        prompt.stage = .sending
        do {
            try await desk.answer(prompt.id, grant: outcome)
            prompt.stage = .answered
            clearNotification(for: prompt.id)
            grants.removeAll { $0.request == prompt.id }
            log.notice("grant: answered (\(outcome.kind.rawValue, privacy: .public))")
            // A date or a free time went, or none was free: the sheet says so for a moment, then closes. The link
            // times it, since a sheet's task(id:) missed the last stage (2026-12-09).
            if prompt.closesItself {
                Task {
                    try? await Task.sleep(for: .seconds(1.5))
                    close(prompt)
                }
            }
        } catch PhoneDesk.DeskError.notOpen {
            prompt.stage = .ended(prompt.ask.expires <= Date() ? .expired : .withdrawn)
            grants.removeAll { $0.request == prompt.id }
        } catch {
            prompt.stage = .failed(Self.notSent(error))
        }
    }

    /// Not Now: the grant waits on its card, and the sheet shows the next.
    func putOff(_ prompt: GrantPrompt) {
        guard granting === prompt, !prompt.isEnded, !prompt.isBusy else { return }
        putOffGrants.insert(prompt.id)
        granting = nextGrant.map(GrantPrompt.init)
    }

    /// Closes an answered or ended grant's sheet, and opens the next grant's.
    func close(_ prompt: GrantPrompt) {
        guard granting === prompt, prompt.isEnded else { return }
        granting = nextGrant.map(GrantPrompt.init)
    }

    /// Ends `ask`: it's past its expiry, and the Mac ends it too.
    func drop(_ ask: LinkWire.GrantAsk) {
        endGrant(ask.request, .expired)
        withdrawn[ask.request] = .expired
    }

    /// `request`'s grant ended unanswered: its sheet says how until it's closed.
    private func endGrant(_ request: UUID, _ ending: GrantPrompt.Ending) {
        guard grants.contains(where: { $0.request == request }) || granting?.id == request else { return }
        clearNotification(for: request)
        grants.removeAll { $0.request == request }
        guard let granting, granting.id == request, !granting.isEnded, !granting.isBusy else { return }
        granting.stage = .ended(ending)
    }

    /// The sources this iPhone offers the Mac in `Hello`: the calendar, and Health while its
    /// standing grant is on.
    private var sources: [GrantSource] {
        healthGrant?.isOn == true ? [.calendar, .health] : [.calendar]
    }

    /// Gives the standing Health grant, from Settings: iOS's Health prompt first, the first
    /// time. False if iOS's prompt failed: nothing is given then. The next `Hello` offers Health.
    func giveHealthGrant() async -> Bool {
        do {
            if await journal.needsAuthorization() { try await journal.requestAuthorization() }
        } catch {
            log.error("health: iOS's prompt failed: \(String(describing: type(of: error)), privacy: .public)")
            return false
        }
        await standing.give(.health)
        await healthGrantChanged()
        return true
    }

    /// Stops the standing Health grant: no use runs after, and the next `Hello` doesn't offer it.
    func stopHealthGrant() async {
        await standing.stop(.health)
        await healthGrantChanged()
    }

    func loadHealthGrant() async {
        healthGrant = await standing.entry(.health)
    }

    private func healthGrantChanged() async {
        let before = healthGrant?.isOn == true
        await loadHealthGrant()
        if before != (healthGrant?.isOn == true), connection != nil { connect() }
    }

    /// The broker's records of task `task`'s grants, for its card.
    func grantRecords(for task: UUID) -> [GrantRecord] {
        grantRecords.filter { $0.grant.task == task }
    }

    private func loadGrantRecords() async {
        grantRecords = await ledger.all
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

    /// The vault field `text` holds, for the composer's check as it's typed (milestone 6, item
    /// 6): the vault's digest, the check `send` runs first. Nil when it holds none, or when the
    /// digest can't be read (Send then says why).
    func held(in text: String) -> AutofillField? {
        vault.digest.current?.held(in: text)?.field
    }

    /// The task the composer replies on, from a card's Reply (milestone 7, A7): the next task
    /// typed goes on its thread. Cleared by the send, or by the composer's Don't Reply.
    var replying: UUID?

    /// Sends `text` to the Mac, typed or from the App Intent (work item 7). The phone's check
    /// comes first: a task that holds a value of any of the vault's profiles is refused here,
    /// naming the field, never the value (milestone 3, question 7). It runs on the vault's
    /// digest, so values behind Face ID are checked without it (milestone 5, item 1). Then the
    /// link has 6 seconds to come up, if it isn't, and the Mac 4 more to accept the task. A
    /// task it hasn't accepted by then is forgotten, so it never leaves later (decided
    /// 2026-12-05).
    func send(_ text: String, source: LinkWire.TaskSource, thread: UUID? = nil) async -> Sent {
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
            try await desk.submit(text, source: source, id: id, thread: thread)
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
            activities.start(id, at: phases[id] ?? TaskActivityState(phase: .reading))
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

    /// Deletes finished task `id`'s card from this iPhone (milestone 6, item 5). The Mac keeps
    /// its own record, and isn't asked for this card again.
    func delete(_ id: UUID) async {
        guard await desk.delete(id) else { return }
        tasks.removeAll { $0.id == id }
        keep()
        do {
            try store.saveDeleted(await desk.deletedCards)
            try store.forget(id)
        } catch {
            log.error("cards: the deleted card's record couldn't be written: \(String(describing: error), privacy: .public)")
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

    /// The values `ask` asks for, on `terms`, with `context`, which Face ID has evaluated: from the profile
    /// it names, and the fields it lists from the default from the default, in the ask's order.
    /// One Face ID reads both.
    func values(for ask: LinkWire.AuthorizationAsk, _ terms: ReleaseTerms, context: LAContext) throws -> [LinkWire.ReleasedValue] {
        guard let directory = vault.state?.directory else { throw VaultStore.Failure.unreadable("directory") }
        guard refusal(of: ask) == nil, ask.terms(from: terms.profile) == terms, ask.whose == nil || rows(of: ask).contains(where: { $0.profile == terms.profile }) else {
            throw VaultStore.Failure.noSuchProfile
        }
        if AutofillField.isSignIn(ask.fields) {
            return try vault.signInValues(terms.fields, of: terms.profile, context: context)
        }
        let fromDefault = Set(terms.fromDefault)
        var values = try vault.values(terms.fields.filter { !fromDefault.contains($0) }, of: terms.profile, context: context)
        if !fromDefault.isEmpty {
            values += try vault.values(terms.fromDefault, of: directory.defaultProfile, context: context)
        }
        return terms.fields.compactMap { field in values.first { $0.field == field } }
    }

    /// Signs the release of `values` for `ask` with the release key, through `context`
    /// (evaluated by Face ID), and sends it. The signature covers the ask, the profile of `terms`
    /// and the split, that the person picked it where they did, the commitment the sheet showed with what the person decided that the
    /// site's page has no place for, and the approval's time, never a value (`ReleaseProof`).
    ///
    /// A visit's release (C5) carries the note and summary the sheet showed, and the signature
    /// covers their kinds.
    func release(_ ask: LinkWire.AuthorizationAsk, _ terms: ReleaseTerms, values: [LinkWire.ReleasedValue], context: LAContext) async throws {
        guard let mac, status == .linked else { throw PhoneDesk.DeskError.notConnected }
        let kinds = ask.commitment.makes
        let content = contents[ask.request] ?? []
        guard content.map(\.kind).sorted() == kinds else { throw ContentNotReady() }
        let approvedAt = ReleaseProof.truncated(Date())
        let message = ReleaseProof.message(request: ask.request, profile: terms.profile, nonce: ask.nonce, endpoint: ask.endpoint, fields: terms.fields,
                                           fromDefault: terms.fromDefault, commitment: ask.commitment, notHeld: ask.notHeld ?? [],
                                           undecided: ask.undecided ?? [], noted: ask.noted ?? [], pick: terms.pick, beside: ask.beside?.digest, approvedAt: approvedAt)
        let signature = try keychain.signRelease(message, pairing: mac.pairing, context: context)
        try await desk.release(ask.request, profile: terms.profile, fromDefault: terms.fromDefault, approvedAt: approvedAt, signature: signature, values: values,
                               content: content)
        remove(ask.request, .sent)
        log.notice("ask: released \(values.count) value(s)\(content.isEmpty ? "" : " and \(content.count) piece(s) of your own", privacy: .public)")
    }

    /// A visit's note and summary aren't made yet: nothing is signed or sent.
    struct ContentNotReady: Error, CustomStringConvertible {
        var description: String { "Your headache journal's summary isn't ready yet." }
    }

    /// The person's own content `ask` names (milestone 8, C5), made by code from the headache
    /// journal's summary on this iPhone, for the sheet to show word for word before Face ID and
    /// the release to carry. With no summary (too few headaches, or the grant stopped), the ask
    /// is answered no.
    private func prepare(_ ask: LinkWire.AuthorizationAsk) async {
        let (outcome, summary) = await healthBroker.summary(task: ask.task)
        guard asks.contains(where: { $0.request == ask.request }) else { return }
        guard let summary else {
            log.notice("ask: the headache journal gives no summary; declined")
            keep(OwnNo(journal: outcome), for: ask.task)
            await decline(ask, reason: "the headache journal gives no summary")
            return
        }
        contents[ask.request] = summary.content(ask.commitment.makes)
    }

    /// Keeps why this iPhone answered `task`'s ask no by itself, for its card.
    private func keep(_ no: OwnNo, for task: UUID) {
        ownNoes[task] = no
        OwnNo.keep(ownNoes)
    }

    /// Answers `ask` with no. Nothing is read or signed. It's no here even when the Mac can't
    /// be told: the ask then expires there, or is answered no again when it's sent again.
    func decline(_ ask: LinkWire.AuthorizationAsk, reason: String) async {
        declined.insert(ask.request)
        remove(ask.request, .notSent)
        do {
            try await desk.decline(ask.request, reason: reason)
            log.notice("ask: declined")
        } catch {
            log.notice("ask: declined here; the Mac wasn't told: \(String(describing: error), privacy: .public)")
        }
    }

    /// Closes `review`'s sheet once it has ended, and opens the next ask's, if one is open.
    func close(_ review: ReleaseReview) {
        guard self.review === review, review.isEnded else { return }
        self.review = next.map { ReleaseReview(ask: $0, link: self) }
    }

    /// `request`'s ask is no longer open: its review, if the sheet shows it, ends as `ending`.
    private func remove(_ request: UUID, _ ending: ReleaseReview.Ending) {
        clearNotification(for: request)
        if let review, review.id == request, !review.isEnded { review.end(ending) }
        asks.removeAll { $0.request == request }
        contents[request] = nil
    }

    /// Removes the notification delivered for `request`, if one was. Once the request has ended
    /// here, a notification still standing asks again: at the Siri sitting (2026-12-09), one
    /// asked "Go on without a size?" after the person had said so to Siri.
    private func clearNotification(for request: UUID) {
        Task {
            let center = UNUserNotificationCenter.current()
            let stale = await center.deliveredNotifications().filter {
                PushSummary.request(in: $0.request.content.userInfo) == request
            }.map(\.request.identifier)
            guard !stale.isEmpty else { return }
            center.removeDeliveredNotifications(withIdentifiers: stale)
            log.notice("push: \(stale.count) notification(s) removed, their request ended")
        }
    }

    /// Answers `question` with no: the run stops before its room.
    func decline(_ question: LinkWire.DrawQuestion, reason: String) async throws {
        try await desk.decline(question.request, reason: reason)
        endQuestion(question.request, nil)
        log.notice("question: declined")
    }

    /// Ends `ask`: it's past its expiry, and the Mac closes it too.
    func drop(_ ask: LinkWire.AuthorizationAsk) {
        remove(ask.request, .expired)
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

extension Commitment {
    /// What this iPhone makes for the commitment's site (milestone 8, C5), each kind once: since
    /// dialect 5, the signed commitment's own `made` (milestone 9, C2).
    var makes: [ReleaseContentKind] { Set(made.map(\.made)).sorted() }
}
