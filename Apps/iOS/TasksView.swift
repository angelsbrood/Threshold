import Fields
import Link
import SwiftUI

/// The typed task, and Send (work item 7). Send is on only while the Mac is linked: a task
/// is never queued to leave later (the person, 2026-12-05). A task that holds a vault value
/// is refused here, naming the field.
struct TaskInput: View {
    @Environment(PhoneLink.self) private var link
    @State private var task = ""
    @State private var sending = false
    @State private var refusal: LocalizedStringResource?
    @FocusState private var typing: Bool

    var body: some View {
        Section {
            TextField("What should Threshold do?", text: $task, axis: .vertical)
                .lineLimit(1...5)
                .focused($typing)
                .accessibilityIdentifier("task.input")
            Button("Send", systemImage: "paperplane") {
                Task { await send() }
            }
            .disabled(link.status != .linked || sending || task.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier("task.send")
        } header: {
            Text("New task")
        } footer: {
            LinkFooter(status: link.status)
        }
        #if DEBUG && targetEnvironment(simulator)
        .onAppear {
            if task.isEmpty, let prefill = Fixture.launched?.prefill { task = prefill }
        }
        #endif
        .alert("Not Sent", isPresented: Binding(get: { refusal != nil }, set: { if !$0 { refusal = nil } }), presenting: refusal) { _ in
            Button("OK") {}
        } message: { refusal in
            Text(refusal)
        }
    }

    private func send() async {
        sending = true
        defer { sending = false }
        let sent = await link.send(task, source: .typed)
        if case .sent = sent {
            // The keyboard goes, so the new card shows.
            task = ""
            typing = false
        } else {
            refusal = sent.words
        }
    }
}

/// Why Send is off, when it is.
private struct LinkFooter: View {
    let status: PhoneLink.Status

    var body: some View {
        switch status {
        case .unpaired:
            Text("Pair with your Mac to send tasks.")
        case .connecting:
            Text("Connecting to your Mac…")
        case .unreachable:
            Text("Your Mac can't be reached. Threshold sends tasks only on your home network.")
                .accessibilityIdentifier("task.unreachable")
        case .linked:
            EmptyView()
        }
    }
}

extension PhoneLink.Sent {
    /// What the app and the App Intent say. A refusal names the field, never its value.
    var words: LocalizedStringResource {
        switch self {
        case .sent:
            LocalizedStringResource("Sent. Threshold may ask you something before it orders.", comment: "Siri's reply when a task reached the Mac.")
        case .holds(let field?):
            LocalizedStringResource("Your \(field.nameInSentence) is in this task. Take it out: Threshold fills it in from your vault when a shop asks, after your Face ID.",
                                    comment: "Why a task wasn't sent. The variable is a vault field's name, mid-sentence, such as \"email\".")
        case .holds(nil):
            LocalizedStringResource("Something from your vault is in this task. Take it out: Threshold fills it in when a shop asks, after your Face ID.",
                                    comment: "Why a task wasn't sent, when the field can't be named.")
        case .unpaired:
            "Pair with your Mac first, in Threshold's settings."
        case .unreachable:
            "Your Mac can't be reached, so nothing was sent. Threshold sends tasks only on your home network."
        case .vaultUnreadable:
            "Threshold can't read your vault's check, so nothing was sent. Open Settings to see why."
        }
    }
}

/// One card per task, newest first (work item 7). A task that hasn't finished can be
/// cancelled with a swipe; finished cards stay as the record.
struct Cards: View {
    @Environment(PhoneLink.self) private var link

    var body: some View {
        Section("Tasks") {
            if link.tasks.isEmpty {
                ContentUnavailableView("No tasks yet", systemImage: "tray", description: Text("Each task you send appears here as a card."))
            } else {
                ForEach(link.tasks) { entry in
                    // A question put off with Not Now: the card says so, and a tap opens it again.
                    Group {
                        if let question = link.waiting(for: entry.id) {
                            Button {
                                link.reopen(question.request)
                            } label: {
                                CardRow(entry: entry, draw: entry.card?.draw.map(link.words(for:)), waiting: question.expires)
                            }
                            .tint(.primary)
                            .accessibilityIdentifier("card")
                            .accessibilityHint("Opens the question")
                        } else {
                            CardRow(entry: entry, draw: entry.card?.draw.map(link.words(for:)))
                        }
                    }
                        .swipeActions {
                            if entry.card != nil, !entry.isFinal, link.status == .linked {
                                Button("Cancel Task", systemImage: "xmark") {
                                    Task { await link.cancel(entry.id) }
                                }
                                .tint(.red)
                            }
                        }
                }
            }
        }
    }
}

/// A task's card: the task, its state, what it drew of the person's context, and what it came to.
struct CardRow: View {
    let entry: TaskEntry
    /// The draw's line, as this iPhone words it (`PhoneLink.words(for:)`).
    let draw: String?
    /// When the task's question, put off, expires.
    var waiting: Date?

    var body: some View {
        let shown = Shown(entry.card?.state)
        VStack(alignment: .leading, spacing: 4) {
            if let text = entry.text {
                Text(text)
                    .lineLimit(4)
            } else {
                Text("The task's text was withheld.")
                    .italic()
            }
            // A question put off is the card's state line: it says what the task waits for.
            if waiting == nil {
                Label {
                    Text(shown.title)
                } icon: {
                    Image(systemName: shown.symbol)
                }
                .font(.subheadline)
                .foregroundStyle(shown.tint)
                .accessibilityIdentifier("card.state")
            }
            if let waiting {
                Label {
                    Text("Needs an answer, \(Text(timerInterval: Date()...max(Date(), waiting), countsDown: true)) left",
                         comment: "A card whose question was put off. The variable is a countdown, such as 4:12.")
                } icon: {
                    Image(systemName: "questionmark.bubble")
                        .foregroundStyle(.orange)
                }
                .font(.subheadline)
                .accessibilityIdentifier("card.waiting")
            }
            if let draw {
                Label(draw, systemImage: "text.badge.checkmark")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("card.draw")
            }
            Text(facts)
                .font(.footnote)
                .foregroundStyle(.secondary)
            // Why it stopped, as this iPhone words the Mac's reason; a card from before reasons
            // has the Mac's words alone.
            if let reason = entry.card?.reason {
                Text(reason.line)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else if let detail = entry.card?.detail {
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("card")
    }

    /// The order, the provider that ran it, and when it was sent.
    private var facts: String {
        var facts: [String] = []
        if let result = entry.card?.result {
            facts.append(String(localized: "Order \(result)"))
        }
        if let provider = entry.card?.provider {
            facts.append(entry.card?.plan.map { "\(provider) (\($0))" } ?? provider)
        }
        facts.append(entry.seen.formatted(date: .abbreviated, time: .shortened))
        if let read = entry.contextRead {
            facts.append(String(localized: "Context read \(read.formatted(date: .omitted, time: .shortened))"))
        }
        return facts.joined(separator: " · ")
    }
}

/// How a card's state shows. No card yet is "Sent".
private struct Shown {
    let title: LocalizedStringResource
    let symbol: String
    let tint: Color

    init(_ state: LinkWire.CardState?) {
        switch state {
        case nil: (title, symbol, tint) = ("Sent", "paperplane", .secondary)
        case .accepted?: (title, symbol, tint) = ("Accepted", "tray.and.arrow.down", .secondary)
        case .working?: (title, symbol, tint) = ("Working", "gearshape.2", .blue)
        case .waitingForYou?: (title, symbol, tint) = ("Waiting for you", "faceid", .orange)
        case .completed?: (title, symbol, tint) = ("Completed", "checkmark.circle.fill", .green)
        case .refused?: (title, symbol, tint) = ("Refused", "hand.raised.fill", .orange)
        case .failed?: (title, symbol, tint) = ("Failed", "exclamationmark.triangle.fill", .red)
        case .cancelled?: (title, symbol, tint) = ("Cancelled", "xmark.circle", .secondary)
        }
    }
}
