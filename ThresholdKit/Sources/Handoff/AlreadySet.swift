import Fields
import Foundation

/// Something a site's form already has set when Threshold reads it (milestone 9, m9-already-set.md):
/// a ticked box, a chosen radio or menu entry, words in a box. The browser sends it with the rest,
/// so unless Threshold fills it over, it's a line of the last page like any other, put there by the
/// site: the person sees it before Face ID, and the release signs it.
///
/// A hidden input isn't here. It has no words a person could read, only a name for the site's own
/// programs, so code can't tell a basket's number from an insurance added; and it's no different
/// from what the site does on its own server. It's never read, and the run's report counts it.
public struct AlreadySet: Sendable, Equatable {
    public enum State: Sendable, Equatable {
        /// A ticked box, or a drawn one that states it's on.
        case on
        /// One entry chosen among several, in its own words: a radio's label, a menu's entry.
        case chosen(String)
        /// What a box holds.
        case holds(String)
        /// A detail of the person's, by the box's token or type. What it holds isn't read.
        case detail
    }

    /// The control, as `FormControl.id` has it; nil for a drawn one, which the form doesn't hold, and
    /// for a name the form would send that none of its controls has.
    public var control: String?
    public var type: String
    /// The site's words for it: a box's label, a radio group's heading.
    public var label: String
    public var state: State
    /// The same in the box's own words, where `label` and `state` have those beside it too (`RowWords`): a site's record calls it by
    /// what its form says, never by what its page writes next to it.
    public var own: Own?

    public struct Own: Sendable, Equatable {
        public var label: String
        public var state: State

        public init(label: String, state: State) {
            self.label = label
            self.state = state
        }
    }

    public init(control: String? = nil, type: String, label: String, state: State, own: Own? = nil) {
        self.control = control
        self.type = type
        self.label = label
        self.state = state
        self.own = own
    }

    /// The line of the last page it is, in the site's own words and set by the site; nil when it
    /// has no words a person could know it by, or is a detail of theirs.
    public var line: Fact? { Self.line(type, label, state) }
    /// That line as the site's own record can have it.
    public var ownLine: Fact? { if let own { Self.line(type, own.label, own.state) } else { line } }
    /// That line as it's read and judged at home: in the box's own words, without those beside it, which stopped more right pages than they
    /// may (the planner, 2026-12-27). The person sees `line`, with all of them. Whatever they see is read, in the words there are.
    public var lineRead: Fact? { line.map { ownLine ?? $0 } }

    private static func line(_ type: String, _ label: String, _ state: State) -> Fact? {
        func line(_ label: String, _ value: Fact.Value) -> Fact? {
            let fact = Fact(label, value, origin: .site)
            return Commitment(facts: [fact]).isShowable ? fact : nil
        }
        switch state {
        case .on: return line(label, .yesNo(true))
        case .chosen(let entry):
            // Under no heading, the entry says it alone.
            return label.hasWords ? line(label, .option(entry)) : line(entry, .yesNo(true))
        case .holds(let words):
            if ["number", "range"].contains(type), let number = Decimal(string: words, locale: Locale(identifier: "en_US_POSIX")) { return line(label, .number(number)) }
            if type == "date", let day = CalendarDay(words) { return line(label, .date(day)) }
            return line(label, .text(words))
        case .detail: return nil
        }
    }
}

extension PageForm {
    /// What the form has set that neither `plan` nor the person's own `content` fills over.
    func left(by plan: FieldPlan, content: [FormControl] = []) -> [AlreadySet] {
        let filled = Set((plan.entries.map(\.control) + plan.agreements + content).map(\.id))
        return set.filter { $0.control.map(filled.contains) != true }
    }
}
