import Foundation

/// One event, as the judge sees it: a number, a title and its dates. Not its identifier, calendar
/// or anything else the broker holds.
public struct JudgeCandidate: Sendable, Equatable, Hashable {
    /// 1 to the number of candidates: the judge's pick names one.
    public var number: Int
    public var title: String
    public var interval: DateInterval

    public init(number: Int, title: String, interval: DateInterval) {
        self.number = number
        self.title = title
        self.interval = interval
    }
}

/// Whether a judge can run now.
public enum JudgeAvailability: Sendable, Equatable {
    case available
    /// It can't: Apple Intelligence is off, not ready, or the device isn't eligible. The words go
    /// to logs only.
    case unavailable(String)
}

/// The grant's judged step (milestone 6 grants, item 4): which event, if any, the "about" words
/// name. A model decides it, so it's measured, not proved (`threshold-dev grants eval`). It sees
/// only the candidates' titles and dates and the words.
public protocol AboutJudge: Sendable {
    func availability() async -> JudgeAvailability
    /// The number of the candidate `about` names, or nil for none of them.
    func pick(about: String, among candidates: [JudgeCandidate]) async throws -> Int?
}

/// A judge written down, for tests and the fixture: it picks the first candidate whose title
/// holds every one of its words, case and articles ("the", "my") ignored, or none. It records
/// what it was shown.
public final class ScriptedJudge: AboutJudge, @unchecked Sendable {
    private let lock = NSLock()
    private let available: JudgeAvailability
    private let words: [String]?
    private var _shown: [[JudgeCandidate]] = []

    /// `words`, when given, are what it looks for in place of the "about" words' own.
    public init(available: JudgeAvailability = .available, words: [String]? = nil) {
        self.available = available
        self.words = words
    }

    /// The candidates it was shown, call by call.
    public var shown: [[JudgeCandidate]] { lock.withLock { _shown } }

    public func availability() async -> JudgeAvailability {
        available
    }

    static let articles: Set<String> = ["the", "a", "an", "my", "our"]

    public func pick(about: String, among candidates: [JudgeCandidate]) async throws -> Int? {
        lock.withLock { _shown.append(candidates) }
        let looking = (words ?? about.split(separator: " ").map(String.init)).map { $0.lowercased() }.filter { !Self.articles.contains($0) }
        return candidates.first { candidate in
            looking.allSatisfy { candidate.title.lowercased().contains($0) }
        }?.number
    }
}
