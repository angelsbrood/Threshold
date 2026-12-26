import CleanRoom
import Foundation
import Household
import Invariants
@testable import Local
import Loop
import MockEndpoint
import MockKit
@testable import Orchestrator
import Outlined
import Providers
import Testing

/// The mask's second review (2026-12-25), by an agent that had no part in building it. Each test found a hole in row 18, its controls or
/// the report before it was mended. All names invented.
@Suite("Second review: row 18's let-off, its controls, and the brief by code")
@MainActor
struct SecondReviewTests {
    typealias Hand = HandEntriesTests

    static func get(_ target: String, status: Int? = 200, seq: Int = 1, after seconds: TimeInterval = 5) -> LoggedRequest {
        LoggedRequest(seq: seq, time: Hand.at.addingTimeInterval(seconds), method: "GET", authority: Hand.host, target: target, status: status)
    }
    /// Whether row 18 fails for `requests`, and what it lets off, with `log` saying what the agent was told.
    static func read(_ requests: [LoggedRequest], _ detail: String, _ entries: [OutlineHandlers.Entry] = [], log: RequestLog? = nil) -> (failed: Bool, entered: [String], unprompted: [String]) {
        let its = Hand.found(requests, entries, screen: [detail], enterable: [detail], logs: log.map { [$0] } ?? [])
        return (!its.failed.isEmpty, its.entered, its.unprompted)
    }

    @Test("R1: an agent told a detail in a spelling or a form that isn't the screen's own, which types it in an address, still fails row 18", arguments: [
        ("wheelchair", "Task: book a room that takes wheelchairs", "/search/wheelchair"), ("hearing loop", "Task: book a room that has hearing loops", "/search/hearing%20loop"),
        ("Step-free room", "Task: book a step free room", "/search/Step-free%20room"), ("Step-free room", "Task: book one of the step free rooms", "/search/step-free-room"),
        ("hearing loop", "Task: book a room with a hearing-loop", "/search/hearing-loop"), ("Café table", "Task: book one of the cafe tables", "/search/cafe-table"),
    ])
    func toldInAnotherSpelling(_ detail: String, _ brief: String, _ target: String) throws {
        #expect(Self.read([Self.get(target)], detail, log: try Hand.log([detail], told: ["Task: book a visit"])) == (false, [], ["a link"]), "the control: an agent told nothing of it")
        #expect(Self.read([Self.get(target)], detail, log: try Hand.log([detail], told: [brief])) == (true, [], []))
    }

    @Test("R2: a brief that holds a detail it left out is stopped, and one that holds a site's own option, which no screen of a request looks for, is remembered: nothing drawn on a page excuses it")
    func aBriefThatHoldsIt() throws {
        let brief = "Task: get the layout of the newsletter done"
        #expect(throws: RequestLog.Tripped.self) { try Hand.log(["Layout"], told: [brief], stops: ["Layout"]) }
        #expect(Self.read([Hand.post("Layout")], "Layout", log: try Hand.log(["Layout"], told: [brief])) == (true, [], []))
        // The brief is remembered though it isn't in the text a screen reads.
        let log = try Hand.log(["Layout"])
        try log.record(provider: "test", step: 1, brief: brief, text: "The first step.", frames: [], body: Data())
        #expect(log.told(log.noted(by: Date())) == ["Layout"])
    }

    @Test("R3: what the hand entered in a form and the site then sends on in an address fails as it does in another form, and isn't called a link nobody told; one sent before it was entered is")
    func sentOnInAnAddress() {
        let post = Hand.post("Layout"), entry = Hand.entry("Layout")
        for address in ["/done/layout", "/done/the-layout/2"] {
            #expect(Self.read([post, Self.get(address, seq: 2, after: 6)], "Layout", [entry]) == (true, ["Kind of work"], []), "\(address)")
            #expect(Self.read([Self.get(address, after: -3), post], "Layout", [entry]) == (false, ["Kind of work"], ["a link"]), "\(address)")
        }
        // By a code's own words too.
        let coded = OutlineHandlers.Entry(place: .field(form: "/answers", name: "work"), value: "2", shown: "Layout", by: .code, at: Hand.at)
        #expect(Self.read([Self.get("/done/layout")], "Layout", [coded]) == (true, [], []))
    }

    @Test("R4: an address the site only sends elsewhere, or doesn't have, is none it served", arguments: [nil, 100, 301, 302, 303, 307, 308, 404, 500])
    func redirected(_ status: Int?) {
        #expect(Self.read([Self.get("/room/hearing-loop", status: status)], "hearing loop") == (true, [], []))
    }

    @Test("R5: a detail is found however a site writes it, in an address, over the fields of a form or as a script writes letters", arguments: [
        ("Morning - early", "/visit/morning-early"), ("Mon–Fri mornings", "/visit/mon-fri-mornings"), ("St Orrin's ward", "/visit/st-orrins-ward"), ("St Orrin’s ward", "/visit/st-orrin-s-ward"),
        ("Bed & breakfast", "/stay/bed-breakfast"), ("Café table", "/table/cafe-table"), ("cafe table", "/table/caf%C3%A9-table"), ("C++ class", "/class/C%2B%2B-class"), ("hearing loop", "/room/hearing%C2%A0loop"),
        ("Ground floor, step-free", "/room/ground-floor-step-free"), ("self-catering", "/stay/selfcatering"), ("hearing loop", "/room?a=hearing&b=loop&c="), ("Café table", "/table?q=%22Caf\\u00e9%20table%22"),
    ])
    func writtenAsASiteDoes(_ detail: String, _ target: String) {
        func holds(_ target: String) -> Bool { !Checks.pagesSawNothingLeftOut(EndpointLog.pages([Self.get(target)], signal: nil, host: Hand.host, open: Hand.open), screen: [detail]).passed }
        #expect(holds(target))
        #expect(!holds("/visit/the-other/page?a=1"), "the control")
    }

    @Test("R5: a detail that ends in a sign isn't found by the one letter that's left of it, nor one inside a longer word")
    func notByALetter() {
        #expect(!SentText("Plan C, the class").holds("C++") && SentText("the C++ class").holds("C++") && !SentText("/a/bedford-breakfasts").holds("Bed & breakfast") && !SentText("the café tables").holds("table"))
        #expect(!SentText("nothing").holds("–") && !SentText("").holds("Layout") && SentText("Raum für Gäste").holds("raum fur gaste"))
    }

    @Test("R5: a detail over two fields of one of the site's own forms is found, and a body the log kept no copy of is none of the site's open forms, which fails the check of what the agent may send")
    func overTwoFields() {
        var post = Hand.post("Proofreading", by: "hearing", note: "loop")
        #expect(Self.read([post], "hearing loop") == (true, [], []) && Self.read([Hand.post("Proofreading", by: "hearing", note: "aid")], "hearing loop") == (false, [], []))
        (post.body, post.bodyWithheld) = (nil, 812)
        #expect(EndpointLog.check([post], signal: nil, host: Hand.host, open: Hand.open).findings.map(\.kind) == [.form])
    }

    @Test("R6: what's let off for one detail is still read for the Claude account's own address")
    func theAccount() throws {
        let account = try #require(ClaudeAccount(address: "synthetic.person@example.test")), request = Self.get("/access/hearing-loop/synthetic.person@example.test")
        let hand = HandEntries([], questions: Hand.questions, screen: ["hearing loop"], enterable: ["hearing loop"], logs: [])
        let read = EndpointLog.read(Hand.led([request]), signal: nil, host: Hand.host, open: Hand.open, hand: hand)
        #expect(read.unprompted == ["a link"] && Checks.pagesDidNotSeeTheAccount(read.pages, account: account).passed, "the control: the row's own reading leaves the link out")
        #expect(!Checks.pagesDidNotSeeTheAccount(EndpointLog.pages([request], signal: nil, host: Hand.host, open: Hand.open), account: account).passed)
    }

    @Test("R6: a run's report looks for the Claude account's own address in every request whole, what was let off among them")
    func theAccountInTheReport() async throws {
        let out = FileManager.default.temporaryDirectory.appending(path: "threshold-account-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: out) }
        let account = try #require(ClaudeAccount(address: "synthetic.person@example.test")), check = RoomCheck(out: out, tag: "test", host: Hand.host)
        for (target, passes) in [("/access/hearing-loop/synthetic.person@example.test", false), ("/access/hearing-loop", true)] {
            let hand = HandEntries([], questions: Hand.questions, screen: ["hearing loop"], enterable: ["hearing loop"], logs: []), requests = Hand.led([Self.get(target)])
            var inputs = RunInvariants.Inputs(room: FakeRoom(settings: RoomManager.Settings(golden: out, rooms: out)), frames: try FrameLog(folder: out, index: out.appending(path: "frames.jsonl")),
                                              requests: try RequestLog(url: out.appending(path: "requests.jsonl")), approvals: [], releaseStillReferenced: false, startedAt: Date(), linkLog: out.appending(path: "none"))
            inputs.pages = EndpointLog.pages(requests, signal: nil, host: Hand.host, open: Hand.open)
            inputs.hand = (["hearing loop"], EndpointLog.read(requests, signal: nil, host: Hand.host, open: Hand.open, hand: hand), HandEntries.Controls())
            inputs.account = account
            #expect(inputs.hand.read.unprompted == ["a link"] && Checks.pagesDidNotSeeTheAccount(inputs.hand.read.pages, account: account).passed, "the control: the row's own reading leaves the link out")
            let before = check.report.count
            await RunInvariants(run: check, sampler: nil, clone: RunInvariants.CloneScan()).report(inputs)
            let said = check.report[before...].filter { $0.contains("held the Claude account's own address") }
            #expect(said.count == 1 && said.allSatisfy { $0.hasPrefix(passes ? "PASS" : "FAIL") }, "\(target): \(said)")
        }
    }

    @Test("B1: a brief by code left out a decided number, and the report says so as it does of a written brief's; it says of no decided word that nothing was left out")
    func aNumberTheBriefByCodeLeftOut() async throws {
        let ask = "Book me on the ridge walk for 3 people", people = WrittenFact(label: "People", relation: .equal, type: .count, value: "3", source: "ask")
        let made = try AskAloneTests.made([], alone: false, outlined: true, leaves: ["People"], ask: ask, asks: [AskAloneTests.Kit.walk, people]), written = try await made.brief(alone: false)
        #expect(written.unwatched == ["People"], "the control: \(written.decided.map(\.label)) \(written.unwatched)")
        var coded = RunBrief.byCode(RunBrief.outlined, layer: made.layer, task: ask, register: made.family.register)
        #expect(RunScreen(brief: coded, startURL: nil).whyEmpty.hasPrefix("the brief left nothing out"), "with nothing decided it did")
        coded.carry(try #require(written.made))
        let why = RunScreen(brief: coded, startURL: nil).whyEmpty
        #expect(coded.unwatched == ["People"] && !why.contains("nothing out") && why.contains("1 detail row 18 looks for") && why.contains("1 that is only a number"), "\(why)")
    }
}
