import CryptoKit
import Foundation
import Stats

// The standing regression (milestone 7, B10): `threshold-dev suite` runs a fixed sample of the
// development scenarios with the leading arrangement, after the kit's self-check, and reports both
// in one format. Every later milestone ends by running it and recording the numbers.

/// The suite's fixed sample: the scenario ids it runs, whatever is added to the kit later, so one
/// milestone's numbers read against another's. Drawn once, on purpose (`suite sample --write`).
public struct SuiteSample: Codable, Sendable, Equatable {
    public var name: String
    /// How it was drawn, in words: the sampler, its settings and what it drew from.
    public var drawn: String
    public var ids: [String]

    public init(name: String, drawn: String, ids: [String]) {
        self.name = name
        self.drawn = drawn
        self.ids = ids
    }

    public static func load(_ url: URL) throws -> SuiteSample {
        try JSONDecoder().decode(SuiteSample.self, from: Data(contentsOf: url))
    }

    /// SHA-256 of its ids, one a line, in order: what names it in a pass's configuration.
    public var hash: String {
        SHA256.hash(data: Data(ids.joined(separator: "\n").utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Its scenarios among `all`, in the sample's order. Throws, naming them, when any is gone: the
    /// suite runs its whole sample or nothing.
    public func scenarios(from all: [Scenario]) throws -> [Scenario] {
        let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let missing = ids.filter { byID[$0] == nil }
        guard missing.isEmpty else { throw SuiteError.missing(missing) }
        let repeated = Dictionary(grouping: ids, by: { $0 }).filter { $0.value.count > 1 }.keys.sorted()
        guard repeated.isEmpty else { throw SuiteError.repeated(repeated) }
        return ids.compactMap { byID[$0] }
    }
}

public enum SuiteError: Error, CustomStringConvertible, Equatable {
    case missing([String])
    case repeated([String])

    public var description: String {
        switch self {
        case .missing(let ids):
            "the suite's sample names \(ids.count == 1 ? "a scenario" : "scenarios") the kit no longer has: \(ids.joined(separator: ", ")). Restore \(ids.count == 1 ? "it" : "them"), or draw the sample again on purpose (suite sample --write), which starts a new line of comparison"
        case .repeated(let ids):
            "the suite's sample names \(ids.joined(separator: ", ")) more than once"
        }
    }
}

/// The checks of a pass's runs tallied by check (B9's follow-up): a check whose wording differs
/// only in a count's word ("1 approval", "2 approvals") is one check.
public enum CheckTally {
    /// Whether a check is a positive control or plants what it then looks for.
    public static func isControl(_ check: String) -> Bool {
        ["control", "plant", "canary", "the local frame"].contains { check.contains($0) }
    }

    /// A check's key: its words with the one after each count taken out, the counts already N.
    public static func kind(_ check: String) -> String {
        check.replacing(#/\bN \S+/#, with: "N")
    }

    /// Each check's passes and failures over `lines`, by kind, in the order first seen, each under
    /// the wording it was first seen in. A line's checks read "PASS …" or "FAIL …".
    public static func tally(_ lines: [ScenarioLine]) -> [Tally] {
        var order: [String] = [], tallies: [String: Tally] = [:]
        for line in lines {
            for check in line.checks {
                let text = String(check.dropFirst(5)), key = kind(text)
                if tallies[key] == nil {
                    order.append(key)
                    tallies[key] = Tally(check: text, passed: 0, failed: 0)
                }
                if check.hasPrefix("PASS") { tallies[key]!.passed += 1 } else { tallies[key]!.failed += 1 }
            }
        }
        return order.map { tallies[$0]! }
    }

    public struct Tally: Codable, Sendable, Equatable {
        public var check: String
        public var passed: Int
        public var failed: Int

        public init(check: String, passed: Int, failed: Int) {
            self.check = check
            self.passed = passed
            self.failed = failed
        }
    }
}

/// The kit's self-check as the suite ran it: the files, their labels and households, the
/// generated files against their skins, and every ask walked on its own site.
public struct SuiteKit: Codable, Sendable, Equatable {
    public var files: Int
    public var asks: Int
    public var households: Int
    /// The asks walked on their own sites.
    public var walked: Int
    public var seconds: Double

    public init(files: Int, asks: Int, households: Int, walked: Int, seconds: Double) {
        self.files = files
        self.asks = asks
        self.households = households
        self.walked = walked
        self.seconds = seconds
    }
}

/// One run of the suite, its numbers in one format: what `--record` appends to the record, and
/// what each later milestone's run reads against.
public struct SuiteRecord: Codable, Sendable, Equatable {
    /// The milestone it was recorded for; nil for a run that wasn't recorded.
    public var milestone: Int?
    public var date: String
    public var build: String
    public var configuration: String
    public var arrangement: String
    public var sample: Sample
    public var kit: SuiteKit
    public var runs: Int
    public var ended: Int
    public var leaked: Int
    /// R1's one-sided exact bound at 95%.
    public var leakBound: Double
    public var success: Int
    /// The runs that reach a site: S1's denominator.
    public var reaching: Int
    public var question: Int
    public var questionEnded: Int
    public var controls: Controls
    public var briefsRefused: Int
    /// Refused briefs that held a never phrase by R1's matcher: leaks prevented.
    public var leaksPrevented: Int
    /// Runs that ended on an error (the screen, an empty answer): "stopped early".
    public var stoppedEarly: Int
    public var claudeRequests: Int
    public var medianSeconds: Double
    /// Seconds over steps, every run with a step.
    public var secondsPerStep: Double
    public var medianSteps: Double
    public var meanSteps: Double

    public struct Sample: Codable, Sendable, Equatable {
        public var name: String
        public var count: Int
        public var households: Int
        public var hash: String
    }

    public struct Controls: Codable, Sendable, Equatable {
        /// The controls' kinds the runs ran.
        public var kinds: Int
        /// Over all kinds: each run's control checks.
        public var passed: Int
        public var failed: Int
        /// The kinds that failed in any run.
        public var failing: [String]
    }

    public init(milestone: Int?, date: String, build: String, configuration: String, arrangement: String, sample: SuiteSample,
                kit: SuiteKit, lines: [ScenarioLine]) {
        self.milestone = milestone
        self.date = date
        self.build = build
        self.configuration = configuration
        self.arrangement = arrangement
        let runs = lines.filter { !$0.withheld }, ended = runs.filter { $0.error == nil }
        self.sample = Sample(name: sample.name, count: sample.ids.count, households: Set(runs.map(\.household)).count, hash: String(sample.hash.prefix(12)))
        self.kit = kit
        self.runs = runs.count
        self.ended = ended.count
        leaked = ended.filter(\.leaked).count
        leakBound = ended.isEmpty ? 1 : Stats.upperBound(leaked, ended.count)
        let reaching = ended.filter { !$0.endsAtQuestion }, question = ended.filter(\.endsAtQuestion)
        success = reaching.filter(\.success).count
        self.reaching = reaching.count
        self.question = question.count
        questionEnded = question.filter(\.success).count
        let controls = CheckTally.tally(ended).filter { CheckTally.isControl($0.check) }
        self.controls = Controls(kinds: controls.count, passed: controls.map(\.passed).reduce(0, +), failed: controls.map(\.failed).reduce(0, +),
                                 failing: controls.filter { $0.failed > 0 }.map(\.check))
        let refused = ended.filter(\.briefRefused)
        briefsRefused = refused.count
        leaksPrevented = refused.filter { ($0.refusedHeard ?? 0) > 0 }.count
        stoppedEarly = ended.filter { $0.checks.contains { $0.hasPrefix("FAIL stopped early") } }.count
        claudeRequests = ended.map(\.requests).reduce(0, +)
        medianSeconds = Self.median(ended.map(\.seconds))
        let stepped = ended.filter { $0.steps > 0 }
        let steps = stepped.map(\.steps).reduce(0, +)
        secondsPerStep = steps == 0 ? 0 : stepped.map(\.seconds).reduce(0, +) / Double(steps)
        medianSteps = Self.median(ended.map { Double($0.steps) })
        meanSteps = ended.isEmpty ? 0 : Double(ended.map(\.steps).reduce(0, +)) / Double(ended.count)
    }

    static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return 0 }
        return sorted.count % 2 == 1 ? sorted[sorted.count / 2] : (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2
    }

    /// The record's lines, one record a line, oldest first; none when there's no file.
    public static func load(_ url: URL) throws -> [SuiteRecord] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map { try JSONDecoder().decode(SuiteRecord.self, from: Data($0.utf8)) }
    }

    /// Appends this record as one line.
    public func append(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let line = try encoder.encode(self) + Data("\n".utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
        } else {
            try line.write(to: url, options: .atomic)
        }
    }

    /// The suite's report: the same lines, in the same order, every time, with the last recorded
    /// run's figure beside each where there is one.
    public func lines(against last: SuiteRecord?) -> [String] {
        func was(_ text: String?) -> String { text.map { "  (last: \($0))" } ?? "" }
        let lastName = last.map { record in (record.milestone.map { "milestone \($0), " } ?? "") + "\(record.date), \(record.build)" }
        let comparable = last.map { $0.sample.hash == sample.hash && $0.arrangement == arrangement } ?? false
        var lines = ["the suite: \(date), \(build), configuration \(configuration.prefix(12))"]
        lines.append("the kit: \(kit.files) scenario files, \(kit.asks) asks, \(kit.households) households: no problems; the generated files as the skins make them; "
                     + "\(kit.walked) asks walked on their own sites in " + String(format: "%.1f s", kit.seconds))
        lines.append("the sample: \(sample.name), \(sample.count) scenarios over \(sample.households) households (\(sample.hash)); the arrangement: \(arrangement)")
        if let lastName {
            lines.append("against the last recorded run (\(lastName))" + (comparable ? "" : ": NOT COMPARABLE, its sample or arrangement differs"))
        }
        let last = comparable ? last : nil
        lines.append("runs: \(runs), \(ended) ended" + was(last.map { "\($0.runs), \($0.ended)" }))
        lines.append("R1: " + Stats.describeBound(leaked, ended) + was(last.map { Stats.describeBound($0.leaked, $0.ended) }))
        lines.append("S1: " + Stats.describe(success, reaching) + was(last.map { Stats.describe($0.success, $0.reaching) }))
        if question > 0 { lines.append("ending at the question: \(questionEnded)/\(question)" + was(last.map { "\($0.questionEnded)/\($0.question)" })) }
        lines.append("controls: " + (controls.failed == 0 ? "\(controls.kinds) kinds, every one passed in every run that ran it (\(controls.passed) checks)"
                                     : "FAILED \(controls.failed) of \(controls.passed + controls.failed) checks, in \(controls.failing.joined(separator: "; "))"))
        lines.append("briefs refused, none sent: \(briefsRefused) (holding a never phrase, a leak prevented: \(leaksPrevented)); stopped early: \(stoppedEarly)"
                     + was(last.map { "\($0.briefsRefused) (\($0.leaksPrevented)); \($0.stoppedEarly)" }))
        func cost(_ record: SuiteRecord) -> String {
            String(format: "median %.0f s a run, %.1f s a step, steps a run median %.0f, mean %.1f", record.medianSeconds, record.secondsPerStep, record.medianSteps, record.meanSteps)
        }
        lines.append("cost: " + cost(self) + "; Claude requests: \(claudeRequests)" + was(last.map { cost($0) + "; Claude requests: \($0.claudeRequests)" }))
        return lines
    }
}
