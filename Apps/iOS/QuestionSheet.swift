import Household
import Link
import SwiftUI

/// The Mac's draw question (milestone 5, item 2): which delivery profile a task ships to, and
/// which entries marked to ask first it may use. The question names ids only; the sheet shows
/// this iPhone's own labels and words. A question about the profile alone is one tap. Each
/// entry is Don't until it's turned on. When the task may need something the vault doesn't
/// hold (item 3), the sheet says so: answering goes on without it, and Go On answers that alone
/// in one tap. Cancel Task stops the task, and the Mac withdraws the question. While Threshold
/// isn't in front, the task's and the entries' words are hidden, as the release sheet hides its
/// values.
struct QuestionSheet: View {
    @Environment(PhoneLink.self) private var link
    @Environment(\.scenePhase) private var phase
    let question: LinkWire.DrawQuestion
    @State private var profile: UUID?
    @State private var allowed: Set<UUID> = []
    @State private var sending = false
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let task = link.task(question.task) {
                        LabeledContent("Task") { Text(phase == .active ? task : String(localized: "Hidden")) }
                    }
                    LabeledContent("Expires") { Text(question.expires, style: .relative) }
                }
                if question.missing {
                    missing
                }
                if !question.profiles.isEmpty {
                    profiles
                }
                if !question.sensitive.isEmpty {
                    entries
                    Section {
                        Button("Send", systemImage: "paperplane") { send() }
                            .disabled(!reachable || sending || (!question.profiles.isEmpty && profile == nil))
                            .accessibilityIdentifier("question.send")
                    }
                }
                Section {
                    Button("Cancel Task", systemImage: "xmark", role: .destructive) {
                        Task { await link.cancel(question.task) }
                    }
                    .disabled(!reachable || sending)
                    .accessibilityIdentifier("question.cancel")
                } footer: {
                    if !reachable {
                        Text("Your Mac can't be reached. Nothing is sent until it can.")
                    } else if let failure {
                        Text(failure)
                    }
                }
            }
            .navigationTitle("A question")
            .navigationBarTitleDisplayMode(.inline)
        }
        .interactiveDismissDisabled()
        .task(id: question.request) {
            // Past its expiry the question closes here too, as the Mac closes it.
            try? await Task.sleep(for: .seconds(max(0, question.expires.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            link.drop(question)
        }
    }

    private var reachable: Bool {
        link.status == .linked
    }

    /// The task may need something the vault doesn't hold. Alone, Go On answers it.
    @ViewBuilder private var missing: some View {
        let alone = question.profiles.isEmpty && question.sensitive.isEmpty
        Section {
            Text("This task may need something your vault doesn't hold, like a size.")
            if alone {
                Button("Go On", systemImage: "arrow.forward") { send() }
                    .disabled(!reachable || sending)
                    .accessibilityIdentifier("question.goOn")
            }
        } footer: {
            Text(alone ? "Go On runs the task without it. Cancel Task stops it." : "Answering runs the task without it. Cancel Task stops it.")
        }
    }

    @ViewBuilder private var profiles: some View {
        let labels = link.vault.labels
        let fallback = link.vault.state?.directory.defaultProfile
        Section {
            ForEach(question.profiles, id: \.self) { id in
                Button {
                    choose(id)
                } label: {
                    Label(labels[id] ?? String(localized: "A profile not on this iPhone"),
                          systemImage: profile == id ? "checkmark.circle.fill" : "shippingbox")
                }
                .disabled(!reachable || sending || labels[id] == nil)
                .accessibilityIdentifier("question.profile")
            }
        } header: {
            Text("Ship to")
        } footer: {
            Text("The address and name come from the profile you choose. \(fallback.flatMap { labels[$0] } ?? String(localized: "The default profile")) fills in what it doesn't hold.")
        }
    }

    @ViewBuilder private var entries: some View {
        let context = link.vault.state?.context ?? []
        Section {
            ForEach(question.sensitive, id: \.self) { id in
                if let entry = context.first(where: { $0.id == id }) {
                    Toggle(isOn: Binding(get: { allowed.contains(id) }, set: { if $0 { allowed.insert(id) } else { allowed.remove(id) } })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(phase == .active ? entry.text : String(localized: "Hidden"))
                            Text(entry.kind.title)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .disabled(sending)
                    .accessibilityIdentifier("question.entry")
                } else {
                    Text("An entry no longer in your vault")
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Marked to ask first")
        } footer: {
            Text("Threshold uses an entry only if you turn it on. Its words go to your Mac for this task alone.")
        }
    }

    /// Picks the profile. A question about the profile alone is answered with the tap.
    private func choose(_ id: UUID) {
        profile = id
        if question.sensitive.isEmpty { send() }
    }

    private func send() {
        sending = true
        failure = nil
        let answer = DrawAnswer(profile: question.profiles.isEmpty ? nil : profile, allowed: question.sensitive.filter(allowed.contains))
        Task {
            do {
                try await link.answer(question, answer)
            } catch {
                failure = String(localized: "Nothing was sent: \(String(describing: error)).")
                sending = false
            }
        }
    }
}
