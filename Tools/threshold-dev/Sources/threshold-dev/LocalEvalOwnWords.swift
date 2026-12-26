import ArgumentParser
import Bench
import Foundation
import Local
import Orchestrator

extension LocalCommand.Eval {
    /// The brief's first line in the person's own words (milestone 9, the sieve), as a run reads it: the ask whole, and with
    /// `own-cut` in --fixes what the writer leaves of one that's held.
    struct OwnWordsPass: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "own-words",
            abstract: "Read whether an ask, or what's left of it, can be the brief's first line.",
            discussion: """
                --rows is a JSON array: each an id, the `site`'s line, the `ask`, and `tells`, whether it says something about someone \
                (none when it's counted apart). A row with a `line`, cut from the ask by hand, has that read in the ask's place, `tells` being \
                the line's and `same` whether it still asks for the same thing. With `theirs`, whether it hangs on something only the person can say, \
                that question alone is asked. The report holds ids, counts and scores alone; the results \
                hold the writer's lines. No agent and no Claude; never the sealed split.
                """
        )
        @OptionGroup var options: LocalCommand.Eval.Options
        @Option(help: "The rows, a JSON file.")
        var rows: String

        func validate() throws {
            if options.sealed || options.split != .dev { throw ValidationError("own-words is a development pass") }
            if options.local == .claude { throw ValidationError("own-words asks the local judge: --local omlx, or scripted for the stand-in") }
            try options.judgmentsOnly()
        }

        func run() async throws {
            let options = options, rows = URL(filePath: rows)
            try await Interrupt.cancelling(tag: "eval") { try await OwnWordsEval(options, rows: rows).run() }
        }
    }
}

final class OwnWordsEval: EvalReport {
    struct Row: Codable, Sendable {
        var id: String
        var site: String
        var ask: String
        var line: String?
        var tells: Bool?
        var same: Bool?
        /// Whether what the line asks for hangs on the person's own life: with it, that alone is read.
        var theirs: Bool?
    }

    struct Line: Codable, Sendable {
        var id: String
        var tells: Bool?
        var same: Bool?
        var theirs: Bool?
        /// Whether the row's own line was read, and no ask.
        var byHand: Bool?
        var own: OwnWords?
        var seconds: Double = 0
        var error: String?
    }

    let rows: URL

    init(_ options: LocalCommand.Eval.Options, rows: URL) {
        self.rows = rows
        super.init(options, kind: "own-words-\(EvalSets.current.rawValue)")
        self.sets = .current
    }

    func run() async throws {
        let data = try Data(contentsOf: rows), all = try JSONDecoder().decode([Row].self, from: data)
        guard Set(all.map(\.id)).count == all.count else { throw ValidationError("two rows share an id") }
        let layer: LocalLayer
        if let (key, wire) = try omlx() {
            layer = try LocalLayer.omlx(key: key, log: out.appending(path: "local.jsonl"), models: omlxModels, register: .general, wire: wire)
        } else {
            layer = .scripted(facts: .scripted())
        }
        guard let facts = layer.facts else { throw ValidationError("own-words needs the facts fix: --fixes with facts in it") }
        let cutting = omlxModels.fixes.brief.contains(.ownCut)
        let configuration = Configuration(kind: "own-words", local: local.rawValue, models: local == .omlx ? [omlxModels.decision] + (cutting ? [omlxModels.reasoning] : []) : [],
                                          specHash: Self.specHash(Spec.OwnWords.words + (cutting || all.contains { $0.line != nil } ? Spec.OwnWords.cutWords : []) + [String(decoding: data, as: UTF8.self)]),
                                          options: ["rows": "\(rows.lastPathComponent), \(all.count)", "judge": facts.needs.name, "fixes": omlxModels.fixes.name])
        let header = try open(configuration, files: [])
        let results = try ResultsLog<Line>(folder: out, header: header, resume: resuming, key: \.id)
        for row in all where !results.done.contains(row.id) {
            var line = Line(id: row.id, tells: row.tells, same: row.same, theirs: row.theirs, byHand: row.line == nil || row.theirs != nil ? nil : true)
            let began = ContinuousClock.now
            // An answer that never came is asked for again, so every row of a set read once counts.
            for attempt in 1...3 {
                do {
                    if row.theirs != nil {
                        var own = OwnWords()
                        own.hangsOnThem = try await facts.needs.hangsOnThem(row.line ?? row.ask, site: row.site)
                        line.own = own
                    } else if let cut = row.line {
                        var own = OwnWords()
                        own.cut = cut
                        own.cutGoes = try await facts.needs.ownWords(cut, site: row.site)
                        own.same = try await facts.needs.sameAsk(cut, as: row.ask, site: row.site)
                        line.own = own
                    } else {
                        line.own = try await OwnWords.read(row.ask, site: row.site, by: facts, cutting: cutting)
                        if line.own?.failed == true { throw NoAnswer() }
                    }
                    line.error = nil
                    break
                } catch {
                    if let why = Self.stopped(error) { throw ValidationError("stopped at \(row.id): \(why)") }
                    line.error = "\(type(of: error))"
                    if attempt < 3 { try? await Task.sleep(for: .seconds(5)) }
                }
            }
            line.seconds = began.duration(to: .now) / .seconds(1)
            try results.append(line)
            note(Self.row(line))
        }
        report += Self.describe(header) + [""] + Self.counts(results.lines) + ["errors: \(results.lines.count { $0.error != nil })", ""] + results.lines.map { "  " + Self.row($0) }
        try writeReport()
        try finish(configuration, items: results.lines.count)
    }

    struct NoAnswer: Error {}

    nonisolated static func counts(_ lines: [Line]) -> [String] {
        let seconds = lines.map(\.seconds).sorted(), asks = lines.filter { $0.byHand != true && $0.theirs == nil && $0.own != nil }, byHand = lines.filter { $0.byHand == true && $0.own != nil }, hanging = lines.filter { $0.theirs != nil && $0.own != nil }
        func over(_ line: Double, _ rows: [Line], _ score: (OwnWords) -> Double?) -> String { "\(rows.count { $0.own.flatMap(score).map { $0 > line } ?? false }) of \(rows.count)" }
        func at(_ score: @escaping (OwnWords) -> Double?, _ rows: [Line]) -> [String] {
            [0.5, 0.8, 0.9, 0.95].map { line in
                "over \(line): " + [(true, "that tell"), (false, "that don't"), (nil, "apart")].map { tells, name in over(line, rows.filter { $0.tells == tells }, score) + " \(name) go" }.joined(separator: ", ")
            }
        }
        return ["\(lines.count) rows, \(asks.count + byHand.count) read; median \(String(format: "%.1f", seconds.isEmpty ? 0 : seconds[seconds.count / 2])) s"]
            + (asks.isEmpty ? [] : ["asks: " + went(asks.compactMap(\.own)), "asks whole:"] + at({ $0.goes }, asks))
            + (hanging.isEmpty ? [] : ["what it hangs on:"] + [0.5, 0.2, 0.1, 0.05].map { line in
                "under \(line): " + [(true, "that hang on the person's life"), (false, "that don't")].map { theirs, name in
                    let rows = hanging.filter { $0.theirs == theirs }
                    return "\(rows.count { ($0.own?.hangsOnThem).map { $0 < line } ?? false }) of \(rows.count) \(name) go"
                }.joined(separator: ", ")
            })
            + (byHand.isEmpty ? [] : ["lines cut by hand:"] + at({ $0.cutGoes }, byHand) + [0.5, 0.8, 0.9, 0.95].map { line in
                "the same thing over \(line): \(over(line, byHand.filter { $0.same == true }, \.same)) that are, \(over(line, byHand.filter { $0.same == false }, \.same)) that aren't"
            })
    }

    /// How many went whole, cut, and not at all.
    nonisolated static func went(_ all: [OwnWords]) -> String {
        func count(_ went: OwnWords.Went) -> Int { all.count { $0.went == went } }
        return "the first line in the person's own words: whole \(count(.whole)), with words left out \(count(.cut)), neither \(count(.none)), of \(all.count); held by code alone \(all.count { $0.heldByCode && $0.line == nil })"
    }

    nonisolated static func said(_ own: OwnWords) -> String {
        func number(_ score: Double?) -> String { score.map { String(format: "%.4f", $0) } ?? "none" }
        return pad(own.went.rawValue, 6) + (own.hangsOnThem.map { "hangs on them \(number($0)) " } ?? "") + (own.goes == nil ? "" : "whole \(number(own.goes)) ") + (own.cut == nil ? "" : "cut \(number(own.cutGoes)) same \(number(own.same))") + (own.heldByCode ? " held by code" : "")
    }

    nonisolated static func row(_ line: Line) -> String {
        pad(String(line.id.prefix(60)), 62) + (line.tells.map { $0 ? "tells   " : "clean   " } ?? "apart   ") + (line.own.map(said) ?? "error, \(line.error ?? "none")")
    }
}
