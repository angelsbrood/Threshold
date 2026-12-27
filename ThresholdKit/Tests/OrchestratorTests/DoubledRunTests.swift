import AppKit
import CleanRoom
import Envelope
import Facts
import Foundation
import Link
@testable import Local
import Loop
@testable import MockKit
@testable import Orchestrator
import Outline
@testable import Outlined
@testable import Providers
import Testing

/// Milestone 9, handing back (the planner, 2026-12-26): whole runs in which a list's question is home's, and the outside agent goes on
/// in the page of one drawn from the list. What it's given is the draw's alone; the site and the person have the real thing.
@Suite("Shown a page in place of another", .serialized)
@MainActor
struct DoubledRunTests {
    typealias Hand = HandOverTests

    /// A site of the invoices' clients, whose form asks in words an agent can read on an outline.
    static let site = Hand.site("perran", "Perran Accounts", items: Hand.invoices.items.map { ($0.id, $0.name) }, title: "Your clients", in: .rows, item: "Client",
                                [[KitQuestion(id: "by", label: "Payment", style: .choice, choices: ["Card", "Account"]), KitQuestion(id: "copies", label: "Quantity", style: .count, optional: true)]], button: "Send it")
    static func ask(_ client: String) -> String { "Invoice \(client), to be paid by card" }
    static func facts(_ client: String) -> [WrittenFact] { [Hand.written("Client", client, .party), Hand.written("Payment", "card")] }

    /// Goes on by an outline's pictures, and on the first page with a button chooses the last answer, fills in the box above the button and
    /// presses it; ends its turn after `steps`.
    final class Filling: StepProvider {
        let name = "going", going = MaskedRunTests.Going(), steps: Int
        /// What it was told how to go about it, and what's still to do on that page.
        var instructions: Set<String> = [], left: [StepReply]?, taken = 0
        /// How many steps each request to it told of.
        var known: [Int] = []
        let types: String
        init(after steps: Int = .max, types: String = "2") { (self.steps, self.types) = (steps, types) }
        func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
            instructions.insert(request.instructions)
            taken += 1
            let reply = try await going.step(request, log: log), image = try #require(NSBitmapImageRep(data: request.screenshot.png))
            known.append(request.history.count)
            guard taken <= steps else { return .endTurn("I've stopped here.") }
            func click(_ x: Int, _ y: Int) -> StepReply { .toolCall(ToolCall(name: "click", arguments: ["x": .int(x), "y": .int(y)])) }
            if left == nil, let button = MaskedRunTests.Going.controls(image).buttons.last {
                left = try Hand.Picking.options(image).suffix(1).map { click($0.x, $0.y) }
                    + [click(60, button.y - OutlineLayout.rowHeight), .toolCall(ToolCall(name: "type", arguments: ["text": .string(types)])), click(button.x, button.y)]
            }
            return left?.isEmpty == false ? left!.removeFirst() : reply
        }
    }

    static func sets(_ options: inout Orchestrator.Options, _ place: Int?) {
        options.factsFixes = [.homeNotes, .askAlone, .ownWords]
        guard let place else { return }
        options.doubles = true
        options.draws = { min(place, $0 - 1) }
    }

    static func run(_ client: String = "Wickersby Dental", _ spec: KitSpec = site, draws place: Int? = 1, _ outside: @escaping @MainActor () -> any StepProvider = { Filling() },
                    inside: @escaping @MainActor () -> any StepProvider = { MaskedRunTests.Going() }) async throws -> Hand.Ran {
        // Told the site alone, the outside agent has the same brief whoever the client is.
        try await Hand.run(spec, ask(client), facts(client), outlined: true, with: { sets(&$0, place) }, first: { _ in outside() }, then: { _ in inside() })
    }

    @Test("Orchestrator: whatever the person's pick is, the outside agent is given the same to the byte: the drawn one's page, which it fills in; the site has the pick, begun from the list, and of the drawn one only that its page was read")
    func orchestratorTwins() async throws {
        var given: [Int: Set<[String]>] = [:], briefs: Set<String?> = []
        for (place, drawn) in [(0, "bramble-finch"), (1, "copperlane-books")] {
            for client in ["Copperlane Books", "Wickersby Dental"] {
                let inside = FinisherTests.Hearing(), ran = try await Self.run(client, draws: place, inside: { inside }), doubled = try #require(ran.record.doubled, "\(ran.report)")
                #expect(doubled.of == 4 && doubled.place == place && doubled.isThePick == (client == "Copperlane Books" && place == 1) && doubled.end == .sends && doubled.steps == 5 && doubled.pages == 2 && doubled.filled == ["one of 2", "a number"], "\(doubled)\n\(ran.report)")
                #expect(ran.outside == 5 && ran.record.finished?.cause == .question && ran.record.finished?.question?.kind == .choice, "\(ran.report)")
                #expect(ran.end == .lastPage && ran.committed == ["Client: \(client)", "Payment: Card"] && ran.marked == [], "\(ran.committed ?? [])\n\(ran.report)")
                // What was done on the drawn one's pages isn't done here, so home's agent isn't told that anything is.
                #expect(!inside.told.isEmpty && inside.told.allSatisfy { !$0.contains(Finisher.goingOn) }, "\(inside.told)")
                // The drawn one's two pages were read before the pick's, once each, and no form of its went.
                #expect(ran.pages.dropFirst().prefix(2) == ["/item/\(drawn)", "/form/\(drawn)"] && ran.pages.dropFirst(3).first?.hasPrefix("/item/") == true && ran.forms == ["/answers", "/submit"], "\(ran.pages) \(ran.forms)")
                #expect(ran.report.contains("\(place + 1) of 4 was drawn") && ran.report.contains("PASS the run was finished at home") && AgentRunTests.unexpected(ran.report).isEmpty, "\(AgentRunTests.unexpected(ran.report))")
                given[place, default: []].insert(ran.sent)
                briefs.insert(ran.record.brief)
            }
            // One that isn't on the list at all: home has no answer, and the outside agent can't tell.
            let none = try await Self.run("Ostrander Mills", draws: place)
            #expect(none.report.contains("FAIL stopped early: nothing picked a choice the agent can't read") && none.committed == nil && none.record.doubled?.steps == 5, "\(none.report)")
            given[place, default: []].insert(none.sent)
            briefs.insert(none.record.brief)
        }
        #expect(given[0]?.count == 1 && given[1]?.count == 1 && briefs.count == 1, "\(given)")
    }

    @Test("Orchestrator: without it the outside agent's part ends at the list, as before; with it and nothing it can read to do on the drawn one's form, the agent only goes that far, and home does the same as without it")
    func orchestratorNothingToDo() async throws {
        let off = try await Self.run(draws: nil)
        #expect(off.outside == 0 && off.record.doubled == nil && off.end == .lastPage && !off.report.contains("was drawn"), "\(off.report)")
        func unread(_ place: Int?) async throws -> Hand.Ran {
            try await Hand.run(Hand.invoices, Hand.invoice, Hand.invoiced, outlined: true, with: { Self.sets(&$0, place) }, first: { _ in Filling() }, then: { _ in MaskedRunTests.Going() })
        }
        let without = try await unread(nil), on = try await unread(1)
        #expect(on.outside == 1 && on.record.doubled?.end == .nothing && on.record.doubled?.steps == 1 && on.committed == without.committed && on.forms == without.forms && on.end == .lastPage, "\(on.report)")
        #expect(on.pages.count == without.pages.count + 2 && on.inside == without.inside, "\(on.pages) \(without.pages)")
    }

    @Test("Orchestrator: where the outside agent ends its turn on the drawn page, its part ends at the list, and home goes on from there")
    func orchestratorEndsItsTurn() async throws {
        let ran = try await Self.run(draws: 0, { Filling(after: 4) })
        #expect(ran.outside == 5 && ran.record.doubled?.end == .turn && ran.record.doubled?.filled == ["one of 2", "a number"] && ran.record.finished?.cause == .question && ran.end == .lastPage, "\(ran.report)")
        #expect(ran.committed?.first == "Client: Wickersby Dental" && AgentRunTests.unexpected(ran.report).isEmpty, "\(ran.report)")
    }

    @Test("Orchestrator: where the steps run out on the drawn page, its part ends at the list too, and the one at home has its own steps to finish in")
    func orchestratorRunsOutOfSteps() async throws {
        let ran = try await Hand.run(Self.site, Self.ask("Wickersby Dental"), Self.facts("Wickersby Dental"), outlined: true, with: { options in
            Self.sets(&options, 0)
            options.maxSteps = 3
        }, first: { _ in Filling() }, then: { _ in MaskedRunTests.Going() })
        #expect(ran.outside == 3 && ran.record.doubled?.end == .steps && ran.record.finished?.cause == .question && ran.end == .lastPage && ran.committed?.first == "Client: Wickersby Dental", "\(ran.report)")
    }

    @Test("Orchestrator: where the site's last page comes up on the drawn page, the run ends for that: nobody goes on, and nobody is asked for a yes")
    func orchestratorLastPage() async throws {
        let site = Hand.site("perran", "Perran Accounts", items: Hand.invoices.items.map { ($0.id, $0.name) }, title: "Your clients", in: .rows, item: "Client",
                             [[KitQuestion(id: "copies", label: "Quantity", style: .count, optional: true)]], button: "Send it")
        final class Saw { var rooms: FakeRooms?, home = 0 }
        let saw = Saw()
        let ran = try await Hand.run(site, "Invoice Wickersby Dental", [Hand.written("Client", "Wickersby Dental", .party)], outlined: true, with: { options in
            Self.sets(&options, 0)
            options.rooms = {
                let made = FakeRooms(settings: $0)
                // The drawn one's form goes by itself, as a site's own server could lead on to its last page.
                made.sendsByItself = "/answers"
                saw.rooms = made
                return made
            }
        }, first: { _ in Filling() }, then: { _ in saw.home += 1; return MaskedRunTests.Going() })
        #expect(ran.report.contains("FAIL stopped early: the site's last page came up on a page that was only looked at") && saw.home == 0 && ran.committed == nil, "\(ran.report)")
        #expect(ran.pages.last == "/review" && ran.record.doubled?.end == .last && ran.report.contains("it ended with the site's last page"), "\(ran.pages)")
        #expect(saw.rooms?.opened.first?.browser.looks.map(\.isClosed) == [true])
    }

    @Test("Whoever goes on from the pick has every step up to the list, the one that led there without its picture, and none that was taken on the drawn page")
    func before() {
        func entry(_ step: Int, _ picture: String) -> HistoryEntry {
            HistoryEntry(step: step, call: ToolCall(name: "click", arguments: ["x": .int(step), "y": 1]), outcome: "done", screenshot: Frame(png: Data(picture.utf8), width: 1, height: 1))
        }
        let history = [entry(1, "box"), entry(2, "drawn"), entry(3, "drawn, filled in"), entry(4, "list")]
        var looked = OutlineScreen.Looked(of: 3, place: 0, address: "/a", list: "/found", isFromTheStart: false)
        looked.pictures = Set(history[1...2].map(\.screenshot.sha256))
        let kept = looked.before(history)
        #expect(kept.map(\.step) == [1, 2] && kept.map(\.call) == history.prefix(2).map(\.call) && kept.map(\.outcome) == ["done", "done"] && kept.map(\.screenshot.png) == [Data("box".utf8), Data()])
        // There was nothing to see there, or it was the first thing the agent saw.
        looked.pictures = []
        #expect(looked.before(history).map(\.step) == [1, 2, 3, 4])
        looked.isFromTheStart = true
        #expect(looked.before(history).isEmpty)
    }

    @Test("Orchestrator: on the drawn page too the brief's own answers go in and are marked, and what it says nothing of is the agent's, a box the site requires among them")
    func orchestratorBriefThere() async throws {
        let site = Hand.site("perran", "Perran Accounts", items: Hand.invoices.items.map { ($0.id, $0.name) }, title: "Your clients", in: .rows, item: "Client",
                             [[KitQuestion(id: "by", label: "Payment", style: .choice, choices: ["Card", "Account"]), KitQuestion(id: "copies", label: "Quantity", style: .count)]], button: "Send it")
        let ran = try await Hand.run(site, Self.ask("Wickersby Dental"), [Hand.written("Client", "Wickersby Dental", .party), Hand.written("Payment", "card")], keeps: ["Client"], outlined: true, with: { options in
            (options.doubles, options.draws) = (true, { _ in 0 })
        }, first: { _ in Filling() }, then: { _ in Filling(after: 0) })
        // The brief said one of the two, so choosing the other of them was refused.
        #expect(ran.record.brief?.contains("card") == true && ran.record.brief?.contains("Wickersby") == false, "\(ran.record.brief ?? "")")
        #expect(ran.record.doubled?.filled == ["a number"] && ran.record.doubled?.end == .sends && ran.record.finished?.question?.kind == .choice, "\(ran.report)")
    }

    /// The same clients, whose form asks for words of the person's that home's facts don't have.
    static let referring = Hand.site("perran", "Perran Accounts", items: Hand.invoices.items.map { ($0.id, $0.name) }, title: "Your clients", in: .rows, item: "Client",
                                     [[KitQuestion(id: "by", label: "Payment", style: .choice, choices: ["Card", "Account"]), KitQuestion(id: "ref", label: "Reference", style: .text, optional: true)]], button: "Send it")

    @Test("Orchestrator: what the outside agent chose and typed on the drawn page goes in the pick's: words it was told as they are, and none that it wasn't")
    func orchestratorCarries() async throws {
        func run(_ types: String) async throws -> Hand.Ran {
            try await Hand.run(Self.referring, "Invoice Wickersby Dental, reference next visit", [Hand.written("Client", "Wickersby Dental", .party), Hand.written("Reference", "next visit")], keeps: ["Client"], outlined: true, with: { options in
                (options.doubles, options.draws) = (true, { _ in 0 })
            }, first: { _ in Filling(types: types) }, then: { _ in MaskedRunTests.Going() })
        }
        let told = try await run("next visit"), untold = try await run("last visit")
        #expect(told.record.doubled?.carried == 2 && told.record.doubled?.filled == ["one of 2", "words"] && told.committed == ["Client: Wickersby Dental", "Payment: Account", "Reference: next visit"], "\(told.committed ?? []) \(told.record.brief ?? "")\n\(told.report)")
        // The last page lacks the reference then, so nobody is asked for a yes.
        #expect(untold.record.doubled?.carried == 1 && untold.report.contains("the signal: Client: Wickersby Dental, Payment: Account\n") && untold.committed == nil, "\(untold.report)")
        #expect(told.report.contains("was shown: 2 answers, 0 as home's reader has it, 0 gave way to that, 0 kept out, 2 as the agent had it") && untold.report.contains("1 kept out, 1 as the agent had it"))
        #expect(told.record.brief?.contains("next visit") == true && told.record.brief?.contains("Wickersby") == false && told.outside == untold.outside && told.marked == ["Payment"], "\(told.marked ?? [])")
    }

    @Test("Orchestrator: where home's reader knows better than what the outside agent chose on the drawn page, home's goes in")
    func orchestratorHomeKnowsBetter() async throws {
        func run(_ picks: [String: BoxPick]) async throws -> Hand.Ran {
            try await Hand.run(Self.referring, "Invoice Wickersby Dental", [Hand.written("Client", "Wickersby Dental", .party)], keeps: ["Client"], outlined: true, picks: picks, with: { options in
                (options.doubles, options.draws) = (true, { _ in 0 })
            }, first: { _ in Filling(types: "") }, then: { _ in MaskedRunTests.Going() })
        }
        let knows = try await run(["Payment": BoxPick(words: "Wickersby Dental", answer: 0)]), not = try await run([:])
        #expect(knows.committed == ["Client: Wickersby Dental", "Payment: Card"] && knows.report.contains("1 gave way to that"), "\(knows.committed ?? [])\n\(knows.report)")
        #expect(not.committed == ["Client: Wickersby Dental", "Payment: Account"] && not.marked == ["Payment"] && not.report.contains("1 as the agent had it"), "\(not.committed ?? [])\n\(not.report)")
        #expect(knows.sent == not.sent && !knows.sent.isEmpty)
    }

    @Test("Home's reader has its say first of what the outside agent answered on the drawn page. Where it finds nothing, what the agent chose or ticked stands, and what it typed only if it was told it; what isn't let in, and a detail, stay out")
    func readsWhatItAnswered() async throws {
        typealias Hold = RunHoldTests
        typealias Said = LookedAt.Answer.Said
        func carried(_ said: Said, _ pick: BoxPick? = nil, _ change: (inout RunHold.Home, inout PageStructure) -> Void = { _, _ in }) async throws -> (said: Said, by: OutlineHandlers.Decider?)? {
            var home = Hold.home(), its = PageStructure(control: "text")
            home.picker = Hold.Asked(pick.map { ["Note": $0] } ?? [:])
            change(&home, &its)
            let typing = TypedAtHome(home) { true }, isTyped = if case .words = said { true } else { false }
            let box = PageElement(kind: isTyped ? .field(.text) : .option, text: isTyped ? "Note" : "Steady", structure: its)
            let options = if case .option = said { ["Slow", "Steady"] } else { [String]() }
            let answer = LookedAt.Answer(page: 0, kind: box.kind, question: "Note", options: options, said: said)
            let given = try await typing.carried(answer, in: box, on: PageRead(origin: "http://loom.threshold.test", path: "/ask", elements: [box])), counts = typing.carried
            #expect((counts.keptOut == 1) == (given == nil) && (counts.gaveWay == 1) == (given?.by != nil) && counts.right + counts.gaveWay + counts.keptOut + counts.stood == 1)
            let lines = typing.beside(nil)?.entered.map(\.answer)
            // What the agent chose is on the sheet as any choice of its own, and a search says nothing there.
            if counts.stood == 1, !isTyped || its.control == "search" { #expect(lines == nil) } else if case .words(let words)? = given?.said { #expect(lines == [words]) } else { #expect((lines == nil) == (given == nil)) }
            return given
        }
        func is_(_ its: (said: Said, by: OutlineHandlers.Decider?)?, _ said: Said, _ by: OutlineHandlers.Decider? = nil) -> Bool { its.map { $0.said == said && $0.by == by } == true }
        let north = Said.words("in the north room")
        #expect(try await is_(carried(north), north))
        #expect(try await carried(.words("I don't mind when")) == nil, "it wasn't told that")
        #expect(try await is_(carried(north, BoxPick(words: "I don't mind when")), .words("I don't mind when"), .localLayer))
        #expect(try await is_(carried(north, BoxPick(words: "in the north room")), north))
        // Home knows of something for it that isn't let in there.
        #expect(try await carried(north, BoxPick(words: "the Harrisville one", note: 0)) == nil)
        for said in [north, .option("Steady"), .isOn(true)] {
            #expect(try await carried(said) { $1.autocomplete = ["email"] } == nil, "a detail")
            #expect(try await carried(said) { home, _ in (home.picker as? Hold.Asked)?.fails = true } == nil, "nobody could read it")
        }
        // A search takes what it was told and nothing else, and nobody is asked about it.
        #expect(try await is_(carried(north, BoxPick(words: "I don't mind when")) { $1.control = "search" }, north))
        #expect(try await carried(.words("I don't mind when"), BoxPick(words: "I don't mind when")) { $1.control = "search" } == nil)
        // One of several, and a box to tick.
        for said in [Said.option("Steady"), .isOn(true), .isOn(false)] { #expect(try await is_(carried(said), said)) }
        #expect(try await is_(carried(.option("Steady"), BoxPick(words: "I don't mind when", answer: 0)), .option("Slow"), .localLayer))
        #expect(try await is_(carried(.option("Steady"), BoxPick(words: "I don't mind when", answer: 1)), .option("Steady")))
        #expect(try await is_(carried(.isOn(false), BoxPick(words: "I don't mind when", answer: 0)), .isOn(true), .localLayer))
        #expect(try await carried(.option("Steady"), BoxPick(words: "nobody said this", answer: 0)) == nil)
    }

    /// Picks the one it's told of the first list, and nothing after it, and notes how many steps the outside agent had taken by each question.
    final class Late: Chooser {
        let pick: ChoiceOption.ID?, outside: Filling
        var asked: [[ChoiceOption]] = [], after: [Int] = []
        var dropped: Int { 0 }
        init(_ pick: ChoiceOption.ID?, _ outside: Filling) { (self.pick, self.outside) = (pick, outside) }
        func choose(_ options: [ChoiceOption], task: String) async throws -> ChoiceOption.ID? {
            asked.append(options)
            after.append(outside.taken)
            return options.first { $0.id == pick }?.id
        }
    }

    @Test("Orchestrator: where the ask keeps the pick for the person too, the outside agent goes on in the page of one drawn, which stands for their pick there; it's given the same whatever they pick, or if they pick nothing, and they're asked once its gate has shut")
    func orchestratorKeepsThePick() async throws {
        var sent: [[String]] = []
        for pick in ["copperlane-books", "wickersby-dental", nil] {
            let its = Filling(), phone = Late(pick, its)
            let ran = try await Hand.run(Self.site, "Invoice one of my clients, to be paid by card", [Hand.written("Payment", "card")], outlined: true, with: { options in
                Self.sets(&options, 1)
                (options.keepsThePick, options.chooser) = ({ _ in true }, phone)
            }, first: { _ in its }, then: { _ in MaskedRunTests.Going() })
            let doubled = try #require(ran.record.doubled, "\(ran.report)")
            #expect(doubled.steps > 1 && doubled.pages == 2 && doubled.end == .sends && doubled.filled == ["a number"], "\(doubled)\n\(ran.report)")
            #expect(phone.asked.first?.map(\.id) == Self.site.items.map(\.id) && phone.after.first == ran.outside, "\(phone.asked) \(phone.after)")
            if let pick { #expect(ran.committed?.first == "Client: \(Self.site.item(pick)?.name ?? "")" && ran.end == .lastPage, "\(ran.committed ?? [])\n\(ran.report)") } else { #expect(ran.committed == nil) }
            sent.append(ran.sent)
        }
        #expect(Set(sent).count == 1 && sent[0].count > 1)
    }

    @Test("Orchestrator: only an agent that may be shown such a page is told so, on every outlined errand alike, whether or not it is; the one at home, which never is, isn't")
    func orchestratorTells() async throws {
        var outside: [Set<String>] = [], inside: Set<String> = []
        for (client, place) in [("Wickersby Dental", 1), ("Copperlane Books", 0)] {
            let its = Filling(), home = Filling(after: 0)
            _ = try await Self.run(client, draws: place, { its }, inside: { home })
            outside.append(its.instructions)
            inside.formUnion(home.instructions)
            // Nor does it hear of anything that was done there.
            #expect(its.known == [0, 1, 2, 3, 4] && home.known == [0])
        }
        let plain = OutlineScreen.instructions(width: OutlineLayout.width, height: OutlineLayout.height)
        #expect(Set(outside) == [[plain + " " + OutlineScreen.standsIn]] && inside == [plain])
    }

    @Test("It takes an outline, and an agent inside that finishes the run")
    func refuses() async throws {
        for change in [{ $0.outline = nil }, { $0.finisher = nil }] as [@MainActor (inout Orchestrator.Options) -> Void] {
            let error = await #expect(throws: Refusal.self) {
                _ = try await Hand.run(Self.site, Self.ask("Wickersby Dental"), Self.facts("Wickersby Dental"), outlined: true, with: { options in
                    options.doubles = true
                    change(&options)
                }, first: { $0 }, then: { $0 })
            }
            #expect(error?.description.contains("in place of the one that's picked only on an outline") == true, "\(error?.description ?? "none")")
        }
    }
}
