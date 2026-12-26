import AppKit
@testable import CleanRoom
import Fields
import Foundation
@testable import Handoff
import Testing
import WebKit

/// What the page and the browser tell of a press (milestone 9, m9-press.md): the page's part run on real pages in WebKit, with
/// real presses, in the hold's own world; and what's read of a request the browser holds.
@Suite("What a press is told as", .serialized)
@MainActor
struct PressHoldTests {
    /// A page that hears presses, in a window that never comes to the front.
    @MainActor
    final class Pressed {
        let page: FormHoldTests.Page
        private let window: NSWindow

        init(_ body: String, hears: Bool = true) async throws {
            page = try await FormHoldTests.Page(body)
            window = NSWindow(contentRect: page.view.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = page.view
            window.makeFirstResponder(page.view)
            if hears { _ = try await page.hold("(() => { globalThis.heard = []; globalThis.\(PressScript.binding) = text => heard.push(text); return true; })()") }
        }

        /// A press of the mouse in the middle of `id`, as a person makes one.
        func click(_ id: String) async throws {
            let at = try #require(try await page.page("const r = document.getElementById('\(id)').getBoundingClientRect(); return [r.x + r.width / 2, r.y + r.height / 2];") as? [Double])
            let view = page.view, point = view.convert(NSPoint(x: at[0], y: view.isFlipped ? at[1] : view.bounds.height - at[1]), to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                if type == .leftMouseDown { view.mouseDown(with: event) } else { view.mouseUp(with: event) }
            }
            try await Task.sleep(for: .milliseconds(150))
        }

        /// A key, with `id` in focus.
        func key(_ characters: String, code: UInt16, in id: String) async throws {
            try await page.page("document.getElementById('\(id)').focus()")
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                let event = try #require(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
                if type == .keyDown { page.view.keyDown(with: event) } else { page.view.keyUp(with: event) }
            }
            try await Task.sleep(for: .milliseconds(150))
        }

        /// What's been told since the last time.
        func heard() async throws -> [PressEvent] {
            let told = try await page.hold("(() => { const all = globalThis.heard ?? []; globalThis.heard = []; return all; })()").array ?? []
            return try told.map { told in
                let text = try #require(told.string)
                return try #require(PressScript.event(text))
            }
        }
    }

    static let loom = """
        <title>Loom hall</title><h1>Which <b>loom</b>?</h1><p hidden>Not shown</p><p style="opacity:0">Nor this</p><script>var x = 'nor that'</script>
        <p>The walnut one<br>stands by the window.</p>
        <label for="people">How many people</label><input id="people" type="number" value="4" required>
        <label for="size">Size</label><select id="size"><option value="">Choose</option><option value="t">Table</option><option value="f" selected>Floor</option></select>
        <label id="wrap"><input id="gift" type="checkbox"> <b id="words">Wrap it</b></label>
        <button id="order" type="button">Take <i>this</i> one</button> <button type="button">Later</button>
        <a id="about" href="/about">About us</a> <a id="top" href="#top">To the top</a> <a id="script" href="javascript:void 0">Take it by a link</a>
        <div id="card" style="cursor:pointer"><span id="inside">Oak loom</span></div> <span id="plain">Plain words</span>
        """

    @Test("A button in no form: the page as it's shown, in order, with the boxes' states and never what's in one")
    func button() async throws {
        let page = try await Pressed(Self.loom)
        try await page.click("order")
        let heard = try await page.heard()
        guard case .thing(let told, isAgain: false)? = heard.first, heard.count == 1 else { Issue.record("\(heard)"); return }
        #expect(told.origin == "http://loom.threshold.test" && told.title == "Loom hall" && told.thing == .button && told.form.isEmpty && !told.isCut && !told.pays && !told.opensAccount)
        #expect(told.lines == [.text("Which loom?"), .text("The walnut one"), .text("stands by the window."), .text("How many people"), .box(FormBox("How many people", .number, isRequired: true), .filled),
                               .text("Size"), .box(FormBox("Size", .list, answers: ["Table", "Floor"]), .answer(1)), .box(FormBox("Wrap it", .tick), .empty), .text("Wrap it"),
                               .pressed("Take this one"), .button("Later"), .text("About us To the top Take it by a link"), .text("Oak loom"), .text("Plain words")], "\(told.lines)")
    }

    @Test("A plain link is one that opens a page; one that stays on this page, or runs a script, is a thing like a button")
    func links() async throws {
        for (id, isPlain, words) in [("about", true, "About us"), ("top", false, "To the top"), ("script", false, "Take it by a link")] {
            let page = try await Pressed(Self.loom)
            try await page.click(id)
            let heard = try await page.heard()
            switch heard.first {
            case .link(let told)?: #expect(isPlain && told.lines.contains(.pressed(words)) && told.thing == .link)
            case .thing(let told, isAgain: false)?: #expect(!isPlain && told.lines.contains(.pressed(words)) && told.thing == .link)
            default: Issue.record("\(id): \(heard)")
            }
        }
    }

    @Test("What only the page's own script makes a button is told whole where the page shows a hand over it, and as what was hit elsewhere")
    func hands() async throws {
        for (id, words) in [("inside", "Oak loom"), ("plain", "Plain words")] {
            let page = try await Pressed(Self.loom)
            try await page.click(id)
            guard case .thing(let told, _)? = try await page.heard().first else { Issue.record("nothing was told"); return }
            #expect(told.thing == .other && told.lines.contains(.pressed(words)), "\(told.lines)")
        }
    }

    @Test("A tick box is a switch, by its label too; pressing in a box to write in is writing")
    func boxes() async throws {
        let page = try await Pressed(Self.loom)
        try await page.click("gift")
        guard case .thing(let told, _)? = try await page.heard().first else { Issue.record("nothing was told"); return }
        #expect(told.thing == .toggle && told.lines.contains(.pressed("Wrap it")) && told.lines.contains(.box(FormBox("Wrap it", .tick), .empty)))
        let other = try await Pressed(Self.loom)
        try await other.click("words")
        guard case .thing(let same, _)? = try await other.heard().first else { Issue.record("nothing was told by the label"); return }
        #expect(same.thing == .toggle && same.lines.contains(.pressed("Wrap it")), "\(same.lines)")
        try await page.click("people")
        // The tick is a change of its own, and no word of the press before.
        #expect(try await page.heard() == [.box])
        let asked = PressScript.page(try await page.page.hold("hold.page(true)"))
        #expect(asked?.lines.contains(.pressed("How many people")) == true)
        #expect(asked?.lines.contains(.box(FormBox("How many people", .number, isRequired: true), .filled)) == true)
    }

    @Test("A box that holds something else makes it another page, though the page says the same, and what it holds is never told; so does one its form sends unshown. Holding the same again, it's the same page")
    func holds() async throws {
        let page = try await Pressed(Self.loom + #"<form><input type="hidden" id="unseen" name="kind" value="oak"><input id="day" value="soon"><button id="ask" type="button">Ask</button></form>"#)
        func now() async throws -> (told: String, page: PressedPage) {
            let told = try await page.page.hold("hold.page(false)")
            return (String(decoding: try JSONEncoder().encode(told), as: UTF8.self), try #require(PressScript.page(told)))
        }
        try await page.click("ask")
        guard case .thing(let pressed, _)? = try await page.heard().first else { Issue.record("nothing was told"); return }
        #expect(try await now().page == pressed)
        for (set, back) in [("people.value = '6047'", "people.value = '4'"), ("unseen.value = 'ash6047'", "unseen.value = 'oak'"), ("size.options[2].value = 'g6047'", "size.options[2].value = 'f'")] {
            try await page.page.page(set)
            let other = try await now()
            #expect(other.page.lines == pressed.lines && other.page != pressed && !other.told.contains("6047"), "\(set): \(other.told)")
            try await page.page.page(back)
            #expect(try await now().page == pressed, "\(back)")
        }
        // With no form around the button, any box of the page may go with it.
        try await page.click("order")
        guard case .thing(let alone, _)? = try await page.heard().first else { Issue.record("nothing was told"); return }
        try await page.page.page("unseen.value = 'ash6047'")
        #expect(try await now().page.lines == alone.lines)
        #expect(try await now().page != alone)
        // Another document's marks are its own, whatever it holds.
        let next = try await Pressed(Self.loom)
        try await next.click("order")
        let one = try await Pressed(Self.loom)
        try await one.click("order")
        guard case .thing(let first, _)? = try await next.heard().first, case .thing(let second, _)? = try await one.heard().first else { Issue.record("nothing was told"); return }
        #expect(first.lines == second.lines && first != second)
    }

    @Test("A box that holds something else by the click is told as the page that says something else is")
    func holdsByTheClick() async throws {
        let page = try await Pressed(Self.loom)
        try await page.page.page("document.getElementById('order').addEventListener('pointerdown', () => { people.value = '60'; })")
        try await page.click("order")
        let heard = try await page.heard()
        guard heard.count == 2, case .thing(let first, isAgain: false) = heard[0], case .thing(let then, isAgain: true) = heard[1] else { Issue.record("\(heard)"); return }
        #expect(first.lines == then.lines && first != then)
    }

    @Test("A page that says something else between the press and its click tells that too; what its own script presses is no press")
    func changes() async throws {
        let page = try await Pressed(Self.loom)
        try await page.page.page("document.getElementById('order').addEventListener('pointerdown', e => { e.target.closest('button').firstChild.data = 'Pay for '; })")
        try await page.click("order")
        let heard = try await page.heard()
        guard heard.count == 2, case .thing(let first, isAgain: false) = heard[0], case .thing(let then, isAgain: true) = heard[1] else { Issue.record("\(heard)"); return }
        #expect(first.lines.contains(.pressed("Take this one")) && then.lines.contains(.pressed("Pay for this one")))
        try await page.page.page("document.getElementById('order').click(); document.getElementById('order').dispatchEvent(new PointerEvent('pointerdown', {bubbles: true}))")
        #expect(try await page.heard().isEmpty)
    }

    static let form = """
        <h1>Hire it</h1><p>Before</p><form id="ask" method="post" action="/ask"><label for="who">Which loom</label><input id="who" name="who"><textarea id="more" name="more"></textarea><button id="send">Send it</button><button name="other">Other</button></form><p>After</p>
        """

    @Test("A form's button: its lines are marked, and once home lets the form go the page is told anew, as home left it")
    func forms() async throws {
        let page = try await Pressed(Self.form)
        try await page.click("send")
        let before = try await page.heard()
        guard case .thing(let told, isAgain: false)? = before.first, before.count == 1 else { Issue.record("\(before)"); return }
        #expect(told.lines[told.form] == [.text("Which loom"), .box(FormBox("Which loom", .words), .empty), .box(FormBox("", .words), .empty), .pressed("Send it"), .button("Other")], "\(told.lines) \(told.form)")
        let held = try #require(try await page.page.held())
        #expect(try await page.page.enter(.text("The walnut one"), in: held.boxes[0]) == true)
        #expect(try await page.page.letGo() == true)
        let after = try await page.heard()
        guard case .letGo(let again)? = after.first, after.count == 1 else { Issue.record("\(after)"); return }
        #expect(again.lines.contains(.box(FormBox("Which loom", .words), .filled)) && again.lines.contains(.pressed("Send it")))
        #expect(!"\(after)".contains("walnut"))
    }

    @Test("Return in a form's box presses its first button; in a longer text it's writing, and so is a space in a box; a space on a button presses it")
    func keys() async throws {
        let page = try await Pressed(Self.form)
        try await page.key("\r", code: 36, in: "who")
        guard case .thing(let told, _)? = try await page.heard().first else { Issue.record("nothing was told"); return }
        #expect(told.lines.contains(.pressed("Send it")))
        _ = try await page.page.hold("hold.stop()")
        try await page.key("\r", code: 36, in: "more")
        try await page.key(" ", code: 49, in: "who")
        #expect(try await page.heard().allSatisfy { $0 == .box || $0 == .chosen })
        // A letter is no press at all, and the box has a new answer by it.
        try await page.key("a", code: 0, in: "who")
        #expect(try await page.heard() == [.chosen])
        let other = try await Pressed(Self.loom)
        try await other.key(" ", code: 49, in: "order")
        guard case .thing(let pressed, _)? = try await other.heard().first else { Issue.record("nothing was told"); return }
        #expect(pressed.lines.contains(.pressed("Take this one")))
    }

    @Test("A box to pay with, one for a new password and a page too long to tell are told as that; without the host's ear nothing is")
    func known() async throws {
        let pays = try await Pressed("<input autocomplete=\"billing cc-number\"><button id=\"b\" type=\"button\">Go on</button>")
        try await pays.click("b")
        guard case .thing(let card, _)? = try await pays.heard().first else { Issue.record("nothing was told"); return }
        #expect(card.pays && !card.opensAccount)
        // Another form's isn't this one's.
        let opens = try await Pressed("<form><input type=\"password\" autocomplete=\"new-password\"><button id=\"a\" type=\"button\">Join</button></form><form><button id=\"b\" type=\"button\">Go on</button></form>")
        try await opens.click("a")
        try await opens.click("b")
        let heard = try await opens.heard().compactMap { if case .thing(let page, _) = $0 { page } else { nil } }
        #expect(heard.map(\.opensAccount) == [true, false])
        let long = try await Pressed("<button id=\"b\" type=\"button\">Go on</button><p>" + String(repeating: "A long page. ", count: 200) + "</p><p>" + String(repeating: "Longer still. ", count: 1200) + "</p><p>The end</p>")
        try await long.click("b")
        guard case .thing(let cut, _)? = try await long.heard().first else { Issue.record("nothing was told"); return }
        #expect(cut.isCut)
        let deaf = try await Pressed(Self.loom, hears: false)
        try await deaf.click("order")
        #expect(try await deaf.page.hold("globalThis.heard ?? null") == .null)
    }

    @Test("Pressed once more: the same thing, once, and its form isn't held for it; a page without it any more says so")
    func again() async throws {
        let page = try await Pressed(Self.loom)
        try await page.page.page("window.presses = 0; document.getElementById('order').addEventListener('click', () => { window.presses += 1; })")
        try await page.click("order")
        #expect(try await page.page.hold("hold.pressAgain()") == true)
        #expect(try await page.page.page("return window.presses") as? Int == 2)
        #expect(PressScript.page(try await page.page.hold("hold.page(false)"))?.lines.contains(.pressed("Take this one")) == true)
        try await page.page.page("document.getElementById('order').remove()")
        #expect(try await page.page.hold("hold.pressAgain()") == false)
        #expect(try await page.page.hold("hold.page(false)") == .null)
    }

    // MARK: The browser's requests

    static func paused(_ method: String = "POST", _ url: String = "http://loom.threshold.test/order?step=2", type: String = "Fetch", content: String? = nil, body: String? = nil, has: Bool? = nil) -> JSONValue {
        var request: [String: JSONValue] = ["method": .string(method), "url": .string(url), "headers": .object(content.map { ["content-type": .string($0)] } ?? [:])]
        if let body { request["postData"] = .string(body) }
        if let has { request["hasPostData"] = .bool(has) }
        return ["requestId": "interception-1", "resourceType": .string(type), "request": .object(request)]
    }

    @Test("A held request: where it goes, how, and the names of what it sends, whatever form they're in; never a value")
    func requests() throws {
        let form = try #require(WaitingRequest(paused: Self.paused(content: "application/x-www-form-urlencoded; charset=UTF-8", body: "loom=walnut&people=4")))
        #expect(form == WaitingRequest(id: "interception-1", method: "POST", type: "Fetch", origin: "http://loom.threshold.test", sort: .init("POST", "http://loom.threshold.test", "/order", names: ["step", "loom", "people"])))
        let json = WaitingRequest(paused: Self.paused(content: "Application/JSON", body: #"{"loom":{"kind":"walnut"},"days":[{"at":1},{"to":2}]}"#))
        #expect(json?.sort?.names == ["step", ".loom", ".loom.kind", ".days", ".days[].at", ".days[].to"])
        // A beacon's words come as plain text, whatever's in them.
        #expect(WaitingRequest(paused: Self.paused(type: "Ping", content: "text/plain;charset=UTF-8", body: #"{"seen":true}"#))?.sort?.names == ["step", ".seen"])
        let parts = "--x\r\nContent-Disposition: form-data; name=\"loom\"\r\n\r\nwalnut\r\n--x\r\ncontent-disposition: form-data; name=\"file\"; filename=\"a\"\r\n\r\nb\r\n--x--"
        #expect(WaitingRequest(paused: Self.paused(content: "multipart/form-data; boundary=x", body: parts))?.sort?.names == ["step", "loom", "file"])
        #expect(WaitingRequest(paused: Self.paused("GET"))?.sort?.names == ["step"])
        for all in [form, json].compactMap({ $0 }) { #expect(!"\(all)".contains("walnut")) }
        // What can't be read is like no other: a body of an unknown form, or one the browser says is there and doesn't give.
        #expect(WaitingRequest(paused: Self.paused(content: "application/octet-stream", body: "x"))?.sort == nil)
        #expect(WaitingRequest(paused: Self.paused(has: true))?.sort == nil)
        #expect(WaitingRequest(paused: ["request": ["method": "GET"]]) == nil)
    }

    @Test("What a page is drawn with is let by for its kind and its method together, and a kind the browser doesn't name never is", arguments: [("GET", "Image", true), ("GET", "Script", true), ("POST", "Image", false), ("GET", "Document", false), ("GET", "XHR", false), ("GET", "Ping", false), ("GET", "Other", false), ("GET", "", false)])
    func furniture(_ method: String, _ type: String, _ isIt: Bool) {
        #expect(WaitingRequest(paused: Self.paused(method, type: type))?.isFurniture == isIt)
    }

    @Test("The session's events: a request from any page, the page's own word from the hold's ear alone, another page of the main frame, and lines that can't be held")
    func events() throws {
        func event(_ method: String, _ params: JSONValue, _ session: String? = "page") -> PressEvent? { DevToolsPressHold.event(.init(method: method, params: params, session: session, received: Date()), target: "page") }
        let told: JSONValue = ["name": .string(PressScript.binding), "payload": #"{"what":"box"}"#]
        #expect(event("Fetch.requestPaused", Self.paused("GET"), nil).map { if case .waiting = $0 { true } else { false } } == true)
        #expect(event("Runtime.bindingCalled", told) == .box)
        #expect(event("Runtime.bindingCalled", told, "another") == nil)
        #expect(event("Runtime.bindingCalled", ["name": "theirs", "payload": #"{"what":"box"}"#]) == nil)
        #expect(event("Page.frameNavigated", ["frame": ["id": "1"]]) == .opened)
        #expect(event("Page.frameNavigated", ["frame": ["id": "2", "parentId": "1"]]) == nil)
        #expect(event("Network.webSocketCreated", [:]) == .line)
        #expect(event("Network.webTransportCreated", [:]) == .line)
        #expect(event("Target.targetCreated", ["targetInfo": ["type": "service_worker"]], nil) == .line)
        #expect(event("Target.targetCreated", ["targetInfo": ["type": "page"]], nil) == nil)
        #expect(event("Network.requestWillBeSent", [:]) == nil)
        // A page that isn't told whole is no page, and one that doesn't say how long it is counts as cut, as paying and as opening an account.
        #expect(PressScript.event(#"{"what":"thing","page":{"origin":"o","lines":[{"odd":1}],"thing":"button"}}"#) == nil)
        guard case .thing(let bare, _)? = PressScript.event(#"{"what":"thing","page":{"origin":"o","lines":[{"pressed":"Go"}],"thing":"button"}}"#) else { Issue.record("no page"); return }
        #expect(bare.isCut && bare.pays && bare.opensAccount && bare.form.isEmpty)
        // One that doesn't say what its boxes hold is never the same twice.
        #expect(PressScript.event(#"{"what":"thing","page":{"origin":"o","lines":[{"pressed":"Go"}],"thing":"button"}}"#) != .thing(bare, isAgain: false))
    }
}
