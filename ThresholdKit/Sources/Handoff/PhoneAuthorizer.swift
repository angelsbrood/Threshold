import Fields
import Foundation
import Link

/// The person's iPhone behind the `Authorizer` seam (milestone 3). It answers the fields the
/// phone named in its `Hello`, and `authorize` asks the phone over the link (`LinkDesk`),
/// then waits for a release, a decline, or the ask's expiry (5 minutes). A decline, an
/// expiry or a withdrawal throws, so the handoff ends refused, with nothing released.
///
/// Item 5 builds the link half. Item 6 adds the rest: the signature checked against the
/// paired release key, the released fields checked against the ask's, and `.faceID` on the
/// record. Until then its records say `.stub`, so they never count as Face ID's.
@MainActor
public final class PhoneAuthorizer: Authorizer {
    public let answerable: Set<AutofillField>
    private let ask: @Sendable (String, [AutofillField]) async throws -> LinkDesk.Answer
    private let cleared: @Sendable (UUID, Duration) async -> Void

    /// For the task `run` is running.
    public convenience init(run: LinkDesk.Run) {
        self.init(answerable: Set(run.answerable),
                  ask: { try await run.ask(endpoint: $0, fields: $1) },
                  cleared: { await run.cleared($0, held: $1) })
    }

    init(answerable: Set<AutofillField>,
         ask: @escaping @Sendable (String, [AutofillField]) async throws -> LinkDesk.Answer,
         cleared: @escaping @Sendable (UUID, Duration) async -> Void) {
        self.answerable = answerable
        self.ask = ask
        self.cleared = cleared
    }

    public func authorize(_ request: AuthorizationRequest) async throws -> Release {
        guard !request.fields.isEmpty else { throw AuthorizationError.emptyRequest }
        let missing = request.fields.filter { !answerable.contains($0) }
        guard missing.isEmpty else { throw AuthorizationError.unanswerable(missing) }
        let answer: LinkDesk.Answer
        do {
            answer = try await ask(request.endpoint, request.fields)
        } catch let error as LinkDesk.AskError {
            switch error {
            case .declined(let reason): throw AuthorizationError.declined(reason)
            case .expired: throw AuthorizationError.expired
            case .withdrawn: throw AuthorizationError.withdrawn
            }
        }
        let authorization = Authorization(endpoint: request.endpoint, fields: request.fields, approvedAt: answer.approvedAt, method: .stub)
        var values: [AutofillField: ProfileValue] = [:]
        for released in answer.values where request.fields.contains(released.field) {
            values[released.field] = released.value
        }
        let request = answer.ask.request
        let cleared = cleared
        return Release(authorization: authorization, values: values) { held in
            Task { await cleared(request, held) }
        }
    }
}
