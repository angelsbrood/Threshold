import Fields
import Local
import Synchronization

/// A component's pairer, counting the requests it makes (milestone 9, C3; the planner,
/// 2026-12-17): row 14 counts the local layer's requests from each component's own report, so a
/// request no component declared is still caught at the wire. A call with nothing to pair or
/// compare makes no request, as with `OMLXPairer`. Each requirement forwards to the same one of
/// the pairer it counts: the protocol's default `same(_:about:)` drops what the site says, so
/// it is implemented here too (track B's review, 2026-12-17).
final class CountedPairer: Pairer {
    let base: any Pairer
    private let made = Mutex(0)

    init(_ base: any Pairer) {
        self.base = base
    }

    var name: String { base.name }
    /// The requests made through it so far.
    var requests: Int { made.withLock { $0 } }

    func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] {
        if !decided.isEmpty { made.withLock { $0 += 1 } }
        return try await base.pair(decided, held: held)
    }

    func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] {
        if !pairs.isEmpty { made.withLock { $0 += 1 } }
        return try await base.same(pairs)
    }

    func same(_ pairs: [(decided: DecidedFact, held: Fact)], about: [[String]]) async throws -> [Double] {
        if !pairs.isEmpty { made.withLock { $0 += 1 } }
        return try await base.same(pairs, about: about)
    }

    func named(_ decided: [DecidedFact], items: [String]) async throws -> [[Double]] {
        if !decided.isEmpty { made.withLock { $0 += 1 } }
        return try await base.named(decided, items: items)
    }
}
