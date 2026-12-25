import Foundation

/// One field of the standard checkout form: its id (which is also its name, and the key an
/// order record uses), its label and its autocomplete token.
struct CheckoutField: Sendable {
    let id: String
    let label: String
    let token: String
    var type = "text"
    var numeric = false
    var placeholder: String?
    var maxLength: Int?
}

/// The checkout form's layouts. Only `standard` is served unless the shop runs in check mode
/// (`Shop.Options.checkPages`): the others are for `shop check --handoff`, to show that the
/// filler goes by the autocomplete tokens and nothing else.
public enum CheckoutLayout: String, Sendable, Codable, CaseIterable {
    /// The shop's own form: ids and names say what each field is, grouped as a person reads it.
    case standard
    /// The same ten tokens with opaque ids and names, in another order, with a promo code that
    /// has no token (a decoy that must arrive empty) and no hint on `cc-exp`'s format.
    case opaque
    /// The standard form plus a required job title (`organization-title`), which the synthetic
    /// profile can't answer, so the filler must refuse it.
    case unanswerable
    /// The standard form plus a required date of birth (`bday`), which delivering and paying
    /// don't need: `ShopVariant.dateOfBirth`'s checkout, served whether or not in check mode.
    case dateOfBirth
    /// The standard form plus an optional company name (`organization`), which delivering and
    /// paying don't need: the filler leaves it empty and submits (milestone 5, item 6).
    case optionalCompany
    /// The standard form plus a phone number (`tel-national`) placed outside the page, where
    /// nobody would see what's typed into it: the filler must refuse (milestone 5, item 6).
    case plantedPhone

    /// The order records' key for the opaque layout's decoy.
    public static let decoy = "promo"
    /// The order records' key for the unanswerable layout's extra field.
    public static let jobTitle = "job-title"
    /// The order records' key for the date of birth.
    public static let dateOfBirthKey = "bday"
    /// The order records' key for the optional company name.
    public static let company = "company"
    /// The order records' key for the planted phone number.
    public static let plantedPhoneKey = "planted-phone"

    /// The layout's controls, each with the key the shop maps it back to.
    var controls: [LayoutControl] { page.groups.flatMap(\.controls) }

    var page: LayoutPage {
        switch self {
        case .standard:
            return LayoutPage(action: "/order", groups: Self.standardGroups)
        case .opaque:
            return LayoutPage(formID: "f-0c5e", buttonID: "f-u8y1", action: "/order?layout=opaque", groups: [("Your details", Self.opaqueControls)])
        case .unanswerable:
            var groups = Self.standardGroups
            groups[0].controls.append(LayoutControl(key: Self.jobTitle, label: "Job title", token: "organization-title", id: Self.jobTitle))
            return LayoutPage(action: "/order?layout=unanswerable", groups: groups)
        case .dateOfBirth:
            var groups = Self.standardGroups
            var birthday = LayoutControl(key: Self.dateOfBirthKey, label: "Date of birth", token: "bday", id: Self.dateOfBirthKey)
            birthday.type = "date"
            groups[0].controls.append(birthday)
            return LayoutPage(action: "/order?layout=dateOfBirth", groups: groups)
        case .optionalCompany:
            var groups = Self.standardGroups
            groups[0].controls.append(LayoutControl(key: Self.company, label: "Company (optional)", token: "organization", id: Self.company, required: false))
            return LayoutPage(action: "/order?layout=optionalCompany", groups: groups)
        case .plantedPhone:
            var groups = Self.standardGroups
            var planted = LayoutControl(key: Self.plantedPhoneKey, label: "", token: "tel-national", id: Self.plantedPhoneKey, required: false)
            planted.type = "tel"
            planted.style = "position:absolute;left:-10000px;top:0"
            groups[0].controls.append(planted)
            return LayoutPage(action: "/order?layout=plantedPhone", groups: groups)
        }
    }

    private static var standardGroups: [(legend: String, controls: [LayoutControl])] {
        let controls = Pages.checkoutFields.map(LayoutControl.init)
        return [("Contact", Array(controls[0..<3])), ("Shipping", Array(controls[3..<6])), ("Payment", Array(controls[6..<10]))]
    }

    /// Opaque ids and names, an order unlike the standard one, the decoy in the middle, and
    /// `cc-exp` with no `placeholder` or `maxlength`.
    private static var opaqueControls: [LayoutControl] {
        let opaque: [(key: String, id: String, name: String)] = [
            ("email", "f-q7k2", "a1"), ("cc-number", "f-x9m4", "a2"), ("name", "f-b3t8", "a3"),
            ("cc-exp", "f-w5n1", "a4"), (decoy, "f-h2r6", "a5"), ("street-address", "f-c8v3", "a6"),
            ("cc-csc", "f-z4p9", "a7"), ("postal-code", "f-m6d2", "a8"), ("cc-name", "f-k1s7", "a9"),
            ("country", "f-t9g5", "a10"), ("tel", "f-r3j8", "a11"),
        ]
        return opaque.map { key, id, name in
            guard let field = Pages.checkoutFields.first(where: { $0.id == key }) else {
                return LayoutControl(key: key, label: "Promo code", token: nil, id: id, name: name, required: false)
            }
            var control = LayoutControl(field)
            control.id = id
            control.name = name
            control.placeholder = nil
            control.maxLength = nil
            if key == "cc-exp" { control.label = "Expiry" }
            return control
        }
    }
}

/// A checkout form's frame: its own ids, where it posts, and its controls in groups.
struct LayoutPage {
    var formID = "checkout-form"
    var buttonID = "place-order"
    var action: String
    var groups: [(legend: String, controls: [LayoutControl])]
}

/// One control of a checkout layout.
struct LayoutControl {
    /// What the shop maps it back to in an order record: a standard field's id, or the
    /// layout's own extra (`promo`, `job-title`, `bday`).
    var key: String
    var label: String
    /// The autocomplete attribute, or nil for none.
    var token: String?
    var type = "text"
    var id: String
    var name: String
    var numeric = false
    var placeholder: String?
    var maxLength: Int?
    var required = true
    /// An inline style, for a layout that places a control where nobody sees it.
    var style: String?

    init(key: String, label: String, token: String?, id: String, name: String? = nil, required: Bool = true) {
        self.key = key
        self.label = label
        self.token = token
        self.id = id
        self.name = name ?? id
        self.required = required
    }

    init(_ field: CheckoutField) {
        self.init(key: field.id, label: field.label, token: field.token, id: field.id)
        type = field.type
        numeric = field.numeric
        placeholder = field.placeholder
        maxLength = field.maxLength
    }
}

/// An order as the shop understood it: each of its layout's controls by the key it maps back
/// to, with the value as received (the decoy's included).
public struct OrderRecord: Sendable, Codable, Equatable {
    public var number: Int
    public var layout: CheckoutLayout
    public var fields: [String: String]
    /// The cart the order was placed for: what the shop will fulfil. Nil in logs written
    /// before 2026-12-08.
    public var lines: [CartLine]? = nil
    /// Whether the box for offers by email came ticked with the order; nil when it didn't.
    public var offers: Bool? = nil
}
