import CleanRoom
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

    static func run(pick: Int?, local: Bool = true) async throws -> (ChoiceRecord, ScriptedChooser, out: URL) {
        let out = FileManager.default.temporaryDirectory.appending(path: "threshold-choice-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        var options = Orchestrator.Options(task: task, execution: .scripted, out: out,
                                           room: RoomManager.Settings(golden: URL(filePath: "/nowhere"), rooms: URL(filePath: "/nowhere")))
        if local {
            options.local = .scripted
            options.context = try Answering()
        }
        options.rooms = { FakeRooms(settings: $0) }
        let chooser = ScriptedChooser(pick: pick)
        return (try await ChoiceTask.run(options, chooser: chooser, authorizer: StubAuthorizer()), chooser, out)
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
