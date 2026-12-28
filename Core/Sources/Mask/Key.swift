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
    private let picker: (any Picking)?
    private let state: Mutex<State>
    private let pages = Mutex<[Page]>([])

    /// `picker`: without one, the key knows only what a lookup finds, names and details, and no facts.
    public init(_ errand: Errand, picker: (any Picking)? = nil, draw: any RandomNumberGenerator & Sendable = SystemRandomNumberGenerator()) {
        self.errand = errand
        self.picker = picker
        state = Mutex(State(errand, draw: Draw(source: draw)))
    }

    public func told() async throws -> String {
        await settleNames()
        let (notes, guards) = try await notesThatBear()
        try await learnFacts(in: [errand.ask] + notes, guards: guards)
        return state.withLock { state in
            let details = State.told.compactMap { field, label in errand.details[field].map { "\(label): \(state.shown(field == "bday" ? State.spelled($0) : $0))" } }
            return ([state.shown(errand.ask)] + (notes.isEmpty ? [] : ["", "What the person has noted that bears on it:"] + notes.map { state.shown($0) })
                + (picker == nil && !errand.notes.isEmpty ? ["", "The person has noted something that can't be told here."] : [])
                + (details.isEmpty ? [] : ["", "The person's details, for a box that asks:"] + details)).joined(separator: "\n")
        }
    }

    public func shown(_ page: Page) async throws -> Page {
        pages.withLock { $0.append(page) }
        state.withLock { $0.learn(page.texts) }
        await settleNames()
        let (shown, whole) = state.withLock { state in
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
            return (shown, Set(exchanged.map { page.lines[$0].place }))
        }
        return try await withDangers(await withoutTelling(shown, but: whole), of: page)
    }

    // MARK: - What only a local model can say

    /// Whether a word that may be a name is one. Where nobody can say, it is: a made-up name for a word that's
    /// the site's own costs Claude its sense, and tells nothing.
    private func settleNames() async {
        while case let unsure = state.withLock({ $0.unsure }), !unsure.isEmpty {
            let picks = try? await picker?.picks(.isName, from: unsure.map { "\"\($0.name.words)\" in the line: \($0.line)" })
            state.withLock { $0.settle(picks ?? Set(unsure.indices)) }
        }
    }

    /// The notes that make a difference to this errand, and every one that's about somebody's safety; and what's
    /// about that, the ask too.
    private func notesThatBear() async throws -> (notes: [String], guards: [String]) {
        guard let picker else { return ([], []) }
        let all = errand.notes + [errand.ask]
        guard let bear = errand.notes.isEmpty ? [] : try? await picker.picks(.bears(on: errand.ask), from: errand.notes), let guards = try? await picker.picks(.guards, from: all) else { throw Refusal.cantReadNotes }
        let guarding = all.indices.filter(guards.contains).map { all[$0] }
        state.withLock { $0.guards = guarding }
        return (errand.notes.indices.filter { bear.contains($0) || guards.contains($0) }.map { errand.notes[$0] }, guarding)
    }

    /// Which words of `texts` are facts about somebody's life, and what each is exchanged with.
    private func learnFacts(in texts: [String], guards: [String]) async throws {
        guard let picker else { return }
        let text = texts.joined(separator: "\n")
        let words = state.withLock { state in Facts.words(in: text) { state.table.pair(real: $0) != nil } }
        guard !words.isEmpty else { return }
        // Where it fails, every one of them may be private, and is covered; but never what's about safety.
        guard let picks = try? await picker.picks(.isPrivate(in: text), from: words) else {
            guard guards.isEmpty else { throw Refusal.cantReadNotes }
            return state.withLock { state in words.forEach { state.hide($0) } }
        }
        let facts = words.indices.filter(picks.contains).map { words[$0] }
        for word in facts where !Facts.isEffect(word, on: facts, in: guards) {
            // One the site itself offers, since Claude can work with that; else one of its kind.
            var others = Facts.offered(for: word, in: pages.withLock { $0 }).filter { !text.has($0) }
            if others.isEmpty {
                let near = Facts.near(word).filter { !text.has($0) }
                others = near.isEmpty ? [] : ((try? await picker.picks(.isLike(word, in: text), from: near)) ?? []).filter(near.indices.contains).sorted().map { near[$0] }
            }
            state.withLock { $0.addFact(word, others: others) }
        }
    }

    /// `page` without the lines that give a fact away by what they mean: "for runners", where a knee was.
    /// `whole`: the places of answers that were exchanged whole, whose words are the site's own beside each other.
    private func withoutTelling(_ page: Page, but whole: Set<Int>) async -> Page {
        let facts = state.withLock { $0.facts }
        guard let picker, !facts.isEmpty else { return page }
        let pieces = Page(title: page.title, lines: page.lines.filter { !whole.contains($0.place) }).texts.flatMap { $0.split(separator: "\n").map(String.init) }
        let new = state.withLock { state in Set(pieces.filter { $0.contains(where: \.isLetter) && !state.judged.contains($0) }).sorted { pieces.firstIndex(of: $0)! < pieces.firstIndex(of: $1)! } }
        if !new.isEmpty {
            let picks = (try? await picker.picks(.givesAway(facts), from: new)) ?? Set(new.indices)
            // What such a line is about is said, by the made-up fact: a danger that's only hinted at stays one.
            let telling = new.indices.filter(picks.contains).map { new[$0] }
            var about = [String: [String]](uniqueKeysWithValues: telling.map { ($0, []) })
            for fact in facts where !telling.isEmpty {
                let its = facts.count == 1 ? Set(telling.indices) : (try? await picker.picks(.givesAway([fact]), from: telling)) ?? Set(telling.indices)
                for index in its { about[telling[index]]!.append(fact.made) }
            }
            state.withLock { [about] state in
                for (line, made) in about { state.telling[line] = made.isEmpty ? facts.map(\.made) : made }
                state.judged.formUnion(new)
            }
        }
        let telling = state.withLock { $0.telling }
        func read(_ text: String) -> String { text.split(separator: "\n", omittingEmptySubsequences: false).map { line in telling[String(line)].map { "\(covered) (to do with \($0.joined(separator: " or ")))" } ?? String(line) }.joined(separator: "\n") }
        var page = page
        page.title = read(page.title)
        for index in page.lines.indices where !whole.contains(page.lines[index].place) {
            page.lines[index].words = read(page.lines[index].words)
            page.lines[index].question = page.lines[index].question.map(read)
            page.lines[index].holds = page.lines[index].holds.map(read)
        }
        return page
    }

    /// `shown` with each thing marked that would harm somebody a note is about. Claude knows another allergy
    /// than the real one, so what a page only implies has to be judged here, by the real page and the real note.
    /// What such a line is stays covered, unless the made-up one is in it: "baklava, not with apricots" would tell.
    private func withDangers(_ shown: Page, of page: Page) async throws -> Page {
        let guards = state.withLock { $0.guards }
        guard let picker, !guards.isEmpty else { return shown }
        func read(_ line: Line) -> String { line.words.replacing("\n", with: ", ") }
        let lines = Set(page.lines.map(read).filter { $0.contains(where: \.isLetter) }).sorted()
        for note in guards {
            let new = state.withLock { state in lines.filter { state.dangers[note]?[$0] == nil } }
            guard !new.isEmpty else { continue }
            guard let picks = try? await picker.picks(.harms(note), from: new) else { throw Refusal.cantReadNotes }
            state.withLock { state in for index in new.indices { state.dangers[note, default: [:]][new[index]] = picks.contains(index) } }
        }
        return state.withLock { state in
            var marked = shown
            for index in marked.lines.indices {
                guard let was = page.lines.first(where: { $0.place == marked.lines[index].place }) else { continue }
                for note in guards where state.dangers[note]?[read(was)] == true {
                    let made = state.facts.filter { note.has($0.real) }.map(\.made), words = marked.lines[index].words
                    if !made.isEmpty, !made.contains(where: words.has) {
                        marked.lines[index].words = words.split(separator: "\n").map { $0.contains(where: \.isLetter) ? covered : String($0) }.joined(separator: "\n")
                    }
                    marked.lines[index].words += made.isEmpty ? " (not with what's noted)" : " (not with \(made.joined(separator: " and ")))"
                }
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
