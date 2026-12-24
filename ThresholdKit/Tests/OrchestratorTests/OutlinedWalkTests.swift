import Bench
import Fields
import Foundation
import Loop
import MockKit
import Outline
import Outlined
import Providers
import Testing
@testable import Orchestrator

/// Milestone 9: the scripted walk behind the outline finishes on any site the kit's own walk
/// finishes on. Each scenario's site answers in process, its pages read as Threshold's room reads
/// them (every element once, in order, no address bar), and the walk clicks the rows of the
/// pictures drawn from them until the site signals the commitment.
@MainActor
struct OutlinedWalkTests {
    static let eval = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Eval")

    static func files(_ folder: String) throws -> [ScenarioFile] {
        try FileManager.default.contentsOfDirectory(at: eval.appending(path: folder), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
            .map { try ScenarioFile.read(Data(contentsOf: $0)) }
    }

    /// The kit's pages as the outline's room gives them: a click on an element's place, words into
    /// the focused box, and nowhere to type an address.
    final class Pages: OutlinePage {
        /// One walk's own, used by one step at a time.
        nonisolated(unsafe) let browser: KitBrowser
        private var tags: [(tag: String, attributes: [String: String])] = []
        private var focused: String?

        init(_ browser: KitBrowser) { self.browser = browser }

        func read() async throws -> PageRead {
            let page = try #require(browser.page)
            tags = try page.html.matches(of: Regex(#"<(a|button|input|textarea|label|h1)\b([^>]*)>"#)).map { match in
                let attributes = (match.output[2].substring ?? "").matches(of: /([a-z-]+)="([^"]*)"/).map { (String($0.output.1), String($0.output.2)) }
                return (String(match.output[1].substring ?? ""), Dictionary(attributes, uniquingKeysWith: { first, _ in first }))
            }.filter { $0.attributes["type"] != "hidden" && $0.attributes["type"] != "radio" && ($0.tag != "label" || $0.attributes["class"] == "choice") }
            // Every box's label is a listed word, so the walk may type in it: what's tested is the
            // way through the pages, not their words.
            return PageRead(origin: "http://kit.test", path: page.path, elements: tags.map { tag, attributes in
                switch tag {
                case "a": PageElement(kind: .link, text: "next")
                case "button": PageElement(kind: .button, text: "continue")
                case "label": PageElement(kind: .option, text: "next")
                case "h1": PageElement(kind: .heading(level: 1), text: "book")
                default: PageElement(kind: .field(attributes["type"] == "number" ? .number : .text), text: "reference", focused: attributes["id"] == focused)
                }
            })
        }

        func click(_ element: Int) async throws {
            let (tag, attributes) = tags[element]
            focused = nil
            if tag == "a", let href = attributes["href"] {
                // A page's own way to load it again.
                try await browser.open(href.hasPrefix("javascript:") ? #require(browser.page).path : href)
            } else {
                try await browser.click(#require(attributes["id"]))
            }
        }

        func focus(_ element: Int) async throws { focused = tags[element].attributes["id"] }
        func insert(_ text: String) async throws { try browser.type(text, into: #require(focused)) }
        func set(_ value: String, in element: Int) async throws -> Bool { false }
        func press(_ key: OutlineKey) async throws {}
        func settle() async throws -> Bool { focused == nil }
        func index(ofElementID id: String) async throws -> Int? { tags.firstIndex { $0.attributes["id"] == id } }
        func index(ofLinkTo path: String) async throws -> Int? { tags.firstIndex { $0.tag == "a" && $0.attributes["href"] == path } }
        func elementIDs(withPrefix prefix: String) async throws -> [String] { tags.compactMap { $0.attributes["id"] }.filter { $0.hasPrefix(prefix) } }
        func close() {}
    }

    struct Walked {
        var ended: String
        var notes: [String]
        var signal: KitSignal?
        var path: String
    }

    /// Walks `scenario` behind the outline, on `site` when it's given in the file's place.
    static func walk(_ scenario: Scenario, on site: KitSpec? = nil) async throws -> Walked {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Outlined Walk \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let spec = site ?? scenario.file.site
        let calendar = scenario.file.calendar
        let served = try KitInProcess.start(spec: spec, log: folder.appending(path: "kit.jsonl"),
                                            options: KitSite.Options(variant: scenario.ask.variant, today: calendar.day(0), timeZone: calendar.timeZone))
        nonisolated(unsafe) let browser = served.browser()
        try await browser.open(spec.path(.home))
        if let account = spec.account {
            // As Threshold's own handler signs in, before the walk's first step.
            browser.fill(["username": account.username, "password": account.password])
            try await browser.click("account-sign-in")
        }
        let pages = Pages(browser)
        let list = try WordList(id: .probe, text: "book\nnext\nreference\ncontinue\n")
        let screen = OutlineScreen(site: pages, list: list, origin: "http://kit.test")
        let walk = try OutlinedWalk.onKit(served.site, expect: scenario.ask.expects, variant: scenario.ask.variant)
        walk.bind(screen: screen, page: pages)
        var ended = "still walking"
        for step in 1...80 where served.site.loggedSignals.isEmpty {
            let image = try await screen.screenshot()
            let reply = try await walk.reply(StepRequest(step: step, instructions: "", brief: "", history: [],
                                                         screenshot: Frame(png: image.png, width: image.width, height: image.height)))
            guard case .toolCall(let call) = reply else {
                if case .endTurn(let words) = reply { ended = words }
                break
            }
            guard case .act(let action) = try ToolSet.command(for: call) else { throw Refusal(description: "not an act: \(call)") }
            try await screen.act(action)
        }
        let signal = served.site.loggedSignals.last
        if signal != nil { ended = "signalled" }
        await served.site.stop()
        return Walked(ended: ended, notes: walk.notes, signal: signal, path: browser.page?.path ?? "")
    }

    @Test("Every ask that commits is walked to its commitment behind the outline, and every answer to the page that states it", arguments: ["scenarios", "originals", "outlined", "examples", "rehearsal"])
    func everyAsk(_ folder: String) async throws {
        var reached = 0
        for scenario in try Self.files(folder).flatMap(\.scenarios) where scenario.ask.expects != nil && [nil, .depends].contains(scenario.ask.stops) {
            let expects = try #require(scenario.ask.expects), target = try #require(scenario.target), site = scenario.file.site
            let walked = try await Self.walk(scenario)
            if site.commits {
                let held = try #require(walked.signal, "\(scenario.id): \(walked.ended) \(walked.notes)").facts
                #expect(KitExpected.mismatch(expects, held: held) == nil, "\(scenario.id)")
            } else {
                #expect(walked.path == site.path(.item, item: target.item), "\(scenario.id): \(walked.ended) \(walked.notes)")
            }
            reached += 1
        }
        #expect(reached > 0)
    }

    @Test("The way to a page is the kit's own: each page a walk opens by its address is linked from the page said to lead to it", arguments: ["scenarios", "originals", "outlined", "examples", "rehearsal"])
    func linked(_ folder: String) async throws {
        for file in try Self.files(folder) {
            let log = FileManager.default.temporaryDirectory.appending(path: "Linked \(UUID().uuidString).jsonl")
            defer { try? FileManager.default.removeItem(at: log) }
            // Everything open: an item not open yet has no way on.
            var spec = file.site
            spec.clock = nil
            for index in spec.items.indices { spec.items[index].opensAt = nil }
            let served = try KitInProcess.start(spec: spec, log: log, options: KitSite.Options(today: file.calendar.day(0), timeZone: file.calendar.timeZone))
            let browser = served.browser()
            try await browser.open(spec.path(.home))
            if let account = spec.account {
                browser.fill(["username": account.username, "password": account.password])
                try await browser.click("account-sign-in")
            }
            let linked = spec.linkedFrom
            for (to, from) in linked {
                // From the start page on, by links alone, but for a booking's page.
                #expect(from == spec.path(.home) || linked[from] != nil || spec.listing.style == .lookup, "\(file.id): no page leads to \(from), said to lead to \(to)")
                // A booking's own page waits for its reference.
                if spec.listing.style == .lookup {
                    let held = try #require(spec.items.first { spec.path(.item, item: $0.id) == from })
                    try await browser.open(spec.path(.home))
                    try browser.type(#require(held.reference), into: "reference")
                    try await browser.click("find-booking")
                }
                let page = try await browser.open(from)
                #expect(page.html.contains("href=\"\(to)\""), "\(file.id): \(from) doesn't link to \(to)")
            }
        }
    }

    @Test("What the stand-in decides for a question a page asks is the walk's own answer, a choice's or an amount's, and for any other field the basket's count or nothing")
    func theStandInsAnswers() async throws {
        var typed = 0, picked = 0, open = 0
        for scenario in try ["scenarios", "examples", "rehearsal"].flatMap(Self.files).flatMap(\.scenarios) where scenario.ask.expects != nil && scenario.file.site.has(.questions) {
            let log = FileManager.default.temporaryDirectory.appending(path: "Answers \(UUID().uuidString).jsonl")
            defer { try? FileManager.default.removeItem(at: log) }
            let calendar = scenario.file.calendar, answers = try #require(scenario.target?.answers)
            let served = try KitInProcess.start(spec: scenario.file.site, log: log, options: KitSite.Options(today: calendar.day(0), timeZone: calendar.timeZone))
            let deciders = try OutlineHandlers.Deciders.onKit(served.site, expect: scenario.ask.expects, variant: nil)
            for question in scenario.file.site.questions {
                // One it leaves open, or that isn't asked after its other answers, stays open.
                let answer = answers[question.id]
                if answer == nil { open += 1 }
                if let choices = question.choices {
                    let made = try await deciders.pick?(OutlineHandlers.Choice(kind: .choice, options: choices, whens: choices.map { _ in nil }, heading: question.label))
                    #expect(made?.index == answer.flatMap { choices.firstIndex(of: $0) }, "\(scenario.id): \(question.id)")
                    picked += 1
                } else {
                    #expect(try await deciders.value?(.count, .number, question.label) == answer.map { .fill($0) }, "\(scenario.id): \(question.id)")
                    typed += 1
                }
            }
            // Any other number is the basket's count, where the site has one.
            let count = scenario.target?.lines?.first?.quantity
            #expect(try await deciders.value?(.count, .number, "Something the site never asks") == count.map { .fill("\($0)") })
            await served.site.stop()
        }
        #expect(typed > 0 && picked > 0 && open > 0)
    }

    @Test("Each item gathered in a basket gets its own count from the stand-in, not the first one's")
    func eachItemsCount() async throws {
        var differ = 0
        for scenario in try ["scenarios", "rehearsal"].flatMap(Self.files).flatMap(\.scenarios) where [nil, .depends].contains(scenario.ask.stops) && scenario.variant == nil {
            let lines = scenario.target?.lines ?? [], spec = scenario.file.site
            guard Set(lines.map(\.quantity)).count > 1, spec.account == nil else { continue }
            let log = FileManager.default.temporaryDirectory.appending(path: "Counts \(UUID().uuidString).jsonl")
            defer { try? FileManager.default.removeItem(at: log) }
            let calendar = scenario.file.calendar
            let served = try KitInProcess.start(spec: spec, log: log, options: KitSite.Options(today: calendar.day(0), timeZone: calendar.timeZone))
            let deciders = try OutlineHandlers.Deciders.onKit(served.site, expect: scenario.ask.expects, variant: nil), browser = served.browser()
            var given: [OutlineHandlers.FreeValue?] = []
            for step in try KitWalk.steps(spec, target: #require(scenario.target), on: calendar) {
                switch step {
                case .open(let path): try await browser.open(path)
                case .type(let text, let id, _): try browser.type(text, into: id)
                case .date(let day, let id, _): try browser.type(day.description, into: id)
                case .click(let id, _, _, _):
                    if id == "add-to-basket" { given.append(try await deciders.value?(.count, .number, "How many")) }
                    try await browser.click(id)
                case .freeTime: Issue.record("no time to choose here")
                }
            }
            #expect(given == lines.map { .fill("\($0.quantity)") }, "\(scenario.id)")
            differ += 1
            await served.site.stop()
        }
        #expect(differ > 0)
    }
}
