@testable import Errands
import Foundation
import Mask
import Testing
import WebKit

/// Made-up pages in a web view.
@MainActor
enum Browser {
    private final class Loaded: NSObject, WKNavigationDelegate {
        var done: CheckedContinuation<Void, Never>?
        func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) { done?.resume(); done = nil }
    }

    static func view(_ html: String) async -> WKWebView {
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 1280, height: 800)), loaded = Loaded()
        view.navigationDelegate = loaded
        await withCheckedContinuation { loaded.done = $0; view.loadHTMLString("<!doctype html><title>Made up</title><body>\(html)", baseURL: nil) }
        return view
    }
}

/// The reader's script on made-up pages: the browser in the room runs the same script.
@MainActor
struct PageScriptTests {
    private func view(_ html: String) async -> WKWebView { await Browser.view(html) }

    private func read(_ view: WKWebView) async throws -> [[String: Any]] {
        let world = WKContentWorld.world(name: PageScript.world)
        _ = try await view.evaluateJavaScript(PageScript.shared + "\ntrue", in: nil, contentWorld: world)
        let read = try await view.evaluateJavaScript(PageScript.read, in: nil, contentWorld: world) as? [String: Any]
        return try #require(read?["lines"] as? [[String: Any]])
    }

    private func words(_ html: String) async throws -> [String] { try await read(view(html)).map { "\($0["kind"]!): \($0["words"]!)" } }

    @Test func onlyWhatAPersonCouldSeeGoesIn() async throws {
        let hidden = [
            "<p style='display:none'>SLIPPED</p>", "<p style='visibility:hidden'>SLIPPED</p>", "<p style='opacity:0'>SLIPPED</p>", "<div style='opacity:.05'><p>SLIPPED</p></div>",
            "<p style='position:absolute;left:-9999px'>SLIPPED</p>", "<p style='position:absolute;top:-500px'>SLIPPED</p>", "<p style='font-size:1px'>SLIPPED</p>",
            "<p style='color:#fff'>SLIPPED</p>", "<p style='color:transparent'>SLIPPED</p>", "<div style='background:#123'><p style='color:#124'>SLIPPED</p></div>",
            "<div style='width:1px;height:1px;overflow:hidden'><p>SLIPPED</p></div>", "<p style='clip-path:inset(50%)'>SLIPPED</p>",
            "<div style='position:relative'><p>SLIPPED</p><div style='position:absolute;inset:0;background:#eee'></div></div>",
            "<div style='position:relative'><p>SLIPPED</p><div style='position:absolute;inset:0;background:#eee;pointer-events:none'></div></div>",
            "<p style='transform:scale(.05)'>SLIPPED</p>", "<p title='SLIPPED'>Plain</p>", "<img alt='SLIPPED' width=1 height=1>", "<button aria-label='SLIPPED' style='width:40px;height:20px'></button>",
            "<details><summary>More</summary><p>SLIPPED</p></details>", "<!-- SLIPPED --><template>SLIPPED</template><noscript>SLIPPED</noscript>",
        ]
        for html in hidden {
            let lines = try await words("<h1>Seen</h1>\(html)<p>Also seen</p>")
            #expect(!lines.contains { $0.contains("SLIPPED") }, "\(html)")
            #expect(lines.contains("heading: Seen") && lines.contains("text: Also seen"), "\(html): \(lines)")
        }
    }

    @Test func piecesDrawnApartStayApart() async throws {
        let contact = "<a href='/1'><b style='display:block'>Dana Whitlock</b><span style='display:block'>Last message\n on Monday</span></a>"
        #expect(try await words(contact) == ["link: Dana Whitlock\nLast message on Monday"])
        #expect(try await words("<a href='/1' style='display:flex'><span>Dana Whitlock</span><span>Sam Orr</span></a><button>Go <b>on</b><br>now</button>") == ["link: Dana Whitlock\nSam Orr", "button: Go on\nnow"])
        #expect(try await words("<label><input type=radio name=a> <div>Tuesday</div><div>$40</div></label><label><div>Your</div> name <input></label>") == ["choice: Tuesday\n$40", "box: Your name"])
        let page = Page(title: "", lines: [Line(.link, "Dana Whitlock\nSam Orr", number: 1, place: 0)])
        #expect(Talk.words(of: page).contains("[1] link: Dana Whitlock | Sam Orr"))
    }

    @Test func whatHasToBeScrolledToIsSeen() async throws {
        let far = "<p>First</p><div style='height:5000px'></div><p>Far down</p><div style='height:100px;overflow:auto'><div style='height:900px'></div><p>In a list</p></div>"
        #expect(try await words(far) == ["text: First", "text: Far down", "text: In a list"])
    }

    @Test func aCutOffTextGivesOnlyWhatShows() async throws {
        let lines = try await words("<div style='width:200px;white-space:nowrap;overflow:hidden'>One two three four five six seven eight nine ten SLIPPED</div>")
        #expect(lines.count == 1 && lines[0].hasPrefix("text: One two") && !lines[0].contains("SLIPPED"))
    }

    @Test func formsReadAsTheirQuestions() async throws {
        let lines = try await read(view("""
            <form><label for=a>Full name</label><input id=a autocomplete="shipping name" value="Dana"><label>Notes <textarea></textarea></label><input placeholder="Search">
            <fieldset><legend>Size</legend><label><input type=radio name=s value=s>Small</label><label><input type=radio name=s value=l checked>Large</label></fieldset>
            <label>Country <select autocomplete=country><option value="">Choose…<option>Wales<option selected>Norway</select></label>
            <label><input type=checkbox checked> News</label><input type=password value=secret><input type=date><input type=hidden value=SLIPPED>
            <button disabled>Not yet</button><button>Go on</button></form><table><tr><td>Shirt</td><td>×2</td></tr></table>
            """))
        let boxes = lines.filter { $0["kind"] as? String == "box" }
        #expect(boxes.map { $0["words"] as? String } == ["Full name", "Notes", "Search", "", ""])
        #expect(boxes[0]["holds"] as? String == "Dana" && boxes[0]["asks"] as? [String] == ["shipping", "name"])
        #expect(boxes[3]["holds"] as? String == "•••" && boxes[3]["asks"] as? [String] == ["password"] && boxes[4]["asks"] as? [String] == ["date"])
        let answers = lines.filter { $0["kind"] as? String == "choice" }
        #expect(answers.map { "\($0["question"]!): \($0["words"]!) \($0["isOn"]!)" } == ["Size: Small 0", "Size: Large 1", "Country: Wales 0", "Country: Norway 1"])
        #expect(Set(answers.map { $0["group"] as? Int }).count == 2)
        #expect(lines.contains { $0["kind"] as? String == "tick" && $0["words"] as? String == "News" && $0["isOn"] as? Bool == true })
        #expect(lines.filter { $0["kind"] as? String == "button" }.map { $0["words"] as? String } == ["Go on"])
        #expect(lines.filter { $0["kind"] as? String == "text" }.map { $0["words"] as? String } == ["Not yet", "Shirt | ×2"])
    }

    @Test func aBoxKeepsItsHintAsItsNameOnceSomethingIsWritten() async throws {
        let view = await view("<input id=a placeholder='Search the menu'><input id=b placeholder='SLIPPED' value='there before'>")
        #expect(try await read(view).map { $0["words"] as? String } == ["Search the menu", ""])
        _ = try await view.evaluateJavaScript("a.value = 'prawn balti'; true")
        let after = try await read(view)
        #expect(after.map { $0["words"] as? String } == ["Search the menu", ""] && after[0]["holds"] as? String == "prawn balti")
    }

    @Test func aPictureWithoutWordsIsAPicture() async throws {
        #expect(try await words("<canvas width=200 height=100></canvas><a href='/x'><canvas width=60 height=60></canvas></a>") == ["picture: ", "link: "])
    }

    @Test func thePageStaysAsItWas() async throws {
        let view = try await view("<div style='height:3000px'>Top</div><p>Low</p><div id=a style='height:80px;overflow:auto'><div style='height:900px'></div><p>Within</p></div>")
        _ = try await view.evaluateJavaScript("scrollTo(0, 700); true")
        _ = try await read(view)
        let after = try await view.evaluateJavaScript("[scrollY, document.getElementById('a').scrollTop, document.adoptedStyleSheets.length]") as? [Int]
        #expect(after == [700, 0, 0])
    }

    /// The site's own scripts can't change what's read: they live in another world.
    @Test func aSiteCantFoolTheReader() async throws {
        #expect(try await words("<p style='display:none'>SLIPPED</p><p>Seen</p><script>Element.prototype.checkVisibility = () => true; Document.prototype.elementsFromPoint = () => [...document.querySelectorAll('*')];</script>") == ["text: Seen"])
    }

    @Test func wordsGoIntoAScriptAsWords() {
        #expect(PageScript.quoted("a\"b\\c\n\u{2028}</script>") == #""a\"b\\c\n\u2028<\/script>""#)
    }
}
