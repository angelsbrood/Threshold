import ArgumentParser
import Foundation
import FoundationModels
import Grants
import Local
import Orchestrator
import Stats

/// `grants needs`: the need detector's three candidates on the development set (milestone 6
/// grants, item 6). The simplest that reaches 95% is kept.
struct GrantNeeds: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "needs",
        abstract: "Measure the need detector's candidates: the rule, this Mac's on-device model, and Inkling at low effort.",
        discussion: """
            Whether a task hangs on a date or a free time the vault doesn't hold, and in which of the ask's \
            words (milestone 6 grants, item 6). Each candidate reads the development set's 60 labelled asks \
            (GrantNeedSet); an answer is right if it's the labelled need: the same kind, the same "about" \
            words, or the same minutes and days; or none, rightly. --held-out reads the 29 held-out asks instead. \
            --only names one candidate: rule, model or inkling. Inkling needs oMLX running, and its key in the login keychain. The report goes to \
            runs/<stamp>-grants-needs/.
            """
    )

    enum Candidate: String, ExpressibleByArgument, CaseIterable {
        case rule, model, inkling
    }

    @Option(help: "One candidate: rule, model or inkling.") var only: Candidate?
    @Flag(help: "The 29 held-out asks, written by a separate agent that never saw the rule, in place of the development set.")
    var heldOut = false

    @Generable
    enum NeedKind: String {
        case none, find, free
    }

    @Generable
    struct Guess {
        @Guide(description: "find: the request must happen before or in time for an event on the person's calendar, which it names but doesn't date. free: it must happen when the person is free or home. none: neither, including when the request gives its own date.")
        var need: NeedKind
        @Guide(description: "For find: the request's own words that name the event, copied exactly, such as \"the dinner with Wren\". Empty otherwise.")
        var about: String
        @Guide(description: "For free: how many minutes it needs; 60 if the request doesn't say.")
        var minutes: Int
        @Guide(description: "For free: how many days ahead to look: 7 for this week or the weekend, 14 for next week, 31 for this month; 7 if the request doesn't say. 31 for find.")
        var days: Int

        var detected: GrantNeed? {
            switch need {
            case .none: nil
            case .find: about.isEmpty ? nil : .find(about, days: days)
            case .free: .free(minutes: minutes, days: days)
            }
        }
    }

    static let instructions = """
        You read a task a person gave a shopping assistant, and say whether it depends on the \
        person's calendar: a date it must be done by, from an event the task names but doesn't \
        date, or a time the person is free. Copy the event's words exactly as the task writes them.
        """

    func run() async throws {
        let out = ThresholdPaths.runs.appending(path: "\(ThresholdPaths.stamp())-grants-needs\(heldOut ? "-held-out" : "")")
        let set = heldOut ? GrantNeedSet.heldOut : GrantNeedSet.development
        var report = ["set: \(heldOut ? "held out" : "development"), \(set.count) asks"]
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        for candidate in only.map({ [$0] }) ?? Candidate.allCases {
            let detect: (String) async throws -> GrantNeed?
            switch candidate {
            case .rule:
                detect = { GrantNeedRule.detect($0) }
            case .model:
                guard case .available = SystemLanguageModel.default.availability else {
                    report.append("model: this Mac's on-device model isn't available")
                    continue
                }
                detect = { ask in
                    let session = LanguageModelSession(model: .default, instructions: Self.instructions)
                    return try await session.respond(to: ask, generating: Guess.self, options: GenerationOptions(samplingMode: .greedy)).content.detected
                }
            case .inkling:
                let generator = OMLXGenerator(models: OMLXModels(), key: try LocalKey.login(),
                                              wire: try LocalWire(endpoint: OMLXModels().endpoint, log: out.appending(path: "local.jsonl")))
                detect = { ask in
                    try await generator.respond(instructions: Self.instructions, prompt: ask, generating: Guess.self, effort: .light).detected
                }
            }
            var right = 0
            var lines: [String] = []
            var times: [Double] = []
            for item in set {
                let start = ContinuousClock.now
                let detected: GrantNeed?
                var failure: String?
                do { detected = try await detect(item.ask) } catch { detected = nil; failure = "\(error)" }
                times.append((ContinuousClock.now - start) / .seconds(1))
                let ok = failure == nil && (item.need.map { $0.matches(detected) } ?? (detected == nil))
                if ok { right += 1 }
                let line = "\(ok ? "ok   " : "WRONG") \(candidate.rawValue): \"\(item.ask)\" → \(Self.words(detected))\(ok ? "" : " (labelled \(Self.words(item.need)))")\(failure.map { " [\($0)]" } ?? "")"
                lines.append(line)
                print("[needs] \(line)")
            }
            let n = set.count
            let median = times.sorted()[times.count / 2]
            let summary = "\(candidate.rawValue): \(right) of \(n) right, \(Stats.percent(Double(right) / Double(n))), exact 95% lower bound \(Stats.percent(Stats.lowerBound(right, n))); median \(String(format: "%.2f", median)) s an ask"
            print("[needs] \(summary)")
            report.append(summary)
            try (lines.joined(separator: "\n") + "\n").write(to: out.appending(path: "\(candidate.rawValue).txt"), atomically: true, encoding: .utf8)
        }
        report.append(heldOut ? "The rule wasn't changed for these asks: its number is how it does on asks it wasn't written with."
                      : "The rule was written with the set, so its number is a ceiling: it's the simplest, and the other two say how far a model gets on the same asks.")
        try (report.joined(separator: "\n") + "\n").write(to: out.appending(path: "report.txt"), atomically: true, encoding: .utf8)
        for line in report { print("[needs] \(line)") }
    }

    static func words(_ need: GrantNeed?) -> String {
        guard let need else { return "none" }
        switch need.kind {
        case .find: return "find \"\(need.about ?? "")\""
        case .free: return "free \(need.minutes ?? 0) min in \(need.days) days"
        }
    }
}
