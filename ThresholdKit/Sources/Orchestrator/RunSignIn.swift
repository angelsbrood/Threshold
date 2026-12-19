import Fields
import Foundation
import Handoff
import Household
import MockKit
import Outlined

/// A run's sign-in to a site behind one (milestone 8, C3; DESIGN-Outline, section 8.1): the
/// sign-in handler's decider. It asks the paired iPhone for the sign-ins compartment's entry
/// for the site, with Face ID and the release key's signature over the ask like any release,
/// and hands the values to the handler, which puts them into Threshold's room's page and
/// nowhere else; the release is cleared as soon as they're handed over. No value is logged,
/// written or kept. A scripted run on a kit site stands in with the kit account's made-up
/// values, marked as the stub's.
@MainActor
final class RunSignIn {
    /// The site's origin, the one page the sign-in handler takes a password on.
    let origin: String
    /// The site's name, as the phone's sheet says it.
    let site: String
    /// The approvals, in order: each a release of the sign-in's fields alone, for row 8.
    private(set) var approvals: [Authorization] = []
    /// How many sign-ins were declined.
    private(set) var declined = 0
    private let choices: String?
    private let authorize: @MainActor (AuthorizationRequest) async throws -> Release

    init(origin: String, site: String, choices: String?, authorize: @escaping @MainActor (AuthorizationRequest) async throws -> Release) {
        self.origin = origin
        self.site = site
        self.choices = choices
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

    /// The sign-in handler's decider: the values of `fields`, released for `origin` alone, or nil
    /// when the person declined. The release is cleared before this returns.
    func credential(origin: String, fields: Set<AutofillField>) async throws -> OutlineHandlers.Credential? {
        guard origin == self.origin else { throw OutlineHandlers.Stop(description: "a sign-in for another site than the run's") }
        let request = AuthorizationRequest(endpoint: origin, fields: fields, commitment: commitment)
        let release: Release
        do {
            release = try await authorize(request)
        } catch AuthorizationError.declined {
            declined += 1
            return nil
        }
        defer { release.clear() }
        approvals.append(release.authorization)
        var values: [AutofillField: String] = [:]
        for field in request.fields {
            guard let value = release.signInText(field) else { throw OutlineHandlers.Stop(description: "the sign-in released no \(field.rawValue)") }
            values[field] = value
        }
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
