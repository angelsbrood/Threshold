import Fields
import Foundation
import Testing

/// Which profile a release reads (milestone 5, item 2): the named profile, the default for
/// the rest, and never an address from two profiles.
struct ReleaseChoiceTests {
    static let studio = UUID(uuidString: "5EED0000-0000-4000-8000-000000000002")!
    /// A delivery profile as the household's Studio holds it: a name, a phone and an address.
    static let delivery: [AutofillField] = [.name, .givenName, .familyName, .tel, .telCountryCode, .telNational,
                                            .streetAddress, .addressLine1, .addressLevel2, .addressLevel1, .postalCode, .country, .countryName]
    static let checkout: [AutofillField] = [.ccCSC, .ccExp, .ccName, .ccNumber, .country, .email, .name, .postalCode, .streetAddress, .tel]

    @Test func theDefaultFillsWhatTheNamedProfileDoesntHold() {
        let choice = ReleaseChoice(profile: Self.studio, label: "Studio", held: Self.delivery, defaultHeld: SyntheticProfile.fields)
        #expect(choice.split(Self.checkout) == [.ccCSC, .ccExp, .ccName, .ccNumber, .email])
        #expect(choice.admits(Self.checkout, fromDefault: [.email, .ccNumber, .ccName, .ccExp, .ccCSC]), "in any order")
        #expect(!choice.admits(Self.checkout, fromDefault: [.ccCSC, .ccExp, .ccName, .ccNumber]), "one short")
        #expect(!choice.admits(Self.checkout, fromDefault: [.ccCSC, .ccExp, .ccName, .ccNumber, .email, .name]), "the name is Studio's")
    }

    /// An address comes from one profile: the named one's is never filled out with the
    /// default's parts. The control: a profile with no address takes the default's whole.
    @Test func anAddressIsNeverFromTwoProfiles() {
        let partial = ReleaseChoice(profile: Self.studio, label: "Studio", held: [.name, .streetAddress, .country],
                                    defaultHeld: SyntheticProfile.fields)
        #expect(partial.split([.name, .streetAddress, .postalCode]) == nil, "the default's postal code would finish Studio's address")
        #expect(!partial.answerable.contains(.postalCode))
        #expect(partial.split([.name, .streetAddress, .email]) == [.email], "but it fills the email")

        let noAddress = ReleaseChoice(profile: Self.studio, label: "Studio", held: [.name, .tel], defaultHeld: SyntheticProfile.fields)
        #expect(noAddress.split([.name, .streetAddress, .postalCode]) == [.postalCode, .streetAddress])
    }

    @Test func theDefaultAloneFillsNothingElse() {
        #expect(ReleaseChoice.synthetic.profile == SyntheticProfile.id)
        #expect(ReleaseChoice.synthetic.split(Self.checkout) == [])
        #expect(ReleaseChoice.synthetic.answerable == SyntheticProfile.fields)
        #expect(ReleaseChoice.synthetic.split([.name, .sex]) == nil, "a field no profile holds")
    }
}
