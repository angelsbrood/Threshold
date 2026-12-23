import ArgumentParser
import Bench
import Foundation
import Local
import Orchestrator

extension LocalCommand.Eval {
    /// The reader of a site's choice on prepared requests (milestone 9, C; the planner, 2026-12-22).
    struct Choices: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "choices",
            abstract: "Read each prepared choice once with the sourced reader, as a run's brief step does, and record what it picks.",
            discussion: """
                --requests is a JSON array: each an id, the ask, the choice's label, its options, and the notes and the \
                site's facts it's read with. Each is one request to the reader (Clef with --local omlx), in the words a run \
                sends. The results hold places and scores alone, never an option's or a note's words: whoever prepared the \
                requests scores them. No page, no agent and no Claude; never the sealed split.
                """
        )
        @OptionGroup var options: LocalCommand.Eval.Options
        @Option(help: "The prepared requests, a JSON file.")
        var requests: String

        func validate() throws {
            if options.sealed || options.split != .dev { throw ValidationError("choices is a development pass") }
            if options.local == .claude { throw ValidationError("choices reads with the local model: --local omlx, or scripted for the stand-in") }
            try options.judgmentsOnly()
        }

        func run() async throws {
            let options = options, requests = URL(filePath: requests)
            try await Interrupt.cancelling(tag: "eval") { try await ChoicesEval(options, requests: requests).run() }
        }
    }
}

final class ChoicesEval: EvalReport {
    struct Request: Codable, Sendable {
        var id: String
        var ask: String
        var question: String
        var options: [String]
        var notes: [String]
        var facts: [String]
    }

    struct Line: Codable, Sendable {
        var id: String
        var options: Int
        var notes: Int
        var facts: Int
        /// The option picked by its place, nil for none, and the source it names by its place among
        /// the ask, the notes and the facts.
        var picked: Int?
        var source: Int?
        var read: SourcedChoice?
        var seconds = 0.0
        var error: String?
    }

    let requests: URL

    init(_ options: LocalCommand.Eval.Options, requests: URL) {
        self.requests = requests
        super.init(options, kind: "choices-\(EvalSets.current.rawValue)")
        self.sets = .current
    }

    func run() async throws {
        let data = try Data(contentsOf: requests)
        let all = try JSONDecoder().decode([Request].self, from: data)
        guard Set(all.map(\.id)).count == all.count else { throw ValidationError("two requests share an id") }
        let chooser: any OptionChooser
        var models: [String] = []
        if let (key, wire) = try omlx() {
            chooser = OMLXOptionChooser(models: omlxModels, key: key, wire: wire)
            models = [omlxModels.decision]
        } else {
            chooser = ScriptedOptionChooser()
        }
        let words = [OptionSpec.sourced, OptionSpec.sourcedQuestion, OptionSpec.sourcedNone, OptionSpec.source, OptionSpec.fromAsk, OptionSpec.unsourced]
        let configuration = Configuration(kind: "choices", local: local.rawValue, models: models,
                                          specHash: Self.specHash(words + [String(decoding: data, as: UTF8.self)]),
                                          options: ["requests": "\(requests.lastPathComponent), \(all.count)", "chooser": chooser.name, "least": "\(OptionChoice.least)"])
        let header = try open(configuration, files: ["households"])
        let results = try ResultsLog<Line>(folder: out, header: header, resume: resuming, key: \.id)
        note("choices: \(all.count) requests" + (results.lines.isEmpty ? "" : ", \(results.lines.count) already done"))
        for request in all where !results.done.contains(request.id) {
            var line = Line(id: request.id, options: request.options.count, notes: request.notes.count, facts: request.facts.count)
            let started = ContinuousClock.now
            do {
                let read = try await chooser.choose(OptionRequest(ask: request.ask, question: request.question, options: request.options,
                                                                  notes: request.notes, facts: request.facts))
                (line.read, line.picked, line.source) = (read, read.picked, read.source)
            } catch {
                if let why = Self.stopped(error) { throw ValidationError("stopped at \(request.id): \(why)") }
                line.error = "\(type(of: error))"
            }
            line.seconds = Self.seconds(started.duration(to: .now))
            try results.append(line)
            note("\(line.id): " + (line.error.map { "error, \($0)" } ?? line.picked.map { "option \($0 + 1) of \(line.options), source \(line.source.map(String.init) ?? "none")" } ?? "none"))
        }
        let done = results.lines
        report += Self.describe(header) + ["", "choices: \(done.count) read; \(done.filter { $0.picked != nil }.count) picked, "
            + "\(done.filter { $0.picked == nil && $0.error == nil }.count) none, \(done.filter { $0.error != nil }.count) errors"]
        try writeReport()
        try finish(configuration, items: done.count)
    }
}
