import Link
import SwiftUI

/// One choice on the sheet (milestone 7, A5): open until its pick is sent or it's put off, or
/// until it ends unanswered, past its expiry or withdrawn by the Mac; then the sheet says so
/// until it's closed. The link owns it (`PhoneLink.choosing`).
@MainActor
@Observable
final class ChoicePrompt: Identifiable {
    nonisolated let id: UUID
    let choice: LinkWire.ChoiceAsk
    var stage: QuestionPrompt.Stage = .open

    var isEnded: Bool {
        if case .ended = stage { true } else { false }
    }

    init(_ choice: LinkWire.ChoiceAsk) {
        id = choice.request
        self.choice = choice
    }
}

/// A task split between agents asks which of its researcher's options its buyer goes on with
/// (milestone 7, A5; DESIGN-Moments 6.3). The title is the question, "Which one?", and each of
/// up to three rows is the site's own name, price and host, never a model's words. One tap
/// sends the pick. Not Now, or swiping the sheet down, puts it off: the card then says it needs
/// an answer, and a tap opens it again. Stop This Task stops the task. A row that held one of
/// the person's details never shows, and the footer counts it. While Threshold isn't in front,
/// the task's words and the rows are hidden.
struct ChoiceSheet: View {
    @Environment(PhoneLink.self) private var link
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var size
    let prompt: ChoicePrompt
    /// Tall enough for three rows under the title and above the buttons (at medium the third was
    /// cut, 2026-12-12), or full at the accessibility text sizes; chosen once, as the sheet
    /// opens, as the question sheet's is.
    @State private var detent: PresentationDetent
    /// The row tapped, which shows a check while its pick is sent.
    @State private var picked: ChoiceOption.ID?

    /// `fullHeight`: the presenter's text size is an accessibility one.
    init(prompt: ChoicePrompt, fullHeight: Bool) {
        self.prompt = prompt
        self.detent = fullHeight ? .large : Self.rows
    }

    /// The sheet's height for its rows.
    private static let rows = PresentationDetent.fraction(0.72)

    private var choice: LinkWire.ChoiceAsk { prompt.choice }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    QuestionHeader(ended: prompt.isEnded, title: title, task: link.task(choice.task))
                }
                if !prompt.isEnded { options }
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
        .presentationDetents([Self.rows, .large], selection: $detent)
        .presentationDragIndicator(.visible)
        // Opaque at the medium height too, as the question sheet is.
        .presentationBackground(Color(.systemGroupedBackground))
        .interactiveDismissDisabled(prompt.stage == .sending)
        .task(id: choice.request) {
            // Past its expiry the choice ends here too, as the Mac ends it.
            try? await Task.sleep(for: .seconds(max(0, choice.expires.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            link.drop(choice)
        }
    }

    /// At the accessibility sizes the buttons come after the rows instead of pinned beneath them.
    private var actionsInline: Bool { size.isAccessibilitySize && !prompt.isEnded }

    /// The question, or how it ended.
    private var title: LocalizedStringResource {
        switch prompt.stage {
        case .ended(.expired): LocalizedStringResource("This choice timed out, and the task stopped.", comment: "The choice sheet, past its expiry.")
        case .ended(.withdrawn): LocalizedStringResource("The task stopped on your Mac.", comment: "The choice sheet, when the Mac withdrew it.")
        default: LocalizedStringResource("Which one?", comment: "The choice sheet's title: which of the options a task found it should go on with.")
        }
    }

    private var reachable: Bool {
        link.status == .linked
    }

    private var busy: Bool {
        !reachable || prompt.stage == .sending
    }

    // MARK: - The rows

    private var options: some View {
        Section {
            ForEach(choice.options) { option in
                Button {
                    picked = option.id
                    Task { await link.choose(prompt, option.id) }
                } label: {
                    OptionRow(option: option, picked: picked == option.id && prompt.stage == .sending)
                }
                .disabled(busy)
                .accessibilityIdentifier("choice.option")
            }
        } footer: {
            if choice.dropped > 0 {
                Text("Threshold left out ^[\(choice.dropped) option](inflect: true) that held one of your details.",
                     comment: "The choice sheet's footer: options a tripwire kept from the phone. The variable is a count.")
                    .accessibilityIdentifier("choice.dropped")
            }
        }
        .redacted(reason: phase == .active ? [] : .privacy)
    }

    // MARK: - The buttons

    /// Pinned to the sheet's bottom edge: the time left, why nothing can be sent, and Not Now
    /// and Stop This Task; Done once the choice has ended.
    private var actions: some View {
        VStack(spacing: 10) {
            if !prompt.isEnded {
                if !reachable {
                    Text("Your Mac isn't reachable. Nothing is sent until it is.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else if case .failed(let why) = prompt.stage {
                    Text(why)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("choice.failure")
                } else {
                    Text("The task waits \(Text(timerInterval: Date()...max(Date(), choice.expires), countsDown: true)) for your pick.",
                         comment: "How long the choice stays open. The variable is a countdown, such as 4:52.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            if prompt.isEnded {
                Button {
                    link.close(prompt)
                } label: {
                    Text("Done").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .accessibilityIdentifier("choice.done")
            } else if prompt.stage != .sending {
                let row = size.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout())
                // Borderless, each its own, as the question sheet's: in a form row a plain
                // button fires every button in the row.
                row {
                    Button { link.putOff(prompt) } label: {
                        Text("Not Now").frame(minHeight: 44).contentShape(.rect)
                    }
                    .accessibilityIdentifier("choice.notNow")
                    if !size.isAccessibilitySize { Spacer() }
                    Button { Task { await link.stop(prompt) } } label: {
                        Text("Stop This Task").frame(minHeight: 44).contentShape(.rect)
                    }
                    .disabled(!reachable)
                    .accessibilityIdentifier("choice.cancel")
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

/// One option: its name, in the tint, as a tappable row's is; then its price and site, and its
/// detail when it has one, in grey (in the tint's secondary shade they failed contrast). A
/// spinner while its pick is sent.
private struct OptionRow: View {
    let option: ChoiceOption
    let picked: Bool

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: option.name)
                Text(verbatim: [option.price, option.host].compactMap(\.self).joined(separator: " · "))
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
                if let detail = option.detail {
                    Text(verbatim: detail)
                        .font(.footnote)
                        .foregroundStyle(Color.secondary)
                }
            }
            Spacer()
            if picked {
                ProgressView()
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(picked ? .isSelected : [])
    }
}
