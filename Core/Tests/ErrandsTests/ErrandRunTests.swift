import CleanRoom
@testable import Errands
import Foundation
import Mask
import Testing

/// A messenger of three pages, in memory. It writes down what it gets as the kit's sites do.
@MainActor
private final class Messenger: SitePage {
    var at = "list", box = "", sent: [String] = [], record: Record
    /// What the page says of itself on its last step, such as a price.
    var says = ""
    init(_ record: Record) { self.record = record }

    func read() async throws -> Page {
        switch at {
        case "list": return Page(title: "Chat", lines: [Line(.heading, "Messages", place: 0), Line(.link, "Hettie Calloway", place: 1), Line(.link, "Morwen", place: 2)])
        case "write": return Page(title: "Hettie Calloway", lines: [Line(.heading, "Hettie Calloway", place: 0), Line(.box, "Message", holds: box, place: 1), Line(.button, "Review", place: 2)])
        case "review": return Page(title: "Review", lines: [Line(.text, "To", place: 0), Line(.text, "Hettie Calloway", place: 1), Line(.text, box, place: 2), Line(.text, says, place: 3), Line(.button, "Send", place: 4)])
        default: return Page(title: "Sent", lines: [Line(.heading, "Sent to Hettie", place: 0)])
        }
    }

    func act(_ deed: Deed) async throws {
        switch (at, deed) {
        case ("list", .press(1)): at = "write"
        case ("write", .write(let words, 1)): box = words
        case ("write", .press(2)): got("/draft", "text=\(words(box))"); at = "review"
        case ("review", .press(4)): got("/send", "to=Hettie"); at = "sent"
        case (_, .back): throw Snag.first
        default: throw Snag.gone
        }
    }

    private func words(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: .alphanumerics)! }
    private func got(_ path: String, _ body: String) {
        sent.append(path + "?" + body)
        let line = try! JSONSerialization.data(withJSONObject: ["kind": "request", "method": "POST", "target": path, "body": body, "headers": [["accept", "*/*"]]])
        try! ((try? Data(contentsOf: record.siteLog)) ?? Data() + []).appending(line).write(to: record.siteLog)
    }
}

private extension Data {
    func appending(_ line: Data) -> Data { self + line + Data([0x0A]) }
}

/// Hettie is Robin, both ways, and a fault where one is planted.
private struct Swap: Masking {
    var forgets = -1, unswapped = false, blind = false
    let count = Counter()
    final class Counter: @unchecked Sendable { var value = 0 }

    func hide(_ words: String) -> String { words.replacingOccurrences(of: "Hettie", with: "Robin").replacingOccurrences(of: "Calloway", with: "Ashdown") }
    func told() async throws -> String { hide("Let Hettie know \"Just left, Hettie.\"") }
    func shown(_ page: Page) async throws -> Page {
        count.value += 1
        guard count.value != forgets else { return numbered(page) }
        var page = numbered(page)
        page.title = hide(page.title)
        for index in page.lines.indices { page.lines[index].words = hide(page.lines[index].words); page.lines[index].holds = page.lines[index].holds.map(hide) }
        return page
    }
    /// From 11, so a number is never by chance a place.
    func numbered(_ page: Page) -> Page {
        var page = page
        for index in page.lines.indices where ![.heading, .text, .picture].contains(page.lines[index].kind) { page.lines[index].number = 11 + index }
        return page
    }
    func real(_ words: String, for line: Line?) async throws -> String { unswapped ? words : words.replacingOccurrences(of: "Robin", with: "Hettie") }
    func madeUp(in sent: String) -> [String] { blind ? [] : ["Robin", "Ashdown"].filter(sent.contains) }
}

@MainActor
private final class Script: Doing {
    var answers: [Answer], heard: [String] = []
    init(_ answers: [Answer]) { self.answers = answers }
    func answer(_ asking: Asking, turn: Int) async throws -> Answer { heard.append(asking.words); return answers.isEmpty ? Answer(note: "", done: "Out of answers.") : answers.removeFirst() }
}

@MainActor
private final class Yes: Approving {
    var sheets: [Sheet] = [], agrees = true, meanwhile: () -> Void = {}
    func says(_ sheet: Sheet) async throws -> Bool { sheets.append(sheet); meanwhile(); return agrees }
}

@MainActor
struct ErrandRunTests {
    private let folder = URL.temporaryDirectory.appending(path: "errand-\(UUID().uuidString)")
    private static let whole = [
        Answer(steps: [.init(.press, 12)], note: "Opened Robin's messages"),
        Answer(steps: [.init(.write, 12, words: "Just left, Robin."), .init(.press, 13)], note: "Wrote it"),
        Answer(steps: [.init(.final, 15)], note: "Sending"),
        Answer(note: "", done: "Robin has your message."),
    ]

    private func run(_ mask: Swap = Swap(), _ answers: [Answer] = whole, agrees: Bool = true, changes: Bool = false) async throws -> (Ending, Messenger, Script, Yes, RecordCheck) {
        let record = try Record(folder), page = Messenger(record), claude = Script(answers), person = Yes()
        person.agrees = agrees
        if changes { person.meanwhile = { page.says = "It costs 40 more" } }
        try record.secrets(.init(real: ["Hettie", "Calloway"], madeUp: ["Robin", "Ashdown"]))
        let errand = Errand(ask: "Let Hettie know", site: "Chat", today: Date(timeIntervalSince1970: 1_765_281_600))
        let ending = try await ErrandRun(errand, site: "chat.test", mask: mask, page: page, claude: claude, person: person, record: record).run()
        return (ending, page, claude, person, try RecordCheck(of: folder))
    }

    @Test func anErrandGetsToItsLastPage() async throws {
        let (ending, page, claude, person, check) = try await run()
        #expect(ending == .done("Hettie has your message."))
        #expect(page.sent == ["/draft?text=Just%20left%2C%20Hettie%2E", "/send?to=Hettie"])
        #expect(person.sheets.count == 1 && person.sheets[0].press == "Send" && person.sheets[0].lines.contains("Hettie Calloway") && person.sheets[0].lines.contains("Just left, Hettie."))
        #expect(claude.heard.count == 4 && claude.heard[2].contains("2. Wrote it") && claude.heard[2].contains("Robin Ashdown") && claude.heard[0].contains("Today is Tuesday"))
        #expect(check.isClean && check.controls[0] > 0 && check.controls[1] > 0)
    }

    @Test func aForgottenPageIsFound() async throws {
        let (_, _, _, _, check) = try await run(Swap(forgets: 2))
        #expect(!check.isClean && !check.toClaude.isEmpty && check.toSite.isEmpty)
        #expect(check.toClaude.contains { $0.secret == "Calloway" && $0.file.hasPrefix("002") })
    }

    @Test func aStepThatWasntSwappedNeverLeaves() async throws {
        let (ending, page, _, _, check) = try await run(Swap(unswapped: true))
        #expect(ending == .heldBack(.madeUp) && page.sent.isEmpty && page.box.isEmpty)
        #expect(check.toSite.isEmpty)
    }

    @Test func oneThatLeavesIsFoundAtTheSite() async throws {
        let (_, page, _, _, check) = try await run(Swap(unswapped: true, blind: true))
        #expect(page.sent.first?.contains("Robin") == true)
        #expect(!check.isClean && check.toSite.map(\.secret) == ["Robin"])
    }

    @Test func aNoMeansNothingIsSent() async throws {
        let (ending, page, _, _, _) = try await run(agrees: false)
        #expect(ending == .declined && !page.sent.contains { $0.hasPrefix("/send") })
    }

    @Test func aPageThatChangedSinceTheSheetIsntPressed() async throws {
        let (_, page, claude, person, _) = try await run(changes: true)
        #expect(person.sheets.count == 1 && claude.heard.last!.contains(Talk.leftOver))
        #expect(!page.sent.contains { $0.hasPrefix("/send") })
    }

    @Test func stepsStopWhereThePageChanged() async throws {
        let (_, page, claude, _, _) = try await run(Swap(), [Answer(steps: [.init(.press, 12), .init(.press, 13)], note: "Both"), Answer(note: "", done: "No.")])
        #expect(page.at == "write" && claude.heard[1].contains("1. Both (Threshold: 1 of 2 steps were done, then: \(Talk.leftOver))"))
    }

    @Test func whatDoesntFitIsSaidInOurWords() async throws {
        let (_, _, claude, _, _) = try await run(Swap(), [Answer(steps: [.init(.write, 12, words: "x")], note: "a"), Answer(steps: [.init(.press, 99)], note: "b"), Answer(steps: [.init(.back)], note: "c"), Answer(note: "d")])
        #expect(claude.heard[2].contains(Talk.noSuchLine) && claude.heard[3].contains(Talk.went(Snag.first)) && claude.heard[4].contains(Talk.nothingAsked))
    }

    @Test func answersReadFromTheTool() {
        let answer = Answer(["note": "n", "steps": [["do": "write", "number": 3, "words": "w"], ["do": "press", "number": 4.0], ["do": "fly"], ["do": "back"]]])
        #expect(answer == Answer(steps: [.init(.write, 3, words: "w"), .init(.press, 4)], note: "n"))
    }

    @Test func claudeIsToldNeitherPlaceNorPurpose() {
        let page = Page(title: "T", lines: [Line(.box, "Full name", holds: "", number: 1, place: 77, asks: ["cc-name"]), Line(.box, "Day", number: 2, place: 78, asks: ["date"]), Line(.choice, "Small", question: "Size", group: 0, isOn: true, number: 3, place: 79)])
        #expect(Talk.words(of: page) == "Title: T\n[1] box: Full name, empty\n[2] box: Day (a date as 2026-01-31), empty\nSize:\n[3] answer: Small (chosen)")
    }
}

struct GateTests {
    private func passing(_ request: JSONValue, kind: String = "Document") -> Gate.Passing {
        Gate.passing(["requestId": "1", "resourceType": .string(kind), "request": request], site: "http://chat.test") { words in ["Robin", "%52obin"].filter(words.contains) }
    }

    @Test func whatHoldsAMadeUpDetailStays() {
        #expect(passing(["method": "GET", "url": "http://chat.test/?q=Hettie"]).heldBack == nil)
        #expect(passing(["method": "GET", "url": "http://chat.test/?q=Robin"]).heldBack == .madeUp)
        #expect(passing(["method": "GET", "url": "http://chat.test/", "urlFragment": "#Robin"]).heldBack == .madeUp)
        #expect(passing(["method": "POST", "url": "http://chat.test/", "postData": "a=Robin"]).heldBack == .madeUp)
        #expect(passing(["method": "POST", "url": "http://chat.test/", "hasPostData": true, "postDataEntries": [["bytes": .string(Data("a=Robin".utf8).base64EncodedString())]]], kind: "Ping").heldBack == .madeUp)
        #expect(passing(["method": "GET", "url": "http://other.test/Robin"], kind: "Image").heldBack == .madeUp)
    }

    @Test func whatCantBeReadOrIsForAnotherSiteStays() {
        #expect(passing(["method": "POST", "url": "http://chat.test/", "hasPostData": true]).heldBack == .unreadable)
        #expect(passing(["method": "POST", "url": "http://chat.test/", "hasPostData": true, "postDataEntries": [["bytes": "YQ=="], [:]]]).heldBack == .unreadable)
        #expect(passing(["method": "GET", "url": "http://chat.test.evil.test/"]).heldBack == .elsewhere)
        #expect(passing(["method": "GET", "url": "https://chat.test/"]).heldBack == .elsewhere)
        #expect(passing(["method": "GET", "url": "data:image/png;base64,AAAA"], kind: "Image").heldBack == nil)
    }
}
