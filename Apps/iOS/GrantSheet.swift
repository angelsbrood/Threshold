import Grants
import Link
import SwiftUI
import UIKit

/// One grant on the sheet (milestone 6 grants, item 5): open until the person allows it, doesn't
/// allow it or puts it off, or until it ends unanswered, past its expiry or withdrawn by the Mac.
/// The link owns it (`PhoneLink.granting`).
@MainActor
@Observable
final class GrantPrompt: Identifiable {
    enum Stage: Equatable {
        case open
        /// iOS shows its prompt for full access: the first Allow Once.
        case askingIOS
        /// The broker reads and judges.
        case looking
        case sending
        /// The answer didn't reach the Mac, in the person's words; Allow Once sends the same
        /// outcome again, since the grant has run.
        case failed(String)
        /// The Mac has its answer: `outcome` says which.
        case answered
        case ended(Ending)
    }

    enum Ending: Equatable {
        case expired
        case withdrawn
    }

    nonisolated let id: UUID
    let ask: LinkWire.GrantAsk
    var stage: Stage = .open
    /// The broker's outcome, once the grant ran or was declined. A grant runs once: a retry
    /// sends this again.
    var outcome: GrantOutcome?
    /// What iOS lets Threshold do, as the sheet opened, and after the first Allow Once asked it.
    var access: CalendarAccess = .notDetermined
    /// The iPhone's calendars, when iOS lets Threshold list them: a switch each on the sheet.
    var calendars: [SourceCalendar] = []

    var grant: Grant { ask.grant }

    /// Answered or ended: the sheet says how, and nothing more happens.
    var isEnded: Bool {
        switch stage {
        case .answered, .ended: true
        default: false
        }
    }

    /// A date or a free time went, or none of a site's times was free: the sheet says so for a moment
    /// and closes itself. What comes next, more of the site's times or a choice of them, is a sheet of
    /// its own.
    var closesItself: Bool {
        guard stage == .answered, let outcome else { return false }
        switch outcome {
        case .found, .free: return true
        case .notFound: return grant.isAboutTimes
        default: return false
        }
    }

    /// Running or sending: the person waits.
    var isBusy: Bool {
        switch stage {
        case .askingIOS, .looking, .sending: true
        default: false
        }
    }

    init(_ ask: LinkWire.GrantAsk) {
        id = ask.request
        self.ask = ask
    }
}

/// The Mac's grant (milestone 6 grants, item 5; DESIGN-Moments 7): Threshold's own permission,
/// for one task, on top of iOS's. Its title asks, the task's words follow, and each row is one
/// limit with its kind: Always (held by code every time) or Judged (Apple's model on this
/// iPhone, which may include a near miss). Allow Once runs the broker; the first one asks iOS
/// too, and with Full Access and no calendar chosen it stops at the calendars' switches, so the
/// person chooses before anything is read (2026-12-09). Don't Allow answers no. Not Now, or
/// swiping the sheet down, puts it off.
struct GrantSheet: View {
    @Environment(PhoneLink.self) private var link
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.openURL) private var openURL
    let prompt: GrantPrompt

    private var grant: Grant { prompt.grant }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    GrantHeader(prompt: prompt, title: title, task: link.task(prompt.ask.task))
                }
                if !prompt.isEnded {
                    limits
                    if choosable {
                        Section {
                            ForEach(prompt.calendars) { CalendarToggle(calendar: $0, identifier: "grant.calendar") }
                        } header: {
                            CalendarToggle.header
                        } footer: {
                            Text("Threshold remembers your choice for later tasks. You can change it in Settings, under Sources.", comment: "Under the calendars' switches on the grant sheet.")
                        }
                        .disabled(prompt.isBusy)
                    }
                    if prompt.access == .notDetermined {
                        Section {
                            Label(String(localized: "iOS will ask once to let Threshold read your calendar. Threshold still uses only what you allow here.", comment: "The grant sheet, before iOS has asked for calendar access."), systemImage: "info.circle")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else if let detail {
                    Section {
                        Text(detail)
                            .accessibilityIdentifier("grant.detail")
                    }
                }
                if actionsInline {
                    Section { actions }
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                }
            }
            .contentMargins(.top, 8, for: .scrollContent)
            // Compact, so the five limits fit above the pinned buttons at the default size.
            .listSectionSpacing(.compact)
            .safeAreaInset(edge: .bottom) {
                if !actionsInline, !prompt.closesItself { actions.pinnedBar() }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(prompt.isBusy)
        .sensoryFeedback(.success, trigger: prompt.closesItself)
        .task(id: prompt.id) {
            await link.prepare(prompt)
            // Past its expiry the grant ends here too, as the Mac ends it.
            try? await Task.sleep(for: .seconds(max(0, prompt.ask.expires.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            link.drop(prompt.ask)
        }
    }

    /// At the accessibility sizes a pinned bar would cover most of the sheet, so the buttons
    /// come after the limits instead.
    private var actionsInline: Bool { size.isAccessibilitySize && !prompt.isEnded }

    private var reachable: Bool { link.status == .linked }

    /// iOS lets Threshold list the calendars, and the grant hasn't run, so the sheet has a switch
    /// for each. Once it ran (a send to retry), its outcome stands and the switches go.
    private var choosable: Bool { prompt.access.reads && !prompt.calendars.isEmpty && prompt.outcome == nil }

    /// The calendars switched on, by name.
    private var chosen: [String] { prompt.calendars.filter(link.calendarChoices.allows).map(\.title) }

    // MARK: - The words

    private var title: LocalizedStringResource {
        switch prompt.stage {
        case .ended(.expired): return LocalizedStringResource("This request timed out.", comment: "The grant sheet, past its expiry.")
        case .ended(.withdrawn): return LocalizedStringResource("The task stopped on your Mac.", comment: "The grant sheet, when the Mac withdrew it.")
        case .answered: break
        default: return LocalizedStringResource("Let Threshold look at your calendar?", comment: "The grant sheet's title: the Mac asks to find a date in the calendar for one task.")
        }
        switch prompt.outcome {
        case .found?: return LocalizedStringResource("Sent one date to your Mac", comment: "The grant sheet, a moment after the date found went to the Mac.")
        case .free?: return LocalizedStringResource("Sent one free time to your Mac", comment: "The grant sheet, a moment after one free time went to the Mac.")
        case .notFound?:
            return grant.isAboutTimes
                ? LocalizedStringResource("You aren't free at any of those times", comment: "The grant sheet, a moment after the Mac was told that the person is free for none of the site's times.")
                : LocalizedStringResource("Nothing in your calendar matched", comment: "The grant sheet, when no event in the dates was the one asked about.")
        case .declined?: return LocalizedStringResource("Not allowed", comment: "The grant sheet, after Don't Allow.")
        case .unavailable(let reason)?:
            switch reason {
            case .noModel: return LocalizedStringResource("Apple Intelligence is off", comment: "The grant sheet, when no on-device model can tell which event it is.")
            case .notPermitted: return LocalizedStringResource("Threshold can't read your calendar", comment: "The grant sheet, when iOS doesn't let Threshold read the calendar.")
            case .noCalendars: return LocalizedStringResource("No calendar is allowed", comment: "The grant sheet, when the person allows Threshold no calendar in Settings.")
            default: return LocalizedStringResource("Threshold couldn't look", comment: "The grant sheet, when the grant couldn't run for another reason.")
            }
        // The journal's answers: a Health grant runs without this sheet, so they never show here.
        case .hours?, .summarized?, .marked?, nil:
            return LocalizedStringResource("Let Threshold look at your calendar?", comment: "The grant sheet's title: the Mac asks to find a date in the calendar for one task.")
        }
    }

    /// What happens next, once it has ended without a date.
    private var detail: LocalizedStringResource? {
        guard prompt.stage == .answered, let outcome = prompt.outcome else {
            return prompt.isEnded ? LocalizedStringResource("Nothing was read from your calendar.", comment: "The grant sheet, after it ended unanswered.") : nil
        }
        switch outcome {
        case .found, .free, .hours, .summarized, .marked: return nil
        case .notFound where grant.isAboutTimes: return nil
        case .declined where grant.isAboutTimes: return LocalizedStringResource("Nothing was read. Your Mac was told no, and you pick a time yourself.", comment: "The grant sheet, after Don't Allow on a question about a site's times.")
        case .notFound: return LocalizedStringResource("Your Mac was told nothing was found, and the task goes on without it.", comment: "The grant sheet, after nothing matched.")
        case .declined: return LocalizedStringResource("Nothing was read. Your Mac was told no, and the task goes on without it.", comment: "The grant sheet, after Don't Allow.")
        case .unavailable(.noModel): return LocalizedStringResource("Threshold needs Apple's on-device model to tell which event this is, and doesn't guess without it. Nothing was read, and your Mac will ask whether to go on without a date.", comment: "The grant sheet, when Apple Intelligence is off.")
        case .unavailable(.notPermitted): return LocalizedStringResource("Allow Full Access to Calendars for Threshold in Settings, then try a task again. Nothing was read.", comment: "The grant sheet, when iOS doesn't let Threshold read the calendar.")
        case .unavailable(.noCalendars): return LocalizedStringResource("Choose the calendars Threshold may use in Threshold's Settings. Nothing was read.", comment: "The grant sheet, when no calendar is allowed.")
        case .unavailable: return LocalizedStringResource("Your Mac was told it couldn't be done, and the task goes on without it.", comment: "The grant sheet, when the grant couldn't run.")
        }
    }

    // MARK: - The limits

    @ViewBuilder private var limits: some View {
        Section {
            GrantRow(symbol: "calendar", label: LocalizedStringResource("Looks at", comment: "A grant's row: which calendars."), kind: .always) {
                Text(lookedAt)
            }
            if case .firstFree(let times) = grant.operation {
                GrantRow(symbol: "calendar.badge.clock", label: LocalizedStringResource("Checks", comment: "A grant's row: the site's times it checks against the calendar."), kind: .always) {
                    VStack(alignment: .leading, spacing: 2) {
                        if phase == .active { Text(verbatim: GrantWords.checks(times)) } else { Text("Hidden") }
                        if !times.saysLength {
                            Text("The site doesn't say how long one takes, so the length is a guess.", comment: "Under the grant's Checks row, when neither the site nor the person gave a length.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } else {
                GrantRow(symbol: "calendar.badge.clock", label: LocalizedStringResource("Dates", comment: "A grant's row: its window."), kind: .always) {
                    Text(GrantWords.dates(grant.window))
                }
            }
            if case .findEvent(let about) = grant.operation {
                GrantRow(symbol: "text.magnifyingglass", label: LocalizedStringResource("About", comment: "A grant's row: the words the event is found by."), kind: .judged) {
                    VStack(alignment: .leading, spacing: 2) {
                        if phase == .active { Text(verbatim: about.capitalizingFirst) } else { Text("Hidden") }
                        Text("Apple's model on this iPhone decides which event this is. It may pick a near miss.", comment: "Under the grant's About row, marked Judged.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            GrantRow(symbol: "arrow.uturn.backward", label: LocalizedStringResource("Gives back", comment: "A grant's row: what the Mac gets."), kind: .always) {
                Text(GrantWords.givesBack(grant))
            }
            GrantRow(symbol: "hourglass", label: LocalizedStringResource("Lasts", comment: "A grant's row: how long it lasts."), kind: .always) {
                Text("This task only", comment: "The grant's Lasts row.")
            }
        } footer: {
            if grant.isAboutTimes {
                // The whole of what the Mac learns, in the longest case too: with none free, that's every time asked about.
                Text("Your calendar stays on this iPhone. Your Mac learns that one time, and that you aren't free at the ones before it. If there's none, it learns that you aren't free at any of them.",
                     comment: "Under a grant's limits, for a site's times: all that the Mac learns.")
            } else {
                Text("Your calendar stays on this iPhone. Your Mac gets the date. \(Text(link.agent(for: prompt.ask.task))) is told only what the task needs.",
                     comment: "Under a grant's limits, for an event. The variable names the agent, such as Claude.")
            }
        }
    }

    /// "Home and Work, on this iPhone", or before iOS lets Threshold list them, "The calendars
    /// you allow, on this iPhone".
    private var lookedAt: String {
        guard prompt.access.reads else { return String(localized: "The calendars you allow, on this iPhone", comment: "The grant's Looks At row, before iOS has allowed calendar access.") }
        guard !chosen.isEmpty else { return String(localized: "None yet: choose below. Nothing is read until you do.", comment: "The grant's Looks At row, when no calendar is switched on; the switches follow.") }
        return String(localized: "\(chosen.formatted(.list(type: .and))), on this iPhone", comment: "A grant's Looks at row. The variable lists the calendars allowed, such as \"Home and Work\".")
    }

    // MARK: - The buttons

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
                        .accessibilityIdentifier("grant.failure")
                } else {
                    Text("The task waits \(Text(timerInterval: Date()...max(Date(), prompt.ask.expires), countsDown: true)) for your answer.",
                         comment: "How long the grant stays open. The variable is a countdown, such as 4:52.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            primary
            if !prompt.isEnded {
                // Held in place while busy, so the bar keeps its height and the sheet doesn't jump.
                Button {
                    link.putOff(prompt)
                } label: {
                    Text("Not Now").frame(minHeight: 44).contentShape(.rect)
                }
                .buttonStyle(.borderless)
                .font(.subheadline)
                .accessibilityIdentifier("grant.notNow")
                .opacity(prompt.isBusy ? 0 : 1)
                .disabled(prompt.isBusy)
                .accessibilityHidden(prompt.isBusy)
            }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    @ViewBuilder private var primary: some View {
        if prompt.isEnded {
            if prompt.outcome == .unavailable(.notPermitted), let settings = URL(string: UIApplication.openSettingsURLString) {
                // The way on is iOS's Settings: it leads, and Done follows as plain text.
                Button {
                    openURL(settings)
                } label: {
                    Text("Open Settings", comment: "The grant sheet's button: opens iOS's Settings for calendar access.").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .accessibilityIdentifier("grant.settings")
                Button {
                    link.close(prompt)
                } label: {
                    Text("Done")
                        .foregroundStyle(Color.primary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("grant.done")
            } else if !prompt.closesItself {
                Button {
                    link.close(prompt)
                } label: {
                    Text("Done").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .accessibilityIdentifier("grant.done")
            }
        } else if prompt.isBusy {
            // What's happening, not a button: a disabled one reads too faintly to the audit.
            HStack(spacing: 8) {
                ProgressView()
                    .accessibilityHidden(true)
                Text(busyWords)
                    .accessibilityIdentifier("grant.busy")
            }
            .frame(maxWidth: .infinity, minHeight: 50)
        } else {
            if choosable && chosen.isEmpty {
                // What's needed first, not a button: nothing is read until a calendar is on.
                Text("Switch on a calendar above to allow this.", comment: "The grant sheet, in place of Allow Once while no calendar is switched on.")
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .accessibilityIdentifier("grant.choose")
            } else {
                Button {
                    Task { await link.allow(prompt) }
                } label: {
                    Text("Allow Once", comment: "The grant sheet's button: run this grant, once.").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!reachable)
                .accessibilityIdentifier("grant.allow")
            }
            if prompt.outcome == nil {
                Button {
                    Task { await link.deny(prompt) }
                } label: {
                    Text("Don't Allow", comment: "The grant sheet's button: nothing is read.")
                        .foregroundStyle(Color.primary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.borderless)
                .disabled(!reachable)
                .accessibilityIdentifier("grant.deny")
            }
        }
    }

    private var busyWords: LocalizedStringResource {
        switch prompt.stage {
        case .askingIOS: LocalizedStringResource("Waiting for iOS…", comment: "The grant sheet's button while iOS asks for calendar access.")
        case .looking: LocalizedStringResource("Looking…", comment: "The grant sheet's button while the broker reads the calendar.")
        default: LocalizedStringResource("Sending…", comment: "The grant sheet's button while the answer goes to the Mac.")
        }
    }
}

/// One limit: its symbol, its label, its value, and its kind's badge.
struct GrantRow<Value: View>: View {
    @Environment(\.dynamicTypeSize) private var size
    let symbol: String
    let label: LocalizedStringResource
    let kind: GrantWords.Kind
    @ViewBuilder let value: Value

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol)
                .font(.body)
                .foregroundStyle(.tint)
                // Its column is 24 points at every size, so it stops growing before it meets the words.
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                // At the accessibility sizes the badge goes under the label, whole.
                let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
                layout {
                    Text(label)
                        .font(.subheadline.weight(.semibold))
                    if !size.isAccessibilitySize { Spacer(minLength: 8) }
                    Text(kind.badge)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(kind == .always ? Color.secondary : Color.primary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        // Judged's colour is its border: orange text reads too faintly.
                        .background(Capsule().strokeBorder(kind == .always ? Color.secondary.opacity(0.5) : Color.orange, lineWidth: kind == .always ? 1 : 1.5))
                        .fixedSize()
                }
                value
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("grant.row")
    }
}

/// The grant's title, the task's words, hidden while Threshold isn't in front.
private struct GrantHeader: View {
    @Environment(\.scenePhase) private var phase
    let prompt: GrantPrompt
    let title: LocalizedStringResource
    let task: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(prompt.isEnded ? .title3.bold() : .title2.bold())
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("grant.title")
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

/// A grant's words, for the sheet and the card.
enum GrantWords {
    enum Kind {
        /// Held by code every time.
        case always
        /// Decided by a model: measured, and it may include a near miss.
        case judged

        var badge: LocalizedStringResource {
            switch self {
            case .always: LocalizedStringResource("Always", comment: "A grant limit's badge: held by code every time.")
            case .judged: LocalizedStringResource("Judged", comment: "A grant limit's badge: decided by Apple's on-device model.")
            }
        }
    }

    /// "10 to 24 December": the window's first and last days.
    static func dates(_ window: DateInterval) -> String {
        let last = max(window.start, window.end.addingTimeInterval(-1))
        return (window.start..<last).formatted(.interval.day().month(.wide))
    }

    /// "53 times at Ferrowyn Clinic, 30 minutes each, 10 to 16 December": the site's times a grant
    /// checks, and how long each is checked for.
    static func checks(_ times: SiteTimes) -> String {
        let length = Duration.seconds(times.minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .wide)), dates = dates(times.window)
        return times.starts.count == 1
            ? String(localized: "One time at \(times.site), \(length) long, \(dates)", comment: "A grant's Checks row, for one of a site's times. The variables are the site's name, how long it is, such as \"30 minutes\", and its day.")
            : String(localized: "\(times.starts.count) times at \(times.site), \(length) each, \(dates)",
                     comment: "A grant's Checks row. The variables are a count, the site's name, how long each is, such as \"30 minutes\", and the first and last days.")
    }

    /// The card's line in What happened: what the broker did, from its counts, never an event.
    /// The card's lines for a task's grant records, in order: a cinema's trigger checks (C6), one
    /// use per showing, as one line where the first was, "Your headache journal marked 2
    /// showtimes. Nothing left your iPhone."; every other record its own line.
    static func lines(_ records: [GrantRecord]) -> [LocalizedStringResource] {
        let checks = records.filter { record in
            if case .triggerCheck = record.grant.operation, case .marked = record.outcome { true } else { false }
        }
        guard checks.count > 1 else { return records.map(record) }
        var lines: [LocalizedStringResource] = []
        var folded = false
        for record in records {
            guard checks.contains(where: { $0.grant.id == record.grant.id }) else {
                lines.append(Self.record(record))
                continue
            }
            guard !folded else { continue }
            folded = true
            let marked = checks.filter { $0.counts.matched > 0 }.count
            lines.append(marked == 0
                ? LocalizedStringResource("Your headache journal checked ^[\(checks.count) option](inflect: true) and marked none. Nothing left your iPhone.",
                                          comment: "A task's detail: the Health grant's trigger check on a choice's options, none marked. The variable is a count.")
                : LocalizedStringResource("Your headache journal marked ^[\(marked) option](inflect: true). Nothing left your iPhone.",
                                          comment: "A task's detail: the Health grant's trigger check on a choice's options. The variable is a count."))
        }
        return lines
    }

    static func record(_ record: GrantRecord) -> LocalizedStringResource {
        if record.grant.source == .health { return journal(record) }
        let counts = record.counts
        let dates = Self.dates(record.grant.window)
        switch (record.outcome, record.grant.operation) {
        case (.found, _), (.notFound, .findEvent):
            if counts.matched == 0 {
                return LocalizedStringResource("This iPhone looked at ^[\(counts.events) event](inflect: true) from \(dates) in ^[\(counts.calendars) calendar](inflect: true), read their titles and times, matched none, and gave your Mac nothing.",
                                               comment: "A task's detail: what a calendar grant did when no event matched. The variables are counts and the grant's dates.")
            }
            return LocalizedStringResource("This iPhone looked at ^[\(counts.events) event](inflect: true) from \(dates) in ^[\(counts.calendars) calendar](inflect: true), read their titles and times, matched \(counts.matched), and gave your Mac ^[\(counts.returned) date](inflect: true).",
                                           comment: "A task's detail: what a calendar grant did when an event was found. The variables are counts and the grant's dates.")
        case (.free, .firstFree):
            return LocalizedStringResource("This iPhone checked \(counts.times ?? 0) of the site's times against ^[\(counts.events) busy event](inflect: true) in ^[\(counts.calendars) calendar](inflect: true), read no titles, and gave your Mac the first free one.",
                                           comment: "A task's detail: what a grant about a site's times did. The variables are counts.")
        case (.notFound, .firstFree):
            return LocalizedStringResource("This iPhone checked \(counts.times ?? 0) of the site's times against ^[\(counts.events) busy event](inflect: true) in ^[\(counts.calendars) calendar](inflect: true), read no titles, and told your Mac that you aren't free at any of them.",
                                           comment: "A task's detail: what a grant about a site's times did when the person was free for none. The variables are counts.")
        // One from before a grant named a site's times, kept in this iPhone's log.
        case (.free, _), (.notFound, _):
            return LocalizedStringResource("This iPhone looked at the times of ^[\(counts.events) busy event](inflect: true) from \(dates) in ^[\(counts.calendars) calendar](inflect: true), read no titles, and gave your Mac ^[\(counts.returned) free time](inflect: true).",
                                           comment: "A task's detail: what a free-time grant did. The variables are counts and the grant's dates.")
        case (.hours, _), (.summarized, _), (.marked, _):
            return LocalizedStringResource("The calendar grant couldn't run, so nothing was read.", comment: "A task's detail: a calendar grant that couldn't run for another reason.")
        case (.declined, _):
            return LocalizedStringResource("You didn't let Threshold look at your calendar, so nothing was read.", comment: "A task's detail: the person tapped Don't Allow on a calendar grant.")
        case (.unavailable, _):
            switch record.unavailable {
            case .noModel: return LocalizedStringResource("Apple Intelligence was off, so your calendar wasn't read.", comment: "A task's detail: a calendar grant with no on-device model.")
            case .notPermitted: return LocalizedStringResource("iOS didn't let Threshold read your calendar, so nothing was read.", comment: "A task's detail: a calendar grant without iOS's access.")
            case .noCalendars: return LocalizedStringResource("No calendar was allowed, so your calendar wasn't read.", comment: "A task's detail: a calendar grant with no calendar allowed.")
            case .unreadable: return LocalizedStringResource("Your calendar couldn't be read.", comment: "A task's detail: a calendar grant when EventKit failed.")
            default: return LocalizedStringResource("The calendar grant couldn't run, so nothing was read.", comment: "A task's detail: a calendar grant that couldn't run for another reason.")
            }
        }
    }

    /// The card's line for a use of the standing Health grant (milestone 8, C4): what the
    /// broker read, by counts and types, and where its answer went. Never a headache, a time or
    /// a trigger.
    static func journal(_ record: GrantRecord) -> LocalizedStringResource {
        let headaches = record.counts.headaches ?? 0
        switch (record.outcome, record.grant.operation) {
        case (.hours, _):
            return LocalizedStringResource("Your headache journal: this iPhone read the start times of ^[\(headaches) headache](inflect: true) from the last 90 days and gave your Mac one range of hours to avoid, not the headaches.",
                                           comment: "A task's detail: the Health grant's hours to avoid. The variable is a count.")
        case (.notFound, .hoursToAvoid):
            return LocalizedStringResource("Your headache journal: this iPhone read the start times of ^[\(headaches) headache](inflect: true) from the last 90 days, found no usual time, and gave your Mac nothing.",
                                           comment: "A task's detail: the Health grant's hours to avoid, when the journal shows no usual time. The variable is a count.")
        case (.summarized, _):
            return LocalizedStringResource("Your headache journal: this iPhone made a summary from ^[\(headaches) headache](inflect: true), with the nausea and sleep around them, from the last 90 days. It leaves your iPhone only with what you release.",
                                           comment: "A task's detail: the Health grant's summary for a clinic. The variable is a count.")
        case (.notFound, .summary):
            return LocalizedStringResource("Your headache journal had too few headaches in the last 90 days for a summary, so none was made.",
                                           comment: "A task's detail: the Health grant's summary, with too few headaches.")
        case (.marked, _) where record.counts.matched > 0:
            return LocalizedStringResource("Your headache journal marked an option that might set off a migraine. Nothing left your iPhone.",
                                           comment: "A task's detail: the Health grant's trigger check marked one option.")
        case (.marked, _):
            return LocalizedStringResource("Your headache journal checked an option and marked nothing. Nothing left your iPhone.",
                                           comment: "A task's detail: the Health grant's trigger check on one option, unmarked.")
        case (.unavailable, _) where record.unavailable == .notGranted:
            return LocalizedStringResource("Your headache journal isn't on for Threshold, so nothing was read.", comment: "A task's detail: a Health grant asked while the standing grant is off.")
        case (.unavailable, _) where record.unavailable == .notPermitted:
            return LocalizedStringResource("iOS didn't let Threshold read your headache journal, so nothing was read.", comment: "A task's detail: a Health grant without iOS's access.")
        default:
            return LocalizedStringResource("Your headache journal couldn't be read for this task, so nothing was read.", comment: "A task's detail: a Health grant that couldn't run.")
        }
    }

    static func givesBack(_ grant: Grant) -> String {
        switch grant.operation {
        case .findEvent: String(localized: "One date, not your events", comment: "A grant's Gives back row, to find an event.")
        case .firstFree, .freeTime: String(localized: "The first one you're free for, or none", comment: "A grant's Gives back row, for which of a site's times the person is free for.")
        case .hoursToAvoid: String(localized: "One range of hours, not your headaches", comment: "A Health grant's Gives back row, for hours to avoid.")
        case .summary: String(localized: "Only what you release", comment: "A Health grant's Gives back row, for the summary for a clinic.")
        case .triggerCheck: String(localized: "Nothing: it stays on your iPhone", comment: "A Health grant's Gives back row, for a trigger check on a choice's options.")
        }
    }
}

extension String {
    /// The string with its first letter capitalized: "The dinner with Wren".
    var capitalizingFirst: String {
        guard let first else { return self }
        return first.uppercased() + dropFirst()
    }
}
