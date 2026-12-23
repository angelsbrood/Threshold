import Foundation

/// One element of the real page as Threshold reads it (DESIGN-Outline, section 4, stage 4). Its
/// text stays on Threshold's side: the builder turns it into word numbers and chips, and only
/// the outline goes on.
public struct PageElement: Sendable, Equatable {
    public enum Value: Sendable, Equatable {
        case none
        /// A field's text, as the page holds it.
        case text(String)
        case checked(Bool)
        case selected(Bool)
    }

    public var kind: OutlineKind
    /// What the page shows for it: a heading's or a button's text, or a field's label.
    public var text: String
    /// The field's kind as the page's structure states it.
    public var hint: OutlineFieldHint?
    public var value: Value
    public var depth: UInt8
    /// Whether it has the keyboard's focus.
    public var focused: Bool
    /// What a handler did with it (DESIGN-Outline, section 6), or nil.
    public var handled: Handling?
    /// What the handlers read of its structure (milestone 8, C3): Threshold's side only, never
    /// drawn and never in the outline.
    public var structure: PageStructure

    /// A handler's mark on an element: drawn as Threshold's chip, and the agent's actions on it
    /// refused, but for a click on a link or button Threshold chose, which goes on.
    public enum Handling: Sendable, Equatable {
        case chosenByThreshold
        case filledByThreshold
        case chosenByYou
        /// Part of a choice a handler made: drawn as it is, and not the agent's to act on.
        case handledElsewhere
    }

    public init(kind: OutlineKind, text: String, hint: OutlineFieldHint? = nil, value: Value = .none, depth: UInt8 = 0, focused: Bool = false,
                handled: Handling? = nil, structure: PageStructure = PageStructure()) {
        self.structure = structure
        self.kind = kind
        self.text = text
        self.hint = hint
        self.value = value
        self.depth = depth
        self.focused = focused
        self.handled = handled
    }
}

/// An element's structure as the handlers read it in Threshold's room (DESIGN-Outline, section
/// 6): what triggers a handler is structure, never a model and never the page's words alone.
public struct PageStructure: Sendable, Equatable {
    /// The `autocomplete` attribute's tokens, lower case.
    public var autocomplete: [String]
    /// A control's type: an input's (`password`, `file`, `number`, `date`, `radio`, …),
    /// `textarea`, `select`, or empty for anything else.
    public var control: String
    public var required: Bool
    /// Its form, by its place among the page's forms, or nil.
    public var form: Int?
    /// The choice it's part of, by the page's count of them: a select and its options, a radio
    /// group, or the links or buttons of one list. Nil: none.
    public var group: Int?
    /// The date or time it stands for, as the page states it (a `datetime`, or a date or time
    /// control's or option's value), or nil.
    public var when: String?
    /// A link's address as the page writes it (milestone 8, C6), for matching a choice's rows to
    /// the endpoint's own records on Threshold's side; nil for anything else. Never in an outline.
    public var target: String?
    /// The question its choice asks, as the page writes it (milestone 8, C6): a radio's
    /// fieldset legend, or a select's label, for the local layer's question on Threshold's side
    /// ("How many"); nil for anything else. Never in an outline.
    public var legend: String?
    /// The numbers a number field takes, as the page states them (milestone 9, B3), for filling a
    /// limit's own number on Threshold's side; nil for anything else. Never in an outline.
    public var takes: NumbersTaken?

    public init(autocomplete: [String] = [], control: String = "", required: Bool = false, form: Int? = nil, group: Int? = nil, when: String? = nil,
                target: String? = nil, legend: String? = nil, takes: NumbersTaken? = nil) {
        self.autocomplete = autocomplete
        self.control = control
        self.required = required
        self.form = form
        self.group = group
        self.when = when
        self.target = target
        self.legend = legend
        self.takes = takes
    }
}

/// The numbers a page's number field takes, by its own attributes (HTML's rules): from its least to
/// its most, in steps from its base.
public struct NumbersTaken: Sendable, Equatable {
    public var least: Decimal?
    public var most: Decimal?
    /// Nil for any number ("any").
    public var step: Decimal?
    /// Where the steps start.
    public var base: Decimal

    public init(least: Decimal? = nil, most: Decimal? = nil, step: Decimal? = 1, base: Decimal? = nil) {
        self.least = least
        self.most = most
        self.step = step
        self.base = base ?? least ?? 0
    }

    /// From the attributes as the page writes them: a missing or unreadable step is 1, and the
    /// steps start at the least number, else at the value the page set, else at 0.
    public init(min: String?, max: String?, step: String?, value: String?) {
        func number(_ words: String?) -> Decimal? { words.flatMap { Decimal(string: $0.trimmingCharacters(in: .whitespaces), locale: Locale(identifier: "en_US_POSIX")) } }
        let steps = number(step).flatMap { $0 > 0 ? $0 : nil } ?? 1
        self.init(least: number(min), most: number(max), step: step?.trimmingCharacters(in: .whitespaces).lowercased() == "any" ? nil : steps, base: number(min) ?? number(value))
    }

    public func contains(_ number: Decimal) -> Bool {
        if let least, number < least { return false }
        if let most, number > most { return false }
        guard let step else { return true }
        var steps = (number - base) / step, whole = Decimal()
        NSDecimalRound(&whole, &steps, 0, .plain)
        return whole * step == number - base
    }
}

/// Writes an outline from the page's elements, the committed list and the agent's own record of
/// what it typed. Nothing else reaches the outline.
public enum OutlineBuilder {
    /// A page with more elements than this stops the run (DESIGN-Outline, section 4, stage 4).
    public static let mostElements = 400

    public struct Refusal: Error, CustomStringConvertible, Equatable {
        public var description: String
    }

    public struct Built: Sendable, Equatable {
        public var outline: Outline
        /// Each element's index in the page's elements: the table back to the real page, which
        /// stays with Threshold.
        public var handles: [OutlineElement.ID: Int]
    }

    /// The outline of `elements`. Ids are numbered from `firstID`, so each outline's are fresh
    /// when the caller moves it on. Kind chips name a field's kind only when `kindChips`.
    public static func build(_ elements: [PageElement], list: WordList, typed: [String], firstID: UInt32,
                             window: Int = 0, kindChips: Bool = true) throws -> Built {
        guard elements.count <= mostElements else {
            throw Refusal(description: "the page holds \(elements.count) elements; an outline holds at most \(mostElements)")
        }
        var outlined: [OutlineElement] = []
        var handles: [OutlineElement.ID: Int] = [:]
        var focus: OutlineElement.ID?
        for (index, element) in elements.enumerated() {
            guard element.kind != .padding else { throw Refusal(description: "padding is the outline's own, never the page's") }
            let id = OutlineElement.ID(firstID &+ UInt32(index))
            outlined.append(OutlineElement(id: id, kind: element.kind, label: list.tokens(element.text),
                                           value: value(element, typed: typed, kindChips: kindChips), depth: element.depth))
            handles[id] = index
            if element.focused { focus = id }
        }
        var outline = Outline(list: list.id, elements: outlined, focus: focus, window: 0)
        outline = OutlineLayout.scrolled(outline, by: window)
        return Built(outline: outline, handles: handles)
    }

    /// A field's text is the agent's own when it's exactly what the agent typed (the latest such
    /// entry); anything else the page holds is a chip.
    static func value(_ element: PageElement, typed: [String], kindChips: Bool) -> OutlineValue {
        switch element.handled {
        case .chosenByThreshold?: return .chip(.chosenByThreshold)
        case .filledByThreshold?: return .chip(.filledByThreshold)
        case .chosenByYou?: return .chip(.chosenByYou)
        case .handledElsewhere?, nil: break
        }
        switch element.value {
        case .none: return .none
        case .checked(let checked): return .checked(checked)
        case .selected(let selected): return .selected(selected)
        case .text(let text):
            if text.isEmpty { return .none }
            if let index = typed.lastIndex(of: text), index <= Int(UInt16.max) { return .typed(index: UInt16(index)) }
            return .chip(.unlisted(kindChips ? element.hint : nil))
        }
    }
}

extension OutlineFieldHint {
    /// A field's kind as the page's structure states it: its autocomplete token's last part, else
    /// its input type. Nil when neither says.
    public init?(inputType type: String, autocomplete: String) {
        let token = autocomplete.split(separator: " ").last.map(String.init) ?? ""
        switch token {
        case "name", "given-name", "family-name", "additional-name", "nickname", "cc-name": self = .name
        case "email", "username": self = .email
        case "tel", "tel-national", "tel-local": self = .phone
        case "street-address", "address-line1", "address-line2", "address-level1", "address-level2", "postal-code", "country", "country-name": self = .address
        case "current-password", "new-password": self = .password
        case "one-time-code": self = .code
        case "bday": self = .date
        default:
            switch type {
            case "date", "month", "week": self = .date
            case "time": self = .time
            case "datetime-local": self = .dateAndTime
            case "number": self = .number
            case "email": self = .email
            case "tel": self = .phone
            case "file": self = .file
            case "password": self = .password
            default: return nil
            }
        }
    }
}
