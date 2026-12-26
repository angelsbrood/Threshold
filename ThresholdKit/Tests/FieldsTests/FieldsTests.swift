import Fields
import Foundation
import Testing

/// The field vocabulary on its own, as the iPhone app builds it. Run on macOS by `swift test`,
/// and in the iOS Simulator by `scripts/build.sh ios-tests`.
struct FieldsTests {
    @Test func aRequestListsEachFieldOnceAndNeverAValue() {
        let request = AuthorizationRequest(endpoint: "http://shop.threshold.test", fields: [.tel, .name, .tel, .email])
        #expect(request.fields == [.email, .name, .tel])
        // The commitment is the endpoint's, never the vault's: the site's facts. The person's own
        // content by kind alone (milestone 8, C5), never its words: since milestone 9, A1, what
        // the commitment makes, so a request holds nothing more, beside whether the filler marked
        // it for the approval alone (milestone 9, A5), a flag and no value, and what the person
        // decided that the page has no place for (the person's review, 2026-12-18), the brief's,
        // from the ask and the drawn notes, never the vault's; and the places of the chosen facts
        // nobody decided (C3) and of who a note of the person's names (B2), numbers alone; and a row
        // for each profile the person may choose: its id and names of fields, never a value or its label. And what
        // else the sheet shows (stepping in): the person's own words to a site and the site's, never the vault's.
        #expect(Mirror(reflecting: ReleaseRow(profile: UUID(), fields: [.name], fromDefault: [])).children.map(\.label) == ["profile", "fields", "fromDefault", "lacking"])
        #expect(Mirror(reflecting: request).children.map(\.label) == ["endpoint", "fields", "commitment", "approvalOnly", "notHeld", "undecided", "noted", "whose", "beside"])
        #expect(request.commitment == nil && request.content.isEmpty && !request.approvalOnly && request.notHeld.isEmpty && request.undecided.isEmpty && request.noted.isEmpty && request.whose.isEmpty && request.beside == nil)
    }

    @Test func theProfilesCanaries() {
        let canaries = SyntheticProfile.canaries
        #expect(canaries.allSatisfy { $0.count >= 8 })
        for value in ["Ottoline Quaxby", "ottoline.quaxby@example.test", "+1 202 555 0147", "77 Lanternwick Quay", "4242424242424242", "Brindlewharf Optics", "1937-08-19"] {
            #expect(canaries.contains(value), "\(value)")
        }
        for short in ["737", "94110", "CA", "+1", "Visa", "Quaxby"] {
            #expect(!canaries.contains(short), "\(short)")
        }
        #expect(SyntheticProfile.ocrCanaries.contains("ottoline.quaxby@"))
        #expect(SyntheticProfile.ocrCanaries.contains("77 Lanternwick Q"))
        #expect(SyntheticProfile.ocrCanaries.allSatisfy { ocr in ocr.count <= 16 && canaries.contains { $0.hasPrefix(ocr) } })
    }

    @Test func aCanaryIsKnownByItsField() {
        #expect(SyntheticProfile.canary(for: .organization) == "Brindlewharf Optics")
        #expect(SyntheticProfile.canary(for: .bday) == "1937-08-19")
        #expect(SyntheticProfile.canary(for: .ccCSC) == nil, "too short")
        #expect(SyntheticProfile.canary(for: .ccExpMonth) == nil, "not text")
        #expect(Set(SyntheticProfile.fields.compactMap(SyntheticProfile.canary(for:))) == Set(SyntheticProfile.canaries))
    }

    @Test func aFieldCodesAsItsAutocompleteToken() throws {
        let fields: [AutofillField] = [.ccNumber, .addressLevel2, .name]
        let json = try JSONEncoder().encode(fields)
        #expect(String(decoding: json, as: UTF8.self) == #"["cc-number","address-level2","name"]"#)
        #expect(try JSONDecoder().decode([AutofillField].self, from: json) == fields)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode([AutofillField].self, from: Data(#"["cc-pin"]"#.utf8)) }
    }

    @Test func anApprovalRecordsItsMethodByName() throws {
        let when = Date(timeIntervalSince1970: 1_796_500_000)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        for (method, name) in [(Authorization.Method.stub, "stub"), (.faceID, "faceID")] {
            let approval = Authorization(endpoint: "http://shop.threshold.test", fields: [.email, .name], profile: SyntheticProfile.id,
                                         fromDefault: [.email], approvedAt: when, method: method)
            let json = String(decoding: try encoder.encode(approval), as: UTF8.self)
            #expect(json.contains(#""method":"\#(name)""#), "\(json)")
            #expect(try JSONDecoder().decode(Authorization.self, from: Data(json.utf8)) == approval)
        }
        // Whole but for the method: only the unknown method can refuse it.
        let known = #"{"approvedAt":0,"endpoint":"e","fields":[],"fromDefault":[],"method":"stub","profile":"5EED0000-0000-4000-8000-000000000001"}"#
        #expect(try JSONDecoder().decode(Authorization.self, from: Data(known.utf8)).profile == SyntheticProfile.id)
        let unknown = known.replacingOccurrences(of: #""stub""#, with: #""passcode""#)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(Authorization.self, from: Data(unknown.utf8)) }
    }

    @Test func aSensitiveValueShowsOnlyAPlaceholder() {
        let value = Sensitive("4242424242424242")
        var dumped = ""
        dump(value, to: &dumped)
        for text in ["\(value)", String(describing: value), String(reflecting: value), dumped, "\([value])"] {
            #expect(!text.contains("4242"), "\(text)")
            #expect(text.contains("released value"), "\(text)")
        }
        #expect(value.revealed == "4242424242424242")
    }
}
