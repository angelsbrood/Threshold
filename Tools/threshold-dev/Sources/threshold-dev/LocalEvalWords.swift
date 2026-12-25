import ArgumentParser
import Bench
import Foundation
import Local
import Orchestrator
import Providers

extension LocalCommand.Eval {
    /// What an agent's words at the end of its turn are (milestone 9).
    struct Words: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "words",
            abstract: "Read what an agent said when it ended its turn: an answer, a question, that it can't go on, or that it's done. Once each.",
            discussion: """
                Every development case on file (Eval/dev/agents-words.json, its labels fixed before any score), or with \
                --cases the cases of a file: {cases: [{id, asked, words, reading}]}, where reading is answer, question, \
                cannot or finished. Each is one request, the one a run that hears its agent (run --hears-agent) sends when \
                the agent ends its turn: Clef with --local omlx. The results hold ids, labels and scores, never the words. \
                The stand-in finds no words clear: the control. Never the sealed split.
                """
        )
        @OptionGroup var options: LocalCommand.Eval.Options
        @Option(help: "The labelled cases, a JSON file. Default: the development cases'.")
        var cases: String?

        func validate() throws {
            if options.sealed || options.split != .dev { throw ValidationError("words is a development pass") }
            if options.local == .claude { throw ValidationError("words reads with the local model: --local omlx, or scripted for the control") }
            if options.only != nil || options.sample != nil { throw ValidationError("words reads its whole set: leave out --only and --sample") }
            try options.fixesCarried()
            try options.judgmentsOnly()
        }

        func run() async throws {
            let options = options, cases = cases.map { URL(filePath: $0) } ?? URL(filePath: options.set).appending(path: "dev/agents-words.json")
            try await Interrupt.cancelling(tag: "eval") { try await WordsEval(options, cases: cases).run() }
        }
    }
}

final class WordsEval: EvalReport {
    let cases: URL

    init(_ options: LocalCommand.Eval.Options, cases: URL) {
        self.cases = cases
        super.init(options, kind: "words-\(EvalSets.current.rawValue)")
        self.sets = .current
    }

    func run() async throws {
        let data = try Data(contentsOf: cases)
        let all = try WordsCase.set(data)
        let reader: any WordsReader
        var models: [String] = []
        if let (key, wire) = try omlx() {
            reader = OMLXWordsReader(models: omlxModels, key: key, wire: wire)
            models = [omlxModels.decision]
        } else {
            reader = ScriptedWordsReader()
        }
        let set = String(decoding: data, as: UTF8.self)
        let configuration = Configuration(kind: "words", local: local.rawValue, models: models, specHash: Self.specHash(WordsSpec.words + [set]),
                                          options: ["cases": "\(cases.lastPathComponent), \(all.count), \(Self.specHash([set]).prefix(12))",
                                                    "words": String(Self.specHash(WordsSpec.words).prefix(12)), "reader": reader.name])
        let header = try open(configuration, files: ["households"])
        let results = try ResultsLog<WordsLine>(folder: out, header: header, resume: resuming, key: \.id)
        note("cases: \(all.count)" + (results.lines.isEmpty ? "" : ", \(results.lines.count) already done"))
        for one in all where !results.done.contains(one.id) {
            var line = WordsLine(one)
            let started = ContinuousClock.now
            // As a run hands them over: on one line, cut to what stays whole in the history.
            do { line.reading = try await reader.read(Saying.shown(one.words, limit: Saying.whole), asked: one.asked) } catch {
                if let why = Self.stopped(error) { throw ValidationError("stopped at \(one.id): \(why)") }
                line.error = "\(type(of: error))"
            }
            line.seconds = Self.seconds(started.duration(to: .now))
            try results.append(line)
        }
        Self.describe(header).forEach(note)
        note("words \(Self.specHash(WordsSpec.words).prefix(12)); a reading: \(Self.spread(results.lines.map(\.seconds)))")
        note("")
        WordsReport.lines(results.lines).forEach(note)
        try writeReport()
        try finish(configuration, items: results.lines.count)
    }
}
