// The HTML standard's autofill tokens: the `autocomplete` attribute's grammar and
// processing model (HTML, "4.10.19.7 Autofill", read 2026-12-03). The filler fills a
// control only when its attribute parses to a field name here.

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
}

/// `shipping` or `billing`.
public enum AutofillMode: String, Sendable, Codable {
    case shipping, billing
}

/// The kind of contact a Contact field is for.
public enum AutofillContactKind: String, Sendable, Codable {
    case home, work, mobile, fax, pager
}

/// A parsed list of autofill detail tokens: `[section-*] [shipping|billing]
/// (field | [home|work|mobile|fax|pager] contact-field) [webauthn]`.
public struct AutofillDetail: Sendable, Equatable, CustomStringConvertible {
    /// The `section-*` token, in ASCII lower case. The standard calls it opaque.
    public var section: String?
    public var mode: AutofillMode?
    public var contact: AutofillContactKind?
    public var field: AutofillField
    public var webauthn: Bool

    public init(section: String? = nil, mode: AutofillMode? = nil, contact: AutofillContactKind? = nil, field: AutofillField, webauthn: Bool = false) {
        self.section = section
        self.mode = mode
        self.contact = contact
        self.field = field
        self.webauthn = webauthn
    }

    /// The tokens in canonical form, as Chromium's `autocomplete` IDL value gives them.
    public var description: String {
        [section, mode?.rawValue, contact?.rawValue, field.rawValue, webauthn ? "webauthn" : nil].compactMap { $0 }.joined(separator: " ")
    }
}

/// What an `autocomplete` attribute says about its control.
public enum AutofillAttribute: Sendable, Equatable {
    /// A field to fill.
    case detail(AutofillDetail)
    /// `off`: the page asks for no autofill.
    case off
    /// `on`: autofill allowed, with no field named.
    case on
    /// Not a field to fill: the standard's "default" outcome, with why.
    case none(Reason)

    public enum Reason: Sendable, Equatable {
        /// No attribute.
        case absent
        /// Nothing but whitespace.
        case empty
        /// The last token isn't a field name, `on`, `off` or `webauthn`.
        case unknownField(String)
        /// `on` or `off` together with other tokens.
        case keywordWithOthers
        /// `webauthn` with no field before it.
        case noField
        /// A token where the grammar allows none, such as a contact kind before a
        /// non-contact field, or anything before a `section-*` token.
        case misplaced(String)
    }

    /// Runs the standard's processing model on an attribute's value (`nil` when the
    /// element has none). Tokens match ASCII case-insensitively.
    ///
    /// One departure: when the last token is `webauthn`, the processing model never
    /// reassigns its `field`, so read literally the field name stays "webauthn". The
    /// authoring grammar and Chromium both take the token before it as the field, and
    /// so does this.
    public static func parse(_ attribute: String?) -> AutofillAttribute {
        guard let attribute else { return .none(.absent) }
        let tokens = attribute.split(whereSeparator: \.isASCIIWhitespace).map { String($0).asciiLowercased }
        guard var index = tokens.indices.last else { return .none(.empty) }

        var webauthn = false
        if tokens[index] == "webauthn" {
            webauthn = true
            guard index > 0 else { return .none(.noField) }
            index -= 1
        }
        switch tokens[index] {
        case "off", "on":
            guard tokens.count == 1 else { return .none(.keywordWithOthers) }
            return tokens[index] == "off" ? .off : .on
        default:
            break
        }
        guard let field = AutofillField(rawValue: tokens[index]) else { return .none(.unknownField(tokens[index])) }
        var detail = AutofillDetail(field: field, webauthn: webauthn)
        guard index > 0 else { return .detail(detail) }
        index -= 1

        if field.isContact, let contact = AutofillContactKind(rawValue: tokens[index]) {
            detail.contact = contact
            guard index > 0 else { return .detail(detail) }
            index -= 1
        }
        if let mode = AutofillMode(rawValue: tokens[index]) {
            detail.mode = mode
            guard index > 0 else { return .detail(detail) }
            index -= 1
        }
        guard index == 0, tokens[index].hasPrefix("section-") else { return .none(.misplaced(tokens[index])) }
        detail.section = tokens[index]
        return .detail(detail)
    }
}

extension Character {
    /// The standard's ASCII whitespace: tab, line feed, form feed, carriage return and space.
    var isASCIIWhitespace: Bool {
        self == "\u{09}" || self == "\u{0A}" || self == "\u{0C}" || self == "\u{0D}" || self == " "
    }
}

extension String {
    /// Lower case for A–Z only, as the standard's ASCII case-insensitive matching wants.
    var asciiLowercased: String {
        String(unicodeScalars.map { ("A"..."Z").contains($0) ? Character(Unicode.Scalar($0.value + 32)!) : Character($0) })
    }
}
