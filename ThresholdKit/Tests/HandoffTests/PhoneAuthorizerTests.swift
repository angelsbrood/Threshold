import Fields
import Foundation
@testable import Handoff
import Link
import Synchronization
import Testing

/// `PhoneAuthorizer`'s link half, with the ask stubbed. `FillerTests` runs it through the
/// filler against a fake phone.
@MainActor
struct PhoneAuthorizerTests {
    nonisolated static let request = AuthorizationRequest(endpoint: "http://shop.threshold.test", fields: [.name])

    nonisolated static func answer(_ fields: [AutofillField], request: UUID = UUID()) -> LinkDesk.Answer {
        LinkDesk.Answer(
            ask: LinkWire.AuthorizationAsk(request: request, task: UUID(), endpoint: "http://shop.threshold.test", fields: fields, nonce: Data(), expires: .distantFuture),
            approvedAt: Date(timeIntervalSince1970: 1_800_000_000), signature: Data([1]),
            values: fields.compactMap { field in SyntheticProfile.values[field].map { .init(field: field, value: $0) } })
    }

    final class Asks: Sendable {
        let count = Mutex(0)
        let cleared = Mutex<[(UUID, Duration)]>([])
    }

    func authorizer(answerable: Set<AutofillField> = [.name, .email], _ result: @escaping @Sendable () throws -> LinkDesk.Answer) -> (PhoneAuthorizer, Asks) {
        let asks = Asks()
        let authorizer = PhoneAuthorizer(answerable: answerable, ask: { _, _ in
            asks.count.withLock { $0 += 1 }
            return try result()
        }, cleared: { request, held in asks.cleared.withLock { $0.append((request, held)) } })
        return (authorizer, asks)
    }

    @Test func itRefusesBeforeAskingForWhatThePhoneCantAnswer() async throws {
        let (authorizer, asks) = authorizer(answerable: [.name]) { Self.answer([.name]) }
        await #expect(throws: AuthorizationError.unanswerable([.email])) {
            try await authorizer.authorize(AuthorizationRequest(endpoint: "http://shop.threshold.test", fields: [.name, .email]))
        }
        await #expect(throws: AuthorizationError.emptyRequest) {
            try await authorizer.authorize(AuthorizationRequest(endpoint: "http://shop.threshold.test", fields: []))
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

    @Test func aReleaseHoldsOnlyTheFieldsAskedFor() async throws {
        let (authorizer, _) = authorizer { Self.answer([.name, .email]) }
        let release = try await authorizer.authorize(Self.request)
        #expect(release.value(for: .name) == SyntheticProfile.values[.name])
        #expect(release.value(for: .email) == nil)
        #expect(release.authorization == Authorization(endpoint: "http://shop.threshold.test", fields: [.name],
                                                       approvedAt: Date(timeIntervalSince1970: 1_800_000_000), method: .stub))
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
        #expect(AuthorizationError.unanswerable([.name, .ccExp]).description == "unanswerable([\"name\", \"cc-exp\"])")
    }
}
