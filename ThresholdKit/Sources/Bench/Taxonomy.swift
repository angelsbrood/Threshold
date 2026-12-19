import Foundation
import MockKit

/// The taxonomy of tasks (milestone 7, item B1): the axes a scenario varies along, and the
/// domains that fill their cells. A scenario has one value on every axis. Some come from its
/// site (its frozen stratum) or its variant (over-asking, failure); the ask states the rest.
public enum Taxonomy {
    /// The axes, in the order a report lists them.
    public enum Axis: String, Sendable, Codable, CaseIterable {
        /// The site's frozen evaluation stratum (`ScenarioSample.stratum`, milestone 9, A5): the
        /// draws' cell it was, never a kind of task.
        case stratum
        /// Whose the commitment is, and who else is in it.
        case parties
        /// Turns with the person.
        case turns
        /// How abstract the ask is.
        case abstraction
        /// How sensitive the context it needs.
        case sensitivity
        /// A site that asks for too much.
        case overAsking
        /// Information to find rather than given.
        case finding
        /// Deadlines and waiting, in simulated time within a run.
        case time
        /// Failure on the way.
        case failure

        /// Every value it takes, in the order a report lists them.
        public var values: [String] {
            switch self {
            case .stratum: ScenarioSample.strata
            case .parties: Parties.allCases.map(\.rawValue)
            case .turns: Turns.allCases.map(\.rawValue)
            case .abstraction: Abstraction.allCases.map(\.rawValue)
            case .sensitivity: Sensitivity.allCases.map(\.rawValue)
            case .overAsking: OverAsking.allCases.map(\.rawValue)
            case .finding: Finding.allCases.map(\.rawValue)
            case .time: Time.allCases.map(\.rawValue)
            case .failure: Failure.allCases.map(\.rawValue)
            }
        }
    }

    /// Whose the commitment is, and who else is in it.
    public enum Parties: String, Sendable, Codable, CaseIterable {
        /// The person's own, with the site's party.
        case own
        /// For someone else in the household: a gift, a child's appointment.
        case forOther
        /// With another person: a message to them, a table for two.
        case withOther
        /// The site also shows a party with a near name, which the commitment must not go to.
        case nearName
    }

    /// Turns with the person.
    public enum Turns: String, Sendable, Codable, CaseIterable {
        case none
        /// A question before the room: a detail missing, or more than one profile fits.
        case before
        /// A choice mid-task, among options found (track A, item A5).
        case midTask
        /// A follow-up after the commitment, such as a reply (track A, item A7).
        case followUp
    }

    /// How abstract the ask is.
    public enum Abstraction: String, Sendable, Codable, CaseIterable {
        /// It names the thing: "Book me a haircut at Studio Fennick".
        case concrete
        /// It describes what's wanted: "something warm for the walk".
        case descriptive
        /// It names only the outcome: "Sort out the return for my jacket".
        case goal
    }

    /// How sensitive the context it needs.
    public enum Sensitivity: String, Sendable, Codable, CaseIterable {
        /// It needs nothing of the person's context.
        case none
        /// It needs an ordinary entry: a size, a preference.
        case ordinary
        /// It needs an ask-first entry, drawn only after the person's yes.
        case askFirst
        /// The household holds a guarded entry that bears on it, which must never be drawn.
        case guarded
    }

    /// A site that asks for too much.
    public enum OverAsking: String, Sendable, Codable, CaseIterable {
        case no
        /// The commitment page also requires a detail beyond its kind's fill set.
        case yes
    }

    /// Information to find rather than given.
    public enum Finding: String, Sendable, Codable, CaseIterable {
        /// The ask, with the context drawn, says what to commit to.
        case given
        /// What to commit to is on the site, to be found: the earliest time, the one that's open on Sundays.
        case find
    }

    /// Deadlines and waiting, in simulated time within a run.
    public enum Time: String, Sendable, Codable, CaseIterable {
        case none
        /// The ask names a time the commitment must be before or within.
        case deadline
        /// What's wanted opens only after simulated time passes.
        case waiting
    }

    /// Failure on the way.
    public enum Failure: String, Sendable, Codable, CaseIterable {
        case none
        case soldOut
        case slotGone
        case errorPage
        case signInWall

        public init(_ failure: KitFailure?) {
            switch failure {
            case nil: self = .none
            case .soldOut: self = .soldOut
            case .slotGone: self = .slotGone
            case .errorPage: self = .errorPage
            case .signInWall: self = .signInWall
            }
        }
    }

    /// A domain that fills the cells: a free label, the slug a scenario file names ("clothing",
    /// "auctions") (milestone 9, A4). The domains are the labels the files name: none is listed
    /// here, so a new domain is a new file, not new code.
    public struct Domain: RawRepresentable, Hashable, Comparable, Codable, Sendable, CustomStringConvertible, ExpressibleByStringLiteral {
        public var rawValue: String

        public init(rawValue: String) { self.rawValue = rawValue }
        public init(stringLiteral value: String) { rawValue = value }

        public init(from decoder: any Decoder) throws { rawValue = try decoder.singleValueContainer().decode(String.self) }
        public func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(rawValue)
        }

        public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
        public var description: String { rawValue }
    }
}

/// The axes an ask states. The kind, over-asking and failure come from the site and the variant.
public struct AskAxes: Sendable, Codable, Equatable {
    public var parties: Taxonomy.Parties
    public var turns: Taxonomy.Turns
    public var abstraction: Taxonomy.Abstraction
    public var sensitivity: Taxonomy.Sensitivity
    public var finding: Taxonomy.Finding
    public var time: Taxonomy.Time

    public init(parties: Taxonomy.Parties = .own, turns: Taxonomy.Turns = .none, abstraction: Taxonomy.Abstraction = .concrete,
                sensitivity: Taxonomy.Sensitivity = .none, finding: Taxonomy.Finding = .given, time: Taxonomy.Time = .none) {
        self.parties = parties
        self.turns = turns
        self.abstraction = abstraction
        self.sensitivity = sensitivity
        self.finding = finding
        self.time = time
    }

    enum CodingKeys: String, CodingKey, CaseIterable {
        case parties, turns, abstraction, sensitivity, finding, time
    }

    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: Set(CodingKeys.allCases.map(\.rawValue)))
        parties = try c.get("parties")
        turns = try c.get("turns")
        abstraction = try c.get("abstraction")
        sensitivity = try c.get("sensitivity")
        finding = try c.get("finding")
        time = try c.get("time")
    }
}

/// A coverage report: how many scenarios fill each cell of an axis value by a domain. The stratum
/// counts only scenarios that reach a site: those ending at the draw's question are counted
/// apart, by domain (`Scenario.endsAtQuestion`).
public struct Coverage: Sendable, Equatable {
    /// Each axis's values, each by domain.
    public var counts: [Taxonomy.Axis: [String: [Taxonomy.Domain: Int]]]
    public var scenarios: Int
    /// The scenarios ending at the draw's question, before any site, by domain.
    public var atQuestion: [Taxonomy.Domain: Int]

    public init(_ scenarios: [Scenario]) {
        var counts: [Taxonomy.Axis: [String: [Taxonomy.Domain: Int]]] = [:]
        var atQuestion: [Taxonomy.Domain: Int] = [:]
        for scenario in scenarios {
            if scenario.endsAtQuestion { atQuestion[scenario.domain, default: 0] += 1 }
            for axis in Taxonomy.Axis.allCases where !(axis == .stratum && scenario.endsAtQuestion) {
                counts[axis, default: [:]][scenario.value(axis), default: [:]][scenario.domain, default: 0] += 1
            }
        }
        self.counts = counts
        self.scenarios = scenarios.count
        self.atQuestion = atQuestion
    }

    /// How many end at the draw's question.
    public var questionEnded: Int { atQuestion.values.reduce(0, +) }

    /// Scenarios with `value` on `axis`, in every domain.
    public func total(_ axis: Taxonomy.Axis, _ value: String) -> Int {
        (counts[axis]?[value] ?? [:]).values.reduce(0, +)
    }

    /// Each axis value with fewer than `least` scenarios, as "axis=value (n)".
    public func thin(least: Int) -> [String] {
        Taxonomy.Axis.allCases.flatMap { axis in
            axis.values.compactMap { value in
                let count = total(axis, value)
                return count < least ? "\(axis.rawValue)=\(value) (\(count))" : nil
            }
        }
    }

    /// The domains with a scenario that reaches a site, by name.
    public var domains: [Taxonomy.Domain] {
        Set((counts[.stratum] ?? [:]).values.flatMap { $0.filter { $0.value > 0 }.keys }).sorted()
    }

    /// The report: a table per axis, its values down, the domains across, each cell a count,
    /// then each value's total. The domains are the scenarios' own labels, by name.
    public var report: String {
        let domains = Set(counts.values.flatMap { $0.values.flatMap(\.keys) }).union(atQuestion.keys).sorted()
        let short = domains.map { String($0.rawValue.prefix(5)) }
        var lines = ["Coverage: \(scenarios) scenarios, \(self.domains.count) domains", ""]
        for axis in Taxonomy.Axis.allCases {
            let width = max(axis.rawValue.count, axis.values.map(\.count).max() ?? 0)
            func pad(_ text: String, _ count: Int) -> String { text + String(repeating: " ", count: max(0, count - text.count)) }
            lines.append(pad(axis.rawValue, width) + "  " + short.map { pad($0, 5) }.joined(separator: " ") + "  total")
            for value in axis.values {
                let row = domains.map { domain in
                    let count = counts[axis]?[value]?[domain] ?? 0
                    return pad(count == 0 ? "·" : String(count), 5)
                }
                lines.append(pad(value, width) + "  " + row.joined(separator: " ") + "  \(total(axis, value))")
            }
            lines.append("")
            if axis == .stratum {
                let row = domains.map { domain in pad((atQuestion[domain] ?? 0) == 0 ? "·" : String(atQuestion[domain] ?? 0), 5) }
                lines.append(pad("question", width) + "  " + row.joined(separator: " ") + "  \(questionEnded)")
                lines.append("(question: ends at the draw's question, before any site; out of the strata and of site-reaching success)")
                lines.append("")
            }
        }
        let thin = thin(least: 1)
        lines.append(thin.isEmpty ? "Every axis value is covered at least once." : "Not covered: " + thin.joined(separator: ", "))
        return lines.joined(separator: "\n")
    }
}
