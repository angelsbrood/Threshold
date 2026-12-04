import Foundation
import Scanning
import Synchronization

/// Every frame the host sends into a room, on the door or the DevTools relay: counted, and
/// searched for patterns that must never cross into a room, such as a sign-in token's
/// prefix. Each pattern is sought in UTF-8 and in UTF-16LE.
public final class TrafficWatch: Sendable {
    public struct Snapshot: Sendable, Equatable {
        public var frames = 0
        public var bytes = 0
        /// How often each pattern turned up in what was sent.
        public var hits: [String: Int] = [:]
    }

    public let patterns: [String]
    private let needles: NeedleSet
    private let state: Mutex<Snapshot>

    public init(patterns: [String]) {
        self.patterns = patterns
        needles = NeedleSet(patterns)
        state = Mutex(Snapshot(hits: Dictionary(uniqueKeysWithValues: patterns.map { ($0, 0) })))
    }

    /// Notes one frame as it's sent.
    public func observe(_ frame: Data) {
        let found = ByteScan.data(frame, for: needles)
        state.withLock { snapshot in
            snapshot.frames += 1
            snapshot.bytes += frame.count
            for pattern in patterns { snapshot.hits[pattern, default: 0] += found.hits[pattern]?.total ?? 0 }
        }
    }

    public var snapshot: Snapshot { state.withLock { $0 } }
}
