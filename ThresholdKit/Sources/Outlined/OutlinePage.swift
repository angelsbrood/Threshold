import Outline

/// The real page behind an outlined run (DESIGN-Outline, section 5): the site the outline is
/// built from, what a scripted walk asks of it by the kit's element ids, and its pipe, which
/// closes before the handoff attaches its own (the room's relay serves one connection at a time).
@MainActor
public protocol OutlinePage: OutlineSite {
    /// The index, in the latest read, of the element carrying the page's own id.
    func index(ofElementID id: String) async throws -> Int?
    /// The index, in the latest read, of a link to `path`.
    func index(ofLinkTo path: String) async throws -> Int?
    /// The page's own ids that start with `prefix`, in the page's order.
    func elementIDs(withPrefix prefix: String) async throws -> [String]
    func close()
    /// How long each page took to load, the first included; none from a page with no loading.
    var loads: [Duration] { get }
}

extension OutlinePage {
    public var loads: [Duration] { [] }
}

extension DevToolsOutlineSite: OutlinePage {}
