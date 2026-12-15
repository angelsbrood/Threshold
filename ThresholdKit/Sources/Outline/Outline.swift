// The outline (milestone 8, track C; DESIGN-Outline, sections 2 and 2.6): what an agent sees of a
// page on a site behind a sign-in. It's a value that can hold only numbers: each word of a label
// is its number in a committed word list, or the chip "unlisted"; each element carries an opaque
// id that's never drawn; and an element's place in the picture comes from the outline's own
// layout (`OutlineLayout`), never from the real page.
//
// Nothing in this file may hold a string, data or a URL, not even an enum's raw value:
// `OutlineTypeTests` walks every case through an encoder that refuses them. The table from ids to
// the real page's elements stays with Threshold's room.

/// One page's outline.
public struct Outline: Codable, Hashable, Sendable {
    /// The committed list its words are numbers in.
    public var list: WordList.ID
    /// The page's elements, in reading order.
    public var elements: [OutlineElement]
    /// The element that has the keyboard's focus, if any.
    public var focus: OutlineElement.ID?
    /// The first row in view: the outline's own scrolling, never the page's.
    public var window: Int

    public init(list: WordList.ID, elements: [OutlineElement], focus: OutlineElement.ID? = nil, window: Int = 0) {
        self.list = list
        self.elements = elements
        self.focus = focus
        self.window = window
    }

    public func element(_ id: OutlineElement.ID) -> OutlineElement? {
        elements.first { $0.id == id }
    }
}

/// One element of an outline: a heading, a text, a button, a link, a field, an option, a list's
/// item, a table's row or cell, or a blank row that pads a list.
public struct OutlineElement: Codable, Hashable, Sendable, Identifiable {
    /// Opaque, fresh for each outline, and never drawn.
    public struct ID: Codable, Hashable, Sendable {
        public var raw: UInt32
        public init(_ raw: UInt32) { self.raw = raw }
    }

    public var id: ID
    public var kind: OutlineKind
    public var label: [OutlineToken]
    public var value: OutlineValue
    /// How far it's indented: an option under its field, an item in its list.
    public var depth: UInt8

    public init(id: ID, kind: OutlineKind, label: [OutlineToken], value: OutlineValue = .none, depth: UInt8 = 0) {
        self.id = id
        self.kind = kind
        self.label = label
        self.value = value
        self.depth = depth
    }

    /// Whether the agent can act on it: a click, a focus, a choice.
    public var isActionable: Bool {
        switch kind {
        case .button, .link, .field, .checkbox, .option: true
        case .heading, .text, .listItem, .row, .cell, .padding: false
        }
    }
}

/// A word of a label: its number in the list, or "unlisted" for a run of words that aren't on it.
public enum OutlineToken: Codable, Hashable, Sendable {
    case word(UInt16)
    case unlisted
}

public enum OutlineKind: Codable, Hashable, Sendable {
    /// Levels 1 to 3.
    case heading(level: UInt8)
    case text
    case button
    case link
    case field(OutlineFieldKind)
    case checkbox
    /// One option of the choice field above it.
    case option
    case listItem
    case row
    case cell
    /// A blank row that pads a list or a table to its size's bucket.
    case padding
}

public enum OutlineFieldKind: Codable, Hashable, Sendable {
    case text
    case number
    case choice
    case date
    case time
    case file
}

/// A field's or an option's state.
public enum OutlineValue: Codable, Hashable, Sendable {
    case none
    case chip(OutlineChip)
    /// The text the agent typed, by its index in the agent's own record of what it typed.
    case typed(index: UInt16)
    case checked(Bool)
    case selected(Bool)
}

/// Threshold's own fixed words, drawn in place of what the agent can't see.
public enum OutlineChip: Codable, Hashable, Sendable {
    /// Words not on the list; with the field's kind when the page's structure states it.
    case unlisted(OutlineFieldHint?)
    case filledByThreshold
    case chosenByThreshold
    case chosenByYou
}

/// A field's kind as the page's own structure states it (an input's type, or its autocomplete
/// token's last part), never a model.
public enum OutlineFieldHint: UInt8, Codable, Hashable, Sendable, CaseIterable {
    case date = 1
    case time
    case dateAndTime
    case number
    case email
    case phone
    case name
    case address
    case file
    case password
    case code
}
