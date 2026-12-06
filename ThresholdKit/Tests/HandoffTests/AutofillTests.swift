import Fields
@testable import Handoff
import Testing

/// The `autocomplete` grammar, against the HTML standard's processing model.
struct AutofillTests {
    private func detail(_ attribute: String) -> AutofillDetail? {
        if case .detail(let detail) = AutofillAttribute.parse(attribute) { detail } else { nil }
    }

    @Test func theStandardsExamples() {
        #expect(detail("section-blue shipping street-address") == AutofillDetail(section: "section-blue", mode: .shipping, field: .streetAddress))
        #expect(detail("section-red shipping address-level2") == AutofillDetail(section: "section-red", mode: .shipping, field: .addressLevel2))
        #expect(detail("current-password webauthn") == AutofillDetail(field: .currentPassword, webauthn: true))
        #expect(detail("cc-number") == AutofillDetail(field: .ccNumber))
        #expect(detail("transaction-currency") == AutofillDetail(field: .transactionCurrency))
        #expect(detail("section-child shipping home tel") == AutofillDetail(section: "section-child", mode: .shipping, contact: .home, field: .tel))
        #expect(AutofillAttribute.parse("off") == .off)
        #expect(AutofillAttribute.parse("on") == .on)
    }

    @Test func theMockShopsTenTokens() {
        let expected: [(String, AutofillMode?, AutofillField)] = [
            ("name", nil, .name), ("email", nil, .email), ("tel", nil, .tel),
            ("shipping street-address", .shipping, .streetAddress), ("shipping postal-code", .shipping, .postalCode),
            ("shipping country", .shipping, .country), ("cc-name", nil, .ccName), ("cc-number", nil, .ccNumber),
            ("cc-exp", nil, .ccExp), ("cc-csc", nil, .ccCSC),
        ]
        for (attribute, mode, field) in expected {
            #expect(detail(attribute) == AutofillDetail(mode: mode, field: field), "\(attribute)")
        }
    }

    @Test func contactKindsOnlyBeforeContactFields() {
        #expect(detail("work tel") == AutofillDetail(contact: .work, field: .tel))
        #expect(detail("billing mobile email") == AutofillDetail(mode: .billing, contact: .mobile, field: .email))
        #expect(detail("section-a billing fax tel-national") == AutofillDetail(section: "section-a", mode: .billing, contact: .fax, field: .telNational))
        #expect(AutofillAttribute.parse("home name") == .none(.misplaced("home")))
        #expect(AutofillAttribute.parse("shipping pager street-address") == .none(.misplaced("pager")))
    }

    @Test func matchingIsASCIICaseInsensitive() {
        #expect(detail("SHIPPING Postal-Code") == AutofillDetail(mode: .shipping, field: .postalCode))
        #expect(detail("Section-Blue BILLING Work TEL") == AutofillDetail(section: "section-blue", mode: .billing, contact: .work, field: .tel))
        #expect(AutofillAttribute.parse("OFF") == .off)
        #expect(AutofillAttribute.parse("On") == .on)
        #expect(detail("CC-Exp WebAuthn") == AutofillDetail(field: .ccExp, webauthn: true))
        // The Kelvin sign lower-cases to "k" in Unicode, but not in ASCII.
        #expect(AutofillAttribute.parse("ban\u{212A}") == .none(.unknownField("ban\u{212A}")))
    }

    @Test func tokensSplitOnASCIIWhitespaceOnly() {
        #expect(detail("  shipping\t\npostal-code\u{0C}\r ") == AutofillDetail(mode: .shipping, field: .postalCode))
        // A no-break space isn't ASCII whitespace, so this is one unknown token.
        #expect(AutofillAttribute.parse("shipping\u{A0}postal-code") == .none(.unknownField("shipping\u{A0}postal-code")))
    }

    @Test func notFieldsToFill() {
        #expect(AutofillAttribute.parse(nil) == .none(.absent))
        #expect(AutofillAttribute.parse("") == .none(.empty))
        #expect(AutofillAttribute.parse(" \t ") == .none(.empty))
        #expect(AutofillAttribute.parse("nmae") == .none(.unknownField("nmae")))
        #expect(AutofillAttribute.parse("name off") == .none(.keywordWithOthers))
        #expect(AutofillAttribute.parse("shipping on") == .none(.keywordWithOthers))
        #expect(AutofillAttribute.parse("off webauthn") == .none(.keywordWithOthers))
        #expect(AutofillAttribute.parse("off name") == .none(.misplaced("off")))
        #expect(AutofillAttribute.parse("webauthn") == .none(.noField))
        #expect(AutofillAttribute.parse("webauthn name") == .none(.misplaced("webauthn")))
        #expect(AutofillAttribute.parse("name webauthn extra") == .none(.unknownField("extra")))
    }

    @Test func tokensOutOfOrder() {
        #expect(AutofillAttribute.parse("shipping billing name") == .none(.misplaced("shipping")))
        #expect(AutofillAttribute.parse("billing section-x name") == .none(.misplaced("section-x")))
        #expect(AutofillAttribute.parse("section-x section-y name") == .none(.misplaced("section-y")))
        #expect(AutofillAttribute.parse("section-x tel work") == .none(.unknownField("work")))
        #expect(AutofillAttribute.parse("sectionx name") == .none(.misplaced("sectionx")))
        #expect(AutofillAttribute.parse("name name") == .none(.misplaced("name")))
    }

    @Test func sectionsAreOpaque() {
        #expect(detail("section- name") == AutofillDetail(section: "section-", field: .name))
        #expect(detail("section-gift-1 shipping name")?.section == "section-gift-1")
    }

    @Test func descriptionIsCanonical() {
        #expect(detail("SECTION-A  Shipping\tWORK  Tel webauthn")?.description == "section-a shipping work tel webauthn")
        #expect(detail("cc-exp")?.description == "cc-exp")
    }

    @Test func everyFieldNameParses() {
        for field in AutofillField.allCases {
            #expect(detail(field.rawValue) == AutofillDetail(field: field))
        }
        #expect(AutofillField.allCases.count == 54)
        #expect(AutofillField.allCases.filter(\.isContact).count == 10)
    }
}
