import Fields
import Foundation
@testable import Handoff
import Testing

/// One form planned for each profile the run may release from (milestone 9: whose details is chosen
/// on the approval sheet): what each would release, what it lacks, and whom the page leaves out.
@MainActor
struct FormOfferTests {
    static let home = ReleaseChoice.synthetic
    static let studio = ReleaseChoice(profile: UUID(uuidString: "5EED0000-0000-4000-8000-000000000002")!, label: "Studio",
                                      held: [.name, .tel, .streetAddress, .postalCode, .country], defaultHeld: SyntheticProfile.fields)
    /// An address with no postal code, which the default may not finish.
    static let grans = ReleaseChoice(profile: UUID(uuidString: "5EED0000-0000-4000-8000-000000000003")!, label: "Gran's",
                                     held: [.name, .streetAddress, .country], defaultHeld: SyntheticProfile.fields)
    static let asked: [AutofillField] = [.ccCSC, .ccExp, .ccName, .ccNumber, .country, .email, .name, .postalCode, .streetAddress, .tel]

    func make(_ all: [ReleaseChoice] = [home, studio, grans], suggesting suggested: UUID?, _ form: PageForm = FillerTests.checkout(),
              fulfilment: Set<AutofillField> = FieldCheck.fulfilment) throws -> Result<FormOffer, Filler.Refusal> {
        let choices = try #require(ReleaseChoices(all: all, suggested: suggested, standard: Self.home.profile))
        return FormOffer.make(form, choices: choices, address: FillerTests.endpoint + "/order", fulfilment: fulfilment)
    }

    /// Where the draw isn't sure, 10 of 10 are left to the person: no profile, whichever scored
    /// highest, and rows in the vault's own order.
    @Test func nobodyIsSuggestedWhereTheDrawIsntSure() throws {
        let unsure = try make(suggesting: nil).get()
        #expect(unsure.suggested == nil && unsure.plan.fields == Self.asked && unsure.rows.map(\.profile) == [Self.home, Self.studio, Self.grans].map(\.profile))
        let sure = try make(suggesting: Self.studio.profile).get()
        #expect(sure.suggested == Self.studio && sure.rows == unsure.rows, "the rows never say who was likeliest")
    }

    @Test func eachRowIsItsProfilesOwnSplitAndSaysWhatItLacks() throws {
        let offer = try make(suggesting: Self.home.profile).get()
        #expect(offer.rows[0] == ReleaseRow(profile: Self.home.profile, fields: Self.asked, fromDefault: []))
        #expect(offer.rows[1] == ReleaseRow(profile: Self.studio.profile, fields: Self.asked, fromDefault: [.ccCSC, .ccExp, .ccName, .ccNumber, .email]))
        #expect(offer.rows[2].lacking == [.postalCode] && !offer.rows[2].fields.contains(.postalCode))
    }

    /// The suggestion lacks what the form requires, and another has it: the ask goes, still
    /// suggesting it, so the sheet can say what's missing; nobody else is chosen for the person.
    @Test func aSuggestionThatLacksWhatsRequiredStaysAndSaysSo() throws {
        let offer = try make(suggesting: Self.grans.profile).get()
        #expect(offer.suggested == Self.grans && offer.rows[2].lacking == [.postalCode] && offer.rows[0].lacking.isEmpty)
    }

    /// With nobody who could answer, it stops before the phone is asked, as with one profile.
    @Test func itStopsWhereNobodyHasWhatsRequired() throws {
        for suggested in [Self.grans.profile, nil] {
            let bare = ReleaseChoice(profile: Self.home.profile, label: "Home", held: SyntheticProfile.fields.subtracting([.postalCode]))
            #expect(throws: Filler.Refusal.lacking([.postalCode])) { try make([bare, Self.grans], suggesting: suggested).get() }
        }
    }

    /// A box only one of them would fill, and the page hides: that one isn't offered, and where that
    /// leaves one, there's nothing to change to. As the suggestion, the handoff stops as it did.
    @Test func aProfileWhoseBoxThePageHidesIsLeftOut() throws {
        let hidden = FormControl(id: "h-line2", type: "text", autocomplete: "shipping address-line2", shown: false, width: 1, height: 1, inPage: true)
        let form = FillerTests.checkout(extra: [hidden])
        let plain = ReleaseChoice(profile: Self.home.profile, label: "Home", held: SyntheticProfile.fields.subtracting([.addressLine2]))
        let lined = ReleaseChoice(profile: UUID(), label: "Office", held: SyntheticProfile.fields.union([.addressLine2]))
        let three = try make([plain, Self.studio, lined], suggesting: plain.profile, form).get()
        #expect(three.rows.map(\.profile) == [plain, Self.studio].map(\.profile))
        let two = try make([plain, lined], suggesting: plain.profile, form).get()
        #expect(two.rows.isEmpty && two.suggested == plain)
        #expect(throws: Filler.Refusal.self) { try make([plain, lined], suggesting: lined.profile, form).get() }
        // Unsure, with one left: it's the person's still, and theirs alone to choose.
        let unsure = try make([plain, lined], suggesting: nil, form).get()
        #expect(unsure.suggested == nil && unsure.rows.map(\.profile) == [plain.profile])
    }

    /// A page that names another profile, by its label, its id or a box that asks whose, gets nothing
    /// by it: the same suggestion, the same rows, and that box left as the page made it.
    @Test func aPageThatNamesAnotherProfileChangesNothing() throws {
        let plain = try make(suggesting: Self.home.profile).get()
        let planted = [FormControl(id: "profile", type: "hidden", autocomplete: nil), FormControl(id: "Studio", type: "text", autocomplete: nil),
                       FormControl(id: Self.studio.profile.uuidString, type: "text", autocomplete: "profile"),
                       FormControl(id: "whose", type: "text", autocomplete: "section-Studio name")]
        let named = try make(suggesting: Self.home.profile, FillerTests.checkout(extra: planted)).get()
        #expect(named.suggested == plain.suggested && named.rows == plain.rows)
        let unsure = try make(suggesting: nil, FillerTests.checkout(extra: planted)).get()
        #expect(unsure.suggested == nil && unsure.rows == plain.rows)
    }

    /// An approval of the act alone releases nothing of anybody's: nobody to choose, and no question.
    @Test func anApprovalOfTheActAloneOffersNobody() throws {
        let form = FillerTests.form("act")
        let offer = try make(suggesting: nil, form, fulfilment: []).get()
        #expect(offer.rows.isEmpty && offer.suggested == Self.home && offer.plan.fields.isEmpty)
    }
}
