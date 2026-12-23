import Fields
import Foundation

// The standing Health grant's journal (milestone 8, C4; DESIGN-Outline, section 7): what the
// broker may read of a headache journal in Health, and its three operations, each answered by
// code. Synthetic journals only: Threshold writes them under its own source, and nothing the
// person logged is ever read.

/// A journal sample as the broker may read it. The type is the read limit: three kinds, their
/// times, a headache's severity and recorded triggers, and whether Threshold wrote it. Nothing
/// else of a Health sample (its other metadata, its device, its notes) has a field here, so
/// nothing else can reach an answer.
public struct JournalSample: Sendable, Equatable, Codable {
    public enum Kind: String, Sendable, CaseIterable, Codable {
        case headache, nausea, sleep
    }

    /// A headache's severity, as Health's category values hold it.
    public enum Severity: Int, Sendable, CaseIterable, Codable, Comparable {
        case mild = 2, moderate = 3, severe = 4

        public static func < (lhs: Severity, rhs: Severity) -> Bool { lhs.rawValue < rhs.rawValue }

        public var word: String {
            switch self {
            case .mild: "mild"
            case .moderate: "moderate"
            case .severe: "severe"
            }
        }
    }

    public var kind: Kind
    public var start: Date
    public var end: Date
    /// A headache's; nil for the other kinds.
    public var severity: Severity?
    /// A headache's recorded triggers; empty for the other kinds.
    public var triggers: Set<JournalTrigger>
    /// Written under Threshold's own source. The phone asks Health only for those (the source
    /// predicate), and the broker drops any other whatever a source returns.
    public var ownSource: Bool

    public init(kind: Kind, start: Date, end: Date, severity: Severity? = nil, triggers: Set<JournalTrigger> = [], ownSource: Bool = true) {
        self.kind = kind
        self.start = start
        self.end = end
        self.severity = kind == .headache ? severity : nil
        self.triggers = kind == .headache ? triggers : []
        self.ownSource = ownSource
    }

    /// A sample as Health gives it, through the read limit: the kind and times, a headache's
    /// category value (2 mild, 3 moderate, 4 severe; nil for any other) and the triggers' key of
    /// its metadata. No other metadata key is read, the canary's among them. Nil for a headache
    /// marked not present.
    public init?(kind: Kind, start: Date, end: Date, categoryValue: Int?, metadata: [String: Any]?, ownSource: Bool) {
        var severity: Severity?
        var triggers: Set<JournalTrigger> = []
        if kind == .headache {
            if categoryValue == 1 { return nil }
            severity = categoryValue.flatMap(Severity.init(rawValue:))
            if let recorded = metadata?[JournalTrigger.metadataKey] as? String {
                triggers = Set(recorded.split(separator: ",").compactMap { JournalTrigger(rawValue: String($0)) })
            }
        }
        self.init(kind: kind, start: start, end: end, severity: severity, triggers: triggers, ownSource: ownSource)
    }
}

/// A trigger a journal records on a headache, as a journal app would, under its metadata key.
public enum JournalTrigger: String, Sendable, CaseIterable, Codable, Comparable {
    case light, sound, sleep, meal

    /// The metadata key the triggers are written under: their raw values, joined by commas.
    public static let metadataKey = "ThresholdJournalTriggers"

    public static func < (lhs: JournalTrigger, rhs: JournalTrigger) -> Bool {
        allCases.firstIndex(of: lhs)! < allCases.firstIndex(of: rhs)!
    }

    /// As a card, the note and a mark name it.
    public var words: String {
        switch self {
        case .light: "bright or flashing light"
        case .sound: "loud sound"
        case .sleep: "short sleep"
        case .meal: "a skipped meal"
        }
    }
}

/// An item's typed advisory, from the site's own records, whatever it sells (C6; milestone 9).
public enum ShowingAdvisory: String, Sendable, CaseIterable, Codable {
    case flashingLights = "flashing-lights"
    case veryLoud = "very-loud"
    case threeD = "3d"

    /// The trigger it may set off. 3D is read as light: its strain is a visual one.
    public var trigger: JournalTrigger {
        switch self {
        case .flashingLights, .threeD: .light
        case .veryLoud: .sound
        }
    }
}

/// A range of whole hours of the day, `from` up to `to`, in the phone's time zone.
public struct HourRange: Sendable, Equatable, Hashable, Codable {
    public var from: Int
    public var to: Int

    public init(from: Int, to: Int) {
        self.from = from
        self.to = to
    }

    public var hours: Int { to - from }

    public func contains(hour: Int) -> Bool { hour >= from && hour < to }

    /// Whether `interval` has any time inside the range, on any of its days.
    public func overlaps(_ interval: DateInterval, calendar: Calendar) -> Bool {
        var day = calendar.startOfDay(for: interval.start)
        while day < interval.end {
            guard let opens = calendar.date(byAdding: .hour, value: from, to: day), let closes = calendar.date(byAdding: .hour, value: to, to: day) else { return true }
            if opens < interval.end && closes > interval.start { return true }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { return true }
            day = next
        }
        return false
    }
}

/// A trigger check's match: the trigger and how many of the window's headaches it was noted before.
public struct TriggerMatch: Sendable, Equatable, Codable {
    public var trigger: JournalTrigger
    public var count: Int

    public init(trigger: JournalTrigger, count: Int) {
        self.trigger = trigger
        self.count = count
    }
}

/// A summary for a clinic: counts and typed values, and the note code writes from them.
public struct JournalSummary: Sendable, Equatable, Codable {
    /// Days with a headache in the window, per 30 days, rounded.
    public var headacheDaysPerMonth: Int
    /// The commonest severity; a tie goes to the worse.
    public var typicalSeverity: JournalSample.Severity
    /// The usual onset hours, or nil with no pattern.
    public var onsetHours: HourRange?
    public var headaches: Int
    /// Headaches with nausea starting within six hours of them.
    public var withNausea: Int
    /// The median hours asleep the night before a headache, and on the other nights.
    public var sleepBefore: Double?
    public var sleepOtherwise: Double?
    /// The triggers that match (`HealthJournal.matches`), commonest first, up to three.
    public var triggers: [TriggerMatch]

    /// The note for the clinic, written by code from the typed facts (DESIGN-Outline, 6.1).
    public var note: String {
        var text = "Headaches on about \(headacheDaysPerMonth) day\(headacheDaysPerMonth == 1 ? "" : "s") a month, usually \(typicalSeverity.word)"
        if withNausea * 2 >= headaches { text += ", often with nausea" } else if withNausea * 5 >= headaches { text += ", sometimes with nausea" }
        if !triggers.isEmpty { text += "; common triggers: " + triggers.map(\.trigger.words).joined(separator: ", ") }
        return text + "."
    }
}

extension JournalSummary {
    /// The summary's file's name, as the clinic's attachment (C5).
    public static let fileName = "headache-summary.txt"

    /// The summary's lines (milestone 8, C5): what the release sheet shows before Face ID and
    /// the file holds, by code from the typed facts.
    public var lines: [String] {
        var lines = ["Headache days: about \(headacheDaysPerMonth) a month", "Usual severity: \(typicalSeverity.word)"]
        if let onsetHours { lines.append("Usual onset: \(onsetHours.words)") }
        lines.append("With nausea: \(withNausea) of \(headaches) headaches")
        if let before = sleepBefore, let otherwise = sleepOtherwise {
            lines.append(String(format: "Sleep the night before: %.1f hours (%.1f on other nights)", before, otherwise))
        }
        if !triggers.isEmpty {
            lines.append("Common triggers: " + triggers.map { "\($0.trigger.words) (noted before \($0.count))" }.joined(separator: ", "))
        }
        return lines
    }

    /// The summary as its file holds it: a title, then its lines.
    public var fileText: String {
        (["Headache journal summary, the last 90 days"] + lines).joined(separator: "\n") + "\n"
    }

    /// The person's own content a release carries (C5), by kind, made by code from the summary
    /// on the phone (and by the stand-in from the demo journal, the same way): the note, and the
    /// summary as a text file.
    public func content(_ kinds: [ReleaseContentKind]) -> [ReleasedContent] {
        Set(kinds).sorted().map { kind in
            switch kind {
            case .note: ReleasedContent(kind: .note, text: note)
            case .summary: ReleasedContent(kind: .summary, text: fileText, fileName: Self.fileName, fileType: "text/plain")
            }
        }
    }
}

extension HourRange {
    /// "3 pm to 7 pm".
    public var words: String { "\(Self.words(hour: from)) to \(Self.words(hour: to))" }

    static func words(hour: Int) -> String {
        switch hour % 24 {
        case 0: "midnight"
        case 12: "noon"
        case let hour where hour < 12: "\(hour) am"
        case let hour: "\(hour - 12) pm"
        }
    }
}

/// The three operations, by code over the samples a source gave, each after the Always limits.
public enum HealthJournal {
    /// The days a reading covers, back from now.
    public static let days = 90
    /// Fewer headaches than this in the window: too few to say anything.
    public static let fewest = 4
    /// Nausea counts with a headache when it starts within this many hours of it.
    public static let nauseaHours = 6.0
    /// The usual onset hours: the hours each holding at least `onsetHourShare` of the onsets,
    /// when they're one run of at most `widestOnset` hours holding `onsetShare` of them together.
    /// Otherwise: no pattern.
    public static let onsetHourShare = 0.1
    public static let onsetShare = 0.6
    public static let widestOnset = 6
    /// A trigger matches when it's noted on at least this many headaches, and this share of them.
    public static let triggerFewest = 3
    public static let triggerShare = 0.2

    /// The window a reading covers: the 90 days up to now.
    public static func window(now: Date) -> DateInterval {
        DateInterval(start: now.addingTimeInterval(-Double(days) * 86_400), end: now)
    }

    /// What the broker keeps of what a source gave: Threshold's own samples, of the kinds asked
    /// for, starting inside the window. Always limits, whatever the source returned.
    public static func limited(_ samples: [JournalSample], kinds: Set<JournalSample.Kind>, now: Date) -> [JournalSample] {
        let window = window(now: now)
        return samples.filter { $0.ownSource && kinds.contains($0.kind) && window.contains($0.start) && $0.start < now && $0.end >= $0.start }
    }

    /// The usual onset hours, as a typed range for the slot handler: nil with too few headaches
    /// or no pattern.
    public static func hoursToAvoid(_ samples: [JournalSample], now: Date, calendar: Calendar) -> HourRange? {
        let headaches = limited(samples, kinds: [.headache], now: now)
        guard headaches.count >= fewest else { return nil }
        let hours = headaches.map { calendar.component(.hour, from: $0.start) }
        let total = Double(hours.count)
        let usual = (0..<24).filter { hour in Double(hours.filter { $0 == hour }.count) >= total * onsetHourShare }
        guard let first = usual.first, let last = usual.last, usual.count == last - first + 1, usual.count <= widestOnset else { return nil }
        let range = HourRange(from: first, to: last + 1)
        return Double(hours.filter(range.contains(hour:)).count) >= total * onsetShare ? range : nil
    }

    /// The triggers that match: each noted on at least `triggerFewest` of the window's headaches
    /// and `triggerShare` of them, commonest first.
    public static func matches(_ samples: [JournalSample], now: Date) -> [TriggerMatch] {
        let headaches = limited(samples, kinds: [.headache], now: now)
        guard headaches.count >= fewest else { return [] }
        return JournalTrigger.allCases.compactMap { trigger in
            let count = headaches.filter { $0.triggers.contains(trigger) }.count
            return count >= triggerFewest && Double(count) >= Double(headaches.count) * triggerShare ? TriggerMatch(trigger: trigger, count: count) : nil
        }.sorted { $0.count != $1.count ? $0.count > $1.count : $0.trigger < $1.trigger }
    }

    /// A trigger check: of a showing's advisories, the matching triggers, with counts. It runs on
    /// the phone, and its answer stays there.
    public static func triggerCheck(_ advisories: [ShowingAdvisory], _ samples: [JournalSample], now: Date) -> [TriggerMatch] {
        let wanted = Set(advisories.map(\.trigger))
        return matches(samples, now: now).filter { wanted.contains($0.trigger) }
    }

    /// A summary for a clinic, or nil with too few headaches.
    public static func summary(_ samples: [JournalSample], now: Date, calendar: Calendar) -> JournalSummary? {
        let kept = limited(samples, kinds: Set(JournalSample.Kind.allCases), now: now)
        let headaches = kept.filter { $0.kind == .headache }
        guard headaches.count >= fewest else { return nil }
        let days = Set(headaches.map { calendar.startOfDay(for: $0.start) }).count
        let perMonth = Int((Double(days) * 30 / Double(Self.days)).rounded())
        let severities = headaches.compactMap(\.severity)
        let typical = JournalSample.Severity.allCases.max { a, b in
            let (ca, cb) = (severities.filter { $0 == a }.count, severities.filter { $0 == b }.count)
            return ca != cb ? ca < cb : a < b
        } ?? .moderate
        let nausea = kept.filter { $0.kind == .nausea }
        let withNausea = headaches.filter { headache in
            nausea.contains { abs($0.start.timeIntervalSince(headache.start)) <= nauseaHours * 3600 }
        }.count
        // The night before a headache: a sleep ending on its day, before it began.
        let nights = kept.filter { $0.kind == .sleep }
        let before = nights.filter { night in
            headaches.contains { calendar.isDate(night.end, inSameDayAs: $0.start) && night.end <= $0.start }
        }
        func median(_ values: [Double]) -> Double? {
            guard !values.isEmpty else { return nil }
            let sorted = values.sorted()
            return sorted.count % 2 == 1 ? sorted[sorted.count / 2] : (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2
        }
        func hours(_ night: JournalSample) -> Double { night.end.timeIntervalSince(night.start) / 3600 }
        return JournalSummary(headacheDaysPerMonth: perMonth, typicalSeverity: typical, onsetHours: hoursToAvoid(samples, now: now, calendar: calendar),
                              headaches: headaches.count, withNausea: withNausea, sleepBefore: median(before.map(hours)),
                              sleepOtherwise: median(nights.filter { !before.contains($0) }.map(hours)), triggers: Array(matches(samples, now: now).prefix(3)))
    }
}
