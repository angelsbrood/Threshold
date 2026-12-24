import Fields
import Link
import SwiftUI

/// The composer (work item 7; milestone 6, item 6, DESIGN-Moments 4.1): the field at the
/// bottom, Messages-style, a round Send beside it, and one line under it that says where the
/// words go, or why Send is off. A task that holds a vault value is caught as it's typed, by
/// the same check `send` runs first: the line names the field and Send is off. Send is on only
/// while the Mac is linked: a task is never queued to leave later (the person, 2026-12-05).
struct Composer: View {
    @Environment(PhoneLink.self) private var link
    @State private var task = ""
    @State private var sending = false
    /// The vault field the task holds, checked a moment after the typing stops.
    @State private var held: AutofillField?
    /// Why the last send didn't go, until the task changes.
    @State private var failed: LocalizedStringResource?
    @FocusState private var typing: Bool
    @Environment(\.dynamicTypeSize) private var size
    /// The field's identity: a new one measures again (see the field).
    @State private var field = 0
    /// The text size changed while the field was being typed in.
    @State private var resized = false

    private var trimmed: String {
        task.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if link.status == .unpaired {
                HStack {
                    Text("Pair with your Mac to send tasks.")
                    Spacer()
                    NavigationLink("Pair") {
                        SettingsView()
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("task.pair")
                }
            } else {
                if let first = replyingTo {
                    // What the next task replies on (milestone 7, A7), from the card's Reply.
                    HStack(alignment: .firstTextBaseline) {
                        Label {
                            Text(Self.inReply(to: first))
                        } icon: {
                            Image(systemName: "arrowshape.turn.up.left")
                        }
                        .foregroundStyle(.homeSecondary)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("task.replying")
                        Spacer()
                        Button {
                            link.replying = nil
                        } label: {
                            Label {
                                Text("Don't Reply", comment: "Above the composer, after a card's Reply: the next task goes on no thread.")
                            } icon: {
                                Image(systemName: "xmark.circle.fill")
                            }
                            // The glyph is small at the footnote size: a full-size target around it.
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(.rect)
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .disabled(sending)
                        .accessibilityIdentifier("task.notReplying")
                    }
                    .font(.footnote)
                }
                HStack(alignment: .bottom, spacing: 8) {
                    TextField("What should Threshold do?", text: $task, axis: .vertical)
                        .lineLimit(1...5)
                        .focused($typing)
                        .disabled(sending)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 20))
                        // A vertical field grows with the text size but, empty, kept that height
                        // when the size came back down: two lines tall, it pushed the cards up by
                        // one line (milestone 7, A9: the audit's text sizes left it so, and the
                        // audit then judged each card's time at a frame its pixels had left). A
                        // new field measures again, but never while it's typed in, which would
                        // take the keyboard away: a size changed then waits for the typing to end.
                        .id(field)
                        .accessibilityIdentifier("task.input")
                    Button {
                        Task { await send() }
                    } label: {
                        if sending {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.up")
                                .fontWeight(.semibold)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.circle)
                    .controlSize(.large)
                    .disabled(link.status != .linked || sending || trimmed.isEmpty || held != nil)
                    .accessibilityLabel("Send")
                    .accessibilityIdentifier("task.send")
                }
                line
                    .font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .pinnedBar()
        .onChange(of: size) {
            if typing { resized = true } else { field += 1 }
        }
        .onChange(of: typing) { _, typing in
            if !typing, resized {
                resized = false
                field += 1
            }
        }
        .task(id: task) {
            failed = nil
            if task.isEmpty {
                held = nil
                return
            }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            held = link.held(in: task)
        }
        .onChange(of: held) { _, field in
            if let field {
                AccessibilityNotification.Announcement(String(localized: Self.holds(field))).post()
            }
        }
        #if DEBUG && targetEnvironment(simulator)
        .onAppear {
            if task.isEmpty, let prefill = Fixture.launched?.prefill { task = prefill }
        }
        #endif
    }

    /// Under the field: the value it holds, why the last send didn't go, the send under way,
    /// the link's state, or, while all is well, where the words go (rule 1).
    @ViewBuilder private var line: some View {
        if let held {
            Label {
                Text(Self.holds(held))
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("task.holds")
        } else if let failed {
            Text(failed)
                .accessibilityIdentifier("task.failed")
        } else if sending {
            Text("Sending to your Mac…")
                .foregroundStyle(.homeSecondary)
        } else {
            switch link.status {
            case .connecting:
                Text("Connecting to your Mac…")
                    .foregroundStyle(.homeSecondary)
            case .unreachable:
                Text("Your Mac isn't reachable. Tasks send on your home network.")
                    .foregroundStyle(.homeSecondary)
                    .accessibilityIdentifier("task.unreachable")
            case .linked, .unpaired:
                Text("Goes to your Mac. Claude sees a brief, never your details.")
                    .foregroundStyle(.homeSecondary)
                    .accessibilityIdentifier("task.line")
            }
        }
    }

    /// The task a reply goes on, while the card it came from is on this iPhone.
    private var replyingTo: TaskEntry? {
        link.replying.flatMap { id in link.tasks.first { $0.id == id } }
    }

    /// Above the field, while replying: the first task's words, or that they were withheld.
    static func inReply(to first: TaskEntry) -> LocalizedStringResource {
        if let text = first.text {
            return LocalizedStringResource("In reply to “\(text)”", comment: "Above the composer, after a card's Reply: the next task goes on that task's thread. The variable is that task's words.")
        }
        return LocalizedStringResource("In reply to an earlier task", comment: "Above the composer, after a card's Reply, when that task's words were withheld.")
    }

    static func holds(_ field: AutofillField) -> LocalizedStringResource {
        LocalizedStringResource("This has your \(field.nameInSentence) in it. Take it out: Threshold fills it in from your vault when a site asks, after your Face ID.",
                                comment: "Under the composer, as a task is typed. The variable is a vault field's name, mid-sentence, such as \"street address\".")
    }

    private func send() async {
        // The keyboard goes first, so the new card shows; and the field, read-only while it
        // sends, has no focus to take back after.
        typing = false
        sending = true
        defer { sending = false }
        let sent = await link.send(task, source: .typed, thread: replyingTo?.id)
        switch sent {
        case .sent:
            task = ""
            link.replying = nil
        case .holds(let field?):
            held = field
        default:
            failed = sent.words
        }
    }
}

extension PhoneLink.Sent {
    /// What the app and the App Intent say. A refusal names the field, never its value.
    var words: LocalizedStringResource {
        switch self {
        case .sent:
            LocalizedStringResource("Sent. Threshold may ask you something first.", comment: "Siri's reply when a task reached the Mac.")
        case .holds(let field?):
            LocalizedStringResource("Your \(field.nameInSentence) is in this task. Take it out: Threshold fills it in from your vault when a site asks, after your Face ID.",
                                    comment: "Why a task wasn't sent. The variable is a vault field's name, mid-sentence, such as \"email\".")
        case .holds(nil):
            LocalizedStringResource("Something from your vault is in this task. Take it out: Threshold fills it in when a site asks, after your Face ID.",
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

/// One card per task, oldest first, so the newest sits by the composer (work item 7; milestone
/// 6, items 5 and 6). They scroll in the home's ScrollView, which hosts their swipes. A tap opens the card's
/// detail, or, for a question put off, the question again. A task that hasn't finished can be
/// cancelled with a swipe, after a confirmation; a finished card can be deleted from this
/// iPhone (the Mac keeps its own record).
struct Cards: View {
    @Environment(PhoneLink.self) private var link

    var body: some View {
        if link.tasks.isEmpty {
            ContentUnavailableView("No tasks yet", systemImage: "tray", description: Text("Each task you send appears here as a card."))
                .padding(.top, 80)
        } else {
            LazyVStack(spacing: 10) {
                ForEach(link.tasks.reversed()) { entry in
                    CardItem(entry: entry)
                }
            }
            .padding()
        }
    }
}

/// One card in the list, with its tap and its swipes. The cancel's confirmation hangs off the
/// card it cancels.
private struct CardItem: View {
    @Environment(PhoneLink.self) private var link
    let entry: TaskEntry
    @State private var cancelling: TaskEntry?

    /// What a swipe offers: Delete once the task is over, Cancel Task while the Mac runs it,
    /// nothing before the Mac has taken it or while it can't be reached.
    private enum Swipe { case delete, cancel }

    private var swipe: Swipe? {
        if entry.isFinal { .delete } else if entry.card != nil, link.status == .linked { .cancel } else { nil }
    }

    /// What a tap on a card that needs an answer opens.
    private var hint: Text {
        if link.waiting(for: entry.id) != nil { return Text("Opens the question") }
        if link.waitingChoice(for: entry.id) != nil { return Text("Opens the choice", comment: "A card's hint when a choice of options waits for an answer.") }
        return Text("Opens the calendar request", comment: "A card's hint when a calendar grant waits for an answer.")
    }

    var body: some View {
        Group {
            if let waiting = link.putOffRequest(for: entry.id), !entry.isFinal {
                Button {
                    link.reopen(waiting.request)
                } label: {
                    CardRow(entry: entry, waiting: waiting.expires)
                }
                .accessibilityIdentifier("card")
                .accessibilityHint(hint)
            } else {
                NavigationLink {
                    CardDetail(id: entry.id)
                } label: {
                    CardRow(entry: entry)
                }
                .accessibilityIdentifier("card")
            }
        }
        .buttonStyle(CardStyle())
        .swipeActions {
            switch swipe {
            case .delete:
                Button("Delete", systemImage: "trash", role: .destructive) {
                    Task { await link.delete(entry.id) }
                }
                .accessibilityIdentifier("card.delete")
            case .cancel:
                Button("Cancel Task", systemImage: "xmark") {
                    cancelling = entry
                }
                .tint(.red)
                .accessibilityIdentifier("card.cancel")
            case nil:
                EmptyView()
            }
        }
        // iOS 27.0's container keeps the actions a row had when it first appeared, so a card
        // that finished on screen still offered none, or Cancel Task. A new identity for each
        // set of actions makes it read them again.
        .id(swipe)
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

/// A card's look: a rounded tile on the grouped background, dimmed while it's pressed.
private struct CardStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 20))
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(.rect(cornerRadius: 20))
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
            Text(entry.seen, format: Calendar.current.isDateInToday(entry.seen) ? .dateTime.hour().minute() : .dateTime.month(.abbreviated).day())
                .font(.caption)
                .foregroundStyle(.homeSecondary)
            if let text = entry.text {
                Text(text)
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
                    .foregroundStyle(.homeSecondary)
                    .accessibilityIdentifier("card.waiting")
            } else {
                line
                    .font(.footnote)
                    .foregroundStyle(.homeSecondary)
                    .accessibilityIdentifier("card.line")
            }
        }
        .accessibilityElement(children: .combine)
        .task(id: words?.key) {
            if let words { await link.wording.write(words.key, words.request) }
        }
    }

    private var words: CardWords? { entry.card.flatMap(CardWords.init) }

    /// The line under the phase: what it came to, or why it stopped, in the phone's words. What
    /// it came to is the card's words' title (milestone 9, C2), checked with its lines, less a Done
    /// the phase says already; a check of Threshold's that failed afterwards is said in its place.
    @ViewBuilder private var line: some View {
        if let card = entry.card {
            switch card.state {
            case .completed:
                if card.reason == .checkFailed, let line = link.line(of: card) {
                    Text(line)
                } else if let words {
                    if let wording = link.wording.words(words.key, words.request), let line = PhoneWording.line(words.request, wording) {
                        AddressText(verbatim: line, addresses: CardDetail.addresses(card.footprint))
                    }
                } else if let line = link.line(of: card) {
                    Text(line)
                } else if let result = card.result {
                    // The confirmation's reference, such as an order's number (milestone 6 breadth).
                    Text("Confirmed: reference \(result)", comment: "A finished card's line. The variable is the site's confirmation reference, such as an order's or a booking's number.")
                }
            case .refused, .failed:
                if let line = link.line(of: card) {
                    Text(line)
                } else if let detail = card.detail {
                    Text(verbatim: detail)
                }
            case .cancelled:
                Text(link.line(of: card) ?? LocalizedStringResource("You cancelled this task.", comment: "A cancelled card's line."))
            case .working:
                if let provider = card.provider {
                    Text("\(CardDetail.name(of: provider)) is working on it.", comment: "A running card's line. The variable names the agent.")
                }
            case .waitingForYou:
                Text("Ready to approve with Face ID.", comment: "A card whose task waits for the person's Face ID.")
            case .accepted:
                // Waiting its turn behind another run (milestone 8, B1): why it hasn't started.
                if card.queued == true {
                    Text("Your Mac runs one task at a time.", comment: "A card's line while it waits its turn behind another task.")
                }
            }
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
        case .accepted? where entry.card?.queued == true: (title, symbol, tint) = ("Waiting its turn", "clock", .secondary)
        case .accepted?: (title, symbol, tint) = ("Reading your notes", "text.magnifyingglass", .secondary)
        case .working?: (title, symbol, tint) = ("Working", "ellipsis.circle", .blue)
        case .waitingForYou?: (title, symbol, tint) = ("Ready for Face ID", "faceid", .orange)
        case .completed?: (title, symbol, tint) = ("Done", "checkmark.circle", .green)
        case .refused?, .cancelled?: (title, symbol, tint) = ("Stopped", "stop.circle", .orange)
        case .failed?: (title, symbol, tint) = ("Didn't finish", "exclamationmark.triangle", .red)
        }
    }
}

private extension ShapeStyle where Self == Color {
    /// The home's secondary text (milestone 8, B4): the cards' times, lines and countdowns, the
    /// composer's footer and the reply line. The system's secondary label is #8A8A8E on white in
    /// light, 3.44:1, under the 4.5:1 small text needs; this is #6B6B70 there, 5.3:1 on white and
    /// 4.75:1 on the grouped grey, and #505056 with Increase Contrast. Dark keeps the system's.
    static var homeSecondary: Color {
        Color(UIColor { traits in
            guard traits.userInterfaceStyle != .dark else { return .secondaryLabel }
            return traits.accessibilityContrast == .high
                ? UIColor(red: 80 / 255, green: 80 / 255, blue: 86 / 255, alpha: 1)
                : UIColor(red: 107 / 255, green: 107 / 255, blue: 112 / 255, alpha: 1)
        })
    }
}
