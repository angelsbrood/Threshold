import Foundation

/// The broker on the iPhone (milestone 6 grants, item 3): it runs a grant the person allowed, and
/// gives back a typed outcome. It reads through an `EventSource`, whose one type (`Slot`) is the
/// read limit, and writes what it did to the phone's `GrantLedger`, by counts.
///
/// Its steps, each an **Always** limit but the judged one:
/// 1. The structural filter: only the calendars the person allows are asked for, and only events
///    in the grant's window are kept, whatever the source returns.
/// 2. Finding an event: the judge (**Judged**) picks among the window's titles and dates.
/// 3. Free time: the gaps between busy events, inside the window and waking hours. Arithmetic,
///    no model.
/// 4. The answer: built from the typed outcome, and checked against the grant (`Grant.admits`).
/// 5. The log: what was read, by counts.
///
/// A grant runs once: a second use, for its task or another, is refused as spent.
public actor CalendarBroker: GrantBroker {
    /// Where a run is, for the sheet.
    public typealias Step = GrantBrokerStep

    private let source: any EventSource
    private let judge: any AboutJudge
    private let ledger: GrantLedger
    private let choices: @Sendable () async -> CalendarChoices
    private let waking: Range<Int>
    private let calendar: Calendar
    private let now: @Sendable () -> Date
    /// Grants running now: a second run of one is spent before the first has answered.
    private var running: Set<UUID> = []

    /// `waking` are the hours free times may fall in, in `calendar`'s time zone: 8 am to 9 pm.
    public init(source: any EventSource, judge: any AboutJudge, ledger: GrantLedger,
                choices: @escaping @Sendable () async -> CalendarChoices = { CalendarChoices() },
                waking: Range<Int> = 8..<21, calendar: Calendar = .current, now: @escaping @Sendable () -> Date = Date.init) {
        self.source = source
        self.judge = judge
        self.ledger = ledger
        self.choices = choices
        self.waking = waking
        self.calendar = calendar
        self.now = now
    }

    /// Why the phone won't put `grant` to the person at all, or nil: it breaks an Always limit,
    /// or it was used already.
    public func refusal(of grant: Grant) async -> GrantUnavailable? {
        if grant.breach != nil || grant.source != .calendar { return .outOfLimits }
        if running.contains(grant.id) { return .spent }
        if await ledger.record(for: grant.id) != nil { return .spent }
        return nil
    }

    /// Runs `grant`, after the person tapped Allow Once, and logs it. `progress` hears each step.
    public func run(_ grant: Grant, progress: @Sendable (Step) -> Void = { _ in }) async -> GrantOutcome {
        // Marked running before the first wait, so a second run of it is spent at once. A spent
        // grant keeps its first record: the card's block says what it did.
        guard running.insert(grant.id).inserted else { return .unavailable(.spent) }
        defer { running.remove(grant.id) }
        if await ledger.record(for: grant.id) != nil { return .unavailable(.spent) }
        if grant.breach != nil || grant.source != .calendar { return await finish(grant, .unavailable(.outOfLimits), .none) }

        // iOS's layer: the first Allow Once asks.
        var access = await source.access()
        if access == .notDetermined {
            progress(.askingIOS)
            access = await source.requestAccess()
        }
        guard access.reads else { return await finish(grant, .unavailable(.notPermitted), .none) }
        // The person's layer: the calendars they allow.
        let allowed = await choices().allowed(of: await source.calendars())
        guard !allowed.isEmpty else { return await finish(grant, .unavailable(.noCalendars), .none) }
        // No model, no finding: nothing is read, and there's no weaker match.
        if case .findEvent = grant.operation, case .unavailable = await judge.availability() {
            return await finish(grant, .unavailable(.noModel), Counts(calendars: allowed.count))
        }

        progress(.looking)
        let read: [Slot]
        do {
            read = try await source.slots(in: allowed, overlapping: grant.window)
        } catch {
            return await finish(grant, .unavailable(.unreadable), Counts(calendars: allowed.count))
        }
        var seen: Set<String> = []
        switch grant.operation {
        case .findEvent(let about):
            // Events that start in the window, as `Grant.admits` takes them, earliest first.
            let inWindow = read
                .filter { grant.window.start <= $0.interval.start && $0.interval.start < grant.window.end }
                .filter { seen.insert($0.id).inserted }
                .sorted { ($0.interval.start, $0.title) < ($1.interval.start, $1.title) }
            var counts = Counts(events: inWindow.count, calendars: allowed.count)
            guard !inWindow.isEmpty else { return await finish(grant, .notFound, counts) }
            let candidates = inWindow.enumerated().map { JudgeCandidate(number: $0.offset + 1, title: $0.element.title, interval: $0.element.interval) }
            counts.titlesRead = candidates.count
            let pick: Int?
            do {
                pick = try await judge.pick(about: about, among: candidates)
            } catch {
                return await finish(grant, .unavailable(.other), counts)
            }
            guard let pick, candidates.indices.contains(pick - 1) else { return await finish(grant, .notFound, counts) }
            counts.matched = 1
            return await finish(grant, .found(candidates[pick - 1].interval), counts)
        case .freeTime(let minutes):
            let busy = read
                .filter { $0.busy && $0.interval.end > grant.window.start && $0.interval.start < grant.window.end }
                .filter { seen.insert($0.id).inserted }
            let times = Self.freeTimes(busy: busy.map(\.interval), in: grant.window, from: now(), minutes: minutes, waking: waking, calendar: calendar)
            let counts = Counts(events: busy.count, calendars: allowed.count)
            return await finish(grant, times.isEmpty ? .notFound : .free(times), counts)
        case .hoursToAvoid, .summary, .triggerCheck:
            return await finish(grant, .unavailable(.outOfLimits), .none)
        }
    }

    /// Logs `grant` as declined: the person tapped Don't Allow, and nothing was read.
    public func decline(_ grant: Grant) async -> GrantOutcome {
        if await refusal(of: grant) == .spent { return .unavailable(.spent) }
        return await finish(grant, .declined, .none)
    }

    private typealias Counts = GrantRecord.Counts

    /// Checks `outcome` against the grant, logs it and returns it. An outcome the grant doesn't
    /// admit goes as out of limits, its dates never.
    private func finish(_ grant: Grant, _ outcome: GrantOutcome, _ counts: Counts) async -> GrantOutcome {
        var outcome = outcome
        var counts = counts
        if !grant.admits(outcome) {
            outcome = .unavailable(.outOfLimits)
            counts.matched = 0
        }
        counts.returned = outcome.returned
        await ledger.record(GrantRecord(grant: grant, answered: now(), outcome: outcome, counts: counts))
        return outcome
    }

    /// Up to `Grant.mostFreeTimes` free times of exactly `minutes`, earliest first, one from each
    /// gap between `busy` intervals, inside `window` and each day's `waking` hours, not before
    /// `start`, and starting on a quarter hour. Each is the time asked for, not the whole gap: the
    /// Mac learns when the person is free, not how free.
    public static func freeTimes(busy: [DateInterval], in window: DateInterval, from start: Date, minutes: Int,
                                 waking: Range<Int>, calendar: Calendar) -> [DateInterval] {
        let length = TimeInterval(minutes * 60)
        let begin = max(window.start, start)
        guard begin < window.end, length > 0, waking.lowerBound >= 0, waking.upperBound <= 24 else { return [] }
        let busy = busy.sorted { $0.start < $1.start }
        var times: [DateInterval] = []
        var day = calendar.startOfDay(for: begin)
        while day < window.end, times.count < Grant.mostFreeTimes {
            guard let wake = calendar.date(byAdding: .hour, value: waking.lowerBound, to: day),
                  let sleep = calendar.date(byAdding: .hour, value: waking.upperBound, to: day),
                  let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            let end = min(sleep, window.end)
            // Walk the day's gaps: from the cursor to the next busy start, then past its end.
            var cursor = max(wake, begin)
            for interval in busy + [DateInterval(start: end, duration: 0)] where interval.end > cursor {
                let from = quarter(cursor)
                if min(interval.start, end).timeIntervalSince(from) >= length {
                    times.append(DateInterval(start: from, duration: length))
                    if times.count == Grant.mostFreeTimes { break }
                }
                if interval.start >= end { break }
                cursor = max(cursor, interval.end)
            }
            day = next
        }
        return times
    }

    /// `date`, up to the next quarter hour.
    static func quarter(_ date: Date) -> Date {
        let seconds = date.timeIntervalSinceReferenceDate
        return Date(timeIntervalSinceReferenceDate: (seconds / 900).rounded(.up) * 900)
    }
}
