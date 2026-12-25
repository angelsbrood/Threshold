import Fields
import Foundation
import Handoff
import Household
import Invariants
import Link
import MockKit
import Outlined

/// A run's sign-in to a site behind one (milestone 8, C3; DESIGN-Outline, section 8.1): the
/// sign-in handler's decider. It asks the paired iPhone for the sign-ins compartment's entry
/// for the site, with Face ID and the release key's signature over the ask like any release,
/// and hands the values to the handler, which puts them into Threshold's room's page and
/// nowhere else; the release is cleared as soon as they're handed over. No value is logged or
/// written. A scripted run on a kit site stands in with the kit account's made-up values,
/// marked as the stub's.
///
/// A site may ask for the name on one page and the password on the next (milestone 9). A name
/// alone proves nobody, so neither end releases it alone (`AutofillField.isSignIn`): one Face ID
/// releases both, and the release waits in memory for the next page's ask for the password. It's
/// used there once, or cleared: when that page is anything but one box for it, once the handlers
/// are done or stop, at any other ask, after `waits`, and when the run lets go of this.
@MainActor
final class RunSignIn {
    /// The site's origin, the one page the sign-in handler takes a password on.
    let origin: String
    /// The site's name, as the phone's sheet says it.
    let site: String
    /// The approvals, in order: each a release of the sign-in's fields alone, for row 8.
    private(set) var approvals: [Authorization] = []
    /// Each, with when this Mac had it.
    private(set) var approved: [(at: Date, commitment: Commitment?)] = []
    /// How many sign-ins were declined.
    private(set) var declined = 0
    /// The approval each page's values came from, by its place, in order.
    private var given: [Int] = []
    /// How many pages values were handed over for: each sends one post of the sign-in's own.
    var pages: Int { given.count }
    private let choices: String?
    /// How long a password released with the name waits for the next page: 30 seconds at most, by the
    /// Mac's own clock, whether or not a page comes or the iPhone is still linked.
    let waits: Duration
    private let authorize: @MainActor (AuthorizationRequest) async throws -> Release
    /// The release whose password waits for the sign-in's next page, and until when.
    private var waiting: (release: Release, until: ContinuousClock.Instant)?
    private var clearing: Task<Void, Never>?

    init(origin: String, site: String, choices: String?, waits: Duration = .seconds(30), authorize: @escaping @MainActor (AuthorizationRequest) async throws -> Release) {
        self.origin = origin
        self.site = site
        self.choices = choices
        self.waits = waits
        self.authorize = authorize
    }

    /// The run's sign-in for `origin`, or nil when it has none: the paired iPhone's, when the
    /// granted compartment names an entry for the site; the stub's stand-in with a kit site's
    /// account otherwise.
    static func make(authorizer: any Authorizer, compartment: Compartment?, origin: String, kit: KitSite?, choices: String? = nil) -> RunSignIn? {
        if let phone = authorizer as? PhoneAuthorizer, let entry = compartment?.signIn(origin: origin) {
            return RunSignIn(origin: origin, site: entry.site, choices: choices) { request in
                try await phone.authorizeSignIn(request, entry: entry.id, site: entry.site, holds: Set(entry.fields))
            }
        }
        if let stub = authorizer as? StubAuthorizer, let kit, let account = kit.spec.account, "http://\(kit.spec.host)" == origin {
            let values: [AutofillField: String] = [.username: account.username, .currentPassword: account.password]
            return RunSignIn(origin: origin, site: kit.spec.name, choices: choices) { request in
                try stub.authorizeSignIn(request, entry: Self.standIn, values: values)
            }
        }
        return nil
    }

    /// The stand-in's entry id: the synthetic household's clinic sign-in, whose values a kit
    /// account matches.
    static let standIn = SyntheticHousehold.clinicSignIn

    /// What the phone's sheet shows and the release signs: the site, and what Threshold
    /// chooses there for the task, when known, as facts the site sets (milestone 9, A5: no kind;
    /// a sign-in is told by its fields, `AutofillField.isSignIn`).
    var commitment: Commitment {
        var facts = [Fact("Site", .party(site), origin: .site)]
        if let choices { facts.append(Fact("On this task", .text(choices), origin: .site)) }
        return Commitment(facts: facts)
    }

    isolated deinit { forget() }

    /// `deciders` with this run's sign-in.
    func deciding(_ deciders: OutlineHandlers.Deciders) -> OutlineHandlers.Deciders {
        var deciders = deciders
        deciders.credential = { try await self.credential(origin: $0, fields: $1) }
        deciders.asksNoPassword = { self.forget() }
        return deciders
    }

    /// The sign-in handler's decider: the values of `fields`, released for `origin` alone, or nil
    /// when the person declined. The release is cleared before this returns, but for a name asked
    /// for alone, whose password waits for the next page.
    func credential(origin: String, fields: Set<AutofillField>) async throws -> OutlineHandlers.Credential? {
        guard origin == self.origin else {
            forget()
            throw OutlineHandlers.Stop(description: "a sign-in for another site than the run's")
        }
        if fields == [.currentPassword], let waiting, .now < waiting.until {
            defer { forget() }
            return try values(of: waiting.release, for: fields)
        }
        forget()
        let nameAlone = fields == [.username]
        let request = AuthorizationRequest(endpoint: origin, fields: nameAlone ? [.username, .currentPassword] : fields, commitment: commitment)
        let release: Release
        do {
            release = try await authorize(request)
        } catch AuthorizationError.declined {
            declined += 1
            return nil
        }
        approvals.append(release.authorization)
        approved.append((Date(), release.authorization.commitment))
        guard nameAlone else {
            defer { release.clear() }
            return try values(of: release, for: fields)
        }
        waiting = (release, .now + waits)
        clearing = Task { [weak self, waits] in
            try? await Task.sleep(for: waits)
            if !Task.isCancelled { self?.forget() }
        }
        return try values(of: release, for: fields)
    }

    /// Each page filled, by `filled`, the handler's own account of them in order, with the approval
    /// its values came from; one the handler filled with no approval's values has none.
    func filledPages(_ filled: [Set<AutofillField>]) -> [Checks.SignInPage] {
        filled.enumerated().map { Checks.SignInPage(approval: given.indices.contains($0) ? given[$0] : nil, fields: $1) }
    }

    /// The approvals as the run's record keeps them: each with what of it went into the site's pages,
    /// and whether the site went on behind its sign-in.
    func releases(filled: [Set<AutofillField>], signedIn: Bool) -> [Footprint.Release] {
        let pages = filledPages(filled)
        return approvals.enumerated().map { place, approval in
            var release = Footprint.Release(approval)
            release.filled = pages.filter { $0.approval == place }.reduce(into: Set()) { $0.formUnion($1.fields) }.sorted()
            release.signedIn = signedIn
            return release
        }
    }

    /// Whether a release still waits: none does once the run's pages are done with.
    var isHolding: Bool { waiting != nil }

    /// The run's own check that none does, as its report says it.
    var gone: (passed: Bool, said: String) {
        (!isHolding, "the sign-in's release\(approvals.count == 1 ? " was" : "s were") cleared: none waits for a page any more")
    }

    /// Clears the release that waits for a next page, if one does.
    func forget() {
        clearing?.cancel()
        clearing = nil
        waiting?.release.clear()
        waiting = nil
    }

    private func values(of release: Release, for fields: Set<AutofillField>) throws -> OutlineHandlers.Credential {
        var values: [AutofillField: String] = [:]
        for field in fields {
            guard let value = release.signInText(field) else {
                forget()
                throw OutlineHandlers.Stop(description: "the sign-in released no \(field.rawValue)")
            }
            values[field] = value
        }
        given.append(approvals.count - 1)
        return OutlineHandlers.Credential(values)
    }
}

extension KitAccount {
    /// The synthetic household's clinic account (C3), as its sign-ins compartment holds it: a kit
    /// site behind it admits the values the phone's seeded entry releases.
    public static var household: KitAccount {
        let values = SyntheticHousehold.signIns(.household).first?.values ?? [:]
        func text(_ field: AutofillField) -> String {
            if case .text(let text)? = values[field] { text } else { "" }
        }
        return KitAccount(username: text(.username), password: text(.currentPassword))
    }
}
