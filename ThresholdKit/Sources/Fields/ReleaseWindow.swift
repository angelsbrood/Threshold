import Foundation

/// How long one Face ID covers a release (milestone 6, decision 2). The Face ID that shows the
/// values also signs their release, but only within `reuse` of it: a tap on Send later than
/// that asks Face ID again, for the sending alone, so an iPhone left with the values showing
/// doesn't release them on someone else's tap.
public enum ReleaseWindow {
    /// Seconds from the Face ID that showed the values.
    public static let reuse: TimeInterval = 30

    /// The first moment a release needs a Face ID of its own: `reuse` after `evaluatedAt`. The
    /// sheet's button changes its words then, from "Send" to "Send with Face ID".
    public static func end(evaluatedAt: Date) -> Date {
        evaluatedAt.addingTimeInterval(reuse)
    }

    /// True when a release at `now` needs a Face ID of its own: from `end` on, or before
    /// `evaluatedAt` (the clock went back). The window is half-open, so the button's words and
    /// what a tap does agree at its end too (2026-12-09).
    public static func needsFreshFaceID(evaluatedAt: Date, now: Date) -> Bool {
        now < evaluatedAt || now >= end(evaluatedAt: evaluatedAt)
    }
}
