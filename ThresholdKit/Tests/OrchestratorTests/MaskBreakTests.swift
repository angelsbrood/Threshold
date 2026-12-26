import CleanRoom
import AppKit
import Fields
import Foundation
import Household
import Invariants
import Link
@testable import Local
import Loop
import MockEndpoint
import MockKit
@testable import Orchestrator
import Outline
@testable import Outlined
import Providers
import Testing

/// The review of the mask (2026-12-25), by an agent that had no part in building it: what the mask's own tests couldn't see.
/// Each holds the safe thing, and each found a hole, or looked for one, before it was mended.
@Suite("Mask break: the run", .serialized)
@MainActor
struct MaskBreakTests {
    typealias Asked = AskAloneTests
    typealias Kit = RunHomeNotesTests
    typealias Hand = HandEntriesTests

    // MARK: B. A line of the ask's that goes with a question only a note brings on

    /// Settles the item by the ask, and answers one question from a note that speaks of it.
    final class Picks: OptionChooser, @unchecked Sendable {
        var name: String { "picks" }
        func answer(to label: String, ask: String, others: [String], facts: [String]) async throws -> OptionChoice { OptionChoice(options: facts.map { _ in 0 }, none: 1) }
        func choose(_ request: OptionRequest) async throws -> SourcedChoice {
            let count = 1 + request.notes.count + request.facts.count
            func picked(_ option: Int, from source: Int) -> SourcedChoice {
                SourcedChoice(scores: OptionChoice(options: request.options.indices.map { $0 == option ? 0.9 : 0.02 }, none: 0.05), sources: (0..<count).map { $0 == source ? 0.9 : 0.01 }, unsourced: 0.02)
            }
            if request.question == "Packed lunch", let note = request.notes.firstIndex(where: { $0.contains("lunch") }) { return picked(0, from: 1 + note) }
            if let item = request.options.firstIndex(where: { $0.hasPrefix("Ridge walk") }) { return picked(item, from: 0) }
            return SourcedChoice(scores: OptionChoice(options: request.options.map { _ in 0.02 }, none: 0.9), sources: Array(repeating: 0.01, count: count), unsourced: 0.9)
        }
    }

    @Test("B: an ask's own yes, on a site with an optional question a note answers")
    func aLineGoes() async throws {
        var site = Asked.site
        site.items[1].option = KitOption(label: "Dog", values: ["Yes", "No"])
        site.pages = site.pages.map { page in if case .questions(let questions) = page { .questions(questions + [KitQuestion(id: "lunch", label: "Packed lunch", style: .choice, choices: ["Yes", "No"], optional: true)]) } else { page } }
        let ask = "Book me on the ridge walk, and yes to photographs", asks = [Kit.walk, WrittenFact(label: "Photographs", relation: .equal, type: .text, value: "yes", source: "ask")]
        func sent(_ entries: [Compartment.Entry]) async throws -> Orchestrator.Sent {
            var made = try Asked.made(entries, alone: true, outlined: true, phone: Kit.Phone(["Group": "Slow", "Start from": "Grange", "Packed lunch": "Yes"]), ask: ask, asks: asks, site: site)
            let facts = made.layer.facts!
            made.layer = LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: ScriptedJudge(), drawer: made.layer.drawer, wire: nil, fixes: made.layer.fixes,
                                    facts: FactsLayer(decided: facts.decided, chooser: Picks(), needs: facts.needs, pairer: facts.pairer))
            return try await made.sent()
        }
        let without = try await sent([]), with = try await sent([Asked.entry(.note, "I always want the packed lunch.")]), other = try await sent([Asked.entry(.note, "I owe Ada a day out.")])
        print("B without: asked \(without.asked), stop \(without.stop ?? "none")\n\(without.text)\nB with: asked \(with.asked), stop \(with.stop ?? "none")\n\(with.text)")
        #expect(other.text == without.text)
        #expect(with.text == without.text, "B")
    }

    // MARK: F, H, I. Row 18

    @Test("F: what was kept back, entered by the hand at the form's own address and sent to its button's")
    func anotherAddress() throws {
        // The control: the same entry at the address it went to fails.
        #expect(Hand.found([Hand.post("Layout")], [Hand.entry("Layout")], enterable: []) == ([1], [], []))
        let found = Hand.found([Hand.post("Layout")], [Hand.entry("Layout", form: "/draft")], enterable: [])
        #expect(found.failed == [1], "F \(found)")
        let twice = Hand.found([Hand.post("Layout"), Hand.post("Layout", seq: 2, after: 9)], [Hand.entry("Layout", form: "/draft")])
        #expect(twice.unprompted.isEmpty, "F, enterable: \(twice)")
        // And the row's own controls all hold beside it.
        let hand = HandEntries([Hand.entry("Layout", form: "/draft")], questions: Hand.questions, screen: ["Layout"], enterable: [], logs: [try Hand.log(["Layout"])])
        let controls = hand.controls(signal: nil, signInPosts: [], host: Hand.host, open: Hand.open, catalog: [])
        print("F controls: \(controls.count), hold \(controls.filter(\.holds).count)")
        let broken = controls.filter { !$0.holds }.map(\.way)
        #expect(broken.isEmpty, "F: the controls \(broken)")
    }

    @Test("H: a left-out phrase of two words in an address, as sites write them")
    func slugs() {
        func get(_ target: String) -> LoggedRequest { LoggedRequest(seq: 1, time: Hand.at.addingTimeInterval(1), method: "GET", authority: Hand.host, target: target) }
        for target in ["/access/hearing%20loop", "/access/hearing-loop", "/access/hearing_loop", "/access/hearingloop", "/search?q=hearing+loop", "/search?q=hearing-loop", "/search?q=hearing%2520loop", "/search?q=hearing+loop&pct=100%"] {
            let found = Hand.found([get(target)], [], screen: ["hearing loop"], enterable: [])
            #expect(found.failed == [1], "H \(target)")
        }
        let link = Hand.Entry(place: .link, value: "/access/hearing-loop", by: .code, at: Hand.at), found = Hand.found([get("/access/hearing-loop")], [link], screen: ["hearing loop"], enterable: [])
        #expect(found.failed == [1], "H, a kept-back answer followed by the hand: \(found)")
    }

    @Test("J: a body the log kept as base64, which is any that isn't plain text")
    func unreadBody() {
        let body = Data("--x\r\nname=note\r\n\r\nLayout for mum\r\n--x--".utf8).base64EncodedString()
        let sent = LoggedRequest(seq: 1, time: Hand.at.addingTimeInterval(1), method: "POST", authority: Hand.host, target: "/answers", body: body, bodyEncoding: "base64")
        let found = Hand.found([sent], [], enterable: [])
        #expect(found.failed == [1], "J \(found)")
    }

    @Test("I: a form that sends a code for its option")
    func codes() {
        // The hand chose "Layout", which was kept back; the site's radio sends "2".
        let found = Hand.found([Hand.post("2")], [Hand.Entry(place: .field(form: "/answers", name: "work"), value: "2", shown: "Layout", by: .code, at: Hand.at)], enterable: [])
        #expect(found.failed == [1], "I \(found)")
    }
}
