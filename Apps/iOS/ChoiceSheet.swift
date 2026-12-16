import Grants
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
        // A cinema's showtimes (C6) hold up to twelve rows: full height from the start.
        self.detent = fullHeight || prompt.choice.options.contains { $0.showing != nil } ? .large : Self.rows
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

    @ViewBuilder private var options: some View {
        if choice.options.contains(where: { $0.showing != nil }) { showings } else { plainOptions }
    }

    private func pick(_ option: ChoiceOption) {
        picked = option.id
        Task { await link.choose(prompt, option.id) }
    }

    /// A cinema's showtimes (milestone 8, C6; DESIGN-Outline 8.3): grouped by its sites, in its
    /// order, each row the film, its time, format and price, with the journal's mark beside it
    /// when the phone's trigger check gave one. The marks never sort, hide or recolour a row,
    /// and they stay on this iPhone: the pick goes back alone.
    private var showings: some View {
        let marks = link.marks[choice.request] ?? [:]
        let sites = choice.options.reduce(into: [String]()) { sites, option in
            if let site = option.showing?.site, !sites.contains(site) { sites.append(site) }
        }
        return ForEach(sites, id: \.self) { site in
            Section {
                ForEach(choice.options.filter { $0.showing?.site == site }) { option in
                    ShowingRow(option: option, marks: marks[option.id] ?? [], picked: picked == option.id && prompt.stage == .sending, busy: busy) {
                        pick(option)
                    }
                }
            } header: {
                Text(verbatim: site)
            } footer: {
                if site == sites.last {
                    VStack(alignment: .leading, spacing: 6) {
                        if !marks.isEmpty {
                            Text("Marks come from your headache journal on this iPhone. Only your pick goes to your Mac.",
                                 comment: "The choice sheet's footer under a cinema's showtimes, when the journal marked some.")
                                .accessibilityIdentifier("choice.marksFooter")
                        }
                        if choice.dropped > 0 { dropped }
                    }
                }
            }
        }
        .redacted(reason: phase == .active ? [] : .privacy)
    }

    private var dropped: some View {
        Text("Threshold left out ^[\(choice.dropped) option](inflect: true) that held one of your details.",
             comment: "The choice sheet's footer: options a tripwire kept from the phone. The variable is a count.")
            .accessibilityIdentifier("choice.dropped")
    }

    private var plainOptions: some View {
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

/// One showing (C6): the film in the tint, as a tappable row's is, then its time, format and
/// price in grey; beside it the journal's mark when it has one, a symbol and a word, never
/// colour alone. Tapping the row sends the pick; tapping the mark says why, in counts, under
/// the row, and sends nothing.
struct ShowingRow: View {
    let option: ChoiceOption
    let marks: [ShowingMark]
    let picked: Bool
    let busy: Bool
    let pick: () -> Void
    @State private var explained = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                // Borderless, each its own: in a form row a plain button fires every button in the row.
                Button(action: pick) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: option.name)
                            Text(verbatim: details)
                                .font(.subheadline)
                                .foregroundStyle(Color.secondary)
                        }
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
                        // Its tap area 44 points tall, all of it the mark's (milestone 8, B4: the
                        // audit found the footnote's too small); from the top, so it runs down beside
                        // the time and the row keeps its height.
                        Label(Self.word(mark.basis), systemImage: mark.basis == .journal ? "book.closed" : "questionmark.circle")
                            .labelStyle(.titleAndIcon)
                            .font(.footnote)
                            .frame(minHeight: 44, alignment: .top)
                            .contentShape(.rect)
                    }
                    .accessibilityHint(Text("Says why this showing is marked.", comment: "The hint on a showing's mark on the choice sheet."))
                    .accessibilityIdentifier("choice.mark.\(mark.basis.rawValue)")
                }
            }
            .buttonStyle(.borderless)
            if explained {
                ForEach(marks, id: \.self) { mark in
                    Text(Self.why(mark, advisories: option.showing?.advisories ?? []))
                        .font(.footnote)
                        .foregroundStyle(Color.secondary)
                        .accessibilityIdentifier("choice.why")
                }
            }
        }
    }

    /// "7:10 PM · 3D · $14.50".
    private var details: String {
        let time = option.showing.map { $0.startsAt.formatted(date: .omitted, time: .shortened) }
        return [time, option.showing?.format, option.price].compactMap(\.self).joined(separator: " · ")
    }

    static func word(_ basis: ShowingMark.Basis) -> LocalizedStringResource {
        switch basis {
        case .journal: LocalizedStringResource("Journal", comment: "A mark on a showing: a typed advisory matches a trigger in the headache journal.")
        case .might: LocalizedStringResource("Might", comment: "A mark on a showing: Apple's on-device model thinks it might set off a migraine.")
        }
    }

    /// Why, in counts: the cinema's advisory and how many of the journal's migraines noted the
    /// trigger; or that Apple's model read the title and format.
    static func why(_ mark: ShowingMark, advisories: [ShowingAdvisory]) -> LocalizedStringResource {
        let flagged = advisories.filter { $0.trigger == mark.trigger }.map { advisory in
            switch advisory {
            case .flashingLights: String(localized: "flashing lights", comment: "A cinema's advisory, in a sentence: the showing has flashing lights.")
            case .veryLoud: String(localized: "very loud sound", comment: "A cinema's advisory, in a sentence: the showing is very loud.")
            case .threeD: String(localized: "3D", comment: "A cinema's advisory, in a sentence: the showing is in 3D.")
            }
        }.formatted(.list(type: .and))
        switch (mark.basis, mark.trigger) {
        case (.journal, .sound):
            return LocalizedStringResource("The cinema notes \(flagged) for this showing. Your headache journal on this iPhone noted loud sound before ^[\(mark.count) migraine](inflect: true).",
                                           comment: "Why a showing is marked Journal, for sound. The first variable is the cinema's advisories; the second is a count.")
        case (.journal, _):
            return LocalizedStringResource("The cinema notes \(flagged) for this showing. Your headache journal on this iPhone noted bright or flashing light before ^[\(mark.count) migraine](inflect: true).",
                                           comment: "Why a showing is marked Journal, for light. The first variable is the cinema's advisories; the second is a count.")
        case (.might, .sound):
            return LocalizedStringResource("Might be loud: Apple's model on this iPhone read the title and format. The cinema didn't flag it.",
                                           comment: "Why a showing is marked Might, for sound.")
        case (.might, _):
            return LocalizedStringResource("Might be bright or flashing: Apple's model on this iPhone read the title and format. The cinema didn't flag it.",
                                           comment: "Why a showing is marked Might, for light.")
        }
    }
}
