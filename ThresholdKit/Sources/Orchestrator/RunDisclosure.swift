import Fields
import Foundation
import Link
import MockEndpoint
import MockShop
import Scanning

/// A run's line in the disclosure ledger (milestone 7, A6), and the report's words for it.
@MainActor
enum RunDisclosure {
    /// What each party learned in the run: every outside agent's account (its brief, by the draw's
    /// entries and the brief's kept details, and the frames it was sent), each host the browser
    /// reached (what was released to it, and the pages it served), and Apple's push service.
    static func entry(task: UUID, thread: UUID? = nil, agents: [RunAgent], part: TaskPart?, proposed: [Proposal], layer: String?, drawn: [UUID], kept: Int,
                      requests: [LoggedRequest], signal: Int?, host: String, shop: Bool, releases: [Footprint.Release], pushes: [String],
                      outlined: Bool = false) -> DisclosureEntry {
        let released = releases.map(\.approvedAt).min()
        var entry = DisclosureEntry(task: task, thread: thread)
        if let layer { entry.addInside("\(layer) (orchestration)") }
        for agent in agents {
            let role = agent.role == .executor ? (part.map(\.role) ?? agent.role.rawValue) : agent.role.rawValue
            guard !agent.isInside else {
                entry.addInside("\(agent.engine.name) (\(role))")
                continue
            }
            var party = DisclosureParty(kind: .account, name: agent.engine.name, roles: [role])
            party.briefed = true
            party.entries = drawn
            party.kept = kept
            party.frames = Set(agent.requests.records.flatMap(\.frames)).count
            party.sealedBeforeRelease = released.map { released in agent.seal.sealedAt.map { $0 <= released } ?? false }
            // Behind an outline (milestone 8, C5), the agent saw the site in listed words alone.
            if outlined { party.listedWordsOnly = true }
            if agent.role == .executor {
                switch part {
                case .researcher?: party.options = proposed.map(\.option.id)
                case .buyer(let pick, _)?: party.options = [pick.option.id]
                case nil: break
                }
            }
            entry.add(party)
        }
        // Each host by its own pages: product pages by id, and the checkout path's (on the shop,
        // its cart and checkout; anywhere, a page after the signal) apart.
        var hosts: [String: DisclosureParty] = [:]
        for request in requests where request.method == "GET" && !Proposals.browsersOwn(request, host: host) {
            let name = request.authority ?? host
            var party = hosts[name] ?? DisclosureParty(kind: .host, name: name, roles: ["endpoint"])
            party.pages += 1
            if shop, let slug = Proposals.slug(request.target) { party.products[slug, default: 0] += 1 }
            if (shop && Proposals.isCheckoutPath(request.target)) || signal.map({ request.seq >= $0 }) == true { party.orderPages += 1 }
            hosts[name] = party
        }
        for release in releases {
            let name = URL(string: release.endpoint)?.host ?? release.endpoint
            var party = hosts[name] ?? DisclosureParty(kind: .host, name: name, roles: ["endpoint"])
            // A sign-in's fields are the ones that went into the site's pages, where the run knows (milestone 9).
            party.fields = DisclosureParty.union(party.fields, (release.filled ?? release.fields).map(\.rawValue))
            party.commitment = release.commitment.map { $0.action ?? "commitment" } ?? party.commitment
            // A visit's note and summary (C5), by kind.
            if let content = release.content, !content.isEmpty {
                party.content = DisclosureParty.union(party.content ?? [], content.map(\.rawValue))
            }
            // The demo shop's products the commitment holds, by the catalog's names among its facts
            // (milestone 9, A5).
            let ordered = (release.commitment?.facts ?? []).compactMap { fact -> String? in
                guard case .text(let name) = fact.value else { return nil }
                return Catalog.products.first { $0.name == name }?.slug
            }
            party.ordered = DisclosureParty.union(party.ordered, ordered)
            hosts[name] = party
        }
        // A buyer's pick is the order's, wherever it was served.
        if case .buyer(let pick, _)? = part, let name = URL(string: pick.url)?.host, var party = hosts[name] {
            party.ordered = DisclosureParty.union(party.ordered, [pick.option.id])
            hosts[name] = party
        }
        for name in hosts.keys.sorted() { entry.add(hosts[name]!) }
        if !pushes.isEmpty {
            var push = DisclosureParty(kind: .push, name: "apple-push", roles: ["push"])
            push.notices = pushes
            entry.add(push)
        }
        return entry
    }

    /// The report's lines: what each party learned, each rule's outcome, the control, the briefs
    /// held across tasks, and the ledger's scan. `passed` is nil for a note.
    static func lines(_ entry: DisclosureEntry, check: DisclosureCheck, scan: (ledger: ScanResult, control: Bool)?, ledger: URL,
                      rules: [CombinationRule] = CombinationRule.defaults) -> [(passed: Bool?, text: String)] {
        var lines: [(Bool?, String)] = []
        let parties = entry.parties.map { "\($0.key) (\($0.roles.joined(separator: ", "))): \($0.classes.sorted().map(\.rawValue).joined(separator: ", "))" }
        lines.append((nil, "the ledger: this task's parties, by what they learned: " + (parties.isEmpty ? "none" : parties.joined(separator: "; "))
            + (entry.inside.isEmpty ? "" : "; inside the trust domain, not parties: " + entry.inside.joined(separator: ", "))))
        let sealed = entry.parties.filter { $0.sealedBeforeRelease != nil }
        if !sealed.isEmpty {
            lines.append((nil, "the ledger: " + sealed.map { "\($0.key) was \($0.sealedBeforeRelease == true ? "" : "not ")sealed before the release" }.joined(separator: "; ")
                + (sealed.allSatisfy { $0.sealedBeforeRelease == true } ? ", so no account received a released field" : "")))
        }
        // A visit (milestone 8, C5): who learned the person's own content, and who saw only outlines.
        for party in entry.parties {
            guard let content = party.content, !content.isEmpty else { continue }
            lines.append((nil, "the ledger: \(party.key) learned the person's \(content.joined(separator: " and ")), by kind, with the \(party.commitment ?? "commitment") and its time"))
        }
        let listed = entry.parties.filter { $0.listedWordsOnly == true }
        if !listed.isEmpty {
            lines.append((nil, "the ledger: " + listed.map(\.key).joined(separator: ", ") + " saw the site only as outlines, in listed words only"))
        }
        if entry.parties.contains(where: { $0.kind == .host && $0.pages > 0 }) {
            lines.append((nil, "the ledger counts what a host was looked at by: every page it served in any room but the order's own, its products' pages and the checkout path through the confirmation"))
        }
        if let thread = entry.thread {
            lines.append((nil, "the ledger: this task replies on task \(thread.uuidString)'s thread, and is linked to it"))
        }
        let tasks = "the ledger's \(check.tasks) task\(check.tasks == 1 ? "" : "s")"
        for ruled in check.rules {
            let classes = rules.first { $0.id == ruled.rule }?.classes.map(\.rawValue).joined(separator: " with ") ?? ruled.rule
            let outcome = if ruled.held {
                "held: no party learned \(classes), in this task or across \(tasks); the card says so"
            } else if !ruled.relevant {
                "not spoken of: no party in this task learned every one of \(classes)"
            } else {
                "broken: " + [ruled.inTask.isEmpty ? nil : "\(ruled.inTask.joined(separator: ", ")) in this task",
                              ruled.across.isEmpty ? nil : "\(ruled.across.joined(separator: ", ")) across \(tasks)"].compactMap { $0 }.joined(separator: "; ")
                    + "; the card says nothing of it"
            }
            lines.append((nil, "the ledger's rule \(ruled.rule): \(outcome)"))
        }
        lines.append((check.rules.allSatisfy(\.controlBroke), "the ledger's control: one party given every class of each rule broke it"))
        for brief in check.briefs {
            lines.append((nil, "across \(tasks), \(brief.party) holds the briefs of \(brief.tasks)"))
        }
        if let scan {
            let found = scan.ledger.total(of: Array(scan.ledger.hits.keys))
            lines.append((found == 0 && scan.control, "the ledger (\(ledger.lastPathComponent)) holds no released value or token prefix (\(scan.ledger.summary)), and its control, a plant beside it, was found"))
        } else {
            lines.append((false, "the ledger couldn't be scanned"))
        }
        return lines
    }

    /// Records `entry`, scans the ledger, and reports both through `report`; the card's rules.
    static func record(_ entry: DisclosureEntry, in url: URL, report: (Bool?, String) -> Void) -> [String] {
        let ledger = DisclosureLedger(url: url)
        do {
            let check = try ledger.record(entry)
            for line in lines(entry, check: check, scan: try? ledger.scan(), ledger: url) { report(line.passed, line.text) }
            return check.held
        } catch {
            report(false, "the ledger couldn't record the task: \(type(of: error))")
            return []
        }
    }
}

extension TaskPart {
    /// As the card and the ledger name the part's agent.
    var role: String { isResearcher ? "researcher" : "buyer" }
}
