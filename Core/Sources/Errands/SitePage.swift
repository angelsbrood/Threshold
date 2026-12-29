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
        /// The person said no to it.
        case declined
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
    /// Done, and the page at rest again. Throws a `Snag`, or `HeldBack` when something mustn't leave. Whatever the deed is about to send
    /// waits for `mayLeave` first, until the next deed: true lets it go. Without one it goes.
    func act(_ deed: Deed, mayLeave: MayLeave?) async throws
    /// The page the link at `place` leads to, beside this one, which stays as it is: a decoy, from which only plain reads leave.
    /// Nil for what's no plain link.
    func beside(place: Int) async throws -> (any SitePage)?
    /// Closes a page that `beside` opened.
    func leave() async
    /// A picture of the page's shapes and colours around `place`, with the words of `shown` in it and none of its own.
    func picture(of shown: Page, around place: Int) async throws -> Data
}

/// A mask that can show a decoy: the page of the answer Claude believes it gave. What the key exchanges between the site's own answers
/// stays as the site has it, since that's just what Claude expects there. Everything else is hidden as on any page.
public protocol DecoyMasking: Masking {
    func decoy(_ page: Page) async throws -> Page
}

extension Key: DecoyMasking {}

/// A mask that says itself whether a page asks for one of the person's notes, and whether that may be told.
public protocol Reminding: Masking {
    /// Nil where by the key's own judgement nothing on `page`, the real one, or on those before it asks for `note`.
    func reminder(of note: String, for page: Page) async throws -> Reminder?
}

/// A note that something asks for. `words`: as Claude may hear it; nil where it stays home.
public struct Reminder: Sendable {
    public var words: String?
    public init(words: String?) { self.words = words }
}

/// Whether a request may leave, given whether it only asks for something, by its method.
public typealias MayLeave = @MainActor (_ isPlainRead: Bool) async -> Bool

extension SitePage {
    public func act(_ deed: Deed) async throws { try await act(deed, mayLeave: nil) }
    public func beside(place: Int) async throws -> (any SitePage)? { nil }
    public func leave() async {}
    public func picture(of shown: Page, around place: Int) async throws -> Data { throw Snag.gone }
}
