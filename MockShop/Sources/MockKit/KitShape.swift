import Foundation

/// Transitional (milestone 9, A2 to A5; audit line A2-T1): the kind of task version 1 named a
/// site by, now read from the parts the site lists, for the readers that still count or show by
/// kind (the bench's cells, the phone's kind path) until A4 and A5 take them to facts and free
/// domain labels. Nothing in the kit's engine reads it.
public enum KitKind: String, Sendable, Codable, CaseIterable {
    case order, booking, message, form, change, answer
}

extension KitSpec {
    /// The kind version 1 would have named this site by: a choice of items an order, an entry of
    /// words a message, an entry of answers a form, an action on something held a change, a
    /// choice of times a booking, and no commitment page an answer.
    public var shape: KitKind {
        if has(.items) { return .order }
        if has(.message) { return .message }
        if has(.questions) { return .form }
        if !actions.isEmpty { return .change }
        if has(.times) { return .booking }
        return .answer
    }

    /// The kind the phone's kind path shows the commitment as: the one the site names, or its
    /// shape's.
    public var commitmentKind: String {
        kind ?? shape.rawValue
    }
}
