import Fields
import Foundation

/// The synthetic seed (milestone 5, item 1). Every build seeds the synthetic profile, as the
/// default, since the Mac's checks know its values. Debug builds can also seed the household:
/// context entries of every kind and two more delivery profiles. Every name and value is
/// invented, and each value of 8 characters or more is distinctive, as the profile's are.
public enum SyntheticHousehold {
    public static let home = SyntheticProfile.id
    public static let studio = UUID(uuidString: "5EED0000-0000-4000-8000-000000000002")!
    public static let grans = UUID(uuidString: "5EED0000-0000-4000-8000-000000000003")!

    /// The profiles each seed set writes, with their values.
    public static func profiles(_ set: SeedSet) -> [(profile: DeliveryProfile, values: [AutofillField: ProfileValue])] {
        switch set {
        case .profile:
            [(DeliveryProfile(id: home, label: SyntheticProfile.label, fields: Array(SyntheticProfile.values.keys), origin: .seed), SyntheticProfile.values)]
        case .household:
            [(DeliveryProfile(id: studio, label: "Studio", fields: Array(studioValues.keys), origin: .seed), studioValues),
             (DeliveryProfile(id: grans, label: "Gran's", fields: Array(gransValues.keys), origin: .seed), gransValues)]
        }
    }

    /// The synthetic sign-ins each seed set writes (milestone 8, C3): the household's has the
    /// kit clinic's account, made up, whose values the kit's account matches (a test reads both).
    public static func signIns(_ set: SeedSet) -> [(entry: SignInEntry, values: [AutofillField: ProfileValue])] {
        switch set {
        case .profile: []
        case .household: [(SignInEntry(id: clinicSignIn, origin: "http://ferrowyn.threshold.test", site: "Ferrowyn Clinic", fields: Array(clinicValues.keys)),
                           clinicValues)]
        }
    }

    public static let clinicSignIn = UUID(uuidString: "5EED0000-0000-4000-8000-0000000000C1")!
    /// The sign-ins compartment's canary (DESIGN-Outline, section 9), its password: made-up words
    /// with no digit and no address sign, so only the canary check catches them in a frame sent to
    /// an agent or anything an agent sent.
    public static let signInCanary = "Orrelwick Tansymoor"
    static let clinicValues: [AutofillField: ProfileValue] = [
        .username: .text("wren.tally@example.test"),
        .currentPassword: .text(signInCanary),
    ]

    /// The context entries each seed set writes.
    public static func entries(_ set: SeedSet) -> [ContextEntry] {
        switch set {
        case .profile: []
        case .household: household
        }
    }

    public static let studioValues: [AutofillField: ProfileValue] = [
        .name: .text("Ottoline Quaxby"),
        .givenName: .text("Ottoline"),
        .familyName: .text("Quaxby"),
        .tel: .text("+1 202 555 0163"),
        .telCountryCode: .text("+1"),
        .telNational: .text("202 555 0163"),
        .streetAddress: .text("12 Brassmoor Yard"),
        .addressLine1: .text("12 Brassmoor Yard"),
        .addressLevel2: .text("Fenmarrow Reach"),
        .addressLevel1: .text("CA"),
        .postalCode: .text("94117"),
        .country: .country(code: "US", name: "United States"),
        .countryName: .country(code: "US", name: "United States"),
    ]

    public static let gransValues: [AutofillField: ProfileValue] = [
        .name: .text("Wilhelmina Quaxby"),
        .givenName: .text("Wilhelmina"),
        .familyName: .text("Quaxby"),
        .tel: .text("+1 202 555 0179"),
        .telCountryCode: .text("+1"),
        .telNational: .text("202 555 0179"),
        .streetAddress: .text("3 Thistledown Crescent"),
        .addressLine1: .text("3 Thistledown Crescent"),
        .addressLevel2: .text("Mossbury Wold"),
        .addressLevel1: .text("CA"),
        .postalCode: .text("94123"),
        .country: .country(code: "US", name: "United States"),
        .countryName: .country(code: "US", name: "United States"),
    ]

    private static func entry(_ n: Int, _ text: String, _ kind: ContextEntry.Kind, sensitive: Bool = false, profile: UUID? = nil) -> ContextEntry {
        ContextEntry(id: UUID(uuidString: String(format: "5EED0000-0000-4000-8000-1000000000%02d", n))!, text: text, kind: kind,
                     sensitive: sensitive, written: Date(timeIntervalSince1970: 1_796_601_600 + Double(n)), profile: profile, origin: .seed)
    }

    /// Two entries that disagree about the time of day, for the question that asks which to
    /// keep (milestone 6 breadth's follow-up): no seed set writes them, and the phone's UI tests
    /// add them (`-ThresholdSeedTimes`).
    public static let times: [ContextEntry] = [
        entry(20, "I only book appointments in the morning.", .preference),
        entry(21, "I can only get away from work at lunchtime.", .circumstance),
    ]

    private static let household: [ContextEntry] = [
        entry(1, "My shirt and jumper size is M in most brands.", .size),
        entry(2, "My trousers are W30 L32.", .size),
        entry(3, "Tobin wears age 9-10 in most shops.", .size),
        entry(4, "I prefer dark colours: navy, charcoal, forest green.", .preference),
        entry(5, "I only buy natural fibres: cotton, wool, linen.", .preference),
        entry(6, "Never buy from FastThread; I avoid that brand.", .avoid),
        entry(7, "Tobin's birthday is on 14 January.", .occasion),
        entry(8, "Wren is my partner, and Tobin is our son.", .person),
        entry(9, "My studio is across town from home.", .place, profile: studio),
        entry(10, "Wren is allergic to wool.", .health, sensitive: true),
        entry(11, "I'm on a tight budget until March.", .circumstance, sensitive: true),
        entry(12, "Gifts for Gran go straight to Gran's.", .delivery, profile: grans),
        entry(13, "I like gifts wrapped in plain brown paper.", .note),
    ]
}
