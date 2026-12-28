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

/// The real page in the room, or a test's stand-in. It holds only what's real and talks to the site;
/// nothing it returns goes to Claude but through the mask.
@MainActor
public protocol SitePage: AnyObject {
    /// The page once it has come to rest.
    func read() async throws -> Page
    func act(_ deed: Deed) async throws
}
