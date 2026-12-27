@testable import CleanRoom
import Fields
import Foundation
@testable import Handoff
import Testing

/// A form told as it goes, with nothing held (milestone 9, the outline): the hold's own script on real pages in WebKit, and what the host makes of it.
@Suite("A page's forms, heard as they go", .serialized)
@MainActor
struct FormWatchTests {
    /// A page that holds nothing, with a stand-in for the host's ear unless it `hears` none.
    static func page(_ body: String, hears: Bool = true, script: String = FormHoldScript.watch) async throws -> FormHoldTests.Page {
        let page = try await FormHoldTests.Page(body, script: script)
        _ = try await page.hold("(() => { globalThis.heard = []; \(hears ? "globalThis.\(FormHoldScript.ear) = text => heard.push(text);" : "") return true; })()")
        return page
    }

    /// What a host has heard from it.
    static func watch(_ page: FormHoldTests.Page) async throws -> FormWatch {
        let watch = FormWatch()
        for told in try await page.hold("heard").array ?? [] {
            let event = try #require(FormWatch.told(event(told.string ?? ""), target: "page"))
            watch.heard(event.form)
        }
        return watch
    }

    static func event(_ payload: String, named name: String = FormHoldScript.ear, method: String = "Runtime.bindingCalled", session: String = "page") -> DevToolsSession.Event {
        DevToolsSession.Event(method: method, params: ["name": .string(name), "payload": .string(payload)], session: session, received: Date())
    }

    static let order = """
        <h1>Your visit</h1><form id="f" method="post" action="/visit">
        <p><label for="n">Tickets</label><input id="n" name="n" type="number" value="2"><span> $12 each</span></p>
        <fieldset><legend>Arrival</legend><p><label><input type="radio" name="a" value="m" checked>Morning</label><span> $5</span></p><p><label><input type="radio" name="a" value="e">Evening</label></p></fieldset>
        <p><label><input id="c" name="c" type="checkbox" checked>Cover</label><span> $9</span></p>
        <p><label for="t">Note</label><input id="t" name="t"></p>
        <p><label for="m">Email</label><input id="m" name="m" type="email" value="kept@example.test"></p>
        <p><span id="g" role="checkbox" aria-checked="true" tabindex="0">Gift wrap</span></p>
        <button id="go">Go on</button></form>
        """

    @Test("A form that goes is told with what the site had set in it and nobody touched, in the words of its row, and with what was changed as somebody's; a detail's box says only that it has one", .timeLimit(.minutes(1)))
    func told() async throws {
        let page = try await Self.page(Self.order)
        try await page.page("t.value = 'by the window'; document.querySelector('[value=e]').click(); go.click()")
        try await Task.sleep(for: .milliseconds(150))
        let watch = try await Self.watch(page), form = try #require(watch.sent.last), sheet = { (at: Int) in form.boxes[at].onSheet ?? form.boxes[at].asks }
        #expect(page.sent.count == 1 && watch.unread == 0 && watch.sent.count == 1, "told twice as it was, it's one: \(watch.sent.count)")
        #expect(form.page == "Your visit" && form.path == "/visit" && form.boxes.map(\.field) == ["n", "a", "c", "t", "m"])
        #expect(form.boxes.map(\.isSites) == [true, false, true, false, true] && form.boxes.map(\.wasSet) == [true, true, true, false, true])
        #expect(form.boxes[0].holds == .text("2") && form.boxes[1].holds == .answer(1) && form.boxes[2].holds == .tick && form.boxes[3].holds == .text("by the window"))
        #expect(sheet(0)?.question.contains("$12 each") == true && sheet(1)?.answers[0].contains("$5") == true && sheet(2)?.question.contains("$9") == true)
        #expect(form.boxes[4].isDetail && form.boxes[4].holds == .text("") && form.drawn.map(\.holds) == [.tick] && form.drawn[0].isSites)
        #expect(try await page.hold("heard").array?.contains { $0.string?.contains("kept@") == true } == false, "what a detail's box holds is never read")
    }

    @Test("However a page sends its form it's told of: by a button with a path of its own, by the page's script with and without asking, and by a script that takes over and sends the entries itself", .timeLimit(.minutes(1)),
        arguments: [
            ("<form id=\"f\" action=\"/a\" method=\"post\"><input name=\"q\" value=\"1\"><button id=\"p\" formaction=\"/b\">Go</button></form>", "p.click()", "/b"),
            ("<form id=\"f\" action=\"/a\" method=\"post\"><input name=\"q\" value=\"1\"></form>", "f.requestSubmit()", "/a"),
            ("<form id=\"f\" action=\"/a\" method=\"post\"><input name=\"q\" value=\"1\"></form>", "f.submit()", "/a"),
            ("<form id=\"f\" action=\"/a\" onsubmit=\"event.preventDefault(); new FormData(f)\"><input name=\"q\" value=\"1\"><button id=\"p\">Go</button></form>", "p.click()", "/a"),
            ("<form id=\"f\" action=\"/a\" onsubmit=\"event.preventDefault()\"><input name=\"q\" value=\"1\"><button id=\"p\">Go</button></form>", "p.click()", "/a"),
        ])
    func ways(_ body: String, _ press: String, _ path: String) async throws {
        let page = try await Self.page(body)
        #expect(try await Self.watch(page).sent.isEmpty)
        try await page.page(press)
        let watch = try await Self.watch(page)
        #expect(!watch.sent.isEmpty && watch.sent.allSatisfy { $0.path == path && $0.boxes.map(\.holds) == [.text("1")] } && watch.unread == 0, "\(watch.sent)")
    }

    @Test("What the page's own script changes as the form goes is in what's told last", .timeLimit(.minutes(1)))
    func lastWord() async throws {
        let page = try await Self.page("<form id=\"f\" action=\"/a\" onsubmit=\"c.checked = true\"><label><input id=\"c\" name=\"c\" type=\"checkbox\">Cover</label><button id=\"p\">Go</button></form>")
        try await page.page("p.click()")
        #expect(try await Self.watch(page).sent.map { $0.boxes[0].holds } == [nil, .tick])
    }

    @Test("Nothing's told by a page that nobody listens to, or that holds its forms, and nothing's held by one that tells", .timeLimit(.minutes(1)))
    func apart() async throws {
        let body = "<form id=\"f\" action=\"/a\" method=\"post\"><input name=\"q\" value=\"1\"><button id=\"p\">Go</button></form>"
        let deaf = try await Self.page(body, hears: false), holding = try await Self.page(body, script: FormHoldScript.install), telling = try await Self.page(body)
        for page in [deaf, holding, telling] { try await page.page("p.click()") }
        try await Task.sleep(for: .milliseconds(150))
        #expect([deaf, holding, telling].map(\.sent.count) == [1, 0, 1])
        #expect(try await Self.watch(deaf).sent.isEmpty)
        #expect(try await Self.watch(holding).sent.isEmpty)
        #expect(try await deaf.held() == nil)
        #expect(try await telling.held() == nil)
        #expect(try await holding.held() != nil)
        #expect(try await holding.letGo() == true)
        #expect(try await Self.watch(holding).sent.isEmpty, "nor by one that holds them, once it lets one go")
    }

    @Test("A form that can't be read is counted, not passed over; and another binding's call, another event and another page's are none of it", .timeLimit(.minutes(1)))
    func unread() async throws {
        let page = try await Self.page("<form id=\"f\" action=\"http://[\" onsubmit=\"event.preventDefault()\"><input name=\"q\"></form>")
        try await page.page("f.requestSubmit()")
        let watch = try await Self.watch(page)
        #expect(watch.sent.isEmpty && watch.unread > 0)
        for bad in ["", "null", "{}", "{\"origin\": \"http://loom.threshold.test\"}"] {
            let told = try #require(FormWatch.told(Self.event(bad), target: "page"))
            #expect(told.form == nil, "\(bad)")
        }
        #expect(FormWatch.told(Self.event("{}", named: PressScript.binding), target: "page") == nil)
        #expect(FormWatch.told(Self.event("{}", method: "Page.frameNavigated"), target: "page") == nil)
        #expect(FormWatch.told(Self.event("{}", session: "another"), target: "page") == nil)
    }
}
