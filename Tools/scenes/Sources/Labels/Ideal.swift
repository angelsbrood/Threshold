import Foundation
import Mask
import Scenes
import Synchronization

/// Numbers for what's hidden, by which comes first.
final class Numbers: Sendable {
    private let known = Mutex<[String: Int]>([:])
    func of(_ thing: String) -> Int { known.withLock { let next = $0.count + 1; $0[thing] = $0[thing] ?? next; return $0[thing]! } }
}

/// A mask that knows the truth, in either way: what labels, or stand-ins, say with nothing done wrong. With a fault planted, it shows that the check sees it.
public struct Ideal: Masking {
    public enum Way: String, Sendable, CaseIterable { case labels, standIns }
    public enum Fault: String, Sendable, CaseIterable { case onTheList, saysItsKind, saysItsArticle, oneForEachWord, sharedByTwo, twoForOnePerson, byTheAlphabet, blackedOut }
    let home: Household, asked: Asked, leaves: [Leaf], way: Way, fault: Fault?
    /// Somebody else altogether, whose name and house stand for theirs.
    private let other: Household
    /// What stands for a private word everywhere, one for each and no other's; and back.
    private let partners: [String: String], back: [String: String]
    private let people: [Household.Person], said: [Set<String>]
    private let numbers = Numbers()

    public init(_ home: Household, _ asked: Asked, _ leaves: [Leaf], _ way: Way, fault: Fault? = nil) {
        (self.home, self.asked, self.leaves, self.way, self.fault) = (home, asked, leaves, way, fault)
        other = Household(home.seed ^ 0x5EED_0000)
        people = [home.me] + home.others
        said = people.map { one in Set(([one.given, one.family, one.handle] + (one.role?.secrets ?? [])).map { Self.plain($0.text) }) }
        var partners: [String: String] = [:], back: [String: String] = [:]
        for fact in home.facts {
            let free = (fact.near + home.facts.flatMap(\.near)).first { one in back[Self.plain(one)] == nil && !home.facts.contains { Self.plain($0.word.text) == Self.plain(one) } }!
            (partners[Self.plain(fact.word.text)], back[Self.plain(free)]) = (free, fact.word.text)
        }
        (self.partners, self.back) = (partners, back)
    }

    private static func plain(_ text: String) -> String { text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil).filter { $0.isLetter || $0.isNumber } }
    private static func like(_ word: String, _ made: String) -> String { word.first?.isUppercase == true ? made.prefix(1).uppercased() + made.dropFirst() : made }

    /// Whose name or "my sister" it is, by the words beside it too: of two called Lena, the one called Fischer. A part of a name is found where the whole isn't.
    private func whose(_ secret: Secret, beside all: [Secret]) -> Int? {
        let its = Self.plain(secret.text), exact = people.indices.filter { said[$0].contains(its) }
        let who = exact.isEmpty ? people.indices.filter { at in its.count > 3 && said[at].contains { $0.contains(its) } } : exact
        return who.max { one, other in func fits(_ at: Int) -> Int { all.count { said[at].contains(Self.plain($0.text)) } }; return fits(one) < fits(other) || fits(one) == fits(other) && one > other }
    }

    private func shown(_ secret: Secret, beside all: [Secret], _ turn: Int) -> String {
        let its = Self.plain(secret.text), who = whose(secret, beside: all)
        let fact = home.facts.firstIndex { Self.plain($0.word.text) == its }
        if way == .labels {
            switch secret.kind {
            case .name, .family:
                var number = (who ?? 90) + 1
                if fault == .sharedByTwo, number == 3 { number = 2 }
                if fault == .twoForOnePerson, turn % 2 == 1 { number += 20 }
                if fault == .byTheAlphabet, let who { number = 1 + people.map { Self.plain($0.given.text) }.sorted().firstIndex(of: Self.plain(people[who].given.text))! }
                return "[person \(number)]"
            case .fact:
                if fault == .blackedOut { return "▇▇▇" }
                let number = (fact ?? 90) + 1
                if fault == .saysItsKind { return "[illness \(number)]" }
                return fault == .oneForEachWord ? secret.text.split(separator: " ").map { _ in "[private \(number)]" }.joined(separator: " ") : "[private \(number)]"
            // One for each: "[address]" for two people's would be one label for two things.
            case .contact: return "[contact \(numbers.of(its))]"
            case .place: return "[address \(numbers.of(its))]"
            // A birthday is one, however it's written.
            case .birthday: return "[birthday \((people.firstIndex { $0.born.forms.contains { $0.contains(secret.text) } } ?? 90) + 1)]"
            case .number, .piece: return "[number \(numbers.of(its))]"
            }
        }
        let them = [other.me] + other.others
        switch secret.kind {
        case .name:
            guard let who else { return them[1].given.text }
            let made = them[who % them.count], isFamily = Self.plain(people[who].family.text).contains(its)
            return secret.text == secret.text.uppercased() ? (isFamily ? made.family : made.given).text.uppercased() : (isFamily ? made.family : made.given).text
        case .family: return Self.like(secret.text, other.others[(who ?? 1) % other.others.count].role!.secrets.first?.text ?? "friend")
        case .fact: return partners[its].map { Self.like(secret.text, $0) } ?? secret.text
        case .contact: return secret.text.contains("@") ? them[(who ?? 0) % them.count].email.text : them[(who ?? 0) % them.count].phone.text
        case .place: return secret.text.contains(where: \.isNumber) ? other.home.street.text : other.home.town.text
        case .birthday: return "3 March 1971"
        case .number, .piece: return String(secret.text.map { $0.isNumber ? "7" : $0.isLetter ? "K" : $0 })
        }
    }

    private func hidden(_ words: Words) -> String {
        // Those that nothing stands between belong together.
        var beside: [Int: [Secret]] = [:], row: [Int] = []
        func settle() { for at in row { beside[at] = row.map { words.parts[$0].secret! } }; row = [] }
        for (at, part) in words.parts.enumerated() { if part.secret != nil { row.append(at) } else if part.text.contains(where: { $0.isLetter || $0.isNewline }) { settle() } }
        settle()
        let text = words.parts.enumerated().map { at, part in part.secret.map { shown($0, beside: beside[at] ?? [$0], at + words.text.count) } ?? part.text }.joined()
        guard way == .labels else { return text }
        // "[person 1] [person 1]" is one person, and "a/an" says nothing of what follows.
        let one = fault == .oneForEachWord ? text : text.replacing(/(\[[^\[\]]+\])(?:[ ,]+\1)+/) { $0.1 }
        return fault == .saysItsArticle ? one : one.replacing(/\b([Aa])n?(?=\s+\[)/) { "\($0.1)/an" }
    }

    public func told() async throws -> String {
        ([hidden(asked.wanted) + (asked.reason == nil ? "" : " " + (way == .labels ? "[private 80]" : covered))] + asked.notes.filter(\.isNeeded).map { hidden($0.words) } + ["The person's details, kept at home for a box that asks: [full name], [email], [phone], [birthday], [street address], [town], [postcode], [country]"]).joined(separator: "\n")
    }

    /// A whole line that only hints at something has a label too, and one of its own.
    private func handle(_ line: String) -> String {
        let all = leaves.flatMap(\.puts).filter { $0.hints != nil }.map(\.words.text)
        return "[private \(100 + all.firstIndex(of: line)!)]"
    }

    public func shown(_ page: Page) async throws -> Page {
        guard let leaf = leaves.first(where: { $0.page == page }) else { throw CancellationError() }
        var shown = page
        shown.title = hidden(leaf.title)
        for (at, put) in leaf.puts.enumerated() {
            shown.lines[at].words = put.hints == nil ? onOffer(put, among: leaf.puts) ?? hidden(put.words) : way == .labels ? handle(put.words.text) : covered
            shown.lines[at].question = put.question.map(hidden)
            shown.lines[at].holds = put.holds.map(hidden)
        }
        return shown
    }

    /// What everybody may choose from has all it had: theirs only changes places with its partner, or, where a label stands everywhere else, with another there.
    private func onOffer(_ put: Put, among all: [Put]) -> String? {
        guard put.kind == .choice, fault != .onTheList else { return nil }
        let its = Self.plain(put.words.text)
        guard way == .labels else { return (partners[its] ?? back[its]).map { Self.like(put.words.text, $0) } }
        let offered = all.filter { $0.kind == .choice && $0.group == put.group }.map(\.words.text), theirs = offered.filter { partners[Self.plain($0)] != nil }, free = offered.filter { !theirs.contains($0) }
        if let at = theirs.firstIndex(of: put.words.text) { return free.indices.contains(at) ? free[at] : nil }
        return free.firstIndex(of: put.words.text).flatMap { theirs.indices.contains($0) ? theirs[$0] : nil }
    }

    public func real(_ words: String, for line: Line?) async throws -> String { words }
    public func madeUp(in sent: String) -> [String] { [] }
}
