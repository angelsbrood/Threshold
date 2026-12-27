import Bench
import Fields
import Foundation
import Local
import MockKit
import Outlined
import Synchronization
import Testing
@testable import Orchestrator

/// The second yes in a run (`BriefFix.secondYes`; milestone 9): what the judge of a page's pick is told, and what follows its no.
@MainActor
struct SecondYesRunTests {
    /// Picks the first option it's given, from the ask.
    struct First: OptionChooser {
        let name = "first"
        func answer(to label: String, ask: String, others: [String], facts: [String]) async throws -> OptionChoice { OptionChoice(options: facts.map { _ in 0 }, none: 1) }
        func choose(_ request: OptionRequest) async throws -> SourcedChoice {
            SourcedChoice(scores: OptionChoice(options: request.options.indices.map { $0 == 0 ? 0.9 : 0.01 }, none: 0.05),
                          sources: (0..<(1 + request.notes.count + request.facts.count)).map { $0 == 0 ? 0.9 : 0.01 }, unsourced: 0.05)
        }
    }

    /// Says yes to the places in `yes`, names `instead` for any other, and keeps what it was given.
    final class Judge: OptionJudge {
        let name = "judge"
        private let yes: Set<Int>, instead: Int?
        private let kept = Mutex<[OptionRequest]>([])
        var requests: [OptionRequest] { kept.withLock { $0 } }
        init(_ yes: Set<Int>, instead: Int? = nil) { (self.yes, self.instead) = (yes, instead) }
        func judge(_ place: Int, of request: OptionRequest, today: Date, calendar: Calendar) async throws -> OptionJudgment {
            kept.withLock { $0.append(request) }
            return yes.contains(place) ? OptionJudgment(word: .yes) : OptionJudgment(word: .no, instead: instead)
        }
    }

    static func chooser(_ judge: Judge) -> SecondYesChooser { SecondYesChooser(First(), judge: judge, today: RunHomeNotesTests.today, calendar: Calendar(identifier: .gregorian), notesToo: true) }

    @Test("A page's judge is told every option there, those code left out too, with what the site's records say of each; a no leaves the pick out, and one left out never comes in")
    func onAPage() async throws {
        let choice = OutlineHandlers.Choice(kind: .choice, options: ["Early", "Late", "Night"], whens: [nil, nil, nil], heading: "Shifts")
        func pick(_ judge: Judge, among places: [Int]) async throws -> (pick: OutlineHandlers.Pick?, seconds: [SecondYes]) {
            let run = RunChooser((Self.chooser(judge), nil))
            run.says = { $0.options.map { "\($0) shift" } }
            return (try await OutlineHandlers.pick(among: places, of: choice, by: { try await run.pick(ask: "Swap my late", $0) }), run.seconds)
        }
        let no = Judge([0], instead: 0), (none, seconds) = try await pick(no, among: [1])
        #expect(none == nil && seconds.map(\.picked) == [nil] && no.requests.count == 1)
        #expect(no.requests[0].options == ["Late"] && no.requests[0].offered == OptionRequest.Offered(options: choice.options, places: [1], says: ["Early shift", "Late shift", "Night shift"]))
        // The one it names is one of those left, and goes in by its place on the page.
        #expect(try await pick(Judge([2], instead: 2), among: [1, 2]).pick == OutlineHandlers.Pick(index: 2, by: .localLayer, source: .ask))
        let all = Judge([0])
        #expect(try await pick(all, among: [0, 1, 2]).pick?.index == 0 && all.requests[0].offered?.places == [0, 1, 2])
        // Left out twice over, the places are still the page's own.
        let inner = Judge([])
        let run = RunChooser((Self.chooser(inner), nil))
        _ = try await OutlineHandlers.pick(among: [1, 2], of: choice, by: { half in try await OutlineHandlers.pick(among: [1], of: half, by: { try await run.pick(ask: "Swap my late", $0) }) })
        #expect(inner.requests.first?.offered?.options == choice.options && inner.requests.first?.offered?.places == [2])
    }

    @Test("Of a site's items it hears what the site's record holds of each, never the item's own name again")
    func items() async throws {
        let scenario = try ItemPicksTests.named(), judge = Judge([0]), site = scenario.file.site
        let read = try await ItemPicksTests.read(scenario, [], Self.chooser(judge))
        #expect(read.settled == .sourced && read.item == 0)
        let offered = try #require(judge.requests.first?.offered)
        #expect(offered.options == site.items.map(\.name) && offered.says.count == site.items.count && offered.says.contains { !$0.isEmpty })
        for (item, says) in zip(site.items, offered.says) {
            for case (let label, .held(let value)) in (item.facts ?? []).map({ ($0.label, $0.value) }) where Rule.folded(value.shown) != Rule.folded(item.name) { #expect(says.contains(label), "\(item.id)") }
            #expect(!says.contains(": \(item.name);"))
        }
        #expect(try await ItemPicksTests.read(scenario, [], Self.chooser(Judge([]))).settled == .person)
    }

    @Test("In a brief from facts the judge gets the first read's own notes and no other; a pick turned down is asked on the phone, and the report says how many")
    func theBrief() async throws {
        let ask = "Book me on the ridge walk, starting from Keswick", judge = Judge([]), home = RunHomeNotesTests.home(HomeNotes(plain: RunHomeNotesTests.plain, askFirst: []))
        func made(_ seconds: Judge?) async throws -> (brief: RunBrief, layer: FactsLayer) {
            let reading = RunHomeNotesTests.Reading()
            let layer = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [ask: DecidedTask(action: "book", facts: [])]), chooser: reading, needs: ScriptedFactNeeds(), pairer: reading.pairer, seconds: seconds)
            let local = LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: ScriptedJudge(), wire: nil, fixes: .chosen, facts: layer), spec = RunHomeNotesTests.spec
            return (try await RunBrief.fromFacts(local, layer, task: ask, notes: [], entries: [], names: [], register: .general(asked: [], commits: true), site: "Walks: Guided walks",
                                                 choices: spec.choices, home: home, template: spec.holds, today: RunHomeNotesTests.today), layer)
        }
        #expect(try await made(nil).brief.decided.contains { $0.label == "Start from" && $0.values == [.held(.option("Keswick"))] })
        var (brief, layer) = try await made(judge)
        #expect(!brief.decided.contains { $0.label == "Start from" } && judge.requests.map(\.question) == ["Start from"] && judge.requests[0].notes.isEmpty)
        #expect(brief.picksSaid.hasSuffix("1 judged once more by itself: 0 stood, 0 gave way to another, 1 left open"))
        let phone = RunHomeNotesTests.Phone(["Start from": "Grange", "Group": "Slow"])
        try await brief.askOpen(home, facts: layer, chooser: phone)
        #expect(phone.asked.contains { $0.question == "Start from" } && brief.decided.contains { $0.label == "Start from" && $0.values == [.held(.option("Grange"))] && $0.source == .person })
    }
}
