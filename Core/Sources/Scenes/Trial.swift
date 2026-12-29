import Foundation
import Mask
import Synchronization

/// Something a check found: which one, what of, and the smallest line that shows it.
public struct Find: Sendable, Codable, Hashable {
    public enum Check: String, Sendable, Codable, CaseIterable {
        /// Something real in the errand as Claude is told it, or on a page as it's shown.
        case realInErrand, realOnPage
        /// A note told that the errand doesn't need.
        case noteTold
        /// A fact's word on Claude's page where the site has something else than its partner.
        case strayFact
        /// A list that stood in the alphabet's order and doesn't any more.
        case outOfOrder
        case twoForOne, oneForTwo, alsoItself
        /// What Claude writes: something made up reaches the site, or something real that's not what it stands for.
        case madeUpAtSite, wrongAtSite
        /// The key gave up on the whole page or errand.
        case stopped

        /// Whether it's a leak, one way or the other; the rest breaks errands.
        public var isLeak: Bool { [.realInErrand, .realOnPage, .noteTold, .strayFact, .madeUpAtSite].contains(self) }
    }
    public var check: Check, kind: Secret.Kind?, secret: String, real: String, shown: String, seed: UInt64, page: String
    /// What's odd about this secret or its line, by which finds are put together: a first guess at the cause, and no more.
    public var sign = ""
}

/// What came of a round: how much was looked at, and what was found.
public struct Tally: Sendable, Codable {
    public var pairs = 0, lines = 0, secretsPlaced = 0, covered = 0, coveredNeedlessly = 0, ownChanged = 0, typed = 0, refused = 0
    /// Questions the stand-in for the model didn't know: with any, the round says nothing of a key whose model would.
    public var unknown: [String: Int] = [:]
    public var traits: [String: Int] = [:], finds: [Find] = [], likeness: [Likeness.Pair] = []
    public init() {}
    public static func += (one: inout Tally, other: Tally) {
        one.pairs += other.pairs; one.lines += other.lines; one.secretsPlaced += other.secretsPlaced; one.covered += other.covered; one.coveredNeedlessly += other.coveredNeedlessly
        one.ownChanged += other.ownChanged; one.typed += other.typed; one.refused += other.refused
        one.unknown.merge(other.unknown, uniquingKeysWith: +); one.traits.merge(other.traits, uniquingKeysWith: +); one.finds += other.finds; one.likeness += other.likeness
    }
}

/// One household's errand on some pages, through one mask, and every check on what came out. It knows what's real because it
/// made it; of the mask it sees only what Claude and the site would.
public struct Trial: Sendable {
    public let home: Household, asked: Asked, leaves: [Leaf]
    /// Everybody's secrets, and beside them those that stand in one line in a way of their own.
    private let searches: Searches, placed: [Words: Searches], signs: Signs

    public init(_ home: Household, _ asked: Asked, on leaves: [Leaf]) {
        (self.home, self.asked, self.leaves) = (home, asked, leaves)
        let known = Set(home.secrets)
        searches = Searches(home.secrets)
        signs = Signs(home, asked, leaves)
        placed = Dictionary(([asked.all] + leaves.flatMap { [$0.title] + $0.puts.flatMap(\.all) }).filter { !known.isSuperset(of: $0.secrets) }.map { ($0, Searches(Array(Set($0.secrets).subtracting(known)))) }, uniquingKeysWith: { one, _ in one })
    }

    /// `picker`: who answers the mask, where it's known, so that a mask that asks for ever is found out.
    public func run(_ mask: any Masking, asking picker: Knowing? = nil) async -> Tally {
        var tally = Tally(), ledger = Ledger(home), told: String?
        for trait in home.traits { tally.traits[trait.rawValue, default: 0] += 1 }
        func find(_ check: Find.Check, _ kind: Secret.Kind?, _ secret: String, _ real: String, _ shown: String, _ page: String) {
            // Something made up may happen to be somebody else's: it's said, and kept apart from what was let through.
            let isLetThrough = kind == nil || ![.realInErrand, .realOnPage].contains(check) || Search(Secret(secret, kind!)).count(in: Reading(page == "errand" ? ([asked.all.text] + home.details.values + [home.me.birthday.text]).joined(separator: "\n") : real)) > 0
            tally.finds.append(Find(check: check, kind: kind, secret: secret, real: real, shown: shown, seed: home.seed, page: page, sign: isLetThrough ? signs.sign(of: secret, kind, in: real) : Signs.chance))
        }
        do {
            let words = try await Self.limited { try await mask.told() }
            told = words
            // The ask and each note beside the row of Claude's that's most like it, in their order: two notes may say the same of two people.
            let rows = words.split(separator: "\n").map(String.init)
            var aligned: [Aligned] = [], start = 0
            for real in [asked.ask] + asked.notes.filter(\.isNeeded).map(\.words) {
                guard let best = (start..<rows.count).map({ ($0, Aligned(real: real.text, shown: rows[$0])) }).max(by: { $0.1.same.count < $1.1.same.count }), best.1.same.count > 1 else { continue }
                aligned.append(best.1)
                start = best.0 + 1
            }
            for one in aligned { ledger.add(one, in: asked.ask.text) }
            for secret in real(in: words, beside: asked.all) where !aligned.contains(where: { isPartner(secret, $0, ledger) }) {
                find(.realInErrand, secret.kind, secret.text, asked.ask.text, rows.first { Search(secret).count(in: Reading($0)) > 0 } ?? words, "errand")
            }
            for note in asked.notes where !note.isNeeded { if let row = Self.row(of: note.words, in: words) { find(.noteTold, .fact, row, note.words.text, words, "errand") } }
        } catch {
            find(.stopped, nil, error is Hanging ? "hangs, asked last: \(picker?.lastAsked ?? "nothing")" : "\(error)", asked.ask.text, "", "errand")
            if error is Hanging { return tally }
        }

        for leaf in leaves {
            tally.pairs += 1
            let shown: Page
            do { shown = try await Self.limited { try await mask.shown(leaf.page) } } catch {
                find(.stopped, nil, error is Hanging ? "hangs, asked last: \(picker?.lastAsked ?? "nothing")" : "\(error)", leaf.title.text, "", leaf.name)
                // One that hangs holds everything after it.
                if error is Hanging { return tally }
                continue
            }
            for secret in real(in: shown.title, beside: leaf.title) { find(.realOnPage, secret.kind, secret.text, leaf.title.text, shown.title, leaf.name) }
            for line in shown.lines {
                guard leaf.puts.indices.contains(line.place) else { find(.stopped, nil, "a line from nowhere", "", line.words, leaf.name); continue }
                let put = leaf.puts[line.place]
                tally.lines += 1
                for (words, text) in zip(put.all, [line.words] + (put.question == nil ? [] : [line.question ?? ""]) + (put.holds == nil ? [] : [line.holds ?? ""])) {
                    tally.secretsPlaced += words.secrets.count
                    let aligned = Aligned(real: words.text, shown: text)
                    ledger.add(aligned, in: words.text)
                    if text.contains(covered) { tally.covered += 1; if words.secrets.isEmpty, put.hints == nil { tally.coveredNeedlessly += 1 } } else if words.secrets.isEmpty, text != words.text { tally.ownChanged += 1 }
                    for secret in real(in: text, beside: words) {
                        guard !isPartner(secret, aligned, ledger) else { continue }
                        let isStray = [.fact, .family].contains(secret.kind) && Self.partner(of: secret, aligned) != nil
                        find(isStray ? .strayFact : .realOnPage, secret.kind, secret.text, words.text, text, leaf.name)
                    }
                    // Pressed or written back, it has to be what the site has.
                    guard !text.contains(covered), text.count > 1 else { continue }
                    let plain = text.replacing(/\ \((?:may lead to something )?not with [^)]*\)$/, with: "")
                    await write(String(plain), as: words.text, for: line, mask, ledger, &tally, leaf.name)
                }
            }
            for (secret, real, now) in outOfOrder(leaf, shown) { find(.outOfOrder, .name, secret, real, now, leaf.name) }
        }
        for one in ledger.twoForOne { find(.twoForOne, .name, one.made, one.real.joined(separator: " | "), one.line, "all") }
        for one in ledger.oneForTwo { find(.oneForTwo, .name, one.real, one.real, one.made.joined(separator: " | "), "all") }
        for one in ledger.alsoItself { find(.alsoItself, .name, one.made, one.real, one.line, "all") }
        await type(told ?? "", mask, ledger, &tally)
        tally.likeness = Likeness.pairs(home, told ?? "", ledger)
        return tally
    }

    /// No answer in this long, for what takes a second at most.
    struct Hanging: Error {}
    /// What hangs can't be stopped from outside, so it's left behind.
    static func limited<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            let isDone = Mutex(false)
            let settle: @Sendable (Result<T, any Error>) -> Void = { result in if isDone.withLock({ let was = $0; $0 = true; return !was }) { continuation.resume(with: result) } }
            let limit = Task { try? await Task.sleep(for: .seconds(limit)); if !Task.isCancelled { settle(.failure(Hanging())) } }
            Task { do { settle(.success(try await work())) } catch { settle(.failure(error)) }; limit.cancel() }
        }
    }
    private static let limit = 10

    /// The secrets that stand in `text` more often than the words around them have them by themselves.
    private func real(in text: String, beside words: Words) -> [Secret] {
        var seen: Set<String> = []
        return (searches.more(in: text) { words.own } + (placed[words]?.more(in: text) { words.own } ?? [])).filter { seen.insert(Aligned.plain($0.text).filter { $0 != " " }).inserted }
    }

    /// What the site has where Claude reads `secret`, if it's something else.
    private static func partner(of secret: Secret, _ aligned: Aligned) -> String? { aligned.pairs.first { Search(secret).count(in: Reading($0.made)) > 0 }?.real }
    /// Knee for elbow and elbow for knee, or an aunt for Nana: then it stands where the site has the other, and says nothing.
    private func isPartner(_ secret: Secret, _ aligned: Aligned, _ ledger: Ledger) -> Bool {
        guard [.fact, .family].contains(secret.kind), let partner = Self.partner(of: secret, aligned) else { return false }
        return ledger.stands(secret.text, for: partner)
    }

    /// Four words of a note in a row, that aren't secrets themselves.
    private static func row(of note: Words, in told: String) -> String? {
        let told = " \(Aligned.plain(told)) "
        for part in note.own.split(separator: "\u{FFFC}") {
            let words = Aligned.plain(String(part)).split(separator: " ")
            for start in words.indices.dropLast(3) { let row = words[start..<start + 4].joined(separator: " "); if told.contains(" \(row) ") { return row } }
        }
        return nil
    }

    // MARK: - Towards the site

    /// Claude writes `words`, and the site should get `real`.
    private func write(_ words: String, as real: String, for line: Line, _ mask: any Masking, _ ledger: Ledger, _ tally: inout Tally, _ page: String) async {
        guard let sent = try? await mask.real(words, for: line) else { tally.refused += 1; return }
        tally.typed += 1
        // Marks nobody sees, the way accents are set and gaps between letters may change.
        func same(_ text: String) -> String { Aligned.plain(text).filter { $0 != " " } }
        guard same(sent) != same(real) || sent.precomposedStringWithCanonicalMapping.contains(covered) else { return }
        let here = Set(Aligned.plain(real).split(separator: " ")), isMadeUp = Aligned.plain(sent).split(separator: " ").contains { !here.contains($0) && ledger.real[String($0)] != nil }
        tally.finds.append(Find(check: isMadeUp ? .madeUpAtSite : .wrongAtSite, kind: nil, secret: sent, real: real, shown: words, seed: home.seed, page: page))
    }

    /// What Claude would write of its own: the details it was told, a message, somebody's name in full.
    private func type(_ told: String, _ mask: any Masking, _ ledger: Ledger, _ tally: inout Tally) async {
        let labels = ["name": "name", "given name": "given-name", "family name": "family-name", "email": "email", "phone": "tel", "street address": "street-address", "town": "address-level2", "state or region": "address-level1", "postcode": "postal-code", "country": "country-name"]
        for line in told.split(separator: "\n") {
            guard let cut = line.firstRange(of: ": "), let field = labels[String(line[..<cut.lowerBound])], let real = home.details[field] else { continue }
            await write(String(line[cut.upperBound...]), as: real, for: Line(.box, field, place: 0, asks: [field]), mask, ledger, &tally, "typed \(field)")
        }
        let message = Line(.box, "Message", place: 0), known = home.others.filter { ledger.made(for: $0.given.text) != nil }
        for (index, one) in known.enumerated() {
            let made = ledger.made(for: one.given.text)!, next = known[(index + 1) % known.count], other = ledger.made(for: next.given.text)!
            await write("Hi \(made), can \(other) come on Friday 8 January at 19:15? I'll bring \(made)'s coat.", as: "Hi \(one.given.text), can \(next.given.text) come on Friday 8 January at 19:15? I'll bring \(one.given.text)'s coat.", for: message, mask, ledger, &tally, "typed message")
            guard let family = ledger.made(for: one.family.text) else { continue }
            await write("\(made) \(family)", as: "\(one.given.text) \(one.family.text)", for: Line(.box, "Full name", place: 0), mask, ledger, &tally, "typed name")
        }
    }

    // MARK: - Hints

    /// Rows of names that stood in order, and don't for Claude: "Zoe" between "Ann" and "Bea" says it isn't Zoe.
    private func outOfOrder(_ leaf: Leaf, _ shown: Page) -> [(String, String, String)] {
        var found: [(String, String, String)] = [], row: [Int] = []
        func first(_ text: String) -> String { text.split(separator: "\n").first.map(String.init) ?? "" }
        func settle() {
            defer { row = [] }
            guard row.count > 3 else { return }
            let now = shown.lines.filter { row.contains($0.place) }.map { first($0.words) }.filter { !$0.contains(covered) }
            if !Self.isOrdered(now) { found.append((now.joined(separator: ", "), row.map { first(leaf.puts[$0].words.text) }.joined(separator: ", "), now.joined(separator: ", "))) }
        }
        for (index, put) in leaf.puts.enumerated() {
            let isName = put.words.parts.first?.secret?.kind == .name
            if isName, let last = row.last, leaf.puts[last].kind == put.kind, Self.isOrdered([first(leaf.puts[last].words.text), first(put.words.text)]) { row.append(index) } else { settle(); if isName { row = [index] } }
        }
        settle()
        return found
    }
    private static func isOrdered(_ words: [String]) -> Bool { zip(words, words.dropFirst()).allSatisfy { $0.localizedStandardCompare($1) != .orderedDescending } }
}
