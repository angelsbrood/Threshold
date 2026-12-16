import Foundation

/// What a profile gives a task, by what its kind fills (milestone 8, B3), so the phone words
/// which profile to use: where an order goes, whose contact details a booking or a change
/// carries, and a form's address beside them. A question from an older Mac names no kind: it
/// ran only the shop, so it reads as an order's.
public enum ProfileDetails: Sendable, Equatable {
    /// A delivery: a name, an address and a card (an order).
    case delivery
    /// Contact details alone (a booking, a change).
    case contact
    /// Contact details and an address (a form).
    case contactAndAddress
    /// Nothing the kind fills (a message, an answer), or a kind this build doesn't know.
    case none

    /// The kind as its id, as a draw question carries it.
    public init(kind: String?) {
        guard let kind else {
            self = .delivery
            return
        }
        let fills = Commitment.Kind(rawValue: kind).descriptor?.fills ?? []
        if !fills.isDisjoint(with: AutofillField.card) {
            self = .delivery
        } else if !fills.isDisjoint(with: AutofillField.address) {
            self = .contactAndAddress
        } else if !fills.isDisjoint(with: AutofillField.contact) {
            self = .contact
        } else {
            self = .none
        }
    }
}
