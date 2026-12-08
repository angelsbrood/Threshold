import Foundation

/// Which delivery profile a release reads (milestone 5, item 2): one named profile, with the
/// default profile filling the fields the named one doesn't hold, such as the card and email
/// when a task ships to the Studio profile. An address is never put together from two
/// profiles: if the named profile holds any address field, every address field comes from it,
/// and one it lacks can't be answered. The Mac splits each request so, the phone checks the
/// split before it shows the ask, and the proof signs the profile and the split.
///
/// It holds ids, labels and field names, never a value.
public struct ReleaseChoice: Sendable, Equatable {
    /// The named profile's id.
    public let profile: UUID
    /// Its label, as the person wrote it.
    public let label: String
    /// The fields the named profile holds.
    public let held: Set<AutofillField>
    /// The fields the default profile holds, or none when the named profile is the default.
    public let defaultHeld: Set<AutofillField>

    public init(profile: UUID, label: String, held: some Sequence<AutofillField>, defaultHeld: some Sequence<AutofillField> = []) {
        self.profile = profile
        self.label = label
        self.held = Set(held)
        self.defaultHeld = Set(defaultHeld)
    }

    /// The synthetic profile alone: what a run with no context releases from.
    public static let synthetic = ReleaseChoice(profile: SyntheticProfile.id, label: SyntheticProfile.label, held: SyntheticProfile.fields)

    /// The fields of an address. One address comes from one profile.
    public static let address: Set<AutofillField> = [
        .streetAddress, .addressLine1, .addressLine2, .addressLine3,
        .addressLevel4, .addressLevel3, .addressLevel2, .addressLevel1,
        .country, .countryName, .postalCode,
    ]

    /// The fields the default may fill: none of the address's when the named profile holds
    /// any of it.
    private var fillable: Set<AutofillField> {
        held.isDisjoint(with: Self.address) ? defaultHeld : defaultHeld.subtracting(Self.address)
    }

    /// Every field this choice can answer.
    public var answerable: Set<AutofillField> {
        held.union(fillable)
    }

    /// The fields of `fields` that come from the default profile, sorted, or nil if any can't
    /// be answered (the named profile lacks it, and the default may not fill it).
    public func split(_ fields: some Sequence<AutofillField>) -> [AutofillField]? {
        var fromDefault: [AutofillField] = []
        for field in Set(fields) where !held.contains(field) {
            guard fillable.contains(field) else { return nil }
            fromDefault.append(field)
        }
        return fromDefault.sorted()
    }

    /// True if `fromDefault` is this choice's own split of `fields`: what the phone checks
    /// before it shows an ask.
    public func admits(_ fields: [AutofillField], fromDefault: [AutofillField]) -> Bool {
        split(fields) == fromDefault.sorted()
    }
}
