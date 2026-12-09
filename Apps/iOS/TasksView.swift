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

/// One card per task, newest first (work item 7; milestone 6, item 5). A tap opens the card's
/// detail, or, for a question put off, the question again. A task that hasn't finished can be
/// cancelled with a swipe, after a confirmation; a finished card can be deleted from this
/// iPhone (the Mac keeps its own record).
struct Cards: View {
    @Environment(PhoneLink.self) private var link

    var body: some View {
        Section("Tasks") {
            if link.tasks.isEmpty {
                ContentUnavailableView("No tasks yet", systemImage: "tray", description: Text("Each task you send appears here as a card."))
            } else {
                ForEach(link.tasks) { entry in
                    CardItem(entry: entry)
                }
            }
        }
    }
}

/// One card in the list, with its tap and its swipes. The cancel's confirmation hangs off the
/// card it cancels.
private struct CardItem: View {
    @Environment(PhoneLink.self) private var link
    let entry: TaskEntry
    @State private var cancelling: TaskEntry?

    var body: some View {
        Group {
            if let question = link.waiting(for: entry.id), !entry.isFinal {
                Button {
                    link.reopen(question.request)
                } label: {
                    CardRow(entry: entry, waiting: question.expires)
                }
                .tint(.primary)
                .accessibilityIdentifier("card")
                .accessibilityHint("Opens the question")
            } else {
                NavigationLink {
                    CardDetail(id: entry.id)
                } label: {
                    CardRow(entry: entry)
                }
                .accessibilityIdentifier("card")
            }
        }
        .swipeActions {
            if entry.isFinal {
                Button("Delete", systemImage: "trash", role: .destructive) {
                    Task { await link.delete(entry.id) }
                }
            } else if entry.card != nil, link.status == .linked {
                Button("Cancel Task", systemImage: "xmark") {
                    cancelling = entry
                }
                .tint(.red)
            }
        }
        // On an iPhone the dialog hides its cancel button: a tap outside keeps the task.
        .confirmationDialog("Cancel this task?", item: $cancelling, titleVisibility: .visible) { entry in
            Button("Cancel Task", role: .destructive) {
                Task { await link.cancel(entry.id) }
            }
            .accessibilityIdentifier("card.cancel.confirm")
            Button("Keep It Running", role: .cancel) {}
        } message: { _ in
            Text("Your Mac stops it where it is. Nothing more is sent.", comment: "Why a task can be cancelled safely.")
        }
    }
}

/// A task's card in the list (DESIGN-Moments 6.1): the task's words, its phase in one word and
/// a symbol, and one plain line. Who learned what is in the detail.
struct CardRow: View {
    @Environment(PhoneLink.self) private var link
    let entry: TaskEntry
    /// When the task's question, put off, expires.
    var waiting: Date?

    var body: some View {
        let phase = Phase(entry, waiting: waiting != nil)
        VStack(alignment: .leading, spacing: 4) {
            if let text = entry.text {
                Text(text)
                    .lineLimit(4)
            } else {
                Text("The task's text was withheld.")
                    .italic()
            }
            Label {
                Text(phase.title)
            } icon: {
                Image(systemName: phase.symbol)
                    .foregroundStyle(phase.tint)
                    .symbolEffect(.pulse, isActive: entry.card?.state == .working)
            }
            .font(.subheadline.weight(.medium))
            .accessibilityIdentifier("card.state")
            if let waiting {
                Text("\(Text(timerInterval: Date()...max(Date(), waiting), countsDown: true)) left to answer.",
                     comment: "A card whose question was put off. The variable is a countdown, such as 4:12.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("card.waiting")
            } else if let line {
                Text(line)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("card.line")
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// The line under the phase: what it came to, or why it stopped, in the phone's words.
    private var line: LocalizedStringResource? {
        guard let card = entry.card else { return nil }
        switch card.state {
        case .completed:
            if let release = card.footprint?.releases.last, let order = release.order {
                let label = link.vault.labels[release.profile] ?? String(localized: "a profile not on this iPhone")
                return LocalizedStringResource("Ordered \(order.summary), to \(label).",
                                               comment: "A finished card's line. The first variable is the order, such as 2 × Canvas tote bag, $36.00; the second a profile's label.")
            }
            if let reason = card.reason { return reason.line }
            return card.result.map { LocalizedStringResource("Order \($0)", comment: "A finished card's line. The variable is the shop's order number.") }
        case .refused, .failed:
            return card.reason?.line ?? card.detail.map { LocalizedStringResource(stringLiteral: $0) }
        case .cancelled:
            return card.reason?.line ?? LocalizedStringResource("You cancelled this task.", comment: "A cancelled card's line.")
        case .working:
            return card.provider.map { LocalizedStringResource("\(CardDetail.name(of: $0)) is working on it.", comment: "A running card's line. The variable names the agent.") }
        case .waitingForYou:
            return LocalizedStringResource("Your order is ready to check and send.", comment: "A card whose release waits for Face ID.")
        case .accepted:
            return nil
        }
    }
}

/// A card's phase (DESIGN-Moments 6.1): one word and one symbol, from the card's state and what
/// this iPhone knows (a question put off). The symbol carries the colour; the words keep the
/// text colours, which pass contrast.
struct Phase {
    let title: LocalizedStringResource
    let symbol: String
    let tint: Color

    init(_ entry: TaskEntry, waiting: Bool) {
        if waiting, !entry.isFinal {
            (title, symbol, tint) = ("Needs an answer", "questionmark.bubble", .orange)
            return
        }
        switch entry.card?.state {
        case nil: (title, symbol, tint) = ("Sending", "arrow.up.circle", .secondary)
        case .accepted?: (title, symbol, tint) = ("Reading your notes", "text.magnifyingglass", .secondary)
        case .working?: (title, symbol, tint) = ("Working", "ellipsis.circle", .blue)
        case .waitingForYou?: (title, symbol, tint) = ("Ready for Face ID", "faceid", .orange)
        case .completed?: (title, symbol, tint) = ("Done", "checkmark.circle", .green)
        case .refused?, .cancelled?: (title, symbol, tint) = ("Stopped", "stop.circle", .orange)
        case .failed?: (title, symbol, tint) = ("Didn't finish", "exclamationmark.triangle", .red)
        }
    }
}
