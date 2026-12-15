import Household
import Link
import SwiftUI

/// One draw question on the sheet (milestone 6): open until it's answered or put off, or until
/// it ends unanswered, past its expiry or withdrawn by the Mac; then the sheet says so until
/// it's closed. The link owns it (`PhoneLink.asking`).
@MainActor
@Observable
final class QuestionPrompt: Identifiable {
    enum Stage: Equatable {
        case open
        case sending
        /// The answer or the stop didn't reach the Mac, in the person's words; still open.
        case failed(String)
        case ended(Ending)
    }

    enum Ending: Equatable {
        case expired
        case withdrawn
    }

    nonisolated let id: UUID
    let question: LinkWire.DrawQuestion
    var stage: Stage = .open

    var isEnded: Bool {
        if case .ended = stage { true } else { false }
    }

    init(_ question: LinkWire.DrawQuestion) {
        id = question.request
        self.question = question
    }
}

/// The Mac's draw question (milestone 5, item 2; rebuilt in milestone 6, DESIGN-Moments 4.2
/// and 4.3): which delivery profile a task ships to, which notes marked to ask first it may
/// use, and whether it goes on without a detail the vault doesn't hold. The question names ids
/// only; the sheet shows this iPhone's own labels and words, labels alone for the profiles
/// before any Face ID (decision 5). Its title is the question. One part is one tap where it
/// can be: a profile, Use It or Don't Use It, Go On Without It. Several parts are answered
/// together with Send, which, tapped before each has an answer, says what's left. Not Now, or swiping the sheet down, puts it off:
/// the card then says it needs an answer, and a tap opens it again. Stop This Task stops the
/// task, and the Mac withdraws the question. While Threshold isn't in front, the task's and
/// the notes' words are hidden, as the release sheet hides its values. Notes that disagree
/// about the time of day (milestone 6 breadth's follow-up) are answered by keeping one, or
/// neither: alone, the tap answers.
struct QuestionSheet: View {
    @Environment(PhoneLink.self) private var link
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var size
    let prompt: QuestionPrompt
    /// The sheet's height: medium for a profile or a missing size alone, full for a note, which
    /// needs the room for why it's asked and who sees it, and for several parts. At the
    /// accessibility text sizes it opens full height. The choice is made once, as the sheet
    /// opens: the audit's Dynamic Type check varies the text size as it runs, and detents that
    /// followed the size shrank the sheet under it, so it called the text clipped (2026-12-09).
    @State private var detent: PresentationDetent
    @State private var profile: UUID?
    /// Each note's answer, once given: true to use it.
    @State private var choices: [UUID: Bool] = [:]
    /// The note kept of each group that disagrees, by the group's index, once chosen.
    @State private var kept: [Int: Keep] = [:]
    /// Send was tapped before each part had an answer: the bar says what's left. Send stays on,
    /// so a tap says why instead of a greyed-out button that says nothing.
    @State private var earlyTaps = 0

    /// `fullHeight`: the presenter's text size is an accessibility one.
    init(prompt: QuestionPrompt, fullHeight: Bool) {
        self.prompt = prompt
        self.detent = fullHeight || !prompt.question.sensitive.isEmpty || !prompt.question.contradictions.isEmpty ? .large : .medium
    }

    /// What's kept of a group of notes that disagree.
    enum Keep: Hashable {
        case entry(UUID)
        case neither
    }

    private var question: LinkWire.DrawQuestion { prompt.question }
    /// The parts that need an answer: the profile, and the notes. A missing detail alone needs
    /// one too; beside them, answering them goes on without it.
    private var needs: (profile: Bool, notes: Bool) { (!question.profiles.isEmpty, !question.sensitive.isEmpty) }
    /// Notes that disagree about the time of day are asked about.
    private var needsTimes: Bool { !question.contradictions.isEmpty }
    /// One group of them, with no profile or note beside it: a tap answers.
    private var timesAlone: Bool { needsTimes && question.contradictions.count == 1 && !needs.profile && !needs.notes }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    QuestionHeader(ended: prompt.isEnded, title: title, task: link.task(question.task))
                }
                if !prompt.isEnded {
                    if needs.profile { profiles }
                    if needs.notes { notes }
                    if needsTimes { times }
                    if question.missing { missing }
                }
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
        // Medium for a profile or a missing size alone; a note, with why it's asked and who sees
        // it, needs the height, as several parts do.
        .presentationDetents(needs.notes || needsTimes ? [.large] : [.medium, .large], selection: $detent)
        .presentationDragIndicator(.visible)
        // Opaque at the medium height too, where a sheet is glass by default: the question's
        // words read against the form's own background, not whatever is behind it.
        .presentationBackground(Color(.systemGroupedBackground))
        .interactiveDismissDisabled(prompt.stage == .sending)
        .task(id: question.request) {
            // Past its expiry the question ends here too, as the Mac ends it.
            try? await Task.sleep(for: .seconds(max(0, question.expires.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            link.drop(question)
        }
    }

    /// At the accessibility sizes a pinned bar of buttons would cover most of the sheet, so they
    /// come after the question instead. Done alone, once the question has ended, stays pinned: in
    /// a form row of its own the row became the button, and the audit called it clipped.
    private var actionsInline: Bool { size.isAccessibilitySize && !prompt.isEnded }

    /// The question itself, or how it ended.
    private var title: LocalizedStringResource {
        switch prompt.stage {
        case .ended(.expired): return LocalizedStringResource("This question timed out, and the task stopped.", comment: "The question sheet, past its expiry.")
        case .ended(.withdrawn): return LocalizedStringResource("The task stopped on your Mac.", comment: "The question sheet, when the Mac withdrew it.")
        default: break
        }
        if timesAlone {
            return LocalizedStringResource("Which note should Threshold follow?", comment: "The question sheet's title when it asks which of two notes that disagree about the time of day to follow.")
        }
        if needsTimes {
            return LocalizedStringResource("A few questions", comment: "The question sheet's title when it asks about the profile and notes.")
        }
        switch needs {
        case (true, true): return LocalizedStringResource("A few questions", comment: "The question sheet's title when it asks about the profile and notes.")
        case (true, false): return LocalizedStringResource("Where should this go?", comment: "The question sheet's title when it asks which delivery profile to use.")
        case (false, true):
            return question.sensitive.count == 1
                ? LocalizedStringResource("Can Threshold use this note?", comment: "The question sheet's title when it asks about one note marked to ask first.")
                : LocalizedStringResource("Can Threshold use these notes?", comment: "The question sheet's title when it asks about several notes marked to ask first.")
        case (false, false):
            return question.missingDate
                ? LocalizedStringResource("Go on without a date?", comment: "The question sheet's title when the calendar gave no date for the task, such as an event's.")
                : LocalizedStringResource("Go on without it?", comment: "The question sheet's title when the vault lacks a detail the task needs, such as a size or a usual appointment. The line under it says so.")
        }
    }

    private var reachable: Bool {
        link.status == .linked
    }

    private var busy: Bool {
        !reachable || prompt.stage == .sending
    }

    // MARK: - The parts

    @ViewBuilder private var profiles: some View {
        let labels = link.vault.labels
        let fallback = link.vault.state.flatMap { labels[$0.directory.defaultProfile] }
        Section {
            ForEach(question.profiles, id: \.self) { id in
                Button {
                    choose(id)
                } label: {
                    HStack {
                        Text(labels[id] ?? String(localized: "A profile not on this iPhone"))
                            .foregroundStyle(.primary)
                        Spacer()
                        if profile == id {
                            Image(systemName: "checkmark")
                                .fontWeight(.semibold)
                                .accessibilityHidden(true)
                        }
                    }
                }
                .disabled(busy || labels[id] == nil)
                .accessibilityAddTraits(profile == id ? .isSelected : [])
                .accessibilityIdentifier("question.profile")
            }
        } header: {
            if needs.notes {
                Text("Where to")
                    .font(.subheadline.weight(.semibold))
            }
        } footer: {
            Text("Your name and address come from the one you choose. \(fallback ?? String(localized: "Your default profile")) fills in what it doesn't have.",
                 comment: "Under the delivery profiles. The variable is the default profile's label.")
        }
    }

    @ViewBuilder private var notes: some View {
        let context = link.vault.state?.context ?? []
        let several = needs.profile || question.sensitive.count > 1
        ForEach(Array(question.sensitive.enumerated()), id: \.element) { index, id in
            Section {
                if let entry = context.first(where: { $0.id == id }) {
                    VStack(alignment: .leading, spacing: 6) {
                        Group {
                            if phase == .active {
                                Text(verbatim: entry.text)
                            } else {
                                Text("Hidden")
                            }
                        }
                        .padding(.leading, 12)
                        .overlay(alignment: .leading) {
                            Capsule().fill(.tertiary).frame(width: 3)
                        }
                        Text(entry.kind.title)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    if several {
                        Picker("Use this note", selection: Binding(get: { choices[id] }, set: { choices[id] = $0 })) {
                            Text("Use It").tag(Bool?.some(true))
                            Text("Don't Use It").tag(Bool?.some(false))
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .disabled(busy)
                        .accessibilityIdentifier("question.entry")
                    }
                } else {
                    Text("A note no longer in your vault")
                        .foregroundStyle(.secondary)
                }
            } header: {
                if index == 0, needs.profile {
                    Text("Notes to ask about")
                        .font(.subheadline.weight(.semibold))
                }
            } footer: {
                if index == question.sensitive.count - 1 {
                    // Why, then who sees it (decision 4: the plainer line, true by the brief's checks),
                    // then what Don't Use It means: a note left out has no effect at all, so a
                    // declined allergy doesn't keep its material out of the task (`Draw.applying`).
                    Text("Threshold thinks \(question.sensitive.count == 1 ? String(localized: "this note") : String(localized: "these notes")) may matter for this task. Your Mac reads what you let it use. \(Text(link.agent(for: question.task))) is told only what the task needs, never the note itself. A note you don't use plays no part in the task, as if it weren't in your vault.",
                         comment: "Under the notes marked to ask first. The first variable is \"this note\" or \"these notes\"; the second names the agent, such as Claude. The last sentence says what Don't Use It means: the task goes ahead without the note, as if the person had never written it.")
                }
            }
        }
    }

    /// Notes that disagree about the time of day, a section for each group: the person keeps
    /// one, or neither. Alone, the tap answers.
    @ViewBuilder private var times: some View {
        let context = link.vault.state?.context ?? []
        ForEach(Array(question.contradictions.enumerated()), id: \.offset) { index, group in
            Section {
                ForEach(group, id: \.self) { id in
                    let entry = context.first { $0.id == id }
                    Button {
                        keep(index, .entry(id))
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                if let entry {
                                    Group {
                                        if phase == .active {
                                            Text(verbatim: entry.text)
                                        } else {
                                            Text("Hidden")
                                        }
                                    }
                                    .foregroundStyle(.primary)
                                    // The label's grey, not the tint's: in a button `.secondary`
                                    // is the tint faded, which fails the audit's contrast.
                                    Text(entry.kind.title)
                                        .font(.footnote)
                                        .foregroundStyle(Color.secondary)
                                } else {
                                    Text("A note no longer in your vault")
                                        .foregroundStyle(Color.secondary)
                                }
                            }
                            Spacer()
                            if kept[index] == .entry(id) { checkmark }
                        }
                        .accessibilityElement(children: .combine)
                    }
                    .disabled(busy || entry == nil)
                    .accessibilityAddTraits(kept[index] == .entry(id) ? .isSelected : [])
                    .accessibilityIdentifier("question.time")
                }
                Button {
                    keep(index, .neither)
                } label: {
                    HStack {
                        Text("Neither", comment: "A choice under two notes that disagree about the time of day: follow neither.")
                            .foregroundStyle(.primary)
                        Spacer()
                        if kept[index] == .neither { checkmark }
                    }
                }
                .disabled(busy)
                .accessibilityAddTraits(kept[index] == .neither ? .isSelected : [])
                .accessibilityIdentifier("question.timeNeither")
            } header: {
                if index == 0, needs.profile || needs.notes {
                    Text("Notes that disagree", comment: "The question sheet's heading over notes that disagree about the time of day, beside other questions.")
                        .font(.subheadline.weight(.semibold))
                }
            } footer: {
                if index == question.contradictions.count - 1 {
                    Text("These notes don't agree on a time of day. The task follows the one you choose, and the other plays no part in it. With neither, it goes on without a time from your notes.",
                         comment: "Under notes that disagree about the time of day.")
                }
            }
        }
    }

    private var checkmark: some View {
        Image(systemName: "checkmark")
            .fontWeight(.semibold)
            .accessibilityHidden(true)
    }

    /// The task may need something the vault doesn't hold. Alone, Go On Without It answers it.
    @ViewBuilder private var missing: some View {
        Section {
            if question.missingDate {
                Text("Your calendar didn't give a date for this, so the task goes on without one.", comment: "The question sheet, when the calendar gave no date for the task.")
            } else if needs.profile || needs.notes {
                Text("Your notes don't have a detail this task needs, so it goes on without it.", comment: "The question sheet, when the vault lacks a detail the task needs, such as a size, and the profile's tap answers both.")
            } else {
                Text("Your notes don't have a detail this task needs.", comment: "The question sheet, when the vault lacks a detail the task needs, such as a size or a usual appointment.")
            }
        }
    }

    // MARK: - The buttons

    /// Pinned to the sheet's bottom edge: the time left, why nothing can be sent, the act for
    /// the question's parts, and Not Now and Stop This Task.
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
                        .accessibilityIdentifier("question.failure")
                } else if earlyTaps > 0, let left = stillNeeded {
                    Text(left)
                        .font(.footnote.weight(.semibold))
                        .accessibilityIdentifier("question.unanswered")
                } else {
                    Text("The task waits \(Text(timerInterval: Date()...max(Date(), question.expires), countsDown: true)) for your answer.",
                         comment: "How long the question stays open. The variable is a countdown, such as 4:52.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            primary
            if !prompt.isEnded, prompt.stage != .sending {
                let row = size.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout())
                // Borderless, each its own: at the accessibility sizes this sits in a form row,
                // which fires every plain button in it on a tap (Not Now stopped the task).
                row {
                    Button { link.putOff(prompt) } label: {
                        Text("Not Now").frame(minHeight: 44).contentShape(.rect)
                    }
                    .accessibilityIdentifier("question.notNow")
                    if !size.isAccessibilitySize { Spacer() }
                    if needs.profile || needs.notes || needsTimes {
                        Button { Task { await link.stop(prompt) } } label: {
                            Text("Stop This Task").frame(minHeight: 44).contentShape(.rect)
                        }
                        .disabled(!reachable)
                        .accessibilityIdentifier("question.cancel")
                    }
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

    @ViewBuilder private var primary: some View {
        if prompt.isEnded {
            Button {
                link.close(prompt)
            } label: {
                Text("Done").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .accessibilityIdentifier("question.done")
        } else if prompt.stage == .sending {
            Button {} label: {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Sending…")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(true)
        } else if timesAlone {
            // The note's tap answers it.
            EmptyView()
        } else {
            switch needs {
            case (true, false) where !needsTimes:
                // The profile's tap answers it.
                EmptyView()
            case (false, true) where question.sensitive.count == 1 && !needsTimes:
                Button {
                    send(use: true)
                } label: {
                    Text("Use It for This Task").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(busy)
                .accessibilityIdentifier("question.use")
                Button {
                    send(use: false)
                } label: {
                    Text("Don't Use It")
                        .foregroundStyle(Color.primary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.borderless)
                .disabled(busy)
                .accessibilityIdentifier("question.dontUse")
            case (false, false) where !needsTimes:
                Button {
                    send()
                } label: {
                    Group {
                        if question.missingDate {
                            Text("Go On Without a Date", comment: "The question sheet's button when the calendar gave no date for the task.")
                        } else {
                            Text("Go On Without It", comment: "The question sheet's button when the vault lacks a detail the task needs: the task goes on without it.")
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(busy)
                .accessibilityIdentifier("question.goOn")
                Button {
                    Task { await link.stop(prompt) }
                } label: {
                    Text("Stop This Task")
                        .foregroundStyle(Color.primary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.borderless)
                .disabled(busy)
                .accessibilityIdentifier("question.cancel")
            default:
                Button {
                    send()
                } label: {
                    Text("Send").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(busy)
                .accessibilityHint(answered ? Text(verbatim: "") : Text("Answer each question first"))
                .accessibilityIdentifier("question.send")
                .sensoryFeedback(.warning, trigger: earlyTaps)
            }
        }
    }

    /// Whether each part that needs an answer has one.
    private var answered: Bool {
        stillNeeded == nil
    }

    /// What's left to answer, as the bar says it after an early Send; nil when nothing is.
    private var stillNeeded: LocalizedStringResource? {
        let place = needs.profile && profile == nil
        let notes = question.sensitive.filter { choices[$0] == nil }.count
        if question.contradictions.indices.contains(where: { kept[$0] == nil }) {
            return place || notes > 0
                ? LocalizedStringResource("Answer each question, then send.", comment: "After Send is tapped too early: more than one part has no answer.")
                : LocalizedStringResource("Choose which note to follow, then send.", comment: "After Send is tapped too early: notes that disagree have no answer.")
        }
        switch (place, notes) {
        case (false, 0): return nil
        case (true, 0): return LocalizedStringResource("Choose where it goes, then send.", comment: "After Send is tapped too early: the profile isn't chosen.")
        case (false, 1): return LocalizedStringResource("Answer the note, then send.", comment: "After Send is tapped too early: one note has no answer.")
        case (false, _): return LocalizedStringResource("Answer each note, then send.", comment: "After Send is tapped too early: several notes have no answer.")
        case (true, _): return LocalizedStringResource("Choose where it goes and answer each note, then send.",
                                                       comment: "After Send is tapped too early: neither the profile nor the notes are answered.")
        }
    }

    /// Picks the profile. A question about the profile alone is answered with the tap.
    private func choose(_ id: UUID) {
        profile = id
        if !needs.notes && !needsTimes { send() }
    }

    /// Keeps a note of a group that disagrees, or neither. One group alone is answered with the tap.
    private func keep(_ index: Int, _ choice: Keep) {
        kept[index] = choice
        if timesAlone { send() }
    }

    /// Sends the answer: the profile, and the notes allowed. `use` answers a lone note. Before
    /// each part has an answer, it says what's left instead.
    private func send(use: Bool? = nil) {
        if let use, let only = question.sensitive.first { choices[only] = use }
        guard answered else {
            earlyTaps += 1
            if let left = stillNeeded { AccessibilityNotification.Announcement(String(localized: left)).post() }
            return
        }
        let keptIDs = question.contradictions.indices.compactMap { index -> UUID? in
            if case .entry(let id) = kept[index] { id } else { nil }
        }
        let answer = DrawAnswer(profile: needs.profile ? profile : nil, allowed: question.sensitive.filter { choices[$0] == true }, kept: keptIDs)
        Task { await link.answer(prompt, answer) }
    }
}

/// The question as the sheet's title, the task's words, and, once it has ended, a line that
/// nothing more happens.
/// A question's or a choice's title, then its task's words, hidden while Threshold isn't in front.
struct QuestionHeader: View {
    @Environment(\.scenePhase) private var phase
    /// The question or choice has ended: the title says how, smaller.
    let ended: Bool
    let title: LocalizedStringResource
    let task: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(ended ? .title3.bold() : .title2.bold())
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("question.title")
            if let task {
                Group {
                    if phase == .active {
                        Text(verbatim: "“\(task)”")
                    } else {
                        Text("Hidden")
                    }
                }
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}
