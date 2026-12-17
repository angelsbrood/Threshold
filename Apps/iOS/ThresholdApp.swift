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
import Vision
#endif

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
    /// Launched by a Simulator harness or the UI tests, which answer no notification prompt.
    static var harnessed: Bool {
        #if DEBUG && targetEnvironment(simulator)
        ProcessInfo.processInfo.arguments.contains(PairSim.argument) || TaskDrive.asked || Fixture.launched != nil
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
            }
        })) { prompt in
            switch prompt {
            case .release(let review): ReleaseSheet(review: review)
            case .question(let question): QuestionSheet(prompt: question, fullHeight: size.isAccessibilitySize)
            case .grant(let grant): GrantSheet(prompt: grant)
            case .choice(let choice): ChoiceSheet(prompt: choice, fullHeight: size.isAccessibilitySize)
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
        /// Send with Face ID straight away: one tap, one Face ID, nothing shown.
        case send
        /// Show Details, then Send past the 30 s: Face ID asks again.
        case late
        case decline
        case nomatch
        /// A cinema's showtimes (milestone 8, C6): the journal's marks checked on this iPhone, and
        /// the pick sent alone. No Face ID.
        case pick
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
        // The draw's question first (milestone 5, item 2): Studio, and Don't for the entry.
        guard let question = await wait(seconds: 60, for: { link.questions.first }) else {
            say("FAIL no question came within a minute")
            return
        }
        let labels = link.vault.labels
        let studio = question.profiles.first { labels[$0] == "Studio" }
        check(studio != nil && question.sensitive.count == 1 && link.prompt?.id == question.request,
              "the question came, offering \(question.profiles.count) profiles and asking about \(question.sensitive.count) entry, and the sheet shows it")
        do {
            try await link.answer(question, DrawAnswer(profile: studio))
            check(link.questions.isEmpty, "answered: Studio, and Don't for the entry")
        } catch {
            say("FAIL the answer wasn't sent: \(error)")
            return
        }
        guard let review = await wait(seconds: 60, for: { link.review }) else {
            say("FAIL no ask came within a minute")
            return
        }
        check(true, "the ask came, for \(review.ask.fields.count) field(s), and the sheet shows it")
        check(link.task(of: review.ask) != nil, "the sheet names the task, from its card")
        // What it commits to, before Face ID (2026-12-08): read off the screen itself, so it's the
        // sheet that shows it. The task's words name none of it. Every committing kind
        // (milestone 8, B3): an order's items, sizes, counts and total; another kind's named parts.
        let commitment = review.ask.commitment, kind = commitment.kind.rawValue
        let screen = await screenText()
        func squashed(_ text: String) -> String { text.lowercased().filter { !$0.isWhitespace } }
        if commitment.kind == .order {
            let order = commitment
            check(order.isShowable && order.lines.count == 2 && order.total != nil, "the ask names the order: \(order.lines.count) lines and a total")
            let names = order.lines.filter { screen.contains(squashed($0.what)) }.count
            // Each line's detail as the sheet shows it on this endpoint: under the site's own label,
            // "Ticket: Adult"; the demo shop's "Size: M"; else as it is (milestone 8, B4).
            let sizes = order.lines.filter { line in
                let shown = order.kind.descriptor.flatMap { kind in kind.slot(Commitment.Role.line).flatMap { kind.detail($0, of: line, on: review.host) } } ?? "{detail}"
                return line.detail.map { screen.contains(squashed(String(localized: KindWords.resource(shown, ["detail": $0, "label": line.detailLabel ?? ""])))) } ?? false
            }.count
            let total = order.total.map { screen.contains(squashed($0.shown())) } ?? false
            // Each line's count (milestone 8, B4, the person's call): "Qty 2" beside its name, where
            // the sheet showed a price the phone made, the unit price times the count; the only
            // amount is the order's total, the endpoint's own.
            let counts = order.lines.filter { line in
                screen.contains(squashed(String(localized: LocalizedStringResource("Qty \(line.quantity ?? 1)", comment: "An order line's count, beside its name: \"Qty 2\"."))))
            }.count
            check(review.stage == .waiting && names == order.lines.count && sizes == order.lines.count && counts == order.lines.count && total,
                  "before Face ID, the screen shows the order: OCR read \(names) of \(order.lines.count) items, \(sizes) of their sizes, \(counts) of their counts, and \(total ? "the" : "no") total")
        } else {
            let named: [String] = commitment.parts.compactMap { part in
                switch part.value {
                case .line(let line): line.what
                case .party(let words), .text(let words), .reference(let words): words
                default: nil
                }
            }
            // Letters and digits only: OCR without language correction can read a sentence's
            // last full stop as a comma, and that is still the part shown.
            func letters(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }
            let read = named.filter { letters(screen).contains(letters($0)) }.count
            check(commitment.isShowable && review.stage == .waiting && !named.isEmpty && read == named.count,
                  "before Face ID, the screen shows the \(kind): OCR read \(read) of its \(named.count) named parts")
            // Each kind's sheet as it arrives, for the design review's contact sheet (milestone 8, B4).
            await shot("arrived-\(kind)", say: say)
        }
        // The sheet's question, in the kind's words, as the sheet words it.
        let template = commitment.kind.descriptor?.sheet(on: review.host).title ?? "Send your details to {host}?"
        let asking = String(localized: KindWords.resource(template, commitment.words.merging(["host": review.host]) { $1 }))
        check(screen.contains(squashed(asking)), "the sheet asks its question in the \(kind)'s words")
        let fromDefault = review.ask.fromDefault.count
        if review.carriesContent {
            // A visit (milestone 8, C5; DESIGN-Outline 8.2): the note word for word and the
            // summary's lines, made here from the journal, on the screen before Face ID.
            let content = await wait(seconds: 20, for: { review.content })
            check(content?.map(\.kind) == review.ask.content && link.refusal(of: review.ask) == nil,
                  "the phone made \(content?.count ?? 0) of the ask's \(review.ask.content?.count ?? 0) piece(s) of the person's own from the journal, and its check passes")
            // The sheet runs past the screen: scrolled half a page at a time, as the person scrolls.
            let shownNow = await scrolledText()
            func letters(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }
            let note = content?.first { $0.kind == .note }.map { letters(shownNow).contains(letters($0.text)) } ?? false
            let lines = content?.first { $0.kind == .summary }?.text.split(separator: "\n").dropFirst().map(String.init) ?? []
            let read = lines.filter { letters(shownNow).contains(letters($0)) }.count
            check(note && !lines.isEmpty && read == lines.count,
                  "before Face ID, the sheet shows the note word for word (\(note ? "read" : "NOT read")) and \(read) of the summary's \(lines.count) lines")
            let book = shownNow.contains("bookwithface"), dont = shownNow.contains("tbook"), footer = shownNow.contains("neversawtheclinic")
            check(book && dont && footer,
                  "the sheet offers Book with Face ID (\(book ? "read" : "NOT read")) and Don't Book (\(dont ? "read" : "NOT read")), and says the agent never saw the clinic or the journal (\(footer ? "read" : "NOT read"))")
            await shot("content-\(kind)", say: say)
        }
        if review.isSignIn {
            // A sign-in (milestone 8, C3): from the sign-ins compartment's entry for the site, its
            // fields alone; the account is said only after Face ID, and the agent never sees the site.
            let entry = link.vault.state?.directory.signIn(review.ask.profile)
            check(entry?.origin == review.ask.endpoint && fromDefault == 0 && Set(review.ask.fields).isSubset(of: AutofillField.signIn)
                    && link.refusal(of: review.ask) == nil,
                  "the ask names the sign-ins entry for \(review.host), with \(review.ask.fields.count) of its fields, and this iPhone's check passes")
            check(screen.contains("afterfaceid") && screen.contains("signinwithfaceid") && screen.contains("tsignin") && screen.contains("neverseesthissite"),
                  "before Face ID, the sheet says the account comes after Face ID, offers Sign In with Face ID and Don't Sign In, and says the agent never sees the site")
        } else {
            check(review.ask.profile == studio && review.ask.label == "Studio" && (commitment.kind != .order || fromDefault == 5)
                    && Set(review.ask.fromDefault).isSubset(of: Set(review.ask.fields)) && link.refusal(of: review.ask) == nil,
                  "the ask names Studio, with \(fromDefault) field(s) from the default, and this iPhone's check of the split passes")
        }
        let entry = link.tasks.first { $0.id == review.ask.task }
        // The card's draw line: how many stayed depends on what this Simulator's vault holds
        // (pair-sim's own entry may still be there when the context is read).
        let line = entry?.card?.draw
        check(line?.profile == studio && (line?.stayed ?? 0) > 0 && entry?.contextRead != nil,
              "the card's draw used Studio, \(line?.stayed ?? 0) stayed, and the phone kept when the context was read")
        switch mode {
        case .approve:
            await shot("arrived", say: say)
            try? await Task.sleep(for: .seconds(2))
            say("AWAIT match")
            await review.review()
            guard case .reviewing(let values) = review.stage else {
                say("FAIL Face ID didn't show the values: \(review.stage)")
                return
            }
            check(Set(values.map(\.field)) == Set(review.ask.fields), "Face ID matched, and the sheet shows a value for each field asked for")
            let card = values.first { $0.field == .ccNumber }.map { $0.value.shown(as: .ccNumber) }
            check(card.map { $0.hasPrefix("•••• ") && $0.count == 9 } ?? true, "the card number shows as its last four digits only")
            let cover = await covered(review.ask, values)
            check(cover.front > 0 && cover.away == 0,
                  "the sheet hides its values while the app isn't in front: OCR of its fields rendered in front read \(cover.front) of \(values.count) values, and rendered inactive or in the background read \(cover.away)")
            await shot("reviewing", say: say)
            try? await Task.sleep(for: .seconds(3))
            await review.release()
            if review.stage == .ended(.sent) { await shot("sent", say: say) }
            check(review.stage == .ended(.sent) && review.prompts == 1,
                  "Send signed and sent the values within the Face ID's \(Int(ReleaseWindow.reuse)) seconds, with \(review.prompts) Face ID in all")
            let cleared = await wait(seconds: 20, for: { link.cleared?.request == review.id ? link.cleared : nil })
            check(cleared != nil, "the Mac checked the release and cleared it\(cleared.map { " after \($0.heldMilliseconds) ms" } ?? "")")
        case .send:
            say("AWAIT match")
            await review.release()
            check(review.stage == .ended(.sent) && review.prompts == 1,
                  "Send with Face ID, one tap: \(review.prompts) Face ID, and the values were read, signed and sent without being shown\(review.stage == .ended(.sent) ? "" : " (the sheet: \(stageName(review.stage)))")")
            if review.isSignIn {
                // The account, said after Face ID; the value itself is never printed.
                check(review.signedInAs != nil, "after Face ID, the sheet knows the account it signed in as")
                await shot("sent-signIn", say: say)
            }
            let cleared = await wait(seconds: 20, for: { link.cleared?.request == review.id ? link.cleared : nil })
            check(cleared != nil, "the Mac checked the release and cleared it\(cleared.map { " after \($0.heldMilliseconds) ms" } ?? "")")
        case .late:
            say("AWAIT match")
            await review.review()
            guard case .reviewing = review.stage else {
                say("FAIL Face ID didn't show the values: \(review.stage)")
                return
            }
            let inside = await screenText()
            check(!inside.contains("sendwithfaceid"), "inside the \(Int(ReleaseWindow.reuse)) seconds, the button says Send, without Face ID")
            try? await Task.sleep(for: .seconds(ReleaseWindow.reuse + 1))
            let past = await screenText()
            check(past.contains("sendwithfaceid"), "past them, it says Send with Face ID")
            say("AWAIT match")
            await review.release()
            check(review.stage == .ended(.sent) && review.prompts == 2,
                  "past the \(Int(ReleaseWindow.reuse)) seconds, Send asked for Face ID again (\(review.prompts) in all), then signed and sent")
            let cleared = await wait(seconds: 20, for: { link.cleared?.request == review.id ? link.cleared : nil })
            check(cleared != nil, "the Mac checked the release and cleared it\(cleared.map { " after \($0.heldMilliseconds) ms" } ?? "")")
        case .decline:
            await review.decline()
            check(review.stage == .ended(.notSent), "Don't Send sent no, with nothing read or signed")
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
            check(review.stage == .ended(.notSent), "Don't Send sent no after the failed Face ID")
        case .pick:
            break
        }
        try? await Task.sleep(for: .seconds(1))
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
        let shows = choice.options.compactMap(\.showing)
        check(link.healthGrant?.isOn == true && shows.count == choice.options.count && choice.options.count > 3,
              "the choice came, more than dialect 3's three rows: \(choice.options.count) showtimes across \(Set(shows.map(\.site)).count) sites, \(shows.filter { !$0.advisories.isEmpty }.count) with advisories, the standing Health grant on")
        guard let marks = await wait(seconds: 30, for: { link.marks[choice.request] }) else {
            say("FAIL the journal's trigger check didn't finish within 30 seconds")
            return
        }
        let labels = Set((value(after: "-ThresholdAuthSimMarks") ?? "").split(separator: ",").map(String.init))
        let journal = Set(marks.filter { $0.value.contains { $0.basis == .journal } }.keys)
        let might = marks.filter { $0.value.contains { $0.basis == .might } }.count
        check(!labels.isEmpty && journal == labels,
              "the phone's trigger check marked \(journal.count) of \(choice.options.count) rows Journal on this iPhone, the journal's labels' \(labels.count) exactly (\(might) Might)")
        // What a mark's tap shows (the row's `why`): the cinema's own advisory, and the journal's
        // migraines in a count. The line names neither.
        let explained = marks.flatMap { id, marks in
            let advisories = choice.options.first { $0.id == id }?.showing?.advisories ?? []
            return marks.map { String(AttributedString(localized: ShowingRow.why($0, advisories: advisories)).characters) }
        }
        let named = explained.filter { line in
            line.hasPrefix("The cinema notes ") && line.contains(" migraine") && (line.contains("flashing lights") || line.contains("3D") || line.contains("very loud sound"))
        }.count
        check(!explained.isEmpty && named == explained.count,
              "each mark's tap explains it: \(named) of \(explained.count) explanation(s) name the cinema's advisory and count the journal's migraines")
        check(link.prompt?.id == choice.request, "the sheet shows the choice")
        let screen = await scrolledText()
        let siteNames = Set(shows.map(\.site))
        let sites = siteNames.filter { screen.contains($0.lowercased().filter { !$0.isWhitespace }) }.count
        check(sites == siteNames.count, "the sheet groups the rows under their sites: OCR read \(sites) of \(siteNames.count) site headers")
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
        check(lines == ["Your headache journal marked \(labels.count) showtimes. Nothing left your iPhone."],
              "the card's journal line comes from this iPhone's own log: \(lines.count) line(s), the marked showtimes counted")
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

    /// The text OCR reads on the presented sheet from its top to its end, half a page at a time,
    /// then scrolled back to its top: what the person reads scrolling it. The screen's alone when
    /// nothing scrolls.
    private static func scrolledText() async -> String {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).filter { !$0.isHidden }
        var presented = windows.compactMap(\.rootViewController).first
        while let next = presented?.presentedViewController { presented = next }
        func scrollViews(in view: UIView) -> [UIScrollView] {
            ((view as? UIScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrollViews)
        }
        guard let view = presented?.view,
              let scroll = scrollViews(in: view).filter({ $0.isScrollEnabled && $0.window != nil }).max(by: { $0.contentSize.height < $1.contentSize.height }) else {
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
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).filter { !$0.isHidden }
        var presented = windows.compactMap(\.rootViewController).first
        while let next = presented?.presentedViewController { presented = next }
        func scrollViews(in view: UIView) -> [UIScrollView] {
            ((view as? UIScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrollViews)
        }
        guard let view = presented?.view,
              let scroll = scrollViews(in: view).filter({ $0.isScrollEnabled && $0.window != nil }).max(by: { $0.contentSize.height < $1.contentSize.height }) else {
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
    private static func covered(_ ask: LinkWire.AuthorizationAsk, _ values: [LinkWire.ReleasedValue]) async -> (front: Int, away: Int) {
        func squashed(_ text: String) -> String { text.lowercased().filter { !$0.isWhitespace } }
        let shown = values.map { squashed($0.value.shown(as: $0.field)) }
        func read(_ phase: ScenePhase) async -> Int {
            let renderer = ImageRenderer(content: VStack(alignment: .leading, spacing: 12) {
                AskedFields(ask: ask, stage: .reviewing(values), sources: AskedFields.Sources(named: "Studio", fallback: "Home"))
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
    /// first row, as the person picking one would; without, a choice fails the task.
    struct Ask: Decodable {
        var ask: String
        var ends: String?
        var pick: Bool?
    }

    /// The asks: `THRESHOLD_TASK_SIM_ASKS` in the launch environment, a JSON list of them (for a
    /// routed run, milestone 8, B3), or else the mock shop's: what the stand-in walks to, and
    /// milestone 5 item 9's t-shirt, which runs complete on oMLX.
    static let asks: [Ask] = ProcessInfo.processInfo.environment["THRESHOLD_TASK_SIM_ASKS"]
        .flatMap { try? JSONDecoder().decode([Ask].self, from: Data($0.utf8)) }
        ?? ["Buy a plain white t-shirt, size M", "Buy a black t-shirt, size L"].map { Ask(ask: $0) }
    /// How long the whole sitting waits for the cards: a local agent's run takes minutes.
    static let minutes = 25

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
        var noSite: Set<UUID> = [], judged: Set<UUID> = [], picking: Set<UUID> = []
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
        }
        check(true, "sent \(sent.count) task(s), and the Mac accepted each")
        func number(_ id: UUID) -> Int { (sent.firstIndex(of: id) ?? -1) + 1 }
        var queued: Set<UUID> = []
        var queuedWhileWorking = false
        var answered: Set<UUID> = []
        var released: Set<UUID> = []
        var picked = 0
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
                    try await link.answer(question, DrawAnswer(profile: question.profiles.first))
                    say("task \(number(question.task)): answered the draw's question, the first of \(question.profiles.count) profile(s), Don't for \(question.sensitive.count) entry(ies)\(question.missing ? ", going on without what's missing" : "")")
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
            if case .grant(let prompt)? = link.prompt, sent.contains(prompt.ask.task) {
                say("FAIL task \(number(prompt.ask.task)): a grant came, and these asks need no date")
                return
            }
            if let review = link.review, sent.contains(review.ask.task), !released.contains(review.id), review.stage == .waiting {
                released.insert(review.id)
                check(link.refusal(of: review.ask) == nil, "task \(number(review.ask.task)): the ask came, for \(review.ask.fields.count) field(s), and this iPhone's check of it passes")
                // The Mac tells the person on a device; the Simulator's script answers AWAIT.
                say("Face ID now: task \(number(review.ask.task))")
                say("AWAIT match")
                await review.release()
                check(review.stage == .ended(.sent) && review.prompts == 1,
                      "task \(number(review.ask.task)): Send with Face ID, one tap: \(review.prompts) Face ID, the values read, signed and sent without being shown")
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
            // A committing kind's card holds its reference; an answer's, its rows (milestone 8, B3).
            let answer = card.footprint?.answer
            check(card.state == .completed && (card.result != nil || answer != nil) && card.footprint != nil,
                  "task \(number(id)): the card ended \(card.state.rawValue)\(answer != nil ? ", with its answer's \(answer?.rows.count ?? 0) row(s)" : card.result == nil ? " without a result" : ", with what it committed to"), \(card.footprint == nil ? "without" : "with") a footprint, by \(card.provider ?? "no agent")\(card.detail.map { " (\($0))" } ?? "")")
        }
        if let first = sent.first {
            check(!queued.contains(first), "task 1 started at once: its card never said it waits its turn")
        }
        if sent.count > 1 {
            check(queued.contains(sent[1]) && queuedWhileWorking, "task 2's card said it waits its turn while task 1 ran")
        }
        say("asked \(answered.count) question(s), sent \(released.count) release(s), picked \(picked) row(s)")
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
