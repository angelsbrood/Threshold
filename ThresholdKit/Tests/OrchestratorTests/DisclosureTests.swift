import Fields
import Foundation
import Link
@testable import Orchestrator
import Testing

/// The disclosure ledger's pieces (milestone 7, A6), on a temporary file: nothing here writes into
/// Threshold's folder.
@Suite("The disclosure ledger")
struct DisclosureTests {
    static func account(_ name: String = "claude", roles: [String] = ["executor"], frames: Int = 6, options: [String] = []) -> DisclosureParty {
        var party = DisclosureParty(kind: .account, name: name, roles: roles)
        party.briefed = true
        party.kept = 3
        party.frames = frames
        party.options = options
        return party
    }

    static func host(_ name: String = "shop.threshold.test", fields: [String] = ["name", "street-address", "cc-number"], pages: Int = 5, products: [String: Int] = [:],
                     orderPages: Int = 0, ordered: [String] = []) -> DisclosureParty {
        var party = DisclosureParty(kind: .host, name: name, roles: ["endpoint"])
        party.fields = fields
        party.commitment = fields.isEmpty ? nil : "order"
        party.pages = pages
        party.products = products
        party.orderPages = orderPages
        party.ordered = ordered
        return party
    }

    /// The seller of the planner's case: it served the pick's page to the researcher and the
    /// buyer, and the checkout path, and nothing else.
    static let seller = host(pages: 4, products: ["linen-shirt": 2], orderPages: 2, ordered: ["linen-shirt"])

    @Test("A party's classes come from what it learned: a payment field isn't identity, and the order's own pages (its products', the checkout path) aren't what was looked at, in any room")
    func classes() {
        #expect(Self.account().classes == [.brief, .browsing])
        #expect(Self.account(frames: 0).classes == [.brief])
        #expect(Self.host().classes == [.identity, .payment, .commitment, .browsing])
        #expect(Self.host(fields: ["cc-number", "cc-exp"], pages: 4, orderPages: 4).classes == [.payment, .commitment])
        #expect(Self.seller.lookedAt == 0 && !Self.seller.classes.contains(.browsing))
        // Another option's page, or the pick's page when it isn't the order's, is looked at.
        #expect(Self.host(pages: 5, products: ["linen-shirt": 2, "rain-jacket": 1], orderPages: 2, ordered: ["linen-shirt"]).lookedAt == 1)
        #expect(Self.host(pages: 4, products: ["linen-shirt": 2], orderPages: 2).lookedAt == 2)
        var push = DisclosureParty(kind: .push, name: "apple-push", roles: ["push"])
        push.notices = ["authorization"]
        #expect(push.classes == [.notices])
        #expect(DisclosureClass.allCases.sorted() == DisclosureClass.allCases)
    }

    @Test("One task's parts are one entry: the same account and host merged, roles and counts together")
    func merging() {
        var researching = Self.account(roles: ["researcher"], frames: 9, options: ["a", "b"])
        researching.sealedBeforeRelease = nil
        var buying = Self.account(roles: ["buyer"], frames: 4, options: ["b"])
        buying.sealedBeforeRelease = true
        let researcher = DisclosureEntry(parties: [researching, Self.host(fields: [], pages: 3, products: ["a": 1, "b": 1, "c": 1])], inside: ["stand-ins (orchestration)"])
        let buyer = DisclosureEntry(parties: [buying, Self.host(pages: 3, products: ["b": 1], orderPages: 2, ordered: ["b"])], inside: ["stand-ins (orchestration)"])
        let task = researcher.merged(with: buyer)
        #expect(task.task == researcher.task && task.parties.count == 2 && task.inside == ["stand-ins (orchestration)"])
        let claude = task.parties[0], shop = task.parties[1]
        #expect(claude.roles == ["researcher", "buyer"] && claude.frames == 13 && claude.options == ["a", "b"] && claude.sealedBeforeRelease == true)
        // The researcher's visit to the pick is the order's once merged; the other options aren't.
        #expect(shop.pages == 6 && shop.products == ["a": 1, "b": 2, "c": 1] && shop.ordered == ["b"] && shop.lookedAt == 2)
        #expect(shop.classes.isSuperset(of: [.identity, .browsing]))
        var unsealed = buying
        unsealed.sealedBeforeRelease = false
        #expect(buying.merged(with: unsealed).sealedBeforeRelease == false)
    }

    @Test("The rule in a task: the researcher searching on the seller breaks it (the control); comparing on another host and opening only the pick on the seller holds it; with no address it isn't spoken of")
    func inATask() {
        // One host: the researcher searched on the seller, which took the address.
        let oneHost = DisclosureEntry(parties: [Self.account(), Self.host(pages: 6, products: ["linen-shirt": 2, "rain-jacket": 1], orderPages: 2, ordered: ["linen-shirt"])])
        let broken = DisclosureCheck.of(oneHost, all: [oneHost])
        #expect(broken.rules == [.init(rule: "address-and-browsing", relevant: true, inTask: ["host shop.threshold.test"], across: ["host shop.threshold.test"], controlBroke: true)])
        #expect(broken.held.isEmpty)
        // The research on another host: the seller served only the pick's page and the checkout path.
        let twoHosts = DisclosureEntry(parties: [Self.account(), Self.host("list.threshold.test", fields: [], pages: 3), Self.seller])
        let held = DisclosureCheck.of(twoHosts, all: [twoHosts])
        #expect(held.held == ["address-and-browsing"] && held.rules[0].inTask.isEmpty && held.rules[0].controlBroke)
        // No address released: no one learned it, so the card doesn't speak of it.
        let research = DisclosureEntry(parties: [Self.account(), Self.host(fields: [], pages: 3)])
        let silent = DisclosureCheck.of(research, all: [research])
        #expect(!silent.rules[0].relevant && silent.held.isEmpty)
    }

    @Test("Across tasks: a party that learned one class in one task and the other in another breaks the rule; every brief Claude was told is counted")
    func acrossTasks() {
        let first = DisclosureEntry(parties: [Self.account(), Self.host("list.threshold.test", fields: [], pages: 3), Self.seller])
        let second = DisclosureEntry(parties: [Self.account(), Self.host(fields: [], pages: 2)])
        let third = DisclosureEntry(parties: [Self.account("openai"), Self.host("book.threshold.test", fields: [], pages: 2)])
        let check = DisclosureCheck.of(first, all: [first, second, third])
        #expect(check.rules[0].inTask.isEmpty && check.rules[0].across == ["host shop.threshold.test"] && check.held.isEmpty)
        #expect(check.tasks == 3 && check.briefs.map(\.party) == ["account claude", "account openai"] && check.briefs.map(\.tasks) == [2, 1])
    }

    @Test("Rules are data: another pair is checked the same way")
    func rulesAsData() throws {
        let rules = try JSONDecoder().decode([CombinationRule].self, from: Data(#"[{"id": "brief-and-payment", "classes": ["brief", "payment"]}]"#.utf8))
        var leaky = Self.account()
        leaky.fields = ["cc-number"]
        let entry = DisclosureEntry(parties: [leaky, Self.host()])
        #expect(DisclosureCheck.of(entry, all: [entry], rules: rules).rules[0].inTask == ["account claude"])
        #expect(CombinationRule.defaults == [CombinationRule(id: "address-and-browsing", classes: [.identity, .browsing])])
    }

    @Test("The report's lines: the parties by class, each rule's outcome in words, the control and the scan as checks, a failed control failing")
    @MainActor
    func theLines() throws {
        var claude = Self.account()
        claude.sealedBeforeRelease = true
        let entry = DisclosureEntry(parties: [claude, Self.host("list.threshold.test", fields: [], pages: 3), Self.seller], inside: ["Qwen4-35B-A3B-oQ4e-mtp (planner)"])
        let check = DisclosureCheck.of(entry, all: [entry])
        let ledger = URL(filePath: "/nowhere/ledger.jsonl")
        let empty = FileManager.default.temporaryDirectory.appending(path: "threshold-none-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: empty) }
        let scan = try DisclosureLedger(url: empty.appending(path: "ledger.jsonl")).scan()
        let lines = RunDisclosure.lines(entry, check: check, scan: scan, ledger: ledger)
        #expect(lines.map(\.text) == [
            "the ledger: this task's parties, by what they learned: account claude (executor): brief, browsing; host list.threshold.test (endpoint): browsing; host shop.threshold.test (endpoint): identity, payment, commitment; inside the trust domain, not parties: Qwen4-35B-A3B-oQ4e-mtp (planner)",
            "the ledger: account claude was sealed before the release, so no account received a released field",
            "the ledger counts what a host was looked at by: every page it served in any room but the order's own, its products' pages and the checkout path through the confirmation",
            "the ledger's rule address-and-browsing: held: no party learned identity with browsing, in this task or across the ledger's 1 task; the card says so",
            "the ledger's control: one party given every class of each rule broke it",
            "across the ledger's 1 task, account claude holds the briefs of 1",
            "the ledger (ledger.jsonl) holds no released value or token prefix (nothing found), and its control, a plant beside it, was found",
        ])
        #expect(lines.map(\.passed) == [nil, nil, nil, nil, true, nil, true])
        var failing = check
        failing.rules[0].controlBroke = false
        #expect(RunDisclosure.lines(entry, check: failing, scan: nil, ledger: ledger).compactMap(\.passed) == [false, false])
        let broken = DisclosureEntry(parties: [Self.account(), Self.host(pages: 7, orderPages: 4)])
        #expect(RunDisclosure.lines(broken, check: DisclosureCheck.of(broken, all: [broken]), scan: scan, ledger: ledger)[2].text
            == "the ledger's rule address-and-browsing: broken: host shop.threshold.test in this task; host shop.threshold.test across the ledger's 1 task; the card says nothing of it")
        let first = UUID()
        let reply = DisclosureEntry(thread: first, parties: [Self.account()])
        #expect(RunDisclosure.lines(reply, check: DisclosureCheck.of(reply, all: [reply]), scan: scan, ledger: ledger)[1].text
            == "the ledger: this task replies on task \(first.uuidString)'s thread, and is linked to it")
        let research = DisclosureEntry(parties: [Self.account()])
        #expect(RunDisclosure.lines(research, check: DisclosureCheck.of(research, all: [research]), scan: scan, ledger: ledger)[1].text
            == "the ledger's rule address-and-browsing: not spoken of: no party in this task learned every one of identity with browsing")
    }

    @Test("The ledger's file: one line per task, read back across tasks, by class and never by value; its scan finds its plant and no value")
    func theFile() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "threshold-ledger-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let ledger = DisclosureLedger(url: folder.appending(path: "ledger.jsonl"))
        #expect(try ledger.entries().isEmpty)
        let first = DisclosureEntry(parties: [Self.account(), Self.host()], inside: ["stand-ins (orchestration)"])
        #expect(try ledger.record(first).tasks == 1)
        let second = DisclosureEntry(thread: first.task, parties: [Self.account()])
        let check = try ledger.record(second)
        #expect(check.tasks == 2 && check.briefs.map(\.tasks) == [2])
        #expect(try ledger.entries() == [first, second].map { entry in
            var entry = entry
            entry.time = Date(timeIntervalSince1970: entry.time.timeIntervalSince1970.rounded(.down))
            return entry
        })
        let text = try String(contentsOf: ledger.url, encoding: .utf8)
        #expect(text.split(separator: "\n").count == 2)
        let (scanned, control) = try ledger.scan()
        #expect(control && scanned.total(of: Array(scanned.hits.keys)) == 0)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path()) == ["ledger.jsonl"], "the plant is removed")
        // A value in the ledger is found.
        try (text + SyntheticProfile.canaries[0] + "\n").write(to: ledger.url, atomically: true, encoding: .utf8)
        #expect(try ledger.scan().ledger.total(of: SyntheticProfile.canaries) >= 1)
        #expect(try ledger.entries().count == 2, "a line that doesn't decode is skipped")
    }

    @Test("The ledger's file in a folder whose name has a space, as Application Support's has: recorded, read back and scanned")
    func theFileUnderASpace() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "threshold ledger \(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let ledger = DisclosureLedger(url: folder.appending(path: "ledger.jsonl"))
        #expect(try ledger.record(DisclosureEntry(parties: [Self.account()])).tasks == 1)
        #expect(try ledger.record(DisclosureEntry(parties: [Self.host()])).tasks == 2)
        #expect(try ledger.entries().count == 2)
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "ledger.jsonl").path(percentEncoded: false)))
        #expect(try ledger.scan().ledger.total(of: SyntheticProfile.canaries) == 0)
    }

    @MainActor
    @Test("A site is told of the sign-in's fields that went into its pages, not of a password it never asked for (milestone 9); a release that doesn't say is told whole, as before")
    func whatTheSiteGot() {
        for (filled, told) in [([.username], ["username"]), ([], []), (nil, ["current-password", "username"])] as [([AutofillField]?, [String])] {
            var release = Footprint.Release(endpoint: "http://ferrowyn.threshold.test", profile: UUID(), fields: [.currentPassword, .username], fromDefault: [], commitment: nil,
                                            approvedAt: Date(timeIntervalSince1970: 1_800_000_000), faceID: true)
            release.filled = filled
            let entry = RunDisclosure.entry(task: UUID(), agents: [], part: nil, proposed: [], layer: nil, drawn: [], kept: 0, requests: [], signal: nil,
                                            host: "ferrowyn.threshold.test", shop: false, releases: [release], pushes: [])
            #expect(entry.parties.first { $0.name == "ferrowyn.threshold.test" }?.fields.sorted() == told)
        }
    }
}
