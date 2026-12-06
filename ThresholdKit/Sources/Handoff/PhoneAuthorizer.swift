import Fields
import Foundation
import Link

/// The person's iPhone behind the `Authorizer` seam (milestone 3). It answers the fields the
/// phone's vault answers, by its latest `Hello`, and `authorize` asks the phone over the link
/// (`LinkDesk`), then waits for a release, a decline, or the ask's expiry (5 minutes). A
/// decline, an expiry or a withdrawal throws, so the handoff ends refused, with nothing
/// released.
///
/// A release is used only once it passes the Mac's check (work item 6): its signature is the
/// paired release key's, over the ask's own request id, nonce, endpoint and fields and the
/// release's approval time (`ReleaseProof`); and its fields are exactly the ask's. The key
/// needs a fresh Face ID for every use, so a release that passes was approved with Face ID,
/// and its record says `.faceID`, with the proof. One that fails throws `.unverified`.
@MainActor
public final class PhoneAuthorizer: Authorizer {
    public let releaseKey: Data?
    public private(set) var asked: [Authorization.Asked] = []
    private let fields: @Sendable () -> [AutofillField]
    private let ask: @Sendable (String, [AutofillField]) async throws -> LinkDesk.Answer
    private let cleared: @Sendable (UUID, Duration) async -> Void

    /// For the task `run` is running, with the paired phone's release key (X9.63).
    public convenience init(run: LinkDesk.Run, releaseKey: Data) {
        self.init(releaseKey: releaseKey,
                  fields: { run.answerable },
                  ask: { try await run.ask(endpoint: $0, fields: $1) },
                  cleared: { await run.cleared($0, held: $1) })
    }

    init(releaseKey: Data,
         fields: @escaping @Sendable () -> [AutofillField],
         ask: @escaping @Sendable (String, [AutofillField]) async throws -> LinkDesk.Answer,
         cleared: @escaping @Sendable (UUID, Duration) async -> Void) {
        self.releaseKey = releaseKey
        self.fields = fields
        self.ask = ask
        self.cleared = cleared
    }

    public var answerable: Set<AutofillField> {
        Set(fields())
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
        let sent = answer.ask
        asked.append(Authorization.Asked(request: sent.request, nonce: sent.nonce, endpoint: sent.endpoint, fields: sent.fields))
        let values = try check(answer, against: request)
        let authorization = Authorization(endpoint: sent.endpoint, fields: sent.fields, approvedAt: answer.approvedAt, method: .faceID,
                                          proof: Authorization.Proof(request: sent.request, nonce: sent.nonce, signature: answer.signature))
        let cleared = cleared
        return Release(authorization: authorization, values: values) { held in
            Task { await cleared(sent.request, held) }
        }
    }

    /// The release's values, if it passes: the ask is the request, the fields are exactly the
    /// ask's, each once, and the signature is the release key's over the ask and the time.
    private func check(_ answer: LinkDesk.Answer, against request: AuthorizationRequest) throws -> [AutofillField: ProfileValue] {
        let sent = answer.ask
        guard sent.endpoint == request.endpoint, sent.fields == request.fields else {
            throw AuthorizationError.unverified("the ask it answers isn't this request")
        }
        var values: [AutofillField: ProfileValue] = [:]
        for released in answer.values {
            guard values.updateValue(released.value, forKey: released.field) == nil else {
                throw AuthorizationError.unverified("it holds a field twice")
            }
        }
        guard Set(values.keys) == Set(sent.fields) else {
            throw AuthorizationError.unverified("its fields aren't exactly the ones asked for")
        }
        guard let releaseKey, ReleaseProof.verify(signature: answer.signature, releaseKey: releaseKey, request: sent.request, nonce: sent.nonce,
                                                  endpoint: sent.endpoint, fields: sent.fields, approvedAt: answer.approvedAt)
        else {
            throw AuthorizationError.unverified("its signature isn't the paired release key's over this ask")
        }
        return values
    }
}
