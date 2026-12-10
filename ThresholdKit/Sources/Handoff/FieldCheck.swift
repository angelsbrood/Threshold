import Fields

/// The field check (milestone 5, item 6): what a checkout's form may be filled with, read
/// before anything is asked or released. It reads the form, never a value, and asks no model.
/// A form stops the handoff when it asks for a password, when a required control asks for a
/// field beyond what delivering and paying need, or when a control the filler would fill
/// isn't shown on the page. A field beyond them that isn't required is never planned: it's
/// left empty, and never asked for.
public enum FieldCheck {
    /// What delivering and paying need (probe 5), by field alone: a control's section, its
    /// mode (shipping, billing) and its contact kind don't matter.
    public static let fulfilment: Set<AutofillField> = [
        // A name.
        .name, .givenName, .additionalName, .familyName,
        // An email and a phone.
        .email, .tel, .telCountryCode, .telNational, .telAreaCode, .telLocal, .telLocalPrefix, .telLocalSuffix, .telExtension,
        // An address.
        .streetAddress, .addressLine1, .addressLine2, .addressLine3, .addressLevel1, .addressLevel2, .addressLevel3, .addressLevel4,
        .postalCode, .country, .countryName,
        // A card.
        .ccName, .ccGivenName, .ccAdditionalName, .ccFamilyName, .ccNumber, .ccExp, .ccExpMonth, .ccExpYear, .ccCSC, .ccType,
    ]

    /// What a commitment of `kind` may be filled with (milestone 6 breadth): an order's
    /// delivery and payment (`fulfilment`), a booking's name and contact, a message's nothing
    /// (sending it is the act, and the person's approval is all it needs).
    public static func fulfilment(for kind: Commitment.Kind) -> Set<AutofillField> {
        switch kind {
        case .order: fulfilment
        case .booking: [.name, .givenName, .additionalName, .familyName,
                        .email, .tel, .telCountryCode, .telNational, .telAreaCode, .telLocal, .telLocalPrefix, .telLocalSuffix, .telExtension]
        case .message: []
        }
    }

    /// The shortest side, in CSS pixels, of a control the filler fills (probe 5's rule A).
    public static let shortestSide = 4.0

    /// Why the form mustn't be filled, or nil. `plan` is the form's: it already leaves out
    /// every field beyond the fulfilment set. A hidden input is never read: its token
    /// describes its own value.
    public static func refusal(_ controls: [FormControl], plan: FieldPlan) -> Filler.Refusal? {
        let passwords: Set<AutofillField> = [.currentPassword, .newPassword]
        let asksForAPassword = controls.contains { control in
            guard control.type != "hidden" else { return false }
            if control.type == "password" { return true }
            if case .detail(let detail) = AutofillAttribute.parse(control.autocomplete) { return passwords.contains(detail.field) }
            return false
        }
        if asksForAPassword { return .password }
        let beyond = plan.blocking.compactMap { skip -> AutofillField? in
            if case .outsideFulfilment(let field) = skip.reason { field } else { nil }
        }
        if !beyond.isEmpty { return .outsideFulfilment(Set(beyond).sorted()) }
        let unseen = plan.entries.filter { !$0.control.isShown }.map(\.detail.field)
        if !unseen.isEmpty { return .notShown(Set(unseen).sorted()) }
        return nil
    }
}

extension FormControl {
    /// Rule A (probe 5): the page shows the control when `checkVisibility` passes, with
    /// opacity and visibility, each side of its box is at least `FieldCheck.shortestSide`, and
    /// the box is inside the page. What wasn't read counts as shown: a control from a log
    /// written before the read. The browser's own read always gives all four.
    public var isShown: Bool {
        shown != false && (width ?? .infinity) >= FieldCheck.shortestSide && (height ?? .infinity) >= FieldCheck.shortestSide && inPage != false
    }
}

extension AuthorizationRequest {
    /// A request for no field, for a showable commitment whose kind fills nothing (a message):
    /// the person approves the act itself, and nothing is released.
    public var asksOnlyForApproval: Bool {
        guard fields.isEmpty, let commitment, commitment.isShowable else { return false }
        return FieldCheck.fulfilment(for: commitment.kind).isEmpty
    }
}
