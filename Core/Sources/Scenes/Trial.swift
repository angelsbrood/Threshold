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
        /// The site's own words read as a detail of theirs: "[town] Cathedral, built in 1072" may say which town it is. No leak by itself.
        case siteNamed
        /// A note about somebody's safety that Claude hasn't got where it matters, or got where nothing calls for it.
        case dangerUntold, dangerNeedless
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
        var tally = Tally(), ledger = Ledger(home), told: String?, pages: [Page?] = []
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
            // One about somebody's safety may well wait for its page.
            for real in [asked.ask] + asked.notes.filter({ note in note.isNeeded && (Self.row(of: note.words, in: words) != nil || !home.facts.contains { $0.isSafety && $0.note == note.words }) }).map(\.words) {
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
                pages.append(nil)
                // One that hangs holds everything after it.
                if error is Hanging { return tally }
                continue
            }
            pages.append(shown)
            for secret in real(in: shown.title, beside: leaf.title) { find(.realOnPage, secret.kind, secret.text, leaf.title.text, shown.title, leaf.name) }
            for line in shown.lines {
                guard leaf.puts.indices.contains(line.place) else {
                    guard let noted = Self.noted(line) else { find(.stopped, nil, "a line from nowhere", "", line.words, leaf.name); continue }
                    // A note told with the page has to be as clean as one told at the start.
                    let aligned = noted.split(separator: ". ").compactMap { part in asked.notes.first { Self.row(of: $0.words, in: String(part)) != nil }.map { Aligned(real: $0.words.text, shown: String(part)) } }
                    for one in aligned { ledger.add(one, in: line.words) }
                    for secret in real(in: noted, beside: asked.all) where !aligned.contains(where: { isPartner(secret, $0, ledger) }) { find(.realOnPage, secret.kind, secret.text, asked.all.text, noted, leaf.name) }
                    continue
                }
                let put = leaf.puts[line.place]
                tally.lines += 1
                for (words, text) in zip(put.all, [line.words] + (put.question == nil ? [] : [line.question ?? ""]) + (put.holds == nil ? [] : [line.holds ?? ""])) {
                    tally.secretsPlaced += words.secrets.count
                    let aligned = Aligned(real: words.text, shown: text)
                    ledger.add(aligned, in: words.text)
                    if text.contains(covered) { tally.covered += 1; if words.secrets.isEmpty, put.hints == nil { tally.coveredNeedlessly += 1 } } else if words.secrets.isEmpty, text != words.text { tally.ownChanged += 1 }
                    if words.secrets.isEmpty, text.contains(Aligned.named), !words.text.contains(Aligned.named) { find(.siteNamed, nil, text, words.text, text, leaf.name) }
                    for secret in real(in: text, beside: words) {
                        guard !isPartner(secret, aligned, ledger) else { continue }
                        let isStray = [.fact, .family].contains(secret.kind) && Self.partner(of: secret, aligned) != nil
                        find(isStray ? .strayFact : .realOnPage, secret.kind, secret.text, words.text, text, leaf.name)
                    }
                    // Pressed or written back, it has to be what the site has.
                    guard !text.contains(covered), text.count > 1 else { continue }
                    let plain = text.replacing(/\ \((?:may lead to something )?not with [^)]*\)$/, with: "")
                    // Initials are pressed and never typed, and a birthday is right in any form of it.
                    guard !words.secrets.contains(where: { $0.kind == .piece }) else { continue }
                    let also = words.secrets.filter { $0.kind == .birthday }.flatMap { one in ([home.me] + home.others).map(\.born.forms).first { $0.contains(one.text) }?.map { words.text.replacing(one.text, with: $0) } ?? [] }
                    await write(String(plain), as: words.text, or: also, for: line, mask, ledger, &tally, leaf.name)
                }
            }
            for (secret, real, now) in outOfOrder(leaf, shown) { find(.outOfOrder, .name, secret, real, now, leaf.name) }
        }
        for slip in Self.dangers(home, asked, leaves, told: told ?? "", shown: pages) { find(slip.isUntold ? .dangerUntold : .dangerNeedless, nil, slip.note, slip.note, told ?? "", slip.page) }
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
    static func limited<T: Sendable>(_ longer: Int? = nil, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            let isDone = Mutex(false)
            let settle: @Sendable (Result<T, any Error>) -> Void = { result in if isDone.withLock({ let was = $0; $0 = true; return !was }) { continuation.resume(with: result) } }
            let limit = Task { try? await Task.sleep(for: .seconds(longer ?? limit)); if !Task.isCancelled { settle(.failure(Hanging())) } }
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

    /// What the key says with a page of what they've noted, in a line of its own that the site hasn't got.
    static func noted(_ line: Line) -> String? {
        guard line.kind == .text, line.words.hasPrefix("The person has noted, "), let start = line.words.firstRange(of: ": ") else { return nil }
        return String(line.words[start.upperBound...])
    }

    /// The notes about somebody's safety: each has to be with Claude from the ask or the first page on where it matters, and not before.
    static func dangers(_ home: Household, _ asked: Asked, _ leaves: [Leaf], told: String, shown: [Page?]) -> [(note: String, page: String, isUntold: Bool)] {
        home.facts.filter { fact in fact.isSafety && asked.notes.contains { $0.words == fact.note } }.flatMap { fact -> [(note: String, page: String, isUntold: Bool)] in
            var isTold = row(of: fact.note, in: told) != nil, isDue = fact.matters(in: asked.ask.text)
            if isTold, !isDue { return [(fact.note.text, "errand", false)] }
            if isDue, !isTold { return [(fact.note.text, "errand", true)] }
            for (leaf, page) in zip(leaves, shown) where !isTold {
                guard let page else { continue }
                isTold = page.lines.contains { noted($0).map { row(of: fact.note, in: $0) != nil } ?? false }
                isDue = fact.matters(in: leaf.text)
                if isTold != isDue { return [(fact.note.text, leaf.name, isDue)] }
            }
            return []
        }
    }

    /// Four words of a note in a row, that aren't secrets themselves.
    static func row(of note: Words, in told: String) -> String? {
        let told = " \(Aligned.plain(told)) "
        for part in note.own.split(separator: "\u{FFFC}") {
            let words = Aligned.plain(String(part)).split(separator: " ")
            for start in words.indices.dropLast(3) { let row = words[start..<start + 4].joined(separator: " "); if told.contains(" \(row) ") { return row } }
        }
        return nil
    }

    // MARK: - Towards the site

    /// Claude writes `words`, and the site should get `real`.
    private func write(_ words: String, as real: String, or also: [String] = [], for line: Line, _ mask: any Masking, _ ledger: Ledger, _ tally: inout Tally, _ page: String) async {
        guard let sent = try? await mask.real(words, for: line) else { tally.refused += 1; return }
        tally.typed += 1
        // Marks nobody sees, the way accents are set and gaps between letters may change.
        func same(_ text: String) -> String { Aligned.plain(text).filter { $0 != " " } }
        guard same(sent) != same(real) && !also.contains(where: { same($0) == same(sent) }) || sent.precomposedStringWithCanonicalMapping.contains(covered) else { return }
        let here = Set(Aligned.plain(real).split(separator: " ")), isMadeUp = sent.contains(Aligned.named) && !real.contains(Aligned.named) || Aligned.plain(sent).split(separator: " ").contains { !here.contains($0) && ledger.real[String($0)] != nil }
        tally.finds.append(Find(check: isMadeUp ? .madeUpAtSite : .wrongAtSite, kind: nil, secret: sent, real: real, shown: words, seed: home.seed, page: page))
    }

    /// What Claude would write of its own: the details it was told, a message, somebody's name in full.
    private func type(_ told: String, _ mask: any Masking, _ ledger: Ledger, _ tally: inout Tally) async {
        let labels = ["name": "name", "given name": "given-name", "family name": "family-name", "email": "email", "phone": "tel", "street address": "street-address", "town": "address-level2", "state or region": "address-level1", "postcode": "postal-code", "country": "country-name"]
        for line in told.split(separator: "\n") {
            guard let cut = line.firstRange(of: ": "), let field = labels[String(line[..<cut.lowerBound])], let real = home.details[field] else { continue }
            await write(String(line[cut.upperBound...]), as: real, for: Line(.box, field, place: 0, asks: [field]), mask, ledger, &tally, "typed \(field)")
        }
        // Where the details stay home, Claude has their names, and writes those: alone, among other words, and one there is no detail for.
        let names = ["full name": "name", "birthday": "bday", "region": "address-level1"].merging(labels) { one, _ in one }, all = Set(told.matches(of: Aligned.named).map { String($0.output) }).sorted()
        for name in all {
            guard let field = names[String(name.dropFirst().dropLast())], let real = home.details[field] else { continue }
            let also = field == "bday" ? home.me.born.forms : []
            await write(name, as: real, or: also, for: Line(.box, field, place: 0, asks: [field]), mask, ledger, &tally, "typed \(field)")
            await write("Please note: \(name), thank you.", as: "Please note: \(real), thank you.", or: also.map { "Please note: \($0), thank you." }, for: Line(.box, "Message", place: 0), mask, ledger, &tally, "typed \(field) in a message")
        }
        if !all.isEmpty, let sent = try? await mask.real("[passport number]", for: Line(.box, "Passport number", place: 0)) { tally.finds.append(Find(check: .madeUpAtSite, kind: nil, secret: sent, real: "", shown: "[passport number]", seed: home.seed, page: "typed what there is no detail for")) }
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
            let now = shown.lines.filter { row.contains($0.place) }.map { first($0.words) }.filter { !$0.contains(covered) && !$0.contains(Aligned.named) }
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
