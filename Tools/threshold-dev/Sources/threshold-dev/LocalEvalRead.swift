import ArgumentParser
import Bench
import Foundation
import Local
import Orchestrator

extension LocalCommand.Eval {
    /// A probe's texts, each read once by a local model in the probe's own words (milestone 9; the planner, 2026-12-24).
    struct Read: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "read",
            abstract: "Ask a local model about each text of a file, in the words of another, once each.",
            discussion: """
                --texts is a file of JSON lines, {id, text}; --words a JSON file of the instructions with the answer's fields \
                (Inkling, at --thinking) or one question with what yes and no mean (Clef). The results hold each id, the \
                answer, what the model thought before it, and its seconds. Without --words the texts are pages, each read \
                as a run with the switch understand reads its last one: its words, its effort and its time limit. With --key, \
                a file of JSON lines, {id, answer, kind}, what each page should read as, the report counts the \
                answers by the key and names no page; answers.jsonl beside it holds each page's. With --pages, the texts are \
                {id, page, holds}, each page as the run's question of it and whether code's rule held: each is read whole as \
                a run reads it, twice, with --mends the switches of the reader's that are on. Never the sealed split.
                """
        )
        @OptionGroup var options: LocalCommand.Eval.Options
        @Option(help: "The texts, a file of JSON lines.")
        var texts: String
        @Option(help: "The words, a JSON file. The run's own when it's left out.")
        var words: String?
        @Option(help: "What each page should read as, a file of JSON lines. Only counts are said.")
        var key: String?
        @Option(help: "Inkling's thinking effort: minimal, low or medium.")
        var thinking: String?
        @Flag(help: "The texts are whole pages, each read as a run reads its last one.")
        var pages = false
        @Option(help: "With --pages: settled-apart, objection-alone, long-reading, or some of them, comma-separated.")
        var mends: String?
        @Flag(help: "With --pages: write each page's text as the reader would have it, and ask no model.")
        var textsAlone = false

        func validate() throws {
            if options.sealed || options.split != .dev { throw ValidationError("read is a development pass") }
            if options.local != .omlx { throw ValidationError("read reads with a local model: --local omlx") }
            if let thinking, DeliberationEffort(rawValue: thinking) == nil { throw ValidationError("--thinking is minimal, low or medium") }
            if key != nil, words != nil { throw ValidationError("--key counts what the run's own reading says: without --words") }
            if pages, words != nil { throw ValidationError("--pages reads in the run's own words: without --words") }
            if mends != nil || textsAlone, !pages { throw ValidationError("--mends and --texts-alone go with --pages") }
            _ = try Self.mends(mends)
            if words == nil, thinking != nil { throw ValidationError("without --words the pages are read at the run's own effort") }
        }

        static func mends(_ said: String?) throws -> Set<BriefFix> {
            try Set((said ?? "").split(separator: ",").map { name in
                guard let fix = BriefFix(rawValue: String(name)), [.settledApart, .objectionAlone, .longReading].contains(fix) else { throw ValidationError("--mends: \(name) isn't one of the reader's") }
                return fix
            })
        }

        func run() async throws {
            if pages {
                let options = options, texts = URL(filePath: texts), key = key.map { URL(filePath: $0) }, mends = try Self.mends(mends), textsAlone = textsAlone
                return try await Interrupt.cancelling(tag: "eval") { try await WholePagesEval(options, texts: texts, key: key, mends: mends, textsAlone: textsAlone).run() }
            }
            let options = options, texts = URL(filePath: texts), words = words.map { URL(filePath: $0) }, key = key.map { URL(filePath: $0) }, effort = words == nil ? PageSpec.effort : thinking.flatMap(DeliberationEffort.init)
            try await Interrupt.cancelling(tag: "eval") { try await ReadEval(options, texts: texts, words: words, key: key, effort: effort).run() }
        }
    }
}

final class ReadEval: EvalReport {
    struct Text: Decodable { var id: String; var text: String }
    struct Line: Codable, Sendable { var id: String; var answer: String?; var thinking: String?; var seconds: Double = 0; var error: String? }
    let texts: URL, words: URL?, key: URL?, effort: DeliberationEffort?

    init(_ options: LocalCommand.Eval.Options, texts: URL, words: URL?, key: URL?, effort: DeliberationEffort?) {
        (self.texts, self.words, self.key, self.effort) = (texts, words, key, effort)
        super.init(options, kind: "read-\(EvalSets.current.rawValue)")
        self.sets = .current
    }

    func run() async throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try Data(contentsOf: texts), said = try words.map { try Data(contentsOf: $0) } ?? encoder.encode(PageSpec.words)
        let all = try data.split(separator: UInt8(ascii: "\n")).map { try JSONDecoder().decode(Text.self, from: Data($0)) }
        // Read before any page is, so a key that doesn't fit stops here.
        let truth = try key.map { try PageReadings.Key.read(Data(contentsOf: $0), for: all.map(\.id)) }
        guard let (key, wire) = try omlx() else { throw ValidationError("read needs --local omlx") }
        let reader = TextReader(models: omlxModels, key: key, wire: wire, words: try JSONDecoder().decode(TextReader.Words.self, from: said), effort: effort)
        let hash = Self.specHash([String(decoding: data, as: UTF8.self), String(decoding: said, as: UTF8.self)])
        let configuration = Configuration(kind: "read", local: local.rawValue, models: [reader.name], specHash: hash,
                                          options: ["texts": "\(texts.lastPathComponent), \(all.count)", "words": words?.lastPathComponent ?? "the run's", "thinking": effort?.rawValue ?? "none"])
        let results = try ResultsLog<Line>(folder: out, header: try open(configuration, files: ["households"]), resume: resuming, key: \.id)
        for text in all where !results.done.contains(text.id) {
            var line = Line(id: text.id)
            let started = ContinuousClock.now
            do {
                let reading = try await reader.read(text.text)
                line.thinking = reading.thinking
                line.answer = try reading.answer.get()
            } catch {
                if let why = Self.stopped(error) { throw ValidationError("stopped at \(text.id): \(why)") }
                line.error = "\(type(of: error))"
            }
            line.seconds = Self.seconds(started.duration(to: .now))
            try results.append(line)
        }
        note("\(reader.name), thinking \(effort?.rawValue ?? "none"): \(results.lines.count) read, \(results.lines.count { $0.error != nil }) without an answer; a reading: \(Self.spread(results.lines.map(\.seconds)))")
        if let truth {
            let answers = results.lines.map { line in
                PageReadings.Answer(id: line.id, answer: line.seconds > PageSpec.limit / .seconds(1) ? nil : line.answer.flatMap(PageReading.answer), seconds: line.seconds)
            }
            for said in PageReadings.counts(answers, by: truth) { note(said) }
            try answers.map { String(decoding: try encoder.encode($0), as: UTF8.self) + "\n" }.joined().write(to: out.appending(path: "answers.jsonl"), atomically: true, encoding: .utf8)
        }
        try writeReport()
        try finish(configuration, items: results.lines.count)
    }
}
