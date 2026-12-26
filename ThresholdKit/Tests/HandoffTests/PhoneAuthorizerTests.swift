import CommitmentSamples
import CryptoKit
import Envelope
import Fields
import Foundation
@testable import Handoff
import Link
import Synchronization
import Testing

/// `PhoneAuthorizer` with the ask stubbed: the link half (item 5) and the Mac's check of each
/// release (item 6). `FillerTests` runs it through the filler against a fake phone.
@MainActor
struct PhoneAuthorizerTests {
    nonisolated static let endpoint = "http://shop.threshold.test"
    nonisolated static let request = AuthorizationRequest(endpoint: endpoint, fields: [.name], commitment: .shirt)
    nonisolated static let key = P256.Signing.PrivateKey()
    nonisolated static let approvedAt = Date(timeIntervalSince1970: 1_800_000_000.123)

    /// The Studio profile: its own address and name, with Home (the default) filling the rest.
    nonisolated static let studio = ReleaseChoice(profile: UUID(uuidString: "5EED0000-0000-4000-8000-000000000002")!, label: "Studio",
                                                  held: [.name, .streetAddress, .postalCode],
                                                  defaultHeld: [.name, .email, .ccNumber, .streetAddress, .addressLine2])

    nonisolated static func ask(_ fields: [AutofillField], request: UUID = UUID(), endpoint: String = endpoint,
                                profile: UUID? = SyntheticProfile.id, label: String? = SyntheticProfile.label,
                                fromDefault: [AutofillField] = [], commitment: Commitment = .shirt,
                                notHeld: [DecidedFact] = [], undecided: [Int] = [], noted: [Int] = [], whose: [ReleaseRow] = []) -> LinkWire.AuthorizationAsk {
        LinkWire.AuthorizationAsk(request: request, task: UUID(), endpoint: endpoint, fields: fields.sorted(), profile: profile, label: label,
                                  fromDefault: fromDefault.sorted(), commitment: commitment, notHeld: notHeld, undecided: undecided, noted: noted, whose: whose, nonce: Data((0..<32).map { _ in UInt8.random(in: 0...255) }), expires: .distantFuture)
    }

    /// The phone's answer to `ask`: `released`'s values (the ask's fields by default), from
    /// `profile` with `fromDefault` (the ask's by default), signed by `key` over the ask, the
    /// profile (`signedProfile`, the answer's by default), the split, the order (`signedOrder`,
    /// the ask's by default; none, over `/2`, if `older`) and `signedAt` (the approval time by
    /// default), with what the page has no place for and what nobody decided unless `unshown` (a phone
    /// that doesn't show them). Where the person picked whose details, `profile` is theirs, and the
    /// phone takes its fields, split and mark from the ask's own row; `unpicked` signs no mark.
    nonisolated static func answer(_ ask: LinkWire.AuthorizationAsk, released: [AutofillField]? = nil, key: P256.Signing.PrivateKey = key,
                                   signedAt: Date = approvedAt, profile: UUID? = nil, fromDefault: [AutofillField]? = nil,
                                   signedProfile: UUID? = nil, signedOrder: Commitment? = nil, older: Bool = false,
                                   unshown: Bool = false, unpicked: Bool = false) -> LinkDesk.Answer {
        let profile = profile ?? ask.profile ?? UUID(), terms = ask.terms(from: profile)
        let fromDefault = fromDefault ?? terms?.fromDefault ?? ask.fromDefault, fields = terms?.fields ?? ask.fields
        let message = older
            ? FakePhone.olderMessage(request: ask.request, profile: signedProfile ?? profile, nonce: ask.nonce, endpoint: ask.endpoint,
                                     fields: ask.fields, fromDefault: fromDefault, approvedAt: signedAt)
            : ReleaseProof.message(request: ask.request, profile: signedProfile ?? profile, nonce: ask.nonce, endpoint: ask.endpoint,
                                   fields: fields, fromDefault: fromDefault, commitment: signedOrder ?? ask.commitment,
                                   notHeld: unshown ? [] : ask.notHeld ?? [], undecided: unshown ? [] : ask.undecided ?? [],
                                   noted: unshown ? [] : ask.noted ?? [], pick: unpicked ? nil : terms?.pick, approvedAt: signedAt)
        return LinkDesk.Answer(ask: ask, profile: profile, fromDefault: fromDefault, approvedAt: approvedAt,
                               signature: (try? key.signature(for: message).derRepresentation) ?? Data(),
                               values: (released ?? fields).compactMap { field in SyntheticProfile.values[field].map { .init(field: field, value: $0) } })
    }

    nonisolated static func answer(_ fields: [AutofillField], request: UUID = UUID()) -> LinkDesk.Answer {
        answer(ask(fields, request: request))
    }

    final class Asks: Sendable {
        let count = Mutex(0)
        /// The choice (nil: the person must choose) and split each ask was made with.
        let made = Mutex<[(ReleaseChoice?, [AutofillField])]>([])
        /// What each profile could release, as each ask was made with.
        let whose = Mutex<[[ReleaseRow]]>([])
        /// The order each ask was made with.
        let orders = Mutex<[Commitment]>([])
        /// What the page has no place for, as each ask was made with.
        let notHeld = Mutex<[[DecidedFact]]>([])
        /// The places of what nobody decided, as each ask was made with.
        let undecided = Mutex<[[Int]]>([])
        /// The places of who a note names, as each ask was made with.
        let noted = Mutex<[[Int]]>([])
        let cleared = Mutex<[(UUID, Duration)]>([])
    }

    /// An authorizer whose ask returns `result`, with Home holding `answerable` chosen, `choice` if
    /// given, or `choices` where the person may choose.
    func authorizer(answerable: [AutofillField] = [.name, .email], choice: ReleaseChoice? = nil, choices: ReleaseChoices? = nil, releaseKey: Data = key.publicKey.x963Representation,
                    _ result: @escaping @Sendable () throws -> LinkDesk.Answer) -> (PhoneAuthorizer, Asks) {
        let asks = Asks()
        let authorizer = PhoneAuthorizer(releaseKey: releaseKey, ask: { _, _, choice, fromDefault, order, notHeld, undecided, noted, whose, _ in
            asks.count.withLock { $0 += 1 }
            asks.notHeld.withLock { $0.append(notHeld) }
            asks.undecided.withLock { $0.append(undecided) }
            asks.noted.withLock { $0.append(noted) }
            asks.whose.withLock { $0.append(whose) }
            asks.made.withLock { $0.append((choice, fromDefault)) }
            asks.orders.withLock { $0.append(order) }
            return try result()
        }, cleared: { request, held in asks.cleared.withLock { $0.append((request, held)) } })
        try? authorizer.choose(choices ?? ReleaseChoices(choice ?? ReleaseChoice(profile: SyntheticProfile.id, label: SyntheticProfile.label, held: answerable)))
        return (authorizer, asks)
    }

    @Test func itRefusesBeforeAskingForWhatThePhoneCantAnswer() async throws {
        let (authorizer, asks) = authorizer(answerable: [.name]) { Self.answer([.name]) }
        await #expect(throws: AuthorizationError.unanswerable([.email])) {
            try await authorizer.authorize(AuthorizationRequest(endpoint: Self.endpoint, fields: [.name, .email], commitment: .shirt))
        }
        await #expect(throws: AuthorizationError.emptyRequest) {
            try await authorizer.authorize(AuthorizationRequest(endpoint: Self.endpoint, fields: [], commitment: .shirt))
        }
        #expect(asks.count.withLock { $0 } == 0)
    }

    @Test(arguments: [
        (LinkDesk.AskError.declined("not now"), AuthorizationError.declined("not now")),
        (.expired, .expired),
        (.withdrawn(.cancelled), .withdrawn),
        (.withdrawn(.taskEnded), .withdrawn),
    ])
    func anUnansweredAskThrows(ask: LinkDesk.AskError, expected: AuthorizationError) async throws {
        let (authorizer, _) = authorizer { throw ask }
        await #expect(throws: expected) { try await authorizer.authorize(Self.request) }
    }

    @Test func aCancelledAskStaysACancellation() async throws {
        let (authorizer, _) = authorizer { throw CancellationError() }
        await #expect(throws: CancellationError.self) { try await authorizer.authorize(Self.request) }
    }

    @Test func aSignedReleaseIsFaceIDsWithItsProof() async throws {
        let ask = Self.ask([.name])
        let answer = Self.answer(ask)
        let (authorizer, _) = authorizer { answer }
        let release = try await authorizer.authorize(Self.request)
        #expect(release.value(for: .name) == SyntheticProfile.values[.name])
        #expect(release.authorization == Authorization(
            endpoint: Self.endpoint, fields: [.name], profile: SyntheticProfile.id, commitment: .shirt, approvedAt: Self.approvedAt, method: .faceID,
            proof: Authorization.Proof(request: ask.request, nonce: ask.nonce, signature: answer.signature)))
        #expect(authorizer.asked == [Authorization.Asked(request: ask.request, nonce: ask.nonce, endpoint: Self.endpoint, fields: [.name],
                                                         profile: SyntheticProfile.id, fromDefault: [], commitment: .shirt)])
        #expect(authorizer.releaseKey == Self.key.publicKey.x963Representation)
    }

    /// The person's review (2026-12-18): what the person decided that the site's page has no place
    /// for goes with the ask, and the release's record and signature cover it. A phone that signed
    /// without it, which didn't show it, is refused, and so is an ask that dropped it.
    @Test func whatThePageHasNoPlaceForIsAskedAndSigned() async throws {
        let issue = DecidedFact("Issue", .equal, [.text("Cracked glass")], source: .ask)
        let request = AuthorizationRequest(endpoint: Self.endpoint, fields: [.name], commitment: .shirt, notHeld: [issue])
        let ask = Self.ask([.name], notHeld: [issue])
        #expect(ask.notHeld == [issue])
        let (authorizer, asks) = authorizer { Self.answer(ask) }
        let release = try await authorizer.authorize(request)
        #expect(asks.notHeld.withLock { $0 } == [[issue]])
        #expect(release.authorization.notHeld == [issue])
        #expect(authorizer.asked.map(\.notHeld) == [[issue]])
        let (unshown, _) = self.authorizer { Self.answer(ask, unshown: true) }
        await #expect(throws: AuthorizationError.unverified("its signature isn't the paired release key's over this ask")) {
            try await unshown.authorize(request)
        }
        let (dropped, _) = self.authorizer { Self.answer(Self.ask([.name])) }
        await #expect(throws: AuthorizationError.unverified("the ask it answers isn't this request")) { try await dropped.authorize(request) }
        // The control: none asked, none recorded.
        let (plain, _) = self.authorizer { Self.answer(Self.ask([.name])) }
        #expect(try await plain.authorize(Self.request).authorization.notHeld == nil)
    }

    /// The chosen facts nobody decided (milestone 9, C3) go with the ask, and the release's record
    /// and signature cover them. A phone that signed without the marks, which didn't show them, is
    /// refused, and so is an ask that dropped or moved one; a mark on nothing chosen is never asked.
    @Test func whatNobodyDecidedIsAskedAndSigned() async throws {
        func request(_ places: [Int]) -> AuthorizationRequest { AuthorizationRequest(endpoint: Self.endpoint, fields: [.name], commitment: .shirt, undecided: places) }
        let ask = Self.ask([.name], undecided: [1])
        let (authorizer, asks) = authorizer { Self.answer(ask) }
        let release = try await authorizer.authorize(request([1]))
        #expect(asks.undecided.withLock { $0 } == [[1]])
        #expect(release.authorization.undecided == [1] && authorizer.asked.map(\.undecided) == [[1]])
        #expect(Footprint.Release(release.authorization).undecided == [1])
        let kept = try JSONDecoder().decode(Footprint.Release.self, from: JSONEncoder().encode(Footprint.Release(release.authorization)))
        #expect(kept.undecided == [1])
        let (unshown, _) = self.authorizer { Self.answer(ask, unshown: true) }
        await #expect(throws: AuthorizationError.unverified("its signature isn't the paired release key's over this ask")) { try await unshown.authorize(request([1])) }
        for sent in [[], [0]] {
            let (other, _) = self.authorizer { Self.answer(Self.ask([.name], undecided: sent)) }
            await #expect(throws: AuthorizationError.unverified("the ask it answers isn't this request")) { try await other.authorize(request([1])) }
        }
        let (never, unasked) = self.authorizer { Self.answer(ask) }
        for places in [[4], [9]] { await #expect(throws: AuthorizationError.noCommitment) { try await never.authorize(request(places)) } }
        #expect(unasked.count.withLock { $0 } == 0)
        // The control: none asked, none recorded.
        let (plain, _) = self.authorizer { Self.answer(Self.ask([.name])) }
        #expect(try await plain.authorize(Self.request).authorization.undecided == nil)
    }

    /// Who a note of the person's names (B2) goes the same way, apart from what nobody decided: a
    /// phone that didn't show the mark is refused, and so is an ask that dropped it or turned it
    /// into the other one; a fact marked both ways is never asked.
    @Test func whoANoteNamesIsAskedAndSigned() async throws {
        func request(_ undecided: [Int], _ noted: [Int]) -> AuthorizationRequest {
            AuthorizationRequest(endpoint: Self.endpoint, fields: [.name], commitment: .shirt, undecided: undecided, noted: noted)
        }
        let ask = Self.ask([.name], undecided: [1], noted: [0])
        let (authorizer, asks) = authorizer { Self.answer(ask) }
        let release = try await authorizer.authorize(request([1], [0]))
        #expect(asks.noted.withLock { $0 } == [[0]] && asks.undecided.withLock { $0 } == [[1]])
        #expect(release.authorization.noted == [0] && authorizer.asked.map(\.noted) == [[0]])
        let kept = try JSONDecoder().decode(Footprint.Release.self, from: JSONEncoder().encode(Footprint.Release(release.authorization)))
        #expect(kept.noted == [0] && kept.undecided == [1])
        let (unshown, _) = self.authorizer { Self.answer(ask, unshown: true) }
        await #expect(throws: AuthorizationError.unverified("its signature isn't the paired release key's over this ask")) { try await unshown.authorize(request([1], [0])) }
        for (undecided, noted) in [([1], []), ([0, 1], [])] as [([Int], [Int])] {
            let (other, _) = self.authorizer { Self.answer(Self.ask([.name], undecided: undecided, noted: noted)) }
            await #expect(throws: AuthorizationError.unverified("the ask it answers isn't this request")) { try await other.authorize(request([1], [0])) }
        }
        let (never, unasked) = self.authorizer { Self.answer(ask) }
        await #expect(throws: AuthorizationError.noCommitment) { try await never.authorize(request([1], [1])) }
        #expect(unasked.count.withLock { $0 } == 0)
        // The control: none asked, none recorded.
        let (plain, _) = self.authorizer { Self.answer(Self.ask([.name])) }
        #expect(try await plain.authorize(Self.request).authorization.noted == nil)
    }

    /// Rule 7 (milestone 6, item 5): what the card says the shop got is what the phone signed,
    /// part for part, so the message the card's release block makes is the signed one, byte for byte.
    @Test func theFootprintsReleaseIsTheSignedOne() async throws {
        let ask = Self.ask([.name])
        let answer = Self.answer(ask)
        let (authorizer, _) = authorizer { answer }
        let release = try await authorizer.authorize(Self.request)
        let shown = Footprint.Release(release.authorization)
        #expect(shown.endpoint == ask.endpoint && shown.profile == ask.profile && shown.fields == ask.fields && shown.fromDefault == ask.fromDefault
                && shown.commitment == ask.commitment && shown.faceID)
        // Over the wire and back, as the phone keeps it.
        let card = LinkWire.Card(id: ask.task, revision: 3, state: .completed,
                                 footprint: Footprint(agents: [], releases: [shown], roomErased: true, checksPassed: true))
        let kept = try #require(try JSONDecoder().decode(LinkWire.Card.self, from: FrameCodec.encode(card).dropFirst(5)).footprint?.releases.first)
        let order = try #require(kept.commitment)
        let signed = ReleaseProof.message(request: ask.request, profile: SyntheticProfile.id, nonce: ask.nonce, endpoint: ask.endpoint, fields: ask.fields,
                                          fromDefault: ask.fromDefault, commitment: ask.commitment, approvedAt: answer.approvedAt)
        #expect(ReleaseProof.message(request: ask.request, profile: kept.profile, nonce: ask.nonce, endpoint: kept.endpoint, fields: kept.fields,
                                     fromDefault: kept.fromDefault, commitment: order, approvedAt: kept.approvedAt) == signed)
        #expect(ReleaseProof.verify(signature: answer.signature, releaseKey: Self.key.publicKey.x963Representation, request: ask.request,
                                    profile: kept.profile, nonce: ask.nonce, endpoint: kept.endpoint, fields: kept.fields,
                                    fromDefault: kept.fromDefault, commitment: order, approvedAt: kept.approvedAt))
    }

    @Test func aReleaseSignedByAnotherKeyIsRefused() async throws {
        let (authorizer, _) = authorizer { Self.answer(Self.ask([.name]), key: P256.Signing.PrivateKey()) }
        await #expect(throws: AuthorizationError.unverified("its signature isn't the paired release key's over this ask")) {
            try await authorizer.authorize(Self.request)
        }
    }

    @Test func aReleaseWithNoSignatureIsRefused() async throws {
        let (authorizer, _) = authorizer {
            let answer = Self.answer(Self.ask([.name]))
            return LinkDesk.Answer(ask: answer.ask, profile: answer.profile, fromDefault: answer.fromDefault, approvedAt: answer.approvedAt,
                                   signature: Data(), values: answer.values)
        }
        await #expect(throws: AuthorizationError.unverified("its signature isn't the paired release key's over this ask")) {
            try await authorizer.authorize(Self.request)
        }
    }

    /// The signature covers the approval time: a release whose time isn't the signed one fails.
    @Test func aReleaseWhoseTimeIsntTheSignedOneIsRefused() async throws {
        let (authorizer, _) = authorizer { Self.answer(Self.ask([.name]), signedAt: Self.approvedAt.addingTimeInterval(1)) }
        await #expect(throws: AuthorizationError.unverified("its signature isn't the paired release key's over this ask")) {
            try await authorizer.authorize(Self.request)
        }
    }

    @Test(arguments: [
        [AutofillField.name, .email],
        [],
        [.email],
        [.name, .name],
    ])
    func aReleaseWhoseFieldsArentExactlyTheAsksIsRefused(released: [AutofillField]) async throws {
        let (authorizer, _) = authorizer { Self.answer(Self.ask([.name]), released: released) }
        await #expect(throws: AuthorizationError.self) { try await authorizer.authorize(Self.request) }
    }

    @Test func aReleaseHoldingAFieldTwiceSaysSo() async throws {
        let (authorizer, _) = authorizer { Self.answer(Self.ask([.name]), released: [.name, .name]) }
        await #expect(throws: AuthorizationError.unverified("it holds a field twice")) { try await authorizer.authorize(Self.request) }
    }

    @Test func aReleaseWithAnExtraFieldSaysSo() async throws {
        let (authorizer, _) = authorizer { Self.answer(Self.ask([.name]), released: [.name, .email]) }
        await #expect(throws: AuthorizationError.unverified("its fields aren't exactly the ones asked for")) { try await authorizer.authorize(Self.request) }
    }

    @Test func aReleaseForAnotherAskIsRefused() async throws {
        let (authorizer, _) = authorizer { Self.answer(Self.ask([.name], endpoint: "http://elsewhere.test")) }
        await #expect(throws: AuthorizationError.unverified("the ask it answers isn't this request")) { try await authorizer.authorize(Self.request) }
    }

    @Test func itNeverAsksWithNoProfileChosen() async throws {
        let asks = Asks()
        let authorizer = PhoneAuthorizer(releaseKey: Self.key.publicKey.x963Representation, ask: { _, _, _, _, _, _, _, _, _, _ in
            asks.count.withLock { $0 += 1 }
            return Self.answer([.name])
        }, cleared: { _, _ in })
        #expect(authorizer.choices == nil)
        await #expect(throws: AuthorizationError.unchosen) { try await authorizer.authorize(Self.request) }
        #expect(asks.count.withLock { $0 } == 0)
    }

    @Test func itAnswersTheChosenProfilesFieldsWithTheDefaultFillingTheRest() throws {
        let (authorizer, _) = authorizer(choice: Self.studio) { Self.answer([.name]) }
        // The address comes whole from Studio: Home's second address line doesn't fill it.
        #expect(authorizer.choices?.suggested?.answerable == [.name, .streetAddress, .postalCode, .email, .ccNumber])
    }

    /// Studio at a checkout: the name and address from Studio, the email and card from Home.
    @Test func itAsksTheNamedProfileWithTheSplitAndChecksTheReleaseAgainstBoth() async throws {
        let fields: [AutofillField] = [.ccNumber, .email, .name, .postalCode, .streetAddress]
        let ask = Self.ask(fields, profile: Self.studio.profile, label: "Studio", fromDefault: [.email, .ccNumber])
        let answer = Self.answer(ask)
        let (authorizer, asks) = authorizer(choice: Self.studio) { answer }
        let release = try await authorizer.authorize(AuthorizationRequest(endpoint: Self.endpoint, fields: fields, commitment: .shirt))
        #expect(asks.made.withLock { $0.map(\.1) } == [[.ccNumber, .email]])
        #expect(asks.made.withLock { $0.map(\.0) } == [Self.studio])
        #expect(release.authorization.profile == Self.studio.profile)
        #expect(release.authorization.fromDefault == [.ccNumber, .email])
        #expect(authorizer.asked.map(\.profile) == [Self.studio.profile])
        #expect(authorizer.asked.map(\.fromDefault) == [[.ccNumber, .email]])
    }

    /// The address is never put together from two profiles: Studio holds an address, so
    /// Home's second line can't fill it, and nothing is asked.
    @Test func itRefusesBeforeAskingForAnAddressFromTwoProfiles() async throws {
        let (authorizer, asks) = authorizer(choice: Self.studio) { Self.answer([.name]) }
        await #expect(throws: AuthorizationError.unanswerable([.addressLine2])) {
            try await authorizer.authorize(AuthorizationRequest(endpoint: Self.endpoint, fields: [.streetAddress, .addressLine2], commitment: .shirt))
        }
        #expect(asks.count.withLock { $0 } == 0)
    }

    /// The wrong-profile control: a phone that released from Home when Studio was asked, or
    /// with another split, is refused, though its signature is good over what it says.
    @Test(arguments: [
        (SyntheticProfile.id, [AutofillField.ccNumber, .email]),
        (UUID(uuidString: "5EED0000-0000-4000-8000-000000000002")!, [AutofillField.email]),
        (UUID(uuidString: "5EED0000-0000-4000-8000-000000000002")!, []),
    ])
    func aReleaseFromAnotherProfileOrSplitIsRefused(profile: UUID, fromDefault: [AutofillField]) async throws {
        let fields: [AutofillField] = [.ccNumber, .email, .name]
        let ask = Self.ask(fields, profile: Self.studio.profile, label: "Studio", fromDefault: [.ccNumber, .email])
        let (authorizer, _) = authorizer(choice: Self.studio) { Self.answer(ask, profile: profile, fromDefault: fromDefault) }
        await #expect(throws: AuthorizationError.unverified("it was released from another profile than the ones asked")) {
            try await authorizer.authorize(AuthorizationRequest(endpoint: Self.endpoint, fields: fields, commitment: .shirt))
        }
    }

    /// The positive control for the case above: the same release from the profile asked passes.
    @Test func theSameReleaseFromTheProfileAskedPasses() async throws {
        let fields: [AutofillField] = [.ccNumber, .email, .name]
        let ask = Self.ask(fields, profile: Self.studio.profile, label: "Studio", fromDefault: [.ccNumber, .email])
        let (authorizer, _) = authorizer(choice: Self.studio) { Self.answer(ask, profile: Self.studio.profile, fromDefault: [.ccNumber, .email]) }
        _ = try await authorizer.authorize(AuthorizationRequest(endpoint: Self.endpoint, fields: fields, commitment: .shirt))
    }

    // MARK: - Whose details the person picked (milestone 9)

    nonisolated static let home = ReleaseChoice(profile: SyntheticProfile.id, label: "Home", held: [.name, .email, .ccNumber])
    nonisolated static let whoseFields: [AutofillField] = [.ccNumber, .email, .name]

    /// An authorizer that suggests `suggested`, and the ask as it goes to the phone, with a row for each.
    func whose(suggesting suggested: UUID?, _ result: @escaping @Sendable (LinkWire.AuthorizationAsk) -> LinkDesk.Answer)
        throws -> (authorizer: PhoneAuthorizer, asks: Asks, request: AuthorizationRequest) {
        let choices = try #require(ReleaseChoices(all: [Self.home, Self.studio], suggested: suggested, standard: Self.home.profile))
        let rows = choices.rows(requiring: Self.whoseFields)
        let request = AuthorizationRequest(endpoint: Self.endpoint, fields: Self.whoseFields, commitment: .shirt, whose: rows)
        let ask = Self.ask(Self.whoseFields, profile: suggested, label: choices.suggested?.label, fromDefault: suggested == Self.studio.profile ? [.ccNumber, .email] : [],
                           whose: rows)
        let (authorizer, asks) = authorizer(choices: choices) { result(ask) }
        return (authorizer, asks, request)
    }

    /// The person changed the suggestion, or picked where there was none: the release is theirs, with
    /// the fields and split the Mac worked out for that profile, and its record says so.
    @Test(arguments: [SyntheticProfile.id, nil] as [UUID?])
    func aProfileThePersonPickedIsReleasedWithItsOwnSplit(suggested: UUID?) async throws {
        let (authorizer, asks, request) = try whose(suggesting: suggested) { Self.answer($0, profile: Self.studio.profile) }
        let release = try await authorizer.authorize(request)
        #expect(release.authorization.profile == Self.studio.profile && release.authorization.fromDefault == [.ccNumber, .email])
        #expect(release.authorization.pick == Authorization.Pick(suggested: suggested) && release.authorization.fields == Self.whoseFields)
        // The ask says whom it suggests, or nobody: never who was likeliest.
        #expect(asks.made.withLock { $0.map(\.0?.profile) } == [suggested] && asks.made.withLock { $0.map(\.1) } == [[]])
        #expect(asks.whose.withLock { $0.first?.map(\.profile) } == [Self.home.profile, Self.studio.profile])
        #expect(authorizer.asked.map(\.profile) == [suggested] && authorizer.asked.first?.whose?.count == 2)
    }

    /// Left as suggested, it's what it was before the choice, and says nothing of a pick.
    @Test func aSuggestionLeftAsItIsSignsNoPick() async throws {
        let (authorizer, _, request) = try whose(suggesting: Self.studio.profile) { Self.answer($0) }
        let release = try await authorizer.authorize(request)
        #expect(release.authorization.profile == Self.studio.profile && release.authorization.pick == nil)
    }

    /// Planted: a phone, or a message changed on the way, that names a profile the ask didn't
    /// offer, or the person's pick unsigned, or the pick's profile with another's split or fields.
    @Test(arguments: [SyntheticProfile.id, nil] as [UUID?])
    func aPickNobodySignedOrTheAskNeverOfferedIsRefused(suggested: UUID?) async throws {
        let strange = UUID()
        let planted: [(String, @Sendable (LinkWire.AuthorizationAsk) -> LinkDesk.Answer)] = [
            ("its signature isn't the paired release key's over this ask", { Self.answer($0, profile: Self.studio.profile, unpicked: true) }),
            ("it was released from another profile than the ones asked", { Self.answer($0, profile: strange) }),
            ("it was released from another profile than the ones asked", { Self.answer($0, profile: Self.studio.profile, fromDefault: []) }),
            ("its fields aren't exactly the ones asked for", { Self.answer($0, released: [.name], profile: Self.studio.profile) }),
            ("its signature isn't the paired release key's over this ask", { Self.answer($0, profile: Self.studio.profile, signedProfile: Self.home.profile) }),
        ]
        for (why, answer) in planted {
            let (authorizer, _, request) = try whose(suggesting: suggested, answer)
            await #expect(throws: AuthorizationError.unverified(why)) { try await authorizer.authorize(request) }
        }
        // An ask changed on the way to offer someone else isn't this request.
        let (authorizer, _, request) = try whose(suggesting: suggested) { ask in
            var changed = ask
            changed.whose?.append(ReleaseRow(profile: strange, fields: Self.whoseFields, fromDefault: []))
            return Self.answer(changed, profile: strange)
        }
        await #expect(throws: AuthorizationError.unverified("the ask it answers isn't this request")) { try await authorizer.authorize(request) }
    }

    /// A profile that lacks what the form requires is offered so the sheet can say so, and nothing
    /// is released from it; a row for a profile the vault never granted is never asked.
    @Test func aProfileThatLacksWhatsRequiredReleasesNothing() async throws {
        let bare = ReleaseChoice(profile: Self.studio.profile, label: "Studio", held: [.name])
        let choices = try #require(ReleaseChoices(all: [Self.home, bare], suggested: nil, standard: Self.home.profile))
        let rows = choices.rows(requiring: Self.whoseFields)
        #expect(rows[1].lacking == [.ccNumber, .email])
        let request = AuthorizationRequest(endpoint: Self.endpoint, fields: Self.whoseFields, commitment: .shirt, whose: rows)
        let ask = Self.ask(Self.whoseFields, profile: nil, label: nil, whose: rows)
        let (authorizer, _) = authorizer(choices: choices) { Self.answer(ask, profile: bare.profile) }
        await #expect(throws: AuthorizationError.unverified("it was released from another profile than the ones asked")) { try await authorizer.authorize(request) }
        let planted = AuthorizationRequest(endpoint: Self.endpoint, fields: Self.whoseFields, commitment: .shirt,
                                           whose: [rows[0], ReleaseRow(profile: UUID(), fields: Self.whoseFields, fromDefault: [])])
        let (never, asks) = self.authorizer(choices: choices) { Self.answer(ask) }
        await #expect(throws: AuthorizationError.self) { try await never.authorize(planted) }
        #expect(asks.count.withLock { $0 } == 0)
    }

    /// The signature covers the profile: a release that names the profile asked, signed over
    /// another, fails.
    @Test func aReleaseSignedOverAnotherProfileIsRefused() async throws {
        let ask = Self.ask([.name])
        let (authorizer, _) = authorizer { Self.answer(ask, signedProfile: Self.studio.profile) }
        await #expect(throws: AuthorizationError.unverified("its signature isn't the paired release key's over this ask")) {
            try await authorizer.authorize(Self.request)
        }
    }

    @Test func anAskForAnotherProfileIsRefused() async throws {
        let (authorizer, _) = authorizer { Self.answer(Self.ask([.name], profile: Self.studio.profile, label: "Studio")) }
        await #expect(throws: AuthorizationError.unverified("the ask it answers isn't this request")) { try await authorizer.authorize(Self.request) }
    }

    /// The commitment is the person's to see before Face ID: with none the phone could show
    /// whole, the Mac doesn't ask. Since milestone 9 that's read from its facts
    /// (`Commitment.isShowable`): a fact the person couldn't see would be
    /// signed unseen.
    @Test(arguments: [
        nil,
        Commitment(facts: []),
        Commitment.order([SampleLine(" \n", "M")]),
        Commitment(facts: [Fact("Lot", .text("Walnut writing desk"), origin: .site), Fact("Seller", .party(""), origin: .site)]),
    ])
    func itNeverAsksWithoutACommitmentThePhoneCanShow(commitment: Commitment?) async throws {
        let (authorizer, asks) = authorizer { Self.answer([.name]) }
        await #expect(throws: AuthorizationError.noCommitment) {
            try await authorizer.authorize(AuthorizationRequest(endpoint: Self.endpoint, fields: [.name], commitment: commitment))
        }
        #expect(asks.count.withLock { $0 } == 0)
        #expect(authorizer.asked.isEmpty)
    }

    /// The same for what else the sheet shows (milestone 9, stepping in): a line it couldn't show whole isn't asked over.
    @Test func itNeverAsksWithLinesThePhoneCantShow() async throws {
        let (authorizer, asks) = authorizer { Self.answer([.name]) }
        for bad in [SheetLines(entered: [.init("How many people", "", .said)]), SheetLines(agreements: (0...SheetLines.mostAgreements).map { .init("I agree to \($0)") })] {
            await #expect(throws: AuthorizationError.noCommitment) {
                try await authorizer.authorize(AuthorizationRequest(endpoint: Self.endpoint, fields: [.name], commitment: .shirt, beside: bad))
            }
        }
        #expect(asks.count.withLock { $0 } == 0 && authorizer.asked.isEmpty)
    }

    /// The positive control for the case above: the same request with the shirt's order asks,
    /// with that order.
    @Test func itAsksWithTheRequestsOrder() async throws {
        let (authorizer, asks) = authorizer { Self.answer([.name]) }
        _ = try await authorizer.authorize(AuthorizationRequest(endpoint: Self.endpoint, fields: [.name], commitment: .shirt))
        #expect(asks.orders.withLock { $0 } == [.shirt])
    }

    /// An ask that named another order (here only its size differs), answered and signed over
    /// what it named, isn't this request.
    @Test func anAskForAnotherOrderIsRefused() async throws {
        let (authorizer, _) = authorizer { Self.answer(Self.ask([.name], commitment: .shirtInL)) }
        await #expect(throws: AuthorizationError.unverified("the ask it answers isn't this request")) { try await authorizer.authorize(Self.request) }
    }

    /// The signature covers the commitment: a phone that signed over another order than the ask's
    /// (it showed another) is refused.
    @Test func aReleaseSignedOverAnotherOrderIsRefused() async throws {
        let (authorizer, _) = authorizer { Self.answer(Self.ask([.name]), signedOrder: .shirtInL) }
        await #expect(throws: AuthorizationError.unverified("its signature isn't the paired release key's over this ask")) {
            try await authorizer.authorize(Self.request)
        }
    }

    /// An older phone build ignores the ask's order, shows a sheet without it and signs `/2`:
    /// its release is refused, so nothing is used for an order the phone didn't show.
    @Test func anOlderPhonesReleaseIsRefused() async throws {
        let (authorizer, _) = authorizer { Self.answer(Self.ask([.name]), older: true) }
        await #expect(throws: AuthorizationError.unverified("its signature isn't the paired release key's over this ask")) {
            try await authorizer.authorize(Self.request)
        }
    }

    @Test func clearingTellsTheDeskOnceHowLongTheValuesWereHeld() async throws {
        let request = UUID()
        let (authorizer, asks) = authorizer { Self.answer([.name], request: request) }
        let release = try await authorizer.authorize(Self.request)
        try await Task.sleep(for: .milliseconds(30))
        release.clear()
        release.clear()
        let deadline = ContinuousClock.now + .seconds(5)
        while asks.cleared.withLock({ $0.isEmpty }), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try await Task.sleep(for: .milliseconds(50))
        let cleared = asks.cleared.withLock { $0 }
        #expect(cleared.count == 1)
        #expect(cleared.first?.0 == request)
        #expect((cleared.first?.1 ?? .zero) >= .milliseconds(30))
        #expect(release.isCleared && release.value(for: .name) == nil)
    }

    @Test func itsErrorsSayWhatHappened() {
        #expect(AuthorizationError.declined("not now").description == "declined on the iPhone (not now)")
        #expect(AuthorizationError.expired.description == "no answer from the iPhone before the ask expired")
        #expect(AuthorizationError.withdrawn.description == "the ask was withdrawn")
        #expect(AuthorizationError.unverified("why").description == "the release failed its check (why)")
        #expect(AuthorizationError.unanswerable([.name, .ccExp]).description == "unanswerable([\"name\", \"cc-exp\"])")
        #expect(AuthorizationError.profileRefused.description == "this authorizer can't release from the profile chosen")
        #expect(AuthorizationError.unchosen.description == "no delivery profile was chosen before the ask")
        #expect(AuthorizationError.noCommitment.description == "the endpoint named no commitment to show on the iPhone, so it wasn't asked")
    }
}
