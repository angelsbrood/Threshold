import AppKit
import CleanRoom
import Envelope
import Facts
import Foundation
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
        init(after steps: Int = .max) { self.steps = steps }
        func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
            instructions.insert(request.instructions)
            taken += 1
            let reply = try await going.step(request, log: log), image = try #require(NSBitmapImageRep(data: request.screenshot.png))
            known.append(request.history.count)
            guard taken <= steps else { return .endTurn("I've stopped here.") }
            func click(_ x: Int, _ y: Int) -> StepReply { .toolCall(ToolCall(name: "click", arguments: ["x": .int(x), "y": .int(y)])) }
            if left == nil, let button = MaskedRunTests.Going.controls(image).buttons.last {
                left = try Hand.Picking.options(image).suffix(1).map { click($0.x, $0.y) }
                    + [click(60, button.y - OutlineLayout.rowHeight), .toolCall(ToolCall(name: "type", arguments: ["text": "2"])), click(button.x, button.y)]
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
                let ran = try await Self.run(client, draws: place), doubled = try #require(ran.record.doubled, "\(ran.report)")
                #expect(doubled.of == 4 && doubled.place == place && doubled.isThePick == (client == "Copperlane Books" && place == 1) && doubled.end == .sends && doubled.steps == 5 && doubled.pages == 2 && doubled.filled == ["one of 2", "a number"], "\(doubled)\n\(ran.report)")
                #expect(ran.outside == 5 && ran.record.finished?.cause == .question && ran.record.finished?.question?.kind == .choice, "\(ran.report)")
                #expect(ran.end == .lastPage && ran.committed == ["Client: \(client)", "Payment: Card"] && ran.marked == [], "\(ran.committed ?? [])\n\(ran.report)")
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
            await #expect(throws: Refusal.self) {
                _ = try await Hand.run(Self.site, Self.ask("Wickersby Dental"), Self.facts("Wickersby Dental"), outlined: true, with: { options in
                    options.doubles = true
                    change(&options)
                }, first: { $0 }, then: { $0 })
            }
        }
    }
}
