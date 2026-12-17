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

    /// The kind as its id, as a draw question carried it until dialect 5: what its descriptor
    /// fills. Transitional until A5.
    public init(kind: String?) {
        self.init(fields: kind.map { Array(Commitment.Kind(rawValue: $0).descriptor?.fills ?? []) })
    }

    /// By the fields a site's commitment page will ask for (milestone 9, A1), as a draw question
    /// carries them since dialect 5: a card makes a delivery, an address with no card contact
    /// details and an address, contact details alone contact details, and anything else none. A
    /// question naming no fields reads as the shop's, as one naming no kind did.
    public init(fields: [AutofillField]?) {
        guard let fields = fields.map(Set.init) else {
            self = .delivery
            return
        }
        if !fields.isDisjoint(with: AutofillField.card) {
            self = .delivery
        } else if !fields.isDisjoint(with: AutofillField.address) {
            self = .contactAndAddress
        } else if !fields.isDisjoint(with: AutofillField.contact) {
            self = .contact
        } else {
            self = .none
        }
    }
}
