import CleanRoom
import Darwin
import Envelope
import Foundation
@testable import Handoff
import JavaScriptCore
import Testing
import WebKit

// The filler's read of a page's forms, and its submit, over a DevTools session whose other end is
// a stand-in for Chromium: it runs the filler's own scripts in JavaScriptCore, on a stub page
// whose forms and buttons answer as the standard says a browser's do.

/// The browser's end of the session.
private final class StandInChromium: @unchecked Sendable {
    let session: DevToolsSession
    private let context: JSContext

    init() throws {
        var ends: [Int32] = [0, 0]
        precondition(socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0)
        session = DevToolsSession(descriptor: ends[0])
        context = try #require(JSContext())
        context.evaluateScript(Self.page)
        precondition(context.exception == nil, "\(context.exception!)")
        let browser = ends[1]
        Thread.detachNewThread { [self] in serve(browser) }
    }

    /// Answers each command until the session closes, and says a page loaded after each submit.
    private func serve(_ end: Int32) {
        defer { Darwin.close(end) }
        var reassembler = FrameReassembler<DevTools.FrameType>()
        var buffer = [UInt8](repeating: 0, count: 1 << 16)
        while case let count = Darwin.read(end, &buffer, buffer.count), count > 0 {
            for frame in (try? reassembler.feed(Data(buffer[0..<count]))) ?? [] {
                let answers = context.objectForKeyedSubscript("answer")?.call(withArguments: [String(decoding: frame.body, as: UTF8.self)])?.toArray() as? [String] ?? []
                for answer in answers {
                    guard let data = try? DevTools.frame(Data(answer.utf8)) else { return }
                    _ = data.withUnsafeBytes { Darwin.write(end, $0.baseAddress!, $0.count) }
                }
            }
        }
    }

    private static let page = """
        class HTMLElement {
          constructor(name, attributes) { this.tagName = name.toUpperCase(); this.attributes = attributes; this.id = attributes.id; }
          getAttribute(name) { return this.attributes[name] ?? null; }
          matches() { return this.hasAttribute('disabled'); }
          querySelectorAll() { return []; }
          hasAttribute(name) { return name in this.attributes; }
          getBoundingClientRect() { return {left: 10, top: 10, right: 150, bottom: 30, width: 140, height: 20}; }
          checkVisibility() { return true; }
        }
        // A method as a form or a button states it: GET for a word the standard doesn't know.
        const stated = word => ['post', 'dialog'].includes(word.toLowerCase()) ? word.toLowerCase() : 'get';
        class HTMLFormElement extends HTMLElement {
          get method() { return stated(this.getAttribute('method') ?? ''); }
          get action() { return location.origin + (this.getAttribute('action') ?? '/page'); }
          get elements() { return controls.filter(c => c.form === this && c.type !== 'image'); }
          getRootNode() { return document; }
          requestSubmit(button) { sent.push(`${this.id} by ${button ? button.id : 'itself'}`); }
        }
        class HTMLButtonElement extends HTMLElement {
          get type() { return this.getAttribute('type') ?? 'submit'; }
          get name() { return this.getAttribute('name') ?? ''; }
          get value() { return this.getAttribute('value') ?? ''; }
          get formAction() { return location.origin + (this.getAttribute('formaction') ?? '/page'); }
          get formMethod() { const own = this.getAttribute('formmethod'); return own === null ? '' : stated(own); }
        }
        class HTMLInputElement extends HTMLButtonElement {
          get type() { return this.getAttribute('type') ?? 'text'; }
          get checked() { return this.hasAttribute('checked'); }
          get labels() { return []; }
        }
        class HTMLSelectElement extends HTMLElement {}
        class HTMLTextAreaElement extends HTMLElement {}

        // No form here sends anything that isn't a control's.
        class FormData { keys() { return []; } }

        const forms = [], controls = [], sent = [], held = [], ran = [];
        const document = {forms, documentElement: {scrollWidth: 1280, scrollHeight: 800}, querySelectorAll: () => controls, getElementById: () => null};
        const window = {scrollX: 0, scrollY: 0};
        const location = {origin: 'http://shop.threshold.test', pathname: '/order'};
        const performance = {getEntriesByType: () => [{responseStatus: 200}]};
        const button = attributes => new HTMLButtonElement('button', attributes), input = attributes => new HTMLInputElement('input', attributes);
        function form(attributes, ...inside) {
          const made = new HTMLFormElement('form', attributes);
          forms.push(made);
          for (const control of inside) {
            control.form = made;
            controls.push(control);
            // A control's name hides the form's property of that name.
            if (control.getAttribute('name') === 'method') Object.defineProperty(made, 'method', {value: control});
          }
        }
        form({id: 'search', method: 'GET'}, input({type: 'search'}), button({id: 'find'}));
        form({id: 'plain'}, button({id: 'go'}));
        form({id: 'blank', method: ''}, button({id: 'send'}));
        form({id: 'order', method: 'POST'}, input({autocomplete: 'name'}), button({id: 'confirm'}));
        form({id: 'courier', method: 'post'}, input({type: 'radio', name: 'method'}), button({id: 'choose'}));
        form({id: 'override', method: 'get'}, button({id: 'place', formmethod: 'post'}));
        form({id: 'back', method: 'post'}, button({id: 'return', formmethod: 'get'}), button({id: 'help', type: 'button'}), button({id: 'pay'}));
        form({id: 'picture', method: 'post'}, input({id: 'picture-button', type: 'image'}));
        form({id: 'twice', method: 'post'}, button({id: 'top'}), button({id: 'bottom', value: 'unnamed'}));
        form({id: 'either', method: 'post'}, button({id: 'yes', name: 'act', value: 'confirm'}), button({id: 'no', name: 'act', value: 'cancel'}));
        form({id: 'elsewhere', method: 'post', action: '/book'}, button({id: 'keep'}), button({id: 'drop', formaction: '/cancel'}));
        form({id: 'close', method: 'dialog'}, button({id: 'shut'}));
        form({id: 'bare', method: 'post'});

        function answer(message) {
          const {id, method, params, sessionId} = JSON.parse(message), before = sent.length;
          const hold = object => ({objectId: String(held.push(object) - 1)}), result = value => ({result: params.returnByValue ? {value} : hold(value)});
          const run = {
            'Runtime.evaluate': () => result((0, eval)(params.expression)),
            'Target.getTargets': () => ({targetInfos: [{targetId: 'page', type: 'page', url: location.origin + location.pathname}]}),
            'Target.attachToTarget': () => ({sessionId: 'page'}),
            'Runtime.callFunctionOn': () => ran.push(params.functionDeclaration) && result((0, eval)(`(${params.functionDeclaration})`).apply(held[params.objectId], params.arguments.map(a => a.value))),
            'Runtime.getProperties': () => ({result: Object.entries(held[params.objectId]).map(([name, value]) => ({name, value: hold(value)}))}),
          }[method];
          const answers = [{id, sessionId, result: run ? run() : {}}];
          if (sent.length > before) answers.push({method: 'Page.loadEventFired', params: {}, sessionId});
          return answers.map(each => JSON.stringify(each));
        }
        """
}

@MainActor
struct DevToolsFormTests {
    /// Each form of the stub page: its method, its submit buttons', and how the filler sends it,
    /// nil for one it never does.
    static let expected: [(id: String, method: FormMethod, buttons: [FormMethod], sent: String?)] = [
        ("search", .get, [.get], nil),
        ("plain", .unstated, [.unstated], nil),
        ("blank", .unstated, [.unstated], nil),
        ("order", .post, [.post], "order by confirm"),
        ("courier", .post, [.post], "courier by choose"),
        ("override", .get, [.post], "override by place"),
        ("back", .post, [.get, .post], "back by pay"),
        ("picture", .post, [.post], "picture by picture-button"),
        // Two buttons that post it: the first, when both send the same.
        ("twice", .post, [.post, .post], "twice by top"),
        ("either", .post, [.post, .post], nil),
        ("elsewhere", .post, [.post, .post], nil),
        ("close", .dialog, [.dialog], nil),
        ("bare", .post, [], "bare by itself"),
    ]

    @Test("The browser's own say on how each form is sent, by its buttons too, and a submit by the button that posts it")
    func readsAndSends() async throws {
        let chromium = try StandInChromium()
        defer { chromium.session.close() }
        let page = DevToolsFormPage(chromium.session, target: "page")
        let forms = try await page.forms()
        #expect(forms.map(\.method) == Self.expected.map(\.method))
        #expect(forms.map { $0.buttons.map(\.method) } == Self.expected.map(\.buttons))
        #expect(forms.map { $0.sent != nil } == Self.expected.map { $0.sent != nil })
        #expect(forms.map(\.address) == Self.expected.map { "http://shop.threshold.test" + ($0.id == "elsewhere" ? "/book" : "/page") })
        for form in forms where form.sent != nil {
            #expect(try await page.submit(form, timeout: .seconds(5)) == EndpointAnswer(status: 200, url: "http://shop.threshold.test/order"))
        }
        let sent = try await chromium.session.send("Runtime.evaluate", ["expression": "sent", "returnByValue": true])
        #expect(sent["result"]?["value"]?.array?.compactMap(\.string) == Self.expected.compactMap(\.sent))
    }

    @Test("A browser reads the words beside a form's boxes in each of its scripts that names a box, or in none", .timeLimit(.minutes(1)), arguments: [false, true])
    func readsTheRowOrNot(_ isOn: Bool) async throws {
        let chromium = try StandInChromium()
        defer { chromium.session.close() }
        let browser = DevToolsBrowser(chromium.session, rowWords: isOn), page = try await browser.open(try #require(try await browser.pages().first))
        var box = try #require(try await page.forms().first?.controls.first)
        box.agreement = "I agree to the terms"
        #expect(try await page.agree(to: box) == false, "the page's box says nothing of the kind")
        let ran = try await chromium.session.send("Runtime.evaluate", ["expression": "[...new Set(ran)].filter(s => s.includes('rowsOf')).map(s => s.includes('readRows'))", "returnByValue": true])
        #expect(ran["result"]?["value"]?.array?.map(\.bool) == [isOn, isOn, isOn], "what its controls are, what's set, and the tick: \(ran)")
    }

    @Test("A form read again, after the page changed its address, its method or its button's: how it's sent now, and the controls it had")
    func readsAgain() async throws {
        let chromium = try StandInChromium()
        defer { chromium.session.close() }
        let page = DevToolsFormPage(chromium.session, target: "page")
        let forms = try await page.forms()
        let order = try #require(forms.first { $0.sent != nil }), same = try await page.again(order)
        #expect(same.handle == order.handle && same.controls == order.controls && same.controls.count == 1)
        #expect(try same.sent?.sendsTheSame(as: #require(order.sent)) == true)
        for (change, address, method) in [("forms[3].attributes.action = '/news'", "/news", FormMethod.post), ("forms[3].attributes.method = 'get'", "/news", .get),
                                          ("controls.find(c => c.id === 'confirm').attributes.formmethod = 'post'", "/news", .post)] {
            _ = try await chromium.session.send("Runtime.evaluate", ["expression": .string(change), "returnByValue": true])
            let now = try await page.again(order)
            #expect(now.address == "http://shop.threshold.test" + address && now.buttons.map(\.method) == [method] && now.buttons.map(\.address) == [now.address], "\(change)")
        }
        // And what it has set: nothing at first, then what the page puts there, on the control it is.
        #expect(order.set.isEmpty && same.set.isEmpty)
        let change = "controls.find(c => c.form === forms[3]).attributes = {title: 'Code', value: 'SAVE10'}"
        _ = try await chromium.session.send("Runtime.evaluate", ["expression": .string(change), "returnByValue": true])
        #expect(try await page.again(order).set == [AlreadySet(control: order.controls[0].id, type: "text", label: "Code", state: .holds("SAVE10"))])
    }

    @Test("What each button sends, as a real browser engine has it: its name and value, its own address or the form's, and an image's place", .timeLimit(.minutes(1)))
    func whatButtonsSend() async throws {
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600)), loading = Loading()
        view.navigationDelegate = loading
        await withCheckedContinuation { waiting in
            loading.waiting = waiting
            view.loadHTMLString("""
                <!doctype html><form method=post action="/book"><input name=action><input name=method>
                <button>Confirm</button><button value=spare>Confirm</button><button name=act value=cancel>Cancel</button>
                <button formaction="/cancel" formmethod=get>Cancel</button><input type=submit name=act value=save>
                <input type=image name=map value=unsent alt=Map><input type=image alt=Go><button type=button name=no>Help</button></form>
                """, baseURL: URL(string: "http://shop.threshold.test/review"))
        }
        let script = "return JSON.stringify((\(DevToolsFormPage.describeButtons)).call((\(FormMethod.buttonsOfForm)).call(document.forms[0])));"
        let text = try #require(try await view.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .page) as? String)
        let read = try #require(try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)).array)
        #expect(read.map { [$0["method"]?.string ?? "-", $0["name"]?.string ?? "?", $0["value"]?.string ?? "?", $0["address"]?.string ?? "?"].joined(separator: " ") } == [
            "-   http://shop.threshold.test/book", "-   http://shop.threshold.test/book", "- act cancel http://shop.threshold.test/book", "get   http://shop.threshold.test/cancel",
            "- act save http://shop.threshold.test/book", "- map.x  http://shop.threshold.test/book", "- x  http://shop.threshold.test/book",
        ])
        // The form's own address, though a box named "action" hides it.
        let own = "return (\(DevToolsFormPage.addressOfForm)).call(document.forms[0]);"
        #expect(try await view.callAsyncJavaScript(own, arguments: [:], in: nil, contentWorld: .page) as? String == "http://shop.threshold.test/book")
    }

    @Test("What a form has set, as a real browser engine has it: ticks, choices, menus and words, shown or not, a drawn box that states it's on; never what's off, disabled or hidden, nor a detail's words", .timeLimit(.minutes(1)))
    func whatIsSet() async throws {
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600)), loading = Loading()
        view.navigationDelegate = loading
        await withCheckedContinuation { waiting in
            loading.waiting = waiting
            view.loadHTMLString("""
                <!doctype html><form method=post action="/book"><input type=hidden name=token value=k3>
                <label><input type=checkbox name=towels checked> Add towel hire,
                  <b>$6 a month</b></label><label><input type=checkbox name=news> Email me</label>
                <input id=cover type=checkbox name=cover checked style="display:none"><label for=cover>Add cover, $9</label>
                <label><input type=checkbox checked disabled> Card fee</label>
                <fieldset><legend>Delivery</legend><label><input type=radio name=how value=1 checked> Courier, $14</label><label><input type=radio name=how value=2> Post, $3</label></fieldset>
                <label><input type=radio name=lone checked> Pay monthly</label>
                <label>Plan <select name=plan><option value="">Choose…</option><option value=y selected>Yearly</option></select></label>
                <label>Size <select name=size><option value="">Choose…</option><option value=m>M</option></select></label>
                <label for=tip>Tip</label><input id=tip type=range name=tip min=0 max=30 value=15>
                <input name=code aria-label="Code" value=" SAVE10 "><input name=empty placeholder=Notes>
                <label>Work phone<input type=tel value="555 0100"></label><input name=who autocomplete="section-a name" title=Name value="Wren Tally">
                <div role=switch aria-checked=true>Gift wrap, $4</div><div role=switch aria-checked=false>Ribbon</div>
                <div role=radiogroup aria-label=Seat><span role=radio aria-checked=true>Window, $8</span><span role=radio aria-checked=false>Aisle</span></div>
                <input type=checkbox name=bare checked><button name=act value=yes>Book</button></form>
                <label><input type=checkbox checked> In no form</label>
                """, baseURL: URL(string: "http://shop.threshold.test/review"))
        }
        let script = "const form = document.forms[0]; return JSON.stringify({set: (\(SetControls.ofForm(rowWords: false))).call(form), count: (\(DevToolsFormPage.controlsOfForm)).call(form).length});"
        let text = try #require(try await view.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .page) as? String)
        #expect(!text.contains("555 0100") && !text.contains("Wren") && !text.contains("k3"))
        let read = try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
        let controls = (0..<(read["count"]?.int ?? 0)).map { FormControl(id: "c\($0)", type: "text", autocomplete: nil) }
        let set = try #require(read["set"]?.array).map { try SetControls.read($0, controls: controls) }
        #expect(set == [
            AlreadySet(control: "c1", type: "checkbox", label: "Add towel hire, $6 a month", state: .on), AlreadySet(control: "c3", type: "checkbox", label: "Add cover, $9", state: .on),
            AlreadySet(control: "c5", type: "radio", label: "Delivery", state: .chosen("Courier, $14")), AlreadySet(control: "c7", type: "radio", label: "", state: .chosen("Pay monthly")),
            AlreadySet(control: "c8", type: "select-one", label: "Plan", state: .chosen("Yearly")), AlreadySet(control: "c10", type: "range", label: "Tip", state: .holds("15")),
            AlreadySet(control: "c11", type: "text", label: "Code", state: .holds("SAVE10")), AlreadySet(control: "c13", type: "tel", label: "Work phone", state: .detail),
            AlreadySet(control: "c14", type: "text", label: "Name", state: .detail), AlreadySet(control: "c15", type: "checkbox", label: "", state: .on),
            AlreadySet(type: "switch", label: "Gift wrap, $4", state: .on), AlreadySet(type: "radio", label: "Seat", state: .chosen("Window, $8")),
        ])
    }

    @Test("What a form would send that none of its controls is, as a real browser engine has it: a site's own component, an entry its script adds; by name alone, and none where every name is a control's", .timeLimit(.minutes(1)))
    func whatNobodyRead() async throws {
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600)), loading = Loading()
        view.navigationDelegate = loading
        await withCheckedContinuation { waiting in
            loading.waiting = waiting
            view.loadHTMLString("""
                <!doctype html><form><own-box name=towels>Add towel hire, $6 a month</own-box><input name=note></form>
                <form><input name=note></form>
                <form><input name=""></form>
                <form><label><input type=checkbox name=insurance> Add insurance, $5</label></form>
                <form><input type=hidden name=token value=k3><input name=note dirname=note.dir><input type=checkbox name=news><select name=size><option>M</option></select>
                <own-box>In no name</own-box><own-box name=wrap role=checkbox aria-checked=true>Gift wrap, $4</own-box><button name=act value=yes>Book</button></form>
                <script>
                  customElements.define('own-box', class extends HTMLElement {
                    static formAssociated = true;
                    held = this.attachInternals();
                    connectedCallback() { this.held.setFormValue('k3'); }
                  });
                  const adds = (form, name) => document.forms[form].addEventListener('formdata', e => e.formData.append(name, 'k3'));
                  adds(1, 'cover');
                  adds(2, '');
                  adds(4, 'act');
                  document.forms[3].addEventListener('formdata', () => { document.forms[3].insurance.checked = true; });
                </script>
                """, baseURL: URL(string: "http://shop.threshold.test/review"))
        }
        let script = "return JSON.stringify([...document.forms].map(form => (\(SetControls.ofForm(rowWords: false))).call(form)));"
        let text = try #require(try await view.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .page) as? String)
        #expect(!text.contains("k3") && !text.contains("towels") && !text.contains("cover"))
        let forms = try #require(try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)).array)
        let nobodyRead = AlreadySet(type: "", label: "", state: .on)
        #expect(nobodyRead.line == nil)
        #expect(try forms.map { try ($0.array ?? []).map { try SetControls.read($0, controls: []) } } == [
            [nobodyRead], [nobodyRead], [nobodyRead],
            // A box the page's script ticks as the form is sent is read as it's then.
            [AlreadySet(type: "checkbox", label: "Add insurance, $5", state: .on)],
            // Each name a control's own: hidden, off, a menu's, the button's, a box's direction, a drawn box's that says it's on.
            [AlreadySet(type: "select-one", label: "", state: .chosen("M")), AlreadySet(type: "checkbox", label: "Gift wrap, $4", state: .on)],
        ])
    }

    @Test("What a site wants agreed to, as a real browser engine has it: a required box that isn't ticked, by its words, whether the box or only its label is drawn; ticked only while it says the same", .timeLimit(.minutes(1)))
    func agreements() async throws {
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600)), loading = Loading()
        view.navigationDelegate = loading
        await withCheckedContinuation { waiting in
            loading.waiting = waiting
            view.loadHTMLString("""
                <!doctype html><form method=post action="/book">
                <label><input type=checkbox required> I agree to the
                  <a href="/terms">hall's terms</a>.</label>
                <input id=drawn type=checkbox required style="opacity:0"><label for=drawn>I'm over the hall's age</label>
                <label style="display:none"><input type=checkbox required> Nobody sees this</label>
                <label><input type=checkbox required checked> Ticked by the site</label>
                <label><input type=checkbox required disabled> Closed</label>
                <label><input type=checkbox> Email me</label>
                <input type=checkbox required>
                <label><input type=radio required name=r> A choice</label><label>Words <input required></label>
                <label><input type=checkbox required id=undone> It won't stay</label></form>
                <script>document.getElementById('undone').addEventListener('change', e => { e.target.checked = false; });</script>
                """, baseURL: URL(string: "http://shop.threshold.test/review"))
        }
        func run(_ body: String) async throws -> String { try #require(try await view.callAsyncJavaScript("const list = (\(DevToolsFormPage.controlsOfForm)).call(document.forms[0]); " + body, arguments: [:], in: nil, contentWorld: .page) as? String) }
        let read = try JSONDecoder().decode(JSONValue.self, from: Data(try await run("return JSON.stringify((\(DevToolsFormPage.describeControls(rowWords: false))).call(list).map(c => c.agreement));").utf8))
        #expect(read.array?.map(\.string) == ["I agree to the hall's terms.", "I'm over the hall's age", nil, nil, nil, nil, nil, nil, nil, "It won't stay"], "\(read)")
        func tick(_ place: Int, _ sentence: String) async throws -> String { try await run("const done = (\(DevToolsFormPage.tick(rowWords: false))).call(list[\(place)], \"\(sentence)\"); return done + ' ' + list[\(place)].checked;") }
        #expect(try await tick(0, "I agree to the hall's other terms.") == "false false", "it says something else by now")
        #expect(try await tick(0, "I agree to the hall's terms.") == "true true")
        #expect(try await tick(0, "I agree to the hall's terms.") == "true true", "and stays ticked when asked twice")
        #expect(try await tick(1, "I'm over the hall's age") == "true true", "one whose label alone is drawn")
        #expect(try await tick(9, "It won't stay") == "false false")
    }

    final class Loading: NSObject, WKNavigationDelegate {
        var waiting: CheckedContinuation<Void, Never>?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            waiting?.resume()
            waiting = nil
        }
    }
}
