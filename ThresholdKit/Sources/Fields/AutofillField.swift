// The HTML standard's autofill field names (HTML, "4.10.19.7 Autofill", read 2026-12-03):
// the vocabulary both ends of the link use to name what a form asks for and what the vault
// holds. The `autocomplete` attribute's parser stays in Handoff.

/// The standard's autofill field names, the last token of an `autocomplete` value.
public enum AutofillField: String, Sendable, CaseIterable, Codable, Comparable {
    case name
    case honorificPrefix = "honorific-prefix"
    case givenName = "given-name"
    case additionalName = "additional-name"
    case familyName = "family-name"
    case honorificSuffix = "honorific-suffix"
    case nickname
    case organizationTitle = "organization-title"
    case username
    case newPassword = "new-password"
    case currentPassword = "current-password"
    case oneTimeCode = "one-time-code"
    case organization
    case streetAddress = "street-address"
    case addressLine1 = "address-line1"
    case addressLine2 = "address-line2"
    case addressLine3 = "address-line3"
    case addressLevel4 = "address-level4"
    case addressLevel3 = "address-level3"
    case addressLevel2 = "address-level2"
    case addressLevel1 = "address-level1"
    case country
    case countryName = "country-name"
    case postalCode = "postal-code"
    case ccName = "cc-name"
    case ccGivenName = "cc-given-name"
    case ccAdditionalName = "cc-additional-name"
    case ccFamilyName = "cc-family-name"
    case ccNumber = "cc-number"
    case ccExp = "cc-exp"
    case ccExpMonth = "cc-exp-month"
    case ccExpYear = "cc-exp-year"
    case ccCSC = "cc-csc"
    case ccType = "cc-type"
    case transactionCurrency = "transaction-currency"
    case transactionAmount = "transaction-amount"
    case language
    case bday
    case bdayDay = "bday-day"
    case bdayMonth = "bday-month"
    case bdayYear = "bday-year"
    case sex
    case url
    case photo
    // The standard's "Contact" category: these may follow a contact kind (`home`, `work`, …).
    case tel
    case telCountryCode = "tel-country-code"
    case telNational = "tel-national"
    case telAreaCode = "tel-area-code"
    case telLocal = "tel-local"
    case telLocalPrefix = "tel-local-prefix"
    case telLocalSuffix = "tel-local-suffix"
    case telExtension = "tel-extension"
    case email
    case impp

    /// The standard's Contact category, as opposed to Normal.
    public var isContact: Bool {
        switch self {
        case .tel, .telCountryCode, .telNational, .telAreaCode, .telLocal, .telLocalPrefix, .telLocalSuffix, .telExtension, .email, .impp: true
        default: false
        }
    }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    /// The field in plain words, for the iPhone's sheet and the push's summary.
    public var label: String {
        switch self {
        case .name: "Name"
        case .ccName: "Name on card"
        case .ccNumber: "Card number"
        case .ccExp: "Expiry"
        case .ccExpMonth: "Expiry month"
        case .ccExpYear: "Expiry year"
        case .ccCSC: "Security code"
        case .ccType: "Card type"
        case .tel: "Phone"
        case .telNational: "Phone number"
        case .email: "Email"
        case .streetAddress: "Street address"
        case .addressLine1: "Address line 1"
        case .addressLine2: "Address line 2"
        case .addressLine3: "Address line 3"
        case .addressLevel1: "State or region"
        case .addressLevel2: "City"
        case .postalCode: "Postal code"
        case .country: "Country code"
        case .countryName: "Country"
        case .bday: "Birthday"
        default:
            // "organization-title" → "Organization title"
            String(rawValue.prefix(1).uppercased() + rawValue.dropFirst().map { $0 == "-" ? " " : $0 })
        }
    }
}

extension AutofillField {
    /// A sign-in's fields (milestone 8, C3): released only for the sign-ins compartment's entry
    /// of the site, put into Threshold's own room by the sign-in handler, never into a fill set.
    public static let signIn: Set<AutofillField> = [.username, .currentPassword, .oneTimeCode]

    /// Whether an ask for `fields` is a sign-in (milestone 9, A1): every field is a sign-in's,
    /// and one is a secret that proves who the person is, the current password or a one-time
    /// code (a sign-in's second page asks for the code alone). By the form's structure alone, for
    /// any site behind a sign-in; both ends call it, and the sign-in's own rules (its
    /// compartment, the password on its own page) follow from it.
    public static func isSignIn(_ fields: some Sequence<AutofillField>) -> Bool {
        let fields = Set(fields)
        return !fields.isDisjoint(with: [.currentPassword, .oneTimeCode]) && fields.isSubset(of: signIn)
    }

    /// A name, an email and a phone: contact details.
    public static let contact: Set<AutofillField> = [
        .name, .givenName, .additionalName, .familyName,
        .email, .tel, .telCountryCode, .telNational, .telAreaCode, .telLocal, .telLocalPrefix, .telLocalSuffix, .telExtension,
    ]

    /// An address.
    public static let address: Set<AutofillField> = [
        .streetAddress, .addressLine1, .addressLine2, .addressLine3, .addressLevel1, .addressLevel2, .addressLevel3, .addressLevel4,
        .postalCode, .country, .countryName,
    ]

    /// A card.
    public static let card: Set<AutofillField> = [
        .ccName, .ccGivenName, .ccAdditionalName, .ccFamilyName, .ccNumber, .ccExp, .ccExpMonth, .ccExpYear, .ccCSC, .ccType,
    ]

    /// What delivering and paying need (probe 5), by field alone: a control's section, its
    /// mode (shipping, billing) and its contact kind don't matter. Contact details, an address
    /// and a card.
    public static let fulfilment: Set<AutofillField> = contact.union(address).union(card)
}
