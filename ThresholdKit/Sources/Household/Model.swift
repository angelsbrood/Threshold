import Fields
import Foundation

/// Where an item came from: the synthetic seed, which pairing again replaces, or the person,
/// whose items pairing again keeps (milestone 5, item 1).
public enum Origin: String, Sendable, Codable {
    case seed
    case written
}

/// One thing the person wrote for the agent to know (remit item 8): a size, a preference, a
/// brand to avoid. It never holds a particular, which the phone checks as it's written
/// (`WrittenCheck`). It goes to the Mac for a task's draw, never to an endpoint.
public struct ContextEntry: Sendable, Equatable, Codable, Identifiable {
    public enum Kind: String, Sendable, Codable, CaseIterable {
        case size
        case preference
        case avoid
        case occasion
        case person
        case place
        case health
        case circumstance
        case delivery
        case note
    }

    public var id: UUID
    public var text: String
    public var kind: Kind
    /// Drawing it asks the person first (DESIGN-Context decision 5).
    public var sensitive: Bool
    public var written: Date
    /// The delivery profile it's about, by id, never by its values.
    public var profile: UUID?
    public var origin: Origin

    public init(id: UUID = UUID(), text: String, kind: Kind = .note, sensitive: Bool = false, written: Date = Date(),
                profile: UUID? = nil, origin: Origin = .written) {
        self.id = id
        self.text = text
        self.kind = kind
        self.sensitive = sensitive
        self.written = written
        self.profile = profile
        self.origin = origin
    }
}

/// A delivery profile, by its label and the fields it holds: never a value. Its values are
/// Keychain items behind Face ID, one per field.
public struct DeliveryProfile: Sendable, Equatable, Codable, Identifiable {
    public var id: UUID
    public var label: String
    public var fields: [AutofillField]
    public var origin: Origin
    /// Face ID's state hash when a value was last written or read with Face ID, if the phone
    /// has Face ID. A different hash now means its values may be unreadable (`.biometryCurrentSet`).
    public var faceState: Data?

    public init(id: UUID = UUID(), label: String, fields: [AutofillField] = [], origin: Origin = .written, faceState: Data? = nil) {
        self.id = id
        self.label = label
        self.fields = fields.sorted()
        self.origin = origin
        self.faceState = faceState
    }
}

/// One entry of the vault's sign-ins compartment (milestone 8, C3): a site's origin, its name as
/// the sheet shows it, and which of the sign-in's fields its items hold, behind Face ID like a
/// profile's, at account `<id>/<field>`. The directory holds this, never a value.
public struct SignInEntry: Sendable, Equatable, Codable, Identifiable {
    public var id: UUID
    public var origin: String
    public var site: String
    public var fields: [AutofillField]

    public init(id: UUID, origin: String, site: String, fields: [AutofillField]) {
        self.id = id
        self.origin = origin
        self.site = site
        self.fields = fields.sorted()
    }

}

/// The synthetic sets a vault can be seeded with.
public enum SeedSet: String, Sendable, Codable, CaseIterable {
    /// The synthetic profile, the default, which every build seeds (the Mac's checks know it).
    case profile
    /// The synthetic household: its context entries and two more profiles (Debug builds).
    case household
}

/// The vault's index of profiles: on the device, the only one, since profiles behind Face ID
/// can't be listed without a prompt (probe 2). It holds labels and field names, never a value,
/// and it's written in the same step as every change to a profile.
public struct Directory: Sendable, Equatable, Codable {
    public static let currentVersion = 1

    public var version: Int
    /// The profile a release reads until releases name a profile (item 2): the seeded one.
    public var defaultProfile: UUID
    public var profiles: [DeliveryProfile]
    public var seeds: Set<SeedSet>
    /// The sign-ins compartment's entries (milestone 8, C3): each site's origin and which
    /// fields it holds, never a value. Absent in a directory written before it.
    public var signIns: [SignInEntry]?

    public init(defaultProfile: UUID, profiles: [DeliveryProfile] = [], seeds: Set<SeedSet> = []) {
        version = Self.currentVersion
        self.defaultProfile = defaultProfile
        self.profiles = profiles
        self.seeds = seeds
    }

    public func profile(_ id: UUID) -> DeliveryProfile? {
        profiles.first { $0.id == id }
    }

    /// The sign-in entry for `origin`, or nil.
    public func signIn(origin: String) -> SignInEntry? {
        (signIns ?? []).first { $0.origin == origin }
    }

    public func signIn(_ id: UUID) -> SignInEntry? {
        (signIns ?? []).first { $0.id == id }
    }

    /// Profiles' labels by id, for messages that name a profile.
    public var labels: [UUID: String] {
        Dictionary(profiles.map { ($0.id, $0.label) }, uniquingKeysWith: { first, _ in first })
    }
}

extension AutofillField {
    /// The kind of value a field holds, as the synthetic profile holds it: what the editor asks for.
    public var valueKind: ValueKind {
        switch self {
        case .ccExp: .month
        case .bday: .date
        case .ccExpMonth, .ccExpYear, .bdayDay, .bdayMonth, .bdayYear: .integer
        case .country, .countryName: .country
        default: .text
        }
    }

    public enum ValueKind: Sendable {
        case text
        case month
        case date
        case integer
        case country
    }

    /// The editor's groups, in order, each with the fields the synthetic profile holds.
    public static let groups: [(name: String, fields: [AutofillField])] = [
        ("Name", [.name, .givenName, .familyName]),
        ("Contact", [.email, .tel, .telCountryCode, .telNational]),
        ("Address", [.streetAddress, .addressLine1, .addressLevel2, .addressLevel1, .postalCode, .country, .countryName]),
        ("Card", [.ccName, .ccNumber, .ccExp, .ccExpMonth, .ccExpYear, .ccCSC, .ccType]),
        ("Other", [.organization, .bday]),
    ]

    /// Every field the editor offers: the details a person can add to a profile.
    public static let editable = Set(groups.flatMap(\.fields))
}
