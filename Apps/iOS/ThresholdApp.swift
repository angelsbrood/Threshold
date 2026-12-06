import Link
import os
import SwiftUI
import UserNotifications

/// Threshold for iPhone: the person's only surface. Task input, the card list, pairing with
/// the Mac (work item 4) over the link (item 3), and the Mac's asks, answered with Face ID
/// (item 6). Sending and the cards come with item 7.
@main
struct ThresholdApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate
    @Environment(\.scenePhase) private var phase

    private var link: PhoneLink { delegate.link }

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
        }
        .onChange(of: phase, initial: true) { _, phase in
            switch phase {
            case .active: link.resume()
            case .background: link.pause()
            default: break
            }
        }
    }
}

extension ThresholdApp {
    /// Launched by a Simulator harness, which answers no notification prompt.
    static var harnessed: Bool {
        #if DEBUG && targetEnvironment(simulator)
        ProcessInfo.processInfo.arguments.contains(PairSim.argument)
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
    let link = PhoneLink()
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
        // The tap opened the app: the link connects, and the Mac sends its open asks again.
        link.resume()
    }
}

struct HomeView: View {
    @Environment(PhoneLink.self) private var link

    var body: some View {
        NavigationStack {
            List {
                TaskInput(isPaired: link.isPaired)
                Cards()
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
        .sheet(item: Binding(get: { link.review }, set: { _ in })) { review in
            ReleaseSheet(review: review)
        }
    }
}

/// The typed task, and Send, which waits for a paired Mac.
struct TaskInput: View {
    let isPaired: Bool
    @State private var task = ""

    var body: some View {
        Section {
            TextField("What should Threshold do?", text: $task, axis: .vertical)
                .lineLimit(1...5)
            Button("Send", systemImage: "paperplane") {}
                .disabled(!isPaired || task.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } header: {
            Text("New task")
        } footer: {
            if !isPaired {
                Text("Pair with your Mac to send tasks.")
            }
        }
    }
}

/// One card per task, once tasks can be sent.
struct Cards: View {
    var body: some View {
        Section("Tasks") {
            ContentUnavailableView("No tasks yet", systemImage: "tray", description: Text("Each task you send appears here as a card."))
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
                LabeledContent("Mac", value: link.mac?.name ?? "Not paired")
                if link.isPaired {
                    LabeledContent("Link", value: status)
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
            ChecksSection(lines: link.checks)
        }
        .navigationTitle("Settings")
        .sheet(isPresented: $pairing) {
            PairingSheet()
        }
    }

    private var status: String {
        switch link.status {
        case .unpaired: "Not paired"
        case .connecting: "Connecting…"
        case .linked: "Linked"
        case .unreachable: "Can't reach your Mac"
        }
    }
}

#if DEBUG && targetEnvironment(simulator)
/// `scripts/build.sh pair-sim`: launched with `-ThresholdPairSim` and a payload from
/// `threshold-dev link serve --test --enroll`, the app pairs, prints the result and the checks
/// on stdout, one `PAIRSIM` line each, and exits. Simulator Debug builds only.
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
        do {
            let payload = try PairingPayload.parse(arguments[index + 1])
            let before = link.mac
            say("pairing\(before == nil ? "" : " again")")
            await link.pair(payload)
            switch link.pairing {
            case .paired:
                say("PASS paired, and the record is kept")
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
        } catch {
            say("FAIL the payload: \(error)")
        }
        if link.pairing == .paired, let mode = AuthSim.mode {
            await AuthSim.run(link, mode: mode)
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

    enum Mode: String {
        case approve
        case decline
        case nomatch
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
        guard let review = await wait(seconds: 60, for: { link.review }) else {
            say("FAIL no ask came within a minute")
            return
        }
        check(true, "the ask came, for \(review.ask.fields.count) field(s), and the sheet shows it")
        check(link.task(of: review.ask) != nil, "the sheet names the task, from its card")
        switch mode {
        case .approve:
            say("AWAIT match")
            await review.review()
            guard case .reviewing(let values) = review.stage else {
                say("FAIL Face ID didn't show the values: \(review.stage)")
                return
            }
            check(Set(values.map(\.field)) == Set(review.ask.fields), "Face ID matched, and the sheet shows a value for each field asked for")
            let card = values.first { $0.field == .ccNumber }.map { $0.value.shown(as: .ccNumber) }
            check(card.map { $0.hasPrefix("•••• ") && $0.count == 9 } ?? true, "the card number shows as its last four digits only")
            say("SHOT")
            try? await Task.sleep(for: .seconds(3))
            await review.release()
            check(review.stage == .answered(released: true), "Release signed and sent the values")
            let cleared = await wait(seconds: 20, for: { link.cleared?.request == review.id ? link.cleared : nil })
            check(cleared != nil, "the Mac checked the release and cleared it\(cleared.map { " after \($0.heldMilliseconds) ms" } ?? "")")
        case .decline:
            await review.decline()
            check(review.stage == .answered(released: false), "Decline sent no, with nothing read or signed")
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
            check(review.stage == .answered(released: false), "Decline sent no after the failed Face ID")
        }
        try? await Task.sleep(for: .seconds(1))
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
