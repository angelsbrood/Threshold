import Fields
import Foundation
import Link

/// The person's iPhone behind the `Authorizer` seam (milestone 3). It answers the fields of
/// the delivery profile chosen for the run (milestone 5, item 2: the profile, with the
/// default filling what it lacks), and `authorize` asks the phone over the link (`LinkDesk`),
/// then waits for a release, a decline, or the ask's expiry (5 minutes). A decline, an expiry
/// or a withdrawal throws, so the handoff ends refused, with nothing released. With no
/// profile chosen, or no commitment the phone could show (2026-12-08), it never asks.
///
/// A release is used only once it passes the Mac's check (work item 6): it comes from the
/// profile and split the ask named; its signature is the paired release key's, over the ask's
/// own request id, profile, nonce, endpoint, fields, split and commitment and the release's
/// approval time (`ReleaseProof`); and its fields are exactly the ask's. The key needs a fresh Face ID for
/// every use, so a release that passes was approved with Face ID, and its record says
/// `.faceID`, with the proof. One that fails throws `.unverified`.
@MainActor
public final class PhoneAuthorizer: Authorizer {
    /// Endpoint, fields, choice, the default's fields, the commitment, what the person decided that
    /// the site's page has no place for (the person's review, 2026-12-18), and the places of the
    /// chosen facts nobody decided (milestone 9, C3), then of those a note of the person's did (B2).
    public typealias Ask = @Sendable (String, [AutofillField], ReleaseChoice, [AutofillField], Commitment, [DecidedFact], [Int], [Int]) async throws -> LinkDesk.Answer

    public let releaseKey: Data?
    public private(set) var asked: [Authorization.Asked] = []
    public private(set) var choice: ReleaseChoice?
    private let ask: Ask
    private let cleared: @Sendable (UUID, Duration) async -> Void

    /// For the task `run` is running, with the paired phone's release key (X9.63).
    public convenience init(run: LinkDesk.Run, releaseKey: Data) {
        self.init(releaseKey: releaseKey,
                  ask: { try await run.ask(endpoint: $0, fields: $1, choice: $2, fromDefault: $3, commitment: $4, notHeld: $5, undecided: $6, noted: $7) },
                  cleared: { await run.cleared($0, held: $1) })
    }

    init(releaseKey: Data, ask: @escaping Ask, cleared: @escaping @Sendable (UUID, Duration) async -> Void) {
        self.releaseKey = releaseKey
        self.ask = ask
        self.cleared = cleared
    }

    /// The phone checks the profile when it's asked, against its own vault.
    public func choose(_ choice: ReleaseChoice) throws {
        self.choice = choice
    }

    public var answerable: Set<AutofillField> {
        choice?.answerable ?? []
    }

    public func authorize(_ request: AuthorizationRequest) async throws -> Release {
        guard let choice else { throw AuthorizationError.unchosen }
        return try await authorize(request, from: choice)
    }

    /// A sign-in (milestone 8, C3): released like any release, with Face ID and the release
    /// key's signature over the ask, from the sign-in entry `entry` and only the sign-in's fields
    /// it holds; the run's own profile choice is untouched.
    public func authorizeSignIn(_ request: AuthorizationRequest, entry: UUID, site: String, holds: Set<AutofillField>) async throws -> Release {
        guard request.commitment != nil, AutofillField.isSignIn(request.fields) else { throw AuthorizationError.noCommitment }
        return try await authorize(request, from: ReleaseChoice(profile: entry, label: site, held: holds.intersection(AutofillField.signIn)))
    }

    private func authorize(_ request: AuthorizationRequest, from choice: ReleaseChoice) async throws -> Release {
        guard !request.fields.isEmpty || request.asksOnlyForApproval else { throw AuthorizationError.emptyRequest }
        guard let commitment = request.commitment, commitment.isShowable, commitment.canMark(request.undecided, noted: request.noted) else { throw AuthorizationError.noCommitment }
        guard let fromDefault = choice.split(request.fields) else {
            throw AuthorizationError.unanswerable(request.fields.filter { !choice.answerable.contains($0) })
        }
        let answer: LinkDesk.Answer
        do {
            answer = try await ask(request.endpoint, request.fields, choice, fromDefault, commitment, request.notHeld, request.undecided, request.noted)
        } catch let error as LinkDesk.AskError {
            switch error {
            case .declined(let reason): throw AuthorizationError.declined(reason)
            case .expired: throw AuthorizationError.expired
            case .withdrawn: throw AuthorizationError.withdrawn
            }
        }
        let sent = answer.ask
        asked.append(Authorization.Asked(request: sent.request, nonce: sent.nonce, endpoint: sent.endpoint, fields: sent.fields,
                                         profile: sent.profile, fromDefault: sent.fromDefault, commitment: sent.commitment, content: sent.content,
                                         notHeld: sent.notHeld, undecided: sent.undecided, noted: sent.noted))
        let (values, content) = try check(answer, against: request, choice: choice, fromDefault: fromDefault, commitment: commitment)
        let authorization = Authorization(endpoint: sent.endpoint, fields: sent.fields, profile: sent.profile, fromDefault: sent.fromDefault,
                                          commitment: sent.commitment, approvedAt: answer.approvedAt, method: .faceID,
                                          proof: Authorization.Proof(request: sent.request, nonce: sent.nonce, signature: answer.signature),
                                          content: sent.content, notHeld: sent.notHeld, undecided: sent.undecided, noted: sent.noted)
        let cleared = cleared
        return Release(authorization: authorization, values: values, content: content) { held in
            Task { await cleared(sent.request, held) }
        }
    }

    /// The release's values, if it passes: the ask is the request, from the chosen profile
    /// and split, for its commitment; the release comes from that profile and split; the fields
    /// are exactly the ask's, each once; and the signature is the release key's over the ask
    /// (its commitment among it) and the time.
    private func check(_ answer: LinkDesk.Answer, against request: AuthorizationRequest, choice: ReleaseChoice,
                       fromDefault: [AutofillField], commitment: Commitment) throws -> ([AutofillField: ProfileValue], [ReleasedContent]) {
        let sent = answer.ask
        guard sent.endpoint == request.endpoint, sent.fields == request.fields, sent.profile == choice.profile, sent.fromDefault == fromDefault,
              sent.commitment == commitment, (sent.content ?? []) == request.content, (sent.notHeld ?? []) == request.notHeld,
              (sent.undecided ?? []) == request.undecided, (sent.noted ?? []) == request.noted
        else {
            throw AuthorizationError.unverified("the ask it answers isn't this request")
        }
        guard answer.profile == sent.profile, answer.fromDefault.sorted() == sent.fromDefault else {
            throw AuthorizationError.unverified("it was released from another profile than the one asked")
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
        // The person's own content (C5): exactly the kinds asked for, each once, and words in each.
        guard answer.content.map(\.kind).sorted() == (sent.content ?? []), answer.content.allSatisfy({ !$0.text.isEmpty }) else {
            throw AuthorizationError.unverified("its content isn't exactly the kinds asked for")
        }
        guard let releaseKey, ReleaseProof.verify(signature: answer.signature, releaseKey: releaseKey, request: sent.request, profile: sent.profile,
                                                  nonce: sent.nonce, endpoint: sent.endpoint, fields: sent.fields, fromDefault: sent.fromDefault,
                                                  commitment: sent.commitment, notHeld: sent.notHeld ?? [], undecided: sent.undecided ?? [], noted: sent.noted ?? [],
                                                  approvedAt: answer.approvedAt)
        else {
            throw AuthorizationError.unverified("its signature isn't the paired release key's over this ask")
        }
        return (values, answer.content)
    }
}
