import SwiftUI

/// Threshold for iPhone: the person's only surface. A shell for now: task input, an empty
/// card list and a pairing screen. Pairing, sending and the cards come with the link
/// (milestone 3, work items 3 to 7).
@main
struct ThresholdApp: App {
    var body: some Scene {
        WindowGroup {
            HomeView()
        }
    }
}

struct HomeView: View {
    /// Nothing is paired until the ceremony lands (work item 4).
    private let isPaired = false

    var body: some View {
        NavigationStack {
            List {
                TaskInput(isPaired: isPaired)
                Cards()
            }
            .navigationTitle("Threshold")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        SettingsView(isPaired: isPaired)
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

/// Pairing with the Mac.
struct SettingsView: View {
    let isPaired: Bool

    var body: some View {
        Form {
            Section {
                LabeledContent("Mac", value: isPaired ? "Paired" : "Not paired")
                Button("Pair with your Mac", systemImage: "qrcode.viewfinder") {}
                    .disabled(true)
            } header: {
                Text("Pairing")
            } footer: {
                Text("You'll pair by scanning the code your Mac shows. Pairing comes in a later build.")
            }
        }
        .navigationTitle("Settings")
    }
}
