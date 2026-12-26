import AppIntents
import Fields
import Household
import Link
import LocalAuthentication
import notify
import os
import SwiftUI
import UserNotifications
#if DEBUG && targetEnvironment(simulator)
import Scanning
import Vision
#endif
import Wording

/// Threshold for iPhone: the person's only surface. Task input and the card list (work item
/// 7), pairing with the Mac (item 4) over the link (item 3), and the Mac's asks, answered with
/// Face ID (item 6). Tasks also come from the App Intent, through the same link.
@main
struct ThresholdApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate
    @Environment(\.scenePhase) private var phase

    private var link: PhoneLink { delegate.link }

    init() {
        #if DEBUG
        VaultCheck.runIfAsked()
        // The journal's seed and delete: the Simulator's, and the person's iPhone at the sitting
        // (decision 8).
        JournalSeed.runIfAsked()
        #endif
        #if DEBUG && targetEnvironment(simulator)
        CalendarSeed.runIfAsked()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environment(link)
                .task(id: link.isPaired) {
                    if link.isPaired, !Self.harnessed { await delegate.enablePush() }
                }
                #if DEBUG && targetEnvironment(simulator)
                .task { await PairSim.runIfAsked(link) }
                #endif
                #if DEBUG
                .task { await TaskDrive.runIfAsked(link) }
                #endif
        }
        .onChange(of: phase, initial: true) { _, phase in
            switch phase {
            case .active: link.resume()
            case .background: link.background()
            default: break
            }
        }
    }
}

extension ThresholdApp {
    /// Launched by a Simulator harness or the UI tests, which answer no notification prompt: a
    /// Debug build on the Simulator is only ever theirs, and none of them takes the Mac's push.
    /// Its arguments can't say so: the first launch after an install can lose them, and an alert
    /// left up covers the next run's sheets, so it hides their lines from the screen's check
    /// (milestone 9, C2: the Simulator's log put the asks in short launches as the seed ran).
    static var harnessed: Bool {
        #if DEBUG && targetEnvironment(simulator)
        true
        #else
        false
        #endif
    }
}

/// Push (work item 6): the APNs token goes to the Mac in `Hello`, and a tapped notification
/// opens the app, which fetches the open ask over the link. While the app is open and linked,
/// the ask comes over the link, so no banner shows.
@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate {
    let link = PhoneLink.shared
    private let log = Logger(subsystem: "moon.Threshold", category: "push")

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    /// Asks once for alerts, then registers for the token, at each launch while paired.
    func enablePush() async {
        do {
            let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            log.notice("push: alerts \(granted ? "allowed" : "not allowed", privacy: .public)")
        } catch {
            log.error("push: no answer on alerts: \(String(describing: error), privacy: .public)")
        }
        UIApplication.shared.registerForRemoteNotifications()
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        // The token itself is never logged.
        log.notice("push: registered (\(deviceToken.count) bytes)")
        link.pushToken = deviceToken
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        log.error("push: not registered: \(String(describing: error), privacy: .public)")
    }
}

extension AppDelegate: @MainActor UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        link.status == .linked ? [] : [.banner, .sound]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        // The tap opened the app: the link connects, and the Mac sends its open asks and
        // questions again. The sheet shows the one the push was for first (milestone 6).
        if let request = PushSummary.request(in: response.notification.request.content.userInfo) {
            link.prefer(request)
        }
        link.resume()
    }
}

struct HomeView: View {
    @Environment(PhoneLink.self) private var link
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        NavigationStack {
            // The cards above, the composer below (milestone 6, item 6): the scroll starts at
            // the bottom, by the newest card, and stays there as cards come.
            ScrollView {
                Cards()
            }
            .swipeActionsContainer()
            .defaultScrollAnchor(.bottom)
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
            .scrollDismissesKeyboard(.interactively)
            .background(Color(.systemGroupedBackground))
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Composer()
            }
            .navigationTitle("Threshold")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        SettingsView()
                    } label: {
                        Label("Settings", systemImage: "gearshape")
                    }
                }
            }
        }
        // Swiping an ended release sheet away closes it, as Done does; an open one can't be.
        .sheet(item: Binding(get: { link.prompt }, set: { shown in
            // Swiping a question away is Not Now; an ended one closes.
            guard shown == nil, let prompt = link.prompt else { return }
            switch prompt {
            case .release(let review): link.close(review)
            case .question(let question): question.isEnded ? link.close(question) : link.putOff(question)
            case .grant(let grant): grant.isEnded ? link.close(grant) : link.putOff(grant)
            case .choice(let choice): choice.isEnded ? link.close(choice) : link.putOff(choice)
            case .boxes(let boxes): boxes.isEnded ? link.close(boxes) : link.putOff(boxes)
            }
        })) { prompt in
            switch prompt {
            case .release(let review): ReleaseSheet(review: review)
            case .question(let question): QuestionSheet(prompt: question, fullHeight: size.isAccessibilitySize)
            case .grant(let grant): GrantSheet(prompt: grant)
            case .choice(let choice): ChoiceSheet(prompt: choice, fullHeight: size.isAccessibilitySize)
            case .boxes(let boxes): BoxSheet(prompt: boxes, fullHeight: size.isAccessibilitySize)
            }
        }
    }
}

/// Pairing with the Mac, and the link's state.
struct SettingsView: View {
    @Environment(PhoneLink.self) private var link
    @State private var pairing = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Mac") {
                    if let name = link.mac?.name { Text(verbatim: name) } else { Text("Not paired") }
                }
                if link.isPaired {
                    LabeledContent("Link") { Text(status) }
                }
                Button(link.isPaired ? "Pair Again" : "Pair with your Mac", systemImage: "qrcode.viewfinder") {
                    pairing = true
                }
            } header: {
                Text("Pairing")
            } footer: {
                Text(link.isPaired
                     ? "Pairing again replaces this Mac's pairing, and this iPhone's old certificate stops working."
                     : "Open Threshold on your Mac to show its pairing code, then scan it here.")
            }
            VaultSection()
            SourcesSection()
            Section {
                ShortcutsLink()
            } header: {
                Text("Siri and Shortcuts")
            } footer: {
                Text("To send a task with Siri, find Threshold in the Shortcuts app and turn on its Siri switch, then say “Give Threshold a task”. Tasks are sent only while your iPhone is on your home network.")
            }
            ChecksSection(lines: link.checks)
        }
        .navigationTitle("Settings")
        .sheet(isPresented: $pairing) {
            PairingSheet()
        }
    }

    private var status: LocalizedStringResource {
        switch link.status {
        case .unpaired: "Not paired"
        case .connecting: "Connecting…"
        case .linked: "Linked"
        case .unreachable: "Can't reach your Mac"
        }
    }
}

#if DEBUG
/// `scripts/build.sh vault-check`: launched with `-ThresholdVaultCheck`, the app runs the
/// vault's checks (`VaultChecks`, milestone 5 item 1) on this device's Keychain under the
/// checks' own services, prints one `VAULTCHECK` line each, and exits before the link or the
/// person's vault opens. No line holds a value. Debug builds only.
enum VaultCheck {
    static let argument = "-ThresholdVaultCheck"

    static func runIfAsked() {
        guard ProcessInfo.processInfo.arguments.contains(argument) else { return }
        func say(_ line: String) {
            print("VAULTCHECK \(line)")
            fflush(stdout)
        }
        let passed = VaultChecks.run(Vault(), faceState: Vault.faceState(), say: say)
        say(passed ? "passed" : "failed")
        exit(passed ? 0 : 1)
    }
}
#endif

#if DEBUG && targetEnvironment(simulator)
/// `scripts/build.sh pair-sim`: launched with `-ThresholdPairSim` and a payload from
/// `threshold-dev link serve --test --enroll`, the app pairs, prints the result and the checks
/// on stdout, one `PAIRSIM` line each, and exits. Before it pairs, it writes a context entry,
/// and after, it checks pairing kept it and wrote the seed again (milestone 5, item 1); the
/// script launches it with the household seeded. Simulator Debug builds only.
@MainActor
enum PairSim {
    static let argument = "-ThresholdPairSim"

    static func runIfAsked(_ link: PhoneLink) async {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: argument), arguments.indices.contains(index + 1) else { return }
        func say(_ line: String) {
            print("PAIRSIM \(line)")
            fflush(stdout)
        }
        // Grant-sim for Health (milestone 8, C4): the standing grant on before pairing, so the
        // first Hello offers Health. iOS's Health prompt was answered by the journal's seed.
        if GrantSim.asked, GrantSim.health {
            let given = await link.giveHealthGrant()
            print("GRANTSIM \(given ? "the standing Health grant is on" : "FAIL the standing Health grant couldn't be given")")
            fflush(stdout)
        }
        // Auth-sim's visit (milestone 8, C5) and task-sim's tasks (C7's rehearsal): the standing
        // grant on, so the phone makes the note and summary from the seeded journal.
        if AuthSim.mode != nil || TaskSim.count != nil, arguments.contains(AuthSim.healthArgument) {
            let given = await link.giveHealthGrant()
            print("\(AuthSim.mode != nil ? "AUTHSIM" : "TASKSIM") \(given ? "PASS the standing Health grant is on" : "FAIL the standing Health grant couldn't be given")")
            fflush(stdout)
        }
        do {
            let payload = try PairingPayload.parse(arguments[index + 1])
            let before = link.mac
            let written = ContextEntry(text: "Pair-sim wrote this before pairing.")
            try link.vault.save(written)
            say("pairing\(before == nil ? "" : " again")")
            await link.pair(payload)
            switch link.pairing {
            case .paired:
                say("PASS paired, and the record is kept")
                let state = link.vault.state
                let kept = state?.context.contains { $0.id == written.id && $0.origin == .written } == true
                let seeded = SyntheticHousehold.entries(.household).allSatisfy { entry in state?.context.contains { $0.id == entry.id } == true }
                let profiles = state?.directory.profiles.count ?? 0
                let fields = state?.defaultFields.count ?? 0
                say("\(kept && seeded && profiles >= 3 && fields == 23 ? "PASS" : "FAIL") pairing kept the written entry, wrote the household's seed again, and holds \(profiles) profiles, the default with \(fields) fields")
            case .failed(let why):
                say("FAIL pairing: \(why)")
                if let before {
                    let kept = link.mac == before && (try? PhoneKeychain().identity(leaf: before.leaf)) != nil
                    say("\(kept ? "PASS" : "FAIL") the pairing before \(kept ? "is" : "isn't") kept, with its identity")
                }
            case .idle, .pairing:
                say("FAIL pairing didn't finish")
            }
            link.checks.forEach(say)
            try? link.vault.removeEntry(written.id)
        } catch {
            say("FAIL the payload or the vault: \(error)")
        }
        if link.pairing == .paired, let mode = AuthSim.mode {
            await AuthSim.run(link, mode: mode)
        } else if link.pairing == .paired, GrantSim.asked {
            await GrantSim.run(link)
        } else if link.pairing == .paired, let count = TaskSim.count {
            await TaskSim.run(link, count: count)
        }
        say("done")
        exit(0)
    }
}

/// `scripts/build.sh auth-sim`: with `-ThresholdAuthSim approve|decline|nomatch` beside
/// `-ThresholdPairSim`, the app pairs with `threshold-dev link serve --test --enroll --ask`,
/// waits for its ask, and answers it through the sheet's review as the person would. It
/// prints `AUTHSIM` lines, never a value. `AWAIT match|nomatch` asks the script for a
/// simulated Face ID, and `SHOT` for a screenshot of the sheet.
@MainActor
enum AuthSim {
    static let argument = "-ThresholdAuthSim"
    /// With a visit's round (milestone 8, C5): the standing Health grant given before pairing.
    static let healthArgument = "-ThresholdAuthSimHealth"

    enum Mode: String {
        /// Show Details, then Send inside the 30 s: one Face ID.
        case approve
        /// Approve with Face ID straight away: one tap, one Face ID, nothing shown.
        case send
        /// Show Details, then Send past the 30 s: Face ID asks again.
        case late
        case decline
        case nomatch
        /// A cinema's showtimes (milestone 8, C6): the journal's marks checked on this iPhone, and
        /// the pick sent alone. No Face ID.
        case pick
        /// Every development site's commitment in turn, then the probe's bid (milestone 9, C2):
        /// each as `send`, on one pairing.
        case sites
    }

    /// With a pick round: the rows the journal's labels mark, and the row to pick, by id.
    static func value(after name: String) -> String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: name), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }

    static var mode: Mode? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: argument), arguments.indices.contains(index + 1) else { return nil }
        return Mode(rawValue: arguments[index + 1])
    }

    static func run(_ link: PhoneLink, mode: Mode) async {
        func say(_ line: String) {
            print("AUTHSIM \(line)")
            fflush(stdout)
        }
        func check(_ passed: Bool, _ line: String) {
            say("\(passed ? "PASS" : "FAIL") \(line)")
        }
        if mode == .pick {
            await pick(link, say: say, check: check)
            try? await Task.sleep(for: .seconds(1))
            return
        }
        let order = readOrder()
        check(order.before && order.after,
              "a task's context read is kept whichever comes first: before its first card \(order.before ? "on the entry the card makes" : "LOST"), after it \(order.after ? "on the entry" : "LOST")")
        // The Simulator boots cold for each run, and its Face ID UI service starts on the first
        // Face ID. On a loaded Mac that start missed coreauthd's 5 s watchdog (LAError -1000, "UI
        // activation timed out", 2026-12-15). One Face ID before the round brings the service up.
        // It reads nothing, and the review's own prompts are counted apart: any extra one fails.
        say("AWAIT match")
        do {
            try await LAContext().evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: "Auth-sim brings Face ID up before the round")
            say("the warm-up Face ID matched: Face ID's UI is up before the round")
        } catch {
            say("the warm-up Face ID ended with \((error as NSError).code): Face ID's UI was started before the round")
        }
        if mode == .sites {
            // Every development site's commitment in turn, then the probe's bid (milestone 9,
            // C2): each sent as `send` sends it, until no question comes for a minute.
            var last: UUID?
            var asked = 0
            var sheet = TaskSim.WordsTally()
            // The first waits while the Mac walks the sites; the rest come one after another.
            while case .done(let request, let site, let words) = await one(link, mode: .send, after: last, ends: asked > 0, within: asked > 0 ? 60 : 600,
                                                                           say: say, check: check) {
                last = request
                asked += 1
                sheet.count(words, site: site)
            }
            say("answered \(asked) ask(s), one after another")
            // Per surface, counts and sites only (C2): this round shows the sheet alone.
            say("words, the sheet: \(sheet.line)")
        } else {
            _ = await one(link, mode: mode, after: nil, ends: false, within: 60, say: say, check: check)
        }
        try? await Task.sleep(for: .seconds(1))
    }

    /// How one ask went: sent or answered (by its request, with its site and whether its words
    /// passed C1's check, fell back to the facts' own lines, or neither), none came, or a check
    /// stopped it.
    enum Round {
        case done(UUID, site: String, words: Bool?)
        case none
        case stopped
    }

    /// One ask, from the draw's question to its end, answered as `mode` says. `after`: the ask
    /// before it, on the same sheet. `ends`: no question `within` seconds is the end, not a
    /// failure.
    /// A task's context read and its first card in both orders, each on no entries yet
    /// (milestone 9, C2): the entry keeps the read either way, and nothing stays held.
    static func readOrder() -> (before: Bool, after: Bool) {
        let id = UUID(), read = Date(timeIntervalSince1970: 1_000), card = LinkWire.Card(id: id, revision: 1, state: .accepted)
        var tasks: [TaskEntry] = [], held: [UUID: Date] = [:]
        TaskEntry.noteRead(id, at: read, in: &tasks, held: &held)
        TaskEntry.apply(card, at: Date(), to: &tasks, held: &held)
        let before = tasks.count == 1 && tasks[0].contextRead == read && held.isEmpty
        tasks = []
        held = [:]
        TaskEntry.apply(card, at: Date(), to: &tasks, held: &held)
        TaskEntry.noteRead(id, at: read, in: &tasks, held: &held)
        let after = tasks.count == 1 && tasks[0].contextRead == read && held.isEmpty
        return (before, after)
    }

    private static func one(_ link: PhoneLink, mode: Mode, after: UUID?, ends: Bool, within: Int, say: (String) -> Void,
                            check: (Bool, String) -> Void) async -> Round {
        // The draw's question first (milestone 5, item 2): Don't for the entry.
        guard let question = await wait(seconds: within, for: { link.questions.first }) else {
            if !ends { say("FAIL no question came within \(within) seconds") }
            return ends ? .none : .stopped
        }
        let labels = link.vault.labels
        let studio = labels.first { $0.value == "Studio" }?.key, standard = link.vault.state?.directory.defaultProfile
        // The sheet takes the question once the ask before it has shown how it ended: in the
        // every-site round the next question comes at once (milestone 9, C2).
        let onSheet = await wait(seconds: 5, for: { link.prompt?.id == question.request ? true : nil }) ?? false
        check(question.sensitive.count == 1 && onSheet, "the question came, asking about \(question.sensitive.count) entry, and the sheet shows it")
        do {
            try await link.answer(question, DrawAnswer())
            check(link.questions.isEmpty, "answered: Don't for the entry")
        } catch {
            say("FAIL the answer wasn't sent: \(error)")
            return .stopped
        }
        guard let review = await wait(seconds: 60, for: { link.review.flatMap { $0.id == after ? nil : $0 } }) else {
            say("FAIL no ask came within a minute")
            return .stopped
        }
        check(true, "the ask came, for \(review.ask.fields.count) field(s), and the sheet shows it")
        check(link.task(of: review.ask) != nil, "the sheet names the task, from its card")
        // What it commits to, before Face ID (2026-12-08; milestone 9, C2): the sheet's words, read
        // off the screen itself, so it's the sheet that shows them, and checked again here by C1's
        // own rule (every fact shown once, nothing invented), or the facts' "label: value" lines.
        // Nothing here knows what the task is.
        let commitment = review.ask.commitment
        let request = review.wordingRequest
        guard let words = await wait(seconds: 10, for: { review.words }) else {
            say("FAIL the sheet's words didn't show within 10 seconds")
            return .stopped
        }
        let shownAs = TaskSim.shown(words, request, moment: .approve)
        let passes = shownAs == true, fallback = shownAs == false
        // The sheet as the person reads it, up and still: its words can be ready before the
        // question's sheet has gone and this one has come up, and a look then reads a sheet still
        // on its way (milestone 9, C2: screenshots a moment later read every line OCR missed).
        let waited = await settled(link, review.id, seconds: 5)
        let screen = await screenText()
        func squashed(_ text: String) -> String { text.lowercased().filter { !$0.isWhitespace } }
        // Letters and digits only: OCR without language correction can read a sentence's last
        // full stop as a comma, and that is still the line shown.
        func letters(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }
        // What was chosen for the person (C3) is on rows of its own under the lines: each its
        // label and value, with the mark.
        func rows(_ places: [Int], _ mark: String) -> [String] { places.flatMap { [commitment.facts[$0].label, Rendering().value(commitment.facts[$0]), mark] } }
        let marked = rows(review.undecided, String(localized: "chosen for you")) + rows(review.noted, String(localized: "Your note"))
        let shown = [review.title ?? words.title] + words.lines + marked
        // Each line as shown, or but for OCR's look-alike glyphs (ScreenRead: a capital I and a
        // small l, the digit 0 and the letter O), each such line named with its class.
        func reads(_ text: String) -> [ScreenRead.Match] { shown.map { ScreenRead.match($0, in: text) } }
        // A sheet taller than the screen is read as the person reads it, scrolling; the lines OCR
        // still misses are named by their place, never their words.
        var matches = reads(screen)
        let first = matches.indices.filter { matches[$0] == .missing }
        var scrolled = false
        if !first.isEmpty, sheetScrolls() { matches = reads(await scrolledText()); scrolled = true }
        let missing = matches.indices.filter { matches[$0] == .missing }
        let alike = matches.indices.compactMap { place -> String? in
            guard case .alike(let folds) = matches[place] else { return nil }
            return "line \(place + 1) through \(folds.sorted().map(\.rawValue).joined(separator: " with "))"
        }
        let arrival = waited.map { $0 < 0.2 ? "was up" : "came up after \(String(format: "%.1f", $0)) s" } ?? "never came up and stilled"
        // A line missed, in counts: how many of its letters OCR read as a prefix, how many are
        // letters outside ASCII (a look-alike in the text itself), and whether the screen shows an
        // ellipsis (the line cut short where it's drawn).
        func reading(_ place: Int) -> String {
            let line = Array(letters(shown[place])), read = letters(screen)
            var prefix = 0
            while prefix < line.count, read.contains(String(line[0...prefix])) { prefix += 1 }
            let foreign = shown[place].unicodeScalars.filter { !$0.isASCII && CharacterSet.letters.contains($0) }.count
            return "line \(place + 1): its first \(prefix) of \(line.count) letters read, \(foreign) outside ASCII"
        }
        let short = missing.isEmpty ? "" : ", not line(s) \(missing.map { $0 + 1 }) (\(missing.map(reading).joined(separator: "; ")); an ellipsis on the screen: \(screen.contains("…") || screen.contains("...")); in front: \(UIApplication.shared.applicationState == .active), lines hidden there: \(review.hidesLines))"
        check(review.stage == .waiting && !commitment.facts.isEmpty && (passes || fallback) && waited != nil && missing.isEmpty,
              "before Face ID, the screen shows the sheet's words for \(commitment.facts.count) facts: \(passes ? "a text that passes the check" : fallback ? "the facts' own lines" : "a text that FAILS the check"), OCR read \(shown.count - missing.count) of its \(shown.count) lines\(alike.isEmpty ? "" : " (\(alike.joined(separator: "; ")))")\(scrolled ? " scrolling the sheet (its first screen \(shown.count - first.count))" : "")\(short); the sheet \(arrival)")
        // Each site's sheet as it arrives, for the design review's contact sheet.
        await shot("arrived-\(review.host)", say: say)
        if review.carriesContent {
            // A visit (milestone 8, C5; DESIGN-Outline 8.2): the note word for word and the
            // summary's lines, made here from the journal, on the screen before Face ID.
            let content = await wait(seconds: 20, for: { review.content })
            check(content?.map(\.kind) == review.ask.commitment.makes && link.refusal(of: review.ask) == nil,
                  "the phone made \(content?.count ?? 0) of the ask's \(review.ask.commitment.makes.count) piece(s) of the person's own from the journal, and its check passes")
            // The sheet runs past the screen: scrolled half a page at a time, as the person scrolls.
            let shownNow = await scrolledText()
            let note = content?.first { $0.kind == .note }.map { letters(shownNow).contains(letters($0.text)) } ?? false
            let lines = content?.first { $0.kind == .summary }?.text.split(separator: "\n").dropFirst().map(String.init) ?? []
            let read = lines.filter { letters(shownNow).contains(letters($0)) }.count
            check(note && !lines.isEmpty && read == lines.count,
                  "before Face ID, the sheet shows the note word for word (\(note ? "read" : "NOT read")) and \(read) of the summary's \(lines.count) lines")
            let approve = shownNow.contains("approvewithface"), dont = shownNow.contains("tapprove"), footer = shownNow.contains("neversawthissite")
            check(approve && dont && footer,
                  "the sheet offers Approve with Face ID (\(approve ? "read" : "NOT read")) and Don't Approve (\(dont ? "read" : "NOT read")), and says the agent never saw the site or the journal (\(footer ? "read" : "NOT read"))")
            await shot("content-\(review.host)", say: say)
        }
        if review.isSignIn {
            // A sign-in (milestone 8, C3): from the sign-ins compartment's entry for the site, its
            // fields alone; the account is said only after Face ID, and the agent never sees the site.
            let entry = review.ask.profile.flatMap { link.vault.state?.directory.signIn($0) }
            check(entry?.origin == review.ask.endpoint && review.ask.fromDefault.isEmpty && review.rows.isEmpty && Set(review.ask.fields).isSubset(of: AutofillField.signIn)
                    && link.refusal(of: review.ask) == nil,
                  "the ask names the sign-ins entry for \(review.host), with \(review.ask.fields.count) of its fields, and this iPhone's check passes")
            check(squashed(screen).contains("afterfaceid") && squashed(screen).contains("approvewithfaceid") && squashed(screen).contains("tapprove") && squashed(screen).contains("neverseesthissite"),
                  "before Face ID, the sheet says the account comes after Face ID, offers Approve with Face ID and Don't Approve, and says the agent never sees the site")
        } else if review.ask.whose == nil {
            check(review.ask.fields.isEmpty && review.ask.profile == standard && link.refusal(of: review.ask) == nil,
                  "the site asks for none of the person's details, so there's nobody's to choose, and this iPhone's check passes")
        } else {
            // Whose details (milestone 9): the default's suggested, or nobody's, and Studio picked here,
            // but in the late round, which leaves the suggestion as it is.
            let sure = review.ask.profile != nil
            check((sure ? review.ask.profile == standard && review.ready : review.ask.label == nil && !review.ready)
                    && review.rows.count == labels.count && link.refusal(of: review.ask) == nil,
                  "the ask suggests \(sure ? "the default's details" : "nobody's, and Approve waits"), with \(review.rows.count) to choose among, and this iPhone's check of each split passes")
            if mode == .late {
                check(review.whose == standard && review.terms != nil && review.terms?.pick == nil, "left as suggested, so the release says nobody picked")
            } else {
                if let studio { review.choose(studio) }
                check(review.whose == studio && review.stage == .waiting && review.ready && review.terms?.pick == Authorization.Pick(suggested: review.ask.profile),
                      "picked Studio's instead: \(review.terms?.fields.count ?? 0) field(s), \(review.terms?.fromDefault.count ?? 0) of them from the default, and Approve is on")
            }
        }
        let entry = link.tasks.first { $0.id == review.ask.task }
        // The card's draw line: how many stayed depends on what this Simulator's vault holds
        // (pair-sim's own entry may still be there when the context is read).
        let line = entry?.card?.draw
        // The phone notes the read once its grant has gone, and the Mac can ask before that send
        // returns: wait for it as the App Intent does.
        let contextKept = await link.contextRead(of: review.ask.task, within: .seconds(5))
        check(line != nil && line?.profile == (review.isSignIn ? standard : review.ask.profile) && (line?.stayed ?? 0) > 0 && contextKept,
              "the card's draw is sure of \(line?.profile == nil ? "nobody" : line?.profile == standard ? "the default" : "another"), \(line?.stayed ?? 0) stayed, and the phone \(contextKept ? "kept" : "didn't keep") when the context was read")
        switch mode {
        case .approve:
            await shot("arrived", say: say)
            try? await Task.sleep(for: .seconds(2))
            say("AWAIT match")
            await review.review()
            guard case .reviewing(let values) = review.stage else {
                say("FAIL Face ID didn't show the values: \(review.stage)")
                return .stopped
            }
            check(Set(values.map(\.field)) == Set(review.terms?.fields ?? []), "Face ID matched, and the sheet shows a value for each field asked for")
            let card = values.first { $0.field == .ccNumber }.map { $0.value.shown(as: .ccNumber) }
            check(card.map { $0.hasPrefix("•••• ") && $0.count == 9 } ?? true, "the card number shows as its last four digits only")
            let cover = await covered(review, values)
            check(cover.front > 0 && cover.away == 0,
                  "the sheet hides its values while the app isn't in front: OCR of its fields rendered in front read \(cover.front) of \(values.count) values, and rendered inactive or in the background read \(cover.away)")
            await shot("reviewing", say: say)
            try? await Task.sleep(for: .seconds(3))
            await review.release()
            if review.stage == .ended(.sent) { await shot("sent", say: say) }
            check(review.stage == .ended(.sent) && review.prompts == 1,
                  "Approve signed and sent the values within the Face ID's \(Int(ReleaseWindow.reuse)) seconds, with \(review.prompts) Face ID in all")
            check(review.asked?.contains(review.host) == true, "Face ID's reason names the site by its address")
            let cleared = await wait(seconds: 20, for: { link.cleared?.request == review.id ? link.cleared : nil })
            check(cleared != nil, "the Mac checked the release and cleared it\(cleared.map { " after \($0.heldMilliseconds) ms" } ?? "")")
        case .send:
            say("AWAIT match")
            await review.release()
            check(review.stage == .ended(.sent) && review.prompts == 1,
                  "Approve with Face ID, one tap: \(review.prompts) Face ID, and the values were read, signed and sent without being shown\(review.stage == .ended(.sent) ? "" : " (the sheet: \(stageName(review.stage)))")")
            if review.isSignIn {
                // The account, said after Face ID; the value itself is never printed.
                check(review.signedInAs != nil, "after Face ID, the sheet knows the account it signed in as")
                await shot("sent-signIn", say: say)
            }
            check(review.asked?.contains(review.host) == true, "Face ID's reason names the site by its address")
            let cleared = await wait(seconds: 20, for: { link.cleared?.request == review.id ? link.cleared : nil })
            check(cleared != nil, "the Mac checked the release and cleared it\(cleared.map { " after \($0.heldMilliseconds) ms" } ?? "")")
        case .late:
            say("AWAIT match")
            await review.review()
            guard case .reviewing = review.stage else {
                say("FAIL Face ID didn't show the values: \(review.stage)")
                return .stopped
            }
            let inside = await screenText()
            check(!inside.contains("approvewithfaceid"), "inside the \(Int(ReleaseWindow.reuse)) seconds, the button says Approve, without Face ID")
            try? await Task.sleep(for: .seconds(ReleaseWindow.reuse + 1))
            let past = await screenText()
            check(past.contains("approvewithfaceid"), "past them, it says Approve with Face ID")
            say("AWAIT match")
            await review.release()
            check(review.stage == .ended(.sent) && review.prompts == 2,
                  "past the \(Int(ReleaseWindow.reuse)) seconds, Send asked for Face ID again (\(review.prompts) in all), then signed and sent")
            check(review.asked?.contains(review.host) == true, "Face ID's reason names the site by its address")
            let cleared = await wait(seconds: 20, for: { link.cleared?.request == review.id ? link.cleared : nil })
            check(cleared != nil, "the Mac checked the release and cleared it\(cleared.map { " after \($0.heldMilliseconds) ms" } ?? "")")
        case .decline:
            await review.decline()
            check(review.stage == .ended(.notSent), "Don't Approve sent no, with nothing read or signed")
        case .nomatch:
            say("AWAIT nomatch")
            let checking = Task { await review.review() }
            // The Simulator's non-match waits until the prompt is stopped (probe 3).
            try? await Task.sleep(for: .seconds(6))
            check(review.stage == .checking, "Face ID didn't match, and the sheet waits with nothing read")
            review.finish()
            await checking.value
            check(review.stage == .waiting, "stopping the prompt leaves the sheet at Review, with nothing read")
            await review.decline()
            check(review.stage == .ended(.notSent), "Don't Approve sent no after the failed Face ID")
        case .pick, .sites:
            break
        }
        return .done(review.id, site: review.site, words: shownAs)
    }

    /// A cinema's showtimes (C6): up to twelve rows, each from the cinema's own records; the
    /// trigger check marks them from the seeded journal on this iPhone, as the journal's labels
    /// say (`-ThresholdAuthSimMarks`); the sheet shows them grouped by site with the marks'
    /// word; the pick (`-ThresholdAuthSimPick`) goes back alone, and the card's line counts the
    /// marked showtimes from this iPhone's own log. Each line names counts, never a mark's row.
    private static func pick(_ link: PhoneLink, say: (String) -> Void, check: (Bool, String) -> Void) async {
        guard let choice = await wait(seconds: 60, for: { link.choices.first }) else {
            say("FAIL no choice came within a minute")
            return
        }
        let advised = choice.options.filter { !$0.advisories.isEmpty }.count
        check(link.healthGrant?.isOn == true && advised > 0 && choice.options.count > 3,
              "the choice came, more than dialect 3's three rows: \(choice.options.count) rows, \(advised) with advisories, the standing Health grant on")
        guard let marks = await wait(seconds: 30, for: { link.marks[choice.request] }) else {
            say("FAIL the journal's trigger check didn't finish within 30 seconds")
            return
        }
        let labels = Set((value(after: "-ThresholdAuthSimMarks") ?? "").split(separator: ",").map(String.init))
        let journal = Set(marks.filter { $0.value.contains { $0.basis == .journal } }.keys)
        let might = marks.filter { $0.value.contains { $0.basis == .might } }.count
        check(!labels.isEmpty && journal == labels,
              "the phone's trigger check marked \(journal.count) of \(choice.options.count) rows Journal on this iPhone, the journal's labels' \(labels.count) exactly (\(might) Might)")
        // What a mark's tap shows (the row's `why`): the site's own advisory, and the journal's
        // migraines in a count. The line names neither.
        let explained = marks.flatMap { id, marks in
            let advisories = choice.options.first { $0.id == id }?.advisories ?? []
            return marks.map { String(AttributedString(localized: OptionRow.why($0, advisories: advisories)).characters) }
        }
        let named = explained.filter { line in
            line.hasPrefix("The site notes ") && line.contains(" migraine") && (line.contains("flashing lights") || line.contains("3D") || line.contains("very loud sound"))
        }.count
        check(!explained.isEmpty && named == explained.count,
              "each mark's tap explains it: \(named) of \(explained.count) explanation(s) name the site's advisory and count the journal's migraines")
        check(link.prompt?.id == choice.request, "the sheet shows the choice")
        let screen = await scrolledText()
        // What the rows say in words beside their names (a cinema's site and genre), longer than
        // three letters: OCR misreads a "2D".
        let said = Set(choice.options.flatMap { $0.facts.dropFirst().compactMap(\.value.words) }.filter { $0.count > 3 })
        let read = said.filter { screen.contains($0.lowercased().filter { !$0.isWhitespace }) }.count
        check(!said.isEmpty && read == said.count, "each row shows what its facts say in words (C2): OCR read \(read) of \(said.count)")
        check(screen.contains("journal"), "the sheet shows the marks' word, Journal, beside the marked rows")
        let fromJournal = screen.contains("markscomefromyourheadachejournal"), pickAlone = screen.contains("onlyyourpickgoestoyourmac")
        check(fromJournal && pickAlone,
              "the sheet's footer says the marks come from the journal on this iPhone (\(fromJournal ? "read" : "not read")), and only the pick goes to the Mac (\(pickAlone ? "read" : "not read"))")
        await shot("showtimes", say: say)
        await scrolledToEnd { await shot("showtimes-end", say: say) }
        guard let pick = value(after: "-ThresholdAuthSimPick"), let prompt = link.choosing, prompt.id == choice.request,
              choice.options.contains(where: { $0.id == pick }) else {
            say("FAIL no row to pick")
            return
        }
        await link.choose(prompt, pick)
        check(link.choices.isEmpty && link.marks[choice.request] == nil, "the pick was sent alone, and the marks went with the choice, never sent")
        // As Text draws it: the inflection applied.
        let lines = GrantWords.lines(link.grantRecords(for: choice.task)).map { String(AttributedString(localized: $0).characters) }
        check(lines == ["Your headache journal marked \(labels.count) options. Nothing left your iPhone."],
              "the card's journal line comes from this iPhone's own log: \(lines.count) line(s), the marked options counted")
    }

    /// Asks the script for a screenshot of the sheet as it is now (`SHOT <stage>`) and waits
    /// until the script says it's taken, up to 20 seconds. A Face ID asked while the Simulator
    /// captures its screen missed its 5 seconds to bring up its UI (LAError -1000, "UI activation
    /// timed out"), so nothing goes on until the capture is done.
    private static func shot(_ stage: String, say: (String) -> Void) async {
        let taken = OSAllocatedUnfairLock(initialState: false)
        var token: Int32 = 0
        notify_register_dispatch(shotTaken, &token, .main) { _ in taken.withLock { $0 = true } }
        defer { notify_cancel(token) }
        say("SHOT \(stage)")
        for _ in 0..<80 where !taken.withLock({ $0 }) {
            try? await Task.sleep(for: .milliseconds(250))
        }
        if !taken.withLock({ $0 }) { say("FAIL the script didn't say the screenshot of \(stage) was taken within 20 s") }
    }

    /// The Darwin notification the script posts once a screenshot is taken.
    static let shotTaken = "moon.Threshold.authsim.shot"

    /// The sheet's stage by name, never the values a review holds.
    private static func stageName(_ stage: ReleaseReview.Stage) -> String {
        switch stage {
        case .waiting: "waiting"
        case .checking: "checking"
        case .reviewing: "reviewing"
        case .sending: "sending"
        case .failed(let why): "failed: \(why)"
        case .ended(let ending): "ended \(ending)"
        }
    }

    /// The controller on top: the presented sheet, or the window's root when none is up.
    private static func presented() -> UIViewController? {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).filter { !$0.isHidden }
        var presented = windows.compactMap(\.rootViewController).first
        while let next = presented?.presentedViewController { presented = next }
        return presented
    }

    /// The presented sheet's scroll view: its tallest that scrolls.
    private static func presentedScroll() -> UIScrollView? {
        func scrollViews(in view: UIView) -> [UIScrollView] {
            ((view as? UIScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrollViews)
        }
        guard let view = presented()?.view else { return nil }
        return scrollViews(in: view).filter { $0.isScrollEnabled && $0.window != nil }.max { $0.contentSize.height < $1.contentSize.height }
    }

    /// Whether the presented sheet is taller than the screen, so the person scrolls to read it.
    private static func sheetScrolls() -> Bool {
        guard let scroll = presentedScroll() else { return false }
        return scroll.contentSize.height + scroll.adjustedContentInset.top + scroll.adjustedContentInset.bottom > scroll.bounds.height + 1
    }

    /// Waits up to `seconds` for prompt `id`'s sheet to be up and still: the prompt, its sheet on
    /// top, and no presentation or dismissal under way. The seconds it waited, or nil if it never was.
    private static func settled(_ link: PhoneLink, _ id: UUID, seconds: Int) async -> Double? {
        let started = ContinuousClock.now
        let up = await wait(seconds: seconds) { () -> Bool? in
            guard link.prompt?.id == id, let sheet = presented(), sheet.presentingViewController != nil,
                  !sheet.isBeingPresented, !sheet.isBeingDismissed, sheet.transitionCoordinator == nil else { return nil }
            return true
        }
        guard up != nil else { return nil }
        let waited = started.duration(to: .now).components
        return Double(waited.seconds) + Double(waited.attoseconds) / 1e18
    }

    /// The text OCR reads on the presented sheet from its top to its end, half a page at a time,
    /// then scrolled back to its top: what the person reads scrolling it. The screen's alone when
    /// nothing scrolls.
    private static func scrolledText() async -> String {
        guard let scroll = presentedScroll() else {
            return await screenText()
        }
        let top = -scroll.adjustedContentInset.top
        let step = max(scroll.bounds.height / 2, 120)
        // The end is read again at each stop: a lazy list's content size is an estimate until
        // its rows are laid out (C6's showtimes: the first estimate stopped above the footer).
        var y = top, text = ""
        for _ in 0..<40 {
            scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: y), animated: false)
            text += await screenText()
            let end = max(top, scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height)
            if y >= end { break }
            y = min(y + step, end)
        }
        scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: top), animated: false)
        return text
    }

    /// Runs `body` with the presented sheet scrolled to its end, then scrolls it back to its top.
    private static func scrolledToEnd(_ body: () async -> Void) async {
        guard let scroll = presentedScroll() else {
            return await body()
        }
        let top = -scroll.adjustedContentInset.top
        let end = max(top, scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height)
        scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: end), animated: false)
        try? await Task.sleep(for: .seconds(1))
        await body()
        scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: top), animated: false)
    }

    /// The text OCR reads on every window of the app's, as drawn now: the presented sheet among
    /// them. In memory only; nothing is written.
    private static func screenText() async -> String {
        try? await Task.sleep(for: .seconds(1.5))
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).filter { !$0.isHidden }
        var lines: [String] = []
        for window in windows {
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            guard let cgImage = image.cgImage else { continue }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            try? VNImageRequestHandler(cgImage: cgImage).perform([request])
            lines += (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        }
        return lines.joined(separator: " ").lowercased().filter { !$0.isWhitespace }
    }

    /// How many of the values OCR reads in the sheet's fields rendered in front, and in the
    /// two phases away from it together (work item 8). Nothing is written: the renders stay
    /// in memory.
    private static func covered(_ review: ReleaseReview, _ values: [LinkWire.ReleasedValue]) async -> (front: Int, away: Int) {
        func squashed(_ text: String) -> String { text.lowercased().filter { !$0.isWhitespace } }
        let shown = values.map { squashed($0.value.shown(as: $0.field)) }
        func read(_ phase: ScenePhase) async -> Int {
            let renderer = ImageRenderer(content: VStack(alignment: .leading, spacing: 12) {
                AskedFields(host: review.host, asked: review.ask.fields, row: review.chosen, stage: .reviewing(values), sources: AskedFields.Sources(named: "Studio", fallback: "Home"))
            }
            .padding()
            .frame(width: 600)
            .background(.white)
            .environment(\.colorScheme, .light)
            .environment(\.scenePhase, phase))
            renderer.scale = 3
            guard let image = renderer.cgImage else { return -1 }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            try? VNImageRequestHandler(cgImage: image).perform([request])
            let text = squashed((request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " "))
            return shown.filter { text.contains($0) }.count
        }
        let front = await read(.active)
        let inactive = await read(.inactive)
        let background = await read(.background)
        return (front, max(inactive, 0) + max(background, 0) + (inactive < 0 || background < 0 ? 1 : 0))
    }

    private static func wait<T>(seconds: Int, for value: () -> T?) async -> T? {
        for _ in 0..<(seconds * 4) {
            if let found = value() { return found }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return value()
    }
}
#endif

#if DEBUG
/// `scripts/build.sh task-sim` (milestone 8, B1): with `-ThresholdTaskSim <count>` beside
/// `-ThresholdPairSim`, the app pairs with `threshold-dev link serve --test --enroll --tasks`,
/// whose desk runs this iPhone's own tasks as Threshold for macOS runs them (the kit's
/// `PhoneTask`). It sends `count` typed tasks back to back, one or two, answers each draw
/// question as the person going on would (the first profile offered, nothing marked to ask
/// first, going on without what's missing), sends each ask with one tap and one Face ID, and
/// waits for every card to end. With two, the second waits its turn, and its card must say so
/// before its run starts. An ask may pick on a choice's sheet (a cinema's showtimes) and may
/// end judged (milestone 8, C7's rehearsal). It prints `TASKSIM` lines, never a value or an
/// entry. Debug builds: `TaskDrive` runs it on a device too.
@MainActor
enum TaskSim {
    static let argument = "-ThresholdTaskSim"
    /// Where each line also goes when the Mac drives the device (`TaskDrive`).
    static var file: FileHandle?

    static func say(_ line: String) {
        print("TASKSIM \(line)")
        fflush(stdout)
        file?.write(Data("TASKSIM \(line)\n".utf8))
    }
    /// An ask, and how its card should end: completed, refused at none of the site book's sites
    /// (milestone 8, B2: `"ends": "no-site"`), or stopped by the local layer's judgment
    /// (`"ends": "judged"`, C7). With `"pick": true`, a choice on its sheet is answered with its
    /// first row, as the person picking one would; without, a choice fails the task. With
    /// `"grant": "deny"` (every development site's, milestone 9, C2), a grant's sheet is answered
    /// Don't Allow, and the task goes on without it; without, a grant fails the task.
    struct Ask: Decodable {
        var ask: String
        var ends: String?
        var pick: Bool?
        var grant: String?
    }

    /// The asks: `THRESHOLD_TASK_SIM_ASKS` in the launch environment, a JSON list of them (for a
    /// routed run, milestone 8, B3), or else the mock shop's: what the stand-in walks to, and
    /// milestone 5 item 9's t-shirt, which runs complete on oMLX.
    static let asks: [Ask] = ProcessInfo.processInfo.environment["THRESHOLD_TASK_SIM_ASKS"]
        .flatMap { try? JSONDecoder().decode([Ask].self, from: Data($0.utf8)) }
        ?? ["Buy a plain white t-shirt, size M", "Buy a black t-shirt, size L"].map { Ask(ask: $0) }
    /// How long the whole sitting waits for the cards: a local agent's run takes minutes.
    /// `THRESHOLD_TASK_SIM_MINUTES` in the launch environment for more tasks (every development
    /// site's, milestone 9, C2).
    static let minutes = ProcessInfo.processInfo.environment["THRESHOLD_TASK_SIM_MINUTES"].flatMap(Int.init) ?? 25

    static var count: Int? { count(after: argument) }

    /// The count after `argument` in the launch arguments, at most the asks'.
    static func count(after argument: String) -> Int? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: argument), arguments.indices.contains(index + 1),
              let count = Int(arguments[index + 1]) else { return nil }
        return min(max(count, 1), asks.count)
    }

    static func run(_ link: PhoneLink, count: Int) async {
        func check(_ passed: Bool, _ line: String) {
            say("\(passed ? "PASS" : "FAIL") \(line)")
        }
        var sent: [UUID] = []
        var noSite: Set<UUID> = [], judged: Set<UUID> = [], picking: Set<UUID> = [], denying: Set<UUID> = []
        for ask in asks.prefix(count) {
            let outcome = await link.send(ask.ask, source: .typed)
            guard case .sent(let id) = outcome else {
                say("FAIL task \(sent.count + 1) wasn't sent: \(outcome)")
                return
            }
            sent.append(id)
            if ask.ends == "no-site" { noSite.insert(id) }
            if ask.ends == "judged" { judged.insert(id) }
            if ask.pick == true { picking.insert(id) }
            if ask.grant == "deny" { denying.insert(id) }
        }
        check(true, "sent \(sent.count) task(s), and the Mac accepted each")
        func number(_ id: UUID) -> Int { (sent.firstIndex(of: id) ?? -1) + 1 }
        var queued: Set<UUID> = []
        var queuedWhileWorking = false
        var answered: Set<UUID> = []
        var released: Set<UUID> = []
        var denied: Set<UUID> = []
        var picked = 0
        // The sheet's words and the cards' (milestone 9, C2): Apple's model's text that passed
        // C1's check, or the facts' own lines ("label: value"); never a text that fails it.
        var sheet = WordsTally(), cards = WordsTally()
        let deadline = ContinuousClock.now + .seconds(minutes * 60)
        while ContinuousClock.now < deadline {
            let entries = link.tasks.filter { sent.contains($0.id) }
            for entry in entries where entry.card?.queued == true {
                queued.insert(entry.id)
                // It waits for another task's run.
                let running: Set<LinkWire.CardState> = [.working, .waitingForYou]
                if entries.contains(where: { $0.id != entry.id && $0.card.map { running.contains($0.state) } == true }) { queuedWhileWorking = true }
            }
            if let question = link.questions.first(where: { sent.contains($0.task) && !answered.contains($0.request) }) {
                answered.insert(question.request)
                do {
                    try await link.answer(question, DrawAnswer())
                    say("task \(number(question.task)): answered the draw's question, Don't for \(question.sensitive.count) entry(ies)\(question.missing ? ", going on without what's missing" : "")")
                } catch {
                    say("FAIL task \(number(question.task)): the answer wasn't sent: \(error)")
                }
                continue
            }
            if let choice = link.choices.first(where: { sent.contains($0.task) }) {
                guard picking.contains(choice.task) else {
                    say("FAIL task \(number(choice.task)): a choice came, and these tasks aren't split")
                    return
                }
                // The sheet shows one request at a time: the pick waits for the choice's.
                if let prompt = link.choosing, prompt.id == choice.request, let first = choice.options.first {
                    await link.choose(prompt, first.id)
                    picked += 1
                    check(!link.choices.contains { $0.request == choice.request },
                          "task \(number(choice.task)): picked the first of \(choice.options.count) row(s) on the choice's sheet, and the pick was sent")
                    continue
                }
            }
            if case .grant(let prompt)? = link.prompt, sent.contains(prompt.ask.task), !denied.contains(prompt.id) {
                guard denying.contains(prompt.ask.task) else {
                    say("FAIL task \(number(prompt.ask.task)): a grant came, and these asks need no date")
                    return
                }
                denied.insert(prompt.id)
                await link.deny(prompt)
                say("task \(number(prompt.ask.task)): Don't Allow on the grant's sheet, and the task goes on without it")
                continue
            }
            // Approved once the sheet shows its words, as the person can only then.
            if let review = link.review, sent.contains(review.ask.task), !released.contains(review.id), review.stage == .waiting, let words = review.words {
                released.insert(review.id)
                check(link.refusal(of: review.ask) == nil, "task \(number(review.ask.task)): the ask came, for \(review.ask.fields.count) field(s), and this iPhone's check of it passes")
                let request = review.wordingRequest
                sheet.count(Self.shown(words, request, moment: .approve), site: review.site)
                check(Self.shown(words, request, moment: .approve) != nil,
                      "task \(number(review.ask.task)): the sheet's words for its \(request.checked.count) facts are \(Self.what(words, request, moment: .approve))")
                // Where the draw isn't sure whose details to use, the sheet asks: the first who has them all.
                if review.whose == nil, let row = review.rows.first(where: \.lacking.isEmpty) {
                    review.choose(row.profile)
                    say("task \(number(review.ask.task)): picked whose details to use, the first of \(review.rows.count)")
                }
                // The Mac tells the person on a device; the Simulator's script answers AWAIT.
                say("Face ID now: task \(number(review.ask.task))")
                say("AWAIT match")
                await review.release()
                check(review.stage == .ended(.sent) && review.prompts == 1,
                      "task \(number(review.ask.task)): Approve with Face ID, one tap: \(review.prompts) Face ID, the values read, signed and sent without being shown")
                continue
            }
            if !entries.isEmpty, entries.count == sent.count, entries.allSatisfy(\.isFinal) { break }
            try? await Task.sleep(for: .milliseconds(250))
        }
        for id in sent {
            let card = link.tasks.first { $0.id == id }?.card
            guard let card, card.state.isFinal else {
                say("FAIL task \(number(id)): its card didn't end within \(minutes) minutes (\(card?.state.rawValue ?? "no card"))")
                continue
            }
            if judged.contains(id) {
                // The local layer's judgment stopped the run (C7: the outlined judge at the signal).
                check(card.state == .refused && card.reason == .judged,
                      "task \(number(id)): the card ended \(card.state.rawValue), \(card.reason?.rawValue ?? "no reason")")
                continue
            }
            if noSite.contains(id) {
                // None of the site book's sites fits: nothing was sent, and the card says so.
                check(card.state == .refused && card.reason == .noSite && card.footprint == nil,
                      "task \(number(id)): the card ended \(card.state.rawValue), \(card.reason?.rawValue ?? "no reason"), \(card.footprint == nil ? "without" : "with") a footprint")
                continue
            }
            // The card's words (milestone 9, C2), written as its row writes them; the row may have
            // started them, so up to 10 seconds for them to show.
            if let words = CardWords(card) {
                await link.wording.write(words.key, words.request)
                var shown = link.wording.words(words.key, words.request)
                for _ in 0..<40 where shown == nil {
                    try? await Task.sleep(for: .milliseconds(250))
                    shown = link.wording.words(words.key, words.request)
                }
                if let wording = shown {
                    cards.count(Self.shown(wording, words.request, moment: words.key.moment), site: words.request.site ?? "no site")
                    check(Self.shown(wording, words.request, moment: words.key.moment) != nil,
                          "task \(number(id)): the card's words for its \(words.request.checked.count) facts are \(Self.what(wording, words.request, moment: words.key.moment))")
                } else {
                    say("FAIL task \(number(id)): the card's words didn't show within 10 seconds")
                }
            }
            // A commitment's card holds its reference; an answer's, its facts (milestone 8, B3).
            let answer = card.footprint?.answer
            check(card.state == .completed && (card.result != nil || answer != nil) && card.footprint != nil,
                  "task \(number(id)): the card ended \(card.state.rawValue)\(answer != nil ? ", with its answer's \(answer?.facts.count ?? 0) fact(s)" : card.result == nil ? " without a result" : ", with what it committed to"), \(card.footprint == nil ? "without" : "with") a footprint, by \(card.provider ?? "no agent")\(card.detail.map { " (\($0))" } ?? "")")
        }
        if let first = sent.first {
            check(!queued.contains(first), "task 1 started at once: its card never said it waits its turn")
        }
        if sent.count > 1 {
            check(queued.contains(sent[1]) && queuedWhileWorking, "task 2's card said it waits its turn while task 1 ran")
        }
        say("asked \(answered.count) question(s), sent \(released.count) release(s), picked \(picked) row(s)")
        // Per surface, counts and sites only (C2). The question sheet's and Siri's words are the
        // app's own and name no fact, so there is nothing of a site's for the check there.
        say("words, the sheet: \(sheet.line)")
        say("words, the cards: \(cards.line)")
        say("words, the question sheet: \(answered.count) shown, its own words, no fact of a site's")
        say("words, Siri: not used by this run; its words are the app's own, no fact of a site's")
    }

    /// One surface's words over a run: how many passed C1's check, and the facts' own lines
    /// shown instead, by site.
    struct WordsTally {
        var passed = 0
        var failed = 0
        var fellBack: [String: Int] = [:]

        mutating func count(_ shown: Bool?, site: String) {
            switch shown {
            case true?: passed += 1
            case false?: fellBack[site, default: 0] += 1
            case nil: failed += 1
            }
        }

        var line: String {
            let back = fellBack.values.reduce(0, +)
            let sites = fellBack.sorted { $0.key < $1.key }.map { "\($0.key) ×\($0.value)" }.joined(separator: ", ")
            return "\(passed) written by Apple's model and passed the check, \(back) fell back to \"label: value\"\(sites.isEmpty ? "" : " (\(sites))"), \(failed) failed"
        }
    }

    /// Whether `words` are a written text that passes C1's check (true), the facts' own lines
    /// (false), or neither (nil: a failure).
    static func shown(_ words: Wording, _ request: WordingRequest, moment: WordingRequest.Moment) -> Bool? {
        if words == PhoneWording.fallback(request) { return false }
        return WordingCheck.passes(words, facts: request.checked, allowed: request.allowed, others: request.others) ? true : nil
    }

    static func what(_ words: Wording, _ request: WordingRequest, moment: WordingRequest.Moment) -> String {
        switch shown(words, request, moment: moment) {
        case true?: "a text that passes the check"
        case false?: "the facts' own lines"
        case nil: "a text that FAILS the check"
        }
    }
}

/// `-ThresholdTaskDrive <count>` (milestone 8, B5's driven sitting): the Mac drives the iPhone,
/// and the person only looks at it for each Face ID. The app doesn't pair: it waits for its link
/// to the paired Mac, then runs `TaskSim` with `THRESHOLD_TASK_SIM_ASKS` from the launch
/// environment (devicectl's `--environment-variables`), so each release raises the real Face ID
/// after a "Face ID now: task N" line. Every `TASKSIM` line goes to stdout and to
/// Documents/task-drive.txt, for the Mac to pull with devicectl: the first names
/// `THRESHOLD_TASK_DRIVE_ID`, so the Mac never reads an earlier drive's file, and the last is
/// "done". The screen stays on while it drives, since a locked iPhone pauses the link. Then the
/// app exits. Debug builds only.
@MainActor
enum TaskDrive {
    static let argument = "-ThresholdTaskDrive"
    static let report = URL.documentsDirectory.appending(path: "task-drive.txt")
    static var asked: Bool { ProcessInfo.processInfo.arguments.contains(argument) }

    static func runIfAsked(_ link: PhoneLink) async {
        guard let count = TaskSim.count(after: argument) else { return }
        try? FileManager.default.removeItem(at: report)
        FileManager.default.createFile(atPath: report.path(percentEncoded: false), contents: nil)
        TaskSim.file = try? FileHandle(forWritingTo: report)
        TaskSim.say("drive \(ProcessInfo.processInfo.environment["THRESHOLD_TASK_DRIVE_ID"] ?? "unnamed"): \(count) task(s)")
        UIApplication.shared.isIdleTimerDisabled = true
        if !link.isPaired {
            TaskSim.say("FAIL this iPhone isn't paired with a Mac")
        } else if await wait(seconds: 60, for: { link.status == .linked }) {
            let health = link.healthGrant.map { $0.stopped == nil } == true
            TaskSim.say("the link to the paired Mac is up; the standing Health grant is \(health ? "on" : "off")")
            await TaskSim.run(link, count: count)
        } else {
            let unreachable = if case .unreachable = link.status { true } else { false }
            TaskSim.say("FAIL the link to the paired Mac didn't come up within 60 seconds (\(unreachable ? "unreachable" : "still connecting"))")
        }
        UIApplication.shared.isIdleTimerDisabled = false
        TaskSim.say("done")
        try? TaskSim.file?.synchronize()
        exit(0)
    }

    private static func wait(seconds: Int, for condition: () -> Bool) async -> Bool {
        for _ in 0..<(seconds * 4) {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return condition()
    }
}
#endif
