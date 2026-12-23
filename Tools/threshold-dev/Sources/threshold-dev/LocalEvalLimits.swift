import ArgumentParser
import Bench
import Fields
import Foundation
import Local
import Orchestrator

extension LocalCommand.Eval {
    /// Whether a lone limit is read as its field's (milestone 9, B3; the planner, 2026-12-23).
    struct Limits: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "limits",
            abstract: "Read each prepared limit against a number field's label, as a run does before it fills the limit's own number.",
            discussion: """
                --requests is a JSON array: each an id, the ask, the field's label, the one decided limit, and whether the \
                field is the limit's (itsField). Each is read twice (Clef with --local omlx): by the chooser, in the words a \
                run sends for a free field, and by the pairer, the limit's number standing in the field. The results hold \
                scores alone, never an ask's or a label's words. No page, no agent and no Claude; never the sealed split.
                """
        )
        @OptionGroup var options: LocalCommand.Eval.Options
        @Option(help: "The prepared limits, a JSON file.")
        var requests: String

        func validate() throws {
            if options.sealed || options.split != .dev { throw ValidationError("limits is a development pass") }
            if options.local == .claude { throw ValidationError("limits reads with the local model: --local omlx, or scripted for the stand-in") }
            try options.judgmentsOnly()
        }

        func run() async throws {
            let options = options, requests = URL(filePath: requests)
            try await Interrupt.cancelling(tag: "eval") { try await LimitsEval(options, requests: requests).run() }
        }
    }
}

final class LimitsEval: EvalReport {
    struct Request: Codable, Sendable {
        var id: String
        var ask: String
        var field: String
        var decided: DecidedFact
        var itsField: Bool
    }

    struct Line: Codable, Sendable {
        var id: String
        var itsField: Bool
        /// The chooser's score for the limit's label and for none, and whether it picked it.
        var chooser: OptionChoice?
        var chosen: Bool?
        /// The pairer's score for the field, and whether it's above the rule's line.
        var pairer: Double?
        var paired: Bool?
        var seconds = 0.0
        var error: String?
    }

    let requests: URL

    init(_ options: LocalCommand.Eval.Options, requests: URL) {
        self.requests = requests
        super.init(options, kind: "limits-\(EvalSets.current.rawValue)")
        self.sets = .current
    }

    func run() async throws {
        let data = try Data(contentsOf: requests)
        let all = try JSONDecoder().decode([Request].self, from: data)
        guard Set(all.map(\.id)).count == all.count else { throw ValidationError("two requests share an id") }
        let chooser: any OptionChooser, pairer: any Pairer
        var models: [String] = []
        if let (key, wire) = try omlx() {
            chooser = OMLXOptionChooser(models: omlxModels, key: key, wire: wire)
            pairer = OMLXPairer(models: omlxModels, key: key, wire: wire)
            models = [omlxModels.decision]
        } else {
            (chooser, pairer) = (ScriptedOptionChooser(), ScriptedPairer())
        }
        let configuration = Configuration(kind: "limits", local: local.rawValue, models: models,
                                          specHash: Self.specHash([OptionSpec.instructions, OptionSpec.question, OptionSpec.none, String(decoding: data, as: UTF8.self)]),
                                          options: ["requests": "\(requests.lastPathComponent), \(all.count)", "chooser": chooser.name, "pairer": pairer.name,
                                                    "least": "\(OptionChoice.least)", "pairLine": "\(RuleCheck.pairLine)"])
        let header = try open(configuration, files: ["households"])
        let results = try ResultsLog<Line>(folder: out, header: header, resume: resuming, key: \.id)
        note("limits: \(all.count)" + (results.lines.isEmpty ? "" : ", \(results.lines.count) already done"))
        for request in all where !results.done.contains(request.id) {
            var line = Line(id: request.id, itsField: request.itsField)
            let started = ContinuousClock.now
            do {
                let choice = try await chooser.choose(ask: request.ask, question: request.field, options: [request.decided.label])
                (line.chooser, line.chosen) = (choice, choice.picked == 0)
                if case .held(let value)? = request.decided.values.first {
                    let score = try await pairer.pair([request.decided], held: [Fact(request.field, value, origin: .entered)]).first?.first ?? 0
                    (line.pairer, line.paired) = (score, score > RuleCheck.pairLine)
                }
            } catch {
                if let why = Self.stopped(error) { throw ValidationError("stopped at \(request.id): \(why)") }
                line.error = "\(type(of: error))"
            }
            line.seconds = Self.seconds(started.duration(to: .now))
            try results.append(line)
            note("\(line.id): " + (line.error.map { "error, \($0)" } ?? "chooser \(line.chosen == true ? "yes" : "no"), pairer \(line.paired == true ? "yes" : "no")"))
        }
        let done = results.lines
        func counted(_ name: String, _ said: (Line) -> Bool?) -> String {
            let its = done.filter(\.itsField), others = done.filter { !$0.itsField }
            return "\(name): \(its.filter { said($0) == true }.count) of \(its.count) limits matched to their field; "
                + "\(others.filter { said($0) == true }.count) of \(others.count) about something else matched too"
        }
        report += Self.describe(header) + ["", counted("the chooser", \.chosen), counted("the pairer", \.paired), "errors: \(done.filter { $0.error != nil }.count)"]
        try writeReport()
        try finish(configuration, items: done.count)
    }
}
