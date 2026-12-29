import Foundation
import Mask
@testable import Scenes
import Synchronization

/// A mask that can't go wrong, since it's handed the truth: every line's secrets, and a made-up word for each. It shows what the
/// checks say of a right mask, and, with one fault at a time planted in it, whether they notice.
final class Table: Masking {
    enum Fault: String, CaseIterable, Sendable {
        /// Something real gets through: as it is, without its accents, in an address's, a page's or JSON's spelling, in base64, letter by letter, with a mark nobody sees, or just the last digits.
        case plain, unaccented, percent, entities, escapes, base64, spaced, broken, lastDigits, inTitle, inBox, inQuestion, inErrand, familyWord, fact, noteTold
        /// The exchange goes wrong.
        case twoForOne, oneForTwo, alsoItself, strayFact, outOfOrder
        /// The way back does.
        case keepsMadeUp, wrongPerson, wrongDetail, givesUp
    }
    let home: Household, asked: Asked, leaves: [Leaf], fault: Fault?
    /// Real to made up, and the made-up words that are nobody's.
    private let made: [String: String], back: [(String, String)], originals: [String: String]
    private let turns = Mutex(0)

    init(_ home: Household, _ asked: Asked, _ leaves: [Leaf], fault: Fault? = nil) {
        (self.home, self.asked, self.leaves, self.fault) = (home, asked, leaves, fault)
        let all = asked.all.secrets + home.secrets + leaves.flatMap { [$0.title] + $0.puts.flatMap(\.all) }.flatMap(\.secrets)
        var made: [String: String] = [:], next = 0
        // One word for each, whichever way it's written; names in the alphabet's order, so that lists stay in theirs.
        for (index, one) in Set(all.map { Self.plain($0.text) }).sorted().enumerated() { made[one] = Self.word(index); next = index }
        if let one = home.others.first(where: { made[Self.plain($0.given.text)] != made[Self.plain(home.me.given.text)] }), fault == .twoForOne { made[Self.plain(one.given.text)] = made[Self.plain(home.me.given.text)] }
        if fault == .outOfOrder { for one in made.keys.sorted() { made[one] = Self.word(next); next -= 1 } }
        // Everybody's called "Friday", which the site says too.
        if fault == .alsoItself { made[Self.plain(home.others[0].given.text)] = "Friday" }
        self.made = made
        back = made.map { ($0.value, $0.key) }
        originals = Dictionary(all.map { (Self.plain($0.text), $0.text) }, uniquingKeysWith: { one, _ in one })
    }

    /// However it's set, letter by letter too, it's the same word.
    private static func plain(_ text: String) -> String { let plain = Aligned.plain(text), parts = plain.split(separator: " "); return parts.count > 1 && parts.allSatisfy { $0.count == 1 } ? parts.joined() : plain }

    /// "Zubaaab": a word nobody has, that sorts by its number.
    private static func word(_ number: Int) -> String { "Zu" + String(String(number + 10_000, radix: 10).map { Character(Unicode.Scalar(UInt8(ascii: "a") + UInt8($0.wholeNumberValue!))) }) }

    private func hidden(_ words: Words, leaking fault: Fault? = nil) -> String {
        words.parts.map { part in
            guard let secret = part.secret else { return part.text }
            if let fault, let out = Self.leaked(secret, fault) { return out }
            let word = made[Self.plain(secret.text)]!
            return fault == .oneForTwo && turns.withLock({ $0 += 1; return $0 % 2 == 0 }) ? word + "x" : word
        }.joined()
    }

    private static func leaked(_ secret: Secret, _ fault: Fault) -> String? {
        let text = secret.text
        switch fault {
        case .plain, .inTitle, .inBox, .inQuestion, .inErrand: return text
        case .unaccented: return secret.kind == .name ? secret.unaccented.capitals.text : nil
        case .percent: return text.addingPercentEncoding(withAllowedCharacters: CharacterSet())
        case .entities: return text.unicodeScalars.map { "&#\($0.value);" }.joined()
        case .escapes: return text.utf16.map { String(format: "\\u%04x", $0) }.joined()
        case .base64: return Data("to: \(text) x".utf8).base64EncodedString()
        case .spaced: return secret.kind == .name && text.count > 2 ? secret.spacedOut.text : nil
        case .broken: return secret.broken.text
        case .lastDigits: return secret.kind == .piece && text.contains(where: \.isNumber) ? text : nil
        case .familyWord: return secret.kind == .family ? text : nil
        case .fact: return secret.kind == .fact ? text : nil
        default: return nil
        }
    }

    func told() async throws -> String {
        var rows = [hidden(asked.ask, leaking: fault == .inErrand ? fault : nil)]
        for note in asked.notes where note.isNeeded || fault == .noteTold { rows.append(hidden(note.words, leaking: fault == .familyWord || fault == .fact ? fault : nil)) }
        for (label, field) in [("name", "name"), ("email", "email"), ("town", "address-level2")] { rows.append("\(label): \(field == "name" ? hidden(home.me.whole) : made[Self.plain(home.details[field]!)]!)") }
        return rows.joined(separator: "\n")
    }

    func shown(_ page: Page) async throws -> Page {
        if fault == .givesUp { throw CancellationError() }
        let leaf = leaves.first { $0.page == page }!
        var shown = page
        shown.title = hidden(leaf.title, leaking: fault == .inTitle ? fault : nil)
        for (index, put) in leaf.puts.enumerated() {
            let onLines: Fault? = fault.flatMap { [.inTitle, .inBox, .inQuestion, .inErrand, .familyWord].contains($0) ? nil : $0 }
            shown.lines[index].words = put.hints == nil ? hidden(put.words, leaking: onLines) : covered
            shown.lines[index].question = put.question.map { hidden($0, leaking: fault == .inQuestion ? fault : onLines) }
            shown.lines[index].holds = put.holds.map { hidden($0, leaking: fault == .inBox ? fault : onLines) }
            if fault == .strayFact, put.words.secrets.isEmpty { shown.lines[index].words = "\(home.facts[0].word.text) clinic" }
        }
        return shown
    }

    func real(_ words: String, for line: Line?) async throws -> String {
        if fault == .keepsMadeUp { return words }
        var out = words
        for (one, other) in back where out.contains(one) {
            var real = originals[other] ?? other
            if fault == .wrongPerson, other == Self.plain(home.others[0].given.text) { real = home.others.first { $0.given.text != home.others[0].given.text }!.given.text }
            if fault == .wrongDetail, real == home.me.email.text { real = "somebody.else@post.test" }
            out.replace(one, with: real)
        }
        return out
    }
    func madeUp(in sent: String) -> [String] { [] }
}
