import Foundation
import Mask

/// One thing done on the real page. `place` is a line's, as `read` gave it last.
public enum Deed: Sendable, Equatable {
    case press(place: Int)
    /// The box holds `words` and nothing else afterwards.
    case write(String, place: Int)
    /// A tick or an answer.
    case choose(place: Int)
    case back
}

/// Why a deed wasn't done. Claude is told which it was in Threshold's own words (`Talk`), and nothing else.
public enum Snag: String, Error, Sendable, Codable {
    /// The line isn't there any more, or something lies over it.
    case gone
    /// A box that takes only a date, a time or a number, and got something else.
    case wrongShape
    /// There's no page to go back to.
    case first
    /// The site didn't answer in time.
    case slow
}

/// Something was about to leave for the site that mustn't. The errand ends there.
public struct HeldBack: Error, Sendable, Equatable {
    public enum Why: String, Sendable, Codable {
        /// It held a made-up detail.
        case madeUp
        /// It was for another site than the errand's.
        case elsewhere
        /// What it held couldn't be read, so it couldn't be searched.
        case unreadable
    }

    public var why: Why
    public init(_ why: Why) { self.why = why }
}

/// The real page in the room, or a test's stand-in. It holds only what's real and talks to the site;
/// nothing it returns goes to Claude but through the mask.
@MainActor
public protocol SitePage: AnyObject {
    /// The page once it has come to rest.
    func read() async throws -> Page
    /// Done, and the page at rest again. Throws a `Snag`, or `HeldBack` when something mustn't leave.
    func act(_ deed: Deed) async throws
}
