import Fields

/// The field check (milestone 5, item 6): what a site's commitment page may be filled with,
/// read before anything is asked or released. It reads the form, never a value, and asks no
/// model. A form stops the handoff when it asks for a password, when a required control asks
/// for a field beyond the site's fill set, or when a control the filler would fill
/// isn't shown on the page. A field beyond them that isn't required is never planned: it's
/// left empty, and never asked for.
public enum FieldCheck {
    /// Every group's fields, by field alone (probe 5: a control's section, its mode, shipping or
    /// billing, and its contact kind don't matter): what a site whose spec asks for a field in
    /// each group is filled with, `fulfilment(asked:)` at its widest.
    public static let fulfilment: Set<AutofillField> = AutofillField.fulfilment

    /// The field groups an autofill form splits a detail across: contact details (a name, an
    /// email, a phone, each in its parts), an address, a card.
    public static let groups: [Set<AutofillField>] = [AutofillField.contact, AutofillField.address, AutofillField.card]

    /// What a site's commitment page may be filled with (milestone 9, A5: from the site, never a
    /// kind of task): every group one of the fields it asks for (`asked`, its spec's) falls in,
    /// so a form may split a name, a phone or an address into its parts. A site that asks for a
    /// name and an email is filled with contact details alone; one that asks for nothing, such as
    /// a message's, with nothing (sending it is the act, and the person's approval is all it
    /// needs). A field outside every group, such as a date of birth, is never in it.
    public static func fulfilment(asked: some Sequence<AutofillField>) -> Set<AutofillField> {
        let asked = Set(asked)
        return groups.filter { !$0.isDisjoint(with: asked) }.reduce(into: []) { $0.formUnion($1) }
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
    /// A request for no field, for a showable commitment on a site whose page is filled with
    /// nothing (a message's), which the filler marks (`approvalOnly`): the person approves the
    /// act itself, and nothing is released.
    public var asksOnlyForApproval: Bool {
        guard approvalOnly, fields.isEmpty, let commitment, commitment.isShowable else { return false }
        return true
    }

    /// Whether there's something to ask for: a field from somebody (the suggestion may have none of
    /// what the form requires while another profile has it), or the act alone.
    var asksForSomething: Bool {
        !fields.isEmpty || asksOnlyForApproval || whose.contains { $0.lacking.isEmpty && !$0.fields.isEmpty }
    }
}
