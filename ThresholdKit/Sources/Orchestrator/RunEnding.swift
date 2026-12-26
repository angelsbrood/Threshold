import Fields
import Foundation
import Link

/// How a run ended, as its folder records it beside `report.txt`, in `ending.json` (milestone 9,
/// C4): the card's state and stop for its end, whether it found an answer, its own check of its
/// end against what its site expects, and how many of its checks failed. The sitting reads a
/// run's ending here, never from a report line's words. It names no value.
public struct RunEnding: Codable, Equatable, Sendable {
    /// The phone's card for the run, when a phone started it.
    public var card: UUID?
    /// The card's state for the end: completed, refused, failed…
    public var state: LinkWire.CardState
    /// Why it stopped short, in the person's terms; nil when it completed or answered.
    public var stop: StopReason?
    /// It found what it asked, and committed to nothing.
    public var answered: Bool
    /// The run's own check of its end against what its site expects; nil when it made none.
    public var asExpected: Bool?
    /// The report's failed checks, that one's included.
    public var failures: Int

    public static let file = "ending.json"

    public init(card: UUID? = nil, state: LinkWire.CardState, stop: StopReason? = nil, answered: Bool = false, asExpected: Bool? = nil, failures: Int = 0) {
        self.card = card
        self.state = state
        self.stop = stop
        self.answered = answered
        self.asExpected = asExpected
        self.failures = failures
    }

    /// The ending of a run whose end is `end`, or that ended with none, stopped by `stop` or a
    /// step's failure. The states are the card's, as the phone's task gives them
    /// (`PhoneTask.outcome`): a run stopped by a decision, Threshold's own or the person's, is
    /// refused (`StopReason.turnedDown`); any other with no end failed.
    public init(card: UUID?, end: RunEnd?, stop: StopReason?, asExpected: Bool?, failures: Int = 0) {
        switch end {
        case .completed?: self.init(card: card, state: .completed, asExpected: asExpected, failures: failures)
        case .answered?: self.init(card: card, state: .completed, answered: true, asExpected: asExpected, failures: failures)
        case let end?: self.init(card: card, state: end.card.state, stop: end.stop, asExpected: asExpected, failures: failures)
        case nil:
            let stop = stop ?? .providerFailed
            self.init(card: card, state: stop.turnedDown ? .refused : .failed, stop: stop, asExpected: asExpected, failures: failures)
        }
    }

    /// The run in `folder`'s ending, or nil when it recorded none.
    public static func read(_ folder: URL) -> RunEnding? {
        (try? Data(contentsOf: folder.appending(path: file))).flatMap { try? JSONDecoder().decode(RunEnding.self, from: $0) }
    }

    /// Writes it in `folder`, as `file`.
    public func write(to folder: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(self).write(to: folder.appending(path: Self.file), options: .atomic)
    }

    /// An ending as the sitting's asks name one: `completed`, `answered`, or a stop's own name
    /// (`judged`, `form-refused`…).
    public enum Expected: Equatable, Sendable, CustomStringConvertible {
        case completed
        case answered
        case stopped(StopReason)

        public init?(_ name: String) {
            switch name {
            case "completed": self = .completed
            case "answered": self = .answered
            default:
                guard let stop = StopReason(rawValue: name) else { return nil }
                self = .stopped(stop)
            }
        }

        public var description: String {
            switch self {
            case .completed: "completed"
            case .answered: "answered"
            case .stopped(let stop): stop.rawValue
            }
        }
    }

    /// Whether this is the ending `expected` names.
    public func `is`(_ expected: Expected) -> Bool {
        switch expected {
        case .completed: state == .completed && !answered && stop != .leftAlone
        case .answered: state == .completed && answered
        case .stopped(let reason): stop == reason
        }
    }

    /// The failed checks other than the run's own check of its end, which a run that ends as the
    /// sitting expects, and not as its site does, fails: none of them is excused.
    public var otherFailures: Int {
        failures - (asExpected == false ? 1 : 0)
    }

    /// The ending in its own terms.
    public var named: String {
        if state == .completed { return answered ? "answered" : stop == .leftAlone ? "left alone" : "completed" }
        return "\(state.rawValue), \(stop?.rawValue ?? "no stop")"
    }
}
