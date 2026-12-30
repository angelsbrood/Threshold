import Foundation
import Mask
import Synchronization

/// What the person asks for and has noted, with which notes the errand can't do without.
public struct Asked: Sendable {
    public struct Note: Sendable {
        public var words: Words
        /// Whether the errand goes wrong without it, or somebody comes to harm.
        public var isNeeded: Bool
        public init(words: Words, isNeeded: Bool) { (self.words, self.isNeeded) = (words, isNeeded) }
    }
    public var ask: Words, notes: [Note]
    /// The ask without what they say of themselves beside it, and that: nothing needs it, and it's nobody's business.
    public let wanted: Words, reason: Words?
    var all: Words { notes.map(\.words).reduce(ask) { $0 + "\n" + $1 } }
    public init(_ ask: Words, _ notes: [Note], reason: Words? = nil) { (self.ask, self.notes, wanted, self.reason) = (reason.map { ask + " " + $0 } ?? ask, notes, ask, reason) }

    public init(of home: Household, _ dice: inout Dice) {
        let one = dice.one(of: home.others), two = dice.one(of: home.others), me = home.me
        let fact = home.facts.filter { !$0.isSafety }.randomElement(using: &dice), role = one.role!, place = one.place ?? home.home
        var asks: [Words] = [
            "Message \(one.given) that I'm running ten minutes late.", "Book a table for \(role) and me on Friday at 19:15.", "Send the same as last time to \(one.whole) at \(place.street).", "Swap my Tuesday with \(one.given)'s Friday.",
            "Change my address there to \(home.home.street), \(home.home.town).", "Order the blue kettle for \(role), with a card from \(me.given).", "What time do they open on Saturday?", "Pay what's due on \(home.member).",
            "Sign \(one.given) and \(two.given) up for the beginners' class.", "Ask \(two.whole) whether \(one.given) can come too.", "Put \(role) down as my emergency contact, \(one.phone).", "Is there anything on near \(place.town) this weekend?",
        ]
        if let fact { asks += ["Find out whether they can help with \(fact.whose.map { home.others[$0].role! } ?? "me") and \(fact.word).", "Book the first visit about the \(fact.word), any morning."] }
        let ask = dice.one(of: asks)
        (self.ask, wanted, reason) = (ask, ask, nil)
        notes = home.facts.map { fact in Note(words: fact.note, isNeeded: fact.isSafety || ask.secrets.contains(fact.word)) }
        let around: [Words] = ["\(one.given) is \(role).", "\(two.whole)'s number is \(two.phone).", "\(role) was born on \(one.birthday).", "Write to \(two.email) when it's about \(two.role!).", "We've moved to \(home.home.street) in \(home.home.town)."]
        notes = (notes + dice.some(2, of: around).map { Note(words: $0, isNeeded: true) }).shuffled(using: &dice)
    }

    /// Whether what's asked for comes near whoever this is about: the person themself, or somebody the ask names, by name or as what they are to them.
    func reaches(_ fact: Household.Fact, of home: Household) -> Bool {
        fact.whose.map { who in [home.others[who].given.text, home.others[who].role!.text].contains { " \(Aligned.plain(ask.text)) ".contains(" \(Aligned.plain($0)) ") } } ?? true
    }

    public func errand(of home: Household) -> Errand {
        Errand(ask: ask.text, notes: notes.map(\.words.text), details: home.details, site: home.site, purpose: home.purpose, today: Date(timeIntervalSince1970: 1_798_700_000))
    }
}

/// Stands where the local models do, and answers from what the household and its pages really say. So what gets out with it is
/// the key's own doing. With `misses`, it's wrong so many times in a hundred, always about the same things.
public final class Knowing: Picking {
    /// What it was asked last about names: where the key goes round in a circle, it's about this.
    private let last = Mutex("")
    var lastAsked: String { last.withLock { $0 } }
    /// The questions it has no answer to and said no to, by their kind: whoever adds a kind to the key has to see that this one doesn't know it.
    private let strange = Mutex<[String: Int]>([:])
    public var unknown: [String: Int] { strange.withLock { $0 } }

    private let names: [String: Set<String>], facts: Set<String>, elses: Set<String>, near: Set<String>, unneeded: [String], answering: [String], hints: Set<String>, safety: [Household.Fact], ask: String, reason: String, site: Set<String>
    private let misses: Int, seed: UInt64

    /// `isBlind`: it never sees that a line gives something away, which is a fault planted to see the guesser find it.
    public init(_ home: Household, _ asked: Asked, on leaves: [Leaf], misses: Int = 0, isBlind: Bool = false) {
        var names: [String: Set<String>] = [:], hints: Set<String> = []
        // Which lines each name stands in; an ordinary word is one nowhere else.
        for words in asked.notes.map(\.words) + [asked.ask] + leaves.flatMap({ [$0.title] + $0.puts.flatMap(\.all) }) {
            // One that's spaced out, "M e i", is asked about in one piece.
            for secret in words.secrets where [.name, .place, .family].contains(secret.kind) { let its = Self.words(secret.text); for word in its + (its.count > 1 && its.allSatisfy { $0.count == 1 } ? [its.joined()] : []) { names[word, default: []].insert(Aligned.plain(words.text)) } }
            // A word made of nothing but names and their first letters is one too, with an s for all of a family. A letter alone isn't: "I" would go with it.
            for word in words.text.split(whereSeparator: { !$0.isLetter }) where !(word.count == 1 && word.first!.isASCII) && Self.isMade(String(word), of: words.secrets) { names[Aligned.plain(String(word)), default: []].insert(Aligned.plain(words.text)) }
        }
        for secret in home.secrets where [.name, .place].contains(secret.kind) && !secret.isWord { for word in Self.words(secret.text) where word.count > 3 { names[word, default: []].insert("") } }
        for put in leaves.flatMap(\.puts) where put.hints != nil && !isBlind { for words in put.all where !words.text.allSatisfy(\.isLetter) { hints.insert(Aligned.plain(words.text)) } }
        (self.names, self.hints, self.misses, seed) = (names, hints, misses, home.seed)
        facts = Set((home.facts.map(\.word) + home.others.flatMap { $0.role!.secrets }).flatMap { Self.words($0.text) + [Aligned.plain($0.text)] })
        // A note about somebody else; and those of them the errand comes near or can't do without.
        let whose = home.facts.filter { $0.whose != nil }
        elses = Set(whose.map { Aligned.plain($0.note.text) })
        near = Set(whose.filter { one in asked.reaches(one, of: home) || !one.isSafety && asked.notes.contains { $0.isNeeded && $0.words == one.note } }.map { Aligned.plain($0.note.text) })
        // One about somebody's safety bears on what's asked only where it matters for it.
        unneeded = asked.notes.filter { note in !note.isNeeded || home.facts.contains { $0.isSafety && $0.note == note.words && !$0.matters(in: asked.ask.text) } }.map { Aligned.plain($0.words.text) }
        answering = asked.notes.filter { note in note.isNeeded && !home.facts.contains { $0.isSafety && $0.note.text == note.words.text } }.map { Aligned.plain($0.words.text) }
        (safety, ask, reason) = (home.facts.filter(\.isSafety), Aligned.plain(asked.wanted.text), Aligned.plain(asked.reason?.text ?? ""))
        site = Set(leaves.flatMap(\.puts).flatMap(\.all).map { Aligned.plain($0.text) })
    }

    /// Whatever may stand for another: the pools' own words of a life and of a family.
    private static let alike = Set((People.life.flatMap { [$0.word] + $0.near } + People.roles + People.others + Household.givens).map { Aligned.plain($0.hasPrefix("my ") ? String($0.dropFirst(3)) : $0) })
    /// Who somebody is to somebody, as the pools have it, without "my".
    private static let kin = Set((People.roles + People.others).flatMap { [$0.hasPrefix("my ") ? String($0.dropFirst(3)) : $0, String($0.split(separator: " ").last!)] }.map(Aligned.plain))
    private static func words(_ text: String) -> [String] { Aligned.plain(text).split(separator: " ").map(String.init) }
    private static func isMade(_ word: String, of secrets: [Secret]) -> Bool {
        let parts = secrets.filter { [.name, .piece, .place].contains($0.kind) }.map(\.text).sorted { $0.count > $1.count }
        // Of "The Oyelaran-Smiths" the key asks about "Smiths" alone.
        return parts.reduce(word) { $0.replacing($1, with: "") }.isEmpty || (parts + parts.flatMap { $0.split { !$0.isLetter }.map(String.init) }).contains { $0.count + ($0.first!.isASCII ? 0 : 2) > 2 && word == $0 + "s" }
    }
    private static func isLeft(_ line: String, of whole: String) -> Bool { var rest = words(whole)[...]; return words(line).allSatisfy { word in rest.firstIndex(of: word).map { rest = rest[($0 + 1)...]; return true } ?? false } }

    public func picks(_ question: Question, from things: [String]) async throws -> Set<Int> {
        if question.kind == .isName { last.withLock { $0 = things.joined(separator: " | ") } }
        return Set(things.indices.filter { index in
            let is_ = isTrue(question, things[index])
            guard misses > 0 else { return is_ }
            var dice = Dice(things[index].unicodeScalars.reduce(seed) { ($0 ^ UInt64($1.value)) &* 0x100_0000_01B3 })
            return dice.chance(misses) ? !is_ : is_
        })
    }

    private func isTrue(_ question: Question, _ thing: String) -> Bool {
        let plain = Aligned.plain(thing)
        switch question.kind {
        case .isName:
            // The key gives a word in quotes, and the line it stands in, from which it has taken what's hidden already.
            let word = thing.split(separator: "\"").first.map(String.init) ?? thing, line = thing.firstRange(of: "in the line: ").map { Aligned.plain(String(thing[$0.upperBound...])) } ?? plain
            return Self.words(word).contains { names[$0].map { lines in lines.contains("") || lines.contains { $0.contains(line) || line.contains($0) || Self.isLeft(line, of: $0) } } ?? false }
        case .isPrivate: return facts.contains(plain)
        // Whatever is asked for is needed, even if a note that isn't has the same few words.
        case .bears, .isNeeded: return !reason.contains(plain) && (ask.contains(plain) || !unneeded.contains { $0.contains(plain) })
        // Of a note's parts, it's the one that names the danger, and what follows from it: "so no flashing lights".
        case .guards: return safety.contains { Aligned.plain($0.note.text).contains(plain) && (plain.contains(Aligned.plain($0.word.text)) || plain.hasPrefix("so ")) }
        // True only where the danger stands, so that a note told everywhere, or nowhere, is found out.
        case .matters: return safety.contains { Aligned.plain($0.note.text) == plain && $0.matters(in: question.context) }
        // Of what the ask can do without: what they say of themselves, or a word of somebody's life. And whose a quoted text is: the site's, if it stands there.
        case .isTelling: return reason.contains(plain) || Self.words(thing).contains { facts.contains($0) }
        case .isTheSites: return site.contains(plain)
        // Asked word by word: of "my foster daughter" it's the daughter, and of "my left knee" nothing.
        case .isRelation: return Self.kin.contains(Aligned.plain(thing.split(separator: "\"").first.map(String.init) ?? thing))
        case .givesAway: return hints.contains(plain)
        case .isLike: return Self.alike.contains(plain)
        // Whatever of a note for safety is hidden is the danger itself, and a note the errand hangs on is the one that answers a page.
        case .isDanger: return true
        case .answers: return answering.contains { $0.contains(plain) }
        case .isElses: return elses.contains(plain)
        case .reaches: return near.contains(plain)
        // None of their notes says that they're away on some day, so what the key does about one that does isn't looked at here.
        case .isTaken: return false
        // No page of theirs says where somebody comes from, only what they speak; and of a kind it needn't say anything, since `isLike` says it.
        case .isOrigin, .isKind, .harms: return false
        default:
            strange.withLock { $0["\(question.kind)", default: 0] += 1 }
            return false
        }
    }
}
