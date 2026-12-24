import ArgumentParser
import Bench
import Fields
import Foundation
import Local
import Orchestrator

extension LocalCommand.Eval {
    /// Whether a period is wanted whole (milestone 9, D).
    struct Periods: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "periods",
            abstract: "Read, for every labelled period, whether the person wants the whole of it or some time in it.",
            discussion: """
                Every period of Eval/dev/whole-or-any.json, its labels fixed before any score, or with --cases a file in the \
                same form: one request each, the one a run makes for a period written as within, Clef with --local omlx. \
                --words reads another wording from a JSON file {instructions, question, whole, not: [...]}: development only, \
                to compare them. The results hold ids, labels and scores. The stand-in wants none whole: the control. \
                Never the sealed split.
                """
        )
        @OptionGroup var options: LocalCommand.Eval.Options
        @Option(help: "The labelled periods, a JSON file. Default: the development ones.")
        var cases: String?
        @Option(help: "Another wording of the question, a JSON file: development only.")
        var words: String?

        func validate() throws {
            if options.sealed || options.split != .dev { throw ValidationError("periods is a development pass") }
            if options.local == .claude { throw ValidationError("periods reads with the local model: --local omlx, or scripted for the control") }
            if options.sample != nil { throw ValidationError("periods reads its whole set: leave out --sample") }
            if words != nil, cases != nil { throw ValidationError("another wording is for the development periods, never a file of cases") }
            try options.fixesCarried()
            try options.judgmentsOnly()
        }

        func run() async throws {
            let options = options, cases = cases.map { URL(filePath: $0) } ?? URL(filePath: options.set).appending(path: "dev/whole-or-any.json"), words = words.map { URL(filePath: $0) }
            try await Interrupt.cancelling(tag: "eval") { try await PeriodsEval(options, cases: cases, words: words).run() }
        }
    }
}

final class PeriodsEval: EvalReport {
    let cases: URL, words: URL?

    init(_ options: LocalCommand.Eval.Options, cases: URL, words: URL?) {
        (self.cases, self.words) = (cases, words)
        super.init(options, kind: "periods-\(EvalSets.current.rawValue)")
        self.sets = .current
    }

    func run() async throws {
        let data = try Data(contentsOf: cases), calendar = Grounding.calendar(in: .current), (today, all) = try PeriodCase.set(data, calendar: calendar)
        let words = try words.map { try JSONDecoder().decode(PeriodWords.self, from: Data(contentsOf: $0)) } ?? .ours
        let connection = try omlx(), models = omlxModels
        let reader: any PeriodReader = if let (key, wire) = connection { OMLXPeriodReader(models: models, key: key, wire: wire, words: words) } else { ScriptedPeriodReader() }
        let set = String(decoding: data, as: UTF8.self)
        let configuration = Configuration(kind: "periods", local: local.rawValue, models: connection == nil ? [] : [models.decision], specHash: Self.specHash(words.all + [set]),
                                          options: ["periods": "\(cases.lastPathComponent), \(all.count), \(Self.specHash([set]).prefix(12))",
                                                    "words": Self.specHash(words.all).prefix(12) + (words == .ours ? "" : ", another wording"), "reader": reader.name, "zone": TimeZone.current.identifier])
        let header = try open(configuration, files: ["households"])
        let results = try ResultsLog<PeriodLine>(folder: out, header: header, resume: resuming, key: \.id)
        for one in all where !results.done.contains(one.id) {
            guard let kept = one.kept(today: today, calendar: calendar).first,
                  let period = Typed.decided([kept], entries: one.notes.map { _ in UUID() }, zone: calendar.timeZone).decided.first else { continue }
            var line = PeriodLine(one)
            let started = ContinuousClock.now
            do {
                line.score = try await reader.whole(period, ask: one.ask, note: kept.note.map { one.notes[$0] }, today: today, calendar: calendar)
            } catch {
                if let why = Self.stopped(error) { throw ValidationError("stopped at \(one.id): \(why)") }
                line.error = "\(type(of: error))"
            }
            line.seconds = Self.seconds(started.duration(to: .now))
            try results.append(line)
        }
        Self.describe(header).forEach(note)
        note("words \(Self.specHash(words.all).prefix(12)); a reading: \(Self.spread(results.lines.map(\.seconds)))")
        note("")
        PeriodReport.lines(results.lines, line: PeriodWords.line).forEach(note)
        try writeReport()
        try finish(configuration, items: results.lines.count)
    }
}
