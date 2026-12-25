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

    // MARK: - Whose details, on the approval sheet (milestone 9)

    static let home = SyntheticProfile.id, grans = UUID(uuidString: "5EED0000-0000-4000-8000-000000000003")!
    static let homes = ReleaseChoice(profile: home, label: "Home", held: SyntheticProfile.fields)
    static let studios = ReleaseChoice(profile: studio, label: "Studio", held: delivery, defaultHeld: SyntheticProfile.fields)
    /// Holds an address with no postal code, which the default may not finish.
    static let partial = ReleaseChoice(profile: grans, label: "Gran's", held: [.name, .streetAddress, .country], defaultHeld: SyntheticProfile.fields)

    static func choices(_ suggested: UUID?) throws -> ReleaseChoices {
        try #require(ReleaseChoices(all: [homes, studios, partial], suggested: suggested, standard: home))
    }

    @Test("Every profile the vault granted may be chosen, and none it didn't")
    func theChoicesAreTheVaults() throws {
        #expect(ReleaseChoices(all: [Self.homes, Self.studios], suggested: Self.grans, standard: Self.home) == nil, "a suggestion the vault didn't grant")
        #expect(ReleaseChoices(all: [Self.studios], suggested: Self.studio, standard: Self.home) == nil, "no default among them")
        #expect(try Self.choices(nil).suggested == nil && Self.choices(Self.studio).suggested == Self.studios)
        #expect(try Self.choices(Self.grans).asked == Self.partial.answerable, "an ask is for what the suggestion can answer")
        #expect(try Self.choices(nil).asked == Self.homes.answerable.union(Self.studios.answerable).union(Self.partial.answerable), "and where nobody is, for what any can")
        #expect(ReleaseChoices.synthetic.all == [.synthetic] && ReleaseChoices.synthetic.rows(requiring: Self.checkout).isEmpty, "one profile leaves nothing to choose")
    }

    @Test("A row for each: its own split, and what it lacks; none for a profile alone")
    func rows() throws {
        let rows = try Self.choices(Self.home).rows(requiring: Self.checkout)
        #expect(rows.map(\.profile) == [Self.home, Self.studio, Self.grans], "in the vault's order, whichever is suggested")
        #expect(try rows == Self.choices(nil).rows(requiring: Self.checkout), "so the rows never say which was likeliest")
        #expect(rows[0] == ReleaseRow(profile: Self.home, fields: Self.checkout, fromDefault: []))
        #expect(rows[1].fromDefault == [.ccCSC, .ccExp, .ccName, .ccNumber, .email] && rows[1].lacking.isEmpty)
        #expect(rows[2].lacking == [.postalCode] && !rows[2].fields.contains(.postalCode))
    }

    @Test("What an ask offers: the suggestion's own fields, or with none every field some row holds; a row no granted profile would release makes no ask")
    func offers() throws {
        let rows = try Self.choices(nil).rows(requiring: Self.checkout)
        func offer(_ suggested: UUID?, _ whose: [ReleaseRow], fields: [AutofillField] = Self.checkout, alone: Bool = false) throws -> ReleaseOffer? {
            try Self.choices(suggested).offer(for: AuthorizationRequest(endpoint: "e", fields: fields, approvalOnly: alone, whose: whose))
        }
        let sure = try #require(try offer(Self.studio, rows)), unsure = try #require(try offer(nil, rows))
        #expect(sure.profile == Self.studio && sure.fromDefault == [.ccCSC, .ccExp, .ccName, .ccNumber, .email] && sure.whose == rows)
        #expect(unsure == ReleaseOffer(profile: nil, fields: Self.checkout, fromDefault: [], whose: rows))
        #expect(try offer(Self.studio, []) != nil && offer(nil, []) == nil, "with nobody suggested there must be somebody to choose")
        // A planted row: a profile the vault never granted, one twice, a field its profile doesn't
        // hold, a split that isn't its own, and a lack it doesn't have.
        let planted = [ReleaseRow(profile: UUID(), fields: Self.checkout, fromDefault: []), rows[0], ReleaseRow(profile: Self.studio, fields: [.sex], fromDefault: []),
                       ReleaseRow(profile: Self.studio, fields: Self.checkout, fromDefault: [.name]), ReleaseRow(profile: Self.studio, fields: [.name], fromDefault: [], lacking: [.tel])]
        for (n, row) in planted.enumerated() {
            #expect(try offer(Self.home, [rows[0], row]) == nil && offer(nil, [rows[0], row], fields: Array(Set(rows[0].fields + row.fields))) == nil, "planted row \(n)")
        }
        #expect(try offer(Self.home, [rows[1]]) == nil, "the suggestion's own row is missing")
        // An approval of the act alone takes nothing of anybody's, so it names the default.
        #expect(try offer(nil, [], fields: [], alone: true) == ReleaseOffer(profile: Self.home, fields: [], fromDefault: []))
        #expect(try offer(Self.studio, [], fields: [], alone: true)?.profile == Self.studio)
    }

    @Test("What a release from each may hold and sign: as suggested, with no mark; from another the ask offered, that one's own, marked with what was suggested; from one that lacks what's required, or none it offered, nothing")
    func terms() throws {
        let rows = try Self.choices(nil).rows(requiring: Self.checkout)
        for suggested in [Self.home, nil] {
            let offer = ReleaseOffer(profile: suggested, fields: Self.checkout, fromDefault: [], whose: rows)
            #expect(offer.terms(from: Self.home)?.pick == (suggested == nil ? Authorization.Pick(suggested: nil) : nil))
            let studio = try #require(offer.terms(from: Self.studio))
            #expect(studio.fields == rows[1].fields && studio.fromDefault == rows[1].fromDefault && studio.pick == Authorization.Pick(suggested: suggested))
            #expect(offer.terms(from: Self.grans) == nil && offer.terms(from: UUID()) == nil)
        }
        // The suggestion itself may lack what's required: nothing goes from it, and another may be picked.
        let lacking = ReleaseOffer(profile: Self.grans, fields: rows[2].fields, fromDefault: rows[2].fromDefault, whose: rows)
        #expect(lacking.terms(from: Self.grans) == nil && lacking.terms(from: Self.home)?.pick == Authorization.Pick(suggested: Self.grans))
        #expect(ReleaseOffer(profile: Self.home, fields: [.name], fromDefault: []).terms(from: Self.studio) == nil, "an ask that offers no other")
    }
}
