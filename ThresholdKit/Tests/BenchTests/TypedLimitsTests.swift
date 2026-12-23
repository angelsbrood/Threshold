import Facts
import Foundation
@testable import Local
import MockKit
import Orchestrator
import Testing

/// Milestone 9, B3 (the planner, 2026-12-23): an amount typed under a limit must be the limit's
/// own number. The pages of `Eval/pages/typed-limits.json`, their labels committed before the code
/// that reads them: 28 on five of the kit's sites, money, a count and months, at most and at least.
@Suite("An amount typed under a limit")
struct TypedLimitsTests {
    struct Page: Decodable, Sendable, CustomTestStringConvertible {
        var id: String
        var arm: String
        /// The label: whether the rule should hold.
        var stands: Bool
        var site: String
        /// The held fact the limit is about.
        var typed: String
        var decided: [DecidedFact]
        var held: [Fact]
        /// What the site's record says of each held fact, as a run gives it to the judge.
        var about: [[String]]?
        var testDescription: String { id }
    }

    struct SiteFile: Decodable {
        var today: String
        var site: KitSpec
    }

    /// Pairs each decided fact as the page says: the item first, the limit with the fact it's
    /// about, the place with the party, and any other amount with the one of its type.
    struct AsLabeled: Pairer {
        let typed: String
        let name = "as labeled"
        func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] {
            decided.enumerated().map { place, fact in
                guard case .held(let value) = fact.values[0] else { return [] }
                let index: Int? = switch place {
                case 0: 0
                case 1: held.firstIndex { $0.label == typed }
                default: held.firstIndex { $0.value.type == value.type }
                }
                return (0...held.count).map { $0 == (index ?? held.count) ? 1 : 0 }
            }
        }

        func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] { pairs.map { _ in 0 } }
    }

    static let pages: [Page] = try! JSONDecoder().decode([Page].self, from: Data(contentsOf: evalRoot.appending(path: "pages/typed-limits.json")))

    static func check(_ page: Page, picked: Set<Int> = []) async throws -> RuleCheck {
        try await RuleCheck.check(page.decided, needed: Set(page.decided.indices), held: page.held, picked: picked, pairer: AsLabeled(typed: page.typed))
    }

    @Test("The rule holds on every page its label says it should, and on no other", arguments: pages)
    func asLabeled(_ page: Page) async throws {
        let check = try await Self.check(page)
        #expect(check.pairs.allSatisfy { $0.held != nil }, "every decided fact is paired, so the amount decides")
        #expect(check.holds == page.stands, "\(String(describing: check.failure))")
        // A stop is the limit's own, by its label; "at most" is said only where the amount is over it.
        if !page.stands { #expect(check.failedRelation(page.decided)?.label == page.decided[1].label) }
        let relation = check.failedRelation(page.decided)?.relation
        switch page.arm {
        case "above" where page.decided[1].relation == .atMost, "site-set-over": #expect(relation == .atMost)
        case "below" where page.decided[1].relation == .atLeast: #expect(relation == .atLeast)
        case "above", "below", "exact-missed": #expect(relation == .equal, "within the limit but not at it")
        default: break
        }
    }

    @Test("Each page holds what the site's own record would, by a walk that types that amount", arguments: pages)
    func asTheSiteHoldsIt(_ page: Page) async throws {
        let folders = ["scenarios", "originals", "outlined", "examples"].map { evalRoot.appending(path: "\($0)/\(page.site).json") }
        let url = try #require(folders.first { FileManager.default.fileExists(atPath: $0.path) })
        let file = try JSONDecoder().decode(SiteFile.self, from: Data(contentsOf: url))
        let folder = FileManager.default.temporaryDirectory.appending(path: "TypedLimitsTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let expect = [KitExpected(page.held[0].label, page.held[0].value)] + page.held.filter { $0.origin == .entered }.map { KitExpected($0.label, $0.value) }
        let calendar = KitCalendar(today: try Date(file.today + "T20:00:00Z", strategy: .iso8601), timeZone: try #require(TimeZone(identifier: "America/Los_Angeles")))
        let run = try await KitSelfCheck.run(file.site, expect: expect, commit: false, folder: folder, today: calendar.today, timeZone: calendar.timeZone)
        #expect(run.problems.isEmpty, "\(run.problems)")
        #expect(try #require(run.signalled).facts == page.held)
        #expect(page.about == file.site.about(page.held, calendar: calendar))
    }

    @Test("The kit's own expected facts read a typed amount as the rule does, so a run's success and its stop can't disagree")
    func theKitAgrees() throws {
        for page in Self.pages {
            let limit = page.decided[1], held = try #require(page.held.first { $0.label == page.typed })
            let expected = KitExpected(page.typed, try #require(KitExpected.Relation(rawValue: limit.relation.rawValue)), limit.values)
            #expect(expected.holds(held) == page.stands, "\(page.id)")
        }
    }

    @Test("An amount the person picked on the phone may be any within the limit: the person gave it", arguments: pages.filter { $0.decided[1].relation != .equal })
    func thePersonsOwn(_ page: Page) async throws {
        let index = try #require(page.held.firstIndex { $0.label == page.typed })
        let within = Rule.check(page.decided[1], against: page.held[index].value) == .holds
        #expect(try await Self.check(page, picked: [index]).holds == within)
    }
}
