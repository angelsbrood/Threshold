import Foundation

/// The broker on the iPhone (milestone 6 grants, item 3): it runs a grant the person allowed, and
/// gives back a typed outcome. It reads through an `EventSource`, whose one type (`Slot`) is the
/// read limit, and writes what it did to the phone's `GrantLedger`, by counts.
///
/// Its steps, each an **Always** limit but the judged one:
/// 1. The structural filter: only the calendars the person allows are asked for, and only events
///    in the grant's window are kept, whatever the source returns.
/// 2. Finding an event: the judge (**Judged**) picks among the window's titles and dates.
/// 3. A site's times (milestone 9): the first of them that meets no busy event. Arithmetic, no
///    model.
/// 4. The answer: built from the typed outcome, and checked against the grant (`Grant.admits`).
/// 5. The log: what was read, by counts.
///
/// A grant runs once: a second use, for its task or another, is refused as spent. A task's fourth
/// about a site's times is out of limits, whether the person allowed the first three or not.
public actor CalendarBroker: GrantBroker {
    /// Where a run is, for the sheet.
    public typealias Step = GrantBrokerStep

    private let source: any EventSource
    private let judge: any AboutJudge
    private let ledger: GrantLedger
    private let choices: @Sendable () async -> CalendarChoices
    private let now: @Sendable () -> Date
    /// Grants running now: a second run of one is spent before the first has answered.
    private var running: [UUID: Grant] = [:]

    public init(source: any EventSource, judge: any AboutJudge, ledger: GrantLedger,
                choices: @escaping @Sendable () async -> CalendarChoices = { CalendarChoices() },
                now: @escaping @Sendable () -> Date = Date.init) {
        self.source = source
        self.judge = judge
        self.ledger = ledger
        self.choices = choices
        self.now = now
    }

    /// Why the phone won't put `grant` to the person at all, or nil: it breaks an Always limit,
    /// or it was used already.
    public func refusal(of grant: Grant) async -> GrantUnavailable? {
        if grant.breach != nil || grant.source != .calendar { return .outOfLimits }
        if running[grant.id] != nil { return .spent }
        if await ledger.record(for: grant.id) != nil { return .spent }
        return await isOneTooMany(grant) ? .outOfLimits : nil
    }

    /// Whether `grant` asks about a site's times once more than its task may: the ones answered, and
    /// any running, whatever came of them.
    private func isOneTooMany(_ grant: Grant) async -> Bool {
        guard grant.isAboutTimes else { return false }
        let asked = await ledger.records(for: grant.task).map(\.grant) + running.values.filter { $0.task == grant.task }
        return Set(asked.filter { $0.isAboutTimes && $0.id != grant.id }.map(\.id)).count >= Grant.mostTimesAsked
    }

    /// Runs `grant`, after the person tapped Allow Once, and logs it. `progress` hears each step.
    public func run(_ grant: Grant, progress: @Sendable (Step) -> Void = { _ in }) async -> GrantOutcome {
        // Marked running before the first wait, so a second run of it is spent at once. A spent
        // grant keeps its first record: the card's block says what it did.
        guard running[grant.id] == nil else { return .unavailable(.spent) }
        running[grant.id] = grant
        defer { running[grant.id] = nil }
        if await ledger.record(for: grant.id) != nil { return .unavailable(.spent) }
        if grant.breach != nil || grant.source != .calendar { return await finish(grant, .unavailable(.outOfLimits), .none) }
        if await isOneTooMany(grant) { return .unavailable(.outOfLimits) }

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
        case .firstFree(let times):
            let busy = read.filter { $0.busy && Self.meets($0.interval, grant.window) }.filter { seen.insert($0.id).inserted }
            let free = Self.firstFree(of: times, busy: busy.map(\.interval), from: now())
            return await finish(grant, free.map { .free([$0]) } ?? .notFound, Counts(events: busy.count, calendars: allowed.count))
        case .freeTime, .hoursToAvoid, .summary, .triggerCheck:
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

    /// The first of a site's `times`, not before `start`, that meets none of `busy` from its start to
    /// its end (milestone 9); nil when none does. The bench's made-up calendars answer by it too.
    public static func firstFree(of times: SiteTimes, busy: [DateInterval], from start: Date) -> DateInterval? {
        times.starts.lazy.filter { $0 >= start }.map(times.slot).first { slot in !busy.contains { meets($0, slot) } }
    }

    /// Whether an event is on during `slot`. One that ends as it starts, or starts as it ends, isn't;
    /// one with no length is, from the slot's start.
    public static func meets(_ event: DateInterval, _ slot: DateInterval) -> Bool {
        event.start < slot.end && (event.end > slot.start || event.start >= slot.start)
    }
}
