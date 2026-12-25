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

/// The profiles a run may release from (milestone 9: whose details is chosen on the approval sheet):
/// every one the vault granted, in its order, and the one the draw suggests, or none where it isn't
/// sure. Ids, labels and field names, never a value.
public struct ReleaseChoices: Sendable, Equatable {
    /// The profile the draw is sure of; nil leaves the choice to the person.
    public let suggested: ReleaseChoice?
    public let all: [ReleaseChoice]
    /// The vault's default profile, which an approval that releases nothing names where nobody's sure.
    public let standard: ReleaseChoice

    /// Nil unless the default is among `all`, and `suggested` too when there is one.
    public init?(all: [ReleaseChoice], suggested: UUID?, standard: UUID) {
        guard let fallback = all.first(where: { $0.profile == standard }) else { return nil }
        let named = all.first { $0.profile == suggested }
        guard suggested == nil || named != nil else { return nil }
        self.all = all
        self.suggested = named
        self.standard = fallback
    }

    /// One profile, with no other to change to.
    public init(_ only: ReleaseChoice) {
        (all, suggested, standard) = ([only], only, only)
    }

    public static let synthetic = ReleaseChoices(.synthetic)

    public func choice(_ profile: UUID) -> ReleaseChoice? {
        all.first { $0.profile == profile }
    }

    /// The fields an ask is for: the suggestion's, or with none, every field some profile could answer.
    public var asked: Set<AutofillField> { suggested?.answerable ?? all.reduce(into: []) { $0.formUnion($1.answerable) } }

    /// A row for each profile, for a form that requires every one of `fields`: what it holds of
    /// them, and what it lacks. Empty when there's nothing to choose. The filler makes its rows from
    /// the form itself (`FormOffer`); this is for an ask with no page, a test host's.
    public func rows(requiring fields: [AutofillField]) -> [ReleaseRow] {
        guard !fields.isEmpty, suggested == nil || all.count > 1 else { return [] }
        return all.map { choice in
            let held = fields.filter(choice.answerable.contains)
            return ReleaseRow(profile: choice.profile, fields: held, fromDefault: choice.split(held) ?? [], lacking: fields.filter { !held.contains($0) })
        }
    }

    /// What an ask for `request` offers: its fields from the suggestion, split as that profile
    /// splits them, and the rows the person may choose among. An approval of the act alone takes
    /// nothing of anybody's, so with no suggestion it names the default. Nil when a profile here
    /// can't answer what the request or a row takes from it, or when a row isn't one of these
    /// profiles, once: an ask never offers more than the vault granted.
    public func offer(for request: AuthorizationRequest) -> ReleaseOffer? {
        guard Set(request.whose.map(\.profile)).count == request.whose.count,
              request.whose.allSatisfy({ row in
                  guard let choice = choice(row.profile) else { return false }
                  return choice.admits(row)
              })
        else { return nil }
        if let named = suggested ?? (request.approvalOnly ? standard : nil) {
            guard let fromDefault = named.split(request.fields) else { return nil }
            let row = request.whose.first { $0.profile == named.profile }
            guard row.map({ $0.fields == request.fields }) ?? request.whose.isEmpty else { return nil }
            return ReleaseOffer(profile: named.profile, fields: request.fields, fromDefault: fromDefault, whose: request.whose)
        }
        guard !request.whose.isEmpty, Set(request.fields) == Set(request.whose.flatMap(\.fields)) else { return nil }
        return ReleaseOffer(profile: nil, fields: request.fields, fromDefault: [], whose: request.whose)
    }
}

extension ReleaseChoice {
    /// Whether `row` is what this profile would release: only fields it answers, split as it splits
    /// them, and lacking only fields it doesn't.
    public func admits(_ row: ReleaseRow) -> Bool {
        row.profile == profile && split(row.fields) == row.fromDefault && answerable.isDisjoint(with: row.lacking)
    }
}

/// What one profile would release for a site's form: the fields it answers, which of them the default
/// fills, and the fields the form requires that it doesn't have. The Mac works the rows out by code
/// from the form's controls and the granted vault's field names; no page and no run names one.
public struct ReleaseRow: Sendable, Equatable, Codable {
    public let profile: UUID
    public let fields: [AutofillField]
    public let fromDefault: [AutofillField]
    public let lacking: [AutofillField]

    public init(profile: UUID, fields: [AutofillField], fromDefault: [AutofillField], lacking: [AutofillField] = []) {
        self.profile = profile
        self.fields = fields.sorted()
        self.fromDefault = fromDefault.sorted()
        self.lacking = lacking.sorted()
    }
}

/// An ask for a release, as the phone reads it and as the Mac keeps it: what it takes from whom.
public protocol ReleaseAsk {
    /// The profile the ask suggests; nil where the draw wasn't sure, so the person must choose.
    var profile: UUID? { get }
    /// The suggestion's fields, and those of them the default fills. Where nothing's suggested, every
    /// field some row holds.
    var fields: [AutofillField] { get }
    var fromDefault: [AutofillField] { get }
    /// A row for each profile the person may choose, the suggestion's among them. Nil when there's
    /// nothing to choose.
    var whose: [ReleaseRow]? { get }
}

/// What an ask offers, before it's sent (`ReleaseChoices.offer(for:)`).
public struct ReleaseOffer: ReleaseAsk, Sendable, Equatable {
    public let profile: UUID?
    public let fields: [AutofillField]
    public let fromDefault: [AutofillField]
    public let whose: [ReleaseRow]?

    public init(profile: UUID?, fields: [AutofillField], fromDefault: [AutofillField], whose: [ReleaseRow] = []) {
        self.profile = profile
        self.fields = fields
        self.fromDefault = fromDefault
        self.whose = whose.isEmpty ? nil : whose
    }
}

/// What a release from one profile holds, for one ask, and what its signature adds.
public struct ReleaseTerms: Sendable, Equatable {
    public let profile: UUID
    public let fields: [AutofillField]
    public let fromDefault: [AutofillField]
    /// That the person chose the profile, and what the ask had suggested. Nil where they left the
    /// ask's suggestion as it was.
    public let pick: Authorization.Pick?

    public init(profile: UUID, fields: [AutofillField], fromDefault: [AutofillField], pick: Authorization.Pick?) {
        self.profile = profile
        self.fields = fields
        self.fromDefault = fromDefault
        self.pick = pick
    }
}

extension ReleaseAsk {
    /// What a release from `profile` must hold and sign, the one rule the phone signs by and the Mac
    /// and its invariants check by. Nil when the ask allows none from it: it has no row, or the row
    /// lacks a field the form requires.
    public func terms(from profile: UUID) -> ReleaseTerms? {
        let row = whose?.first { $0.profile == profile }
        if profile == self.profile {
            guard row?.lacking.isEmpty != false else { return nil }
            return ReleaseTerms(profile: profile, fields: fields, fromDefault: fromDefault, pick: nil)
        }
        guard let row, row.lacking.isEmpty else { return nil }
        return ReleaseTerms(profile: profile, fields: row.fields, fromDefault: row.fromDefault, pick: Authorization.Pick(suggested: self.profile))
    }
}
