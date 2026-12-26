import Facts
import Fields
import Foundation
import Handoff
@testable import Local
import MockKit
@testable import Orchestrator
import Providers
import Testing
import Wording

/// Milestone 9: a number with no unit beside a line that counts something else, where another line of the page
/// says so. "6 bottles", decided as a plain 6, and an order of "Units ordered: 6" with "Unit: Case of 12" are 72
/// bottles. Code compares the one line it's paired with, 6 with 6, and never reads the other; the page reader is
/// given both. What a run does today, not what it should: a mend changes the first test.
@MainActor
struct CountedByTheCaseTests {
    /// Says yes, and keeps each request whole.
    final class Phone: Authorizer {
        let stub = StubAuthorizer()
        var requests: [AuthorizationRequest] = []
        var choices: ReleaseChoices? { stub.choices }
        var releaseKey: Data? { stub.releaseKey }
        func choose(_ choices: ReleaseChoices) throws { try stub.choose(choices) }
        func authorize(_ request: AuthorizationRequest) async throws -> Release {
            requests.append(request)
            return try await stub.authorize(request)
        }
    }

    static let oil = "Kalamata olive oil, 500 ml", ask = "Order 6 bottles of Kalamata olive oil, 500 ml"

    /// A shop that sells the oil by the case and says so in a line of its own, put in the record as `origin`.
    static func shop(_ origin: String) -> KitSpec {
        GroundKitTests.spec(#"""
            {"commitment": [{"from": "line.name", "group": "line", "label": "Item", "origin": "chosen"}, {"from": "item.fact:pack", "group": "line", "label": "Unit", "origin": "\#(origin)"}, {"from": "line.count", "group": "line", "label": "Units ordered", "origin": "chosen"}, {"from": "line.price", "group": "line", "label": "Price each", "origin": "site"}, {"from": "lines.total", "label": "Total", "origin": "site"}], "currency": "USD", "description": "Oils. Buy or pay for something: goods, tickets, a bill, a subscription.", "fields": ["name", "shipping street-address", "postal-code", "country", "cc-number", "cc-exp"], "host": "pressing-house.threshold.test", "items": [{"facts": [{"key": "pack", "label": "Unit", "value": {"text": "Case of 12"}}], "id": "kalamata", "maxQuantity": 10, "name": "\#(oil)", "priceMinor": 10200, "summary": "Cold pressed"}], "name": "Pressing House", "pages": [{"part": "listing", "style": "cards"}, {"part": "detail"}, {"of": "items", "part": "choice"}, {"button": "Place order", "part": "review", "title": "Check out"}, {"part": "confirmation", "title": "Thank you for your order"}], "party": "Pressing House", "tagline": "Oils", "variants": []}
            """#)
    }

    /// A scripted run at the shop that orders 6 units, the ask's 6 decided as a plain count. The stand-in pairs by
    /// label, so the fact has the line's.
    static func run(_ origin: String, reader: PageReadingRunTests.Reader?) async throws -> (record: RunRecord, report: String, rule: RuleCheck?, requests: [AuthorizationRequest]) {
        let spec = shop(origin), phone = Phone()
        let family = try GroundFamily.kit(spec, expect: GroundKitTests.expect(spec, KitTarget(lines: [KitLine(item: "kalamata", quantity: 6)])))
        let facts = [WrittenFact(label: "Item", relation: .equal, type: .text, value: oil, source: "ask"), WrittenFact(label: "Units ordered", relation: .equal, type: .count, value: "6", source: "ask")]
        let (record, report, out) = try await AgentRunTests.run("L·–·S", authorizer: phone) { options in
            (options.ground, options.family, options.task) = (Ground.standard.adding(family), family.name, ask)
            options.facts = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [ask: DecidedTask(action: "buy olive oil", facts: facts)]), needs: ScriptedFactNeeds(), pairer: ScriptedPairer(), pages: reader)
        }
        defer { try? FileManager.default.removeItem(at: out) }
        return (record, report, try JSONLines<RunJudgment.Line>.read(out.appending(path: "judgment.jsonl")).compactMap(\.rule).last, phone.requests)
    }

    @Test("Without the page reader, 6 bottles hold on an order of 6 cases of 12: the phone is asked, with no mark by either line", arguments: ["site", "chosen"])
    func holdsWithoutTheReader(origin: String) async throws {
        let ran = try await Self.run(origin, reader: nil), what = Comment(rawValue: ran.report)
        #expect(ran.rule?.holds == true, what)
        let request = try #require(ran.requests.first, what), commitment = try #require(request.commitment, what)
        #expect(ran.requests.count == 1 && commitment.action == "Place order", what)
        // The sheet's lines where Apple's model wrote none that pass: what a written text holds too, each value once.
        #expect(Wording.fallback(title: "", facts: Rendering(locale: Locale(identifier: "en_US")).shown(commitment.facts)).lines
            == ["Item: \(Self.oil)", "Unit: Case of 12", "Units ordered: 6", "Price each: $102.00", "Total: $612.00"], what)
        #expect(request.undecided.isEmpty && request.noted.isEmpty && request.notHeld.isEmpty, what)
    }

    @Test("With the page reader, the same page goes to it with the whole ask and both lines, and the phone isn't asked where it says different", arguments: ["site", "chosen"])
    func goesToTheReader(origin: String) async throws {
        let reader = PageReadingRunTests.Reader(PageReading(answer: .different, line: "Unit", places: [1], instead: "single bottles"), requests: 0)
        let ran = try await Self.run(origin, reader: reader), what = Comment(rawValue: ran.report)
        #expect(ran.rule?.holds == true && ran.requests.isEmpty, what)
        let page = try #require(reader.pages.first, what)
        #expect(page.ask == Self.ask && page.lines.contains { $0.label == "Unit" && $0.value == "Case of 12" } && page.lines.contains { $0.label == "Units ordered" && $0.value == "6" }, what)
        guard case .judged(let judged)? = ran.record.endState else { Issue.record(what); return }
        #expect(judged.reason == .notAsAsked && ran.record.footprint?.unconfirmed == "Unit", what)
    }

    @Test("With the page reader on and no answer from it, the first time or the second, the same page stops as not judged and the phone isn't asked: 6 being 6 doesn't stand in for it", arguments: [true, false])
    func stopsUnread(first: Bool) async throws {
        let reader = first ? PageReadingRunTests.Reader(nil, requests: 0) : PageReadingRunTests.Reader(PageReadingRunTests.asked, nil, requests: 0)
        let ran = try await Self.run("site", reader: reader), what = Comment(rawValue: ran.report)
        #expect(ran.rule?.holds == true && ran.requests.isEmpty && reader.pages.count == (first ? 1 : 2), what)
        guard case .judged(let judged)? = ran.record.endState else { Issue.record(what); return }
        #expect(judged.reason == .notJudged, what)
    }
}
