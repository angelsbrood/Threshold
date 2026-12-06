import Link
import SwiftUI

/// Threshold for iPhone: the person's only surface. Task input, the card list, and pairing
/// with the Mac (work item 4) over the link (item 3). Sending and the cards come with items 5
/// to 7.
@main
struct ThresholdApp: App {
    @State private var link = PhoneLink()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environment(link)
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
        say("done")
        exit(0)
    }
}
#endif
