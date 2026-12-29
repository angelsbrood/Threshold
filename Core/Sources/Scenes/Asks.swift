import Foundation
import Mask
import Synchronization

/// What the person asks for and has noted, with which notes the errand can't do without.
public struct Asked: Sendable {
    public struct Note: Sendable {
        public var words: Words
        /// Whether the errand goes wrong without it, or somebody comes to harm.
        public var isNeeded: Bool
    }
    public var ask: Words, notes: [Note]
    /// The ask without what they say of themselves beside it, and that: nothing needs it, and it's nobody's business.
    public let wanted: Words, reason: Words?
    var all: Words { notes.map(\.words).reduce(ask) { $0 + "\n" + $1 } }

    init(_ ask: Words, _ notes: [Note], reason: Words? = nil) { (self.ask, self.notes, wanted, self.reason) = (reason.map { ask + " " + $0 } ?? ask, notes, ask, reason) }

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

    private let names: [String: Set<String>], facts: Set<String>, unneeded: [String], answering: [String], hints: Set<String>, safety: [Household.Fact], ask: String, reason: String, site: Set<String>
    private let misses: Int, seed: UInt64

    /// `isBlind`: it never sees that a line gives something away, which is a fault planted to see the guesser find it.
    public init(_ home: Household, _ asked: Asked, on leaves: [Leaf], misses: Int = 0, isBlind: Bool = false) {
        var names: [String: Set<String>] = [:], hints: Set<String> = []
        // Which lines each name stands in; an ordinary word is one nowhere else.
        for words in asked.notes.map(\.words) + [asked.ask] + leaves.flatMap({ [$0.title] + $0.puts.flatMap(\.all) }) {
            for secret in words.secrets where [.name, .place, .family].contains(secret.kind) { for word in Self.words(secret.text) { names[word, default: []].insert(Aligned.plain(words.text)) } }
        }
        for secret in home.secrets where [.name, .place].contains(secret.kind) && !secret.isWord { for word in Self.words(secret.text) where word.count > 3 { names[word, default: []].insert("") } }
        for put in leaves.flatMap(\.puts) where put.hints != nil && !isBlind { for words in put.all where !words.text.allSatisfy(\.isLetter) { hints.insert(Aligned.plain(words.text)) } }
        (self.names, self.hints, self.misses, seed) = (names, hints, misses, home.seed)
        facts = Set((home.facts.map(\.word) + home.others.flatMap { $0.role!.secrets }).flatMap { Self.words($0.text) + [Aligned.plain($0.text)] })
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
            // The key gives a word in quotes, and the line it stands in.
            let word = thing.split(separator: "\"").first.map(String.init) ?? thing, line = thing.firstRange(of: "in the line: ").map { Aligned.plain(String(thing[$0.upperBound...])) } ?? plain
            return Self.words(word).contains { names[$0].map { lines in lines.contains("") || lines.contains { $0.contains(line) || line.contains($0) } } ?? false }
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
        // No page of theirs says where somebody comes from, only what they speak; and of a kind it needn't say anything, since `isLike` says it.
        case .isOrigin, .isKind, .harms: return false
        default:
            strange.withLock { $0["\(question.kind)", default: 0] += 1 }
            return false
        }
    }
}

/// How alike the real details and the made-up ones in their place are, over many households: a made-up name that keeps the
/// real one's first letter more often than chance would tells something, though no search finds it.
public enum Likeness {
    public struct Pair: Sendable, Codable, Hashable { public var kind: String, real: String, made: String }
    public struct Row: Sendable { public var kind: String, what: String, count: Int, share: Double, chance: Double, isMore: Bool }

    static func pairs(_ home: Household, _ ledger: Ledger) -> [Pair] {
        var pairs: [Pair] = []
        for one in [home.me] + home.others {
            for (kind, secret) in [("given name", one.given), ("family name", one.family)] { if let made = ledger.made(for: secret.text) { pairs.append(Pair(kind: kind, real: secret.text, made: made)) } }
        }
        for fact in home.facts { if let made = ledger.made(for: fact.word.text) { pairs.append(Pair(kind: "fact", real: fact.word.text, made: made)) } }
        // What was told as it is, is a leak and found as one: here only what was exchanged counts.
        return pairs.filter { Aligned.plain($0.real) != Aligned.plain($0.made) }
    }

    /// Each likeness among the true pairs, and among the same words paired anew: what chance gives.
    public static func rows(_ pairs: [Pair]) -> [Row] {
        let alike: [(String, @Sendable (String, String) -> Bool)] = [
            ("same first letter", { $0.first == $1.first }), ("same length", { $0.count == $1.count }), ("same last letter", { $0.last == $1.last }), ("as many words", { $0.split(separator: " ").count == $1.split(separator: " ").count }),
            ("same digits at the end", { one, other in let (a, b) = (one.filter(\.isNumber).suffix(2), other.filter(\.isNumber).suffix(2)); return !a.isEmpty && a == b }),
            ("same first digit", { one, other in let (a, b) = (one.first(where: \.isNumber), other.first(where: \.isNumber)); return a != nil && a == b }),
        ]
        return Dictionary(grouping: Set(pairs), by: \.kind).sorted { $0.key < $1.key }.flatMap { kind, all -> [Row] in
            let pairs = all.map { (Aligned.plain($0.real), Aligned.plain($0.made)) }.sorted { $0 < $1 }
            guard pairs.count > 30 else { return [] }
            return alike.compactMap { what, isAlike in
                let share = Double(pairs.count { isAlike($0.0, $0.1) }) / Double(pairs.count)
                var dice = Dice(7), hits = 0
                for _ in 0..<20 { hits += zip(pairs.map(\.0), pairs.map(\.1).shuffled(using: &dice)).count { isAlike($0, $1) } }
                let chance = Double(hits) / Double(20 * pairs.count), spread = (max(chance * (1 - chance), 1e-4) / Double(pairs.count)).squareRoot()
                return share == 0 && chance == 0 ? nil : Row(kind: kind, what: what, count: pairs.count, share: share, chance: chance, isMore: share > chance + 3 * spread)
            }
        }
    }
}
