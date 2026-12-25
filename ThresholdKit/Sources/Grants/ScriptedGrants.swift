import Foundation

/// A grant channel with scripted outcomes, for tests and threshold-dev's scripted runs: it
/// answers each grant with `answer`'s outcome, and keeps the grants it was asked.
public final class ScriptedGrants: GrantChannel, @unchecked Sendable {
    public let task: UUID
    public let checksSiteTimes: Bool
    private let offered: [GrantSource]
    private let answer: @Sendable (Grant) throws -> GrantOutcome
    private let lock = NSLock()
    private var grants: [Grant] = []

    public init(task: UUID = UUID(), sources: [GrantSource] = [.calendar], checksSiteTimes: Bool = true, answer: @escaping @Sendable (Grant) throws -> GrantOutcome) {
        self.task = task
        offered = sources
        self.checksSiteTimes = checksSiteTimes
        self.answer = answer
    }

    public var sources: [GrantSource] {
        get async { offered }
    }

    /// The grants asked, in order.
    public var asked: [Grant] { lock.withLock { grants } }

    public func ask(_ grant: Grant) async throws -> GrantReply {
        lock.withLock { grants.append(grant) }
        let outcome = try answer(grant)
        return GrantReply(outcome: outcome, wire: try JSONEncoder().encode(GrantAnswer(grant: grant.id, outcome: outcome)))
    }
}
