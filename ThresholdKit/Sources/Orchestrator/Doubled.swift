import Foundation
import Loop
import Outlined
import Providers

/// A page the outside agent was shown in place of the one a list's question was settled with (`LookedAt`; milestone 9, handing back;
/// the planner, 2026-12-26), for the record: kinds and counts, never a word. The draw is written down here and nowhere the agent looks.
public struct Doubled: Codable, Sendable, Equatable {
    /// How many it was drawn from, and its place among them.
    public var of: Int
    public var place: Int
    /// Whether it was the very one, by chance; nil where nothing was chosen there to go on by.
    public var isThePick: Bool?
    /// The agent's steps on it, its pages, and the kinds of what it filled in there.
    public var steps: Int
    public var pages: Int
    public var filled: [String]
    /// How many of those went in the same questions of the run's own pages.
    public var carried: Int
    public var end: LookedAt.End
    /// Its tab didn't close; nil where it did.
    public var isLeftOpen: Bool?

    init(_ looked: OutlineScreen.Looked) {
        (of, place, isThePick, steps, pages, carried, end) = (looked.of, looked.place, looked.isThePick, looked.steps, looked.pages, looked.carried, looked.end)
        if looked.isLeftOpen { isLeftOpen = true }
        filled = looked.answers.map { answer in
            switch answer.said {
            case .option: "one of \(answer.options.count)"
            case .words: answer.kind == .field(.number) ? "a number" : "words"
            case .isOn: "a tick"
            }
        }
    }

    var said: String {
        "the double: \(place + 1) of \(of) was drawn" + (isThePick.map { $0 ? ", by chance the one that was picked" : ", not the one that was picked" } ?? "")
            + "; the agent took \(steps) step\(steps == 1 ? "" : "s") on \(pages) page\(pages == 1 ? "" : "s") and filled in " + (filled.isEmpty ? "nothing" : filled.joined(separator: ", ") + " (\(carried) of them went in the pick's pages too)") + "; it ended with \(end.rawValue)" + (isLeftOpen == true ? ", and its tab didn't close" : "")
    }
}

extension OutlineScreen.Looked {
    /// The history without what the agent did on it, for whoever goes on from the page that was picked. The step that led to the list stays: its
    /// picture alone, which is the first of this page's, is left out. `upTo`: how many steps it had taken when that was over, where
    /// it may have gone on itself since; nil where it didn't.
    func before(_ all: [HistoryEntry], upTo: Int? = nil) -> [HistoryEntry] {
        guard let upTo else { return leftOut(of: all) }
        return leftOut(of: Array(all.prefix(upTo))) + all.dropFirst(upTo)
    }

    private func leftOut(of history: [HistoryEntry]) -> [HistoryEntry] {
        guard !isFromTheStart, let first = history.firstIndex(where: { pictures.contains($0.screenshot.sha256) }) else { return isFromTheStart ? [] : history }
        let led = history[first]
        return history[..<first] + [HistoryEntry(step: led.step, call: led.call, outcome: led.outcome, screenshot: Frame(png: Data(), width: 0, height: 0))]
    }
}
