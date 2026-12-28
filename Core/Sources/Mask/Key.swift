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
    private let state: Mutex<State>

    public init(_ errand: Errand, draw: any RandomNumberGenerator & Sendable = SystemRandomNumberGenerator()) {
        self.errand = errand
        state = Mutex(State(errand, draw: Draw(source: draw)))
    }

    public func told() async throws -> String {
        state.withLock { state in
            let details = State.told.compactMap { field, label in errand.details[field].map { "\(label): \(state.shown(field == "bday" ? State.spelled($0) : $0))" } }
            return ([state.shown(errand.ask)] + (details.isEmpty ? [] : ["", "The person's details, for a box that asks:"] + details)).joined(separator: "\n")
        }
    }

    public func shown(_ page: Page) async throws -> Page {
        state.withLock { state in
            state.learn(page.texts)
            var shown = page
            shown.title = state.shown(page.title)
            for index in shown.lines.indices {
                shown.lines[index].words = state.shown(page.lines[index].words)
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
            return shown
        }
    }

    public func real(_ words: String, for line: Line?) async throws -> String {
        guard !words.contains(covered.first!) else { throw Refusal.holdsCover }
        let real = state.withLock { $0.real(words, for: line) }
        guard madeUp(in: real).isEmpty else { throw Refusal.holdsHalf }
        return real
    }

    public func madeUp(in sent: String) -> [String] { Sent(sent).holds(state.withLock { $0.marks }) }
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
