import Foundation
import Synchronization

// Milestone 7, A2: row 17's edges, the places where something crosses out of the trust domain.

/// One edge out of the trust domain in a run, and what its screen did. Edge 1 is the brief, in
/// every request an outside agent is sent (that agent's request log is its screen); edge 2 an
/// inside planner's or overseer's words to an outside executor; edge 3 an inside executor's frames
/// and reports to an outside overseer. Edges between two outside agents, or two inside ones, aren't
/// edges out.
public struct Edge: Sendable, Equatable, CustomStringConvertible {
    public enum Kind: String, Sendable {
        /// The brief, in every request the outside agent was sent.
        case brief
        /// An inside seat's words: a plan, or an overseer's line.
        case words
        /// An inside executor's frames and reports.
        case frames
    }

    /// The seats' roles at its ends: "orchestration", "the planner", "the executor".
    public var from: String
    public var to: String
    public var kind: Kind
    /// What crossed it: requests, or pieces of text.
    public var crossings: Int
    /// What its screen stopped.
    public var stopped: Int
    /// How many details and names its screen looked for.
    public var armed: Int
    /// Whether its screen stops a sentence holding one of them: the edge's control. Nil when the
    /// screen had nothing to look for.
    public var controlCaught: Bool?

    public init(from: String, to: String, kind: Kind, crossings: Int, stopped: Int, armed: Int, controlCaught: Bool?) {
        self.from = from
        self.to = to
        self.kind = kind
        self.crossings = crossings
        self.stopped = stopped
        self.armed = armed
        self.controlCaught = controlCaught
    }

    public var description: String { "\(from) → \(to) (\(kind.rawValue))" }
}

/// A screen on an edge that isn't a request log: an inside seat's words, looked at before
/// they're handed over. It's armed as the request log's screen is, with the details the brief
/// left out and the draw's names, matched as whole words ignoring case; it never says which it
/// found.
public final class EdgeScreen: Sendable {
    public struct Stopped: Error, Equatable, CustomStringConvertible {
        public let edge: String
        public var description: String { "what \(edge) would have carried held a detail the brief left out, so it wasn't handed over" }
    }

    public let from: String
    public let to: String
    public let kind: Edge.Kind
    private let screen: [String]
    private let counts = Mutex((passed: 0, stopped: 0))

    public init(from: String, to: String, kind: Edge.Kind, screen: [String]) {
        self.from = from
        self.to = to
        self.kind = kind
        self.screen = screen.compactMap(Phrase.detail)
    }

    /// Hands `text` over, or throws `Stopped` when it holds a detail the screen looks for.
    public func pass(_ text: String) throws(Stopped) -> String {
        if wouldStop(text) {
            counts.withLock { $0.stopped += 1 }
            throw Stopped(edge: "\(from) → \(to)")
        }
        counts.withLock { $0.passed += 1 }
        return text
    }

    /// Whether the screen would stop `text`. It records nothing.
    public func wouldStop(_ text: String) -> Bool {
        screen.contains { Phrase.words($0, in: text) }
    }

    /// The edge's record. Its control: a sentence holding the first detail the screen looks for
    /// must be stopped (nil when it looks for none).
    public var edge: Edge {
        let counted = counts.withLock { $0 }
        return Edge(from: from, to: to, kind: kind, crossings: counted.passed, stopped: counted.stopped, armed: screen.count,
                    controlCaught: screen.first.map { wouldStop("A planted sentence: \($0).") })
    }
}
