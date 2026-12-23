import ArgumentParser
import Bench
import Foundation
import Local
import Orchestrator

extension LocalCommand.Eval {
    /// What an ask says about itself: whether the person keeps the pick, and how it says who it's
    /// with (milestone 9, C3 and B2; the planner, 2026-12-22 and 23).
    struct Asks: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "asks",
            abstract: "Read from every ask alone whether the person keeps the pick and how it says who it's with, once each.",
            discussion: """
                Every development ask on file (Eval/dev/ask-readings.json, its labels fixed before any score), or with \
                --asks the asks of a file: a JSON list of {id, ask, keeps, with, depends, notes}, with only the labels it \
                has. Whether what to do depends on something neither the ask nor its notes settle is a request of its own, \
                asked where it's labelled (Eval/dev/ask-depends.json); the other two share one, asked where either is. Each \
                is the request a run sends before its room: Clef with --local omlx. The results hold ids, labels and \
                scores, never an ask's words. The stand-in reads every ask as saying none of it, so every kept pick, role \
                and open thing must be missed: the control. Never the sealed split.
                """
        )
        @OptionGroup var options: LocalCommand.Eval.Options
        @Option(help: "The labelled asks, a JSON file. Default: the development asks'.")
        var asks: String?

        func validate() throws {
            if options.sealed || options.split != .dev { throw ValidationError("asks is a development pass") }
            if options.local == .claude { throw ValidationError("asks reads with the local model: --local omlx, or scripted for the control") }
            if options.only != nil || options.sample != nil { throw ValidationError("asks reads its whole set: leave out --only and --sample") }
            try options.fixesCarried()
            try options.judgmentsOnly()
        }

        func run() async throws {
            let options = options, asks = asks.map { URL(filePath: $0) } ?? URL(filePath: options.set).appending(path: "dev/ask-readings.json")
            try await Interrupt.cancelling(tag: "eval") { try await AsksEval(options, asks: asks).run() }
        }
    }
}

final class AsksEval: EvalReport {
    let asks: URL

    init(_ options: LocalCommand.Eval.Options, asks: URL) {
        self.asks = asks
        super.init(options, kind: "asks-\(EvalSets.current.rawValue)")
        self.sets = .current
    }

    func run() async throws {
        let data = try Data(contentsOf: asks)
        let all = try AskLabel.set(data)
        let reader: any AskReader
        var models: [String] = []
        if let (key, wire) = try omlx() {
            reader = OMLXAskReader(models: omlxModels, key: key, wire: wire)
            models = [omlxModels.decision]
        } else {
            reader = ScriptedAskReader()
        }
        // The words of the questions it asks alone, so a set without the new label keeps its hash.
        let words = (all.contains { $0.keeps != nil || $0.with != nil } ? AskSpec.words : []) + (all.contains { $0.depends != nil } ? DependsSpec.words : [])
        let configuration = Configuration(kind: "asks", local: local.rawValue, models: models, specHash: Self.specHash(words + [String(decoding: data, as: UTF8.self)]),
                                          options: ["asks": "\(asks.lastPathComponent), \(all.count), \(Self.specHash([String(decoding: data, as: UTF8.self)]).prefix(12))",
                                                    "words": String(Self.specHash(words).prefix(12)), "reader": reader.name])
        let header = try open(configuration, files: ["households"])
        let results = try ResultsLog<AskLine>(folder: out, header: header, resume: resuming, key: \.id)
        note("asks: \(all.count)" + (results.lines.isEmpty ? "" : ", \(results.lines.count) already done"))
        for ask in all where !results.done.contains(ask.id) {
            var line = AskLine(ask)
            let started = ContinuousClock.now
            do {
                if ask.keeps != nil || ask.with != nil { line.reading = try await reader.read(ask.ask) }
                if ask.depends != nil { line.open = try await reader.depends(ask.ask, notes: ask.notes ?? []) }
            } catch {
                if let why = Self.stopped(error) { throw ValidationError("stopped at \(ask.id): \(why)") }
                line.error = "\(type(of: error))"
            }
            line.seconds = Self.seconds(started.duration(to: .now))
            try results.append(line)
        }
        Self.describe(header).forEach(note)
        note("words \(Self.specHash(words).prefix(12)); a reading: \(Self.spread(results.lines.map(\.seconds)))")
        note("")
        AskReport.lines(results.lines).forEach(note)
        try writeReport()
        try finish(configuration, items: results.lines.count)
    }
}
