import Foundation

// The synthetic test profile: the stand-in for the vault until milestone 3. Every value is
// invented. The card number is a well-known published test number, and the phone number
// is in 555-0100 to 555-0199, the range set aside for fiction. Every value of 8 characters
// or more is a canary, so each must be distinctive: nothing that a page could show by
// chance (no real city's name, for instance).

/// One value a profile can release, in a form the filler can shape to any control.
public enum ProfileValue: Sendable, Equatable, Codable {
    case text(String)
    /// A month and a year, such as a card's expiry.
    case month(year: Int, month: Int)
    /// A calendar date, such as a birthday.
    case date(year: Int, month: Int, day: Int)
    case integer(Int)
    /// An ISO 3166-1 alpha-2 code and the country's name.
    case country(code: String, name: String)
}

public enum SyntheticProfile {
    /// Its id in every vault: the default profile, which every phone seeds and nothing removes
    /// (milestone 5). A release with no context names it.
    public static let id = UUID(uuidString: "5EED0000-0000-4000-8000-000000000001")!
    /// Its label as seeded.
    public static let label = "Home"

    /// Every field the synthetic profile answers. Some fields no checkout form asks for
    /// (organization, birthday) are here so the checks can show they're never released.
    public static let values: [AutofillField: ProfileValue] = [
        .name: .text("Ottoline Quaxby"),
        .givenName: .text("Ottoline"),
        .familyName: .text("Quaxby"),
        .email: .text("ottoline.quaxby@example.test"),
        .tel: .text("+1 202 555 0147"),
        .telCountryCode: .text("+1"),
        .telNational: .text("202 555 0147"),
        .streetAddress: .text("77 Lanternwick Quay"),
        .addressLine1: .text("77 Lanternwick Quay"),
        .addressLevel2: .text("Port Quillmere"),
        .addressLevel1: .text("CA"),
        .postalCode: .text("94110"),
        .country: .country(code: "US", name: "United States"),
        .countryName: .country(code: "US", name: "United States"),
        .ccName: .text("Ottoline Quaxby"),
        .ccNumber: .text("4242424242424242"),
        .ccExp: .month(year: 2039, month: 12),
        .ccExpMonth: .integer(12),
        .ccExpYear: .integer(2039),
        .ccCSC: .text("737"),
        .ccType: .text("Visa"),
        .organization: .text("Brindlewharf Optics"),
        .bday: .date(year: 1937, month: 8, day: 19),
    ]

    /// The fields the synthetic profile answers.
    public static var fields: Set<AutofillField> { Set(values.keys) }

    /// Strings that turn up nowhere but in the profile: each text value of 8 characters or
    /// more, plus the birthday in its canonical form. Byte scans (logs, request bodies,
    /// disks) look for these. Shorter values, such as a security code, would match noise.
    public static var canaries: [String] {
        Set(values.keys.compactMap(canary(for:))).sorted()
    }

    /// A field's canary, if it has one. A report names the field, never the canary: a report
    /// that held a value would fail a later run's scans.
    public static func canary(for field: AutofillField) -> String? {
        switch values[field] {
        case .text(let text)? where text.count >= 8: text
        case .date(let year, let month, let day)?: ProfileValue.isoDate(year, month, day)
        default: nil
        }
    }

    /// What on-device text recognition looks for in a frame: each canary's leading 16
    /// characters at most. A text field that's too narrow cuts off the end of a long value,
    /// so only its start is sure to be on screen (probe 5).
    public static var ocrCanaries: [String] {
        Set(canaries.map { String($0.prefix(16)) }).sorted()
    }
}

extension ProfileValue {
    /// The value as a form takes it: text as it is, a country by its code, an expiry as MM/YY,
    /// a date as YYYY-MM-DD. What the filler types and an endpoint's record keeps.
    public var filled: String {
        switch self {
        case .text(let text): text
        case .country(let code, _): code
        case .month(let year, let month): String(format: "%02d/%02d", month, year % 100)
        case .date(let year, let month, let day): ProfileValue.isoDate(year, month, day)
        case .integer(let value): String(value)
        }
    }

    /// The value as the iPhone's sheet shows it before a release (the person, 2026-12-04):
    /// whole, except a card number, which shows only its last four digits.
    public func shown(as field: AutofillField) -> String {
        switch self {
        case .text(let text) where field == .ccNumber:
            "•••• " + String(text.filter(\.isNumber).suffix(4))
        case .text(let text): text
        case .month(let year, let month): "\(Self.padded(month, 2))/\(Self.padded(year, 4))"
        case .date(let year, let month, let day): Self.isoDate(year, month, day)
        case .integer(let number): String(number)
        // The `country` field gets the code (the fill's rule), so the sheet shows it too.
        case .country(let code, let name): field == .countryName ? name : "\(name) (\(code))"
        }
    }

    package static func isoDate(_ year: Int, _ month: Int, _ day: Int) -> String {
        "\(padded(year, 4))-\(padded(month, 2))-\(padded(day, 2))"
    }

    package static func padded(_ number: Int, _ width: Int) -> String {
        let digits = String(number)
        return String(repeating: "0", count: max(0, width - digits.count)) + digits
    }
}
