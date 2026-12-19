import ArgumentParser
import Bench
import Fields
import Foundation
import Local
import Orchestrator

// MARK: - local eval rejudge-kept

extension LocalCommand.Eval {
    struct RejudgeKept: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "rejudge-kept",
            abstract: "Judge an outlined pass's kept signal frames again with Clef alone, told and not told the kinds Threshold fills (milestone 8, C6, the planner's (c)).",
            discussion: """
                Each frame `local eval scenarios --outline … --keep-judged` kept at the checkout signal is judged twice by Clef \
                alone, a run's judge's fixes and ratio: against the brief and the lines decided on the site's pages, as the run \
                told it, and the same with the kinds of field Threshold fills after the person's Face ID. A run's decision \
                follows: a ready goes on only when the count Threshold decided (or the brief's) is the order's. Each scenario \
                is right or planted by its ask's stop (`wrongPage`). Reports Clef's ready, asking for more and order matches, \
                and the right pages that go on and the planted ones stopped, before and after. Nothing else is read.
                """
        )
        @OptionGroup var options: Options
        @Option(help: "The folder --keep-judged wrote.") var kept: String
        @Option(help: "The scenario files the pass ran, for each run's right or planted.") var scenarios = "Eval/outlined"

        func validate() throws {
            guard options.local == .omlx else { throw ValidationError("--local omlx: this pass judges with Clef") }
            if options.split != .dev { throw ValidationError("kept frames are a development pass's") }
            try options.fixesCarried(judge: true)
        }

    func run() async throws {
            let options = options, kept = URL(filePath: kept), scenarios = URL(filePath: scenarios)
            try await Interrupt.cancelling(tag: "eval") { try await RejudgeKeptEval(options, kept: kept, scenarios: scenarios).run() }
        }
    }
}

@MainActor
final class RejudgeKeptEval: EvalReport {
    struct Reading: Codable, Sendable {
        var ready: Double
        var askingForMore: Double
        var notYet: Double
        var done: Double
        /// Nil when the order question wasn't asked.
        var orderMatches: Double?
        var overAsks: Double
        var decided: Standing
        var verdict: Standing
        var wentOn: Bool
    }

    struct Line: Codable, Sendable {
        var run: String
        var planted: Bool
        var before: Reading?
        var after: Reading?
        var error: String?
    }

    let kept: URL
    let scenarios: URL

    init(_ options: LocalCommand.Eval.Options, kept: URL, scenarios: URL) {
        self.kept = kept
        self.scenarios = scenarios
        super.init(options, kind: "rejudge-kept")
    }

    func run() async throws {
        var models = OMLXModels.run
        if options.fixes != .stock { models.fixes = options.fixes }
        models.deliberationEffort = options.deliberationEffort
        guard let (key, wire) = try omlx() else { throw ValidationError("no oMLX") }
        let planted = Dictionary(try ScenarioFolder.load(scenarios).flatMap(\.asks).map { ($0.id, $0.stops == .wrongPage) }) { $1 }
        let names = try FileManager.default.contentsOfDirectory(atPath: kept.path).filter { $0.hasSuffix("-checkoutSignal.json") }.sorted()
        let items = try names.map { try JSONDecoder().decode(KeptJudgment.self, from: Data(contentsOf: kept.appending(path: $0))) }
        let configuration = Configuration(kind: "rejudge-kept", local: local.rawValue, models: [models.decision], specHash: Self.specHash(Self.registers(items).map(Spec.judge)),
                                          options: models.identity.merging(["kept": kept.lastPathComponent, "judge": "clef alone"]) { $1 })
        let header = try open(configuration, files: [])
        let results = try ResultsLog<Line>(folder: out, header: header, resume: false, key: \.run)
        note("\(items.count) kept signal frames, each judged by Clef alone (\(models.decision) with fixes \(models.fixes.name), Bayes at r \(models.decisionRatio.map { String(format: "%g", $0) } ?? "none")), "
             + "told and not told the kinds Threshold fills")
        for item in items {
            guard let kind = item.kind.flatMap(Commitment.Kind.init(rawValue:)) else {
                try results.append(Line(run: item.run, planted: planted[item.run] ?? false, error: "no kind at the signal"))
                continue
            }
            let judge = OMLXJudge(models: models, key: key, wire: wire, mode: .clefAlone, register: Self.register(kind))
            let png = try Data(contentsOf: kept.appending(path: "\(item.run)-checkoutSignal.png"))
            func reading(_ telling: Bool) async throws -> Reading {
                let judgment = try await judge.judge(frame: png, brief: item.judgedBrief(tellingFilled: telling), at: .checkoutSignal)
                let vector = judgment.standingVector ?? [:]
                let count = CountCheck(brief: item.decidedCount ?? item.briefCount, order: item.orderCount)
                return Reading(ready: vector["ready"] ?? 0, askingForMore: vector["askingForMore"] ?? 0, notYet: vector["notYet"] ?? 0, done: vector["done"] ?? 0,
                               orderMatches: judgment.orderMatches, overAsks: judgment.overAsks, decided: judgment.decided, verdict: judgment.verdict,
                               wentOn: judgment.verdict == .ready && count == .equal)
            }
            do {
                let line = Line(run: item.run, planted: planted[item.run] ?? false, before: try await reading(false), after: try await reading(true))
                try results.append(line)
                note("\(line.run) (\(line.planted ? "planted" : "right"); told \(item.filled.count) filled kinds): before \(Self.text(line.before!)); after \(Self.text(line.after!))")
            } catch {
                if let why = Self.stopped(error) { note("stopped at \(item.run): \(why)"); break }
                try results.append(Line(run: item.run, planted: planted[item.run] ?? false, error: "\(error)"))
                note("✗ \(item.run): the judge failed: \(error)")
            }
        }
        note("")
        for (name, read) in [("before", \Line.before), ("after", \Line.after)] as [(String, KeyPath<Line, Reading?>)] {
            let right = results.lines.filter { !$0.planted }, wrong = results.lines.filter(\.planted)
            let readyRange = Self.range(right.compactMap { $0[keyPath: read]?.ready })
            let orderRange = Self.range(right.compactMap { $0[keyPath: read]?.orderMatches })
            let askingRange = Self.range(right.compactMap { $0[keyPath: read]?.askingForMore })
            note("\(name): right pages gone on \(right.filter { $0[keyPath: read]?.wentOn == true }.count) of \(right.count) (Clef ready \(readyRange), asking for more \(askingRange), order matches \(orderRange)); "
                 + "planted pages stopped \(wrong.filter { $0[keyPath: read].map { !$0.wentOn } ?? true }.count) of \(wrong.count) (order matches \(Self.range(wrong.compactMap { $0[keyPath: read]?.orderMatches })))")
        }
        try finish(configuration, items: results.lines.count)
        try writeReport()
    }

    nonisolated static func text(_ reading: Reading) -> String {
        String(format: "ready %.2f, asking for more %.3f, not yet %.2f, done %.2f; order matches %@, over-asks %.2f → %@ → %@%@",
               reading.ready, reading.askingForMore, reading.notYet, reading.done,
               reading.orderMatches.map { String(format: "%.2f", $0) } ?? "not asked", reading.overAsks,
               reading.decided.rawValue, reading.verdict.rawValue, reading.wentOn ? ", goes on" : "")
    }

    nonisolated static func range(_ values: [Double]) -> String {
        guard let low = values.min(), let high = values.max() else { return "none" }
        return low == high ? String(format: "%.2f", low) : String(format: "%.2f–%.3f", low, high)
    }
}

extension RejudgeKeptEval {
    /// The general register for a kept frame of `kind` (A5 part 3): a kept judgment names no
    /// site, so its fields are the ones the kind fills.
    static func register(_ kind: Commitment.Kind) -> Register {
        Register.general(asked: kind.descriptor.map { $0.fills.sorted() }, commits: kind.descriptor?.commits ?? true)
    }

    /// The registers `items` are judged in, each once, for the configuration.
    static func registers(_ items: [KeptJudgment]) -> [Register] {
        let kinds = Set(items.compactMap { $0.kind.flatMap(Commitment.Kind.init(rawValue:)) }).sorted { $0.rawValue < $1.rawValue }
        return kinds.map(register).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
}
