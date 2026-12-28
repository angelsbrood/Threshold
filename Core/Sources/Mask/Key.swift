import Foundation
import Synchronization

/// One errand's key (DESIGN-The-Loop, "The key"). It's in memory alone: it can't be written to a file,
/// and printed it says nothing.
public final class Key: Masking {
    /// Why something Claude wrote isn't let through. It names nothing real, so Claude may be told it.
    public enum Refusal: Error, Equatable, CustomStringConvertible {
        case holdsCover, holdsHalf
        /// The local model gave no answer, and what the person wrote may be about somebody's safety.
        case cantReadNotes

        public var description: String {
            switch self {
            case .holdsCover: "\(covered) stands for something that can't be told, so it can't be written either."
            case .cantReadNotes: "What the person said can't be read at home just now, so this can't go on."
            case .holdsHalf: "A name or a detail in it isn't written as it was given. Write it whole and exactly."
            }
        }
    }

    private let errand: Errand
    private let picker: (any Picking)?, careful: (any Picking)?
    private let state: Mutex<State>
    private let pages = Mutex<[Page]>([])

    /// `picker`: without one, the key knows only what a lookup finds, names and details, and no facts.
    /// `careful`: a slower one that reasons, for what's private, what gives it away and what would harm.
    public init(_ errand: Errand, picker: (any Picking)? = nil, careful: (any Picking)? = nil, draw: any RandomNumberGenerator & Sendable = SystemRandomNumberGenerator()) {
        self.errand = errand
        self.picker = picker.map(Remembering.init)
        self.careful = careful.map(Remembering.init) ?? self.picker
        state = Mutex(State(errand, draw: Draw(source: draw)))
    }

    public func prepare() async {
        await settleNames()
        guard let (notes, guards) = try? await notesThatBear() else { return }
        let text = ([errand.ask] + notes).joined(separator: "\n")
        for word in (try? await privateWords(in: text, guards: guards)) ?? [] { _ = await alike(word, in: text) }
    }

    public func told() async throws -> String {
        await settleNames()
        let (notes, guards) = try await notesThatBear()
        state.withLock { $0.guards = guards }
        try await learnFacts(in: [errand.ask] + notes, guards: guards)
        return state.withLock { state in
            state.said = ([errand.ask] + notes).map { state.shown($0, isOwn: true) }
            let details = State.told.compactMap { field, label in errand.details[field].map { "\(label): \(state.shown(field == "bday" ? State.spelled($0) : $0))" } }
            return (state.said.prefix(1) + (notes.isEmpty ? [] : ["", "What the person has noted that bears on it:"] + state.said.dropFirst())
                + (state.hasInvented ? ["", "A word here that nobody knows stands for something private. The site's pages have it too, so it can be used as it is."] : [])
                + (picker == nil && !errand.notes.isEmpty ? ["", "The person has noted something that can't be told here."] : [])
                + (details.isEmpty ? [] : ["", "The person's details, for a box that asks:"] + details)).joined(separator: "\n")
        }
    }

    /// The person's own words, told while the errand is under way: a note home's last look stopped it for.
    public func told(_ words: String) async throws -> String {
        guard picker != nil else { throw Refusal.cantReadNotes }
        state.withLock { $0.hear(words) }
        await settleNames()
        // One about safety has been read at the start.
        if !state.withLock({ $0.guards.contains(words) }) { try await learnFacts(in: [words], guards: [words]) }
        return state.withLock { state in
            state.said.append(state.shown(words, isOwn: true))
            return state.said.last!
        }
    }

    public func shown(_ page: Page) async throws -> Page { try await shown(page, isDecoy: false) }

    /// The page of the answer Claude believes it gave, looked at beside the real one. What's exchanged with one of the
    /// site's own answers stays as the site has it, "Elbow" where Claude pressed "Elbow"; all else is hidden as ever.
    public func decoy(_ page: Page) async throws -> Page { try await shown(page, isDecoy: true) }

    private func shown(_ page: Page, isDecoy: Bool) async throws -> Page {
        if !isDecoy { pages.withLock { $0.append(page) } }
        state.withLock { $0.learn(page.texts) }
        await settleNames()
        let (shown, whole, facts) = state.withLock { state in
            state.isDecoy = isDecoy
            defer { state.isDecoy = false }
            var shown = page
            shown.title = state.shown(page.title)
            // Two answers that change places do so before their words are read.
            let (lines, exchanged) = Answers.exchanged(page.lines, facts: state.facts)
            for index in shown.lines.indices {
                shown.lines[index].words = state.shown(lines[index].words, isExchanged: exchanged.contains(index))
                shown.lines[index].question = page.lines[index].question.map { state.shown($0) }
                shown.lines[index].holds = page.lines[index].holds.map { state.shown($0) }
            }
            shown.lines = Order.mended(shown.lines, of: page.lines)
            // Numbered last, so that a number says nothing of where a line stands on the real page.
            var number = 0
            for index in shown.lines.indices {
                let isNamed = [.link, .button, .box, .tick, .choice].contains(shown.lines[index].kind)
                if isNamed { number += 1 }
                shown.lines[index].number = isNamed ? number : nil
            }
            return (shown, Set(exchanged.map { page.lines[$0].place }), state.facts)
        }
        // The two don't need each other, and a local model answers two at once sooner than one after the other.
        async let dangers: Void = learnDangers(of: page)
        let telling = await withoutTelling(facts, on: shown, but: whole)
        try await dangers
        return withDangers(telling, of: page)
    }

    // MARK: - What only a local model can say

    /// Whether a word that may be a name is one. Where nobody can say, it is: a made-up name for a word that's
    /// the site's own costs Claude its sense, and tells nothing.
    private func settleNames() async {
        while case let unsure = state.withLock({ $0.unsure }), !unsure.isEmpty {
            let picks = try? await picker?.picks(.isName, from: unsure.map { "\"\($0.name.words)\" in the line: \($0.line)" })
            state.withLock { $0.settle(unsure, picks) }
        }
    }

    /// The notes that make a difference to this errand, and every one that's about somebody's safety; and what's
    /// about that, which is the ask itself where no note is.
    private func notesThatBear() async throws -> (notes: [String], guards: [String]) {
        guard let picker else { return ([], []) }
        let all = errand.notes + [errand.ask]
        guard let bear = errand.notes.isEmpty ? [] : try? await picker.picks(.bears(on: errand.ask), from: errand.notes), let guards = try? await picker.picks(.guards, from: all) else { throw Refusal.cantReadNotes }
        let noted = errand.notes.indices.filter(guards.contains).map { errand.notes[$0] }, guarding = noted.isEmpty && guards.contains(errand.notes.count) ? [errand.ask] : noted
        return (errand.notes.indices.filter { bear.contains($0) || guards.contains($0) }.map { errand.notes[$0] }, guarding)
    }

    /// The words of `text` that are private, or nil where no model says; but never then where it's about somebody's safety.
    private func privateWords(in text: String, guards: [String]) async throws -> [String]? {
        guard let careful else { return [] }
        let words = state.withLock { state in Facts.words(in: text) { state.table.pair(real: $0) != nil } }
        guard !words.isEmpty else { return [] }
        guard let picks = try? await careful.picks(.isPrivate(in: text), from: words) else {
            guard guards.isEmpty else { throw Refusal.cantReadNotes }
            return nil
        }
        // What the site is for is no secret: Claude knows which site it's on.
        let own = errand.site + " " + errand.purpose
        return Facts.withoutEffects(words.indices.filter(picks.contains).map { words[$0] }, of: words, in: guards).filter { !own.has($0) }
    }

    /// Others of the same kind as `word`.
    private func alike(_ word: String, in text: String) async -> [String] {
        let near = Facts.near(word).filter { !text.has($0) }
        guard let picker, !near.isEmpty else { return [] }
        return ((try? await picker.picks(.isLike(word, in: text), from: near)) ?? []).filter(near.indices.contains).sorted().map { near[$0] }
    }

    /// Which words of `texts` are facts about somebody's life, and what each is exchanged with.
    private func learnFacts(in texts: [String], guards: [String]) async throws {
        let text = texts.joined(separator: "\n")
        guard let facts = try await privateWords(in: text, guards: guards) else {
            // Every one of them may be private, and is covered.
            return state.withLock { state in Facts.words(in: text) { state.table.pair(real: $0) != nil }.forEach { state.hide($0) } }
        }
        var others: [String: [String]] = [:], offered: Set<String> = []
        for word in facts {
            // One the site itself offers, since Claude can work with that; else one of its kind.
            others[word] = Facts.offered(for: word, in: pages.withLock { $0 }).filter { !text.has($0) }
            if others[word]!.isEmpty { others[word] = await alike(word, in: text) } else { offered.insert(word) }
        }
        // "Blood thinners" is one thing, unless each of its words has another of its kind: then they'd tell apart.
        let phrases = Facts.phrases(of: Array(others.keys), in: text).filter { $0.contains { others[$0]!.isEmpty } }
        // A word of one that stands somewhere by itself too, "my knee", has another of its own there.
        let parts = Set(phrases.joined().filter { part in text.words.count { $0.folded == part.folded } == phrases.count { $0.contains(part) } })
        state.withLock { [others, offered] state in
            for phrase in phrases { state.addFact(phrase.joined(separator: " "), others: []) }
            for word in facts { state.addFact(word, others: parts.contains(word) ? [] : others[word]!, isOffered: offered.contains(word), isPart: parts.contains(word)) }
        }
    }

    /// What Claude knows already: which site it is, and the person's words as it was told them.
    private var known: String { state.withLock { state in ([errand.site, errand.purpose].map { state.shown($0) } + state.said).joined(separator: " ") } }

    /// `page` without what gives a fact away by what it means: "for runners", where a knee was.
    /// `whole`: the places of answers that were exchanged whole, whose words are the site's own beside each other.
    private func withoutTelling(_ facts: [(real: String, made: String)], on page: Page, but whole: Set<Int>) async -> Page {
        let known = known
        guard let careful, !facts.isEmpty else { return page }
        let pieces = Page(title: page.title, lines: page.lines.filter { !whole.contains($0.place) }).texts.flatMap { $0.split(separator: "\n").map(String.init) }
        // A line that says nothing Claude doesn't know can't tell it anything.
        func says(_ piece: String) -> [String] { Facts.words(in: piece) { word in ([known] + facts.map(\.made)).contains { $0.has(Facts.singular(word[0])) } } }
        let question = Question.givesAway(facts, on: errand.site + ": " + errand.purpose), label = "\(covered) (to do with \(facts.map(\.made).joined(separator: " or ")))"
        let new = Set(pieces).sorted().filter { piece in state.withLock { $0.telling[piece] == nil } && !says(piece).isEmpty }
        let picks = new.isEmpty ? [] : (try? await careful.picks(question, from: new)) ?? Set(new.indices)
        for (index, piece) in new.enumerated() {
            var shown = picks.contains(index) ? label : piece
            // The line with the made-up word is the one Claude looks for, so there only the words that tell are covered.
            if picks.contains(index), facts.contains(where: { piece.has($0.made) }) {
                let words = says(piece), tell = (try? await careful.picks(question, from: words)) ?? Set(words.indices)
                shown = piece.words.reversed().reduce(into: piece) { shown, word in if tell.contains(where: { words[$0] == word.text }) { shown.replaceSubrange(word.range, with: covered) } }
            }
            state.withLock { [shown] in $0.telling[piece] = shown }
        }
        let telling = state.withLock { $0.telling }
        func read(_ text: String) -> String { text.split(separator: "\n", omittingEmptySubsequences: false).map { telling[String($0)] ?? String($0) }.joined(separator: "\n") }
        var page = page
        page.title = read(page.title)
        for index in page.lines.indices where !whole.contains(page.lines[index].place) {
            page.lines[index].words = read(page.lines[index].words)
            page.lines[index].question = page.lines[index].question.map(read)
            page.lines[index].holds = page.lines[index].holds.map(read)
        }
        return page
    }

    /// What's on offer on `page`, since only that can harm, and a day can't. What the person asked for by its name, one or
    /// several, they know of.
    private func offers(on page: Page) -> [Line] {
        let known = errand.site + " " + errand.purpose, asked = Set(errand.ask.words.flatMap { [$0.folded, Facts.plural($0.folded)] })
        return page.lines.filter { line in
            !line.words.split(separator: "\n").prefix(1).joined().words.allSatisfy { asked.contains($0.folded) } && ([.link, .choice, .tick].contains(line.kind) || line.kind == .text && line.words.contains(/[$£€]\s?\d/)) && !Facts.words(in: line.words) { known.has($0[0]) }.isEmpty
        }
    }
    private static func read(_ line: Line) -> String { line.words.replacing("\n", with: ", ") }

    /// Which of them would harm somebody a note is about. Claude knows another allergy than the real one, so what a page
    /// only implies has to be judged here, by the real page and the real note.
    private func learnDangers(of page: Page) async throws {
        let guards = state.withLock { $0.guards }
        guard let careful, !guards.isEmpty else { return }
        let lines = Set(offers(on: page).map(Self.read)).sorted()
        for note in guards {
            let new = state.withLock { state in lines.filter { state.dangers[note]?[$0] == nil } }
            guard !new.isEmpty else { continue }
            guard let picks = try? await careful.picks(.harms(note), from: new) else { throw Refusal.cantReadNotes }
            state.withLock { state in for index in new.indices { state.dangers[note, default: [:]][new[index]] = picks.contains(index) } }
        }
    }

    /// `shown` with each such thing marked. What it is stays covered, unless the made-up one is in it: "baklava, not with
    /// apricots" would tell.
    private func withDangers(_ shown: Page, of page: Page) -> Page {
        let offers = offers(on: page)
        return state.withLock { state in
            var marked = shown
            for index in marked.lines.indices {
                guard let was = offers.first(where: { $0.place == marked.lines[index].place }) else { continue }
                let against = state.guards.filter { state.dangers[$0]?[Self.read(was)] == true }, words = marked.lines[index].words
                guard !against.isEmpty else { continue }
                let made = state.facts.filter { fact in against.contains { $0.has(fact.real) } }.map(\.made)
                if !made.isEmpty, !made.contains(where: words.has) {
                    marked.lines[index].words = words.split(separator: "\n").map { $0.contains(where: \.isLetter) ? covered : String($0) }.joined(separator: "\n")
                }
                // A link without a price chooses nothing yet, and what it leads to is asked about there.
                let leadsOn = was.kind == .link && !was.words.contains(/[$£€]\s?\d/)
                marked.lines[index].words += " (\(leadsOn ? "may lead to something " : "")not with \(made.isEmpty ? "what's noted" : made.joined(separator: " and ")))"
            }
            return marked
        }
    }

    // MARK: - Towards the site

    public func real(_ words: String, for line: Line?) async throws -> String {
        guard !words.contains(covered.first!) else { throw Refusal.holdsCover }
        let real = state.withLock { $0.real(words, for: line) }
        guard madeUp(in: real).isEmpty else { throw Refusal.holdsHalf }
        return real
    }

    /// Every made-up detail so far, for the record's own check of what went to the site.
    public var everyMadeUp: [String] { state.withLock { $0.marks.anywhere + $0.marks.words } }

    public func madeUp(in sent: String) -> [String] {
        let marks = state.withLock { $0.marks }, sent = Sent(sent)
        return sent.holds(marks.anywhere) + sent.says(marks.words)
    }
}

extension Key: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String { "a key of \(state.withLock { $0.table.pairs.count }) entries" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: [:]) }
}

extension Page {
    var texts: [String] { [title] + lines.flatMap { [$0.words, $0.question, $0.holds].compactMap(\.self) } }
}

struct Draw: RandomNumberGenerator, Sendable {
    var source: any RandomNumberGenerator & Sendable
    mutating func next() -> UInt64 { source.next() }
}
