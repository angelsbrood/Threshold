import CryptoKit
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
    nonisolated static let request = AuthorizationRequest(endpoint: endpoint, fields: [.name])
    nonisolated static let key = P256.Signing.PrivateKey()
    nonisolated static let approvedAt = Date(timeIntervalSince1970: 1_800_000_000.123)

    nonisolated static func ask(_ fields: [AutofillField], request: UUID = UUID(), endpoint: String = endpoint) -> LinkWire.AuthorizationAsk {
        LinkWire.AuthorizationAsk(request: request, task: UUID(), endpoint: endpoint, fields: fields.sorted(),
                                  nonce: Data((0..<32).map { _ in UInt8.random(in: 0...255) }), expires: .distantFuture)
    }

    /// The phone's answer to `ask`: `released`'s values (the ask's fields by default), signed
    /// by `key` over the ask and `signedAt` (the approval time by default).
    nonisolated static func answer(_ ask: LinkWire.AuthorizationAsk, released: [AutofillField]? = nil, key: P256.Signing.PrivateKey = key,
                                   signedAt: Date = approvedAt) -> LinkDesk.Answer {
        let message = ReleaseProof.message(request: ask.request, nonce: ask.nonce, endpoint: ask.endpoint, fields: ask.fields, approvedAt: signedAt)
        return LinkDesk.Answer(ask: ask, approvedAt: approvedAt, signature: (try? key.signature(for: message).derRepresentation) ?? Data(),
                               values: (released ?? ask.fields).compactMap { field in SyntheticProfile.values[field].map { .init(field: field, value: $0) } })
    }

    nonisolated static func answer(_ fields: [AutofillField], request: UUID = UUID()) -> LinkDesk.Answer {
        answer(ask(fields, request: request))
    }

    final class Asks: Sendable {
        let count = Mutex(0)
        let cleared = Mutex<[(UUID, Duration)]>([])
    }

    func authorizer(answerable: [AutofillField] = [.name, .email], releaseKey: Data = key.publicKey.x963Representation,
                    _ result: @escaping @Sendable () throws -> LinkDesk.Answer) -> (PhoneAuthorizer, Asks) {
        let asks = Asks()
        let authorizer = PhoneAuthorizer(releaseKey: releaseKey, fields: { answerable }, ask: { _, _ in
            asks.count.withLock { $0 += 1 }
            return try result()
        }, cleared: { request, held in asks.cleared.withLock { $0.append((request, held)) } })
        return (authorizer, asks)
    }

    @Test func itRefusesBeforeAskingForWhatThePhoneCantAnswer() async throws {
        let (authorizer, asks) = authorizer(answerable: [.name]) { Self.answer([.name]) }
        await #expect(throws: AuthorizationError.unanswerable([.email])) {
            try await authorizer.authorize(AuthorizationRequest(endpoint: Self.endpoint, fields: [.name, .email]))
        }
        await #expect(throws: AuthorizationError.emptyRequest) {
            try await authorizer.authorize(AuthorizationRequest(endpoint: Self.endpoint, fields: []))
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
            endpoint: Self.endpoint, fields: [.name], approvedAt: Self.approvedAt, method: .faceID,
            proof: Authorization.Proof(request: ask.request, nonce: ask.nonce, signature: answer.signature)))
        #expect(authorizer.asked == [Authorization.Asked(request: ask.request, nonce: ask.nonce, endpoint: Self.endpoint, fields: [.name])])
        #expect(authorizer.releaseKey == Self.key.publicKey.x963Representation)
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
            return LinkDesk.Answer(ask: answer.ask, approvedAt: answer.approvedAt, signature: Data(), values: answer.values)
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

    @Test func itAnswersTheFieldsOfThePhonesLatestHello() async throws {
        let fields = Mutex<[AutofillField]>([.name])
        let authorizer = PhoneAuthorizer(releaseKey: Self.key.publicKey.x963Representation, fields: { fields.withLock { $0 } },
                                         ask: { _, _ in Self.answer([.name]) }, cleared: { _, _ in })
        #expect(authorizer.answerable == [.name])
        fields.withLock { $0 = [.name, .email] }
        #expect(authorizer.answerable == [.name, .email])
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
    }
}
