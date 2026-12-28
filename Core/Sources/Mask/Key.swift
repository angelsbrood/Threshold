import Foundation
import Synchronization

/// One errand's key (DESIGN-The-Loop, "The key"). It's in memory alone: it can't be written to a file,
/// and printed it says nothing.
public final class Key: Masking {
    /// Why something Claude wrote isn't let through. It names nothing real, so Claude may be told it.
    public enum Refusal: Error, Equatable, CustomStringConvertible {
        case holdsCover, holdsHalf

        public var description: String {
            switch self {
            case .holdsCover: "\(covered) stands for something that can't be told, so it can't be written either."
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
        let notes = await notesThatBear()
        await learnFacts(in: [errand.ask] + notes)
        return state.withLock { state in
            let details = State.told.compactMap { field, label in errand.details[field].map { "\(label): \(state.shown(field == "bday" ? State.spelled($0) : $0))" } }
            return ([state.shown(errand.ask)] + (notes.isEmpty ? [] : ["", "What the person has noted that bears on it:"] + notes.map { state.shown($0) })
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
        return await withoutTelling(shown, but: whole)
    }

    // MARK: - What only a local model can say

    /// Whether a word that may be a name is one. Where nobody can say, it is: a made-up name for a word that's
    /// the site's own costs Claude its sense, and tells nothing.
    private func settleNames() async {
        let unsure = state.withLock { $0.unsure }
        guard !unsure.isEmpty else { return }
        let things = unsure.map { "\"\($0.name.words)\" in the line: \($0.line)" }
        let picks = try? await picker?.picks(.isName, from: things)
        state.withLock { $0.settle(picks ?? Set(unsure.indices)) }
    }

    /// The notes that make a difference to this errand; none where nobody can say.
    private func notesThatBear() async -> [String] {
        guard let picker, !errand.notes.isEmpty, let picks = try? await picker.picks(.bears(on: errand.ask), from: errand.notes) else { return [] }
        return errand.notes.indices.filter(picks.contains).map { errand.notes[$0] }
    }

    /// Which words of `texts` are facts about somebody's life, and what each is exchanged with.
    private func learnFacts(in texts: [String]) async {
        guard let picker else { return }
        let text = texts.joined(separator: "\n")
        let words = state.withLock { state in Facts.words(in: text) { state.table.pair(real: $0) != nil } }
        guard !words.isEmpty else { return }
        // Where it fails, every one of them may be private, and is covered.
        guard let picks = try? await picker.picks(.isPrivate(in: text), from: words) else { return state.withLock { state in words.forEach { state.addFact($0, others: []) } } }
        for word in words.indices.filter(picks.contains).map({ words[$0] }) {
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
            state.withLock { state in
                state.telling.formUnion(new.indices.filter(picks.contains).map { new[$0] })
                state.judged.formUnion(new)
            }
        }
        let telling = state.withLock { $0.telling }
        func read(_ text: String) -> String { text.split(separator: "\n", omittingEmptySubsequences: false).map { telling.contains(String($0)) ? covered : String($0) }.joined(separator: "\n") }
        var page = page
        page.title = read(page.title)
        for index in page.lines.indices where !whole.contains(page.lines[index].place) {
            page.lines[index].words = read(page.lines[index].words)
            page.lines[index].question = page.lines[index].question.map(read)
            page.lines[index].holds = page.lines[index].holds.map(read)
        }
        return page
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
