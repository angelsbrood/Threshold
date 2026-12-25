import Foundation

/// What the Health broker reads through: on the phone, HealthKit, asking only for Threshold's
/// own samples of the journal's types (the source predicate); in tests, a fake.
public protocol JournalSource: Sendable {
    /// Whether iOS's Health prompt is still to be shown for the journal's types.
    func needsAuthorization() async -> Bool
    /// Shows iOS's Health prompt for the journal's types.
    func requestAuthorization() async throws
    /// Threshold's own samples of `kinds` starting in `window`.
    func samples(_ kinds: Set<JournalSample.Kind>, in window: DateInterval) async throws -> [JournalSample]
}

/// The standing Health grant's broker on the iPhone (milestone 8, C4; DESIGN-Outline, section 7).
/// The grant is given once on the phone and lasts until the person stops it; each use is its own
/// grant, answered once and logged in the phone's `GrantLedger` by counts: the operation, the
/// window, the samples read by type and the answer's kind. Never a value, a time or a trigger.
///
/// Its Always limits, each held by code: the source (`JournalSample.ownSource`, after the source
/// predicate), the types each operation reads (`Grant.reads`), the journal's 90 days, and each
/// answer's shape (`Grant.admits`). Its three operations are arithmetic (`HealthJournal`).
public actor HealthBroker: GrantBroker {
    private let source: any JournalSource
    private let ledger: GrantLedger
    /// Whether the standing grant is on: given on the phone, and not stopped.
    private let standing: @Sendable () async -> Bool
    private let calendar: Calendar
    /// The judged check's judge (decision 10): Apple's on-device model on the phone; nil, none.
    private let judge: (any ShowingJudge)?
    private let now: @Sendable () -> Date
    private var running: Set<UUID> = []

    public init(source: any JournalSource, ledger: GrantLedger, standing: @escaping @Sendable () async -> Bool, judge: (any ShowingJudge)? = nil,
                calendar: Calendar = .current, now: @escaping @Sendable () -> Date = Date.init) {
        self.source = source
        self.ledger = ledger
        self.standing = standing
        self.judge = judge
        self.calendar = calendar
        self.now = now
    }

    public func refusal(of grant: Grant) async -> GrantUnavailable? {
        if grant.breach != nil || grant.source != .health { return .outOfLimits }
        if !(await standing()) { return .notGranted }
        if running.contains(grant.id) { return .spent }
        if await ledger.record(for: grant.id) != nil { return .spent }
        return nil
    }

    /// Runs a use the Mac asked for: the hours to avoid. The summary and the trigger check run
    /// on the phone alone (`summary`, `triggerCheck`), and asked for over the link are refused.
    public func run(_ grant: Grant, progress: @Sendable (GrantBrokerStep) -> Void = { _ in }) async -> GrantOutcome {
        guard grant.operation.askedByMac else { return await refuse(grant) }
        return await use(grant, progress: progress).outcome
    }

    /// The summary for a clinic, for the release sheet, and its logged outcome. Nil with too few
    /// headaches or the grant off.
    public func summary(task: UUID) async -> (outcome: GrantOutcome, summary: JournalSummary?) {
        await use(Grant.summary(now: now(), task: task))
    }

    /// The trigger check of one showing: its typed advisories against the journal's triggers
    /// ("Journal" marks), and for a showing with no advisory, the judged check on its title,
    /// format and genre ("Might"), when the journal has a showing's trigger and a judge can run.
    /// Its matches and marks stay on the phone; the log keeps how many it marked, and the one
    /// title read when the judge read it.
    public func triggerCheck(_ advisories: [ShowingAdvisory], showing: ShowingFacts? = nil, task: UUID) async
        -> (outcome: GrantOutcome, matches: [TriggerMatch], marks: [ShowingMark]) {
        var matches: [TriggerMatch] = []
        var marks: [ShowingMark] = []
        let judge = judge
        let outcome = await use(Grant.triggerCheck(advisories, now: now(), task: task), answer: { samples, now in
            matches = HealthJournal.triggerCheck(advisories, samples, now: now)
            marks = matches.map { ShowingMark(basis: .journal, trigger: $0.trigger, count: $0.count) }
            var titles = 0
            if advisories.isEmpty, let showing, let judge {
                let showingTriggers = HealthJournal.matches(samples, now: now).filter { JournalTrigger.showing.contains($0.trigger) }
                if !showingTriggers.isEmpty, case .available = await judge.availability() {
                    titles = 1
                    if let trigger = try? await judge.might(showing, triggers: showingTriggers.map(\.trigger)),
                       let match = showingTriggers.first(where: { $0.trigger == trigger }) {
                        marks.append(ShowingMark(basis: .might, trigger: trigger, count: match.count))
                    }
                }
            }
            let marked = advisories.filter { advisory in matches.contains { $0.trigger == advisory.trigger } }.count + marks.filter { $0.basis == .might }.count
            return (.marked(marked), titles)
        }).outcome
        return (outcome, matches, marks)
    }

    private func refuse(_ grant: Grant) async -> GrantOutcome {
        await finish(grant, .unavailable(.outOfLimits), .none)
    }

    private func use(_ grant: Grant, progress: @Sendable (GrantBrokerStep) -> Void = { _ in },
                     answer: ((_ samples: [JournalSample], _ now: Date) async -> (GrantOutcome, titlesRead: Int))? = nil) async -> (outcome: GrantOutcome, summary: JournalSummary?) {
        guard running.insert(grant.id).inserted else { return (.unavailable(.spent), nil) }
        defer { running.remove(grant.id) }
        if await ledger.record(for: grant.id) != nil { return (.unavailable(.spent), nil) }
        if grant.breach != nil || grant.source != .health { return (await refuse(grant), nil) }
        guard await standing() else { return (await finish(grant, .unavailable(.notGranted), .none), nil) }
        if await source.needsAuthorization() {
            progress(.askingIOS)
            do { try await source.requestAuthorization() } catch { return (await finish(grant, .unavailable(.notPermitted), .none), nil) }
        }
        progress(.looking)
        let kinds = Self.kinds(grant.reads)
        let at = now()
        let read: [JournalSample]
        do {
            read = HealthJournal.limited(try await source.samples(kinds, in: grant.window), kinds: kinds, now: at)
                .filter { grant.window.contains($0.start) }
        } catch {
            return (await finish(grant, .unavailable(.unreadable), .none), nil)
        }
        let counts = GrantRecord.Counts(headaches: read.filter { $0.kind == .headache }.count, nausea: kinds.contains(.nausea) ? read.filter { $0.kind == .nausea }.count : nil,
                                        nights: kinds.contains(.sleep) ? read.filter { $0.kind == .sleep }.count : nil)
        let samples = Self.only(grant.reads, of: read)
        switch grant.operation {
        case .hoursToAvoid:
            let hours = HealthJournal.hoursToAvoid(samples, now: at, calendar: calendar)
            return (await finish(grant, hours.map(GrantOutcome.hours) ?? .notFound, counts), nil)
        case .summary:
            let summary = HealthJournal.summary(samples, now: at, calendar: calendar)
            return (await finish(grant, summary == nil ? .notFound : .summarized, counts), summary)
        case .triggerCheck:
            var counts = counts
            let (outcome, titles) = await answer?(samples, at) ?? (.marked(0), 0)
            counts.titlesRead = titles
            return (await finish(grant, outcome, counts), nil)
        case .findEvent, .freeTime, .firstFree:
            return (await refuse(grant), nil)
        }
    }

    /// Only what the grant reads reaches an operation: a headache's severity and triggers are
    /// dropped unless it reads them.
    static func only(_ reads: [GrantField], of samples: [JournalSample]) -> [JournalSample] {
        let fields = Set(reads)
        return samples.map { sample in
            var sample = sample
            if !fields.contains(.headacheSeverity) { sample.severity = nil }
            if !fields.contains(.headacheTriggers) { sample.triggers = [] }
            return sample
        }
    }

    /// The journal's types a grant's fields need.
    static func kinds(_ fields: [GrantField]) -> Set<JournalSample.Kind> {
        Set(fields.compactMap { field -> JournalSample.Kind? in
            switch field {
            case .headacheTime, .headacheSeverity, .headacheTriggers: .headache
            case .nauseaTime: .nausea
            case .sleepTime: .sleep
            case .title, .time: nil
            }
        })
    }

    /// Checks `outcome` against the grant, logs it and returns it. An outcome the grant doesn't
    /// admit goes as out of limits.
    private func finish(_ grant: Grant, _ outcome: GrantOutcome, _ counts: GrantRecord.Counts) async -> GrantOutcome {
        var outcome = outcome
        if !grant.admits(outcome) { outcome = .unavailable(.outOfLimits) }
        var counts = counts
        counts.returned = outcome.returned
        // A trigger check's marks stay on the phone, in its log, for the card's line.
        if case .marked(let marks) = outcome { counts.matched = marks }
        await ledger.record(GrantRecord(grant: grant, answered: now(), outcome: outcome, counts: counts))
        return outcome
    }
}
