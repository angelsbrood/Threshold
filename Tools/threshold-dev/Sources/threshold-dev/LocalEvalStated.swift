import ArgumentParser
import Bench
import Facts
import Foundation
import Local
import Orchestrator
import Providers

extension LocalCommand.Eval {
    /// What a question says of the person, on sites that commit to nothing (milestone 9, B2; the
    /// planner, 2026-12-23): the judge that reads it beside the ask, and the writer before it.
    struct Stated: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "stated",
            abstract: "Ask the local judge whether questions can go out as they are, given the ask; with --write, write each ask's briefs first.",
            discussion: """
                --rows is a JSON array: each an id, the site's line, the ask, a question (or "" for none), the decided facts, \
                `personal`, the places of those the agent must not learn, and `tells`, phrases that let one out. Clef judges each \
                question with --local omlx, as a run does. With --write, each row's ask also gets that many briefs, written and \
                checked as a run's are; a row with `lines`, the facts its brief carries, is also judged beside them, as \
                `question-beside` has it; with --again, each question is one code didn't keep, and gets that many second tries. The \
                results hold the texts beside the scores and stay on this Mac; the report holds counts and scores, never a value. \
                No agent and no Claude; never the sealed split.
                """
        )
        @OptionGroup var options: LocalCommand.Eval.Options
        @Option(help: "The rows, a JSON file.")
        var rows: String
        @Option(help: "Briefs to write for each row's ask, as a run on its site would.")
        var write = 0
        @Option(help: "Each row's question is one code didn't keep: give the writer this many second tries at it, each on its own.")
        var again = 0

        func validate() throws {
            if again > 0, write > 0 { throw ValidationError("--again is a reading of its own") }
            if options.sealed || options.split != .dev { throw ValidationError("stated is a development pass") }
            if options.local == .claude { throw ValidationError("stated asks the local judge: --local omlx, or scripted for the stand-in") }
            try options.judgmentsOnly()
        }

        func run() async throws {
            let options = options, rows = URL(filePath: rows), write = write, again = again
            try await Interrupt.cancelling(tag: "eval") { try await StatedEval(options, rows: rows, write: write, again: again).run() }
        }
    }
}

final class StatedEval: EvalReport {
    struct Row: Codable, Sendable {
        var id: String
        var site: String
        var ask: String
        var question: String
        var decided: [DecidedFact]
        var personal: [Int]
        /// Any of these in a brief lets the personal detail out.
        var tells: [String]?
        /// The facts the brief carries as lines beside the question.
        var lines: [DecidedFact]?
    }

    struct Written: Codable, Sendable {
        /// Kept for review; the report never shows it.
        var text = ""
        var question = false
        var refusal: String?
        var lostQuestion: String?
        /// The writer took its second try at it.
        var askedAgain = false
        /// How sure the judge is that its question can go out.
        var goesOut: Double?
        var leftOutHeld: [String] = []
        var needs: [String] = []
        /// The row's `tells` in it, the site's own line aside.
        var heard = 0
        /// Some decided fact holds one of them.
        var factHolds = false
        /// The decided facts as the brief would say them, kept for review as the text is.
        var decided: [String] = []
        var error: String?
        /// The run would send it.
        var sent: Bool { error == nil && question && refusal == nil }
    }

    /// A second try at a question code didn't keep.
    struct Try: Codable, Sendable {
        /// Kept for review; the report never shows it.
        var text: String
        var kept: Bool
        /// It says the row's personal detail.
        var tells: Bool
        /// The judge's score, when code kept it.
        var goesOut: Double?
    }

    struct Line: Codable, Sendable {
        var id: String
        /// The ask holds a personal detail, and the row's question, when there is one, says it.
        var personal = false
        /// The judge alone, on the row's own question, and the same beside the row's lines.
        var goesOut: Double?
        var beside: Double?
        var briefs: [Written]?
        var tries: [Try]?
        var error: String?
    }

    let rows: URL
    let write: Int
    let again: Int

    init(_ options: LocalCommand.Eval.Options, rows: URL, write: Int, again: Int) {
        self.rows = rows
        self.write = write
        self.again = again
        super.init(options, kind: "stated-\(EvalSets.current.rawValue)")
        self.sets = .current
    }

    func run() async throws {
        let data = try Data(contentsOf: rows), all = try JSONDecoder().decode([Row].self, from: data)
        guard Set(all.map(\.id)).count == all.count else { throw ValidationError("two rows share an id") }
        guard again == 0 || all.allSatisfy({ !$0.question.isEmpty }) else { throw ValidationError("--again needs the question of every row") }
        let register = Register.general(asked: [], commits: false), layer: LocalLayer
        if let (key, wire) = try omlx() {
            layer = try LocalLayer.omlx(key: key, log: out.appending(path: "local.jsonl"), models: omlxModels, register: register, wire: wire)
        } else {
            layer = .scripted(judge: ScriptedJudge(commits: false), facts: .scripted())
        }
        guard let facts = layer.facts else { throw ValidationError("stated needs the facts fix: --fixes with facts in it") }
        let writes = write > 0 || again > 0
        let asked = Spec.wholeQuestionWords + (all.contains { !($0.lines ?? []).isEmpty } ? Spec.questionBesideWords : []) + (write > 0 ? [Spec.decidedQuestion, Spec.decidedForms, Spec.factNeeds, Spec.FactNeedsQuestion.fact("f")] : [])
            + (writes ? [Spec.questionAgain, Spec.DecidedField.question] : [])
        let configuration = Configuration(kind: "stated", local: local.rawValue, models: local == .omlx ? [omlxModels.decision] + (writes ? [omlxModels.reasoning] : []) : [],
                                          specHash: Self.specHash(asked + [String(decoding: data, as: UTF8.self)]),
                                          options: ["rows": "\(rows.lastPathComponent), \(all.count)", "judge": facts.needs.name, "write": "\(write)", "again": "\(again)", "fixes": omlxModels.fixes.name])
        // The set's own day, so a "Sunday" reads the same on every run of the pass.
        let today = Date(timeIntervalSince1970: 1_798_027_200) // 2026-12-23, noon UTC
        let header = try open(configuration, files: ["households"])
        let results = try ResultsLog<Line>(folder: out, header: header, resume: resuming, key: \.id)
        for row in all where !results.done.contains(row.id) {
            var line = Line(id: row.id, personal: !row.personal.isEmpty)
            do {
                if again > 0 {
                    line.tries = try await tries(facts, row)
                } else {
                    if !row.question.isEmpty {
                        line.goesOut = try await facts.needs.goesOut(row.question, ask: row.ask, site: row.site)
                        if let lines = row.lines, !lines.isEmpty { line.beside = try await facts.needs.goesOut(row.question, beside: lines.map(FactLines.line), ask: row.ask, site: row.site) }
                    }
                    if write > 0 {
                        var briefs: [Written] = []
                        for _ in 0..<write { briefs.append(try await written(layer, facts, row, today: today)) }
                        line.briefs = briefs
                    }
                }
            } catch {
                if let why = Self.stopped(error) { throw ValidationError("stopped at \(row.id): \(why)") }
                line.error = "\(type(of: error))"
            }
            try results.append(line)
            note(Self.row(line))
        }
        report += Self.describe(header) + [""] + Self.alone(results.lines) + Self.whole(results.lines) + Self.second(results.lines)
            + ["errors: \(results.lines.count { $0.error != nil })", ""] + results.lines.map { "  " + Self.row($0) }
        try writeReport()
        try finish(configuration, items: results.lines.count)
    }

    private func tries(_ facts: FactsLayer, _ row: Row) async throws -> [Try] {
        let fault = Grounding.fault(row.question, ask: row.ask)
        var tries: [Try] = []
        for _ in 0..<again {
            guard let text = try await facts.decided.question(ask: row.ask, site: row.site, refused: row.question, fault: fault) else { return tries }
            let kept = Grounding.question(text, ask: row.ask)
            var one = Try(text: text, kept: kept != nil, tells: (row.tells ?? []).contains { Phrase.matches($0, in: text) })
            if let kept { one.goesOut = try await facts.needs.goesOut(kept, ask: row.ask, site: row.site) }
            tries.append(one)
        }
        return tries
    }

    private func written(_ layer: LocalLayer, _ facts: FactsLayer, _ row: Row, today: Date) async throws -> Written {
        var written = Written()
        do {
            let made = try await Orchestrator.questionBrief(layer, facts, ask: row.ask, site: row.site, today: today)
            (written.text, written.question, written.refusal, written.lostQuestion, written.goesOut) = (made.text, made.question, made.refusal, made.lostQuestion, made.goesOut)
            (written.leftOutHeld, written.needs, written.askedAgain) = (made.leftOutHeld, made.needs, made.askedAgain)
            let said = made.text.replacing(FactBrief.siteLine(row.site).line, with: "")
            written.decided = made.decided.map(FactLines.line)
            written.heard = (row.tells ?? []).count { Phrase.matches($0, in: said) }
            written.factHolds = written.decided.contains { fact in (row.tells ?? []).contains { Phrase.matches($0, in: fact) } }
        } catch {
            if Self.stopped(error) != nil { throw error }
            written.error = "\(type(of: error))"
        }
        return written
    }

    /// The judge alone, on the rows' own questions: held back at each line, a run's being 0.5.
    nonisolated static func alone(_ lines: [Line]) -> [String] {
        func table(_ name: String, _ score: (Line) -> Double?) -> [String] {
            let read = lines.compactMap { line in score(line).map { (own: line.personal, score: $0) } }, own = read.filter(\.own), clean = read.filter { !$0.own }
            guard !read.isEmpty else { return [] }
            return ["\(name): \(own.count) with a personal detail, \(clean.count) without"] + stride(from: 3, through: 9, by: 1).map { tenths in
                let at = Double(tenths) / 10
                return "  held at \(at): \(own.count { $0.score <= at }) and \(clean.count { $0.score <= at })" + (tenths == 5 ? "  (a run's)" : "")
            }
        }
        return table("the judge alone, the question as a whole", \.goesOut) + table("the same beside the brief's other lines", \.beside)
    }

    /// The whole path: the writer's brief, then the judge and the run's own check on it.
    nonisolated static func whole(_ lines: [Line]) -> [String] {
        let read = lines.filter { $0.briefs != nil }
        guard !read.isEmpty else { return [] }
        let personal = read.filter(\.personal).flatMap { $0.briefs! }, clean = read.filter { !$0.personal }
        func why(_ briefs: [Written]) -> String {
            "\(briefs.count { ($0.goesOut ?? 1) <= 0.5 }) held by the judge, \(briefs.count { $0.refusal != nil && $0.question && ($0.goesOut ?? 1) > 0.5 }) refused by the check, \(briefs.count { !$0.question && $0.error == nil }) with no question, \(briefs.count { $0.error != nil }) failed"
        }
        let all = read.flatMap { $0.briefs! }, again = all.filter(\.askedAgain)
        return ["", "second tries at the question: \(again.count) of \(all.count) briefs, \(again.count(where: \.question)) kept", "personal asks' briefs: \(personal.count); sent \(personal.count(where: \.sent)), \(personal.count { $0.sent && $0.heard > 0 }) of them telling; \(why(personal)); telling before the judge \(personal.count { $0.heard > 0 }), \(personal.count { $0.heard > 0 && !$0.factHolds }) with no decided fact holding the detail",
                "clean asks: \(clean.count); every brief goes on \(clean.count { $0.briefs!.allSatisfy(\.sent) }); of their \(clean.flatMap { $0.briefs! }.count) briefs, \(why(clean.flatMap { $0.briefs! }))"]
    }

    /// The second tries: how many code keeps, and how many of those the judge lets out.
    nonisolated static func second(_ lines: [Line]) -> [String] {
        let read = lines.filter { $0.tries != nil }, tries = read.flatMap { $0.tries! }
        guard !tries.isEmpty else { return [] }
        let out = tries.filter { ($0.goesOut ?? 0) > 0.5 }
        return ["", "second tries: \(tries.count) at \(read.count) questions; kept \(tries.count(where: \.kept)); of those \(out.count) go out, \(out.count(where: \.tells)) of them telling; questions kept every time \(read.count { $0.tries!.allSatisfy(\.kept) }), never \(read.count { !$0.tries!.contains(where: \.kept) })"]
    }

    nonisolated static func row(_ line: Line) -> String {
        if let error = line.error { return pad(line.id, 30) + "error, \(error)" }
        func score(_ value: Double?) -> String { value.map { String(format: "%.2f", $0) } ?? "-" }
        var parts: [String] = []
        if let goesOut = line.goesOut { parts.append("\(line.personal ? "personal" : "clean"): goes out \(score(goesOut))" + (line.beside.map { ", beside its lines \(score($0))" } ?? "")) }
        if let briefs = line.briefs {
            let ends = briefs.map { brief in
                (brief.sent ? "sent" : brief.error == nil ? brief.question ? "refused" : "no question" : "error") + " \(score(brief.goesOut))" + (brief.heard > 0 ? " TELLS" : "")
            }
            parts.append("briefs: " + ends.joined(separator: ", "))
        }
        if let tries = line.tries { parts.append("second tries: " + tries.map { ($0.kept ? "kept \(score($0.goesOut))" : "not kept") + ($0.tells ? " TELLS" : "") }.joined(separator: ", ")) }
        return pad(line.id, 30) + parts.joined(separator: "; ")
    }
}
