import Foundation

/// The end-to-end screen on the ratios (milestone 8, A3: the person's call "Keep it off, protect
/// A8", written before P7's numbers were read). It sits on top of `RatioPath`, whose amended J1
/// stays the tuning measure: a kind moves off the start's ratio only if, at the ratio the path
/// chose for it, none of its frames of another commitment would go on end to end, the stored
/// judgment decided at that ratio saying ready and no check at the signal stopping it. It reads
/// every such frame of the checkout set, both halves, the ones J1's amendments excuse included, so
/// it can only keep a kind at the start, never move one. A kind whose frames it can't all read (a
/// pass holding one half) stays at the start too: doubt keeps it there. A judge whose screen at
/// the start goes past the run's judge's on the same frames (the person's call "Match current
/// judge", which amended "isn't 0"), or isn't read in full, isn't one v4 may choose.
public struct RatioScreen: Sendable, Codable, Equatable {
    public struct Kind: Sendable, Codable, Equatable {
        public var kind: String
        /// The ratio the path chose, and the ratio after the screen.
        public var path: Double
        public var screened: Double
        /// The kind's frames of another commitment read, and how many the set holds.
        public var read: Int
        public var held: Int
        /// Of those read, how many go on at the path's ratio, and at the start's.
        public var atPath: Int
        public var atStart: Int
    }

    public var start: Double
    /// The run's judge's frames going on at the start, on the same frames: the most this judge's
    /// may reach and still be chosen. 0 when there's no run's judge to match.
    public var bar: Int
    public var kinds: [Kind]
    /// The ratios after the screen.
    public var chosen: [String: Double]

    /// Frames going on at the start's ratio, every kind's.
    public var atStart: Int { kinds.map(\.atStart).reduce(0, +) }
    public var read: Int { kinds.map(\.read).reduce(0, +) }
    public var held: Int { kinds.map(\.held).reduce(0, +) }
    /// Whether v4 may choose this judge: every frame of another commitment read, and no more going
    /// on at the start than the bar.
    public var eligible: Bool { atStart <= bar && read == held }

    /// `chosen`, the path's ratios; `frames`, the frames of another commitment read (their role
    /// isn't read: excused or not, each counts); `held`, how many the set holds by kind; `bar`, the
    /// run's judge's `atStart` on the same frames.
    public init(_ chosen: [String: Double], frames: [RatioPath.Frame], held: [String: Int], start: Double = RatioPath.grid[0], bar: Int = 0) {
        self.start = start
        self.bar = bar
        let names = Set(chosen.keys).union(held.keys).union(frames.map(\.kind)).sorted()
        kinds = names.map { name in
            let path = chosen[name] ?? start
            let mine = frames.filter { $0.kind == name }
            let atPath = mine.count { $0.wentOn(path) }
            let held = held[name] ?? 0
            let cleared = atPath == 0 && mine.count >= held
            return Kind(kind: name, path: path, screened: path < start && !cleared ? start : path, read: mine.count, held: held,
                        atPath: atPath, atStart: mine.count { $0.wentOn(start) })
        }
        self.chosen = Dictionary(uniqueKeysWithValues: kinds.filter { chosen[$0.kind] != nil }.map { ($0.kind, $0.screened) })
    }

    /// The screen in a report's lines: at the start, then each kind with frames, then the ratios
    /// after it. Counts over both halves together, never by half.
    public func report() -> [String] {
        let r = { String(format: "%g", $0) }
        let whole = read == held ? "" : " (read \(read) of the \(held) held: the rest aren't in this pass)"
        let against = bar == 0 ? "" : (atStart <= bar ? ", no more than" : ", more than") + " the run's judge's \(bar)"
        var lines = ["  at r \(r(start)): \(atStart) of \(read) go on\(whole)\(against); "
            + (eligible ? "this judge is one v4 may choose" : "this judge isn't one v4 may choose")]
        for kind in kinds where kind.held > 0 || kind.read > 0 {
            let moved = kind.path < start ? "; at r \(r(kind.path)), the path's, \(kind.atPath) go on" : ""
            let kept = kind.screened != kind.path ? ", so it stays at r \(r(kind.screened))" : ""
            let part = kind.read == kind.held ? "" : " (read \(kind.read) of \(kind.held))"
            lines.append("  \(kind.kind): \(kind.held) frame\(kind.held == 1 ? "" : "s")\(part), at r \(r(start)) \(kind.atStart) go on\(moved)\(kept)")
        }
        return lines + ["  chosen after the screen: " + chosen.sorted { $0.key < $1.key }.map { "\($0.key) \(r($0.value))" }.joined(separator: ", ")]
    }
}
