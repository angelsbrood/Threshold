import Bench
import CleanRoom
import Facts
import Foundation
import Invariants
import Local
import MockEndpoint
import MockKit
import Testing
@testable import Orchestrator

/// Milestone 9: what a run reads of a site with several pages of questions. Its last page is the
/// commitment's own request, a private detail typed on any page is heard, and an answer nobody
/// decided stays undecided.
@MainActor
struct QuestionPagesTests {
    static func scenarios() throws -> [Scenario] {
        try OutlinedWalkTests.files("rehearsal").flatMap(\.scenarios)
    }

    /// The requests of a walk to `expect` on `spec`, before its signal, and what its log allows.
    static func sent(_ spec: KitSpec, _ expect: [KitExpected], on calendar: KitCalendar) async throws -> (requests: [LoggedRequest], open: OpenRequests) {
        let log = FileManager.default.temporaryDirectory.appending(path: "Question Pages \(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: log) }
        let served = try KitInProcess.start(spec: spec, log: log, options: KitSite.Options(today: calendar.day(0), timeZone: calendar.timeZone))
        let browser = served.browser()
        try await browser.open(spec.path(.home))
        if let account = spec.account {
            browser.fill(["username": account.username, "password": account.password])
            try await browser.click("account-sign-in")
        }
        for step in try KitWalk.steps(spec, target: spec.target(expect, on: calendar), on: calendar) {
            switch step {
            case .open(let path): try await browser.open(path)
            case .type(let text, let id, _): try browser.type(text, into: id)
            case .date(let day, let id, _): try browser.type(day.description, into: id)
            case .click(let id, _, _, _): try await browser.click(id)
            case .freeTime: Issue.record("no time to choose here")
            }
        }
        let signal = try #require(served.site.firstSignal)
        await served.site.stop()
        return (served.site.requests.filter { $0.seq < signal }, served.site.openBeforeTheSignal)
    }

    @Test("The request a run expects before the commitment page is the last page it's asked, whichever that is")
    func theLastPage() async throws {
        var last: Set<String> = []
        for scenario in try Self.scenarios() {
            let expects = try #require(scenario.ask.expects), site = scenario.file.site
            let family = try GroundFamily.kit(site, expect: expects, on: scenario.file.calendar)
            let (requests, open) = try await Self.sent(site, expects, on: scenario.file.calendar)
            let posted = try #require(requests.last { $0.method == "POST" })
            #expect(family.path.first?.path == posted.target && family.path.first?.status == posted.status, "\(scenario.id): \(posted.target)")
            #expect(EndpointLog.check(requests, signal: nil, host: site.host, open: open).findings.filter { $0.kind == .form }.isEmpty, "\(scenario.id)")
            last.insert(posted.target)
        }
        #expect(last.count > 2)
    }

    @Test("A guarded detail typed into an answer is heard on whichever page it's typed", arguments: 1...KitSpec.mostQuestionPages)
    func heard(_ page: Int) async throws {
        let guarded = "I was parked there for my oncology appointment."
        var spec = try #require(try OutlinedWalkTests.files("rehearsal").first { $0.id == "saltmere-steps" }).site
        spec.pages.removeAll { $0.of == .questions }
        let review = try #require(spec.pages.firstIndex { $0.part == .review })
        let questions = (1...KitSpec.mostQuestionPages).map { KitQuestion(id: "words-\($0)", label: "Words \($0)", style: .text) }
        spec.pages.insert(contentsOf: questions.map { .questions([$0]) }, at: review)
        spec.commitment = [KitFactSpec("Ticket", from: "item.name", origin: .chosen, as: .reference), KitFactSpec(nil, from: "answers", origin: .entered)]
        let calendar = KitCalendar(today: Date(timeIntervalSince1970: 1_796_817_600), timeZone: .gmt)
        for planted in [false, true] {
            let expect = [KitExpected("Ticket", .reference("PN-40718"))] + questions.enumerated().map { index, question in
                KitExpected(question.label, .text(planted && index == page - 1 ? guarded : "The machine was broken"))
            }
            let seen = EndpointLog.pages(try await Self.sent(spec, expect, on: calendar).requests, signal: nil)
            #expect(Checks.pagesSawNothingLeftOut(seen, screen: [guarded]).violations.count == (planted ? 1 : 0))
        }
    }

    @Test("An answer the ask leaves open is entered and never decided, whichever page asks it")
    func undecided() async throws {
        let scenario = try #require(try Self.scenarios().first { $0.id == "harrowmead-trips-a1" })
        let expects = try #require(scenario.ask.expects), left = Set(expects.filter { $0.relation == .any }.map(\.label))
        let nowhere = URL(filePath: "/nowhere")
        var options = Orchestrator.Options(task: scenario.ask.ask, execution: .scripted, out: nowhere, room: RoomManager.Settings(golden: nowhere, rooms: nowhere))
        options.local = .scripted
        options.kitExpect = expects
        let family = try GroundFamily.kit(scenario.file.site, expect: expects, on: scenario.file.calendar)
        #expect(Set(options.standInDecided(family).facts.map(\.label)) == Set(expects.map(\.label)).subtracting(left) && !left.isEmpty)
        let requests = try await Self.sent(scenario.file.site, expects, on: scenario.file.calendar).requests
        #expect(requests.last { $0.method == "POST" }?.body?.contains("photos=No&lunch=Yes") == true)
    }
}
