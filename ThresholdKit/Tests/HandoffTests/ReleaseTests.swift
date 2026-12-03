import Foundation
@testable import Handoff
import Testing

/// Keeps a release past its handoff, as a careless caller might.
@MainActor
private final class Holder {
    var release: Release?
}

@MainActor
struct ReleaseTests {
    private let endpoint = "http://shop.threshold.test"

    @Test func aRequestListsEachFieldOnceAndNeverAValue() {
        let request = AuthorizationRequest(endpoint: endpoint, fields: [.tel, .name, .tel, .email])
        #expect(request.fields == [.email, .name, .tel])
        #expect(Mirror(reflecting: request).children.map(\.label) == ["endpoint", "fields"])
    }

    @Test func theStubReleasesExactlyTheRequestedFields() async throws {
        let stub = StubAuthorizer()
        let release = try await stub.authorize(AuthorizationRequest(endpoint: endpoint, fields: [.name, .ccNumber]))
        #expect(release.value(for: .name) == .text("Ottoline Quaxby"))
        #expect(release.value(for: .ccNumber) == .text("4242424242424242"))
        for unasked: AutofillField in [.email, .organization, .bday, .ccCSC] {
            #expect(release.value(for: unasked) == nil)
        }
        #expect(release.authorization.fields == [.ccNumber, .name])
    }

    @Test func everyApprovalIsRecordedAsAStub() async throws {
        let when = Date(timeIntervalSince1970: 2_000_000_000)
        let stub = StubAuthorizer(now: { when })
        _ = try await stub.authorize(AuthorizationRequest(endpoint: endpoint, fields: standardFields))
        _ = try await stub.authorize(AuthorizationRequest(endpoint: endpoint, fields: [.email]))
        #expect(stub.approvals == [
            Authorization(endpoint: endpoint, fields: standardFields, approvedAt: when, method: .stub),
            Authorization(endpoint: endpoint, fields: [.email], approvedAt: when, method: .stub),
        ])
    }

    @Test func theStubRefusesWhatTheProfileCantAnswer() async {
        let stub = StubAuthorizer()
        await #expect(throws: AuthorizationError.unanswerable([.addressLine2, .username])) {
            _ = try await stub.authorize(AuthorizationRequest(endpoint: endpoint, fields: [.name, .username, .addressLine2]))
        }
        await #expect(throws: AuthorizationError.emptyRequest) {
            _ = try await stub.authorize(AuthorizationRequest(endpoint: endpoint, fields: []))
        }
        #expect(stub.approvals.isEmpty)
        #expect(stub.answerable == SyntheticProfile.fields)
    }

    @Test func nothingKeepsAReleaseAfterItsHandoff() async throws {
        let stub = StubAuthorizer()
        weak var held: Release?
        let seen = try await stub.withRelease(AuthorizationRequest(endpoint: endpoint, fields: [.name])) { release in
            held = release
            return release.value(for: .name)
        }
        #expect(seen == .text("Ottoline Quaxby"))
        // The authorizer is still alive, and holds no reference to the release.
        withExtendedLifetime(stub) {
            #expect(held == nil)
        }
    }

    @Test func aReleaseKeptPastASuccessfulHandoffIsCleared() async throws {
        let kept = Holder()
        try await StubAuthorizer().withRelease(AuthorizationRequest(endpoint: endpoint, fields: [.name])) { release in
            kept.release = release
        }
        #expect(kept.release?.isCleared == true)
        #expect(kept.release?.value(for: .name) == nil)
    }

    @Test func aReleaseIsClearedWhenTheHandoffFails() async throws {
        struct Broke: Error {}
        let kept = Holder()
        await #expect(throws: Broke.self) {
            try await StubAuthorizer().withRelease(AuthorizationRequest(endpoint: endpoint, fields: [.name])) { release in
                kept.release = release
                throw Broke()
            }
        }
        // Even a release the body held on to is emptied.
        #expect(kept.release?.isCleared == true)
        #expect(kept.release?.value(for: .name) == nil)
    }

    @Test func aReleaseIsClearedWhenTheHandoffIsCancelled() async throws {
        let request = AuthorizationRequest(endpoint: endpoint, fields: [.ccNumber])
        let kept = Holder()
        let started = AsyncStream<Void>.makeStream()
        let handoff = Task { @MainActor in
            try await StubAuthorizer().withRelease(request) { release in
                kept.release = release
                started.continuation.yield()
                try await Task.sleep(for: .seconds(60))
            }
        }
        var iterator = started.stream.makeAsyncIterator()
        _ = await iterator.next()
        #expect(kept.release?.isCleared == false)
        handoff.cancel()
        await #expect(throws: CancellationError.self) { try await handoff.value }
        #expect(kept.release?.isCleared == true)
        #expect(kept.release?.value(for: .ccNumber) == nil)
    }

    @Test func theProfilesCanaries() {
        let canaries = SyntheticProfile.canaries
        #expect(canaries.allSatisfy { $0.count >= 8 })
        for value in ["Ottoline Quaxby", "ottoline.quaxby@example.test", "+1 202 555 0147", "77 Lanternwick Quay", "4242424242424242", "Brindlewharf Optics", "1937-08-19"] {
            #expect(canaries.contains(value), "\(value)")
        }
        for short in ["737", "94110", "CA", "+1", "Visa", "Quaxby"] {
            #expect(!canaries.contains(short), "\(short)")
        }
        #expect(SyntheticProfile.ocrCanaries.contains("ottoline.quaxby@"))
        #expect(SyntheticProfile.ocrCanaries.contains("77 Lanternwick Q"))
        #expect(SyntheticProfile.ocrCanaries.allSatisfy { ocr in ocr.count <= 16 && canaries.contains { $0.hasPrefix(ocr) } })
    }

    @Test func theProfileAnswersTheStandardCheckoutAndMore() {
        #expect(Set(standardFields).isSubset(of: SyntheticProfile.fields))
        #expect(SyntheticProfile.fields.contains(.organization))
        #expect(SyntheticProfile.fields.contains(.bday))
    }
}
