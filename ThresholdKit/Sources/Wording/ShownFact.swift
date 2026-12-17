import Fields
import Foundation

/// A fact as the phone words it (milestone 9, C1): its label, in the site's own words; the
/// kind of value it holds; and the value's canonical renderings in the phone's locale and time
/// zone (`Rendering`), the first of them the one the model is given and the fallback shows.
/// Everything the phone writes about a task is checked against these (`WordingCheck`): each
/// fact shown once, in one of its renderings, and nothing else of their kinds. No kind of task
/// is named here: a fact is a label and a typed value, whatever the site is.
public struct ShownFact: Sendable, Equatable, Hashable {
    /// The value's type: dialect 5's closed thirteen (`Fact.ValueType`). Labels are open; these
    /// aren't, and the ordered ones (`isOrdered`) are held to the facts' order.
    public typealias Kind = Fact.ValueType

    public var label: String
    public var kind: Kind
    /// Never empty: the canonical rendering first, then the others the check accepts.
    public var renderings: [String]
    /// Facts that describe one thing among several (one line of a cart) share a group, shown
    /// together; facts about the whole commitment have none (dialect 5).
    public var group: Int?

    public init(label: String, kind: Kind, renderings: [String], group: Int? = nil) {
        precondition(!renderings.isEmpty, "a fact has a rendering")
        self.label = label
        self.kind = kind
        self.renderings = renderings
        self.group = group
    }

    /// The canonical rendering: what the model copies and the fallback shows.
    public var shown: String { renderings[0] }
}
