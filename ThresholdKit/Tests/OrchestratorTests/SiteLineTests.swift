import Bench
import Facts
import Fields
import Foundation
import Local
import MockShop
@testable import Orchestrator
import Providers
import Testing

/// Milestone 9, B2 (the planner, 2026-12-23): the brief's line on the site is Threshold's own, from
/// its site book, so the brief's check and the request screens set it aside, that exact line and
/// once. An auction ask's run had stopped before its room over the site's own name.
@Suite("The site's own line in the brief")
@MainActor
struct SiteLineTests {
    typealias NeedsByLabel = RunBriefTests.NeedsByLabel

    static func brief(_ task: String, _ decided: DecidedTask, left: Set<String>, byTaskLine: Set<String> = [], site: String?, names: [String] = [],
                      today: Date = Date(timeIntervalSince1970: 1_800_000_000)) async throws -> RunBrief {
        let facts = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [task: decided]), chooser: ScriptedOptionChooser(),
                               needs: NeedsByLabel(unneeded: left, byTaskLine: byTaskLine), pairer: ScriptedPairer())
        let layer = LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: ScriptedJudge(), wire: nil, fixes: .chosen, facts: facts)
        return try await RunBrief.fromFacts(layer, facts, task: task, notes: [], entries: [], names: names, register: .general, site: site, today: today)
    }

    static let task = "Bid on the walnut desk at Alder Auctions for Rowan, after the evening viewings"
    static let site = "Alder Auctions: furniture lots, with evening viewings"
    static func alder(_ action: String = "Bid on the walnut desk", names: [String] = []) async throws -> RunBrief {
        let written = [WrittenFact(label: "Site", relation: .equal, type: .party, value: "Alder Auctions"),
                       WrittenFact(label: "Viewing", relation: .equal, type: .text, value: "evening viewings"),
                       WrittenFact(label: "Recipient", relation: .equal, type: .party, value: "Rowan"),
                       WrittenFact(label: "Lot", relation: .equal, type: .text, value: "walnut desk")]
        return try await brief(task, DecidedTask(action: action, facts: written), left: ["Site", "Viewing", "Recipient"], site: site, names: names)
    }

    func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "threshold-site-line-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test("A left-out fact whose words are in the site's own line doesn't refuse the brief, and the request that carries the line goes; a name the draw kept back and a condition's word are the same; a profile value there still refuses it")
    func setAside() async throws {
        let brief = try await Self.alder(), line = FactBrief.siteLine(Self.site)
        #expect(brief.brief.text.contains("\n\(line)\n") && brief.brief.dropped == ["Alder Auctions", "evening viewings", "Rowan"])
        #expect(brief.refusal == nil && brief.leftOutHeld.isEmpty)
        // The screens set the line's words aside too, or they'd stop the request that carries the brief.
        let url = RunBriefTests.startURL, screen = RunScreen(brief: brief, startURL: url)
        #expect(screen.leftOut == ["Rowan"] && screen.setAside == RunScreen.SetAside(leftOut: 2))
        let requests = try RequestLog(url: try folder().appending(path: "requests.jsonl"), tripwire: [], screen: screen.all, brief: brief.requestBrief(startURL: url))
        #expect(!requests.wouldStop(brief.requestBrief(startURL: url)) && requests.wouldStop("A lot for Rowan"))
        #expect(try await Self.alder(names: ["Alder"]).refusal == nil)
        #expect(try await Self.alder(names: ["Walnut"]).refusal == .holdsDrawnName(1))
        func check(_ line: String, _ text: String, dropped: [String] = [], conditions: [String] = []) -> RunBrief.Refusal? {
            RunBrief.check(Brief(text: text, kept: [], dropped: dropped, count: 1), siteLine: line, names: [], conditions: conditions)?.refusal
        }
        #expect(check(line, "Task: bid.\n\(line)", conditions: ["furniture"]) == nil)
        #expect(check(line, "Task: bid on furniture.\n\(line)", conditions: ["furniture"]) == .holdsCondition(1))
        let value = try #require(SyntheticProfile.canaries.first), holding = FactBrief.siteLine("Alder Auctions: \(value)")
        #expect(check(holding, "Task: bid.\n\(holding)") == .holdsProfileValue, "the profile's values are looked for in all of the brief")
        // The lines on either side stay apart: no words match across them once it's set aside.
        #expect(check(line, "Task: bid on the walnut.\n\(line)\ndesk: one", dropped: ["walnut desk"]) == nil)
    }

    @Test("The report counts what was set aside, and a refused run keeps what the needs judge said of each fact, by label and type: no value in either")
    func whatIsKept() async throws {
        let room = RoomCheck(out: try folder(), tag: "run", host: DemoShop.host)
        try await Self.alder().report(room)
        let report = RunBriefTests.lines(room)
        #expect(report.contains("2 of the details the brief left out are in the site's own line, which the site book gives"), "\(report)")
        let refused = try await Self.alder("Bid at Alder Auctions")
        #expect(refused.refusal == .holdsLeftOut(1) && refused.leftOutHeld == ["Site (party), in the task line"])
        let kept = refused.refusedNotes
        #expect(kept.contains("a left-out fact the brief held: Site (party), in the task line") && kept.contains { $0.hasPrefix("2 of the details") })
        #expect(kept.contains("the needs judge: Site (party): a line 0.00, the task line 0.00, left out 1.00"))
        #expect(kept.contains("the needs judge: Lot (text): a line 1.00, the task line 0.00, left out 0.00") && kept.count == 6, "\(kept)")
        #expect(["Alder", "Rowan", "walnut"].allSatisfy { !(report + kept.joined()).contains($0) })
    }

    /// Of the 87 development asks with recorded facts, one of the 12 whose left-out detail is in
    /// its site's line and not in the task line.
    struct Ask: Decodable {
        struct Said: Decodable { var label: String, type: String, value: String, need: String }
        var id: String, action: String?, facts: [Said]
    }

    @Test("The 12 recorded asks whose left-out detail is in their site's line all go on; with that detail in any other line too, or a second or altered copy of the site's, every one still stops")
    func theTwelveAsks() async throws {
        let asks = try JSONDecoder().decode([Ask].self, from: Data(contentsOf: ScenarioRoomTests.eval.appending(path: "details/site-line-asks.json")))
        #expect(asks.count == 12)
        let ending = Register.general.checks.closing.trimmingCharacters(in: .whitespaces)
        for ask in asks {
            let scenario = ScenarioRoomTests.scenario(ask.id), site = "\(scenario.file.site.name): \(scenario.file.site.tagline)", line = FactBrief.siteLine(site)
            func labels(_ need: String) -> Set<String> { Set(ask.facts.filter { $0.need == need }.map(\.label)) }
            let written = ask.facts.map { WrittenFact(label: $0.label, relation: .equal, type: $0.type == "party" ? .party : .text, value: $0.value) }
            let brief = try await Self.brief(scenario.ask.ask, DecidedTask(action: ask.action, facts: written), left: labels("left"), byTaskLine: labels("task line"),
                                             site: site, today: try #require(ScenarioCheck.today(scenario)))
            #expect(brief.refusal == nil && brief.siteNote != nil, "\(ask.id): \(brief.leftOutHeld)")
            let inLine = brief.screen.filter { Phrase.forms($0, in: site) }
            var before = brief
            before.siteLine = nil
            #expect(!inLine.isEmpty && before.refusal == .holdsLeftOut(inLine.count), "\(ask.id): refused as the check was")
            let text = brief.brief.text
            for detail in inLine {
                let plants = ["the task line": "Task: \(detail).\n" + text, "the question": text + "\nWhat to find out: \(detail)", "a needed fact's line": text + "\nWhere: \(detail)",
                              "the ending": text.replacingOccurrences(of: ending, with: "\(ending) \(detail)"), "a second copy": text + "\n" + line,
                              "one altered at its end": text.replacingOccurrences(of: line, with: line + "."),
                              "one under another label": text.replacingOccurrences(of: line, with: "Site: " + site)]
                for (place, planted) in plants {
                    let check = RunBrief.check(Brief(text: planted, kept: [], dropped: [detail], count: 1), siteLine: line, names: [], conditions: [], fixes: brief.checks)
                    #expect(planted != text && check?.refusal == .holdsLeftOut(1), "\(ask.id): \(place)")
                }
            }
        }
    }
}
