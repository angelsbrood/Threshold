import Envelope
import Fields
import Foundation
import Handoff
import Local
import Loop
import MockKit
@testable import Orchestrator
import Outlined
import Providers
import Testing

/// What the web agent presses is held until home knows whether it can be taken back (milestone 9, m9-press.md; the planner,
/// 2026-12-25). The browser here is a test's: it says what's pressed and what waits, and keeps what left and what was refused.
@Suite("A run's held presses", .serialized)
@MainActor
struct RunPressTests {
    nonisolated static let site = "http://loom.threshold.test"

    static func page(_ pressed: String, _ more: String = "Loom hall", thing: PressedPage.Thing = .button, isCut: Bool = false, pays: Bool = false, opensAccount: Bool = false, holds: String = "6") -> PressedPage {
        PressedPage(origin: site, title: "Loom hall", lines: [.text(more), .pressed(pressed)], isCut: isCut, thing: thing, pays: pays, opensAccount: opensAccount, holds: holds)
    }
    static func request(_ id: String, _ method: String = "POST", _ path: String = "/order", names: Set<String>? = ["people"], type: String = "Fetch", origin: String = site) -> WaitingRequest {
        WaitingRequest(id: id, method: method, type: type, origin: origin, sort: names.map { .init(method, origin, path, names: $0) })
    }

    final class Browser: PressHold {
        let events: AsyncStream<PressEvent>
        let tell: AsyncStream<PressEvent>.Continuation
        /// What happened, in order: what left, what was refused, the end.
        private(set) var done: [String] = []
        /// What the page has given up on.
        var gone: Set<String> = []
        /// The page as it is now, and what a press once more sets off.
        var now: PressedPage?, again: [WaitingRequest] = []
        var isStuck = false
        init() { (events, tell) = AsyncStream.makeStream(of: PressEvent.self) }

        func letGo(_ request: WaitingRequest) async throws -> Bool {
            guard !gone.contains(request.id) else { return false }
            done.append("left \(request.id)")
            return true
        }
        func refuse(_ request: WaitingRequest) async throws {
            if isStuck { throw ToolCallError("no answer") }
            done.append("refused \(request.id)")
        }
        func page(box: Bool) async throws -> PressedPage? { now }
        func pressAgain() async throws -> Bool {
            done.append("pressed again")
            for request in again { tell.yield(.waiting(request)) }
            return true
        }
        func stop() async throws { done.append("off") }
        /// A press, and what it sets off.
        func press(_ page: PressedPage, _ requests: WaitingRequest...) {
            now = page
            tell.yield(page.thing == .link ? .link(page) : .thing(page, isAgain: false))
            for request in requests { tell.yield(.waiting(request)) }
        }
    }

    /// Says of each press what the test does, by its words; one the test doesn't name can't be taken back.
    final class Reader: PressReader, @unchecked Sendable {
        let name = "scripted", requests = 1
        private let answers: [String: PressAnswer]
        private(set) var read: [FormPress] = []
        /// What happens on the page while it's read.
        var meanwhile: (@Sendable () async -> Void)?
        init(_ answers: [String: PressAnswer]) { self.answers = answers }
        func read(_ press: FormPress) async throws -> PressAnswer {
            read.append(press)
            await meanwhile?()
            return answers[press.words ?? ""] ?? .done
        }
    }

    /// The person: what they were shown, and what they say.
    @MainActor final class Person {
        private(set) var shown: [(words: String?, isAgain: Bool)] = []
        var says = true
        var meanwhile: (() -> Void)?
        func ask(_ press: FormPress, _ isAgain: Bool) async throws -> Bool {
            shown.append((press.words, isAgain))
            meanwhile?()
            try await Task.sleep(for: .milliseconds(50))
            return says
        }
    }

    @MainActor final class Way { var isShut = false; var slept = Duration.zero }

    static func run(_ browser: Browser, _ reader: Reader, _ person: Person? = nil, _ way: Way = Way(), log: URL? = nil) -> RunPress {
        var home = RunPress.Home(readers: [reader])
        if let person { home.asks = { try await person.ask($0, $1) } }
        return RunPress(browser, home: home, log: log, slept: { way.slept }) { way.isShut = true }
    }

    static let click = Door.Action.click(x: 200, y: 300, button: .left, count: 1)

    /// Waits for `isSo`, for a minute at most: on a busy machine what takes a moment has taken more than two seconds.
    static func until(_ isSo: () -> Bool) async throws {
        for _ in 0..<6000 where !isSo() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(isSo())
    }

    // MARK: What code lets go by itself

    @Test("What a page sends before anything's pressed on it goes, and so does what it's drawn with, whenever it comes")
    func ownDoing() {
        var gate = PressGate()
        #expect(gate.way(Self.request("a")) == .go)
        gate.heard(.thing(Self.page("Order"), isAgain: false))
        for type in ["Image", "Stylesheet", "Font", "Script", "Media"] { #expect(gate.way(Self.request("b", "GET", type: type)) == .go) }
        // By its method alone: a picture's kind on something that's sent doesn't let it go, nor does one the browser doesn't name.
        #expect(gate.way(Self.request("c", "POST", type: "Image")) == .wait)
        #expect(gate.way(Self.request("d", "GET", type: "")) == .wait)
        gate.heard(.opened)
        #expect(gate.way(Self.request("e")) == .go)
    }

    @Test("After a plain link or in a box a plain read goes; after anything else nothing does", arguments: [("GET", "Document", true), ("HEAD", "Fetch", true), ("POST", "Fetch", false), ("POST", "Ping", false), ("DELETE", "XHR", false), ("", "Fetch", false)])
    func whatCounts(_ method: String, _ type: String, _ isRead: Bool) {
        let request = Self.request("a", method, type: type)
        for event in [PressEvent.link(Self.page("Looms", thing: .link)), .box] {
            var gate = PressGate()
            gate.heard(event)
            #expect(gate.way(request) == (isRead ? .go : .wait))
        }
        var gate = PressGate()
        gate.heard(.thing(Self.page("Order"), isAgain: false))
        #expect(gate.way(request) == .wait)
        // The browser hasn't told what was pressed.
        gate = PressGate()
        gate.begins(canPress: true)
        #expect(gate.way(request) == .wait)
    }

    @Test("A box's answer holds for the kinds it was asked about, while one writes in it, and for no other")
    func boxes() {
        var gate = PressGate()
        gate.begins(canPress: false)
        let saves = Self.request("a", "POST", "/draft", names: ["code"]), sends = Self.request("b", "POST", "/confirm", names: ["code"]), more = Self.request("c", "POST", "/draft", names: ["code", "final"])
        #expect(gate.way(saves) == .wait)
        gate.canBeTakenBack([saves])
        gate.begins(canPress: false)
        #expect(gate.way(saves) == .go)
        #expect(gate.way(sends) == .wait)
        #expect(gate.way(more) == .wait)
        #expect(gate.way(Self.request("d", names: nil)) == .wait)
        gate.begins(canPress: true)
        gate.begins(canPress: false)
        #expect(gate.way(saves) == .wait)
    }

    @Test("One whose names can't be read is like no other, so its answer is never used for the next")
    func nameless() {
        var gate = PressGate()
        gate.begins(canPress: false)
        gate.canBeTakenBack([Self.request("a", names: nil)])
        #expect(gate.way(Self.request("b", names: nil)) == .wait)
        #expect(PressGate.last(of: [Self.request("a", names: nil), Self.request("b", names: nil)]).goes.count == 2)
    }

    @Test("What the person said yes to goes once; what the page always sent goes on")
    func once() {
        var gate = PressGate()
        let counter = Self.request("n", "POST", "/count", names: ["at"]), order = Self.request("a")
        #expect(gate.way(counter) == .go)
        gate.heard(.thing(Self.page("Order"), isAgain: false))
        gate.approve([order])
        // However often: it isn't what they said yes to.
        for _ in 0..<2 { #expect(gate.way(counter) == .go) }
        #expect(gate.way(Self.request("b")) == .wait)
        // One whose names can't be read may be the same.
        #expect(gate.way(Self.request("g", names: nil)) == .wait)
        #expect(gate.way(Self.request("c", "GET")) == .go)
        #expect(gate.way(Self.request("d", "POST", "/receipt")) == .go)
        #expect(gate.way(Self.request("e", "POST", "/receipt")) == .wait)
        #expect(gate.yeses.map(\.id) == ["a", "c", "d"], "each that went by the yes, and not the page's own counter")
        // What the page gave up on never left: once more is the first time, but by no yes until it's known to be the same page.
        gate.gaveUp([order])
        #expect(gate.way(Self.request("f")) == .wait && gate.way(Self.request("h", "POST", "/other")) == .wait)
        #expect(gate.way(Self.request("i", "GET")) == .go && gate.way(counter) == .go)
        gate.approve([])
        #expect(gate.way(Self.request("j")) == .go && gate.way(Self.request("k")) == .wait)
        #expect(gate.yeses.map(\.id) == ["c", "d", "i", "j"] && gate.yeses.map(\.method) == ["GET", "POST", "GET", "POST"] && gate.yeses.map(\.path) == ["/order", "/receipt", "/order", "/order"])
    }

    @Test("What went by the person's yes is kept with when it went: over every press, and nothing home let go, nor what the person refused")
    func yeses() async throws {
        let browser = Browser(), person = Person(), run = Self.run(browser, Reader(["Search": .looks]), person)
        try await run.begins(Self.click)
        browser.press(Self.page("Search"), Self.request("a", "POST", "/looms"))
        try await Self.until { run.lines.count == 1 }
        #expect(run.yeses.isEmpty)
        for (index, id) in ["b", "c"].enumerated() {
            let before = Date()
            try await run.begins(Self.click)
            browser.press(Self.page("Order"), Self.request(id, "POST", "/" + id))
            try await Self.until { run.lines.count == 2 + index }
            #expect(run.yeses.map(\.id) == Array(["b", "c"].prefix(index + 1)) && run.yeses.last.map { $0.at > before && $0.at <= Date() && $0.path == "/" + id } == true, "\(run.yeses)")
        }
        person.says = false
        try await run.begins(Self.click)
        browser.press(Self.page("Order"), Self.request("d"))
        try await Self.until { run.lines.count == 4 }
        #expect(run.yeses.count == 2 && run.approvals == 2)
    }

    // MARK: Home's question

    @Test("What can be taken back goes, with all that follows, until something else is pressed; and home was shown the page")
    func harmless() async throws {
        let browser = Browser(), reader = Reader(["Search": .looks]), run = Self.run(browser, reader)
        try await run.begins(Self.click)
        browser.press(Self.page("Search", "Which loom?"), Self.request("a", "GET", "/looms", type: "Document"))
        try await Self.until { run.lines.count == 1 }
        try await run.settled()
        #expect(browser.done == ["left a"])
        browser.tell.yield(.waiting(Self.request("b", "POST", "/seen")))
        try await Self.until { browser.done.count == 2 }
        #expect(reader.read.map(\.text) == [FormPress(site: "loom.threshold.test", title: "Loom hall", lines: [.text("Which loom?"), .pressed("Search")]).text])
        #expect(run.lines == [RunPress.Line(press: 1, time: run.lines[0].time, what: "thing", waited: 1, by: "home", seconds: run.lines[0].seconds)])
        try await run.begins(Self.click)
        browser.press(Self.page("Search again"), Self.request("c", "GET"))
        try await Self.until { run.end != nil }
        #expect(browser.done.filter { $0.hasPrefix("left") } == ["left a", "left b"])
    }

    @Test("What can't be, or can't be told, ends the run where there's nobody to ask, and nothing more leaves", arguments: [PressAnswer.done, .unsaid])
    func nobody(_ answer: PressAnswer) async throws {
        let browser = Browser(), run = Self.run(browser, Reader(["Order": answer]))
        try await run.begins(Self.click)
        browser.press(Self.page("Order"), Self.request("a"), Self.request("b", "POST", "/count"))
        try await Self.until { browser.done.count == 2 }
        #expect(Set(browser.done) == ["refused a", "refused b"])
        await #expect(throws: RunPress.End.nobody.stop) { try await run.settled() }
        await #expect(throws: RunPress.End.nobody.stop) { try await run.begins(.wait(milliseconds: 1)) }
        browser.tell.yield(.waiting(Self.request("c", "GET")))
        browser.tell.yield(.waiting(Self.request("d", "GET", type: "Image")))
        try await Self.until { browser.done.count == 4 }
        #expect(browser.done.suffix(2).sorted() == ["left d", "refused c"])
        // Nor what another page sends of itself.
        browser.tell.yield(.opened)
        browser.tell.yield(.waiting(Self.request("e")))
        try await Self.until { browser.done.count == 5 }
        #expect(browser.done.last == "refused e")
    }

    @Test("The person's yes lets it go, their no doesn't")
    func thePerson() async throws {
        for says in [true, false] {
            let browser = Browser(), person = Person(), run = Self.run(browser, Reader([:]), person)
            person.says = says
            try await run.begins(Self.click)
            browser.press(Self.page("Order"), Self.request("a"))
            try await Self.until { browser.done.count == 1 }
            #expect(browser.done == [says ? "left a" : "refused a"])
            #expect(person.shown.map(\.words) == ["Order"])
            if says { try await run.settled() } else { await #expect(throws: RunPress.End.declined.stop) { try await run.settled() } }
        }
    }

    @Test("The same once more, after the person's yes, asks again and says so")
    func twice() async throws {
        let browser = Browser(), person = Person(), run = Self.run(browser, Reader([:]), person)
        try await run.begins(Self.click)
        browser.press(Self.page("Order"), Self.request("a"))
        try await Self.until { run.lines.count == 1 }
        browser.tell.yield(.waiting(Self.request("b")))
        try await Self.until { run.lines.count == 2 }
        #expect(person.shown.map(\.isAgain) == [false, true])
    }

    @Test("Of two of one kind that wait, the page having tried again, only the last goes")
    func theLast() async throws {
        let browser = Browser(), run = Self.run(browser, Reader([:]), Person())
        try await run.begins(Self.click)
        browser.press(Self.page("Order"), Self.request("a"))
        browser.tell.yield(.waiting(Self.request("b")))
        try await Self.until { browser.done.count == 2 }
        #expect(Set(browser.done) == ["refused a", "left b"])
    }

    // MARK: A page that gives up

    @Test("Given up by a page that's still the one they saw: pressed once more, and it goes once")
    func again() async throws {
        let browser = Browser(), person = Person(), run = Self.run(browser, Reader([:]), person)
        browser.gone = ["a"]
        browser.again = [Self.request("b")]
        try await run.begins(Self.click)
        browser.press(Self.page("Order"), Self.request("a"))
        try await Self.until { browser.done.contains("left b") }
        try await run.settled()
        #expect(browser.done == ["pressed again", "left b"])
        #expect(person.shown.count == 1)
        #expect(run.approvals == 1 && run.yeses.map(\.id) == ["b"], "one Face ID, and what the page gave up on isn't among what went by it")
        #expect(run.lines.map(\.gaveUp) == [1])
    }

    @Test("Given up by a page that says something else by then: they're shown that, and only then is it pressed")
    func changed() async throws {
        let browser = Browser(), person = Person(), run = Self.run(browser, Reader([:]), person)
        browser.gone = ["a"]
        browser.again = [Self.request("b")]
        let late = Self.page("Order", "Something went wrong. Try again?")
        person.meanwhile = { browser.now = late; person.meanwhile = { browser.gone = [] } }
        try await run.begins(Self.click)
        browser.press(Self.page("Order"), Self.request("a"))
        try await Self.until { run.end != nil || browser.done.contains("left b") }
        #expect(person.shown.count == 2 && run.approvals == 2 && run.yeses.map(\.id) == ["b"])
        #expect(browser.done == ["pressed again", "left b"])
    }

    @Test("Given up by a page that says the same and holds something else in a box, a 6 that's a 60 by then: nothing is pressed again, and nobody is asked for what they can't be shown")
    func another() async throws {
        let browser = Browser(), person = Person(), run = Self.run(browser, Reader([:]), person)
        browser.gone = ["a"]
        browser.again = [Self.request("b")]
        person.meanwhile = { browser.now = Self.page("Order", holds: "60") }
        try await run.begins(Self.click)
        browser.press(Self.page("Order"), Self.request("a"))
        try await Self.until { run.end != nil || browser.done.contains("left b") }
        #expect(run.end == .changed && person.shown.count == 1 && browser.done.isEmpty, "\(browser.done)")
        #expect(run.lines.map(\.by) == ["nobody"])
    }

    @Test("Sent anew by the page itself while they looked: with a box that holds something else by then neither goes, and the run ends", arguments: [["people"], nil] as [Set<String>?])
    func anew(_ names: Set<String>?) async throws {
        let browser = Browser(), person = Person(), run = Self.run(browser, Reader([:]), person)
        person.meanwhile = {
            browser.now = Self.page("Order", holds: "60")
            browser.tell.yield(.waiting(Self.request("b", names: names)))
        }
        try await run.begins(Self.click)
        browser.press(Self.page("Order"), Self.request("a", names: names))
        try await Self.until { browser.done.count == 2 }
        #expect(run.end == .changed && Set(browser.done) == ["refused a", "refused b"], "\(browser.done)")
    }

    @Test("What the page sends anew once it had given up waits for the next yes: on their no nothing has left")
    func between() async throws {
        let browser = Browser(), person = Person(), run = Self.run(browser, Reader([:]), person)
        browser.gone = ["a"]
        person.meanwhile = {
            browser.now = Self.page("Order", "Something went wrong. Try again?")
            person.meanwhile = {
                browser.tell.yield(.waiting(Self.request("b")))
                person.says = false
            }
        }
        try await run.begins(Self.click)
        browser.press(Self.page("Order"), Self.request("a"))
        try await Self.until { run.end != nil }
        try await Self.until { browser.done.contains("refused b") }
        #expect(run.end == .declined && person.shown.count == 2 && !browser.done.contains("left b"), "\(browser.done)")
    }

    @Test("Of what's written in a box nothing is pressed once more, whatever was pressed on the page before; still written in while they were asked, they're asked about what it holds now")
    func stillWriting() async throws {
        for isGone in [true, false] {
            let browser = Browser(), person = Person(), run = Self.run(browser, Reader([:]), person)
            browser.gone = isGone ? ["a"] : []
            browser.again = [Self.request("z", "POST", "/order")]
            if !isGone {
                person.meanwhile = {
                    browser.now = Self.page("How many", holds: "60")
                    browser.tell.yield(.waiting(Self.request("b", "POST", "/draft")))
                    person.meanwhile = nil
                }
            }
            try await run.begins(Self.click)
            browser.now = Self.page("How many")
            browser.tell.yield(.box)
            browser.tell.yield(.waiting(Self.request("a", "POST", "/draft")))
            try await Self.until { run.lines.count == 1 }
            #expect(run.end == nil && person.shown.count == (isGone ? 1 : 2), "\(person.shown)")
            #expect(browser.done == (isGone ? [] : ["refused a", "left b"]), "\(browser.done)")
        }
    }

    @Test("Where a part had left and the page gave up on the rest, nothing's pressed again")
    func parted() async throws {
        let browser = Browser(), run = Self.run(browser, Reader([:]), Person())
        browser.gone = ["b"]
        try await run.begins(Self.click)
        browser.press(Self.page("Order"), Self.request("a"), Self.request("b", "POST", "/pay"))
        try await Self.until { run.end == .parted }
        #expect(browser.done == ["left a"])
    }

    // MARK: What a page can do meanwhile

    @Test("A yes given while the Mac slept counts for nothing: what waited is refused")
    func slept() async throws {
        let browser = Browser(), person = Person(), way = Way(), run = Self.run(browser, Reader([:]), person, way)
        person.meanwhile = { way.slept = .seconds(600) }
        try await run.begins(Self.click)
        browser.press(Self.page("Order"), Self.request("a"))
        try await Self.until { browser.done.count == 1 }
        #expect(browser.done == ["refused a"])
        #expect(run.end == .slept && run.approvals == 1 && run.yeses.isEmpty, "the Face ID was taken all the same")
    }

    @Test("Nor does home's own answer, once the Mac slept while it read")
    func sleptWhileReading() async throws {
        let browser = Browser(), way = Way(), reader = Reader(["Search": .looks]), run = Self.run(browser, reader, Person(), way)
        reader.meanwhile = { await MainActor.run { way.slept = .seconds(600) } }
        try await run.begins(Self.click)
        browser.press(Self.page("Search"), Self.request("a"))
        try await Self.until { browser.done.count == 1 }
        #expect(browser.done == ["refused a"])
        #expect(run.end == .slept)
    }

    @Test("A page that says something else between the press and its click is read both ways")
    func bothWays() async throws {
        let browser = Browser(), reader = Reader(["Go on": .looks]), run = Self.run(browser, reader)
        try await run.begins(Self.click)
        browser.press(Self.page("Go on"))
        browser.tell.yield(.thing(Self.page("Order now"), isAgain: true))
        browser.tell.yield(.waiting(Self.request("a")))
        try await Self.until { browser.done.count == 1 }
        #expect(reader.read.map(\.words) == ["Go on", "Order now"])
        #expect(browser.done == ["refused a"])
    }

    @Test("The same where the page says so only while home reads the first")
    func whileReading() async throws {
        let browser = Browser(), reader = Reader(["Go on": .looks]), run = Self.run(browser, reader), tell = browser.tell, other = Self.page("Order now")
        reader.meanwhile = { tell.yield(.thing(other, isAgain: true)); try? await Task.sleep(for: .milliseconds(50)) }
        try await run.begins(Self.click)
        browser.press(Self.page("Go on"), Self.request("a"))
        try await Self.until { browser.done.count == 1 }
        #expect(browser.done == ["refused a"])
    }

    @Test("What a page puts off until something harmless is pressed is asked about by both presses")
    func putOff() async throws {
        let browser = Browser(), reader = Reader(["About us": .looks]), run = Self.run(browser, reader)
        try await run.begins(Self.click)
        browser.press(Self.page("Order"))
        try await run.begins(Self.click)
        browser.press(Self.page("About us", thing: .link), Self.request("a"))
        try await Self.until { browser.done.count == 1 }
        #expect(browser.done == ["refused a"])
        #expect(reader.read.map(\.words) == ["Order"])
    }

    @Test("A press on a page is kept until it's read, whether the next is the agent's to tell or the page's; a form home lets go stands in for the press that was held")
    func keptUntilRead() {
        let order = Self.page("Order"), about = Self.page("About us", thing: .link)
        for next in [PressEvent.link(about), .thing(about, isAgain: false)] {
            var gate = PressGate()
            gate.heard(.thing(order, isAgain: false))
            gate.heard(next)
            #expect(gate.asked == [order, about])
        }
        // The page's word of both can come after the agent began the second.
        for (next, isBegun) in [(PressEvent.box, true), (.chosen, true), (.box, false)] {
            var gate = PressGate()
            gate.heard(.thing(order, isAgain: false))
            if isBegun { gate.begins(canPress: true) }
            gate.heard(next)
            #expect(gate.asked == [order] && gate.pressed == .box)
        }
        var gate = PressGate()
        gate.heard(.thing(order, isAgain: false))
        gate.heard(.letGo(about))
        #expect(gate.asked == [about])
        // Another page's presses are its own: what the one before put off went with it.
        gate = PressGate()
        gate.heard(.thing(order, isAgain: false))
        gate.begins(canPress: true)
        gate.heard(.opened)
        gate.heard(.thing(about, isAgain: false))
        #expect(gate.asked == [about])
    }

    @Test("What waited when another page opened isn't let go as that page's own")
    func opened() async throws {
        let browser = Browser(), reader = Reader([:]), run = Self.run(browser, reader), tell = browser.tell
        reader.meanwhile = { tell.yield(.opened); try? await Task.sleep(for: .milliseconds(50)) }
        try await run.begins(Self.click)
        browser.press(Self.page("Looms", thing: .link), Self.request("a", type: "Ping"))
        try await Self.until { browser.done.count == 1 }
        #expect(browser.done == ["refused a"])
    }

    @Test("What another page sends of itself, while what was pressed before is still read, waits for that and goes as its own")
    func openedMeanwhile() async throws {
        let browser = Browser(), reader = Reader(["Search": .looks]), run = Self.run(browser, reader), tell = browser.tell, same = Self.request("b")
        reader.meanwhile = { tell.yield(.opened); tell.yield(.waiting(same)); try? await Task.sleep(for: .milliseconds(50)) }
        try await run.begins(Self.click)
        browser.press(Self.page("Search"), Self.request("a"))
        try await Self.until { browser.done.count == 2 }
        #expect(browser.done == ["left a", "left b"] && run.passed == 1 && run.lines.map(\.waited) == [1])
    }

    @Test("What was pressed may be told a moment after its request; never told, it can't be taken back")
    func told() async throws {
        let browser = Browser(), reader = Reader(["Search": .looks]), run = Self.run(browser, reader)
        try await run.begins(Self.click)
        browser.tell.yield(.waiting(Self.request("a")))
        try await Task.sleep(for: .milliseconds(100))
        #expect(browser.done.isEmpty)
        browser.press(Self.page("Search"))
        try await Self.until { browser.done == ["left a"] }
        // A link told late lets its plain read go with nothing read.
        try await run.begins(Self.click)
        browser.tell.yield(.waiting(Self.request("b", "GET")))
        try await Task.sleep(for: .milliseconds(100))
        browser.press(Self.page("Looms", thing: .link))
        try await Self.until { browser.done == ["left a", "left b"] }
        #expect(reader.read.count == 1)
        try await run.begins(Self.click)
        browser.tell.yield(.waiting(Self.request("c", "GET")))
        try await Self.until { run.end != nil && browser.done.count == 3 }
        #expect(browser.done.last == "refused c")
        #expect(reader.read.count == 1)
    }

    @Test("Code alone says no to a page that's too long, has a card's box, opens an account or posts a page elsewhere: nobody reads it",
          arguments: ["long", "pays", "account", "elsewhere"])
    func byCode(_ what: String) async throws {
        let page = Self.page("Go on", isCut: what == "long", pays: what == "pays", opensAccount: what == "account")
        let browser = Browser(), reader = Reader(["Go on": .looks]), run = Self.run(browser, reader)
        try await run.begins(Self.click)
        browser.press(page, Self.request("a", type: "Document", origin: what == "elsewhere" ? "http://elsewhere.threshold.test" : Self.site))
        try await Self.until { browser.done.count == 1 }
        #expect(browser.done == ["refused a"])
        #expect(reader.read.isEmpty)
    }

    @Test("Writing in a box: what's read is the page as it is once something waits, and one answer does for its kind")
    func writing() async throws {
        let browser = Browser(), reader = Reader(["Your message": .kept]), run = Self.run(browser, reader)
        try await run.begins(.type(text: "Hel"))
        browser.now = Self.page("Your message", "Half written", thing: .other)
        browser.tell.yield(.waiting(Self.request("a", "GET", "/places")))
        browser.tell.yield(.waiting(Self.request("b", "POST", "/draft")))
        try await Self.until { browser.done.count == 2 }
        try await run.begins(.type(text: "lo"))
        browser.tell.yield(.waiting(Self.request("c", "POST", "/draft")))
        try await Self.until { browser.done.count == 3 }
        #expect(browser.done == ["left a", "left b", "left c"])
        #expect(reader.read.count == 1)
    }

    @Test("An address, and the browser's own way back, are no press on the page: what they open is only read")
    func addresses() async throws {
        let browser = Browser(), reader = Reader([:]), run = Self.run(browser, reader)
        try await run.begins(.key(combination: "ctrl+l"))
        try await run.begins(.type(text: "loom.threshold.test\n"))
        browser.tell.yield(.waiting(Self.request("a", "GET", type: "Document")))
        try await Self.until { browser.done == ["left a"] }
        browser.tell.yield(.opened)
        try await run.begins(.key(combination: "alt+Left"))
        browser.tell.yield(.waiting(Self.request("b", "GET", type: "Document")))
        try await Self.until { browser.done == ["left a", "left b"] }
        #expect(reader.read.isEmpty)
        // The address is written: what comes next is the page's again.
        try await run.begins(.key(combination: "Return"))
        browser.tell.yield(.waiting(Self.request("c", "GET")))
        try await Self.until { browser.done.count == 3 }
        #expect(browser.done.last == "refused c")
        // With no way back between, too.
        let written = Browser(), next = Self.run(written, reader)
        try await next.begins(.key(combination: "ctrl+l"))
        try await next.begins(.type(text: "loom.threshold.test\n"))
        try await next.begins(.key(combination: "Return"))
        written.tell.yield(.waiting(Self.request("d", "GET")))
        try await Self.until { written.done == ["refused d"] }
        // Nor is an address written in a box on the page: what else is sent then isn't read as that page's.
        let other = Browser(), harmless = Reader(["Search": .looks]), last = Self.run(other, harmless)
        other.now = Self.page("Search")
        try await last.begins(.key(combination: "ctrl+l"))
        other.tell.yield(.waiting(Self.request("e")))
        try await Self.until { other.done == ["refused e"] && last.lines.count == 1 }
        #expect(last.lines.map(\.why) == ["untold"] && harmless.read.isEmpty)
    }

    @Test("An answer picked in a list's own window is writing in a box; after a button's press the same word changes nothing")
    func chosen() {
        var gate = PressGate()
        gate.begins(canPress: true)
        gate.heard(.chosen)
        #expect(gate.pressed == .box)
        gate.begins(canPress: true)
        gate.heard(.thing(Self.page("Order"), isAgain: false))
        gate.heard(.chosen)
        #expect(gate.pressed == .thing && gate.pages == [Self.page("Order")])
    }

    @Test("A made-up site's word is on each request, after code's own rules: one its last step alone sends asks, and so does one with a card's box whatever the site says")
    func sitesWord() async throws {
        for (path, pays, why) in [("/basket", false, nil), ("/order", false, "the site's word"), ("/basket", true, "payment")] as [(String, Bool, String?)] {
            let browser = Browser(), run = RunPress(browser, home: .init(readers: [], siteSays: { $0.sort?.path == "/basket" }), slept: { .zero }) {}
            try await run.begins(Self.click)
            browser.press(Self.page("Go on", pays: pays), Self.request("a", "POST", path))
            try await Self.until { browser.done.count == 1 }
            #expect(browser.done == [why == nil ? "left a" : "refused a"])
            #expect(run.lines.first?.why == why, "\(path) \(pays)")
        }
    }

    @Test("With nobody to read it, every press that sets something off is the person's to let go; a made-up site's word stands beside each, and decides nothing")
    func everyPressIsTheirs() async throws {
        let browser = Browser(), person = Person(), run = RunPress(browser, home: .init(readers: [], siteNotes: { $0.sort?.path == "/basket" }, asks: { try await person.ask($0, $1) }), slept: { .zero }) {}
        for (place, path) in ["/basket", "/order"].enumerated() {
            try await run.begins(Self.click)
            browser.press(Self.page("Go on \(place)"), Self.request("\(place)", "POST", path))
            try await Self.until { run.lines.count == place + 1 }
        }
        #expect(browser.done == ["left 0", "left 1"] && person.shown.map(\.words) == ["Go on 0", "Go on 1"])
        #expect(run.lines.map(\.site) == [true, false] && run.lines.allSatisfy { $0.by == RunPress.byThePerson })
        person.says = false
        try await run.begins(Self.click)
        browser.press(Self.page("Go on"), Self.request("c", "POST", "/basket"))
        try await Self.until { browser.done.last == "refused c" }
        #expect(run.lines.last?.site == true && run.end != nil, "the site's word doesn't let it go")
        // Without a site's word there's nothing beside it.
        let other = Browser(), plain = Self.run(other, Reader(["Search": .looks]))
        try await plain.begins(Self.click)
        other.press(Self.page("Search"), Self.request("a"))
        try await Self.until { plain.lines.count == 1 }
        #expect(plain.lines.map(\.site) == [nil])
    }

    @Test("What was pressed and has set nothing off by the end is the person's to let go as well, once, with a line of its own; on their no the run ends")
    func theirsAtTheEnd() async throws {
        for says in [true, false] {
            let browser = Browser(), person = Person(), run = RunPress(browser, home: .init(readers: [], asks: { try await person.ask($0, $1) }), slept: { .zero }) {}
            person.says = says
            try await run.begins(Self.click)
            browser.tell.yield(.thing(Self.page("Order"), isAgain: false))
            try await Self.until { run.gate.pressed == .thing }
            if says { try await run.stop() } else { await #expect(throws: RunPress.End.late.stop) { try await run.stop() } }
            #expect(person.shown.map(\.words) == ["Order"] && browser.done.contains("off") == says)
            #expect(run.approvals == (says ? 1 : 0))
            #expect(run.lines.map(\.by) == (says ? [RunPress.byThePerson] : []) && run.lines.allSatisfy { $0.waited == 0 && $0.press == 1 }, "\(run.lines)")
        }
    }

    @Test("Each press that waits says why home couldn't let it go: a reader's no, the same once more, or nobody told what was pressed")
    func why() async throws {
        let browser = Browser(), run = Self.run(browser, Reader(["Search": .looks]), Person())
        for (count, (words, request)) in [("Search", "a"), ("Order", "b")].enumerated() {
            try await run.begins(Self.click)
            browser.press(Self.page(words), Self.request(request))
            try await Self.until { run.lines.count == count + 1 }
        }
        browser.tell.yield(.waiting(Self.request("c")))
        try await Self.until { run.lines.count == 3 }
        #expect(run.lines.map(\.why) == [nil, "read", "again"])
        let other = Browser(), untold = Self.run(other, Reader([:]))
        try await untold.begins(Self.click)
        other.tell.yield(.waiting(Self.request("a")))
        try await Self.until { untold.lines.count == 1 }
        #expect(untold.lines.map(\.why) == ["untold"])
    }

    // MARK: The end

    @Test("A box written in last is read at the end too, since it can put off what it sends; not where its kind was read, and one that's gone ends the run")
    func boxAtTheEnd() async throws {
        for (words, isLate) in [("Your message", false), ("The code", true)] {
            let browser = Browser(), reader = Reader(["Your message": .kept]), run = Self.run(browser, reader)
            browser.now = Self.page(words, thing: .other)
            try await run.begins(.type(text: "Hel"))
            if isLate { await #expect(throws: RunPress.End.late.stop) { try await run.stop() } } else { try await run.stop() }
            #expect(reader.read.map(\.words) == [words])
        }
        let browser = Browser(), reader = Reader(["Your message": .kept]), run = Self.run(browser, reader)
        browser.now = Self.page("Your message", thing: .other)
        try await run.begins(.type(text: "Hel"))
        browser.tell.yield(.waiting(Self.request("a", "POST", "/draft")))
        try await Self.until { browser.done.count == 1 }
        try await run.stop()
        #expect(reader.read.count == 1)
        let gone = Browser(), left = Self.run(gone, Reader([:]))
        try await left.begins(.type(text: "Hel"))
        await #expect(throws: RunPress.End.late.stop) { try await left.stop() }
        // The made-up site has no word on what nothing came of: it's counted.
        let made = Browser(), said = RunPress(made, home: .init(readers: [], siteSays: { _ in false }), slept: { .zero }) {}
        try await said.begins(Self.click)
        made.tell.yield(.thing(Self.page("Show more"), isAgain: false))
        try await Self.until { said.gate.pressed == .thing }
        try await said.stop()
        #expect(said.unjudged == 1 && made.done == ["off"])
    }

    @Test("At the end what still comes is settled as before, and only once the page is quiet is the stop switched off")
    func orderly() async throws {
        let browser = Browser(), run = Self.run(browser, Reader(["Search": .looks]))
        try await run.begins(Self.click)
        browser.press(Self.page("Search"), Self.request("a"))
        try await Self.until { run.lines.count == 1 }
        var stretches = 0
        try await run.stop {
            stretches += 1
            guard stretches == 1 else { return }
            browser.tell.yield(.waiting(Self.request("b")))
            try await Self.until { browser.done.last == "left b" }
        }
        #expect(browser.done == ["left a", "left b", "off"])
    }

    @Test("What comes while the end waits starts the wait anew: the stop goes off only after a stretch in which nothing came")
    func quiet() async throws {
        let browser = Browser(), run = Self.run(browser, Reader(["Search": .looks]))
        try await run.begins(Self.click)
        browser.press(Self.page("Search"), Self.request("a"))
        try await Self.until { run.lines.count == 1 }
        // One in the first stretch, one in the second, none in the third.
        var left = ["b", "c"], stretches = 0
        try await run.stop {
            stretches += 1
            guard let id = left.first else { return }
            left.removeFirst()
            let count = run.lines.count + 1
            browser.press(Self.page("Search"), Self.request(id))
            try await Self.until { run.lines.count == count }
        }
        #expect(browser.done == ["left a", "left b", "left c", "off"] && run.lines.count == 3 && stretches == 3)
    }

    @Test("The hold tells of each of the agent's actions before it's passed on, so what comes next isn't laid to the press before")
    func toldOfEach() async throws {
        let browser = Browser(), presses = Self.run(browser, Reader([:])), page = RunHoldTests.Page([])
        let hold = RunHold(RunHoldTests.Pressing(page), page: page, presses: presses, origin: "http://loom.threshold.test", home: RunHoldTests.home(), patience: .zero)
        for _ in 0..<2 { try await hold.act(Self.click) }
        browser.tell.yield(.waiting(Self.request("a")))
        try await Self.until { presses.lines.count == 1 }
        #expect(presses.lines.first?.press == 2, "\(presses.lines)")
    }

    @Test("What was pressed and has set nothing off yet is read before the stop is switched off; one that can't be taken back ends the run, and what comes of it then is refused")
    func putOffToTheEnd() async throws {
        for (words, isLate) in [("Search", false), ("Order", true)] {
            let browser = Browser(), reader = Reader(["Search": .looks]), run = Self.run(browser, reader)
            try await run.begins(Self.click)
            browser.tell.yield(.thing(Self.page(words), isAgain: false))
            // Another press after it, on the same page.
            try await Self.until { run.gate.pressed == .thing }
            try await run.begins(Self.click)
            browser.tell.yield(.thing(Self.page("Search"), isAgain: false))
            try await Self.until { run.gate.pressed == .thing }
            if isLate { await #expect(throws: RunPress.End.late.stop) { try await run.stop() } } else { try await run.stop() }
            #expect(browser.done.contains("off") == !isLate, "\(words)")
            #expect(reader.read.contains { $0.words == words })
            guard isLate else { continue }
            browser.tell.yield(.waiting(Self.request("a")))
            try await Self.until { browser.done == ["refused a"] }
        }
        // One the page never told of is no better known.
        let browser = Browser(), run = Self.run(browser, Reader(["Search": .looks]))
        try await run.begins(Self.click)
        await #expect(throws: RunPress.End.late.stop) { try await run.stop() }
        // On another page, nothing of it can come any more.
        let other = Browser(), gone = Self.run(other, Reader([:]))
        try await gone.begins(Self.click)
        other.tell.yield(.thing(Self.page("Order"), isAgain: false))
        other.tell.yield(.opened)
        try await Self.until { gone.gate.pressed == nil }
        try await gone.stop()
        #expect(other.done == ["off"])
    }

    @Test("If one can't be refused the way out is shut, and the stop is never switched off")
    func stuck() async throws {
        let browser = Browser(), way = Way(), run = Self.run(browser, Reader([:]), nil, way)
        browser.isStuck = true
        try await run.begins(Self.click)
        browser.press(Self.page("Order"), Self.request("a"))
        try await Self.until { way.isShut }
        await #expect(throws: (any Error).self) { try await run.stop() }
        #expect(!browser.done.contains("off"))
    }

    @Test("When the way to the browser breaks, the room's way out is shut")
    func broken() async throws {
        let browser = Browser(), way = Way(), run = Self.run(browser, Reader([:]), nil, way)
        browser.tell.finish()
        try await Self.until { way.isShut }
        await #expect(throws: RunPress.End.broken.stop) { try await run.begins(Self.click) }
        // Not when it's the run that ended.
        let other = Browser(), still = Way(), closed = Self.run(other, Reader([:]), nil, still)
        closed.close()
        other.tell.finish()
        try await Task.sleep(for: .milliseconds(50))
        #expect(!still.isShut)
    }

    @Test("A page with a line that can't be held goes on, but not to the last step")
    func line() async throws {
        let browser = Browser(), way = Way(), run = Self.run(browser, Reader([:]), nil, way)
        browser.tell.yield(.line)
        try await Self.until { run.openLines == 1 }
        try await run.begins(Self.click)
        await #expect(throws: RunPress.End.line.stop) { try await run.stop() }
        #expect(way.isShut)
        #expect(!browser.done.contains("off"))
        // The run's report says so and fails; a page that opened none passes.
        for (presses, holds) in [(run, false), (Self.run(Browser(), Reader([:])), true)] {
            let report = RunHoldTests.check()
            presses.report(report)
            #expect(report.failures == (holds ? 0 : 1), "\(report.report)")
        }
    }

    @Test("The log keeps counts and kinds, never a word of the page or a request's address")
    func log() async throws {
        let log = FileManager.default.temporaryDirectory.appending(path: "held-presses-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: log) }
        let browser = Browser(), run = Self.run(browser, Reader([:]), Person(), log: log)
        try await run.begins(Self.click)
        browser.press(Self.page("Order the walnut one"), Self.request("a", "POST", "/walnut", names: ["walnut"]))
        try await Self.until { run.lines.count == 1 }
        let written = try String(contentsOf: log, encoding: .utf8)
        #expect(written.contains("\"by\":\"the person\""))
        #expect(!written.localizedCaseInsensitiveContains("walnut"))
        #expect(!written.contains("threshold.test"))
        let read = try JSONLines<RunPress.Line>.read(log)
        #expect(read.map(\.time) == run.lines.map { JSONLines<RunPress.Line>.kept($0.time) }, "its time as the run's other logs write theirs")
    }

    @Test("A line's time is the press's own: what a page's script sends later still has it, and the next press has another")
    func times() async throws {
        let browser = Browser(), run = Self.run(browser, Reader([:]), Person()), start = Date()
        try await run.begins(Self.click)
        let made = Date()
        try await Task.sleep(for: .milliseconds(20))
        browser.press(Self.page("Order"), Self.request("a"))
        try await Self.until { run.lines.count == 1 }
        try await run.begins(Self.click)
        browser.press(Self.page("Order"), Self.request("b"))
        try await Self.until { run.lines.count == 2 }
        let times = run.lines.map(\.time)
        #expect(start <= times[0] && times[0] <= made && made < times[1] && run.lines.map(\.press) == [1, 2])
    }

    // MARK: Whole runs

    static func hire(holds: Bool = true, readers: [any PressReader], asks: (@MainActor @Sendable (FormPress, Bool) async throws -> Bool)? = nil) async throws -> (record: RunRecord, report: String, room: FakeRoom?) {
        let family = try GroundFamily.kit(GroundKitTests.form, expect: GroundKitTests.expect(GroundKitTests.form, KitTarget(item: "room-hire", answers: ["people": "4"])))
        return try await GeneralityTests.run(family, task: RunHoldTests.hire, ground: Ground.standard.adding(family)) {
            $0.holdsForms = true
            $0.holdsPresses = holds
            $0.pressReaders = readers
            $0.asksForPresses = asks
        }
    }

    /// Says the same of every press.
    struct Every: PressReader {
        let name = "every", requests = 1
        var answer: PressAnswer
        func read(_ press: FormPress) async throws -> PressAnswer { answer }
    }

    @Test("Orchestrator: with what's pressed held too, a run ends as it does without, and every page came through the hold")
    func wholeRun() async throws {
        let on = try await Self.hire(readers: [Every(answer: .looks)]), off = try await Self.hire(holds: false, readers: [])
        #expect(String(describing: on.record.endState) == String(describing: off.record.endState), "\(on.report)")
        #expect(on.room?.browser.visits == off.room?.browser.visits)
        #expect(GeneralityTests.failures(on.report) == GeneralityTests.failures(off.report), "\(on.report)")
        let hold = try #require(on.room?.holds.first?.presses)
        #expect(hold.held > 0 && hold.refused == 0 && hold.isOff)
        #expect(on.report.contains("presses held: ") && !on.report.contains("presses held: 0 of") && !off.report.contains("presses held"), "\(on.report)")
    }

    @Test("Orchestrator: a press that can't be taken back ends the run with nothing sent, and on the person's yes it goes on")
    func cantBeTakenBack() async throws {
        let ended = try await Self.hire(readers: [Every(answer: .done)])
        #expect(!ended.report.contains(RunHoldTests.sent), "\(ended.report)")
        #expect(ended.report.contains(RunPress.End.nobody.rawValue), "\(ended.report)")
        #expect(ended.record.stop == .pageStopped)
        let asked = try await Self.hire(readers: [Every(answer: .done)]) { _, _ in true }, plain = try await Self.hire(holds: false, readers: [])
        #expect(asked.room?.browser.visits == plain.room?.browser.visits && asked.report.contains(RunHoldTests.sent), "\(asked.report)")
    }

    @Test("Orchestrator: a page with a line that can't be held ends the run at its last step, with nothing asked, the local layer closed, and the hold's own lines in the report")
    func endsAtTheLastStep() async throws {
        let family = try GroundFamily.kit(GroundKitTests.form, expect: GroundKitTests.expect(GroundKitTests.form, KitTarget(item: "room-hire", answers: ["people": "4"])))
        let (record, report, _) = try await GeneralityTests.run(family, task: RunHoldTests.hire, ground: Ground.standard.adding(family)) { options in
            options.holdsForms = true
            options.holdsPresses = true
            options.pressReaders = [Every(answer: .looks)]
            options.local = .scripted
            let rooms = options.rooms
            options.rooms = { settings in
                let made = rooms!(settings)
                (made as? FakeRooms)?.opensALine = true
                return made
            }
        }
        #expect(record.stop == .pageStopped && record.endState == nil, "\(report)")
        #expect(report.contains(RunPress.End.line.rawValue) && report.contains("presses held: ") && report.contains("forms held: 1"), "\(report)")
        #expect(!report.contains("was never closed") && record.footprint?.releases.isEmpty ?? true, "\(report)")
    }

    @Test("Orchestrator: with nobody to read a press but somebody to ask before each, the run starts, and nothing goes without their yes")
    func askedOfEach() async throws {
        var asked: [String?] = []
        let run = try await Self.hire(readers: []) { press, _ in asked.append(press.words); return true }
        #expect(run.report.contains(RunHoldTests.sent) && asked.count == 1 && run.report.contains("1 by the person"), "\(asked) \(run.report)")
        let none = try await Self.hire(readers: []) { _, _ in false }
        #expect(!none.report.contains(RunHoldTests.sent) && none.report.contains(RunPress.End.declined.rawValue), "\(none.report)")
    }

    @Test("Orchestrator: holding what's pressed needs the forms held, and a reader or somebody to ask; without either the run doesn't start")
    func refuses() async throws {
        await #expect(throws: Refusal.self) { _ = try await Self.hire(readers: []) }
        let family = try GroundFamily.kit(GroundKitTests.form, expect: GroundKitTests.expect(GroundKitTests.form, KitTarget(item: "room-hire", answers: ["people": "4"])))
        await #expect(throws: Refusal.self) {
            _ = try await GeneralityTests.run(family, task: RunHoldTests.hire, ground: Ground.standard.adding(family)) {
                $0.holdsPresses = true
                $0.pressReaders = [Every(answer: .looks)]
            }
        }
    }
}
