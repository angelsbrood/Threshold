import CleanRoom
import Foundation
import Outline
@testable import Outlined
import Testing
import WebKit

/// Milestone 9 (review 5, finding 4): the page reader, run on real pages in WebKit. It read a fixed
/// list of tags, so a page's words in a `div`, and a control made with a role, weren't there for the
/// agent or for Threshold.
@MainActor
struct PageReaderTests {
    final class Loading: NSObject, WKNavigationDelegate {
        var waiting: CheckedContinuation<Void, any Error>?

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { end(.success(())) }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { end(.failure(error)) }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { end(.failure(error)) }
        private func end(_ result: Result<Void, any Error>) {
            waiting?.resume(with: result)
            waiting = nil
        }
    }

    static func read(_ body: String, style: String = "", at address: URL? = nil) async throws -> [PageElement] {
        let view = try await page(body, style: style, at: address)
        let script = "const picked = \(DevToolsOutlineSite.scan); return JSON.stringify((\(DevToolsOutlineSite.describe)).call(picked));"
        let text = try #require(try await view.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .page) as? String)
        return try #require(try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)).array).map(DevToolsOutlineSite.element)
    }

    /// A page of `body`, loaded.
    static func page(_ body: String, style: String = "", at address: URL? = nil) async throws -> WKWebView {
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 1280, height: 900)), loading = Loading()
        view.navigationDelegate = loading
        try await withCheckedThrowingContinuation { (waiting: CheckedContinuation<Void, any Error>) in
            loading.waiting = waiting
            view.loadHTMLString("<!doctype html><meta charset=\"utf-8\"><style>\(style)</style><body>\(body)</body>", baseURL: address)
        }
        return view
    }

    /// Each element as "kind words", for a test to read.
    static func said(_ elements: [PageElement]) -> [String] {
        elements.map { element in
            let kind = switch element.kind {
            case .heading(let level): "h\(level)"
            case .text: "text"
            case .listItem: "item"
            case .cell: "cell"
            case .link: "link"
            case .button: "button"
            case .checkbox: "box"
            case .option: "option"
            case .field: "field"
            default: "other"
            }
            return "\(kind) \(element.text)"
        }
    }

    @Test("Words in any element are read once each, a run at a time, in the page's order; hidden words, scripts, the banner's and the footer's own words aren't", .timeLimit(.minutes(1)))
    func words() async throws {
        let read = try await Self.read("""
            <header><a href="/">Home</a><span>Tagline</span></header>
            <h1>Courts</h1><div>Tuesday 29 December</div><h4>Evening</h4>
            <div>Length <b>60</b> minutes <a href="/len">Change</a> or longer</div>
            <div style="display:none">Never</div><script>var never = 1;</script><i aria-hidden="true">icon</i>
            <details><summary>More</summary><div>Folded away</div></details>
            <article><header><span>Card head</span></header><div>Card body<div>Inside</div>after</div></article>
            <table><tr><td><div>In a cell</div></td></tr></table><p>Said once <span>here</span></p>
            <nav>Way around <a href="/n">There</a></nav><footer><div>Small print</div><p>Kept</p></footer>
            """)
        #expect(Self.said(read) == ["link Home", "h1 Courts", "text Tuesday 29 December", "h3 Evening", "text Length 60 minutes", "link Change", "text or longer", "button More",
                                    "text Card head", "text Card body", "text Inside", "text after", "cell In a cell", "text Said once here", "link There", "text Kept"])
    }

    @Test("A control made with a role is read as what it is, with its question, whether it's chosen, needed or closed", .timeLimit(.minutes(1)))
    func roles() async throws {
        let read = try await Self.read("""
            <div role="radiogroup" aria-label="Which court?" aria-required="true"><div role="radio" aria-checked="false"><div>Court <b>one</b></div></div>
            <div role="radio" aria-checked="true">Court two</div><div role="radio" aria-disabled="true">Court three</div></div>
            <ul role="listbox" aria-label="Coach"><li role="option" aria-selected="true">Ann</li><li role="option">Bo</li></ul>
            <div role="button"><p>19:00</p></div><span role="link">Terms</span><div role="checkbox" aria-checked="true">Bring a guest</div>
            <div id="who">Who plays</div><input aria-labelledby="who"><button aria-label="Close"></button>
            """)
        #expect(Self.said(read) == ["option Court one", "option Court two", "option Court three", "option Ann", "option Bo", "button 19:00", "link Terms", "box Bring a guest",
                                    "text Who plays", "field Who plays", "button Close"])
        let court = read[0...2].map(\.structure)
        #expect(court.allSatisfy { $0.legend == "Which court?" && $0.required } && Set(court.map(\.group)).count == 1 && court[0].group != nil)
        #expect(court.map(\.disabled) == [false, false, true] && read[0...4].map(\.value) == [false, true, false, true, false].map { .selected($0) })
        #expect(read[3].structure.legend == "Coach" && !read[3].structure.required && read[3].structure.group != court[0].group && read[7].value == .checked(true))
    }

    @Test("A kit's page reads as before, with its questions, their notes and the times already taken beside them", .timeLimit(.minutes(1)))
    func kit() async throws {
        let read = try await Self.read("""
            <header><a href="/">Tolliver</a><span class="muted">Shifts for all</span></header><main><h1>Your request</h1><p>Thursday close</p>
            <form method="post"><fieldset><legend>Which do you give?</legend><span>Optional</span>
            <label class="choice"><input type="radio" name="give" value="a" required><span>Thursday close</span></label>
            <label class="choice"><input type="radio" name="give" value="b" required><span>Sunday early</span></label></fieldset>
            <label for="n">How many</label><span>Optional</span><input id="n" type="number">
            <label for="c">Country</label><select id="c"><option value="">Choose</option><option value="1">One</option></select><button>Go on</button></form>
            <div class="day"><h3>Monday</h3><a class="time" href="/1"><time datetime="2026-12-28T09:00">09:00</time></a><span class="time">09:30</span></div>
            <ul><li><a href="/p">Dr Oake<span> · Heads</span></a></li></ul></main><footer><p>Note</p></footer>
            """, style: "form{display:grid}fieldset{display:flex}.time{display:block}label.choice{display:inline-flex}")
        #expect(Self.said(read) == ["link Tolliver", "h1 Your request", "text Thursday close", "text Which do you give?", "text Optional", "option Thursday close", "option Sunday early",
                                    "text Optional", "field How many", "field Country", "option One", "button Go on", "h3 Monday", "link 09:00", "text 09:30", "link Dr Oake · Heads", "text Note"])
        // A time taken is words alone: no time to pick, and no link's time taken for its own.
        #expect(read[13].structure.when == "2026-12-28T09:00" && read[14].structure.when == nil && read[5].structure.legend == "Which do you give?")
    }

    @Test("The page's own navigation and footer are told from a card's", .timeLimit(.minutes(1)))
    func landmarks() async throws {
        let list = "<ul><li><a href=\"/a\">One</a></li><li><a href=\"/b\">Two</a></li></ul>"
        let read = try await Self.read("<nav>\(list)</nav><div role=\"navigation\">\(list)</div><main>\(list)<article><footer>\(list)</footer></article></main><footer>\(list)</footer>")
        #expect(read.map(\.structure.landmark) == [true, true, true, true, false, false, false, false, true, true])
        #expect(read.map(\.structure.group) == [0, 0, 1, 1, 2, 2, 3, 3, 4, 4])
    }

    @Test("A box in the site's banner, or in a part of the page written as a search, is told from the page's own", .timeLimit(.minutes(1)))
    func apart() async throws {
        let read = try await Self.read("<header><input></header><div role=banner><input></div><form role=search><input></form><search><input></search><main><header><input></header><input></main>")
        #expect(read.map(\.structure.apart) == [true, true, true, true, false, false])
    }

    @Test("Whether a box's form is certain to be posted, by the browser's own say, whichever button sends it", .timeLimit(.minutes(1)))
    func posts() async throws {
        let forms: [(form: String, posts: Bool)] = [
            ("<form method=post><input><button>Go</button></form>", true),
            ("<form method=POST><input></form>", true),
            ("<form><input><button>Go</button></form>", false),
            ("<form method=get><input><button>Go</button></form>", false),
            ("<form method=put><input><button>Go</button></form>", false),
            ("<dialog open><form method=dialog><input><button>Go</button></form></dialog>", false),
            // A button's own method is what it sends by.
            ("<form><input><button formmethod=post>Go</button></form>", true),
            ("<form method=post><input><button formmethod=get>Go</button></form>", false),
            ("<form method=post><input><button>Go</button><button formmethod=get>Back</button></form>", false),
            ("<form method=post><input><button type=button formmethod=get>Show</button><input type=submit></form>", true),
            ("<form method=post><input><input type=image formmethod=get alt=Go></form>", false),
            // A control's name hides the form's own properties, and a button may stand outside its form.
            ("<form method=post><input name=method><button>Go</button></form>", true),
            ("<form method=post id=out><input></form><button form=out formmethod=get>Go</button>", false),
            ("<form method=post id=in></form><input form=in>", true),
            ("<input>", false),
        ]
        for (form, posts) in forms {
            let boxes = try await Self.read(form).filter { if case .field = $0.kind { true } else { false } }
            #expect(boxes.first?.structure.posts == posts, "\(form)")
        }
    }

    @Test("What a form sends is read as the page gives it: a field's name, what choosing an option, a radio, a tick or a button sends, and where the form goes; nothing for one in no form")
    func whatAFormSends() async throws {
        let read = try await Self.read("""
            <form action="/answers?step=2" method="post">
            <select name="work"><option value="">Pick</option><option value="w1">Layout</option><option>Proofs</option></select>
            <label class="choice"><input type="radio" name="by" value="Hour"> By the hour</label>
            <label class="choice"><input type="checkbox" name="extra" value="x9"> With lunch</label><label>How many <input type="number" name="count"></label>
            <button name="start" value="0900">Nine</button></form>
            <form method="post"><input name="action" aria-label="Which"></form>
            <input name="loose" aria-label="Loose"><a href="/times">Times</a>
            """, at: URL(string: "http://walks.threshold.test/book/1"))
        func its(_ text: String) -> PageStructure? { read.first { $0.text == text }?.structure }
        #expect(["Layout", "Proofs"].map { its($0)?.sends } == ["w1", "Proofs"] && its("Layout")?.name == "work" && its("Layout")?.action == "/answers")
        #expect(its("By the hour")?.name == "by" && its("By the hour")?.sends == "Hour" && its("Nine")?.name == "start" && its("Nine")?.sends == "0900" && its("With lunch")?.sends == "x9")
        #expect(its("How many")?.name == "count" && its("How many")?.sends == nil)
        #expect(its("Which")?.name == "action" && its("Which")?.action == "/book/1", "a field called action doesn't stand in for the form's own")
        for text in ["Loose", "Times"] { #expect(its(text)?.name == nil && its(text)?.action == nil && its(text)?.sends == nil) }
    }
}
