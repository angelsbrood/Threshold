import Foundation

/// How long one Face ID covers a release (milestone 6, decision 2). The Face ID that shows the
/// values also signs their release, but only within `reuse` of it: a tap on Send later than
/// that asks Face ID again, for the sending alone, so an iPhone left with the values showing
/// doesn't release them on someone else's tap.
public enum ReleaseWindow {
    /// Seconds from the Face ID that showed the values.
    public static let reuse: TimeInterval = 30

    /// True when a release at `now` needs a Face ID of its own: past `reuse` since
    /// `evaluatedAt`, or before it (the clock went back).
    public static func needsFreshFaceID(evaluatedAt: Date, now: Date) -> Bool {
        let elapsed = now.timeIntervalSince(evaluatedAt)
        return elapsed < 0 || elapsed > reuse
    }
}
