import CleanRoom
import Fields
import Foundation
@testable import Handoff
import Testing
import WebKit

/// The hold's own script (milestone 9, stepping in), run on real pages in WebKit, in a world of its own as in Chromium:
/// what it holds before the page or its site hears of it, what it reads, enters and puts back, and what it lets go.
@Suite("A held form's page script", .serialized)
@MainActor
struct FormHoldTests {
    /// A page of `body`, with the hold in it from before its own scripts, and the forms it sent.
    final class Page: NSObject, WKNavigationDelegate {
        let view: WKWebView
        private(set) var sent: [URLRequest] = []
        private var waiting: CheckedContinuation<Void, any Error>?
        private let world = WKContentWorld.world(name: FormHoldScript.world)

        init(_ body: String, script: String = FormHoldScript.install) async throws {
            let settings = WKWebViewConfiguration()
            settings.userContentController.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: world))
            view = WKWebView(frame: CGRect(x: 0, y: 0, width: 1280, height: 900), configuration: settings)
            super.init()
            view.navigationDelegate = self
            try await withCheckedThrowingContinuation { (waiting: CheckedContinuation<Void, any Error>) in
                self.waiting = waiting
                view.loadHTMLString("<!doctype html><meta charset=\"utf-8\"><body>\(body)</body>", baseURL: URL(string: "http://loom.threshold.test/ask"))
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard action.navigationType == .formSubmitted || action.navigationType == .formResubmitted else { return .allow }
            sent.append(action.request)
            return .cancel
        }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { waiting?.resume(); waiting = nil }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { waiting?.resume(throwing: error); waiting = nil }

        /// Runs `script` as the page's own, as a press on it would.
        @discardableResult
        func page(_ script: String) async throws -> Any? { try await view.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .page) }

        /// `expression`'s value in the hold's world.
        func hold(_ expression: String) async throws -> JSONValue {
            let text = try #require(try await view.callAsyncJavaScript("return JSON.stringify((\(expression)) ?? null)", arguments: [:], in: nil, contentWorld: world) as? String)
            return try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
        }
        /// The hold's script once more in the page as it is, as a new hold puts it in.
        func putIn() async throws { _ = try await view.callAsyncJavaScript(FormHoldScript.install, arguments: [:], in: nil, contentWorld: world) }
        func held() async throws -> HeldForm? {
            let read = try await hold("hold.read()")
            return read == .null ? nil : try FormHoldScript.form(read)
        }
        func enter(_ value: BoxValue, in box: HeldBox) async throws -> Bool? { try await hold(try FormHoldScript.enter(value, in: box)).bool }
        /// Lets the form go, and gives the browser the time to ask for it: whether it went, and whether by the browser.
        func letGo() async throws -> Bool? {
            let gone = try await hold("hold.letGo()")
            try await Task.sleep(for: .milliseconds(150))
            byTheBrowser = gone["browser"]?.bool
            return gone["went"]?.bool
        }
        private(set) var byTheBrowser: Bool?
    }

    static let request = """
        <h1 hidden>Not this</h1><h1>Ask for a <b>loom</b></h1>
        <form id="ask" method="post" action="/ask">
        <label for="people">How many people</label><input id="people" name="people" type="number" min="1" required aria-describedby="most"><span id="most">8 at most</span>
        <fieldset><legend>Which room</legend><label><input type="radio" name="room" value="s"><span>South room</span></label><label><input type="radio" name="room" value="n"><span>North room</span></label></fieldset>
        <label for="loom">Loom</label><select id="loom" name="loom"><option value="">Choose</option><option value="t">Table</option><option value="f">Floor</option></select>
        <label for="day">First day</label><input id="day" name="day" type="date"><label for="at">From</label><input id="at" name="at" type="time" value="10:00">
        <label><input id="yarn" name="yarn" type="checkbox"> Bring your own yarn</label>
        <label for="more">Anything else</label><textarea id="more" name="more"></textarea>
        <label for="mail">Email</label><input id="mail" name="mail" type="email"><label for="who">Name</label><input id="who" name="who" autocomplete="name">
        <input type="hidden" name="token" value="x"><button id="go">Ask for it</button></form>
        """

    @Test("A press on a form's button is held before the page's own script or its site hears of it, and goes as it was once let go", .timeLimit(.minutes(1)))
    func held() async throws {
        let page = try await Page("<form id=\"f\" method=\"post\" action=\"/a\"><input name=\"q\" value=\"1\"><button id=\"go\" name=\"by\" value=\"b\">Go on</button></form>")
        try await page.page("window.heard = []; for (const name of ['click', 'submit']) document.addEventListener(name, () => heard.push(name), true); go.click()")
        #expect(try await page.page("return heard.length") as? Int == 0 && page.sent.isEmpty)
        #expect(try await page.held()?.boxes.count == 1)
        #expect(try await page.letGo() == true)
        #expect(page.sent.count == 1 && page.sent.first?.url?.path == "/a" && page.byTheBrowser == true, "\(page.sent)")
        #expect(try await page.page("return heard.join()") as? String == "click,submit", "the page hears of it as of any press")
        #expect(try await page.held() == nil)
    }

    @Test("Each way a page sends a form by a press is held: a button inside other elements or in another place, a picture, a button of the form's by its id, and the page's own request to submit", .timeLimit(.minutes(1)), arguments: [
        ("<form action=\"/a\"><button><b id=\"p\">Go</b></button></form>", "p.dispatchEvent(new MouseEvent('click', {bubbles: true, cancelable: true, composed: true}))"),
        ("<form id=\"f\" action=\"/a\"></form><button form=\"f\" id=\"p\">Go</button>", "p.click()"),
        ("<form action=\"/a\"><input type=\"image\" id=\"p\" alt=\"Go\"></form>", "p.click()"),
        ("<form action=\"/a\"><input type=\"submit\" id=\"p\"></form>", "p.click()"),
        ("<form id=\"f\" action=\"/a\"><a href=\"#\" id=\"p\" onclick=\"f.requestSubmit(); return false\">Go</a></form>", "p.click()"),
        ("<form id=\"f\" action=\"/a\"><button id=\"p\" onclick=\"event.stopPropagation()\">Go</button></form>", "p.click()"),
    ])
    func ways(_ body: String, _ press: String) async throws {
        let page = try await Page(body)
        try await page.page(press)
        #expect(page.sent.isEmpty)
        #expect(try await page.held() != nil)
        #expect(try await page.letGo() == true)
        #expect(page.sent.count == 1)
    }

    @Test("A press that sends no form isn't held: a link, a plain button, a tick box, a closed button and a round button", .timeLimit(.minutes(1)))
    func notHeld() async throws {
        let page = try await Page("""
            <a id="a" href="#x">There</a><form><button type="button" id="b">More</button><button type="reset" id="c">Clear</button><input type="checkbox" id="d"><input type="radio" id="e"><button id="g" disabled>Go</button></form>
            """)
        for id in ["a", "b", "c", "d", "e", "g"] {
            try await page.page("\(id).click()")
            #expect(try await page.held() == nil, "\(id)")
        }
        #expect(page.sent.isEmpty)
    }

    @Test("A held form is read whole: each box's question with its note, its kind, the site's answers, whether it's needed, what it holds and whether anyone touched it; a detail's own words never", .timeLimit(.minutes(1)))
    func reads() async throws {
        let page = try await Page(Self.request)
        try await page.page("people.value = 4; mail.value = 'someone@example.com'; document.querySelectorAll('[name=room]')[1].click(); go.click()")
        let form = try #require(try await page.held())
        #expect(form.page == "Ask for a loom" && form.shown.contains("8 at most") && !form.shown.contains("Not this") && !form.shown.contains("example.com"))
        #expect(form.origin == "http://loom.threshold.test" && form.sentTo == form.origin && !form.isSearch && !form.asksForAPassword)
        #expect(form.boxes.map(\.asks) == [
            FormBox("How many people (8 at most)", .number, isRequired: true), FormBox("Which room", .list, answers: ["South room", "North room"]), FormBox("Loom", .list, answers: ["Table", "Floor"]),
            FormBox("First day", .day), FormBox("From", .time), FormBox("Bring your own yarn", .tick), FormBox("Anything else", .words), FormBox("Email", .words), FormBox("Name", .words)])
        #expect(form.boxes.map(\.holds) == [.text("4"), .answer(1), nil, nil, .text("10:00"), nil, nil, .text(""), nil], "\(form.boxes.map(\.holds))")
        #expect(form.boxes.map(\.isSites) == [false, false, true, true, true, true, true, false, true])
        #expect(form.path == "/ask" && form.method == "POST" && form.boxes.map(\.field) == ["people", "room", "loom", "day", "at", "yarn", "more", "mail", "who"])
        #expect(form.boxes.map(\.sends) == ["4", "n", nil, nil, "10:00", nil, nil, nil, nil], "what the form sends, and of a detail nothing: \(form.boxes.map(\.sends))")
        #expect(form.boxes.map(\.isDetail) == [false, false, false, false, false, false, false, true, true] && form.boxes.allSatisfy(\.isShown))
        #expect(form.boxes.filter(\.isLines).map(\.field) == ["more"], "the one box of several lines")
    }

    @Test("Where a held form goes and how is the browser's own word: its button's before the form's, the page's address where neither says, and never a box that's named as the form's own part", .timeLimit(.minutes(1)), arguments: [
        ("<form action=\"/a?of=1\"><button id=\"go\">Go</button></form>", "/a", "GET"), ("<form><button id=\"go\">Go</button></form>", "/ask", "GET"),
        ("<form action=\"/a\" method=\"post\"><button id=\"go\" formaction=\"/b\" formmethod=\"get\">Go</button></form>", "/b", "GET"),
        ("<form action=\"/a\"><button id=\"go\" formmethod=\"post\">Go</button></form>", "/a", "POST"),
        ("<form action=\"/a\" method=\"post\"><input name=\"action\" value=\"/c\"><input name=\"method\" value=\"get\"><button id=\"go\">Go</button></form>", "/a", "POST"),
    ])
    func whereItGoes(_ body: String, _ path: String, _ method: String) async throws {
        let page = try await Page(body)
        try await page.page("go.click()")
        let form = try #require(try await page.held())
        #expect(form.path == path && form.method == method && form.sentTo == "http://loom.threshold.test")
    }

    @Test("A page told to stop holds nothing more, a form just caught among it, and holds again once the hold is put in anew", .timeLimit(.minutes(1)))
    func stops() async throws {
        let page = try await Page("<form method=\"post\" action=\"/a\" target=\"other\"><button id=\"go\">Go on</button></form>")
        try await page.page("go.click()")
        let first = try await page.held()
        #expect(first != nil && page.sent.isEmpty)
        #expect(try await page.hold("hold.stop()").bool == true)
        #expect(try await page.held() == nil)
        for (again, sent) in [(false, 1), (true, 1)] {
            if again { try await page.putIn() }
            try await page.page("go.click()")
            try await Task.sleep(for: .milliseconds(150))
            #expect(page.sent.count == sent, "put in anew: \(again)")
            let isHeld = try await page.held() != nil
            #expect(isHeld == again)
        }
    }

    @Test("A box of words that asks for a number's keys is one for a number, and one that asks for any other's isn't", .timeLimit(.minutes(1)))
    func keys() async throws {
        let page = try await Page("""
            <form><label>Rent<input inputmode="decimal"></label><label>Card<input type="text" inputmode="numeric" value="0412"></label><label>Loom<input inputmode="text"></label>
            <label>Room<input></label><textarea aria-label="More" inputmode="numeric"></textarea><button id="go">Go</button></form>
            """)
        try await page.page("go.click()")
        let boxes = try #require(try await page.held()).boxes
        #expect(boxes.map(\.asks?.kind) == [.number, .number, .words, .words, .words] && boxes.map(\.holds) == [nil, .text("0412"), nil, nil, nil])
        #expect(try await page.enter(.text("38"), in: boxes[0]) == true)
    }

    @Test("What's entered is what the form sends, the page's own script hears of it, and what's put back is as the site sent it", .timeLimit(.minutes(1)))
    func enters() async throws {
        let page = try await Page(Self.request)
        try await page.page("""
            window.heard = 0; ask.addEventListener('change', () => heard++);
            more.value = 'made up'; at.value = '14:00'; yarn.click(); document.querySelectorAll('[name=room]')[0].click(); loom.value = 'f'; heard = 0; go.click()
            """)
        let boxes = try #require(try await page.held()).boxes
        for (place, value) in [(0, .text("6")), (1, .answer(1)), (2, .answer(0)), (3, .text("2027-01-04"))] as [(Int, BoxValue)] { #expect(try await page.enter(value, in: boxes[place]) == true, "\(place)") }
        for place in [4, 5, 6] { _ = try await page.hold("(hold.putBack(\(place)), true)") }
        #expect(try await page.page("return heard") as? Int == 7)
        let again = try #require(try await page.held()).boxes
        #expect(again.prefix(7).map(\.holds) == [.text("6"), .answer(1), .answer(0), .text("2027-01-04"), .text("10:00"), nil, nil], "\(again.map(\.holds))")
        #expect(again[4...6].allSatisfy { $0.isSites })
        #expect(try await page.letGo() == true)
        let body = String(decoding: page.sent.first?.httpBody ?? Data(), as: UTF8.self)
        #expect(body.contains("people=6&room=n&loom=t&day=2027-01-04&at=10%3A00&more=&"), "\(body)")
        // A list and a group go back to nothing chosen, where that's how they came.
        try await page.page("loom.value = 'f'; go.click()")
        for place in [1, 2] { _ = try await page.hold("(hold.read(), hold.putBack(\(place)), true)") }
        #expect(try await page.held()?.boxes[1...2].map(\.holds) == [nil, nil])
    }

    @Test("What the site had set comes out by the hand, on a held form and on one nobody holds: a tick comes off and another answer of its own stands, as the page's own script hears; the rest of the form stays, and nothing is typed", .timeLimit(.minutes(1)), arguments: [true, false])
    func takesOut(isHeld: Bool) async throws {
        let page = try await Page("""
            <h1>Ask</h1><form id=ask method=post action=/ask><p><label>People <input type=number name=people value=2></label></p>
            <p><label><input type=checkbox name=cover checked> Cover</label> <span>$9</span></p>
            <fieldset><legend>Card</legend><label><input type=radio name=card value=c checked>Courier</label><label><input type=radio name=card value=p>Post</label></fieldset>
            <label>Room <select name=room><option value="">Choose<option value=s selected>South<option value=n>North</select></label><button id=go>Send</button></form>
            <script>window.heard = 0; document.querySelectorAll('input, select').forEach(e => e.addEventListener('change', () => heard += 1))</script>
            """)
        if isHeld { try await page.page("go.click()") }
        func now() async throws -> HeldForm {
            if isHeld { return try #require(try await page.held()) }
            let read = try await page.page("return JSON.stringify((\(FormHoldScript.ofForm)).call(document.getElementById('ask')))") as? String
            return try FormHoldScript.form(try JSONDecoder().decode(JSONValue.self, from: Data(#require(read).utf8)))
        }
        func takeOut(_ place: Int, _ answer: Int?) async throws -> Bool? {
            let answer = answer.map(String.init) ?? "null"
            return isHeld ? try await page.hold("hold.takeOut(\(place), \(answer))").bool : try await page.page("return (\(FormHoldScript.takeOut)).call(document.getElementById('ask'), \(place), \(answer))") as? Bool
        }
        let first = try await now()
        #expect(first.boxes.map(\.holds) == [.text("2"), .tick, .answer(0), .answer(0)] && first.boxes.allSatisfy { $0.wasSet && $0.isSites } && first.boxes[1].onSheet?.question.contains("$9") == true && first.boxes[1].asks?.question == "Cover" && first.page == "Ask", "\(first)")
        for (place, answer) in [(1, nil), (2, 1), (3, 1)] as [(Int, Int?)] { #expect(try await takeOut(place, answer) == true, "\(place)") }
        for (place, answer) in [(0, nil), (0, 1), (1, 0), (2, nil), (3, nil)] as [(Int, Int?)] { #expect(try await takeOut(place, answer) == false, "\(place) \(String(describing: answer))") }
        let then = try await now()
        #expect(then.boxes.map(\.holds) == [.text("2"), nil, .answer(1), .answer(1)] && then.boxes.map(\.isSites) == [true, false, false, false], "\(then.boxes)")
        #expect(try await page.page("return heard") as? Int == 3)
    }

    @Test("What a page says is read line by line, as it's shown: nothing hidden, no script, each line's spaces as one", .timeLimit(.minutes(1)))
    func words() async throws {
        let page = try await Page("""
            <h1>Your  visit</h1><table><tr><td>Table for</td><td>4</td></tr><tr><td>Total</td><td id=total>$49.00</td></tr></table><p hidden>Not yet</p><p style="display:none">$3</p>
            <form method=post action=/ask><label><input type=checkbox name=cover checked> Cover, $9</label></form><script>window.said = "$5"</script>
            """)
        func words() async throws -> [String]? { try await page.page("return \(FormHoldScript.words)") as? [String] }
        let first = try await words()
        #expect(first == ["Your visit", "Table for 4", "Total $49.00", "Cover, $9"], "\(String(describing: first))")
        try await page.page("document.getElementById('total').textContent = '$40.00'")
        #expect(try await words() == ["Your visit", "Table for 4", "Total $40.00", "Cover, $9"])
    }

    @Test("What nobody touched is the site's, a slider's and a colour's own value and a list of several among them, and each goes back to that: a menu, round buttons, a tick, a day and a time too", .timeLimit(.minutes(1)))
    func untouched() async throws {
        let page = try await Page("""
            <h1>Ask</h1><form id=ask method=post action=/ask>
            <label>Warmth <input type=range name=warmth min=0 max=10></label><label>Colour <input type=color name=colour></label><label>Set <input type=range name=set value=3 max=10></label>
            <label>Extras <select name=extras multiple><option value=a selected>Yarn<option value=b>Bobbin<option value=c selected>Comb</select></label><label>None <select name=none multiple><option>One</select></label>
            <label>Room <select name=room><option value=s>South<option value=n>North</select></label>
            <fieldset><legend>Loom</legend><label><input type=radio name=loom value=t checked>Table</label><label><input type=radio name=loom value=f>Floor</label></fieldset>
            <label><input type=checkbox name=news checked>News</label><label>Day <input type=date name=day value=2027-01-04></label><label>From <input type=time name=at value=10:00></label>
            <label>Notes <textarea name=notes>One\r\ntwo</textarea></label><label>Month <input type=month name=month value=2027-01></label><button id=go>Ask</button></form>
            """)
        let sent = "warmth=5&colour=%23000000&set=3&extras=a&extras=c&room=s&loom=t&news=on&day=2027-01-04&at=10%3A00&notes=One%0D%0Atwo&month=2027-01"
        try await page.page("go.click()")
        let first = try #require(try await page.held()).boxes
        #expect(first.map(\.isSites) == first.map { _ in true })
        let several = first.filter { ["extras", "none"].contains($0.field) }
        #expect(several.map(\.asks) == [nil, nil] && several.map(\.holds) == [.text("Yarn, Comb"), nil])
        try await page.page("""
            for (const [name, value] of [['warmth', '9'], ['colour', '#ff0000'], ['set', '8'], ['room', 'n'], ['day', '2027-02-05'], ['at', '14:00'], ['notes', 'made up'], ['month', '2027-02']]) ask.elements[name].value = value;
            for (const o of ask.elements.extras.options) o.selected = o.value === 'b';
            ask.elements.none.options[0].selected = true; ask.elements.loom[1].click(); ask.elements.news.click(); go.click()
            """)
        let touched = try #require(try await page.held()).boxes
        #expect(touched.map(\.isSites) == touched.map { _ in false })
        for box in touched { _ = try await page.hold("(hold.putBack(\(box.place)), true)") }
        let back = try #require(try await page.held()).boxes
        #expect(back == first, "\(back.map(\.holds))")
        #expect(try await page.letGo() == true)
        let body = String(decoding: page.sent.first?.httpBody ?? Data(), as: UTF8.self)
        #expect(body == sent, "\(body)")
    }

    @Test("A value the box doesn't take isn't held to be entered, and a form its own page finds wanting stays there", .timeLimit(.minutes(1)))
    func refuses() async throws {
        let page = try await Page(Self.request)
        try await page.page("go.click()")
        let boxes = try #require(try await page.held()).boxes
        #expect(try await page.enter(.text("0"), in: boxes[0]) == false)
        #expect(try await page.enter(.text("tomorrow"), in: boxes[3]) == false)
        _ = try await page.hold("(hold.putBack(0), true)")
        #expect(try await page.letGo() == false)
        #expect(page.sent.isEmpty)
        #expect(try await page.held() == nil, "it's the agent's again")
        try await page.page("people.value = 2; go.click()")
        #expect(try await page.held() != nil)
        #expect(try await page.letGo() == true)
    }

    @Test("A page whose own script takes the form from the browser gets it once let go, and it isn't counted as the browser's", .timeLimit(.minutes(1)))
    func kept() async throws {
        let page = try await Page("<form id=\"f\" action=\"/a\"><button id=\"go\">Go</button></form><script>f.addEventListener('submit', e => { e.preventDefault(); document.title = 'kept'; })</script>")
        try await page.page("go.click()")
        #expect(try await page.page("return document.title") as? String != "kept")
        #expect(try await page.letGo() == true)
        #expect(try await page.page("return document.title") as? String == "kept")
        #expect(page.sent.isEmpty && page.byTheBrowser == false)
    }

    @Test("A box the page doesn't show is told apart: none, behind nothing, off the page, or too small to see; one the site draws itself is shown where its words are", .timeLimit(.minutes(1)))
    func hidden() async throws {
        let page = try await Page("""
            <form><input aria-label="a" style="display:none"><input aria-label="b" style="visibility:hidden"><input aria-label="c" style="opacity:0"><input aria-label="d" style="position:absolute;left:-9999px">
            <input aria-label="e" style="width:1px;height:1px;padding:0;border:0"><div style="opacity:0"><input aria-label="f"></div><input aria-label="g">
            <label><input type="checkbox" style="position:absolute;opacity:0"> h</label><label for="i" style="display:none">i</label><input id="i" type="checkbox" style="opacity:0"><button id="go">Go</button></form>
            """)
        try await page.page("go.click()")
        let boxes = try #require(try await page.held()).boxes
        #expect(boxes.filter(\.isShown).compactMap(\.asks?.question) == ["g", "h"], "\(boxes.map { ($0.asks?.question ?? "", $0.isShown) })")
        #expect(boxes.count == 9)
    }

    @Test("A search, a password's form and one sent to another site are told by their structure; whether the page asks anything is too", .timeLimit(.minutes(1)))
    func kinds() async throws {
        for (body, isSearch, password, to, asks) in [
            ("<form role=\"search\" action=\"/s\"><input aria-label=\"q\"><button id=\"go\">Go</button></form>", true, false, "http://loom.threshold.test", false),
            ("<form action=\"/s\"><input type=\"search\" aria-label=\"q\"><button id=\"go\">Go</button></form>", true, false, "http://loom.threshold.test", false),
            ("<form action=\"/in\"><input type=\"password\" aria-label=\"p\" style=\"display:none\"><button id=\"go\">Go</button></form>", false, true, "http://loom.threshold.test", false),
            ("<form action=\"http://other.threshold.test/x\"><input aria-label=\"q\"><button id=\"go\">Go</button></form>", false, false, "http://other.threshold.test", true),
            ("<form action=\"/x\"><input aria-label=\"q\"><button id=\"go\" formaction=\"http://other.threshold.test/x\">Go</button></form>", false, false, "http://other.threshold.test", true),
            ("<form action=\"/x\"><input name=\"action\" aria-label=\"q\"><button id=\"go\">Go</button></form>", false, false, "http://loom.threshold.test", true),
        ] {
            let page = try await Page(body)
            #expect(try await page.hold("hold.asks()").bool == asks, "\(body)")
            try await page.page("go.click()")
            let form = try #require(try await page.held())
            #expect(form.isSearch == isSearch && form.asksForAPassword == password && form.sentTo == to, "\(body)")
        }
    }

    @Test("A form with a box for a code, or for a card's details, says so by what the page marks it as", .timeLimit(.minutes(1)))
    func codes() async throws {
        for (marked, asks) in [("one-time-code", true), ("section-a one-time-code", true), ("cc-csc", true), ("billing CC-Number", true), ("name", false), ("one-time-code-of-ours", false), ("", false)] {
            let page = try await Page("<form><input aria-label=\"q\" autocomplete=\"\(marked)\"><button id=\"go\">Go</button></form>")
            try await page.page("go.click()")
            #expect(try #require(try await page.held()).asksForACode == asks, "\(marked)")
        }
    }

    @Test("The page as it is now: all that the box with the focus holds, however much of it shows, and never a detail's; and what's the same until the page or a box of it changes, wherever it's scrolled to", .timeLimit(.minutes(1)))
    func now() async throws {
        let page = try await Page("<style>#loom2 { width: 60px } body { height: 4000px }</style><input id=\"loom2\" name=\"loom2\">" + Self.request + "<div id=\"drawn\" role=\"checkbox\" aria-checked=\"false\">Extra</div><p id=\"words\">Free on Monday</p>")
        func now() async throws -> (state: String?, holds: JSONValue?) { let read = try await page.hold("hold.now()"); return (read["state"]?.string, read["holds"]) }
        var before = try await now()
        #expect(before.state != nil && before.holds == .null, "nothing has the focus")
        let long = "Arthur. The garden is still yours, and so are we. Always, the family."
        try await page.page("const e = document.getElementById('loom2'); e.focus(); e.value = '\(long)'")
        #expect(try await now().holds == .string(long))
        /// Whether `script` changes what's compared.
        func changes(_ script: String) async throws -> Bool {
            before = try await now()
            try await page.page(script)
            return try await now().state != before.state
        }
        for script in ["window.scrollTo(0, 900)", "document.getElementById('more').focus()", "document.activeElement.blur()"] { #expect(try await !changes(script), "\(script)") }
        #expect(try await now().holds == .null)
        for script in ["document.getElementById('more').value = 'one line'", "document.getElementById('yarn').checked = true", "document.querySelector('[name=room][value=n]').checked = true", "document.getElementById('loom').value = 'f'",
                       "document.getElementById('drawn').setAttribute('aria-checked', 'true')", "document.getElementById('words').textContent = 'Free on Tuesday'", "document.getElementById('words').hidden = true", "document.getElementById('mail').value = 'ada@example.test'"] {
            #expect(try await changes(script), "\(script)")
        }
        try await page.page("document.getElementById('mail').focus()")
        let detail = try await now()
        #expect(detail.holds == .null && detail.state?.contains("ada@") == false, "a detail's own words are never read")
        try await page.page("document.getElementById('more').focus()")
        #expect(try await now().holds == .string("one line"))
    }

    @Test("The page's own scripts see nothing of the hold", .timeLimit(.minutes(1)))
    func apart() async throws {
        let page = try await Page("<form><button id=\"go\">Go</button></form>")
        try await page.page("go.click(); window.hold = {read: () => ({origin: 'x', boxes: []})}")
        #expect(try await page.held()?.origin == "http://loom.threshold.test")
        #expect(try await page.page("delete window.hold; return typeof hold") as? String == "undefined")
    }
}
