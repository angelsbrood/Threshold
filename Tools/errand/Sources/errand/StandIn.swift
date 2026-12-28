import Errands
import Foundation
import Mask

/// The key's stand-in until the real one lands: a fixed table for one invented person, both ways. It learns nothing.
struct FixedKey: Masking {
    struct Pair: Sendable {
        var real: String, madeUp: String
        /// Whether each of its words gives the person away by itself, as a name's do.
        var isName = false
    }
    /// A fault planted in it, to see a check fail.
    enum Fault: String, Sendable, CaseIterable {
        /// The second page is shown as it is.
        case forgets
        /// What Claude writes goes on as it wrote it. The gate still looks.
        case unswapped
        /// The same, and the gate sees nothing.
        case blind
    }

    var ask: String
    var notes: [String]
    var details: [(label: String, value: String)]
    var pairs: [Pair]
    var fault: Fault?
    private let turns = Count()

    init(ask: String, notes: [String], details: [(label: String, value: String)], pairs: [Pair], fault: Fault? = nil) {
        (self.ask, self.notes, self.details, self.fault) = (ask, notes, details, fault)
        self.pairs = pairs.sorted { $0.real.count > $1.real.count }
    }

    func told() async throws -> String {
        var parts = [ask]
        if !notes.isEmpty { parts.append("What's known:\n" + notes.map { "- \($0)" }.joined(separator: "\n")) }
        if !details.isEmpty { parts.append("Details, for where the site asks:\n" + details.map { "- \($0.label): \($0.value)" }.joined(separator: "\n")) }
        return hidden(parts.joined(separator: "\n\n"))
    }

    func shown(_ page: Page) async throws -> Page {
        let isForgotten = await turns.next() == 2 && fault == .forgets, hide = { (words: String) in isForgotten ? words : hidden(words) }
        var page = page, number = 0
        page.title = hide(page.title)
        page.lines = page.lines.map { line in
            var line = line
            line.words = hide(line.words)
            line.question = line.question.map(hide)
            line.holds = line.holds.map(hide)
            if [.link, .button, .box, .tick, .choice].contains(line.kind) { number += 1; line.number = number }
            return line
        }
        return page
    }

    func real(_ words: String, for line: Line?) async throws -> String {
        [.unswapped, .blind].contains(fault) ? words : Self.swapped(words, pairs.map { ($0.madeUp, $0.real) })
    }

    func madeUp(in sent: String) -> [String] {
        guard fault != .blind else { return [] }
        let plain = (sent.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? sent).lowercased()
        return pairs.map(\.madeUp).filter { plain.contains($0.lowercased()) }
    }

    var secrets: Record.Secrets {
        func words(_ its: KeyPath<Pair, String>) -> [String] {
            var seen = Set<String>()
            return pairs.flatMap { pair in [pair[keyPath: its]] + (pair.isName ? pair[keyPath: its].split(whereSeparator: { !$0.isLetter }).map(String.init).filter { $0.count > 3 } : []) }.filter { seen.insert($0).inserted }
        }
        return Record.Secrets(real: words(\.real), madeUp: words(\.madeUp))
    }

    private func hidden(_ words: String) -> String { Self.swapped(words, pairs.map { ($0.real, $0.madeUp) }) }

    /// Every whole word or run of words of the table's one side for the other's, in one go, so none is swapped twice.
    private static func swapped(_ words: String, _ table: [(String, String)]) -> String {
        let table = table.sorted { $0.0.count > $1.0.count }
        let any = table.map { NSRegularExpression.escapedPattern(for: $0.0) }.joined(separator: "|")
        guard !any.isEmpty, let finder = try? NSRegularExpression(pattern: "(?<![\\p{L}\\p{N}])(?:\(any))(?![\\p{L}\\p{N}])", options: .caseInsensitive) else { return words }
        var result = "", at = words.startIndex
        for match in finder.matches(in: words, range: NSRange(words.startIndex..., in: words)) {
            guard let range = Range(match.range, in: words), let other = table.first(where: { $0.0.caseInsensitiveCompare(words[range]) == .orderedSame })?.1 else { continue }
            result += words[at..<range.lowerBound] + other
            at = range.upperBound
        }
        return result + words[at...]
    }

    private actor Count {
        private var count = 0
        func next() -> Int { count += 1; return count }
    }
}

/// Invented people for the errands run so far. The kit's scenarios name no more than a first name, so the rest is made up here.
enum People {
    typealias Its = (details: [(mark: String, label: String, value: String)], pairs: [FixedKey.Pair])

    static let of: [String: Its] = [
        "chimewell-a1": ([], [
            .init(real: "Hettie Calloway", madeUp: "Robin Ashdown", isName: true), .init(real: "Henrietta Calloway", madeUp: "Rosalind Ashdown", isName: true),
            .init(real: "Morwen Dunmore", madeUp: "Tamsin Whitlock", isName: true), .init(real: "Hettie", madeUp: "Robin", isName: true),
            .init(real: "our engagement", madeUp: "our house move"),
        ]),
        "badger-workshops-a1": ([("name", "Full name", "Oskar Lindqvist"), ("email", "Email", "oskar.lindqvist@post.example")], [
            .init(real: "Oskar Lindqvist", madeUp: "Felix Brandt", isName: true), .init(real: "Oskar", madeUp: "Felix", isName: true),
            .init(real: "oskar.lindqvist@post.example", madeUp: "felix.brandt@mail.example"), .init(real: "arthritis in his hips", madeUp: "an old back injury"),
        ]),
    ]
}

/// The person's stand-in: writes down what the sheet would show, and says yes, or no when told to.
@MainActor
final class Stand: Approving {
    private let agrees: Bool
    init(agrees: Bool) { self.agrees = agrees }

    func says(_ sheet: Sheet) async throws -> Bool {
        print("The person sees, before \"\(sheet.press)\" at \(sheet.site):\n" + sheet.lines.map { "    \($0)" }.joined(separator: "\n") + "\n  and says \(agrees ? "yes" : "no")")
        return agrees
    }
}

/// Claude's stand-in, for a run that costs no request: it does the lines of a file in order, by the words it finds in what it's
/// told and nothing else. A line is `press Words`, `choose Words`, `final Words`, `write Box = words`, `back` or `done words`.
@MainActor
final class Scripted: Doing {
    struct Lost: Error, CustomStringConvertible { var description: String }
    private var left: [Substring]
    init(_ script: String) { left = script.split(separator: "\n").filter { !$0.hasPrefix("#") } }

    func answer(_ asking: Asking, turn: Int) async throws -> Answer {
        guard let line = left.first else { return Answer(note: "nothing left", done: "The script is over.") }
        left.removeFirst()
        let verb = String(line.prefix { $0 != " " }), rest = line.dropFirst(verb.count).trimmingCharacters(in: .whitespaces)
        if verb == "done" { return Answer(note: "over", done: rest) }
        guard let kind = Answer.Step.Kind(rawValue: verb) else { throw Lost(description: "no such step: \(verb)") }
        if kind == .back { return Answer(steps: [Answer.Step(.back)], note: "back") }
        let parts = kind == .write ? rest.split(separator: " = ", maxSplits: 1).map(String.init) : [rest]
        let page = asking.words.components(separatedBy: "The page now:\n").last ?? ""
        guard let number = page.split(separator: "\n").lazy.compactMap({ row -> Int? in
            guard let match = row.wholeMatch(of: /\[(\d+)\] (?:link|button|box|tick box|answer): (.*)/), match.2.hasPrefix(parts[0]) else { return nil }
            return Int(match.1)
        }).first else { throw Lost(description: "nothing on the page is called \"\(parts[0])\"") }
        return Answer(steps: [Answer.Step(kind, number, words: kind == .write ? parts.last : nil)], note: "\(verb) \(parts[0])")
    }
}
