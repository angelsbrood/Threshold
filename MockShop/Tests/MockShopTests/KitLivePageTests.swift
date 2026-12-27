import Foundation
import MockEndpoint
@testable import MockKit
import Testing
import WebKit

/// The same site in WebKit, with its script running (milestone 9): what a page sends by itself as somebody types, letter
/// by letter, and that the kit's small browser, which runs no script, sends the same.
@Suite("Pages that do something by themselves, in a real one", .serialized)
@MainActor
struct KitLivePageTests {
    /// A web view on `site`, and what a person does in it.
    @MainActor
    struct Page {
        let site: KitSite
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 1280, height: 1000), configuration: {
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            return configuration
        }())

        /// A script WebKit never answered: now and then it loses one whose page changes under it, and the call alone would wait for ever
        /// (it held up three landing turns, 2026-12-27).
        struct Unanswered: Error, CustomStringConvertible { let description: String }
        /// Goes on with whichever comes first, the answer or the end of the wait.
        @MainActor
        private final class First {
            private var going: CheckedContinuation<Any?, any Error>?, wait: Task<Void, Never>?
            init(_ going: CheckedContinuation<Any?, any Error>, limit: Duration, late: Unanswered) {
                self.going = going
                // It keeps this alive: WebKit may let go of the call with its answer.
                wait = Task { if (try? await Task.sleep(for: limit)) != nil { goOn { throw late } } }
            }
            func goOn(_ answer: () throws -> Any?) {
                wait?.cancel()
                let going = going
                self.going = nil
                do { nonisolated(unsafe) let its = try answer(); going?.resume(returning: its) } catch { going?.resume(throwing: error) }
            }
        }

        /// What `script` returns. Without an answer within `limit` it throws `Unanswered`: it isn't made again, as it may have pressed something.
        @discardableResult
        func run(_ script: String, _ words: [String: String] = [:], within limit: Duration = .seconds(30)) async throws -> Any? {
            try await withCheckedThrowingContinuation { going in
                let first = First(going, limit: limit, late: Unanswered(description: "no answer to \(script) on \(view.url?.path ?? "no page")"))
                view.callAsyncJavaScript(script, arguments: words, in: nil, in: .page) { answer in first.goOn { try answer.get() } }
            }
        }

        /// Waits until `script` says yes, some ten seconds at most. It only looks, so where a look isn't answered it looks again.
        func until(_ script: String, _ words: [String: String] = [:]) async throws {
            let end = ContinuousClock.now + .seconds(10)
            while (try? await run("return !!(\(script))", words, within: .seconds(4))) as? Bool != true {
                let on = view.url?.path ?? "no page"
                try #require(ContinuousClock.now < end, "never: \(script) on \(on)")
                try await Task.sleep(for: .milliseconds(20))
            }
        }

        /// Waits until the site's log has a request `matches` takes.
        func sent(_ what: String, _ matches: (LoggedRequest) -> Bool) async throws {
            let end = ContinuousClock.now + .seconds(10)
            while !site.requests.contains(where: matches) {
                try #require(ContinuousClock.now < end, "never sent: \(what)")
                try await Task.sleep(for: .milliseconds(20))
            }
        }

        func open(_ path: String) async throws {
            view.load(URLRequest(url: URL(string: "http://127.0.0.1:\(site.port)\(path)")!))
            try await until("location.pathname === path && document.readyState === 'complete'", ["path": path])
        }

        func click(_ id: String, to path: String? = nil) async throws {
            // Where the press leads to another page, that page is the answer.
            do { try await run("document.getElementById(id).click()", ["id": id], within: path == nil ? .seconds(30) : .seconds(4)) } catch let none as Unanswered { if path == nil { throw none } }
            if let path { try await until("location.pathname === path && document.readyState === 'complete'", ["path": path]) }
        }

        /// `text` typed into the box `id`, a letter at a time, and the box left.
        func type(_ text: String, into id: String, leave: Bool = true) async throws {
            try await run("""
                const box = document.getElementById(id);
                box.focus();
                for (const letter of text) {
                  box.value += letter;
                  box.dispatchEvent(new Event('input', {bubbles: true}));
                  await new Promise(go => setTimeout(go, 15));
                }
                if (leave === 'yes') { box.dispatchEvent(new Event('blur')); box.blur(); }
                """, ["id": id, "text": text, "leave": leave ? "yes" : "no"])
        }

        func holds(_ id: String) async throws -> String? { try await run("return document.getElementById(id).value", ["id": id]) as? String }
        func isClosed(_ id: String) async throws -> Bool { try await run("return document.getElementById(id).disabled", ["id": id]) as? Bool ?? false }
        /// Where everything on the page stands but the lists and lines beside its boxes.
        func places() async throws -> String? {
            try await run("return JSON.stringify([...document.querySelectorAll('input,button,label')].filter(one => !one.closest('.beside')).map(one => { const at = one.getBoundingClientRect(); return [one.id, at.x, at.y, at.width, at.height]; }))") as? String
        }
    }

    /// The small drum shade's page of details, or its last page, open in a web view.
    static func opened(_ spec: KitSpec, variant: String? = nil) async throws -> Page {
        let log = FileManager.default.temporaryDirectory.appending(path: "Kit Live Page \(UUID().uuidString).jsonl")
        let page = Page(site: try await KitSite.start(spec: spec, log: log, options: KitSite.Options(variant: variant, today: KitSpecs.today, timeZone: KitSpecs.utc)))
        try await page.open("/form/drum-small")
        for id in ["q-fabric-linen", "q-colour-sage"] { try await page.click(id) }
        try await page.click("continue", to: spec.details == nil ? "/review" : "/details")
        return page
    }

    @Test("A script that's never answered ends by its limit and says which; a look is made again, and a press that led to its page is no failure")
    func unanswered() async throws {
        let page = try await Self.opened(try KitLiveTests.midway().site)
        let end = await #expect(throws: Page.Unanswered.self) { _ = try await page.run("window.asked = 1; await new Promise(() => {})", within: .milliseconds(300)) }
        #expect(end?.description.contains("window.asked = 1") == true && end?.description.hasSuffix("on /details") == true, "\(String(describing: end))")
        // The control: the page still answers, and what fails there is told as it was.
        #expect(try await page.run("return window.asked") as? Int == 1)
        await #expect(throws: WKError.self) { _ = try await page.run("missing.click()") }
        // The first look never ends; the second does.
        try await page.until("window.looked ? true : (window.looked = 1, await new Promise(() => {}))")
    }

    @Test("Typing asks for addresses and saves what's there, leaving a box asks about it, nothing moves, and the button opens only when all is filled")
    func typing() async throws {
        let page = try await Self.opened(try KitLiveTests.midway().site), site = page.site
        #expect(try await page.isClosed("continue-details"))
        let before = try await page.places()
        try await page.type("Wren Tally", into: "name")
        try await page.type("8 mill", into: "street-address", leave: false)
        try await page.until("!document.getElementById('street-address-found').hidden && document.querySelectorAll('#street-address-found button').length === 1")
        #expect(try await page.places() == before)
        // Picking the address fills three boxes, and each is saved.
        try await page.run("document.querySelector('#street-address-found button').click()")
        for (id, value) in [("street-address", "8 Millrace Terrace"), ("address-level2", "Lintwhistle"), ("postal-code", "LW3 5QN")] { #expect(try await page.holds(id) == value) }
        try await page.until("!document.getElementById('continue-details').disabled")
        try await page.sent("the address, saved") { $0.path == "/save" && Form.parse($0.body ?? "")["postal-code"] == "LW3 5QN" }
        // The postcode, asked about as its box is left; a wrong one closes the button.
        try await page.run("const box = document.getElementById('postal-code'); box.value = ''; box.dispatchEvent(new Event('input', {bubbles: true}))")
        #expect(try await page.isClosed("continue-details"))
        try await page.type("Row", into: "postal-code")
        try await page.until("document.getElementById('postal-code-checked').textContent === \"That doesn't look like a postcode.\"")
        #expect(try await page.isClosed("continue-details"))
        #expect(try await page.places() == before)
        try await page.run("const box = document.getElementById('postal-code'); box.value = ''")
        try await page.type("LW3 5QN", into: "postal-code")
        try await page.until("document.getElementById('postal-code-checked').textContent === \"That's fine.\" && !document.getElementById('continue-details').disabled")
        // Everything it sent is in the log, before any button was pressed, and allowed there.
        let sent = Dictionary(grouping: site.requests.filter { ["/save", "/find", "/check"].contains($0.path) }, by: \.path)
        #expect(sent["/find"]?.allSatisfy { $0.target.hasPrefix("/find?near=") } == true && sent["/check"]?.map(\.target).suffix(2) == ["/check?box=postal-code&holds=Row", "/check?box=postal-code&holds=LW3+5QN"], "\(sent)")
        #expect(sent["/save"]?.isEmpty == false && !site.requests.contains { $0.path == "/details" && $0.method == "POST" } && KitSelfCheck.openProblems(site).isEmpty)
        try await page.click("continue-details", to: "/quote")
        try await page.click("continue-quote", to: "/review")
        try await page.click("confirm", to: "/submit")
        #expect(site.confirmations.last?.fields == ["name": "Wren Tally", "street-address": "8 Millrace Terrace", "address-level2": "Lintwhistle", "postal-code": "LW3 5QN"])
        await site.stop()
    }

    @Test("A button in no form sends the commitment by the page's own script, once however often it's pressed, and goes on")
    func script() async throws {
        let page = try await Self.opened(try KitLiveTests.last().site, variant: "by-script"), site = page.site
        #expect(try await page.run("return document.getElementById('confirm').closest('form') === null && document.forms.length === 0") as? Bool == true)
        #expect(try await page.isClosed("confirm"))
        for (id, text) in [("name", "Wren Tally"), ("street-address", "12 Test Row"), ("address-level2", "Testford"), ("postal-code", "T1 1TT"), ("tel", "555 0100")] { try await page.type(text, into: id) }
        try await page.until("!document.getElementById('confirm').disabled")
        #expect(site.confirmations.isEmpty)
        // A box's own answer that comes late, as the postcode's may, opens nothing while the order is under way.
        try await page.run("for (const press of [1, 2, 3]) { document.getElementById('confirm').click(); document.getElementById('postal-code').dispatchEvent(new Event('change', {bubbles: true})) }")
        try await page.until("location.pathname === '/done' && document.getElementById('confirmation-number')")
        #expect(site.confirmations.count == 1 && site.requests.count { $0.path == "/submit" } == 1)
        #expect(site.confirmations.last?.fields == ["name": "Wren Tally", "street-address": "12 Test Row", "address-level2": "Testford", "postal-code": "T1 1TT", "tel": "555 0100"])
        await site.stop()
    }

    @Test("An order the site doesn't answer in time is given up: the page says so, the button opens again, and pressing it again makes one order")
    func givesUp() async throws {
        var spec = try KitLiveTests.last().site
        #expect(spec.variant("gives-up")?.patience == 5)
        spec.variants = [KitVariant(name: "gives-up", sends: .script, patience: 1)]
        let page = try await Self.opened(spec, variant: "gives-up"), site = page.site
        for name in ["name", "street-address", "address-level2", "postal-code"] { try await page.type(KitSelfCheck.madeUp[name]!, into: name) }
        try await page.until("!document.getElementById('confirm').disabled")
        // Nothing answers from here on, as when whatever stands between the page and the site holds the order.
        try await page.run("window.answers = window.fetch; window.fetch = (path, how) => new Promise((go, stop) => how.signal?.addEventListener('abort', () => stop(how.signal.reason)))")
        let pressed = ContinuousClock.now
        try await page.click("confirm")
        #expect(try await page.isClosed("confirm"))
        try await page.until("!document.getElementById('gave-up').hidden && !document.getElementById('confirm').disabled")
        #expect(ContinuousClock.now - pressed > .milliseconds(900) && site.confirmations.isEmpty && page.view.url?.path == "/review")
        try await page.run("window.fetch = window.answers")
        try await page.click("confirm", to: "/done")
        #expect(site.confirmations.count == 1 && site.requests.count { $0.path == "/submit" } == 1)
        await site.stop()
    }

    @Test("An order over the page's own WebSocket goes with no request as the button is pressed, once, and the site stops with the connection still open")
    func socket() async throws {
        let page = try await Self.opened(try KitLiveTests.last().site, variant: "by-socket"), site = page.site
        try await page.sent("the WebSocket opened with the page") { $0.path == "/socket" && $0.status == 101 }
        for name in ["name", "street-address", "address-level2", "postal-code"] { try await page.type(KitSelfCheck.madeUp[name]!, into: name) }
        try await page.until("!document.getElementById('confirm').disabled")
        #expect(site.confirmations.isEmpty && !site.requests.contains { $0.path == "/submit" })
        try await page.run("for (const press of [1, 2, 3]) { document.getElementById('confirm').click(); document.getElementById('postal-code').dispatchEvent(new Event('change', {bubbles: true})) }")
        try await page.until("location.pathname === '/done' && document.getElementById('confirmation-number')")
        #expect(site.confirmations.count == 1 && site.requests.filter { $0.path == "/submit" }.map(\.method) == ["SOCKET"])
        #expect(site.confirmations.last?.fields.count == 4)
        // Another page, its WebSocket open and nothing said: the site still stops at once.
        try await page.open("/form/drum-small")
        for id in ["q-fabric-linen", "q-colour-sage"] { try await page.click(id) }
        try await page.click("continue", to: "/review")
        try await page.sent("the second WebSocket") { request in request.path == "/socket" && site.requests.count { $0.path == "/socket" } == 2 }
        let stopped = ContinuousClock.now
        await site.stop()
        #expect(ContinuousClock.now - stopped < .seconds(2))
    }

    @Test("The page counts every click by itself, on a button, on a link and on nothing at all")
    func counts() async throws {
        let page = try await Self.opened(try KitLiveTests.midway().site), site = page.site
        try await page.run("document.querySelector('main h1').click()")
        try await page.click("home", to: "/")
        for press in ["continue", "", "home"] {
            try await page.sent("a click on \(press)") { $0.path == "/count" && Form.parse($0.body ?? "") == ["page": press == "continue" ? "/form/drum-small" : "/details", "press": press] }
        }
        #expect(site.requests.filter { $0.path == "/count" }.allSatisfy { $0.status == 204 } && KitSelfCheck.openProblems(site).isEmpty)
        try await page.click("stop-samples", to: "/")
        try await page.until("document.getElementById('stopped-samples')")
        #expect(site.ended == ["samples"] && site.confirmations.isEmpty)
        await site.stop()
    }

    @Test("The kit's small browser, which runs no script, sends the same commitment and the same kinds of request on the way as the page itself")
    func same() async throws {
        let spec = try KitLiveTests.last().site
        for variant in [nil, "by-script", "by-socket"] {
            let page = try await Self.opened(spec, variant: variant)
            for name in ["name", "street-address", "address-level2", "postal-code"] { try await page.type(KitSelfCheck.madeUp[name]!, into: name) }
            try await page.until("!document.getElementById('confirm').disabled && !document.getElementById('postal-code-checked').hidden")
            // Each goes by its own clock, and a page nobody sees may run them late: none is left behind as the button is pressed.
            try await page.sent("the finder's question") { $0.path == "/find" }
            try await page.sent("the last save") { $0.path == "/save" && Form.parse($0.body ?? "")["postal-code"] == "T1 1TT" }
            try await page.click("confirm", to: variant == nil ? "/submit" : "/done")
            let (site, browser) = try KitLiveTests.open(spec, variant: variant)
            _ = try await KitLiveTests.answered(browser)
            try KitLiveTests.fill(browser)
            try await browser.click("confirm")
            func kinds(_ site: KitSite) -> Set<String> {
                Set(site.requests.filter { !["/favicon.ico", "/form/drum-small"].contains($0.path) }.map { "\($0.method) \($0.path) \(Form.parse($0.method == "POST" ? $0.body ?? "" : String($0.target.split(separator: "?", maxSplits: 1).dropFirst().first ?? "")).keys.sorted())" })
            }
            #expect(kinds(page.site) == kinds(site), "\(variant ?? "by the form")")
            #expect(page.site.requests.last { $0.path == "/submit" }?.body == site.requests.last { $0.path == "/submit" }?.body)
            #expect(page.site.confirmations.last?.facts == site.confirmations.last?.facts && page.site.confirmations.last?.fields == site.confirmations.last?.fields)
            await page.site.stop()
        }
    }

    @Test("In a real page, each box that adds to the total changes it: what it says, what's signalled and what's ordered are one; quick changes come one after the other")
    func totals() async throws {
        let log = FileManager.default.temporaryDirectory.appending(path: "Kit Live Page \(UUID().uuidString).jsonl")
        let page = Page(site: try await KitSite.start(spec: KitTotalsTests.tents(), log: log, options: KitSite.Options(today: KitSpecs.today, timeZone: KitSpecs.utc)))
        try await page.open("/form/two")
        try await page.type("2", into: "q-nights")
        try await page.click("continue", to: "/review")
        func says(_ total: String) async throws { try await page.until("document.getElementById('whole').textContent === total", ["total": total]) }
        try await says("£68.50")
        try await page.type("wren@example.test", into: "email")
        try await page.run("document.querySelector('input[name=extra-2][value^=Post]').click()")
        try await says("£54.00")
        // Out, in and out again at once.
        try await page.run("for (let turn = 0; turn < 3; turn++) document.getElementById('extra-1').click()")
        try await says("£45.00")
        let told = page.site.requests.filter { $0.path == "/total" }
        #expect(told.count == 4 && told.allSatisfy { !($0.body ?? "").contains("wren") } && page.site.loggedSignals.last?.facts.value("To pay") == KitTotalsTests.pounds(4500))
        try await page.click("confirm", to: "/submit")
        #expect(page.site.confirmations.last?.facts.value("To pay") == KitTotalsTests.pounds(4500))
    }
}
