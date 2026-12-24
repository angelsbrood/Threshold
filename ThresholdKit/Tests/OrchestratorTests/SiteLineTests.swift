import Bench
import Facts
import Fields
import Foundation
import Local
import MockShop
import Outline
@testable import Orchestrator
import Providers
import Testing

/// Milestone 9, B2 (the planner, 2026-12-23): the brief's line on the site is Threshold's own, from
/// its site book, so the brief's check and the request screens set it aside, that exact line and
/// once, and the routed place's line the same way. An auction ask's run had stopped before its room
/// over the site's own name.
@Suite("The site's own line in the brief")
@MainActor
struct SiteLineTests {
    typealias NeedsByLabel = RunBriefTests.NeedsByLabel

    static func brief(_ task: String, _ decided: DecidedTask, left: Set<String>, byTaskLine: Set<String> = [], site: String?, routed: String? = nil, names: [String] = [],
                      today: Date = Date(timeIntervalSince1970: 1_800_000_000)) async throws -> RunBrief {
        let facts = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [task: decided]), chooser: ScriptedOptionChooser(),
                               needs: NeedsByLabel(unneeded: left, byTaskLine: byTaskLine), pairer: ScriptedPairer())
        let layer = LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: ScriptedJudge(), wire: nil, fixes: .chosen, facts: facts)
        return try await RunBrief.fromFacts(layer, facts, task: task, notes: [], entries: [], names: names, register: .general, site: site, routed: routed, today: today)
    }

    static let task = "Bid on the walnut desk at Alder Auctions for Rowan, after the evening viewings"
    static let site = "Alder Auctions: furniture lots, with evening viewings"
    static func alder(_ action: String = "Bid on the walnut desk", names: [String] = [], routed: String? = nil) async throws -> RunBrief {
        let written = [WrittenFact(label: "Site", relation: .equal, type: .party, value: "Alder Auctions"),
                       WrittenFact(label: "Viewing", relation: .equal, type: .text, value: "evening viewings"),
                       WrittenFact(label: "Recipient", relation: .equal, type: .party, value: "Rowan"),
                       WrittenFact(label: "Lot", relation: .equal, type: .text, value: "walnut desk")]
        return try await brief(task, DecidedTask(action: action, facts: written), left: ["Site", "Viewing", "Recipient"], site: site, routed: routed, names: names)
    }

    func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "threshold-site-line-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test("A left-out fact whose words are in the site's own line doesn't refuse the brief, and the request that carries the line goes; a name the draw kept back and a condition's word are the same; a profile value there still refuses it")
    func setAside() async throws {
        let brief = try await Self.alder(), line = FactBrief.siteLine(Self.site)
        #expect(brief.brief.text.contains("\n\(line.line)\n") && brief.brief.dropped == ["Alder Auctions", "evening viewings", "Rowan"])
        #expect(brief.refusal == nil && brief.leftOutHeld.isEmpty)
        // The screens set the line's words aside too, or they'd stop the request that carries the brief.
        let url = RunBriefTests.startURL, screen = RunScreen(brief: brief, startURL: url)
        #expect(screen.leftOut == ["Rowan"] && screen.setAside == RunScreen.SetAside(leftOut: 2))
        let requests = try RequestLog(url: try folder().appending(path: "requests.jsonl"), tripwire: [], screen: screen.all, brief: brief.requestBrief(startURL: url))
        #expect(!requests.wouldStop(brief.requestBrief(startURL: url)) && requests.wouldStop("A lot for Rowan"))
        // Row 17 says how many were set aside when that was all of them, never that nothing was left out.
        let own = RunScreen.own(startURL: url, part: nil, bookLines: brief.bookLines, register: .general)
        #expect(RunScreen(leftOut: ["Alder Auctions"], drawn: ["Alder"], own: own).whyEmpty.hasPrefix("2 of the brief's left-out details, the draw's names and the other options' names were set aside"))
        #expect(RunScreen(leftOut: [], own: own).whyEmpty == "the brief left nothing out, and the draw kept no name back")
        #expect(try await Self.alder(names: ["Alder"]).refusal == nil)
        #expect(try await Self.alder(names: ["Walnut"]).refusal == .holdsDrawnName(1))
        func check(_ line: BookLine, _ text: String, dropped: [String] = [], conditions: [String] = []) -> RunBrief.Refusal? {
            RunBrief.check(Brief(text: text, kept: [], dropped: dropped, count: 1), bookLines: [line], names: [], conditions: conditions)?.refusal
        }
        #expect(check(line, "Task: bid.\n\(line.line)", conditions: ["furniture"]) == nil)
        #expect(check(line, "Task: bid on furniture.\n\(line.line)", conditions: ["furniture"]) == .holdsCondition(1))
        let value = try #require(SyntheticProfile.canaries.first), holding = FactBrief.siteLine("Alder Auctions: \(value)")
        #expect(check(holding, "Task: bid.\n\(holding.line)") == .holdsProfileValue, "the profile's values are looked for in all of the brief")
        // Only what the site book gave comes off: the label before it is still read.
        #expect(check(line, "Task: bid.\n\(line.line)", dropped: ["the site"]) == .holdsLeftOut(1))
    }

    @Test("The report counts what was set aside, and a refused run keeps what the needs judge said of each fact, by label and type: no value in either")
    func whatIsKept() async throws {
        let room = RoomCheck(out: try folder(), tag: "run", host: DemoShop.host)
        try await Self.alder().report(room)
        let report = RunBriefTests.lines(room)
        #expect(report.contains("2 of the details the brief left out are in the site book's own lines, the site's and the routed place's, which nothing"), "\(report)")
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

        func labels(_ need: String) -> Set<String> { Set(facts.filter { $0.need == need }.map(\.label)) }
        var written: DecidedTask {
            DecidedTask(action: action, facts: facts.map { WrittenFact(label: $0.label, relation: .equal, type: $0.type == "party" ? .party : .text, value: $0.value) })
        }
    }
    static func twelve() throws -> [Ask] {
        try JSONDecoder().decode([Ask].self, from: Data(contentsOf: ScenarioRoomTests.eval.appending(path: "details/site-line-asks.json")))
    }

    @Test("The routed place's line is the site book's too: a left-out detail in it alone doesn't refuse the brief; in a second copy of it, an altered one, or a line the ask gave, it does")
    func theRoutedPlace() async throws {
        // The writer wrote the place as text, so no decided party names it and the routed one is added.
        let task = "Book the panes washed at Sillwater's yard", place = "Sillwater's yard"
        let written = [WrittenFact(label: "Yard", relation: .equal, type: .text, value: place), WrittenFact(label: "Panes", relation: .equal, type: .text, value: "panes")]
        let brief = try await Self.brief(task, DecidedTask(action: "Book the panes washed", facts: written), left: ["Yard"], site: "Sillwater: panes washed", routed: place)
        let line = "Place: \(place)", text = brief.brief.text
        #expect(text.contains("\n\(line)\n") && brief.brief.dropped == [place] && brief.bookLines.map(\.line) == ["The site: Sillwater: panes washed", line])
        #expect(brief.refusal == nil && brief.leftOutHeld.isEmpty && brief.bookNote != nil)
        #expect(RunScreen(brief: brief, startURL: nil).setAside.leftOut == 1)
        for planted in [text + "\n" + line, text.replacingOccurrences(of: line, with: line + "."), text + "\nWhere: \(place)", "Task: \(place).\n" + text] {
            #expect(RunBrief.check(Brief(text: planted, kept: [], dropped: [place], count: 1), bookLines: brief.bookLines, names: [], conditions: [], fixes: brief.checks)?.refusal == .holdsLeftOut(1))
        }
        // A line whose words are the ask's own, though it reads the same, is no line of the book's: a
        // word of it that's left out refuses the brief.
        func asked(_ said: String) async throws -> RunBrief {
            try await Self.brief(task, DecidedTask(action: "Book the panes washed", facts: [WrittenFact(label: "Place", relation: .equal, type: .text, value: said)] + written), left: ["Yard"],
                                 site: "Sillwater: panes washed")
        }
        let longer = try await asked("washed at Sillwater's yard")
        #expect(longer.bookLines.count == 1 && longer.refusal == .holdsLeftOut(1) && longer.leftOutHeld == ["Yard (text), in Place's line"], "\(longer.leftOutHeld)")
        // The whole of it, written twice, isn't left out: the person's own line says it (the planner, 2026-12-23).
        let same = try await asked(place)
        #expect(same.bookLines.count == 1 && same.refusal == nil && same.brief.dropped.isEmpty && same.brief.text.contains("\n\(line)\n"), "\(same.leftOutHeld)")
    }

    @Test("A word only the site book's lines bring, and that the brief left out, that a name kept back or a condition holds, is off the outline's list; a word another line brings, or that nobody said, stays")
    func offTheOutline() async throws {
        let brief = try await Self.alder()
        #expect(brief.offTheOutline == ["alder", "auctions", "evening", "viewings"], "\(brief.offTheOutline)")
        let list = OutlineOptions(list: .run).wordList(brief: brief.providerText, keepingOff: brief.offTheOutline)
        #expect(["alder", "viewings"].allSatisfy { list.number($0) == nil } && ["furniture", "walnut"].allSatisfy { list.number($0) != nil })
        // Said in the task line too, the agent has it from the person's own words: that brief stops anyway.
        #expect(try await Self.alder("Bid at the evening viewings").offTheOutline == ["alder", "auctions"])
        #expect(try await Self.alder(names: ["Furniture House"]).offTheOutline.contains("furniture"))
        var noted = brief
        noted.conditions = ["lots"]
        #expect(noted.offTheOutline.contains("lots"))
        // In another form, as the check reads it: a word nothing else keeps off.
        noted.conditions = ["furnitures"]
        #expect(!brief.offTheOutline.contains("furniture") && noted.offTheOutline.contains("furniture"))
        // Interface words stay whatever is named: they say nothing the site book brought.
        #expect(WordList.run(brief: "", without: ["book"]).number("book") == WordList.interface.number("book"))
    }

    @Test("The 12 recorded asks whose left-out detail is in their site's line all go on, the routed place's line with it; with that detail in any other line too, or a second or altered copy of the book's, every one still stops")
    func theTwelveAsks() async throws {
        let asks = try Self.twelve()
        #expect(asks.count == 12)
        let ending = Register.general.checks.closing.trimmingCharacters(in: .whitespaces)
        for ask in asks {
            let scenario = ScenarioRoomTests.scenario(ask.id), site = "\(scenario.file.site.name): \(scenario.file.site.tagline)", line = FactBrief.siteLine(site).line
            let brief = try await Self.brief(scenario.ask.ask, ask.written, left: ask.labels("left"), byTaskLine: ask.labels("task line"),
                                             site: site, routed: scenario.file.site.routedParty, today: try #require(ScenarioCheck.today(scenario)))
            #expect(brief.refusal == nil && brief.bookNote != nil, "\(ask.id): \(brief.leftOutHeld)")
            let book = brief.bookLines.map(\.text).joined(separator: "\n"), inLine = brief.screen.filter { Phrase.forms($0, in: book) }
            var before = brief
            before.bookLines = []
            #expect(!inLine.isEmpty && before.refusal == .holdsLeftOut(inLine.count), "\(ask.id): refused as the check was")
            let text = brief.brief.text
            for detail in inLine {
                let plants = ["the task line": "Task: \(detail).\n" + text, "the question": text + "\nWhat to find out: \(detail)", "a needed fact's line": text + "\nWhere: \(detail)",
                              "the ending": text.replacingOccurrences(of: ending, with: "\(ending) \(detail)"), "a second copy": text + "\n" + line,
                              "one altered at its end": text.replacingOccurrences(of: line, with: line + "."),
                              "one under another label": text.replacingOccurrences(of: line, with: "Site: " + site)]
                for (place, planted) in plants {
                    let check = RunBrief.check(Brief(text: planted, kept: [], dropped: [detail], count: 1), bookLines: brief.bookLines, names: [], conditions: [], fixes: brief.checks)
                    #expect(planted != text && check?.refusal == .holdsLeftOut(1), "\(ask.id): \(place)")
                }
            }
        }
    }

    @Test("A form's question that names a condition stops the brief, though the site asks everyone: its answer, a plain yes, would tell the condition and hold none of the note's words")
    func aQuestionNamingACondition() {
        let task = "Book Agnes on the pottery course", conditions = Condition.words(notes: ["[health] Agnes uses a wheelchair, so stairs are out for her"], task: task)
        func refusal(_ line: String) -> RunBrief.Refusal? { RunBrief.check(Brief(text: "Task: Book one place.\n" + line), names: [], conditions: conditions, task: task)?.refusal }
        #expect(refusal("Do you use a wheelchair?: Yes") == .holdsCondition(1))
        #expect(refusal("Yes") == nil)
    }
}
