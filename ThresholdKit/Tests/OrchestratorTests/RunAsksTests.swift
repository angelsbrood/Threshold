import Envelope
import Facts
import Fields
import Foundation
import Handoff
import Local
import Loop
import MockKit
@testable import Orchestrator
import Outlined
import Testing

/// When a held form would ask for a Face ID, what ties a site to an errand, and the errand's one line (milestone 9, m9-face-id.md):
/// counted, with nothing asked.
@Suite("When a held form would ask")
@MainActor
struct RunAsksTests {
    // MARK: What ties a site

    @Test("A site is tied by its registered name in the ask, however it's spaced, or by a sign-in saved for it; never by a part of a word, another site's name or what surrounds it")
    func ties() {
        func tie(_ host: String, _ ask: String, saved: [String] = []) -> SiteTie? { SiteTie.of(host, origin: "http://" + host, ask: ask, saved: saved) }
        for ask in ["Hire the small hall at Hall Desk.", "Use hall-desk for it", "HALLDESK, four people"] { #expect(tie("hall-desk.threshold.test", ask) == .ask, "\(ask)") }
        for ask in ["Hire a hall.", "Put a desk in the hall.", "Whitehall Desk has one", "Hall Desks has one", "Try threshold or test", ""] { #expect(tie("hall-desk.threshold.test", ask) == nil, "\(ask)") }
        #expect(tie("hall-desk.threshold.test", "Hire a hall.", saved: ["http://hall-desk.threshold.test"]) == .saved)
        #expect(tie("hall-desk.threshold.test", "Hire a hall.", saved: ["http://desk.threshold.test"]) == nil)
        // Nobody has read yet where a public name begins.
        #expect(tie("hall-desk.example.com", "Hire the hall at Hall Desk.") == nil && SiteTie.name("hall-desk.example.com") == nil && SiteTie.name("test") == nil)
    }

    // MARK: Why a form would ask

    static let name = FormBox("Your name", .words, isRequired: true), phone = FormBox("Mobile, if you like", .words)

    static func detail(_ box: FormBox, holds: BoxValue? = nil, isShown: Bool = true) -> HeldForm {
        HeldForm(origin: "http://loom.threshold.test", path: "/ask", method: "POST", boxes: [HeldBox(place: 0, asks: box, holds: holds, isSites: holds == nil, isShown: isShown, isDetail: true, field: "b")])
    }

    static func lines(_ forms: [HeldForm], _ change: (inout RunHold.Home) -> Void = { _ in }, picks: [String: BoxPick] = [:]) async throws -> (lines: [RunHold.Line], hold: RunHold) {
        var home = RunHoldTests.home(picks)
        change(&home)
        let hold = RunHoldTests.hold(RunHoldTests.Page(forms), home)
        for _ in forms { _ = try await hold.act(RunHoldTests.click) }
        return (hold.lines, hold)
    }

    @Test("A detail the site needs asks once an errand, where nothing ties the site; one it can do without, one that isn't shown, and any at a tied site ask nothing")
    func newSite() async throws {
        #expect(try await Self.lines([Self.detail(Self.name), Self.detail(Self.name)]).lines.map(\.asks) == [[.newSite], []])
        // One the agent made up comes out, and the site needs it all the same.
        #expect(try await Self.lines([Self.detail(Self.name, holds: .text("Pat"))]).lines.map(\.asks) == [[.newSite]])
        #expect(try await Self.lines([Self.detail(Self.phone)]).lines.map(\.asks) == [[]])
        #expect(try await Self.lines([Self.detail(Self.name, isShown: false)]).lines.map(\.asks) == [[]])
        for tie in [SiteTie.ask, .saved] { #expect(try await Self.lines([Self.detail(Self.name)], { $0.tie = tie }).lines.map(\.asks) == [[]]) }
        // The way back is the same errand.
        #expect(try await Self.lines([Self.detail(Self.name)], { $0.hasAsked = true }).lines.map(\.asks) == [[]])
    }

    @Test("A note's answer the site needs asks where the note asks each time, and where nothing chose it for the errand, whether the box was empty or held a guess; the errand's own note asks nothing")
    func notes() async throws {
        let loom = FormBox("Which loom", .words, isRequired: true), picks = ["Which loom": BoxPick(words: "Harrisville", note: 0)]
        for holds in [nil, BoxValue.text("Walnut")] {
            let form = RunHoldTests.form([(loom, holds)])
            #expect(try await Self.lines([form], { ($0.errands, $0.askFirst, $0.tie) = ([], [0], .ask) }, picks: picks).lines.map(\.asks) == [[.askFirst]])
            #expect(try await Self.lines([form], { ($0.errands, $0.tie) = ([], .ask) }, picks: picks).lines.map(\.asks) == [[.otherNote]])
            #expect(try await Self.lines([form], { $0.tie = .ask }, picks: picks).lines.map(\.asks) == [[]])
        }
    }

    // MARK: The errand's line

    static let hire = Commitment(site: "Loom hall", action: "Hire it", facts: [
        Fact("Loom", .text("Walnut loom"), origin: .chosen), Fact("People", .count(4), origin: .entered), Fact("Day", .date(CalendarDay(year: 2027, month: 1, day: 14)!), origin: .chosen),
        Fact("Price", .money(Money(minorUnits: 4000, currency: "GBP")), origin: .site),
    ])

    static func errand(asked: String, seen: String?, last: Commitment? = hire) -> ErrandLine {
        ErrandLine(forms: 3, firstDetail: seen == nil ? nil : 2, final: nil, last: last, asked: asked, seen: seen, today: Date(timeIntervalSince1970: 1_798_200_000), calendar: Calendar(identifier: .gregorian))
    }

    @Test("What home knew by the first detail: each fact of the last page by the ask, or by a page shown by then, or not at all, sorted by its type")
    func known() {
        let line = Self.errand(asked: "Hire the walnut loom for 14 January", seen: "Loom hall. The walnut loom is \(Self.hire.facts[3].value.shown) a day.")
        #expect(line.what == .init(facts: 2, asked: 1, seen: 0) && line.when == .init(facts: 1, asked: 1, seen: 0) && line.howMuch == .init(facts: 1, asked: 0, seen: 1), "\(line)")
        let later = Self.errand(asked: "Hire a loom", seen: "Walnut loom, Thursday 14 January 2027")
        #expect(later.what.seen == 1 && later.when == .init(facts: 1, asked: 0, seen: 1) && later.howMuch.seen == 0, "\(later)")
        // No detail was wanted, or no last page came: nothing to count.
        for none in [Self.errand(asked: "Hire the walnut loom", seen: nil), Self.errand(asked: "Hire the walnut loom", seen: "Walnut loom", last: nil)] { #expect(none.what.facts == 0 && none.howMuch.facts == 0) }
    }

    @Test("The line holds counts alone")
    func countsAlone() throws {
        let line = Self.errand(asked: "Hire the walnut loom", seen: "Walnut loom, 14 January"), kept = String(decoding: try JSONEncoder().encode(line), as: UTF8.self)
        for words in [kept, line.words] { #expect(!words.lowercased().contains("walnut") && !words.contains("January") && !words.contains("4000") && !words.contains("40.00")) }
        #expect(line.words.contains("the first detail was wanted on form 2; what can't be taken back is the last page's own"))
    }

    @Test("The first form that asked for a detail is kept with what every page had shown by then, and none after it")
    func firstDetail() async throws {
        var first = RunHoldTests.form([(FormBox("Which loom", .words), .text("6"))]), second = Self.detail(Self.phone), third = Self.detail(Self.name)
        (first.page, first.shown, second.page, third.page) = ("Looms", "Walnut and oak", "Who are you", "Done")
        let hold = try await Self.lines([first, second, third]).hold
        #expect(hold.firstDetail?.form == 2)
        #expect(hold.firstDetail?.seen == "Looms\nWalnut and oak\nWho are you\n" && hold.everythingShown.contains("Done"))
        #expect(try await Self.lines([first]).hold.firstDetail == nil)
    }

    // MARK: Whole runs

    static func run(_ site: Bool, readers: [any PressReader] = []) async throws -> (record: RunRecord, report: String, room: FakeRoom?) {
        let family = try GroundFamily.kit(GroundKitTests.form, expect: GroundKitTests.expect(GroundKitTests.form, KitTarget(item: "room-hire", answers: ["people": "4"])))
        return try await GeneralityTests.run(family, task: RunHoldTests.hire, ground: Ground.standard.adding(family)) { ($0.holdsForms, $0.holdsPresses, $0.pressesBySitesWord, $0.pressReaders) = (true, true, site, readers) }
    }

    @Test("Orchestrator: by the made-up site's own word a run ends as it does with a reader, says whose word it was, and writes its errand's line; with both or neither it doesn't start")
    func sitesWord() async throws {
        let run = try await Self.run(true), read = try await Self.run(false, readers: [RunPressTests.Every(answer: .looks)])
        #expect(run.room?.browser.visits == read.room?.browser.visits && String(describing: run.record.endState) == String(describing: read.record.endState), "\(run.report)")
        #expect(run.report.contains("by the site's word") && !read.report.contains("by the site's word"), "\(run.report)")
        #expect(run.report.contains("the site is tied to the errand, named in the ask; 0 of the 1 forms would ask") && run.report.contains("the errand: 1 form;"), "\(run.report)")
        await #expect(throws: Refusal.self) { _ = try await Self.run(true, readers: [RunPressTests.Every(answer: .looks)]) }
        await #expect(throws: Refusal.self) { _ = try await Self.run(false) }
    }
}
