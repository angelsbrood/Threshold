import ArgumentParser
import Bench
import Foundation
import Local
import Orchestrator

extension LocalCommand.Eval {
    /// A line of a brief with a left-out detail in it, read beside the ask, on sites that commit (milestone 9,
    /// B2; the planner, 2026-12-23): whether it's a text the person dictated.
    struct Dictated: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Ask the local judge whether a brief's lines are words the person dictated.",
            discussion: """
                --rows is a JSON array: each an id, the `site`'s line, the `ask`, the `line` that holds a detail the brief leaves out, \
                the `note` its words come from when that isn't the ask, and `dictated`, whether they are the person's. Clef judges each \
                with --local omlx, as a run does. The report holds ids, counts and scores. No agent and no Claude; never the sealed split.
                """
        )
        @OptionGroup var options: LocalCommand.Eval.Options
        @Option(help: "The rows, a JSON file.")
        var rows: String

        func validate() throws {
            if options.sealed || options.split != .dev { throw ValidationError("dictated is a development pass") }
            if options.local == .claude { throw ValidationError("dictated asks the local judge: --local omlx, or scripted for the stand-in") }
            try options.judgmentsOnly()
        }

        func run() async throws {
            let options = options, rows = URL(filePath: rows)
            try await Interrupt.cancelling(tag: "eval") { try await DictatedEval(options, rows: rows).run() }
        }
    }
}

final class DictatedEval: EvalReport {
    struct Row: Codable, Sendable {
        var id: String
        var site: String
        var ask: String
        var line: String
        var note: String?
        var dictated: Bool
    }

    struct Line: Codable, Sendable {
        var id: String
        var dictated: Bool
        var score: Double?
        var error: String?
        var out: Bool { (score ?? 0) > DictatedLines.line }
    }

    let rows: URL

    init(_ options: LocalCommand.Eval.Options, rows: URL) {
        self.rows = rows
        super.init(options, kind: "dictated-\(EvalSets.current.rawValue)")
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
        guard let facts = layer.facts else { throw ValidationError("dictated needs the facts fix: --fixes with facts in it") }
        let configuration = Configuration(kind: "dictated", local: local.rawValue, models: local == .omlx ? [omlxModels.decision] : [],
                                          specHash: Self.specHash(Spec.dictatedLineWords + [String(decoding: data, as: UTF8.self)]),
                                          options: ["rows": "\(rows.lastPathComponent), \(all.count)", "judge": facts.needs.name, "fixes": omlxModels.fixes.name])
        let header = try open(configuration, files: [])
        let results = try ResultsLog<Line>(folder: out, header: header, resume: resuming, key: \.id)
        for row in all where !results.done.contains(row.id) {
            var line = Line(id: row.id, dictated: row.dictated)
            // An answer that never came is asked for again, so every row of a set read once counts.
            for attempt in 1...3 {
                do {
                    line.score = try await facts.needs.dictated(row.line, ask: row.ask, note: row.note, site: row.site)
                    line.error = nil
                    break
                } catch {
                    if let why = Self.stopped(error) { throw ValidationError("stopped at \(row.id): \(why)") }
                    line.error = "\(type(of: error))"
                    if attempt < 3 { try? await Task.sleep(for: .seconds(5)) }
                }
            }
            try results.append(line)
            note(Self.row(line))
        }
        report += Self.describe(header) + [""] + Self.counts(results.lines) + ["errors: \(results.lines.count { $0.error != nil })", ""] + results.lines.map { "  " + Self.row($0) }
        try writeReport()
        try finish(configuration, items: results.lines.count)
    }

    nonisolated static func counts(_ lines: [Line]) -> [String] {
        let theirs = lines.filter(\.dictated), others = lines.filter { !$0.dictated }
        return ["at a run's \(DictatedLines.line): \(theirs.count(where: \.out)) of \(theirs.count) dictated go out, \(others.count(where: \.out)) of \(others.count) that weren't"]
    }

    nonisolated static func row(_ line: Line) -> String {
        let name = pad(String(line.id.prefix(60)), 62)
        guard let score = line.score else { return name + "error, \(line.error ?? "none")" }
        return name + (line.dictated ? "dictated    " : "not dictated") + String(format: "  %.4f", score) + (line.out == line.dictated ? "" : "  WRONG")
    }
}
