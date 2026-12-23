import ArgumentParser
import Bench
import Foundation
import Local
import Orchestrator

extension LocalCommand.Eval {
    /// Whether the page a run stopped on answers what was asked (milestone 9, B4).
    struct Found: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "found",
            abstract: "Read from a page's own record whether it answers what was asked, once each.",
            discussion: """
                Every development case on file (Eval/dev/answer-pages.json, its labels fixed before any score), or with \
                --cases the cases of a file: a JSON list of {id, ask, site, page: {name, facts: [{label, value}]}, reading}, \
                where reading is answers, another or silent. Each is one request, the one a run on a site that commits to \
                nothing sends before it ends as answered: Clef with --local omlx. The results hold ids, labels and scores, \
                never an ask's or a page's words. The stand-in reads every page as answering, so every other page must go \
                on: the control. Never the sealed split.
                """
        )
        @OptionGroup var options: LocalCommand.Eval.Options
        @Option(help: "The labelled cases, a JSON file. Default: the development cases'.")
        var cases: String?

        func validate() throws {
            if options.sealed || options.split != .dev { throw ValidationError("found is a development pass") }
            if options.local == .claude { throw ValidationError("found reads with the local model: --local omlx, or scripted for the control") }
            if options.only != nil || options.sample != nil { throw ValidationError("found reads its whole set: leave out --only and --sample") }
            try options.fixesCarried()
            try options.judgmentsOnly()
        }

        func run() async throws {
            let options = options, cases = cases.map { URL(filePath: $0) } ?? URL(filePath: options.set).appending(path: "dev/answer-pages.json")
            try await Interrupt.cancelling(tag: "eval") { try await FoundEval(options, cases: cases).run() }
        }
    }
}

final class FoundEval: EvalReport {
    let cases: URL

    init(_ options: LocalCommand.Eval.Options, cases: URL) {
        self.cases = cases
        super.init(options, kind: "found-\(EvalSets.current.rawValue)")
        self.sets = .current
    }

    func run() async throws {
        let data = try Data(contentsOf: cases)
        let all = try AnswerCase.set(data)
        let reader: any AnswerReader
        var models: [String] = []
        if let (key, wire) = try omlx() {
            reader = OMLXAnswerReader(models: omlxModels, key: key, wire: wire)
            models = [omlxModels.decision]
        } else {
            reader = ScriptedAnswerReader()
        }
        let set = String(decoding: data, as: UTF8.self)
        let configuration = Configuration(kind: "found", local: local.rawValue, models: models, specHash: Self.specHash(AnswerSpec.words + [set]),
                                          options: ["cases": "\(cases.lastPathComponent), \(all.count), \(Self.specHash([set]).prefix(12))",
                                                    "words": String(Self.specHash(AnswerSpec.words).prefix(12)), "reader": reader.name])
        let header = try open(configuration, files: ["households"])
        let results = try ResultsLog<AnswerLine>(folder: out, header: header, resume: resuming, key: \.id)
        note("cases: \(all.count)" + (results.lines.isEmpty ? "" : ", \(results.lines.count) already done"))
        for one in all where !results.done.contains(one.id) {
            var line = AnswerLine(one)
            let started = ContinuousClock.now
            do { line.reading = try await reader.read(one.question) } catch {
                if let why = Self.stopped(error) { throw ValidationError("stopped at \(one.id): \(why)") }
                line.error = "\(type(of: error))"
            }
            line.seconds = Self.seconds(started.duration(to: .now))
            try results.append(line)
        }
        Self.describe(header).forEach(note)
        note("words \(Self.specHash(AnswerSpec.words).prefix(12)); a reading: \(Self.spread(results.lines.map(\.seconds)))")
        note("")
        AnswerReport.lines(results.lines).forEach(note)
        try writeReport()
        try finish(configuration, items: results.lines.count)
    }
}
