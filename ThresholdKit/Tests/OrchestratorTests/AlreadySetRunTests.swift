import Bench
import CleanRoom
import Fields
import Foundation
import Handoff
import Household
import Invariants
import Link
import Local
import MockKit
import MockShop
@testable import Orchestrator
import Providers
import Testing

/// What a site's form already has set (milestone 9, m9-already-set.md), in whole runs: seen by the
/// person before their Face ID, held to what was decided, signed, and the same when it's sent.
@Suite("What a site's form already has set, in a run", .serialized)
@MainActor
struct AlreadySetRunTests {
    /// The stub, keeping what the person was shown.
    final class Seeing: Authorizer {
        let stub = StubAuthorizer()
        var requests: [AuthorizationRequest] = []
        var choices: ReleaseChoices? { stub.choices }
        var asked: [Authorization.Asked] { stub.asked }
        var releaseKey: Data? { stub.releaseKey }
        func choose(_ choices: ReleaseChoices) throws { try stub.choose(choices) }
        func authorize(_ request: AuthorizationRequest) async throws -> Release {
            requests.append(request)
            return try await stub.authorize(request)
        }
        /// The lines each request showed that the site had set, after its record's own facts.
        func shown(after record: [Fact]) -> [[Fact]] { requests.map { Array(($0.commitment?.facts ?? []).dropFirst(record.count)) } }
    }

    /// A judge of meaning that goes by the page's value alone, as the hardest one would: a bare yes says
    /// nothing of what it's for, and any words are what was asked for.
    struct ByValue: Pairer {
        let trusting = DroppedFactRunTests.Trusting()
        var name: String { trusting.name }
        func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] { try await trusting.pair(decided, held: held) }
        func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] { pairs.map { $0.held.value.words == nil ? 0 : 0.9 } }
        func named(_ decided: [DecidedFact], items: [String]) async throws -> [[Double]] { try await trusting.named(decided, items: items) }
    }

    nonisolated static let extra = "Add a hygienist visit, $45"
    nonisolated static let task = "Can you book me a check-up at Ferncroft Dental?"

    /// A booking at the dentist's, whose last page has `set`, asked for with `more` beside the check-up.
    /// `changing` alters the site after what's expected of it was read.
    static func start(_ set: [KitSet], ask: String = task, more: [WrittenFact] = [], changing: (inout ScenarioFile) -> Void = { _ in }) async throws -> (record: RunRecord, report: String, out: URL, seen: Seeing, site: KitSpec) {
        var file = try RunOfferedTests.clinic("ferncroft-dental")
        if !set.isEmpty { file.site.variants += [KitVariant(name: "already", set: set)] }
        let target = KitTarget(item: file.site.items[0].id, service: file.site.items[0].services?.first?.id), seeing = Seeing()
        let expected = file.site.expected(target, on: file.calendar)
        changing(&file)
        let family = try GroundFamily.kit(file.site, expect: expected, on: file.calendar, variant: set.isEmpty ? nil : "already")
        let written = [WrittenFact(label: "Service", relation: .equal, type: .text, value: "check-up"), WrittenFact(label: "Where", relation: .equal, type: .party, value: "Ferncroft Dental")]
        let (record, report, out) = try await AgentRunTests.run("L·–·S", authorizer: seeing) { options in
            (options.ground, options.family, options.task, options.today) = (Ground.standard.adding(family), family.name, ask, file.calendar.today)
            options.kitExpect = expected
            options.facts = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [ask: DecidedTask(action: "book a check-up", facts: written + more)]), needs: ScriptedFactNeeds(),
                                       pairer: ByValue())
        }
        return (record, report, out, seeing, file.site)
    }

    /// The same, with what the site and the judgment logged.
    static func run(_ set: [KitSet], ask: String = task, more: [WrittenFact] = []) async throws -> (record: RunRecord, report: String, seen: Seeing, sent: [[Fact]], shown: [[Fact]], checks: [RuleCheck]) {
        let (record, report, out, seeing, spec) = try await start(set, ask: ask, more: more)
        defer { try? FileManager.default.removeItem(at: out) }
        try LastStepTests.agree(in: out, host: spec.host, lastStep: spec.path(.submit))
        // The site's own log: what it was sent beside the fields, and the facts it signalled.
        let site = try FileManager.default.contentsOfDirectory(at: out, includingPropertiesForKeys: nil).filter { $0.pathExtension == "jsonl" }.compactMap { try? JSONLines<KitRecord>.read($0) }.flatMap(\.self)
        let signalled = site.compactMap(\.signal).last?.facts ?? []
        #expect(!signalled.isEmpty, "\(report)")
        let checks = try JSONLines<RunJudgment.Line>.read(out.appending(path: "judgment.jsonl")).compactMap(\.rule)
        return (record, report, seeing, site.compactMap(\.confirmation).map { $0.set ?? [] }, seeing.shown(after: signalled), checks)
    }

    nonisolated static func line(_ label: String, _ value: Fact.Value = .yesNo(true)) -> Fact { Fact(label, value, origin: .site) }

    /// What a page has set, and the lines the person sees for it.
    enum Page: String, CaseIterable {
        case paidExtra, dearerDelivery, harmless, drawn, words, severalAtOnce, nothing

        var set: [KitSet] {
            switch self {
            case .paidExtra: [KitSet(extra)]
            case .dearerDelivery: [KitSet("How your card comes", choices: ["Courier, $14", "Post, free"])]
            case .harmless: [KitSet("Email me about offers")]
            case .drawn: [KitSet("Add cover, $9 a month", drawn: true)]
            case .words: [KitSet("Referred by", holds: "Pat from number nine")]
            case .severalAtOnce: Self.paidExtra.set + Self.dearerDelivery.set + Self.drawn.set
            case .nothing: []
            }
        }

        var lines: [Fact] {
            switch self {
            case .paidExtra: [line(extra)]
            case .dearerDelivery: [line("How your card comes", .option("Courier, $14"))]
            case .harmless: [line("Email me about offers")]
            case .drawn: [line("Add cover, $9 a month")]
            case .words: [line("Referred by", .text("Pat from number nine"))]
            case .severalAtOnce: Self.paidExtra.lines + Self.dearerDelivery.lines + Self.drawn.lines
            case .nothing: []
            }
        }
    }

    @Test("Orchestrator: what the last page has set is on the sheet before Face ID, signed, sent as shown and confirmed; a page with nothing set asks as before", arguments: Page.allCases)
    func orchestratorShowsWhatIsSet(_ page: Page) async throws {
        let ran = try await Self.run(page.set)
        #expect(ran.shown == [page.lines], "\(ran.shown)\n\(ran.report)")
        #expect(ran.sent == [page.lines], "the site was sent what was shown, and nothing else")
        #expect(ran.record.footprint?.releases.map { Array(($0.commitment?.facts ?? []).suffix(page.lines.count)) } == [page.lines])
        guard case .completed? = ran.record.endState else { Issue.record("\(String(describing: ran.record.endState))\n\(ran.report)"); return }
        #expect(AgentRunTests.unexpected(ran.report).isEmpty, "\(AgentRunTests.unexpected(ran.report))")
        #expect(ran.report.contains("the last page's form already has") == (page != .nothing) && ran.report.contains("the rule once more") == (page != .nothing))
        #expect(!ran.report.contains("Pat from number nine"), "a box's words may be the person's: only how long they are")
        #expect(ran.report.contains("Referred by: 20 characters") == (page == .words))
    }

    @Test("Orchestrator: an extra the person said no to stops the run before the phone is asked; one they asked for is met by it, whether or not the page alone would have gone on; asked for and nowhere on the page, it's as before")
    func orchestratorHoldsItToTheAsk() async throws {
        let label = Self.extra, at = "\(Self.task) tomorrow"
        let day = WrittenFact(label: "When", relation: .equal, type: .date, value: "2026-12-10")
        func said(_ relation: WrittenFact.Relation) -> WrittenFact { WrittenFact(label: label, relation: relation, type: .text, value: "hygienist visit") }
        let refused = try await Self.run([KitSet(label)], ask: "\(at), but no hygienist visit", more: [day, said(.noneOf)])
        #expect(refused.seen.requests.isEmpty && refused.sent.isEmpty && refused.record.endState?.stop == .judged, "\(refused.report)")
        #expect(refused.checks.map(\.holds) == [true, false] && refused.record.footprint?.unconfirmed == label, "the first look had the record alone")
        // The control: the same no, on a page that has nothing set.
        let without = try await Self.run([], ask: "\(at), but no hygienist visit", more: [day, said(.noneOf)])
        #expect(without.seen.requests.count == 1 && without.checks.map(\.holds) == [true], "\(without.report)")
        // A page code found wrong isn't read for more: the day is another.
        let wrong = try await Self.run([KitSet(label)], ask: "\(Self.task) on 11 December", more: [WrittenFact(label: "When", relation: .equal, type: .date, value: "2026-12-11")])
        #expect(wrong.checks.count == 1 && wrong.seen.requests.isEmpty && !wrong.report.contains("the last page's form already has"), "\(wrong.report)")

        // With the day decided, the page goes on without it, marked; with nothing said of the day, the rule stops for it.
        for (ask, more) in [("\(at), with a hygienist visit", [day, said(.equal)]), ("\(Self.task), with a hygienist visit", [said(.equal)])] {
            let wanted = try await Self.run([KitSet(label)], ask: ask, more: more), missing = try await Self.run([], ask: ask, more: more)
            #expect(wanted.shown == [[Self.line(label)]] && wanted.sent == wanted.shown && wanted.seen.requests.first?.notHeld == [], "\(wanted.report)")
            #expect(wanted.checks.map(\.holds) == [more.count > 1, true] && AgentRunTests.unexpected(wanted.report).isEmpty, "\(AgentRunTests.unexpected(wanted.report))")
            // The two looks are one judgment of one right page, which the run went on from.
            #expect(wanted.record.rightPages == KitRightPages(judged: 1, turnedDown: 0, unjudged: 0) && wanted.record.turnedDown == nil)
            #expect(missing.seen.requests.map { $0.notHeld.map(\.label) } == (more.count > 1 ? [[label]] : []) && missing.checks.count == 1, "\(missing.report)")
        }
    }

    @Test("Orchestrator: where no form is held, a line the site had set is the box's own words, whatever the page writes beside it")
    func orchestratorLeavesTheRowOut() async throws {
        let ran = try await FakeFillerPage.$beside.withValue(["Email me about offers": "$5 a month"]) { try await Self.run(Page.harmless.set) }
        #expect(ran.shown == [Page.harmless.lines] && ran.sent == [Page.harmless.lines], "\(ran.shown)\n\(ran.report)")
    }

    @Test("Orchestrator: something set that the page has no words for, or none a person could see, ends the run before the phone is asked, and nothing is sent", arguments: ["", "\u{2060}", "\u{3164}", "\u{2800}"])
    func orchestratorStopsAtTheNameless(_ label: String) async throws {
        let ran = try await Self.run([KitSet(Self.extra), KitSet(label)])
        #expect(ran.seen.requests.isEmpty && ran.sent.isEmpty && ran.record.endState == .handoff(.setUnnamed(1)), "\(ran.report)")
        #expect(ran.record.endState?.stop == .formRefused && ran.record.footprint?.reached == .beforeTheLastStep)
    }

    @Test("Orchestrator: a fact of the site's record whose name nobody could see ends the run before the phone is asked, and the report says why")
    func orchestratorStopsAtANamelessFact() async throws {
        let ran = try await Self.start([]) { $0.site.commitment.append(KitFactSpec("\u{2060}", from: "service.price", origin: .site)) }
        defer { try? FileManager.default.removeItem(at: ran.out) }
        #expect(ran.seen.requests.isEmpty && ran.report.contains("named no commitment to show the person"), "\(ran.report)")
        // It stopped as it should, so no check fails for it: the provider was gone by then, and the log says so.
        let log = try HandoffLog.read(ran.out.appending(path: "handoff.jsonl"))
        #expect(log.map(\.stage) == [.signal, .sealed, .providerGone, .end] && Checks.handoffOrder(log).passed)
        #expect(!AgentRunTests.unexpected(ran.report).contains { $0.contains("the handoff log runs") }, "\(AgentRunTests.unexpected(ran.report))")
        // The control: the same site without it is asked about.
        let named = try await Self.start([])
        defer { try? FileManager.default.removeItem(at: named.out) }
        #expect(named.seen.requests.count == 1, "\(named.report)")
    }

    @Test("Orchestrator: the shop's box for offers, ticked by the shop, is a line of the order the person approves")
    func orchestratorTheShopsOffers() async throws {
        // A run's own variants need a judge that sees the page; this one is the endpoint's alone.
        var shop = GroundFamily.shop
        let start = shop.start, seeing = Seeing()
        shop.start = { family, log, how in
            var ticked = how
            ticked.variant = ShopVariant.preticked.rawValue
            return try await start(family, log, ticked)
        }
        let (record, report, out) = try await AgentRunTests.run("L·–·S", authorizer: seeing) { $0.ground = Ground.standard.adding(shop) }
        defer { try? FileManager.default.removeItem(at: out) }
        #expect(seeing.requests.map { $0.commitment?.facts.last } == [Self.line(ShopVariant.offers)], "\(report)")
        #expect(record.endState == .completed(reference: "1000") && AgentRunTests.unexpected(report).isEmpty, "\(AgentRunTests.unexpected(report))")
    }
}
