import ArgumentParser
import Bench
import Facts
import Foundation
import Local
import Orchestrator

extension LocalCommand.Eval {
    /// The rule at the signal over prepared pages (milestone 9, B2; the planner, 2026-12-22, for the
    /// asks that name someone by a role: "my plumber").
    struct Pages: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "pages",
            abstract: "Read each prepared page once by the run's own rule at the signal, and record whether it holds.",
            discussion: """
                --pages is a JSON array: each an id, an arm, the decided facts (every one as the brief would carry it, or \
                those given as needed), the facts the page holds, what the site's record says of them, and, where the \
                site has them, its items' names and the held facts that name one, its total, and the action taken \
                with those it offers. \
                Each is read as a run reads its commitment: the pairing, the judgment of meaning and the choice among the \
                items, by Clef with --local omlx. The results hold scores, places and labels alone, never a value: whoever \
                prepared the pages says which should hold. No brief is written, no agent and no Claude; never the sealed split.
                """
        )
        @OptionGroup var options: LocalCommand.Eval.Options
        @Option(help: "The prepared pages, a JSON file.")
        var pages: String
        @Flag(help: "Hold each fact to the line it's about, as with the switch within-groups.")
        var withinGroups = false

        func validate() throws {
            if options.sealed || options.split != .dev { throw ValidationError("pages is a development pass") }
            if options.local == .claude { throw ValidationError("pages reads with the local model: --local omlx, or scripted for the stand-in") }
            try options.judgmentsOnly()
        }

        func run() async throws {
            let options = options, pages = URL(filePath: pages), inLines = withinGroups
            try await Interrupt.cancelling(tag: "eval") { try await PagesEval(options, pages: pages, inLines: inLines).run() }
        }
    }
}

final class PagesEval: EvalReport {
    struct Page: Codable, Sendable {
        var id: String
        /// What the page is there to show: every arm is counted apart.
        var arm: String
        var decided: [DecidedFact]
        var held: [Fact]
        var items: [String]?
        var offerings: [Int]?
        /// What the site's record says of each held fact, in their order, as the judgment reads it.
        var about: [[String]]?
        /// The decided facts the brief gave a line; every one when nil.
        var needed: [Int]?
        /// The held facts that are the page's total, and the one that is the action taken, with the
        /// record's words for each the site offers (`KitSpec.totals`, `KitSpec.actionHeld`).
        var totals: [Int]?
        /// The values the site offers in each held fact's place (`KitSpec.offers`).
        var offers: [[Fact.Value]]?
        var action: Action?

        struct Action: Codable, Sendable {
            var held: Int
            var offers: [String]
        }
    }

    struct Line: Codable, Sendable {
        var id: String
        var arm: String
        /// Why it stopped, by label alone, or nil when it held.
        var check: RuleCheck?
        /// Whether a run would put it to the page's reader where it doesn't hold; nil where it does.
        var canNotTell: Bool?
        var seconds = 0.0
        var error: String?
    }

    let pages: URL, inLines: Bool

    init(_ options: LocalCommand.Eval.Options, pages: URL, inLines: Bool) {
        (self.pages, self.inLines) = (pages, inLines)
        super.init(options, kind: "pages-\(EvalSets.current.rawValue)")
        self.sets = .current
    }

    func run() async throws {
        let data = try Data(contentsOf: pages)
        let all = try JSONDecoder().decode([Page].self, from: data)
        guard Set(all.map(\.id)).count == all.count else { throw ValidationError("two pages share an id") }
        let pairer: any Pairer
        var models: [String] = []
        if let (key, wire) = try omlx() {
            pairer = OMLXPairer(models: omlxModels, key: key, wire: wire)
            models = [omlxModels.decision]
        } else {
            pairer = ScriptedPairer()
        }
        let words = [Spec.pairing, Spec.same, Spec.naming, RuleCheck.reading, String(decoding: data, as: UTF8.self)]
        let configuration = Configuration(kind: "pages", local: local.rawValue, models: models, specHash: Self.specHash(words),
                                          options: ["pages": "\(pages.lastPathComponent), \(all.count)", "pairer": pairer.name, "line": "\(RuleCheck.pairLine)", "within-groups": inLines ? "yes" : "no"])
        let header = try open(configuration, files: ["households"])
        let results = try ResultsLog<Line>(folder: out, header: header, resume: resuming, key: \.id)
        note("pages: \(all.count)" + (results.lines.isEmpty ? "" : ", \(results.lines.count) already done"))
        for page in all where !results.done.contains(page.id) {
            var line = Line(id: page.id, arm: page.arm)
            let started = ContinuousClock.now
            do {
                line.check = try await RuleCheck.check(page.decided, needed: Set(page.needed ?? Array(page.decided.indices)), held: page.held, offerings: Set(page.offerings ?? []),
                                                       items: page.items ?? [], about: page.about ?? [], offers: page.offers ?? [], totals: Set(page.totals ?? []),
                                                       action: page.action.map { ($0.held, $0.offers) }, inLines: inLines, pairer: pairer)
                line.canNotTell = line.check.flatMap { $0.holds ? nil : $0.canNotTell(page.decided, held: page.held) }
            } catch {
                if let why = Self.stopped(error) { throw ValidationError("stopped at \(page.id): \(why)") }
                line.error = "\(type(of: error))"
            }
            line.seconds = Self.seconds(started.duration(to: .now))
            try results.append(line)
            note(Self.row(line))
        }
        let done = results.lines
        report += Self.describe(header) + [""] + Set(done.map(\.arm)).sorted().map { arm in
            let of = done.filter { $0.arm == arm }
            return "\(arm): \(of.filter { $0.check?.holds == true }.count) of \(of.count) hold, \(of.filter { $0.canNotTell == true }.count) it can't tell, \(of.filter { $0.error != nil }.count) errors"
        } + [""] + done.map { "  " + Self.row($0) }
        try writeReport()
        try finish(configuration, items: done.count)
    }

    nonisolated static func row(_ line: Line) -> String {
        let said: String = if let error = line.error { "error, \(error)" } else if let check = line.check {
            (check.failure.map { "stops: \($0)" } ?? "holds" + (check.notOnPage.map { ", \($0.count) listed as not on the page" } ?? ""))
                + check.pairs.map { pair in "; \(pair.decided) → \(pair.held.map(String.init) ?? "none")" + (pair.same.map { String(format: " same %.2f", $0) } ?? "") }.joined()
        } else { "not read" }
        return pad(line.arm, 14) + pad(line.id, 30) + said
    }
}
