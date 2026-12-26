import Link
import SwiftUI

/// What a site's form needs, on the sheet (milestone 9): open until it's answered or put off, or until it ends unanswered; then
/// the sheet says so until it's closed. The link owns it (`PhoneLink.answering`), and keeps what was typed while it's put off.
@MainActor
@Observable
final class BoxPrompt: Identifiable {
    nonisolated let id: UUID
    let ask: LinkWire.BoxAsk
    var stage: QuestionPrompt.Stage = .open
    /// The answer tapped in each list, by the box's place.
    var picked: [Int: Int] = [:]
    /// What's typed for each number, by the box's place.
    var typed: [Int: String] = [:]

    var isEnded: Bool {
        if case .ended = stage { true } else { false }
    }

    init(_ ask: LinkWire.BoxAsk) {
        id = ask.request
        self.ask = ask
    }

    func number(_ place: Int) -> LinkWire.BoxAsk.Typed { .init(typed[place] ?? "") }

    /// The answer to the box at `place`; nil until there's one that can be sent.
    func answer(_ place: Int) -> Int? {
        guard ask.boxes[place].kind == .number else { return picked[place] }
        return if case .number(let number) = number(place) { number } else { nil }
    }

    /// Every box's answer, in their order; nil until each has one.
    var answers: [Int]? {
        let given = ask.boxes.indices.compactMap(answer)
        return given.count == ask.boxes.count ? given : nil
    }

    /// How many numbers are too long to send, for the Mac's count of what the limit turns away.
    var tooLong: Int { ask.boxes.indices.count { ask.boxes[$0].kind == .number && number($0) == .tooLong } }
}

/// A site's form needs something nobody said (milestone 9, stepping in; m9-step-in.md): the form waits on the Mac, and the person
/// answers here once instead of starting over. Each question is the site's, in quotation marks and whole, under the site's
/// address, with the site's own answers to tap or a place for a number of three digits at most. Send, tapped before each has an
/// answer, says what's left. Not Now, or swiping the sheet down, puts it off with what was typed; Stop This Task ends the task
/// with nothing sent. While Threshold isn't in front, the questions and answers are hidden.
struct BoxSheet: View {
    @Environment(PhoneLink.self) private var link
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var size
    @Bindable var prompt: BoxPrompt
    /// Chosen once, as the sheet opens, as the question sheet's is: full height for more than one short question.
    @State private var detent: PresentationDetent
    @State private var earlyTaps = 0
    @FocusState private var typing: Int?

    /// `fullHeight`: the presenter's text size is an accessibility one.
    init(prompt: BoxPrompt, fullHeight: Bool) {
        self.prompt = prompt
        let boxes = prompt.ask.boxes
        self.detent = fullHeight || boxes.count > 1 || boxes.contains { $0.answers.count > 3 } ? .large : Self.short
    }

    /// The sheet's height for one question.
    private static let short = PresentationDetent.fraction(0.72)

    private var ask: LinkWire.BoxAsk { prompt.ask }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    QuestionHeader(ended: prompt.isEnded, title: title, addresses: [ask.site], task: link.task(ask.task))
                }
                if !prompt.isEnded { questions }
                if actionsInline {
                    Section { actions }
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                }
            }
            .contentMargins(.top, 8, for: .scrollContent)
            .safeAreaInset(edge: .bottom) {
                if !actionsInline { actions.pinnedBar() }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([Self.short, .large], selection: $detent)
        .presentationDragIndicator(.visible)
        // Opaque at the lower height too, as the question sheet is.
        .presentationBackground(Color(.systemGroupedBackground))
        .interactiveDismissDisabled(prompt.stage == .sending)
        .task(id: ask.request) {
            // Past its expiry it ends here too, as the Mac ends it.
            try? await Task.sleep(for: .seconds(max(0, ask.expires.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            link.drop(ask)
        }
    }

    /// At the accessibility sizes the buttons come after the questions instead of pinned beneath them.
    private var actionsInline: Bool { size.isAccessibilitySize && !prompt.isEnded }

    /// Which site asks, or how it ended.
    private var title: LocalizedStringResource {
        switch prompt.stage {
        case .ended(.expired): LocalizedStringResource("This question timed out, and the task stopped.", comment: "The question sheet, past its expiry.")
        case .ended(.withdrawn): LocalizedStringResource("The task stopped on your Mac.", comment: "The question sheet, when the Mac withdrew it.")
        default:
            ask.boxes.count == 1
                ? LocalizedStringResource("\(ask.site) needs an answer", comment: "The title of the sheet with a site's question that its form can't be sent without. The variable is the site's address.")
                : LocalizedStringResource("\(ask.site) needs \(ask.boxes.count) answers",
                                          comment: "The title of the sheet with several of a site's questions that its form can't be sent without. The variables are the site's address and how many, two or more.")
        }
    }

    private var reachable: Bool { link.status == .linked }
    private var busy: Bool { !reachable || prompt.stage == .sending }

    // MARK: - The questions

    private var questions: some View {
        ForEach(Array(ask.boxes.enumerated()), id: \.offset) { place, box in
            Section {
                // The site's own words, whole, as plain text.
                Text(verbatim: "“\(box.question)”")
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("box.question")
                switch box.kind {
                case .list: answers(box, place)
                case .number: number(box, place)
                }
            } footer: {
                if place == ask.boxes.count - 1 {
                    Text(ask.boxes.count == 1
                        ? LocalizedStringResource("Your answer goes to the site.", comment: "Under a site's question on its sheet.")
                        : LocalizedStringResource("Your answers go to the site.", comment: "Under a site's questions on their sheet."))
                }
            }
        }
        // The privacy reason hides only what is marked as private.
        .privacySensitive()
        .redacted(reason: phase == .active ? [] : .privacy)
    }

    private func answers(_ box: LinkWire.BoxAsk.Box, _ place: Int) -> some View {
        ForEach(Array(box.answers.enumerated()), id: \.offset) { index, words in
            Button {
                typing = nil
                prompt.picked[place] = index
            } label: {
                HStack {
                    Text(verbatim: words)
                        .foregroundStyle(Color.primary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    if prompt.picked[place] == index {
                        Image(systemName: "checkmark")
                            .fontWeight(.semibold)
                            .accessibilityHidden(true)
                    }
                }
                .contentShape(.rect)
            }
            .disabled(busy)
            .accessibilityAddTraits(prompt.picked[place] == index ? .isSelected : [])
            .accessibilityIdentifier("box.answer.\(place)")
        }
    }

    @ViewBuilder private func number(_ box: LinkWire.BoxAsk.Box, _ place: Int) -> some View {
        TextField(text: Binding(get: { prompt.typed[place] ?? "" }, set: { prompt.typed[place] = $0 }),
                  prompt: Text("Number", comment: "In the empty field for a number that a site's form needs.")) {
            Text(verbatim: box.question)
        }
        .keyboardType(.numberPad)
        .focused($typing, equals: place)
        .disabled(busy)
        .accessibilityIdentifier("box.number.\(place)")
        switch prompt.number(place) {
        case .tooLong:
            Text("Threshold can pass on three digits at most. Stop this task to do it yourself on the site.",
                 comment: "Under a number typed for a site's form that is longer than the app sends.")
                .font(.footnote)
                .foregroundStyle(Color.secondary)
                .accessibilityIdentifier("box.tooLong")
        case .other:
            Text("Only a whole number can be sent.", comment: "Under what was typed for a site's form that needs a number, when it has anything but digits.")
                .font(.footnote)
                .foregroundStyle(Color.secondary)
        case .nothing, .number: EmptyView()
        }
    }

    // MARK: - The buttons

    /// Sends the answers; before each box has one, it says so instead.
    private func send() {
        guard let answers = prompt.answers else {
            earlyTaps += 1
            AccessibilityNotification.Announcement(String(localized: stillNeeded)).post()
            return
        }
        typing = nil
        Task { await link.answer(prompt, answers) }
    }

    private var stillNeeded: LocalizedStringResource {
        ask.boxes.count == 1 ? LocalizedStringResource("Answer the question, then send.", comment: "After Send is tapped too early: the site's one question has no answer.")
            : LocalizedStringResource("Answer each question, then send.", comment: "After Send is tapped too early: more than one part has no answer.")
    }

    /// Pinned to the sheet's bottom edge: the time left or why nothing can be sent, Send, and Not Now and Stop This Task;
    /// Done once it has ended.
    private var actions: some View {
        VStack(spacing: 10) {
            if !prompt.isEnded {
                Group {
                    if !reachable {
                        Text("Your Mac isn't reachable. Your answer isn't sent until it is.")
                    } else if case .failed(let why) = prompt.stage {
                        Text(why)
                            .accessibilityIdentifier("box.failure")
                    } else if earlyTaps > 0, prompt.answers == nil {
                        Text(stillNeeded)
                            .fontWeight(.semibold)
                            .foregroundStyle(Color.primary)
                            .accessibilityIdentifier("box.unanswered")
                    } else {
                        Text("The task waits \(Text(timerInterval: Date()...max(Date(), ask.expires), countsDown: true)) for your answer.",
                             comment: "How long the question stays open. The variable is a countdown, such as 4:52.")
                    }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            Button {
                prompt.isEnded ? link.close(prompt) : send()
            } label: {
                HStack(spacing: 8) {
                    if prompt.stage == .sending {
                        ProgressView()
                        Text("Sending…")
                    } else {
                        Text(prompt.isEnded ? "Done" : "Send")
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!prompt.isEnded && busy)
            .sensoryFeedback(.warning, trigger: earlyTaps)
            .accessibilityIdentifier(prompt.isEnded ? "box.done" : "box.send")
            if !prompt.isEnded, prompt.stage != .sending {
                let row = size.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout())
                // Borderless, each its own, as the question sheet's: in a form row a plain button fires every button in the row.
                row {
                    Button { link.putOff(prompt) } label: {
                        Text("Not Now").frame(minHeight: 44).contentShape(.rect)
                    }
                    .accessibilityIdentifier("box.notNow")
                    if !size.isAccessibilitySize { Spacer() }
                    Button { Task { await link.stop(prompt) } } label: {
                        Text("Stop This Task").frame(minHeight: 44).contentShape(.rect)
                    }
                    .disabled(!reachable)
                    .accessibilityIdentifier("box.cancel")
                }
                .buttonStyle(.borderless)
                .font(.subheadline)
                .padding(.horizontal, 4)
            }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }
}
