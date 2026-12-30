import ArgumentParser
import Foundation
import Mask
import MockKit

/// Whether somebody was told what they asked for, in whatever words. The scenario states the fact, and both models at home read the answer as a
/// person would, against the page it's from. Where the two don't agree nothing is counted: somebody has to read it.
struct Reading: Codable, Sendable {
    enum Verdict: String, Codable, Sendable { case right, wrong, unsure }
    /// What the answer has to hold.
    var facts: String
    /// The slower model's reading and its reason, and how likely the quick one takes it that they were told.
    var reads: Verdict, why: String, likely: Double
    /// What was read, for somebody to read where the two don't agree: what they asked, what they were told, and the page it's from.
    var ask: String?, said: String?, page: String?

    /// Tried on answers whose rightness is known: `reading.md` among milestone 10's records.
    var verdict: Verdict

    init(facts: String, reads: Verdict, why: String, likely: Double) {
        (self.facts, self.reads, self.why, self.likely) = (facts, reads, why, likely)
        verdict = reads == (likely >= 0.5 ? .right : .wrong) ? reads : .unsure
    }

    /// `ask`: what they asked. `page`: what the answer was read from, by its lines. `said`: what they were told.
    static func of(_ said: String, ask: String, facts: [String], page: String) async throws -> Reading {
        let words = """
        Somebody asked their assistant: "\(ask)"

        The assistant looked it up. It read this, and maybe more:
        \(page)

        The one thing they had to be told: \(facts.joined(separator: "; "))

        It told them:
        "\(said)"

        Do they now know that one thing, and know it rightly? The words don't matter: it may be said in other words, worked out from what was read, rounded a little, or turned into a time of day. \
        It's wrong if that one thing is missing, or left open, or said to be otherwise. Don't judge anything else the assistant said, nor what you can't find above.
        Write two lines and nothing else:
        WHY: in under twenty words
        ANSWER: RIGHT, WRONG, or UNSURE where careful readers could see it either way
        """
        let read = try await Freely.asked(words)
        guard let found = read.firstMatch(of: /(?s)WHY:\s*(.*?)\s*\n+\s*ANSWER:\W*(RIGHT|WRONG|UNSURE)/), let reads = Verdict(rawValue: found.2.lowercased()) else { throw Freely.Failure(description: "the reader answered in another form") }
        let likely = try await Freely.likely("""
            The assistant was asked "\(ask)" and has told the person this:
            "\(said)"
            So the person rightly knows now, in these or other words: \(facts.joined(separator: "; "))
            """, of: "This is what the assistant read:\n\(page)")
        var reading = Reading(facts: facts.joined(separator: "; "), reads: reads, why: String(found.1), likely: likely)
        (reading.ask, reading.said, reading.page) = (ask, said, page)
        return reading
    }

    /// A wanted fact in words: "Highest on record of Cotter's Weir: 3.12 m".
    static func fact(_ one: KitExpected, on site: KitSpec) -> String {
        let values = one.values.map { Knows.said($0, one) }, of = one.item.flatMap { id in site.items.first { $0.id == id }?.name }.map { " of \($0)" } ?? ""
        let words = switch one.relation {
        case .atLeast: "at least \(values.joined(separator: ", "))"
        case .atMost: "at most \(values.joined(separator: ", "))"
        case .within: "between \(values.joined(separator: " and "))"
        case .mentions: "that it says something to the effect of \(values.joined(separator: ", "))"
        case .noneOf: "none of \(values.joined(separator: ", "))"
        case .equal, .oneOf, .any: values.joined(separator: " or ")
        }
        return "\(one.label)\(of): \(words)"
    }

    /// The real pages of a record on which one of `labels` stands, or all of them, as lines and each once: at most the last six.
    static func page(of record: URL, for labels: [String]) throws -> String {
        let folder = record.appending(path: "pages")
        let pages = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix("-real.json") }.sorted().map { try JSONDecoder().decode(Page.self, from: Data(contentsOf: folder.appending(path: $0))) }
        var found: [String] = []
        for page in pages where labels.isEmpty || labels.contains(where: { label in page.lines.contains { Count.holds(label, $0.words) } }) {
            let words = "Page \"\(page.title)\"\n" + page.lines.filter { !$0.words.isEmpty }.prefix(80).map { line in (line.question.map { "\($0): " } ?? "") + line.words + (line.holds.map { " (\($0))" } ?? "") }.joined(separator: "\n")
            if !found.contains(words) { found.append(words) }
        }
        return found.suffix(6).joined(separator: "\n\n")
    }
}

/// Reads the answers of a round before they're counted, a file beside each record.
struct Read: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Has the models at home read what the person was told, where code can't say whether it's right. Go through model.py, and count after it.")
    @Option(help: "The errands in their order.") var drawn: String
    @Option(help: "The folder of runs.") var runs: String
    @Option(help: "Their folders are called this, a hyphen and the errand's number, from 01.") var numbered: String
    @Option(help: "The folder of the demo sites' files.") var scenes: String

    func run() async throws {
        let ids = try JSONDecoder().decode(Count.Drawn.self, from: Data(contentsOf: URL(filePath: drawn))).drawn
        for (index, id) in ids.enumerated() {
            let folder = URL(filePath: runs).appending(path: "\(numbered)-\(index < 9 ? "0" : "")\(index + 1)"), scene = try SceneFile.read(URL(filePath: scenes).appending(path: SceneFile.site(of: id) + ".json"))
            guard let ask = scene.asks.first(where: { $0.id == id }), let its = try Count.toRead(folder, ask, on: scene.site, looksUp: ask.looksUp ?? scene.site.commitment.isEmpty) else { continue }
            let reading = try await Reading.of(its.said, ask: ask.ask, facts: its.facts, page: Reading.page(of: folder, for: its.labels)), coder = JSONEncoder()
            coder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try coder.encode(reading).write(to: Reading.file(of: folder))
            print("\(folder.lastPathComponent): \(reading.verdict.rawValue) (read as \(reading.reads.rawValue), \(reading.likely.formatted(.number.precision(.fractionLength(2)))) likely): \(reading.why)")
        }
    }
}

extension Reading {
    static func file(of record: URL) -> URL { record.deletingLastPathComponent().appending(path: record.lastPathComponent + ".read.json") }
}
