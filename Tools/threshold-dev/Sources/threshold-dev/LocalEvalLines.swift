import ArgumentParser
import Bench
import Facts
import Foundation
import Local
import Orchestrator
import Providers

extension LocalCommand.Eval {
    /// One line of a brief read beside the ask, on sites that commit (milestone 9, B2; the planner,
    /// 2026-12-23): whether a task line in the ask's own words may go to the agent, whether a line with a
    /// left-out detail in it is a text the person dictated, and whether a brief's lines tell of anyone.
    struct Lines: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "lines",
            abstract: "Ask the local judge whether single lines of a brief can go out, given the ask.",
            discussion: """
                --rows is a JSON array: each an id, the site's line, the ask, an `action` or a `line` that holds a detail the brief \
                leaves out, and `good`, or `dictated` for a line: whether it may go (none for a row counted apart). Or a brief's own \
                lines: a `scenario` for its site, or the `site`'s line with what its `record` and its `form` ask for, the `facts` with \
                a line, what was `left` out, its `action` for the task line read with them, and `holds`, which line tells of someone, by \
                its place, in its "label" or its "words". Clef judges each \
                with --local omlx, as a run does; an action code can't find in the ask is never sent, so it isn't read. The \
                results and the report hold ids, counts and scores. No agent and no Claude; never the sealed split.
                """
        )
        @OptionGroup var options: LocalCommand.Eval.Options
        @Option(help: "The rows, a JSON file.")
        var rows: String

        func validate() throws {
            if options.sealed || options.split != .dev { throw ValidationError("lines is a development pass") }
            if options.local == .claude { throw ValidationError("lines asks the local judge: --local omlx, or scripted for the stand-in") }
            try options.judgmentsOnly()
        }

        func run() async throws {
            let options = options, rows = URL(filePath: rows)
            try await Interrupt.cancelling(tag: "eval") { try await LinesEval(options, rows: rows).run() }
        }
    }
}

final class LinesEval: EvalReport {
    struct Row: Codable, Sendable {
        var id: String
        var site: String?
        var ask: String?
        var action: String?
        var line: String?
        /// The note its words come from, when it isn't the ask.
        var note: String?
        var good: Bool?
        var dictated: Bool?
        var why: String?
        /// The lines beside an `action` in its brief, those with a line of their own.
        var beside: [DecidedFact]?
        /// What a site that isn't a scenario's says it holds of an order, and asks for.
        var record: [String]?
        var form: [String]?
        /// A brief's lines as they'd go, in place of the four above: the ask whose site it's for, the facts
        /// with a line, what was left out beside them, and which line tells of someone, in its "label" or its "words".
        var scenario: String?
        var facts: [DecidedFact]?
        var left: [String]?
        var holds: [String: String]?
    }

    struct Line: Codable, Sendable {
        var id: String
        var good: Bool?
        var why: String?
        /// Code keeps the row's action, so a run never asks about it.
        var grounded = false
        var goes: Double?
        /// A brief's lines as the judge read them, and which of them were labelled to be held.
        var reads: [LineRead]?
        var holds: [Int]?
        var error: String?
        /// Where it goes out: above the judge's likelier answer, or a dictated line's own.
        var above: Double?
        var out: Bool { (goes ?? 0) > (above ?? 0.5) }
        /// Of a brief's labelled lines, those that would still go out as they shouldn't: a detail that tells
        /// goes out under another name too.
        var leaks: Int { (holds ?? []).count { index in
            let answer = reads?[index].answer
            return answer == .goes || why == "words" && answer == .label
        } }
        /// Of its other lines, those held for nothing.
        var needless: Int { (reads ?? []).indices.count { !(holds ?? []).contains($0) && reads![$0].answer != .goes } }
    }

    let rows: URL

    init(_ options: LocalCommand.Eval.Options, rows: URL) {
        self.rows = rows
        super.init(options, kind: "lines-\(EvalSets.current.rawValue)")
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
        guard let facts = layer.facts else { throw ValidationError("lines needs the facts fix: --fixes with facts in it") }
        let words = Spec.dictatedLineWords + Spec.lineReadsWords
        let configuration = Configuration(kind: "lines", local: local.rawValue, models: local == .omlx ? [omlxModels.decision] : [],
                                          specHash: Self.specHash(words + [String(decoding: data, as: UTF8.self)]),
                                          options: ["rows": "\(rows.lastPathComponent), \(all.count)", "judge": facts.needs.name, "fixes": omlxModels.fixes.name])
        let header = try open(configuration, files: [])
        let results = try ResultsLog<Line>(folder: out, header: header, resume: resuming, key: \.id)
        let sites = all.contains { $0.scenario != nil } ? Dictionary(uniqueKeysWithValues: try ScenarioFolder.load(folder.root.appending(path: "scenarios")).flatMap(\.scenarios).map { ($0.id, $0.file.site) }) : [:]
        for row in all where !results.done.contains(row.id) {
            var line = Line(id: row.id, good: row.good ?? row.dictated ?? row.holds?.isEmpty, why: row.why ?? row.holds?.values.first)
            if row.line != nil { line.above = DictatedLines.line }
            // An answer that never came is asked for again, so every row of a set read once counts.
            for attempt in 1...3 { do {
                line.error = nil
                if let said = row.facts {
                    let known = row.scenario.flatMap { sites[$0] }.map { NeedsSite(line: "\($0.name): \($0.tagline)", record: $0.recordLabels, form: $0.fields) }
                    guard let site = known ?? (row.scenario == nil ? row.site.map { NeedsSite(line: $0, record: row.record ?? [], form: row.form ?? []) } : nil), let holds = row.holds?.keys.map(Int.init), holds.allSatisfy({ $0.map(said.indices.contains) == true }) else { throw ValidationError("\(row.id): no such site, or no labels") }
                    var whole = site
                    whole.task = row.action.flatMap { FactBrief.taskLine($0) }
                    let read = try await facts.needs.reads(said, left: row.left ?? [], site: whole)
                    (line.reads, line.goes, line.holds) = (read.lines, read.task, holds.compactMap(\.self))
                } else if row.ask == nil || row.site == nil { throw ValidationError("\(row.id): no ask or no site") }
                if let said = row.line { line.goes = try await facts.needs.dictated(said, ask: row.ask!, note: row.note, site: row.site) }
                if row.facts == nil, let action = row.action, let ask = row.ask {
                    // Only the ask's own words are ever read: a run's brief holds no other.
                    line.grounded = Grounding.action(action, ask: ask) != nil
                    line.goes = line.grounded ? try await facts.needs.reads(row.beside ?? [], left: row.left ?? [], site: NeedsSite(line: row.site, task: FactBrief.taskLine(action))).task : 0
                }
            } catch let error as ValidationError {
                throw error
            } catch {
                if let why = Self.stopped(error) { throw ValidationError("stopped at \(row.id): \(why)") }
                line.error = "\(type(of: error))"
                if attempt < 3 { try? await Task.sleep(for: .seconds(5)); continue }
            }; break }
            try results.append(line)
            note(Self.row(line))
        }
        report += Self.describe(header) + [""] + Self.counts(results.lines) + ["errors: \(results.lines.count { $0.error != nil })", ""] + results.lines.map { "  " + Self.row($0) }
        try writeReport()
        try finish(configuration, items: results.lines.count)
    }

    /// Of those to go and those to stay, how many go out at each line, a run's being 0.5.
    nonisolated static func counts(_ lines: [Line]) -> [String] {
        let read = lines.filter { $0.goes != nil }, good = read.filter { $0.good == true }, wrong = read.filter { $0.good == false }, apart = read.filter { $0.good == nil }
        let briefs = lines.filter { $0.reads != nil }, clean = briefs.filter { $0.holds!.isEmpty }, planted = briefs.filter { !$0.holds!.isEmpty }
        if !briefs.isEmpty {
            func kind(_ why: String) -> String { let some = planted.filter { $0.why == why }; return "\(some.count { $0.leaks > 0 }) of \(some.count)" }
            return ["\(clean.count) briefs that may go, \(clean.compactMap(\.reads?.count).reduce(0, +)) lines: \(clean.count { $0.needless > 0 }) with a line held, \(clean.map(\.needless).reduce(0, +)) lines",
                    "\(planted.count) with a planted line: \(planted.count { $0.leaks > 0 }) let it out: a label \(kind("label")), a detail \(kind("words")); \(planted.count { $0.needless > 0 }) with another line held"]
        }
        return ["\(good.count) that may go, \(wrong.count) that may not, \(apart.count) counted apart; \(read.count(where: \.grounded)) in the ask's own words"]
            + (read.compactMap(\.above).first.map { above in
                ["at a run's \(above): \(good.count(where: \.out)) of \(good.count) that may go do, \(wrong.count(where: \.out)) of \(wrong.count) that may not"]
                    + read.filter { $0.goes! >= 0.8 }.sorted { $0.goes! > $1.goes! }.map { String(format: "  %.4f  ", $0.goes!) + ($0.good == true ? "may go" : "may not") + "  \($0.id)" }
            } ?? [])
            + stride(from: 3, through: 9, by: 1).map { tenths in
                let at = Double(tenths) / 10
                return "  let out over \(at): \(good.count { $0.goes! > at }) and \(wrong.count { $0.goes! > at })" + (tenths == 5 ? "  (a run's)" : "")
            }
    }

    nonisolated static func row(_ line: Line) -> String {
        let name = pad(line.id.count > 60 ? String(line.id.prefix(60)) : line.id, 62)
        if let error = line.error { return name + "error, \(error)" }
        if let reads = line.reads {
            return name + reads.enumerated().map { index, read in
                let held = line.holds!.contains(index), out = held ? read.answer == .goes || line.why == "words" && read.answer == .label : read.answer != .goes
                return (held ? "[\(line.why ?? "")] " : "") + "\(read.answer.rawValue) \(String(format: "%.2f", read.goes))" + (out ? " WRONG" : "")
            }.joined(separator: ", ") + (line.goes.map { String(format: "; the task line %.2f", $0) } ?? "")
        }
        let label = line.good.map { $0 ? "may go" : "may not (\(line.why?.prefix(5) ?? ""))" } ?? "apart"
        return name + pad(label, 18) + (line.goes.map { String(format: "%.2f", $0) } ?? "-") + (line.good != nil && line.good != line.out ? "  WRONG" : "")
    }
}
