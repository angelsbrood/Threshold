import AppKit
import CleanRoom
import Foundation
import Household
import Local
import Loop
import MockKit
@testable import Orchestrator
import Outline
import Outlined
import Providers
import Testing

/// What a run finished at home has besides (`Switch.atHome`; milestone 9; the planner, 2026-12-27, after the 50): the agent inside goes further and
/// ends where it goes round, it's told what the box it typed in holds, and home goes on where the outside agent said that it can't be done on a
/// page that kept its words from it, or went round itself. Each is off by itself, and none changes what an agent outside is sent.
@MainActor
struct GoesOnTests {
    typealias Fin = FinisherTests
    typealias Over = HandOverTests
    typealias Asked = AskAloneTests
    typealias Same = SameOutsideTests

    /// Gives `calls`, then goes on as `then` does, and keeps what it was told after each step.
    final class Before: StepProvider {
        let name = "scripted", calls: [StepReply], then: any StepProvider
        private(set) var taken = 0, outcomes: [String] = []
        init(_ calls: [StepReply], then: any StepProvider) { (self.calls, self.then) = (calls, then) }
        func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
            outcomes = request.history.map(\.outcome)
            guard taken < calls.count else { return try await then.step(request, log: log) }
            taken += 1
            try log.record(provider: name, request: request, body: try ScriptedProvider.body(request))
            return calls[taken - 1]
        }
    }

    /// `count` steps that show another part of the page each, and change nothing on it.
    static func looks(_ count: Int, from first: Int = 1) -> [StepReply] {
        (first..<first + count).map { .toolCall(ToolCall(name: "scroll", arguments: ["x": .int(300 + $0), "y": 400, "direction": "down", "amount": 1])) }
    }
    static func typed(_ words: String) -> StepReply { .toolCall(ToolCall(name: "type", arguments: ["text": .string(words)])) }

    /// The walks run, whose outside agent gets as far as the last questions on the site's own pages, with one inside that does `inside` there.
    static func atTheQuestions(_ switches: Set<Switch>, inside: @escaping @MainActor (_ standIn: any StepProvider, _ rest: [ScriptedMove]) throws -> any StepProvider) async throws -> Fin.Ran {
        let cut = try Fin.cut()
        return try await Fin.run(ask: Fin.whole, asks: Fin.wholeSays, picks: Fin.wholePicks, with: { $0.atHome = switches; apart(&$0) }, first: { Fin.Walking($0, Array(cut.all.prefix(cut.toTheQuestions))) }, then: { try inside($0, Array(cut.all.suffix(from: cut.toTheQuestions))) })
    }

    /// A room whose pages have a picture each, as real ones have.
    static func apart(_ options: inout Orchestrator.Options) {
        options.rooms = {
            let rooms = FakeRooms(settings: $0)
            rooms.tellsApart = true
            return rooms
        }
    }

    // MARK: 1, its steps

    /// Looks about for six steps, then takes another of the page's answers, over and over, and only then goes on.
    final class Strolling: StepProvider {
        let name = "scripted", rest: Fin.Walking, looks: [StepReply], pick: ScriptedProvider, picks: Int
        private var taken = 0
        init(_ standIn: any StepProvider, _ rest: [ScriptedMove], picks: [ScriptedMove]) {
            self.rest = Fin.Walking(standIn, rest)
            looks = GoesOnTests.looks(picks.count * 6)
            self.picks = picks.count
            pick = ScriptedProvider(layout: (standIn as! ScriptedProvider).layout, moves: picks)
        }
        func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
            let at = taken
            taken += 1
            guard at < picks * 7 else { return try await rest.step(request, log: log) }
            if at % 7 == 6 {
                return try await pick.step(StepRequest(step: request.step, instructions: request.instructions, brief: request.brief, history: Array(request.history.suffix(at / 7)), screenshot: request.screenshot), log: log)
            }
            try log.record(provider: name, request: request, body: try ScriptedProvider.body(request))
            return looks[at - at / 7]
        }
    }

    @Test("Orchestrator: the agent inside has 45 steps with goes-further, and gets to the last page where its 15 were gone; without it the run ends as it did")
    func orchestratorGoesFurther() async throws {
        let cut = try Fin.cut(), pick = cut.all[cut.toTheQuestions]
        let arms: [(Set<Switch>, Finished.End)] = [([.goesFurther], .lastPage), ([.tellsBoxes, .endsCircles], .steps)]
        for (switches, end) in arms {
            let ran = try await Self.atTheQuestions(switches) { Strolling($0, $1, picks: [pick, Self.other, pick]) }
            #expect(ran.record.finished?.end == end && ran.record.finished?.cause == .asked, "\(switches)\n\(ran.report)")
            #expect(end == .steps ? ran.finishers.count == 15 : ran.finishers.count > 21, "\(ran.finishers.count)")
            #expect(ran.has("PASS the run was finished at home") && (end == .steps || AgentRunTests.unexpected(ran.report).isEmpty), "\(AgentRunTests.unexpected(ran.report))")
        }
    }

    /// The other answer of the walks' last question.
    static let other: ScriptedMove = {
        let target = KitTarget(lines: [KitLine(item: "ridge", option: "Slow", quantity: 1)], answers: ["start": "Grange"])
        let steps = try! KitWalk.steps(Asked.site, target: target, on: KitCalendar(today: RunHomeNotesTests.today, timeZone: .current))
        return KitMoves.moves(steps, host: Asked.site.host).suffix(2).first!
    }()

    @Test("Orchestrator: one inside that goes round ends there with goes-further, at the third same act on the same screen or after eight steps that change nothing, and the run as where its steps are gone")
    func orchestratorEndsARound() async throws {
        let same = Array(repeating: Self.looks(1)[0], count: 30)
        for (calls, steps) in [(same, 3), (Self.looks(30), 8)] {
            let ran = try await Self.atTheQuestions([.goesFurther]) { standIn, _ in Before(calls, then: Fin.Walking(standIn, [])) }
            #expect(ran.record.finished?.end == .round && ran.finishers.count == steps, "\(ran.finishers.count)\n\(ran.report)")
            guard case .judged(let judged)? = ran.record.endState else { Issue.record("\(String(describing: ran.record.endState))"); return }
            #expect(judged.reason == .moreThanTheBrief, "\(ran.report)")
            let without = try await Self.atTheQuestions([]) { standIn, _ in Before(calls, then: Fin.Walking(standIn, [])) }
            #expect(without.record.finished?.end == .steps && without.finishers.count == 15 && without.record.endState == ran.record.endState, "\(without.report)")
        }
    }

    // MARK: 2, what a box holds

    static let note = "Arthur. The ridge walk is still yours, and so are we, whenever the boat goes. Always, the family."

    @Test("Orchestrator: on a site's own page the agent inside is told what the box it typed in holds, whole; the report has none of it, and an agent outside that types the same is never told")
    func orchestratorTellsTheBox() async throws {
        let label = "Anything we should know", walks = ThirdReviewLastTests.walks, all = try ThirdReviewLastTests.moves(Self.note)
        func ran(_ switches: Set<Switch>, outside: Int = 0) async throws -> (Over.Ran, [String]) {
            var inside: Before?
            let ran = try await Over.run(walks, "Book me on the ridge walk from Keswick. \(Self.note)", [RunHomeNotesTests.walk, Asked.says("Start from", "Keswick")], outlined: false, picks: ["Start from": BoxPick(words: "Keswick", answer: 0), label: BoxPick(words: Self.note)],
                                         with: { $0.atHome = switches }, first: { Fin.Walking($0, Array(all.prefix(outside))) }, then: {
                let made = Before([], then: Fin.Walking($0, Array(all.dropFirst(outside))))
                inside = made
                return made
            })
            return (ran, inside?.outcomes ?? [])
        }
        let says = try #require(RunHold.says(Self.note)), (told, outcomes) = try await ran([.tellsBoxes])
        #expect(says == RunHold.nowHolds + "\u{201C}\(Self.note)\u{201D}")
        #expect(outcomes.contains { $0.contains(says) } && told.end == .lastPage, "\(outcomes)\n\(told.report)")
        #expect(told.report.contains(RunHold.nowHolds + "…") && !told.report.contains(says) && AgentRunTests.unexpected(told.report).isEmpty, "\(told.report)")
        let (untold, before) = try await ran([])
        #expect(!before.isEmpty && !before.contains { $0.contains(RunHold.nowHolds) } && untold.end == .lastPage, "\(before)")
        // An agent outside that types it itself is told nothing, and sends the very same.
        let typed = try #require(all.indices.first { (try? all[$0].call(nil))?.name == "type" })
        let (outside, heard) = try await ran([.tellsBoxes], outside: typed + 1), (plain, _) = try await ran([], outside: typed + 1)
        #expect(outside.outside == typed + 2 && outside.sent == plain.sent && !heard.prefix(typed + 1).contains { $0.contains(RunHold.nowHolds) }, "\(heard)")
    }

    /// Tries each row of a drawn outline that's no button and no link, and types `words` in the first that takes them; then goes on by its pictures.
    final class Types: StepProvider {
        let name = "going", words: String, going = MaskedRunTests.Going()
        private var row = 0, isDone = false, wasClick = false
        private(set) var told: [String] = [], outcomes: [String] = []
        init(_ words: String) { self.words = words }
        func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
            let last = request.history.last?.outcome ?? ""
            outcomes.append(last)
            if !wasClick, row > 0, !isDone, last.hasPrefix("done") { (isDone, told) = (true, [last]) }
            let image = try #require(NSBitmapImageRep(data: request.screenshot.png)), controls = MaskedRunTests.Going.controls(image)
            let taken = Set(controls.buttons.map(\.y) + controls.links.map(\.y)), top = OutlineLayout.header + OutlineLayout.rowHeight / 2
            guard !isDone, controls.buttons.count > 0 else { return try await going.step(request, log: log) }
            try log.record(provider: name, request: request, body: try ScriptedProvider.body(request))
            if wasClick, last.hasPrefix("done") {
                wasClick = false
                return GoesOnTests.typed(words)
            }
            repeat { row += 1 } while taken.contains(top + (row - 1) * OutlineLayout.rowHeight)
            guard top + (row - 1) * OutlineLayout.rowHeight < 780 else { isDone = true; return try await going.step(request, log: log) }
            wasClick = true
            return .toolCall(ToolCall(name: "click", arguments: ["x": 60, "y": .int(top + (row - 1) * OutlineLayout.rowHeight)]))
        }
    }

    @Test("Orchestrator: on an outline the agent inside is told it too, from where it takes over on")
    func orchestratorTellsTheBoxOnAnOutline() async throws {
        let site = Over.site("walks", "Walks", items: [("ridge", "Ridge walk"), ("shore", "Shore walk")], title: "Which walk", item: "Walk",
                             [[KitQuestion(id: "start", label: "Start from", style: .choice, choices: ["Keswick", "Grange"]), KitQuestion(id: "note", label: "Reference", style: .text, optional: true)]], button: "Book")
        for switches in [[.tellsBoxes], []] as [Set<Switch>] {
            let inside = Types("Ridge walk")
            let ran = try await Over.run(site, "Book me on the ridge walk from Keswick", [RunHomeNotesTests.walk, Asked.says("Start from", "Keswick")], keeps: ["Start from"], outlined: true, picks: ["Reference": BoxPick(words: "Ridge walk")], with: { $0.atHome = switches }, first: Over.going, then: { _ in inside })
            #expect(inside.told.count == 1 && inside.told.first?.contains(RunHold.nowHolds) == switches.contains(.tellsBoxes), "\(inside.outcomes) \(ran.pages)\n\(ran.report)")
            if switches.contains(.tellsBoxes) { #expect(inside.told.first?.hasSuffix(RunHold.nowHolds + "\u{201C}Ridge walk\u{201D}") == true, "\(ran.record.finished.debugDescription)") }
        }
    }

    // MARK: 3, what the drawn page kept back

    @Test("Orchestrator: where the outside agent says that it can't be done on a page that kept words from it, home goes on, and it isn't asked again; without past-hidden, and on a site's own page, the run ends there")
    func orchestratorGoesOnPastWhatWasHidden() async throws {
        func ran(_ switches: Set<Switch>, outlined: Bool = true, ended: Standing = .done) async throws -> Fin.Ran {
            try await Fin.run(outlined: outlined, ended: ended, with: { $0.atHome = switches }, first: { Fin.Walking($0, []) }, then: { _ in Fin.Hearing() })
        }
        let on = try await ran([.pastHidden]), off = try await ran(Switch.atHome.subtracting([.pastHidden])), stops = "→ the run stops here"
        #expect(on.record.finished?.cause == .hidden && on.record.finished?.end == .lastPage && on.sent.count == 1 && !on.finishers.isEmpty, "\(on.report)")
        #expect(on.has("PASS the run was finished at home") && AgentRunTests.unexpected(on.report).isEmpty, "\(AgentRunTests.unexpected(on.report))")
        #expect(!on.report.contains(stops) && off.report.contains(stops), "\(on.report)")
        guard case .judged(let judged)? = off.record.endState else { Issue.record("\(off.report)"); return }
        #expect(judged.reason == .cantBeDoneHere && off.record.finished == nil && off.finishers.isEmpty && off.sent == on.sent, "\(off.report)")
        let own = try await ran([.pastHidden], outlined: false)
        #expect(own.record.finished == nil && own.record.endState == off.record.endState, "\(own.report)")
        // What the judge says of any other page does as it did.
        #expect(try await ran([.pastHidden], ended: .askingForMore).record.finished?.cause == .asked)
    }

    // MARK: 4, an outside agent that goes round

    @Test("Orchestrator: an outside agent that does the same on the same screen a third time has its part ended with ends-circles, before that's carried out, and home goes on from there; without it, it has all its steps")
    func orchestratorTakesOverFromARound() async throws {
        let cut = try Fin.cut(), at = cut.toTheItem
        let arms: [(Set<Switch>, Int)] = [([.endsCircles, .goesFurther], at + 3), ([.goesFurther, .tellsBoxes], 12)]
        for (switches, sent) in arms {
            let ran = try await Fin.run(ask: Fin.whole, asks: Fin.wholeSays, picks: Fin.wholePicks, with: { ($0.atHome, $0.maxSteps) = (switches, 12); Self.apart(&$0) }, first: { standIn in
                let walk = Fin.Walking(standIn, Array(cut.all.prefix(at)))
                return Rounding(walk, after: at)
            }, then: { Before(Array(repeating: Self.looks(1)[0], count: 2), then: Fin.Walking($0, Array(cut.all.suffix(from: at)))) })
            #expect(ran.sent.count == sent, "\(ran.sent.count)\n\(ran.report)")
            if switches.contains(.endsCircles) {
                #expect(ran.record.finished?.cause == .circles && ran.record.finished?.end == .lastPage, "\(ran.report)")
                #expect(ran.has("PASS the run was finished at home") && AgentRunTests.unexpected(ran.report).isEmpty, "\(AgentRunTests.unexpected(ran.report))")
            } else { #expect(ran.record.finished == nil && ran.record.endState == .loop(.stepLimit), "\(ran.report)") }
        }
    }

    /// Walks, then does one thing over and over.
    final class Rounding: StepProvider {
        let name = "scripted", walk: any StepProvider, after: Int
        private var taken = 0
        init(_ walk: any StepProvider, after: Int) { (self.walk, self.after) = (walk, after) }
        func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
            taken += 1
            guard taken > after else { return try await walk.step(request, log: log) }
            try log.record(provider: name, request: request, body: try ScriptedProvider.body(request))
            return GoesOnTests.looks(1)[0]
        }
    }

    @Test("Orchestrator: where the outside agent goes round on a page it was shown in place of another, its part ends at the list it came from, and home goes on from there with what was picked")
    func orchestratorLeavesTheDrawnPage() async throws {
        typealias Doubled = DoubledRunTests
        let client = "Wickersby Dental"
        let ran = try await Over.run(Doubled.site, Doubled.ask(client), Doubled.facts(client), outlined: true, with: { options in
            Doubled.sets(&options, 0)
            options.atHome = [.endsCircles]
        }, first: { _ in Rounding(Doubled.Filling(), after: 3) }, then: { _ in MaskedRunTests.Going() })
        #expect(ran.outside == 6 && ran.record.doubled?.end == .steps && ran.record.finished?.cause == .question && ran.end == .lastPage && ran.committed?.first == "Client: \(client)", "\(ran.outside)\n\(ran.report)")
    }

    // MARK: 5, what was picked

    /// By its pictures: opens what's marked on the list it takes over at, searches from there for `words`, and presses the links of what's found
    /// from the last one up, till one of them opens something.
    final class Searching: StepProvider {
        let name = "scripted", words: String
        private(set) var outcomes: [String] = []
        private var did = 0, tried = 0, before: Int?
        init(_ words: String) { self.words = words }
        func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
            before = before ?? request.history.count
            outcomes = request.history.dropFirst(before!).map(\.outcome)
            try log.record(provider: name, request: request, body: try ScriptedProvider.body(request))
            let rows = MaskedRunTests.Going.controls(try #require(NSBitmapImageRep(data: request.screenshot.png)))
            func click(_ y: Int?) throws -> StepReply { .toolCall(ToolCall(name: "click", arguments: ["x": 60, "y": .int(try #require(y))])) }
            did += 1
            switch did {
            case 1: return try click(rows.links.last(where: \.isMarked)?.y)
            case 2: return try click(rows.buttons.first.map { $0.y - OutlineLayout.rowHeight })
            case 3: return GoesOnTests.typed(words)
            case 4: return try click(rows.buttons.first?.y)
            default:
                guard tried < rows.links.count, tried == 0 || !outcomes.last!.hasPrefix(TaskLoop.actionDone) else { return .endTurn("I've stopped here.") }
                tried += 1
                return try click(rows.links[rows.links.count - tried].y)
            }
        }
    }

    @Test("Orchestrator: once home has picked one of the site's things, the agent inside opens no other, wherever the site lists it again, and is told so; without keeps-picked it opens the other, as it did")
    func orchestratorKeepsWhatWasPicked() async throws {
        var site = Over.invoices
        site.pages[0] = .listing(KitListing(style: .rows, title: "Your clients", search: true))
        for switches in [[.keepsPicked, .goesFurther], [.goesFurther]] as [Set<Switch>] {
            let inside = Searching("Wickersby")
            let ran = try await Over.run(site, Over.invoice, Over.invoiced, keeps: ["Client"], outlined: true, picks: ["Search": BoxPick(words: "Wickersby")], with: { $0.atHome = switches }, first: Over.going, then: { _ in inside })
            let keeps = switches.contains(.keepsPicked), told = inside.outcomes.count { $0.contains("isn't for the one that was picked") }
            #expect(ran.pages.contains("/item/wickersby-dental") && ran.pages.contains("/item/wickersby-dental-supplies") != keeps && (told > 0) == keeps, "\(ran.pages) \(inside.outcomes)")
            #expect(ran.report.contains("not made on the outline: \(told) on another thing than the one picked") == keeps, "\(ran.report)")
        }
    }

    // MARK: What an agent outside is sent

    @Test("Orchestrator: with all five, what the agent outside is sent is the same to the byte whatever is at home, on a site's own pages and on an outline, and the same as without them")
    func orchestratorSendsTheSame() async throws {
        let cut = try Fin.cut(), typed = Self.typed("a quiet one")
        // One that ends its turn at once, one that types and gets to the last questions, and one that goes round.
        let walks: [(String, @MainActor (any StepProvider) -> any StepProvider)] = [
            ("at once", { Fin.Walking($0, []) }), ("on the way", { Before([typed], then: Fin.Walking($0, Array(cut.all.prefix(cut.toTheQuestions)))) }), ("round", { Rounding(Fin.Walking($0, []), after: 0) }),
        ]
        for outlined in [false, true] {
            for (walk, first) in walks {
                if outlined, walk == "on the way" { continue }
                var sent: [[String]] = []
                for (home, entries) in [Same.homes[0], Same.homes[1], Same.homes[Same.homes.count - 1]] {
                    let ran = try await Fin.run(entries, outlined: outlined, lets: 1, ended: outlined ? .done : .askingForMore, with: { options in
                        let its = try #require(options.facts)
                        options.facts = FactsLayer(decided: Same.Swayed(Same.says), chooser: its.chooser, needs: its.needs, pairer: its.pairer, boxes: its.boxes)
                        (options.atHome, options.maxSteps) = (Switch.atHome, 12)
                        Self.apart(&options)
                    }, first: first, then: { Fin.Walking($0, []) })
                    #expect(!ran.sent.isEmpty && ran.record.finished != nil && Same.failed(ran).isEmpty, "\(home), \(walk)\n\(ran.report)")
                    sent.append(ran.sent)
                }
                #expect(Set(sent).count == 1, "\(walk), outlined: \(outlined): \(sent.map(\.count))")
                let without = try await Fin.run([Fin.keswick], outlined: outlined, lets: 1, ended: outlined ? .done : .askingForMore, with: { options in
                    let its = try #require(options.facts)
                    options.facts = FactsLayer(decided: Same.Swayed(Same.says), chooser: its.chooser, needs: its.needs, pairer: its.pairer, boxes: its.boxes)
                    options.maxSteps = 12
                    Self.apart(&options)
                }, first: first, then: { Fin.Walking($0, []) })
                #expect(walk == "round" ? sent[0].count == 3 && Array(without.sent.prefix(3)) == sent[0] && without.sent.count == 12 : without.sent == sent[0], "\(walk), outlined: \(outlined): \(sent[0].count), \(without.sent.count)")
            }
        }
    }

    // MARK: What it takes

    @Test("They're five, each named for a pass's settings, and for a run that's finished at home alone, on an outline or a site's own pages: a run may take an outline of its own accord once it has read the ask")
    func refuses() throws {
        #expect(Set(Switch.atHome.map(\.rawValue)) == ["goes-further", "tells-boxes", "past-hidden", "ends-circles", "keeps-picked"])
        var options = Orchestrator.Options(task: "Book it", execution: .scripted, out: URL(filePath: "/nowhere"), room: RoomManager.Settings(golden: URL(filePath: "/nowhere"), rooms: URL(filePath: "/nowhere")))
        options.factsFixes = [.homeNotes, .askAlone, .ownWords]
        options.local = .scripted
        try options.arrange(try Arrangement.parse("L·–·C", layer: Engine.localStandIns))
        options.executors = { $0.standIn }
        (options.finisher, options.holdsForms, options.outline) = (.scripted, true, OutlineOptions(list: .run, kindChips: true))
        options.atHome = Switch.atHome
        try options.check()
        for one in Switch.atHome {
            var alone = options
            (alone.atHome, alone.outline) = ([one], nil)
            try alone.check()
            (alone.outline, alone.finisher) = (options.outline, nil)
            #expect(throws: Refusal.self) { try alone.check() }
        }
        for one in Switch.allCases where !Switch.atHome.contains(one) {
            var other = options
            other.atHome.insert(one)
            #expect(throws: Refusal.self, "\(one)") { try other.check() }
        }
    }

    @Test("Three times the steps and three times the time, or those there were")
    func has() {
        #expect(Finisher.has(further: true) == (45, RunReturn.time * 3) && Finisher.has(further: false) == (15, RunReturn.time))
    }

    @Test("What was hidden sends home on only where the judge says that it can't be done here; a box's words are said on one line, and an empty one is said to hold nothing")
    func causes() {
        for reason in Judged.Reason.allCases {
            let stop = RunJudgment.Decision.stop(Judged(point: .modelEnded, verdict: .done, reason: reason))
            #expect(Finisher.cause(stop, hidden: true) == (reason == .cantBeDoneHere ? .hidden : reason == .moreThanTheBrief ? .asked : nil), "\(reason)")
        }
        #expect(Finisher.cause(.goOn, hidden: true) == nil && Finisher.cause(.goBack, hidden: true) == .unfinished)
        #expect(RunHold.says(nil) == nil && RunHold.says("") == RunHold.nowHolds + "nothing." && RunHold.says("one\ntwo") == RunHold.nowHolds + "\u{201C}one two\u{201D}")
        #expect(RunHold.says(String(repeating: "a", count: RunHold.longestHeld)) != nil && RunHold.says(String(repeating: "a", count: RunHold.longestHeld + 1)) == nil)
        #expect(RunHold.unnamed("done. " + RunHold.nowHolds + "\u{201C}Ros\u{201D}") == "done. " + RunHold.nowHolds + "…")
        #expect(RunHold.unnamed("done. " + RunHold.nowHolds + "\u{201C}Ros\u{201D} " + RunHold.cameOut + "\u{201C}Who\u{201D}") == "done. " + RunHold.nowHolds + "…" && RunHold.unnamed("done") == "done")
    }
}
