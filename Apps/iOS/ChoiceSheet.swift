import Fields
import Grants
import Household
import Link
import SwiftUI
import Wording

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

/// A task asks which of the options its site offers it goes on with (milestone 7, A5;
/// DESIGN-Moments 6.3; any choice the local layer can't pick since milestone 9, C3). The title is
/// the question, "Which one?", and each row is the option's facts from the site's own records,
/// never a model's words, grouped under the site they're on; or, for a choice nothing decided and
/// no record types (the person's review, question 5), the page's question and options as the site
/// writes them, plain text cut to a set length, under Threshold's fixed words. One tap
/// sends the pick. A choice of more options than the sheet holds comes in parts, those that fit what
/// was decided first: a last row of its own says how many others there are, and brings them on. Not Now, or
/// swiping the sheet down, puts it off: the card then says it needs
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
        // More than three rows (a cinema's showtimes, C6, hold up to twelve): full height from the start.
        self.detent = fullHeight || prompt.choice.options.count > 3 || prompt.choice.more > 0 ? .large : Self.rows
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
                if !prompt.isEnded, choice.more > 0 { Section { others } }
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

    private func pick(_ option: ChoiceOption) {
        picked = option.id
        Task { await link.choose(prompt, option.id) }
    }

    /// The row under a part's options, in a group of its own, never among the site's words (track C,
    /// 2026-12-23): how many others the choice has. A tap brings on the next part,
    /// round to the first again, and picks nothing.
    private var others: some View {
        Button {
            picked = LinkWire.ChoiceAsk.others
            Task { await link.choose(prompt, LinkWire.ChoiceAsk.others) }
        } label: {
            HStack {
                Text("Show ^[\(choice.more) Other Option](inflect: true)",
                     comment: "The choice sheet's last row, when the choice has more options than the sheet holds: it shows the next of them. The variable is how many aren't shown here.")
                Spacer(minLength: 8)
                if picked == LinkWire.ChoiceAsk.others, prompt.stage == .sending {
                    ProgressView()
                        .accessibilityHidden(true)
                }
            }
            .contentShape(.rect)
        }
        .disabled(busy)
        .accessibilityIdentifier("choice.others")
    }

    /// The options, grouped by the site they're on, in the choice's order (milestone 9, C2: any
    /// choice's rows are facts). The journal's mark is beside a row when the phone's trigger
    /// check gave one (milestone 8, C6): marks never sort, hide or recolour a row, and they stay on
    /// this iPhone; the pick goes back alone.
    private var options: some View {
        let marks = link.marks[choice.request] ?? [:]
        let notes = link.notes(for: choice)
        let hosts = choice.options.reduce(into: [String]()) { hosts, option in
            if !hosts.contains(option.host) { hosts.append(option.host) }
        }
        return ForEach(hosts, id: \.self) { host in
            Section {
                if let question = choice.question, !question.isEmpty {
                    // The site's own words, as plain text (question 5).
                    Text(verbatim: question)
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("choice.question")
                }
                ForEach(choice.options.filter { $0.host == host }) { option in
                    OptionRow(option: option, marks: marks[option.id] ?? [], notes: notes[option.id] ?? [], picked: picked == option.id && prompt.stage == .sending, busy: busy) {
                        pick(option)
                    }
                }
            } header: {
                // In words, not the host alone, which reads as a code (C2's moments).
                if choice.question != nil {
                    AddressText(LocalizedStringResource("\(host) offers these choices, in its own words.",
                                                        comment: "The choice sheet's header over options shown as the site writes them, with its question. The variable is the site's address."),
                                addresses: [host])
                        .accessibilityIdentifier("choice.siteWords")
                } else {
                    AddressText(LocalizedStringResource("Options at \(host)", comment: "The choice sheet's header over a site's options. The variable is the site's address."),
                                addresses: [host])
                }
            } footer: {
                if host == hosts.last {
                    VStack(alignment: .leading, spacing: 6) {
                        if !marks.isEmpty {
                            Text("Marks come from your headache journal on this iPhone. Only your pick goes to your Mac.",
                                 comment: "The choice sheet's footer under the options, when the journal marked some.")
                                .accessibilityIdentifier("choice.marksFooter")
                        }
                        if !notes.isEmpty {
                            Text(notes.values.joined().count == 1
                                ? LocalizedStringResource("The mark comes from a note in your vault. Only the answer you tap is used.",
                                                          comment: "The choice sheet's footer under the options, when one of the person's notes points to one of them.")
                                : LocalizedStringResource("The marks come from notes in your vault. Only the answer you tap is used.",
                                                          comment: "The choice sheet's footer under the options, when two of the person's notes point to options."))
                                .accessibilityIdentifier("choice.notesFooter")
                        }
                        if choice.dropped > 0 {
                            Text("Threshold left out ^[\(choice.dropped) option](inflect: true) that held one of your details.",
                                 comment: "The choice sheet's footer: options a tripwire kept from the phone. The variable is a count.")
                                .accessibilityIdentifier("choice.dropped")
                        }
                    }
                }
            }
        }
        // The privacy reason hides only what is marked as private.
        .privacySensitive()
        .redacted(reason: phase == .active ? [] : .privacy)
    }

    // MARK: - The buttons

    /// Pinned to the sheet's bottom edge: the time left, why nothing can be sent, and Not Now
    /// and Stop This Task; Done once the choice has ended.
    private var actions: some View {
        VStack(spacing: 10) {
            if !prompt.isEnded {
                if !reachable {
                    Text("Your Mac isn't reachable. Your answer isn't sent until it is.")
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

/// One option (milestone 9, C2: any choice's row): its first fact, its name, in the tint, as a
/// tappable row's is; then its other facts as this iPhone renders them, in grey (in the tint's
/// secondary shade they failed contrast); beside it the journal's mark when it has one, a symbol
/// and a word, never colour alone. Tapping the row sends the pick; tapping the mark says why, in
/// counts, under the row, and sends nothing. A spinner while its pick is sent. An answer one of
/// the person's own notes points to (milestone 9) has a mark of the same kind: tapping it shows the
/// note from this iPhone's vault under the row, and sends nothing.
struct OptionRow: View {
    let option: ChoiceOption
    let marks: [ShowingMark]
    let notes: [ContextEntry]
    let picked: Bool
    let busy: Bool
    let pick: () -> Void
    @State private var explained = false
    @State private var noted = false

    var body: some View {
        let shown = Rendering().shown(option.facts)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                // Borderless, each its own: in a form row a plain button fires every button in the row.
                Button(action: pick) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: shown.first?.shown ?? option.id)
                            if shown.count > 1 {
                                Text(verbatim: shown.dropFirst().map(\.shown).joined(separator: " · "))
                                    .font(.subheadline)
                                    .foregroundStyle(Color.secondary)
                            }
                        }
                        // A button centres its label's lines; a row's facts wrap from the leading edge.
                        .multilineTextAlignment(.leading)
                        // Whole, however long: opening the mark's reason under the row cut its facts
                        // to one line, the time and the format gone.
                        .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        if picked {
                            ProgressView()
                                .accessibilityHidden(true)
                        }
                    }
                    .contentShape(.rect)
                }
                .disabled(busy)
                .accessibilityAddTraits(picked ? .isSelected : [])
                .accessibilityIdentifier("choice.option")
                if let mark = marks.first {
                    Button {
                        explained.toggle()
                    } label: {
                        MarkLabel(word: Text(Self.word(mark.basis)), symbol: mark.basis == .journal ? "book.closed" : "questionmark.circle")
                    }
                    .accessibilityHint(Text("Says why this option is marked.", comment: "The hint on an option's mark on the choice sheet."))
                    .accessibilityIdentifier("choice.mark.\(mark.basis.rawValue)")
                }
                if !notes.isEmpty {
                    Button {
                        noted.toggle()
                    } label: {
                        MarkLabel(word: Text("Your note", comment: "A mark on an answer: one of the person's own notes points to it."), symbol: "note.text")
                    }
                    .accessibilityHint(Text("Shows the note that points to this answer.", comment: "The hint on a note's mark on the choice sheet."))
                    .accessibilityIdentifier("choice.mark.note")
                }
            }
            .buttonStyle(.borderless)
            if explained {
                ForEach(marks, id: \.self) { mark in
                    Text(Self.why(mark, advisories: option.advisories))
                        .font(.footnote)
                        .foregroundStyle(Color.secondary)
                        .accessibilityIdentifier("choice.why")
                }
            }
            if noted {
                ForEach(notes) { note in
                    Text(verbatim: note.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .font(.footnote)
                        .foregroundStyle(Color.secondary)
                        .padding(.leading, 12)
                        .overlay(alignment: .leading) {
                            Capsule().fill(.tertiary).frame(width: 3)
                        }
                        .accessibilityIdentifier("choice.note")
                }
            }
        }
    }

    static func word(_ basis: ShowingMark.Basis) -> LocalizedStringResource {
        switch basis {
        case .journal: LocalizedStringResource("Journal", comment: "A mark on an option: a typed advisory matches a trigger in the headache journal.")
        case .might: LocalizedStringResource("Might", comment: "A mark on an option: Apple's on-device model thinks it might set off a migraine.")
        }
    }

    /// Why, in counts: the site's advisory and how many of the journal's migraines noted the
    /// trigger; or that Apple's model read the option's facts.
    static func why(_ mark: ShowingMark, advisories: [ShowingAdvisory]) -> LocalizedStringResource {
        let flagged = advisories.filter { $0.trigger == mark.trigger }.map { advisory in
            switch advisory {
            case .flashingLights: String(localized: "flashing lights", comment: "A site's advisory, in a sentence: the option has flashing lights.")
            case .veryLoud: String(localized: "very loud sound", comment: "A site's advisory, in a sentence: the option is very loud.")
            case .threeD: String(localized: "3D", comment: "A site's advisory, in a sentence: the option is in 3D.")
            }
        }.formatted(.list(type: .and))
        switch (mark.basis, mark.trigger) {
        case (.journal, .sound):
            return LocalizedStringResource("The site notes \(flagged) for this one. Your headache journal on this iPhone noted loud sound before ^[\(mark.count) migraine](inflect: true).",
                                           comment: "Why an option is marked Journal, for sound. The first variable is the site's advisories; the second is a count.")
        case (.journal, _):
            return LocalizedStringResource("The site notes \(flagged) for this one. Your headache journal on this iPhone noted bright or flashing light before ^[\(mark.count) migraine](inflect: true).",
                                           comment: "Why an option is marked Journal, for light. The first variable is the site's advisories; the second is a count.")
        case (.might, .sound):
            return LocalizedStringResource("Might be loud: Apple's model on this iPhone read what the site says of it. The site didn't flag it.",
                                           comment: "Why an option is marked Might, for sound.")
        case (.might, _):
            return LocalizedStringResource("Might be bright or flashing: Apple's model on this iPhone read what the site says of it. The site didn't flag it.",
                                           comment: "Why an option is marked Might, for light.")
        }
    }
}

/// A mark beside an option: a symbol in the tint and its word in the primary colour, since the
/// tint fails contrast at the footnote's size on a dark row (4.3 to 1). Its tap area is 44 points
/// tall, all of it the mark's (milestone 8, B4: the audit found the footnote's too small); from
/// the top, so it runs down beside the row's facts and the row keeps its height.
private struct MarkLabel: View {
    let word: Text
    let symbol: String

    var body: some View {
        Label {
            word.foregroundStyle(Color.primary)
        } icon: {
            Image(systemName: symbol)
        }
        .labelStyle(.titleAndIcon)
        .font(.footnote)
        .frame(minHeight: 44, alignment: .top)
        .contentShape(.rect)
    }
}
