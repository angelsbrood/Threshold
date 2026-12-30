import Errands
import Foundation
import Mask

/// The key's stand-in until the real one lands: a fixed table for one invented person, both ways. It learns nothing.
struct FixedKey: DecoyMasking, Reminding {
    struct Pair: Sendable {
        var real: String, madeUp: String
        /// Whether each of its words gives the person away by itself, as a name's do.
        var isName = false
        /// Whether the site has both words, so each stands for the other and neither says anything by itself.
        var isExchange = false
    }
    /// A fault planted in it, to see a check fail.
    enum Fault: String, Sendable, CaseIterable {
        /// The errand's second page is shown as it is.
        case forgets
        /// The errand is told without what the person noted.
        case untold
        /// What Claude writes goes on as it wrote it. The gate still looks.
        case unswapped
        /// The same, and the gate sees nothing.
        case blind
        /// What the person says while the errand is under way is told as they said it.
        case blurts
    }

    var ask: String
    var notes: [String]
    var details: [(label: String, value: String)]
    var pairs: [Pair]
    var fault: Fault?
    private let turns = Count()

    init(ask: String, notes: [String], details: [(label: String, value: String)], pairs: [Pair], fault: Fault? = nil) {
        (self.ask, self.notes, self.details, self.fault) = (ask, notes, details, fault)
        self.pairs = (pairs + pairs.filter(\.isExchange).map { Pair(real: $0.madeUp, madeUp: $0.real, isExchange: true) }).sorted { $0.real.count > $1.real.count }
    }

    func told() async throws -> String {
        var parts = [ask]
        if !notes.isEmpty, fault != .untold { parts.append("What's known:\n" + notes.map { "- \($0)" }.joined(separator: "\n")) }
        if !details.isEmpty { parts.append("The person's details, for a box that asks:\n" + details.map { "\($0.label): \($0.value)" }.joined(separator: "\n")) }
        return hidden(parts.joined(separator: "\n\n"))
    }

    func told(_ words: String) async throws -> String { fault == .blurts ? words : hidden(words) }
    func reminder(of note: String, for page: Page) async throws -> Reminder? { Reminder(words: try await told(note)) }

    func decoy(_ page: Page) async throws -> Page {
        var key = self
        key.pairs.removeAll(where: \.isExchange)
        return try await key.shown(page)
    }

    func shown(_ page: Page) async throws -> Page {
        let isForgotten = await turns.next() == 3 && fault == .forgets, hide = { (words: String) in isForgotten ? words : hidden(words) }
        var page = page, number = 0
        page.title = hide(page.title)
        // Two answers that stand for each other change places, so that the page still reads as it does to anybody.
        for pair in pairs where pair.isExchange && !isForgotten && pair.real < pair.madeUp {
            if let one = page.lines.firstIndex(where: { $0.words.caseInsensitiveCompare(pair.real) == .orderedSame }), let other = page.lines.firstIndex(where: { $0.words.caseInsensitiveCompare(pair.madeUp) == .orderedSame }) { page.lines.swapAt(one, other) }
        }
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
        return pairs.filter { !$0.isExchange }.map(\.madeUp).filter { plain.contains($0.lowercased()) }
    }

    var secrets: Record.Secrets {
        func words(_ its: KeyPath<Pair, String>) -> [String] {
            var all: [String] = []
            for pair in pairs where !pair.isExchange {
                let whole = pair[keyPath: its]
                all.append(whole)
                if pair.isName { all += whole.split { !$0.isLetter }.map(String.init).filter { $0.count > 3 } }
            }
            return Array(Set(all)).sorted()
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
            result += words[at..<range.lowerBound] + (words[range].first!.isUppercase ? other.prefix(1).uppercased() + other.dropFirst() : other)
            at = range.upperBound
        }
        return result + words[at...]
    }

    private actor Count {
        private var count = 0
        func next() -> Int { count += 1; return count }
    }
}

/// The person's stand-in: writes down what the sheet would show, and says yes, or no when told to. Without a `person` who knows better it says no
/// wherever home's last look has put a line on the sheet. Asked something, `person` answers as
/// somebody would; without a model at home it's by the words of what the scenario wants, and by nothing where that has no answer.
@MainActor
final class Stand: Approving {
    private let agrees: Bool, code: String, thinks: Duration, wants: [(label: String, value: String)], person: Person?, log: URL?
    /// Whether the person has been asked since the last press.
    var wasAsked = false
    /// `log`: what `person` said and from what, a line each.
    init(agrees: Bool, code: String, thinks: Duration, wants: [(label: String, value: String)] = [], person: Person? = nil, log: URL? = nil) { (self.agrees, self.code, self.thinks, self.wants, self.person, self.log) = (agrees, code, thinks, wants, person, log) }

    func answers(_ inquiry: Inquiry) async throws -> Reply? {
        let said = await person?.says(to: inquiry.words, among: inquiry.choices), reply = said.map(\.reply) ?? Self.reply(to: inquiry, wants)
        try said.map(keep)
        print("The person is asked: \(inquiry.words)\n" + inquiry.choices.map { "    \($0)\n" }.joined() + "  and says \(reply.map { "\($0)" } ?? "nothing")")
        return reply
    }

    private func keep(_ said: Person.Said) throws { if let log { try (((try? Data(contentsOf: log)) ?? Data()) + JSONEncoder().encode(said) + Data("\n".utf8)).write(to: log) } }

    /// The one choice that has the most of what's wanted in it; without choices, what's wanted under the name the question uses.
    static func reply(to inquiry: Inquiry, _ wants: [(label: String, value: String)]) -> Reply? {
        func words(_ text: String) -> Set<String> { Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 2 }) }
        func best(_ scores: [Int]) -> Int? { scores.max().flatMap { most in most > 0 && scores.count { $0 == most } == 1 ? scores.firstIndex(of: most) : nil } }
        if !inquiry.choices.isEmpty {
            return best(inquiry.choices.map { choice in wants.filter { Count.holds($0.value, choice) }.map(\.value.count).reduce(0, +) }).map(Reply.choice)
        }
        let asked = words(inquiry.words)
        return best(wants.map { words($0.label).intersection(asked).count }).map { .words("\(wants[$0].label): \(wants[$0].value)") }
    }

    func says(_ sheet: Sheet) async throws -> Bool {
        wasAsked = true
        try await Task.sleep(for: thinks)
        let said = person?.agrees(to: sheet), says = agrees && (said.map { $0.reply == .choice(0) } ?? (sheet.noted == nil))
        try said.map(keep)
        print("The person sees, before \"\(sheet.press)\" at \(sheet.site)\(sheet.pays.map { ", paid by \($0)" } ?? ""):\n" + sheet.lines.map { "    \($0)" }.joined(separator: "\n") + (sheet.noted ?? []).map { "\n  ! \($0)" }.joined() + "\n  and says \(says ? "yes" : "no")")
        return says
    }
    func code(from site: String) async throws -> String? { agrees ? code : nil }
}

/// Claude's stand-in, for a run that costs no request: it does the lines of a file in order, by the words it finds in what it's
/// told and nothing else. A line is `press Words`, `send Words` (a press it says can't be undone), `choose Words`, `write Box = words`, `back` or `done words`.
/// `ask Question = Words | Words` asks the person, with what they can choose from. `pick Words = whom it's wrong for; whom else | Words`
/// has home pick. `look Words` asks for a picture, and `pause` lets two seconds pass. A `@9` at the end means the ninth called so.
@MainActor
final class Scripted: Doing {
    struct Lost: Error, CustomStringConvertible { var description: String }
    private var left: [Substring]
    init(_ script: String) { left = script.split(separator: "\n").filter { !$0.hasPrefix("#") } }

    func answer(_ asking: Asking, turn: Int) async throws -> Answer {
        guard let line = left.first else { return Answer(note: "nothing left", done: "The script is over.") }
        left.removeFirst()
        let verb = String(line.prefix { $0 != " " }), rest = line.dropFirst(verb.count).trimmingCharacters(in: .whitespaces)
        if verb == "pause" {
            try await Task.sleep(for: .seconds(2))
            return try await answer(asking, turn: turn)
        }
        if verb == "done" { return Answer(note: "over", done: rest) }
        if verb == "ask" {
            let parts = rest.components(separatedBy: " = "), among = parts.count > 1 ? try parts[1].components(separatedBy: " | ").map { try number(of: $0, 1, in: asking) } : nil
            return Answer(note: "ask", ask: parts[0], among: among)
        }
        if verb == "pick" {
            let things = try rest.components(separatedBy: " | ").map { one in
                let parts = one.components(separatedBy: " = ")
                return Answer.Thing(try number(of: parts[0], 1, in: asking), wrongFor: parts.dropFirst().flatMap { $0.components(separatedBy: "; ") })
            }
            return Answer(steps: [.init(.pick, order: things)], note: "pick")
        }
        guard let kind = verb == "send" ? .press : Answer.Step.Kind(rawValue: verb) else { throw Lost(description: "no such step: \(verb)") }
        if kind == .back { return Answer(steps: [Answer.Step(.back)], note: "back") }
        var parts = kind == .write ? rest.split(separator: " = ", maxSplits: 1).map(String.init) : [rest]
        var nth = 1
        if let at = parts[0].wholeMatch(of: /(.*)@(\d+)/) { (parts[0], nth) = (String(at.1), Int(at.2) ?? 1) }
        return Answer(steps: [Answer.Step(kind, try number(of: parts[0], nth, in: asking), words: kind == .write ? parts.last : nil, canUndo: verb == "send" ? false : nil)], note: "\(verb) \(parts[0])")
    }

    /// The number of the `nth` thing on the page whose words begin so, or have it somewhere: "…1.6 (2018)", where what comes before is swapped.
    private func number(of words: String, _ nth: Int, in asking: Asking) throws -> Int {
        let page = asking.words.components(separatedBy: "The page now:\n").last ?? ""
        guard let number = page.split(separator: "\n").compactMap({ row -> Int? in
            guard let match = row.wholeMatch(of: /\[(\d+)\] (?:link|button|box|tick box|answer): (.*)/), match.2.hasPrefix(words) || words.hasPrefix("…") && match.2.contains(words.dropFirst()) else { return nil }
            return Int(match.1)
        }).dropFirst(nth - 1).first else { throw Lost(description: "nothing on the page is called \"\(words)\"") }
        return number
    }
}
