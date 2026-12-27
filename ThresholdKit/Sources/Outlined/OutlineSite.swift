import Outline

/// The real page behind an outline (DESIGN-Outline, section 4): Threshold's room over the
/// DevTools pipe, or a test's fake. Its elements are named by their index in its latest read,
/// which a new read replaces.
@MainActor
public protocol OutlineSite: AnyObject {
    /// The page as it is now: where it is, and its elements in reading order.
    func read() async throws -> PageRead
    /// A trusted click on the element, after it's scrolled into view.
    func click(_ element: Int) async throws
    /// The keyboard's focus to a field.
    func focus(_ element: Int) async throws
    /// Text into the focused field, over what it held.
    func insert(_ text: String) async throws
    /// A date or time box's value, set as the page's own calendar sets it, since the box takes no
    /// typed text. False when the box doesn't allow it.
    func set(_ value: String, in element: Int) async throws -> Bool
    func press(_ key: OutlineKey) async throws
    /// Returns once the page has settled after an action; reports whether it navigated.
    @discardableResult
    func settle() async throws -> Bool
    /// A second tab of the same browser, to look at another page of the site in while this one stays as it is
    /// (milestone 9, handing back); nil where there's none to be had.
    func beside() async throws -> (any SideTab)?
    /// Leaves the page that's open for the one at `url`, which is a plain read of it and presses nothing on the one that's left (milestone 9:
    /// home goes back once from the last page). Throws where no page was seen to come.
    func open(_ url: String) async throws
}

extension OutlineSite {
    public func beside() async throws -> (any SideTab)? { nil }
    public func open(_ url: String) async throws { throw OutlineHandlers.Stop(description: "nothing here opens another of the site's pages") }
}

/// A tab beside the run's own, for a page that's only looked at (`LookedAt`; milestone 9, handing back): it runs none of a page's
/// scripts, so what its site learns of it is that the page was asked for, and nothing after.
@MainActor
public protocol SideTab: AnyObject {
    /// Opens a page of `origin` by its address, which is a plain read of it and presses nothing, and reads it.
    func open(_ address: String, on origin: String) async throws -> PageRead
    func close() async throws
}

/// One read of the real page.
public struct PageRead: Sendable, Equatable {
    /// The page's origin, which must stay the site's.
    public var origin: String
    /// The page's path, which tells one page from the next.
    public var path: String
    /// The page's query with its "?", or nothing: a week's page may differ from the last by it alone.
    public var query: String
    public var elements: [PageElement]

    public init(origin: String, path: String, query: String = "", elements: [PageElement]) {
        self.origin = origin
        self.path = path
        self.query = query
        self.elements = elements
    }

    /// The page's address on its site.
    public var address: String { path + query }

    /// The elements that are the page's own, by its structure alone: outside the site's banner, menus
    /// and footer, and outside any search, which are the same on every page.
    var own: [Int] {
        let searches = Set(elements.filter { $0.structure.control == "search" }.compactMap(\.structure.form))
        return elements.indices.filter { index in
            let its = elements[index].structure
            return !its.landmark && !its.apart && its.control != "search" && !(its.form.map(searches.contains) ?? false)
        }
    }
}

/// The keys an outline takes (DESIGN-Outline, section 4): everything else is refused, ctrl+l,
/// ctrl+t and alt+Left among them.
public enum OutlineKey: String, Sendable, CaseIterable {
    case tab = "Tab"
    case shiftTab = "shift+Tab"
    case returnKey = "Return"
    case backSpace = "BackSpace"
    case delete = "Delete"
    case space = "space"
    case escape = "Escape"
    case up = "Up"
    case down = "Down"
    case left = "Left"
    case right = "Right"

    /// The key a combination names, as the room's door spells it, or nil when it isn't one an
    /// outline takes.
    public init?(combination: String) {
        let aliases = ["Enter": "Return", "KP_Enter": "Return", "Backspace": "BackSpace", "ISO_Left_Tab": "shift+Tab", "Esc": "Escape"]
        self.init(rawValue: aliases[combination] ?? combination)
    }

    /// What DevTools' `Input.dispatchKeyEvent` needs: the key, its code, its Windows key code,
    /// the text it types, and its modifiers.
    public var event: (key: String, code: String, keyCode: Int, text: String?, modifiers: Int) {
        switch self {
        case .tab: ("Tab", "Tab", 9, nil, 0)
        case .shiftTab: ("Tab", "Tab", 9, nil, 8)
        case .returnKey: ("Enter", "Enter", 13, "\r", 0)
        case .backSpace: ("Backspace", "Backspace", 8, nil, 0)
        case .delete: ("Delete", "Delete", 46, nil, 0)
        case .space: (" ", "Space", 32, " ", 0)
        case .escape: ("Escape", "Escape", 27, nil, 0)
        case .up: ("ArrowUp", "ArrowUp", 38, nil, 0)
        case .down: ("ArrowDown", "ArrowDown", 40, nil, 0)
        case .left: ("ArrowLeft", "ArrowLeft", 37, nil, 0)
        case .right: ("ArrowRight", "ArrowRight", 39, nil, 0)
        }
    }
}
