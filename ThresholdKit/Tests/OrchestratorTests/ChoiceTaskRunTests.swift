import CleanRoom
import Fields
import Foundation
import Handoff
import Link
import Local
@testable import Orchestrator
import Providers
import Testing

/// Milestone 7, A5: a researcher, a choice and a buyer in the fake room. The researcher puts the
/// three white tees forward from their own pages, the stand-in chooser picks one, and the buyer
/// buys it in a fresh room. Every test here runs `Orchestrator.run`, whose scans plant their
/// controls in Threshold's folder, so each one's name starts with "orchestrator".
@Suite("A split task in the fake room (milestone 7, A5)", .serialized)
@MainActor
struct ChoiceTaskRunTests {
    static let task = "Buy a white t-shirt under $30, size M"

    static func run(pick: Int?, local: Bool = true, ledger: URL? = nil, listing: Bool = false,
                    authorizer: any Authorizer = StubAuthorizer()) async throws -> (ChoiceRecord, ScriptedChooser, out: URL) {
        let out = FileManager.default.temporaryDirectory.appending(path: "threshold-choice-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        var options = Orchestrator.Options(task: task, execution: .scripted, out: out,
                                           room: RoomManager.Settings(golden: URL(filePath: "/nowhere"), rooms: URL(filePath: "/nowhere")))
        if local {
            options.local = .scripted
            options.context = try Answering()
        }
        options.rooms = { FakeRooms(settings: $0) }
        options.ledger = ledger
        options.listing = listing
        let chooser = ScriptedChooser(pick: pick)
        return (try await ChoiceTask.run(options, chooser: chooser, authorizer: authorizer), chooser, out)
    }

    static func report(_ folder: URL) -> String {
        (try? String(contentsOf: folder.appending(path: "report.txt"), encoding: .utf8)) ?? ""
    }

    @Test("Orchestrator: the researcher puts three options forward from the shop's records, the person picks the second, and the buyer buys it alone in a fresh room")
    func orchestratorResearchesChoosesAndBuys() async throws {
        let (record, chooser, out) = try await Self.run(pick: 1)
        defer { try? FileManager.default.removeItem(at: out) }
        let researched = Self.report(out.appending(path: "researcher")), bought = Self.report(out.appending(path: "buyer"))
        #expect(record.researcher.endState == .proposed(3), "\(researched)")
        #expect(AgentRunTests.unexpected(researched).isEmpty, "\(AgentRunTests.unexpected(researched))")
        #expect(chooser.asked.first?.map(\.id) == ["plain-white-t-shirt", "white-graphic-t-shirt", "white-long-sleeve-tee"])
        #expect(chooser.asked.first?.allSatisfy { $0.host == DemoShop.host && $0.priceCents != nil } == true)
        #expect(record.pick?.id == "white-graphic-t-shirt")
        #expect(record.buyer?.endState == .completed(reference: "1000", kind: .order), "\(bought)")
        #expect(AgentRunTests.unexpected(bought).isEmpty, "\(AgentRunTests.unexpected(bought))")
        #expect(record.passed)
        for line in [
            "the researcher put forward 3 options, each read from the shop endpoint's own record of its page",
            "PASS the researcher added nothing to a cart",
            "no signal: the researcher puts options forward and ends before any commitment",
            "with options put forward, before any commitment",
        ] {
            #expect(researched.contains(line), "the researcher's report has no \"\(line)\"")
        }
        // The buyer's brief carries the pick, its requests screen for the other two, and the order is the pick.
        #expect(bought.contains("and the other options' 2 names, stopped none"), "\(bought)")
        let briefs = try RequestLog.read(out.appending(path: "buyer/requests.jsonl"))
        #expect(!briefs.isEmpty && briefs.allSatisfy { $0.carriesBrief == true })
        let buyer = try #require(record.buyer?.footprint?.agents.first?.brief)
        #expect(buyer.contains("the person chose White graphic t-shirt at $24.00") && !buyer.contains("Plain white t-shirt") && !buyer.contains("long-sleeve"))
        #expect(buyer.contains("The browser is already open at http://\(DemoShop.host)/product/white-graphic-t-shirt."))
        let researcher = try #require(record.researcher.footprint?.agents.first?.brief)
        #expect(researcher.contains("Your part: find up to 3 options"))
        // One card: both parts' agents, titled, and the choice by counts.
        let footprint = try #require(record.footprint)
        #expect(footprint.agents.map(\.role) == ["researcher", "buyer"] && footprint.checksPassed)
        #expect(footprint.choice == Footprint.Choice(shown: 3, dropped: 0, topPriceCents: 2600, picked: true))
    }

    @Test("Orchestrator: the split task is one line in the ledger, the account and the host merged across both rooms; on one host the rule breaks, so the card says nothing of it")
    func orchestratorLedgersTheSplitTask() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "threshold-ledger-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let ledger = folder.appending(path: "ledger.jsonl")
        let (record, _, out) = try await Self.run(pick: 1, ledger: ledger)
        defer { try? FileManager.default.removeItem(at: out) }
        let entries = try DisclosureLedger(url: ledger).entries()
        #expect(entries.count == 1, "the parts don't record themselves")
        let entry = try #require(entries.first)
        let account = try #require(entry.parties.first { $0.kind == .account })
        #expect(account.name == "scripted" && account.roles == ["researcher", "buyer"] && account.options == ["plain-white-t-shirt", "white-graphic-t-shirt", "white-long-sleeve-tee"])
        #expect(account.classes == [.brief, .browsing, .options] && account.fields.isEmpty)
        let shop = try #require(entry.parties.first { $0.kind == .host })
        // The researcher opened the start page and the other two options on the seller itself.
        #expect(shop.name == DemoShop.host && shop.ordered == ["white-graphic-t-shirt"] && shop.products["white-graphic-t-shirt"] == 2 && shop.lookedAt == 3)
        #expect(shop.classes.isSuperset(of: [.identity, .browsing]) && account.sealedBeforeRelease == true)
        #expect(entry.inside == ["the local layer (orchestration)"])
        let lines = try String(contentsOf: out.appending(path: "ledger.txt"), encoding: .utf8)
        #expect(lines.contains("the ledger's rule address-and-browsing: broken: host \(DemoShop.host) in this task"), "\(lines)")
        #expect(lines.contains("PASS the ledger's control") && lines.contains("PASS the ledger (ledger.jsonl) holds no released value"), "\(lines)")
        #expect(record.held == [] && record.footprint?.held == [] && record.ledgerPassed && record.passed)
    }

    @Test("Orchestrator: on the listing, the researcher's room reaches the listing alone and the buyer's the shop from the pick's page, so no host learns both what was looked at and the address: the rule holds, and the card says so (A6's second host)")
    func orchestratorComparesOnTheListing() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "threshold-ledger-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let ledger = folder.appending(path: "ledger.jsonl")
        let (record, chooser, out) = try await Self.run(pick: 1, ledger: ledger, listing: true)
        defer { try? FileManager.default.removeItem(at: out) }
        let researched = Self.report(out.appending(path: "researcher")), bought = Self.report(out.appending(path: "buyer"))
        #expect(record.researcher.endState == .proposed(3), "\(researched)")
        #expect(AgentRunTests.unexpected(researched).isEmpty, "\(AgentRunTests.unexpected(researched))")
        #expect(researched.contains("the researcher put forward 3 options, each read from the list endpoint's own record of its page"), "\(researched)")
        #expect(chooser.asked.first?.map(\.id) == Listing.spec.items.map(\.id))
        #expect(chooser.asked.first?.allSatisfy { $0.host == DemoShop.host } == true, "each option where it's had, not the listing")
        #expect(record.pick?.id == "white-graphic-t-shirt")
        #expect(record.buyer?.endState == .completed(reference: "1000", kind: .order), "\(bought)")
        #expect(AgentRunTests.unexpected(bought).isEmpty, "\(AgentRunTests.unexpected(bought))")
        let buyer = try #require(record.buyer?.footprint?.agents.first?.brief)
        #expect(buyer.contains("The browser is already open at http://\(DemoShop.host)/product/white-graphic-t-shirt."))
        // The listing learned what was looked at; the shop the address, and only the order's own pages.
        let entry = try #require(try DisclosureLedger(url: ledger).entries().first)
        let listing = try #require(entry.parties.first { $0.kind == .host && $0.name == Listing.host })
        let shop = try #require(entry.parties.first { $0.kind == .host && $0.name == DemoShop.host })
        #expect(listing.classes == [.browsing] && listing.fields.isEmpty)
        #expect(shop.classes.contains(.identity) && !shop.classes.contains(.browsing) && shop.lookedAt == 0 && shop.ordered == ["white-graphic-t-shirt"])
        let lines = try String(contentsOf: out.appending(path: "ledger.txt"), encoding: .utf8)
        #expect(lines.contains("the ledger's rule address-and-browsing: held"), "\(lines)")
        #expect(record.held == ["address-and-browsing"] && record.footprint?.held == ["address-and-browsing"] && record.ledgerPassed && record.passed)
    }

    /// The person, declining at Face ID: nothing is released.
    final class Declining: Authorizer {
        struct Declined: Error {}
        var answerable: Set<AutofillField> { SyntheticProfile.fields }
        func authorize(_ request: AuthorizationRequest) async throws -> Release { throw Declined() }
    }

    @Test("Orchestrator: a buyer whose release the person declined released nothing, yet the pick's page is still the order's own, not browsing (A6)")
    func orchestratorCountsThePickWithoutARelease() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "threshold-ledger-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let ledger = folder.appending(path: "ledger.jsonl")
        let (record, _, out) = try await Self.run(pick: 1, ledger: ledger, listing: true, authorizer: Declining())
        defer { try? FileManager.default.removeItem(at: out) }
        #expect(record.buyer?.footprint?.releases.isEmpty == true, "the person declined, so nothing was released")
        let entry = try #require(try DisclosureLedger(url: ledger).entries().first)
        let shop = try #require(entry.parties.first { $0.kind == .host && $0.name == DemoShop.host })
        #expect(shop.fields.isEmpty && shop.ordered == ["white-graphic-t-shirt"] && shop.lookedAt == 0, "the pick counts as the order's even with nothing released")
    }

    @Test("Orchestrator: when the person doesn't choose, no buyer runs, and nothing is bought")
    func orchestratorStopsWhenNoneIsChosen() async throws {
        let (record, chooser, out) = try await Self.run(pick: nil)
        defer { try? FileManager.default.removeItem(at: out) }
        #expect(record.researcher.endState == .proposed(3) && chooser.asked.count == 1)
        #expect(record.pick == nil && record.buyer == nil && !record.passed)
        #expect(!FileManager.default.fileExists(atPath: out.appending(path: "buyer").path()))
        #expect(record.footprint?.choice?.picked == false)
    }

    @Test("Orchestrator: without the local layer, the parts still run end to end, the researcher's task as typed with its part")
    func orchestratorSplitsWithoutTheLayer() async throws {
        let (record, _, out) = try await Self.run(pick: 0, local: false)
        defer { try? FileManager.default.removeItem(at: out) }
        let researched = Self.report(out.appending(path: "researcher"))
        #expect(record.researcher.endState == .proposed(3), "\(researched)")
        #expect(researched.contains("the run ended as the standard shop expects: with options put forward"))
        #expect(record.buyer?.endState == .completed(reference: "1000", kind: .order))
    }
}
