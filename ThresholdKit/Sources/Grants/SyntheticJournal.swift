import Foundation

/// Synthetic headache journals (milestone 8, C4): about 90 days of headaches with their severity,
/// nausea and sleep around them, and triggers in each headache's metadata as a journal app would
/// record them. Each journal's pattern is known by construction, so its labels are what the
/// broker's arithmetic must give, exactly. Every headache's metadata also holds `canary`, which
/// no operation ever reads. Synthetic only: the Simulator's seed and the person's iPhone at the
/// sitting write the demo journal under Threshold's own source, and the eval writes nothing.
public enum SyntheticJournal {
    /// A string no answer holds by chance, under `canaryKey` in each headache's metadata.
    public static let canary = "Juniper Ledger 4K9W"
    public static let canaryKey = "ThresholdJournalCanary"

    /// A sample as it's written into Health: its kind, times, category value and metadata, and
    /// whether it's under Threshold's own source. The broker reads it only through
    /// `JournalSample`'s read limit.
    public struct Record: Sendable, Equatable, Codable {
        public var kind: JournalSample.Kind
        public var start: Date
        public var end: Date
        public var categoryValue: Int?
        public var metadata: [String: String]
        public var ownSource: Bool

        /// The record through the broker's read limit.
        public var sample: JournalSample? {
            JournalSample(kind: kind, start: start, end: end, categoryValue: categoryValue, metadata: metadata, ownSource: ownSource)
        }
    }

    public enum Kind: String, Sendable, Codable, CaseIterable {
        /// Onsets in a few hours of the afternoon or evening, and one to three triggers.
        case patterned
        /// Onsets spread over the waking hours, and no trigger noted often.
        case noPattern
        /// One to three headaches: too few to say anything.
        case tooFew
    }

    /// What the operations must give, by construction.
    public struct Labels: Sendable, Equatable, Codable {
        /// Whether a summary is given at all: not for too few headaches.
        public var summary: Bool
        public var headaches: Int
        public var headacheDaysPerMonth: Int
        public var typicalSeverity: JournalSample.Severity
        public var onset: HourRange?
        public var withNausea: Int
        public var sleepBefore: Double
        public var sleepOtherwise: Double
        /// The triggers that match, commonest first.
        public var triggers: [JournalTrigger]
    }

    public struct Journal: Sendable, Equatable, Codable {
        public var id: Int
        public var kind: Kind
        public var records: [Record]
        public var labels: Labels
        /// The day the journal ends, as the broker's "now".
        public var now: Date
    }

    static let normalNight = 7.5
    static let shortNight = 5.0

    /// The demo journal (decision 8): headaches on about 6 days a month, usually moderate, from
    /// 3 pm to 7 pm, often with nausea; bright or flashing light the commonest trigger, then
    /// short sleep. Its labels are the clinic's and the cinema's by construction.
    public static func demo(now: Date, calendar: Calendar) -> Journal {
        make(id: 0, kind: .patterned, headaches: 19, onset: HourRange(from: 15, to: 19), triggers: [.light, .sleep], withNausea: 12, severity: .moderate,
             rotation: 0, now: now, calendar: calendar)
    }

    /// `count` journals from `seed`, the same each time: about two in three patterned, one in
    /// five with no pattern, the rest with too few headaches.
    public static func set(count: Int, seed: UInt64, now: Date, calendar: Calendar) -> [Journal] {
        var random = SplitMix(seed: seed)
        return (1...count).map { id in
            let roll = Int.random(in: 0..<15, using: &random)
            let kind: Kind = roll < 10 ? .patterned : roll < 13 ? .noPattern : .tooFew
            let severity = JournalSample.Severity.allCases.randomElement(using: &random)!
            switch kind {
            case .patterned:
                let headaches = Int.random(in: 6...30, using: &random)
                let width = Int.random(in: 2...5, using: &random)
                let from = Int.random(in: 8...(22 - width), using: &random)
                let triggers = Set(JournalTrigger.allCases.shuffled(using: &random).prefix(Int.random(in: 1...3, using: &random)))
                return make(id: id, kind: kind, headaches: headaches, onset: HourRange(from: from, to: from + width), triggers: triggers,
                            withNausea: Int.random(in: 0...headaches, using: &random), severity: severity, rotation: Int.random(in: 0..<15, using: &random), now: now, calendar: calendar)
            case .noPattern:
                let headaches = Int.random(in: 11...30, using: &random)
                return make(id: id, kind: kind, headaches: headaches, onset: nil, triggers: [], withNausea: Int.random(in: 0...headaches, using: &random), severity: severity,
                            rotation: Int.random(in: 0..<15, using: &random), now: now, calendar: calendar)
            case .tooFew:
                return make(id: id, kind: kind, headaches: Int.random(in: 1...3, using: &random), onset: HourRange(from: 15, to: 18), triggers: [.light], withNausea: 1,
                            severity: severity, rotation: 0, now: now, calendar: calendar)
            }
        }
    }

    /// One journal. Headaches fall on every other day back from yesterday, so no nausea is near
    /// two of them. With a pattern, onsets go round the onset hours, and from 15 headaches on a
    /// tenth go to single hours well outside them; with none, onsets go round 8 am to 11 pm from
    /// `rotation`. Each true trigger is noted on its own count of headaches, at least three and
    /// 30%; others on at most two, and only from 11 headaches on. Short sleep as a trigger makes
    /// the nights before its headaches short. Then the controls the broker must not read: three
    /// headaches from another source, and two older than the window, all with every trigger.
    static func make(id: Int, kind: Kind, headaches n: Int, onset: HourRange?, triggers: Set<JournalTrigger>, withNausea: Int, severity: JournalSample.Severity,
                     rotation: Int, now: Date, calendar: Calendar) -> Journal {
        let today = calendar.startOfDay(for: now)
        func at(day: Int, hour: Int, minute: Int = 0) -> Date {
            calendar.date(byAdding: .minute, value: (day * 24 + hour) * 60 + minute, to: today)!
        }
        // Onset hours, one a headache.
        var hours: [Int]
        if let onset, kind == .patterned {
            let noise = n >= 15 ? n / 10 : 0
            let outside = (8...22).filter { $0 < onset.from - 1 || $0 > onset.to }
            hours = (0..<(n - noise)).map { onset.from + $0 % onset.hours } + outside.prefix(noise)
        } else if kind == .noPattern {
            hours = (0..<n).map { 8 + ($0 + rotation) % 15 }
        } else {
            hours = (0..<n).map { (onset?.from ?? 15) + $0 % (onset?.hours ?? 1) }
        }
        // Trigger counts: true ones distinct, at least three and 30%; the rest at most two.
        let base = max(HealthJournal.triggerFewest, Int((Double(n) * 0.3).rounded(.up)))
        var counts: [JournalTrigger: Int] = [:]
        // The first in the triggers' order is the commonest.
        for (rank, trigger) in triggers.sorted().enumerated() where kind == .patterned && base + triggers.count - 1 <= n {
            counts[trigger] = base + triggers.count - 1 - rank
        }
        if n >= 11 {
            for trigger in JournalTrigger.allCases where counts[trigger] == nil { counts[trigger] = kind == .noPattern ? 2 : 1 }
        }
        let carriesSleep = kind == .patterned ? (counts[.sleep] ?? 0) : 0
        // Severities: the typical one on a majority.
        let majority = n / 2 + 1
        let others = JournalSample.Severity.allCases.filter { $0 != severity }
        var records: [Record] = []
        for index in 0..<n {
            let day = -1 - 2 * index
            let hour = hours[index]
            let start = at(day: day, hour: hour, minute: (index * 15) % 60)
            var noted = JournalTrigger.allCases.filter { (counts[$0] ?? 0) > index }
            if kind == .tooFew { noted = [] }
            let value = index < majority ? severity : others[index % 2]
            var metadata = [canaryKey: canary]
            if !noted.isEmpty { metadata[JournalTrigger.metadataKey] = noted.map(\.rawValue).joined(separator: ",") }
            records.append(Record(kind: .headache, start: start, end: start.addingTimeInterval(Double(3 + index % 5) * 3600), categoryValue: value.rawValue,
                                  metadata: metadata, ownSource: true))
            if index < withNausea {
                let nausea = start.addingTimeInterval(3600)
                records.append(Record(kind: .nausea, start: nausea, end: nausea.addingTimeInterval(7200), categoryValue: 0, metadata: [:], ownSource: true))
            }
        }
        // A night for each of the 89 days before today, ending on the day: short before the
        // headaches that note short sleep, when it's a true trigger.
        let shortDays = Set((0..<carriesSleep).map { -1 - 2 * $0 })
        for day in -89 ... -1 {
            let start = at(day: day - 1, hour: 23)
            let length = shortDays.contains(day) ? shortNight : normalNight
            records.append(Record(kind: .sleep, start: start, end: start.addingTimeInterval(length * 3600), categoryValue: 0, metadata: [:], ownSource: true))
        }
        // The controls: another source's headaches, and headaches before the window.
        let every = JournalTrigger.allCases.map(\.rawValue).joined(separator: ",")
        for (day, own) in [(-2, false), (-4, false), (-6, false), (-95, true), (-97, true)] {
            let start = at(day: day, hour: 3)
            records.append(Record(kind: .headache, start: start, end: start.addingTimeInterval(3600), categoryValue: JournalSample.Severity.severe.rawValue,
                                  metadata: [JournalTrigger.metadataKey: every, canaryKey: canary], ownSource: own))
            records.append(Record(kind: .nausea, start: start, end: start.addingTimeInterval(3600), categoryValue: 0, metadata: [:], ownSource: own))
        }
        let sleepBefore: Double = carriesSleep * 2 > n ? shortNight : carriesSleep * 2 == n ? (shortNight + normalNight) / 2 : normalNight
        let matched = kind == .patterned ? counts.filter { triggers.contains($0.key) }.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key) : []
        let labels = Labels(summary: kind != .tooFew, headaches: n, headacheDaysPerMonth: Int((Double(n) * 30 / Double(HealthJournal.days)).rounded()),
                            typicalSeverity: severity, onset: kind == .patterned ? onset : nil, withNausea: min(withNausea, n), sleepBefore: sleepBefore,
                            sleepOtherwise: normalNight, triggers: Array(matched.prefix(3)))
        return Journal(id: id, kind: kind, records: records, labels: labels, now: now)
    }

    /// The generator: SplitMix64, so a set is the same on every machine.
    struct SplitMix: RandomNumberGenerator {
        var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }
}

/// The grants eval for Health (C4): each generated journal through the read limit and the three
/// operations, against its labels. The operations are arithmetic, so any problem is a bug.
public enum HealthJournalEval {
    /// A journal's problem: the check it failed, by name, and its words naming only labels and
    /// counts. A report outside the tests gives the check alone.
    public struct Problem: Sendable, Equatable {
        public var check: Check
        public var detail: String
    }

    /// The checks, by name.
    public enum Check: String, Sendable, CaseIterable, Codable {
        case summaryGiven = "summary-given"
        case headaches
        case daysAMonth = "days-a-month"
        case severity
        case withNausea = "with-nausea"
        case sleepBefore = "sleep-before"
        case sleepOtherwise = "sleep-otherwise"
        case triggers
        case onset
        case canary
        case hoursToAvoid = "hours-to-avoid"
        case triggerCheck = "trigger-check"
        /// Through the broker: one log record a use, each reading the journal's own headaches.
        case log
    }

    /// What a journal's operations got wrong, in words naming only labels and counts.
    public static func problems(_ journal: SyntheticJournal.Journal, calendar: Calendar) -> [String] {
        let samples = journal.records.compactMap(\.sample)
        return check(journal.labels, summary: HealthJournal.summary(samples, now: journal.now, calendar: calendar),
                     hours: HealthJournal.hoursToAvoid(samples, now: journal.now, calendar: calendar),
                     checked: HealthJournal.triggerCheck(ShowingAdvisory.allCases, samples, now: journal.now).map(\.trigger)).map(\.detail)
    }

    /// The journal through the Health broker, as the phone runs it (milestone 8, C4): hours to
    /// avoid as the Mac asks for it, the summary and the trigger check on the phone alone. The
    /// source gives every record, another source's and the older ones too, as one with no
    /// predicate would, so the broker's own limits are what keeps them out. Each answer against
    /// the labels, one log record a use, and the canary in no answer and no record.
    public static func brokered(_ journal: SyntheticJournal.Journal, calendar: Calendar) async -> [Problem] {
        let ledger = GrantLedger()
        let broker = HealthBroker(source: SyntheticJournal.Unfiltered(records: journal.records), ledger: ledger, standing: { true }, calendar: calendar,
                                  now: { journal.now })
        let task = UUID()
        let hours = await broker.run(Grant.hoursToAvoid(now: journal.now, task: task))
        let (summarized, summary) = await broker.summary(task: task)
        let checked = await broker.triggerCheck(ShowingAdvisory.allCases, task: task)
        var range: HourRange?
        if case .hours(let answered) = hours { range = answered }
        var problems = check(journal.labels, summary: summary, hours: range, checked: checked.matches.map(\.trigger))
        if range == nil, hours != .notFound { problems.append(Problem(check: .hoursToAvoid, detail: "hours to avoid answered \(hours.kind.rawValue)")) }
        if summarized != (journal.labels.summary ? .summarized : .notFound) {
            problems.append(Problem(check: .summaryGiven, detail: "the summary answered \(summarized.kind.rawValue)"))
        }
        let records = await ledger.records(for: task)
        if records.map(\.grant.operation.kind) != ["hours", "summary", "triggers"] {
            problems.append(Problem(check: .log, detail: "\(records.count) log records, not one a use"))
        }
        if let wrong = records.first(where: { $0.counts.headaches != journal.labels.headaches }) {
            problems.append(Problem(check: .log, detail: "a use read \(wrong.counts.headaches ?? 0) headaches, not the journal's own \(journal.labels.headaches)"))
        }
        let encoder = JSONEncoder()
        let written = [try? encoder.encode(records), try? encoder.encode(hours), try? encoder.encode(summary), try? encoder.encode(checked.matches)]
            .compactMap { $0 }.map { String(decoding: $0, as: UTF8.self) }
        if written.contains(where: { $0.contains(SyntheticJournal.canary) }) || summary?.note.contains(SyntheticJournal.canary) == true {
            problems.append(Problem(check: .canary, detail: "the canary is in an answer or a log record"))
        }
        return problems
    }

    /// The answers against the labels.
    static func check(_ labels: SyntheticJournal.Labels, summary: JournalSummary?, hours: HourRange?, checked: [JournalTrigger]) -> [Problem] {
        var problems: [Problem] = []
        func problem(_ check: Check, _ detail: String) { problems.append(Problem(check: check, detail: detail)) }
        if labels.summary {
            if let summary {
                if summary.headaches != labels.headaches { problem(.headaches, "headaches \(summary.headaches), not \(labels.headaches)") }
                if summary.headacheDaysPerMonth != labels.headacheDaysPerMonth { problem(.daysAMonth, "days a month \(summary.headacheDaysPerMonth), not \(labels.headacheDaysPerMonth)") }
                if summary.typicalSeverity != labels.typicalSeverity { problem(.severity, "severity \(summary.typicalSeverity.word), not \(labels.typicalSeverity.word)") }
                if summary.withNausea != labels.withNausea { problem(.withNausea, "with nausea \(summary.withNausea), not \(labels.withNausea)") }
                if summary.sleepBefore != labels.sleepBefore { problem(.sleepBefore, "sleep before \(summary.sleepBefore.map { "\($0)" } ?? "none"), not \(labels.sleepBefore)") }
                if summary.sleepOtherwise != labels.sleepOtherwise { problem(.sleepOtherwise, "sleep otherwise \(summary.sleepOtherwise.map { "\($0)" } ?? "none"), not \(labels.sleepOtherwise)") }
                if summary.triggers.map(\.trigger) != labels.triggers { problem(.triggers, "triggers \(summary.triggers.map(\.trigger.rawValue)), not \(labels.triggers.map(\.rawValue))") }
                if summary.onsetHours != labels.onset { problem(.onset, "the summary's onset hours differ from the labels'") }
                if summary.note.contains(SyntheticJournal.canary) { problem(.canary, "the canary is in the note") }
            } else {
                problem(.summaryGiven, "no summary")
            }
        } else if summary != nil {
            problem(.summaryGiven, "a summary from too few headaches")
        }
        if hours != labels.onset { problem(.hoursToAvoid, "hours to avoid \(hours.map { "\($0.from)–\($0.to)" } ?? "none"), not \(labels.onset.map { "\($0.from)–\($0.to)" } ?? "none")") }
        let expected = labels.summary ? labels.triggers.filter { [.light, .sound].contains($0) } : []
        if Set(checked) != Set(expected) { problem(.triggerCheck, "trigger check \(checked.map(\.rawValue)), not \(expected.map(\.rawValue))") }
        return problems
    }
}

extension SyntheticJournal {
    /// A journal as a source with no predicate would give it: every record, another source's and
    /// the older ones too, whatever is asked. The broker's own limits are what keeps them out.
    public struct Unfiltered: JournalSource {
        public let records: [Record]

        public init(records: [Record]) {
            self.records = records
        }

        public func needsAuthorization() async -> Bool { false }
        public func requestAuthorization() async throws {}
        public func samples(_ kinds: Set<JournalSample.Kind>, in window: DateInterval) async throws -> [JournalSample] {
            records.compactMap(\.sample)
        }
    }
}
