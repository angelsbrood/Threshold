import Fields
import Foundation

public enum AuthorizationError: Error, Sendable, Equatable, CustomStringConvertible {
    /// A request for nothing, for a commitment that needs something (or none).
    case emptyRequest
    /// The request named fields the profile can't answer.
    case unanswerable([AutofillField])
    /// The person said no on the iPhone, for the reason given.
    case declined(String)
    /// No answer came from the iPhone before the ask expired.
    case expired
    /// The ask was withdrawn before it was answered: the task was cancelled or ended.
    case withdrawn
    /// A release came, and failed the Mac's check (`why`): nothing of it is used.
    case unverified(String)
    /// This authorizer can't release from the profile chosen.
    case profileRefused
    /// No profile was chosen before the ask.
    case unchosen
    /// The request names no commitment the phone could show, so the phone isn't asked.
    case noCommitment

    /// Why the task stopped, in the person's terms (milestone 6).
    public var stop: StopReason {
        switch self {
        case .declined: .declined
        case .expired: .noFaceID
        case .withdrawn: .withdrawn
        case .unverified: .releaseCheckFailed
        case .emptyRequest, .unanswerable: .formRefused
        case .profileRefused, .unchosen, .noCommitment: .handoffFailed
        }
    }

    public var description: String {
        switch self {
        case .emptyRequest: "emptyRequest"
        case .unanswerable(let fields): "unanswerable(\(fields.map(\.rawValue)))"
        case .declined(let reason): "declined on the iPhone (\(reason))"
        case .expired: "no answer from the iPhone before the ask expired"
        case .withdrawn: "the ask was withdrawn"
        case .unverified(let why): "the release failed its check (\(why))"
        case .profileRefused: "this authorizer can't release from the profile chosen"
        case .unchosen: "no delivery profile was chosen before the ask"
        case .noCommitment: "the endpoint named no commitment to show on the iPhone, so it wasn't asked"
        }
    }
}

extension ReleaseChoices {
    /// The fields of `request` the suggestion can't answer, for the refusal that says so.
    func missing(from request: AuthorizationRequest) -> [AutofillField] {
        guard let named = suggested ?? (request.approvalOnly ? standard : nil) else { return [] }
        return request.fields.filter { !named.answerable.contains($0) }
    }
}

/// The seam where a release is approved: a stub at milestone 2, the person's iPhone at 3.
@MainActor
public protocol Authorizer: AnyObject {
    /// Takes the delivery profiles a release may come from and the one the draw suggests (milestone
    /// 5, item 2; the person's choice on the approval sheet since milestone 9), before any plan is
    /// made. Throws `.profileRefused` if this authorizer can't release from them.
    func choose(_ choices: ReleaseChoices) throws
    /// Those profiles, so a plan can be made for each before asking; nil until they're chosen.
    var choices: ReleaseChoices? { get }
    /// Approves a request, or throws, and returns the released values.
    func authorize(_ request: AuthorizationRequest) async throws -> Release
    /// The asks sent to the phone, as sent: what each Face ID approval's proof answers.
    var asked: [Authorization.Asked] { get }
    /// The paired phone's release key (X9.63), which every Face ID approval is checked
    /// against. Nil for the stub.
    var releaseKey: Data? { get }
}

extension Authorizer {
    public var asked: [Authorization.Asked] { [] }
    public var releaseKey: Data? { nil }

    /// An authorizer that releases from the synthetic profile only, as every one did before
    /// profiles, takes that profile alone and refuses any other. A wrapper (`RunHandoff`'s
    /// witness) that doesn't pass `choose` on gets this too: choose on the authorizer itself.
    public func choose(_ choices: ReleaseChoices) throws {
        guard let choice = choices.suggested, choice.profile == SyntheticProfile.id, choice.defaultHeld.isEmpty else { throw AuthorizationError.profileRefused }
    }

    /// Chooses one profile, with no other to change to.
    public func choose(_ choice: ReleaseChoice) throws {
        try choose(ReleaseChoices(choice))
    }
}

extension Authorizer {
    /// Asks for a release and hands it to `body`, then clears it however `body` ends:
    /// with a result, with an error, or cancelled.
    public func withRelease<T>(_ request: AuthorizationRequest, _ body: (Release) async throws -> T) async throws -> T {
        let release = try await authorize(request)
        defer { release.clear() }
        return try await body(release)
    }
}

/// The values approved for one handoff, held in memory only. `clear()` drops every one,
/// and `Authorizer.withRelease` clears however the handoff ends. `cleared` hears, once, how
/// long they were held.
@MainActor
public final class Release {
    public let authorization: Authorization
    private var values: [AutofillField: ProfileValue]
    /// The person's own content (C5), by kind: a note and the journal's summary.
    private var content: [ReleaseContentKind: ReleasedContent]
    public private(set) var isCleared = false
    private let received = ContinuousClock.now
    private let cleared: ((Duration) -> Void)?

    init(authorization: Authorization, values: [AutofillField: ProfileValue], content: [ReleasedContent] = [], cleared: ((Duration) -> Void)? = nil) {
        self.authorization = authorization
        self.values = values
        self.content = Dictionary(content.map { ($0.kind, $0) }) { first, _ in first }
        self.cleared = cleared
    }

    /// Released content of `kind` (C5), until the release is cleared: for the one call that puts
    /// it in the page, in Threshold's room.
    public func content(_ kind: ReleaseContentKind) -> ReleasedContent? {
        content[kind]
    }

    /// A released value, until the release is cleared.
    func value(for field: AutofillField) -> ProfileValue? {
        values[field]
    }

    /// Each released value's digest, by field, as a form takes it (`ProfileValue.filled`), until
    /// the release is cleared: `digest` holds its own key, so the run can tell after the handoff
    /// whether the endpoint took what was released, keeping no value (milestone 9: the
    /// expectation follows the release).
    public func digests(_ digest: (String) -> Data) -> [AutofillField: Data] {
        values.mapValues { digest($0.filled) }
    }

    /// What on-device text recognition looks for of a released value in a frame, until the
    /// release is cleared: a text value's leading 16 characters, when it's 8 characters or more,
    /// as the synthetic profile's canaries are read (`SyntheticProfile.ocrCanaries`). Shorter
    /// values would match noise; nil for those and for any value that isn't text.
    public func recognizable(_ field: AutofillField) -> String? {
        guard case .text(let text)? = values[field], text.count >= 8 else { return nil }
        return String(text.prefix(16))
    }

    /// Every released value that's text, and each line of the person's own content (milestone 8,
    /// C6), until the release is cleared: what the run's screen of the local judge's input looks
    /// for, in memory, never written. Dates and numbers aren't: a count's line holds digits.
    public func heldTexts() -> [String] {
        let fields = values.values.compactMap { value -> String? in
            switch value {
            case .text(let text): text
            case .country(_, let name): name
            default: nil
            }
        }
        return fields + content.values.flatMap { $0.text.split(whereSeparator: \.isNewline).map(String.init) }
    }

    /// A sign-in's released value as text (milestone 8, C3), for the sign-in handler to put into
    /// Threshold's own room, until the release is cleared; nil for any field but a sign-in's.
    public func signInText(_ field: AutofillField) -> String? {
        guard AutofillField.signIn.contains(field), case .text(let text)? = values[field] else { return nil }
        return text
    }

    public func clear() {
        values.removeAll()
        content.removeAll()
        guard !isCleared else { return }
        isCleared = true
        cleared?(ContinuousClock.now - received)
    }
}

/// Milestone 2's stand-in for Face ID. It approves any request the synthetic profile can
/// answer, from that profile only, and keeps a record of each approval, marked as a stub.
/// Choosing any other profile is refused (`Authorizer.choose`): the run's checks know the
/// synthetic profile's values alone. With `standingIn`, it also takes those profiles (a
/// generated household's, which hold labels and fields and no value: milestone 6 breadth,
/// item 6), and releases the synthetic profile's values in their place, under the profile
/// chosen. It answers what that profile answers and no more, as the phone does (milestone 9, B2):
/// a form asking a field the profile lacks is refused in the bench as it is on the phone.
///
/// Where the ask suggests nobody, `picks` chooses, as the person does on the sheet; with none, or a
/// pick the ask can't be answered from, nothing is released. It never changes a suggestion: a wrong
/// one is the draw's, and the bench counts it as that.
@MainActor
public final class StubAuthorizer: Authorizer {
    public private(set) var approvals: [Authorization] = []
    /// The person's own content the stand-in releases when an ask names it (milestone 8, C5):
    /// the scripted Health channel's note and summary, made by the code the phone runs.
    public var content: [ReleasedContent] = []
    private let now: () -> Date
    /// Whose details the person's stand-in picks, of the profiles that can answer, in the ask's order.
    private let picks: (([UUID]) -> UUID?)?
    private let standIns: Set<UUID>
    public private(set) var choices: ReleaseChoices? = .synthetic

    public init(now: @escaping () -> Date = Date.init, standingIn standIns: Set<UUID> = [], picks: (([UUID]) -> UUID?)? = nil) {
        self.now = now
        self.standIns = standIns
        self.picks = picks
    }

    /// It takes the profiles it can stand in for, and leaves the others out of the choice; a
    /// suggestion it can't stand in for is refused. Each answers only fields it has a value for.
    public func choose(_ choices: ReleaseChoices) throws {
        func takes(_ choice: ReleaseChoice) -> Bool {
            choice.profile == SyntheticProfile.id && choice.defaultHeld.isEmpty || standIns.contains(choice.profile)
        }
        func held(_ choice: ReleaseChoice) -> ReleaseChoice {
            ReleaseChoice(profile: choice.profile, label: choice.label, held: choice.held.intersection(SyntheticProfile.fields),
                          defaultHeld: choice.defaultHeld.intersection(SyntheticProfile.fields))
        }
        if let suggested = choices.suggested, !takes(suggested) { throw AuthorizationError.profileRefused }
        let taken = choices.all.filter(takes).map(held)
        let standard = takes(choices.standard) ? choices.standard : taken.first
        guard let standard, let kept = ReleaseChoices(all: taken, suggested: choices.suggested?.profile, standard: standard.profile) else {
            throw AuthorizationError.profileRefused
        }
        self.choices = kept
    }

    public func authorize(_ request: AuthorizationRequest) async throws -> Release {
        guard request.asksForSomething else { throw AuthorizationError.emptyRequest }
        guard let choices else { throw AuthorizationError.unchosen }
        guard let offer = choices.offer(for: request) else { throw AuthorizationError.unanswerable(choices.missing(from: request)) }
        guard let profile = offer.profile ?? picks?(request.whose.filter(\.lacking.isEmpty).map(\.profile)), let terms = offer.terms(from: profile) else {
            throw AuthorizationError.declined("nobody said whose details")
        }
        let made = request.content.compactMap { kind in content.first { $0.kind == kind } }
        guard made.count == request.content.count else {
            throw AuthorizationError.declined("the stand-in's Health channel made no \(request.content.map(\.rawValue).joined(separator: " or "))")
        }
        let authorization = Authorization(endpoint: request.endpoint, fields: terms.fields, profile: terms.profile, commitment: request.commitment,
                                          approvedAt: now(), method: .stub, content: request.content, pick: terms.pick)
        approvals.append(authorization)
        return Release(authorization: authorization, values: SyntheticProfile.values.filter { terms.fields.contains($0.key) }, content: made)
    }

    /// A sign-in's stand-in (milestone 8, C3): releases `values`, a kit account's made-up
    /// sign-in, from the entry `entry`, marked as the stub's. It isn't among `approvals`, which
    /// are the handoff's.
    public func authorizeSignIn(_ request: AuthorizationRequest, entry: UUID, values: [AutofillField: String]) throws -> Release {
        guard request.commitment != nil, AutofillField.isSignIn(request.fields) else {
            throw AuthorizationError.noCommitment
        }
        let missing = request.fields.filter { values[$0] == nil }
        guard missing.isEmpty else { throw AuthorizationError.unanswerable(missing) }
        let authorization = Authorization(endpoint: request.endpoint, fields: request.fields, profile: entry, commitment: request.commitment,
                                          approvedAt: now(), method: .stub)
        return Release(authorization: authorization, values: values.filter { request.fields.contains($0.key) }.mapValues(ProfileValue.text))
    }
}
