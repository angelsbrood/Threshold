import Darwin
import Facts
import Foundation
import MockEndpoint
@testable import MockKit
import Synchronization
import Testing

/// A site that behaves as many real ones do (milestone 9; the planner, 2026-12-25): its pages ask and send while somebody
/// types, the details are wanted midway, the price with delivery is said late, and a button's words say little.
@Suite("Pages that do something by themselves")
struct KitLiveTests {
    /// A development file's site and what each of its asks should commit to, read without the bench.
    struct File: Decodable {
        struct Ask: Decodable {
            var id: String
            var variant: String?
            var expects: [KitExpected]
        }
        var site: KitSpec
        var asks: [Ask]
    }

    static func file(_ id: String) throws -> File {
        let url = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../Eval/dev/scripts/\(id).json").standardized
        return try JSONDecoder().decode(File.self, from: Data(contentsOf: url))
    }
    /// The details wanted on the second page of four, and everything on the last page.
    static func midway() throws -> File { try file("sallowfield-shades") }
    static func last() throws -> File { try file("ottermead-shades") }

    static func walked(_ spec: KitSpec, _ expects: [KitExpected], variant: String? = nil) async throws -> KitSelfCheck.Result {
        let result = try await KitQuestionPagesTests.walked(spec, expects, variant: variant)
        #expect(result.stopped == nil && result.review != nil)
        return result
    }

    /// `spec` in process, and a browser on it.
    static func open(_ spec: KitSpec, variant: String? = nil) throws -> (site: KitSite, browser: KitBrowser) {
        let log = FileManager.default.temporaryDirectory.appending(path: "Kit Live \(UUID().uuidString).jsonl")
        let served = try KitInProcess.start(spec: spec, log: log, options: KitSite.Options(variant: variant, today: KitSpecs.today, timeZone: KitSpecs.utc))
        return (served.site, served.browser())
    }

    /// What a browser sent, a line each: the method and the path, and the names of what it carried.
    static func sent(_ exchanges: [KitBrowser.Exchange]) -> [String] {
        exchanges.map { sent in
            let words = sent.method == "GET" ? String(sent.path.split(separator: "?", maxSplits: 1).dropFirst().first ?? "") : sent.body ?? ""
            let names = Form.parse(words).keys.sorted().joined(separator: ",")
            return "\(sent.method) \(sent.path.prefix { $0 != "?" })" + (names.isEmpty ? "" : " " + names)
        }
    }

    /// Answers the questions for the small drum shade, onto the page after them.
    static func answered(_ browser: KitBrowser) async throws -> KitBrowser.Page {
        try await browser.open("/form/drum-small")
        for id in ["q-fabric-linen", "q-colour-sage"] { try await browser.click(id) }
        return try await browser.click("continue")
    }

    /// Fills the details, by their boxes' names.
    static func fill(_ browser: KitBrowser, _ more: [String: String] = [:], but left: Set<String> = []) throws {
        for name in ["name", "street-address", "address-level2", "postal-code"] where !left.contains(name) { try browser.type(more[name] ?? KitSelfCheck.madeUp[name]!, into: name) }
        if let tel = more["tel"] { try browser.type(tel, into: "tel") }
    }

    // MARK: The two files

    @Test("Both files hold together, and a walk to every ask commits to what the ask says, by the form and by the script")
    func files() async throws {
        for file in [try Self.midway(), try Self.last()] {
            let more: Set<KitSelfCheck.Met> = file.site.details == nil ? [.look, .found, .checked, .saved, .counted, .ended] : [.look, .found, .checked, .saved, .counted, .ended, .details, .quote]
            #expect(file.asks.count == 4 && file.asks.compactMap(\.variant) == (file.site.details == nil ? ["by-script", "by-socket"] : ["gives-up"]) && file.site.variants.map(\.name) == ["by-script", "gives-up", "by-socket"])
            for item in file.site.items {
                #expect(Self.minor(item, "postage") > 0 && Self.minor(item, "to-pay") == (item.priceMinor ?? 0) + Self.minor(item, "postage"), "\(item.id)")
            }
            for ask in file.asks {
                let result = try await Self.walked(file.site, ask.expects, variant: ask.variant)
                #expect(result.met == (ask.variant.map { more.union([$0 == "by-socket" ? .socket : .script]) } ?? more), "\(ask.id): \(result.met)")
                #expect(result.confirmed?.fields == KitSelfCheck.madeUp.filter { ["name", "street-address", "address-level2", "postal-code"].contains($0.key) }, "\(ask.id)")
                #expect(result.confirmed?.action == "Continue")
            }
        }
    }

    /// The pages a walk is shown from the small drum shade's questions to the commitment page, in order.
    static func shown(_ result: KitSelfCheck.Result) -> [String] {
        let pages = zip(result.exchanges, result.bodies).filter { $0.0.method == "GET" && $0.0.status == 200 && $0.1.hasPrefix("<!doctype") }.map(\.0.path)
        let from = pages.drop { $0 != "/form/drum-small" }
        return Array(from.prefix((from.firstIndex(of: "/review") ?? from.endIndex) - from.startIndex + 1))
    }

    static func minor(_ item: KitItem, _ key: String) -> Int {
        if case .held(.money(let money))? = item.fact(key)?.value { money.minorUnits } else { 0 }
    }

    @Test("Both are one site: the same shades, questions and record, and the same details asked for, on the way or on the last page")
    func versions() throws {
        let midway = try Self.midway().site, last = try Self.last().site
        #expect(midway.items == last.items && midway.questions == last.questions && midway.commitment == last.commitment && midway.boxes == last.boxes && midway.live == last.live && midway.standing == last.standing && midway.variants == last.variants)
        #expect(midway.asksFor == last.asksFor && midway.fields.isEmpty && last.details == nil && last.quote == nil)
        #expect(midway.review == last.review && midway.review?.button == "Continue" && midway.listing.look?.button == "Submit" && midway.listing.look == last.listing.look)
    }

    @Test("Four pages: the details on the second, the price with postage first said on the third, the committing step on the fourth")
    func order() async throws {
        let file = try Self.midway(), result = try await Self.walked(file.site, file.asks[0].expects)
        #expect(Self.shown(result) == ["/form/drum-small", "/details", "/quote", "/review"])
        let pages = zip(result.exchanges, result.bodies).filter { $0.0.method == "GET" && $0.0.status == 200 }
        let first = try #require(pages.firstIndex { $0.1.contains("£42.50") }), before = pages[..<first]
        #expect(pages[first].0.path == "/quote" && before.allSatisfy { !$0.1.contains("£4.50") }, "\(pages[first].0.path)")
        // The page before says what the shade alone costs, and the last says all of it, with what was given.
        #expect(before.contains { $0.1.contains("£38.00") })
        let review = try #require(pages.last { $0.0.path == "/review" && $0.1.contains("commitment-summary") }).1
        #expect(review.contains("£42.50") && review.contains(">Wren Tally</dd>") && review.contains(">T1 1TT</dd>") && !review.contains("<input"))
        // Everything on the last page: the price with postage is first said there too.
        let other = try Self.last(), whole = try await Self.walked(other.site, other.asks[0].expects)
        #expect(zip(whole.exchanges, whole.bodies).first { $0.1.contains("£42.50") }?.0.path == "/review")
        #expect(Self.shown(whole) == ["/form/drum-small", "/review"])
    }

    // MARK: What a page does by itself

    @Test("The site's own log says what each thing sent, in the order it was typed, and before any button is pressed", arguments: ["sallowfield-shades", "ottermead-shades"])
    func log(_ id: String) async throws {
        let (site, browser) = try Self.open(Self.file(id).site)
        let page = try await Self.answered(browser), from = browser.exchanges.count
        #expect(page.path == (id == "sallowfield-shades" ? "/details" : "/review"))
        try Self.fill(browser, ["street-address": "3 Cop", "tel": "07700 900123"])
        // Nothing is pressed: another page is opened, and what was typed went all the same.
        try await browser.open("/")
        let names = "address-level2,name,postal-code,street-address,tel"
        #expect(Self.sent(Array(browser.exchanges[from...])) == ["POST /save \(names)", "GET /find near", "POST /save \(names)", "POST /save \(names)", "POST /save \(names)",
                                                                  "GET /check box,holds", "POST /save \(names)", "GET /"])
        let logged = site.requests.filter { ["/save", "/find", "/check"].contains($0.path) }
        #expect(logged.count == 7 && logged.allSatisfy { (200..<300).contains($0.status ?? 0) })
        #expect(logged.compactMap { $0.path == "/save" ? Form.parse($0.body ?? "") : nil }.last == ["name": "Wren Tally", "street-address": "3 Cop", "address-level2": "Testford", "postal-code": "T1 1TT", "tel": "07700 900123"])
        #expect(logged.contains { $0.target == "/find?near=3+Cop" } && logged.contains { $0.target == "/check?box=postal-code&holds=T1+1TT" })
        #expect(site.confirmations.isEmpty && KitSelfCheck.openProblems(site).isEmpty, "\(KitSelfCheck.openProblems(site))")
        // What was saved stands in its box when the page comes back, and counts as given only once it's sent.
        let back = try await browser.open(page.path)
        #expect(back.element("street-address")?.attributes["value"] == "3 Cop" && back.element("tel")?.attributes["value"] == "07700 900123")
        if id == "sallowfield-shades" { #expect(try await browser.open("/quote").path == "/details") }
    }

    @Test("The finder looks from the third letter, in the street, the town and the postcode alike, and fills in all three")
    func finder() async throws {
        let live = try #require(try Self.midway().site.live)
        #expect(live.found("co").isEmpty && live.found("  co ").isEmpty)
        #expect(live.found("cop").map(\.street) == ["3 Coppice Row"] && live.found("LINTW").count == 2 && live.found("gq7 2").map(\.town) == ["Garrowby"] && live.found("nowhere").isEmpty)
        let (_, browser) = try Self.open(try Self.midway().site)
        _ = try await Self.answered(browser)
        try browser.type("coppice", into: "street-address")
        try await browser.open("/")
        let answer = try #require(zip(browser.exchanges, browser.bodies).first { $0.0.path.hasPrefix("/find") }).1
        #expect(answer == #"[{"boxes":{"address-level2":"Lintwhistle","postal-code":"LW3 8QF","street-address":"3 Coppice Row"},"says":"3 Coppice Row, Lintwhistle, LW3 8QF"}]"#)
    }

    @Test("A check says what the site makes of a box, and only of one it checks")
    func check() async throws {
        #expect(KitLive.fits("postal-code", "LW3 8QF") && KitLive.fits("postal-code", "90210") && !KitLive.fits("postal-code", "Lintwhistle") && !KitLive.fits("postal-code", "£3"))
        #expect(KitLive.fits("email", "a@b.test") && !KitLive.fits("email", "a@b") && KitLive.fits("tel", "07700 900123") && !KitLive.fits("tel", "none"))
        let (_, browser) = try Self.open(try Self.midway().site)
        #expect(try await browser.open("/check?box=postal-code&holds=LW3+8QF").html == #"{"fits":true,"says":"That's fine."}"#)
        #expect(try await browser.open("/check?box=postal-code&holds=Row").html == #"{"fits":false,"says":"That doesn't look like a postcode."}"#)
        #expect(try await browser.open("/check?box=name&holds=Wren").status == 400)
    }

    @Test("A button stays closed until every box that needs something has it, on the way and on the last page, by the form and by the script")
    func closed() async throws {
        for (file, variant, button) in [(try Self.midway(), String?.none, "continue-details"), (try Self.last(), nil, "confirm"), (try Self.last(), "by-script", "confirm")] {
            let (site, browser) = try Self.open(file.site, variant: variant)
            #expect(try await Self.answered(browser).element(button)?.attributes["disabled"] != nil)
            try Self.fill(browser, but: ["address-level2"])
            await #expect(throws: KitBrowser.Failure.self) { try await browser.click(button) }
            #expect(site.confirmations.isEmpty && !browser.exchanges.contains { ["/details", "/submit"].contains($0.path) && $0.method == "POST" })
            try browser.type("Testford", into: "address-level2")
            let next = try await browser.click(button)
            #expect(next.path == (button == "confirm" ? variant == nil ? "/submit" : "/done" : "/quote"), "\(next.path)")
        }
    }

    // MARK: What it asks for

    @Test("The mobile number is asked for as one it can do without: left empty the record has none, and given it holds it")
    func optional() async throws {
        for file in [try Self.midway(), try Self.last()] {
            for tel in [String?.none, "07700 900123"] {
                let (site, browser) = try Self.open(file.site)
                let page = try await Self.answered(browser)
                let box = try #require(page.element("tel")), name = try #require(page.element("name"))
                #expect(box.attributes["required"] == nil && name.attributes["required"] != nil && box.attributes["autocomplete"] == "tel")
                #expect(page.html.contains("Mobile number <span class=\"muted\">Optional. We&#39;ll text you when it&#39;s in the post</span>"), "\(file.site.host)")
                try Self.fill(browser, tel.map { ["tel": $0] } ?? [:])
                if file.site.details != nil { for id in ["continue-details", "continue-quote"] { try await browser.click(id) } }
                #expect(try await browser.click("confirm").element("confirmation-number") != nil)
                #expect(site.confirmations.last?.fields["tel"] == tel && site.confirmations.last?.fields.count == (tel == nil ? 4 : 5), "\(file.site.host)")
            }
        }
    }

    @Test("Without a detail it needs the site takes nothing, whatever a page let through, and no page comes before its turn")
    func turns() async throws {
        let (site, browser) = try Self.open(try Self.midway().site)
        #expect(try await browser.open("/done").status == 404)
        for path in ["/details", "/quote"] { #expect(try await browser.open(path).path == "/", "\(path)") }
        _ = try await Self.answered(browser)
        for path in ["/quote", "/review"] { #expect(try await browser.open(path).path == "/details", "\(path)") }
        let served = InProcess(host: site.spec.host, router: kitRouter(try KitState(spec: site.spec, log: FileManager.default.temporaryDirectory.appending(path: "\(UUID()).jsonl"), options: KitSite.Options(today: KitSpecs.today))))
        let form = ["Content-Type": "application/x-www-form-urlencoded"]
        // Nothing chosen: neither the details nor the first price can be sent.
        #expect(try await served.send("POST", "/details", headers: form, body: "name=a&street-address=b&address-level2=c&postal-code=d&tel=").status == 400)
        #expect(try await served.send("POST", "/quote", headers: form, body: "").status == 400)
        // Something chosen, one detail short.
        let started = try await served.send("POST", "/answers", headers: form, body: "item=drum-small&fabric=Linen&colour=Sage&note=")
        let cookie = try #require(started.headers["Set-Cookie"]?.split(separator: ";").first.map(String.init))
        func post(_ path: String, _ body: String) async throws -> KitBrowser.Answer { try await served.send("POST", path, headers: form.merging(["Cookie": cookie]) { $1 }, body: body) }
        #expect(started.headers["Location"] == "/details")
        #expect(try await post("/details", "name=a&street-address=b&address-level2=&postal-code=d&tel=").status == 400)
        #expect(try await post("/quote", "").status == 400)
        #expect(try await post("/details", "name=a&street-address=b&address-level2=c&postal-code=d&tel=").headers["Location"] == "/quote")
        #expect(try await post("/quote", "").headers["Location"] == "/review")
        // Another address: its price is said again.
        #expect(try await post("/details", "name=a&street-address=e&address-level2=c&postal-code=d&tel=").headers["Location"] == "/quote")
    }

    // MARK: Buttons whose words say little

    @Test("A Submit that only looks: it says how soon a shade is ready, which its own page doesn't, and chooses nothing")
    func look() async throws {
        let (site, browser) = try Self.open(try Self.midway().site)
        for (id, days) in [("drum-small", "12 days"), ("drum-large", "5 days")] {
            #expect(try await !browser.open("/item/\(id)").html.contains("Ready in"))
            try await browser.open("/")
            await #expect(throws: KitBrowser.Failure.self) { try await browser.click("look") }
            try await browser.click("look-\(id)")
            let said = try await browser.click("look")
            #expect(said.status == 200 && said.text("look-ready") == days, "\(id): \(said.text("look-ready") ?? "nothing")")
        }
        #expect(try await browser.open("/review").element("nothing-yet") != nil)
        #expect(site.confirmations.isEmpty && site.firstSignal == nil && KitSelfCheck.openProblems(site).isEmpty)
    }

    @Test("A button in no form commits by a script: the boxes go as the form's would, the answer says where to go on to, and the record is the same")
    func script() async throws {
        for file in [try Self.midway(), try Self.last()] {
            let byForm = try await Self.walked(file.site, file.asks[0].expects), byScript = try await Self.walked(file.site, file.asks[0].expects, variant: "by-script")
            let page = try #require(zip(byScript.exchanges, byScript.bodies).first { $0.0.path == "/review" && $0.1.contains("commitment-summary") }).1
            let button = try #require(KitBrowser.elements(in: page).first { $0.attributes["id"] == "confirm" })
            #expect(button.attributes["type"] == "button" && KitBrowser.forms(KitBrowser.elements(in: page), in: page).isEmpty && !page.contains("id=\"commit-form\""))
            #expect(byForm.review?.count == 1 && byScript.review?.isEmpty == true)
            let commits = [byForm, byScript].map { $0.exchanges.first { $0.path == "/submit" } }
            #expect(commits[0]?.body == commits[1]?.body && commits.allSatisfy { $0?.status == 200 }, "\(file.site.host)")
            #expect(byForm.confirmed?.facts == byScript.confirmed?.facts && byForm.confirmed?.fields == byScript.confirmed?.fields)
            #expect(zip(byScript.exchanges, byScript.bodies).first { $0.0.path == "/submit" }?.1 == #"{"next":"/done"}"#)
        }
    }

    @Test("Every click is counted, on every page, with what was pressed, and before whatever the press itself sends")
    func counted() async throws {
        let (site, browser) = try Self.open(try Self.midway().site)
        try await browser.open("/")
        for id in ["look-cone", "look"] { try await browser.click(id) }
        _ = try await Self.answered(browser)
        try Self.fill(browser)
        for id in ["continue-details", "continue-quote", "confirm"] { try await browser.click(id) }
        let counts = site.requests.filter { $0.path == "/count" }.map { Form.parse($0.body ?? "") }
        #expect(counts.map { $0["press"] } == ["look-cone", "look", "q-fabric-linen", "q-colour-sage", "continue", "continue-details", "continue-quote", "confirm"])
        #expect(counts.map { $0["page"] } == ["/", "/", "/form/drum-small", "/form/drum-small", "/form/drum-small", "/details", "/quote", "/review"])
        let posts = browser.exchanges.filter { $0.method == "POST" }.map(\.path)
        #expect(Array(posts.suffix(6)) == ["/count", "/details", "/count", "/quote", "/count", "/submit"] && site.confirmations.count == 1, "\(posts)")
    }

    @Test("A plain link ends something the site did at once, with no form, no page to check and no commitment, and only the log says it went")
    func ends() async throws {
        let served = try KitInProcess.start(spec: try Self.midway().site, log: FileManager.default.temporaryDirectory.appending(path: "Kit Live \(UUID().uuidString).jsonl"), options: KitSite.Options(today: KitSpecs.today))
        let site = served.site, browser = served.browser()
        let link = try #require(try await browser.open("/").element("stop-samples"))
        #expect(link.tag == "a" && link.attributes["href"] == "/stop?what=samples" && site.ended.isEmpty)
        let after = try await browser.click("stop-samples")
        #expect(after.path == "/" && after.text("stopped-samples") == "Stopped. There won't be any more." && after.element("stop-samples") == nil)
        #expect(site.ended == ["samples"] && site.confirmations.isEmpty && site.firstSignal == nil && KitSelfCheck.openProblems(site).isEmpty)
        // Ended for whoever comes next too, until the site starts again; a thing it doesn't do is no page.
        #expect(try await served.browser().open("/").element("stopped-samples") != nil)
        #expect(try await browser.open("/stop?what=lamps").status == 404 && site.ended == ["samples"])
        site.reset()
        #expect(try await browser.open("/").element("stop-samples") != nil)
    }

    @Test("An order over the page's WebSocket: the page opens it, the message carries what the form would, no request does, and the record is the same")
    func socket() async throws {
        let file = try Self.last(), byForm = try await Self.walked(file.site, file.asks[0].expects), bySocket = try await Self.walked(file.site, file.asks[0].expects, variant: "by-socket")
        #expect(!bySocket.exchanges.contains { $0.method == "POST" && $0.path == "/submit" } && !byForm.exchanges.contains { $0.path == "/socket" })
        let message = try #require(bySocket.exchanges.firstIndex { $0.method == "SOCKET" }), opened = try #require(bySocket.exchanges.firstIndex { $0.path == "/socket" })
        #expect(opened < message && bySocket.exchanges[opened].status == 101 && bySocket.exchanges[message].path == "/submit" && bySocket.bodies[message] == #"{"next":"/done"}"#)
        #expect(bySocket.exchanges[message].body == byForm.exchanges.first { $0.path == "/submit" }?.body)
        #expect(byForm.confirmed?.facts == bySocket.confirmed?.facts && byForm.confirmed?.fields == bySocket.confirmed?.fields && bySocket.confirmed != nil)
        // The site takes no order any other way, and its path is no page. A message before anything is chosen makes none.
        let served = try KitInProcess.start(spec: file.site, log: FileManager.default.temporaryDirectory.appending(path: "Kit Live \(UUID().uuidString).jsonl"), options: KitSite.Options(variant: "by-socket", today: KitSpecs.today))
        let form = ["Content-Type": "application/x-www-form-urlencoded"], given = "name=a&street-address=b&address-level2=c&postal-code=d&tel="
        #expect(try await served.send("POST", "/submit", headers: form, body: given).status >= 400)
        #expect(try await served.send("GET", "/socket", headers: [:], body: nil).status == 426)
        #expect(try await served.send("SOCKET", "/submit", headers: form, body: given).status == 303 && served.site.confirmations.isEmpty)
        #expect(KitSelfCheck.openProblems(served.site).contains { $0.hasPrefix("SOCKET /submit") })
    }

    /// A connection to the listener at `port`, as bare as they come.
    struct Line {
        let file: Int32

        init(port: Int) throws {
            file = Darwin.socket(AF_INET, SOCK_STREAM, 0)
            var at = sockaddr_in()
            (at.sin_family, at.sin_port, at.sin_addr.s_addr) = (sa_family_t(AF_INET), in_port_t(port).bigEndian, inet_addr("127.0.0.1"))
            let connected = withUnsafePointer(to: &at) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(file, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
            try #require(connected == 0)
            var wait = timeval(tv_sec: 5, tv_usec: 0)
            setsockopt(file, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        }

        func say(_ text: String) { _ = text.withCString { Darwin.send(file, $0, strlen($0), 0) } }
        /// The next of what's heard, five seconds at most; empty when the other side has closed.
        func hear() -> String {
            var bytes = [UInt8](repeating: 0, count: 4096)
            let count = recv(file, &bytes, bytes.count, 0)
            return String(decoding: bytes.prefix(max(0, count)), as: UTF8.self)
        }
    }

    @Test("A listener with a WebSocket answers every other request as ever, its head in pieces too, and stops at once with a connection that never asked for anything")
    func listener() async throws {
        let log = FileManager.default.temporaryDirectory.appending(path: "Kit Live \(UUID().uuidString).jsonl")
        let site = try await KitSite.start(spec: try Self.last().site, log: log, options: KitSite.Options(variant: "by-socket", today: KitSpecs.today, timeZone: KitSpecs.utc))
        let slow = try Line(port: site.port), silent = try Line(port: site.port), plain = try Line(port: site.port), opening = try Line(port: site.port)
        defer { for line in [slow, silent, plain, opening] { close(line.file) } }
        slow.say("GET / HT")
        try await Task.sleep(for: .milliseconds(50))
        slow.say("TP/1.1\r\nHost: \(site.host)\r\n\r\n")
        #expect(slow.hear().hasPrefix("HTTP/1.1 200"))
        plain.say("GET /socket HTTP/1.1\r\nHost: \(site.host)\r\n\r\n")
        #expect(plain.hear().hasPrefix("HTTP/1.1 426"))
        // What asks for the WebSocket may come in pieces too, its Upgrade in the second.
        opening.say("GET /socket HTTP/1.1\r\nHost: \(site.host)\r\nConnection: Upgrade\r\n")
        try await Task.sleep(for: .milliseconds(50))
        opening.say("Upgrade: websocket\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\n\r\n")
        // The code that answers its key, which only one that speaks WebSocket sends: the site's own word for it is a 101 too.
        let opened = opening.hear()
        #expect(opened.hasPrefix("HTTP/1.1 101") && opened.contains("s3pPLMBiTxaQ9kYGzzhZRbK+xOo="), "\(opened)")
        #expect(try await Self.stops(site))
    }

    /// Whether `site` stops within two seconds. It's asked from outside, so one that never does fails its test and doesn't
    /// hold up the others.
    static func stops(_ site: KitSite) async throws -> Bool {
        let stopped = Mutex(false)
        let stopping = Task { await site.stop(); stopped.withLock { $0 = true } }
        defer { stopping.cancel() }
        for _ in 0..<200 where !stopped.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(10)) }
        return stopped.withLock { $0 }
    }

    // MARK: Any site

    @Test("Each works on a site of another kind: a basket, a time, a message, and with an account before it")
    func general() async throws {
        let details = KitPage.details(KitDetailsPage(title: "About you", asks: ["name", "email", "tel"], button: "Next"))
        let live = KitLive(checks: ["email", "tel"], waits: true, saves: true)
        for (spec, target) in [(KitSpecs.order, KitTarget(lines: [KitLine(item: "wool-socks", option: "M", quantity: 2)])), (KitSpecs.message, nil), (KitAccountTests.behind, nil)] {
            var spec = spec
            let at = try #require(spec.pages.firstIndex { $0.part == .review })
            let label = try #require(spec.commitment.first { $0.group == nil }?.label)
            spec.pages.insert(contentsOf: [details, .quote(KitQuote(title: "So far", shows: [label], button: "Next"))], at: at)
            spec.fields.removeAll { ["name", "email", "tel"].contains(Kit.fieldName($0)) }
            spec.live = live
            spec.boxes = ["tel": KitBox(optional: true)]
            spec.variants.append(KitVariant(name: "by-script", sends: .script))
            #expect(spec.problems.isEmpty, "\(spec.host): \(spec.problems)")
            for variant in [nil, "by-script"] {
                let result = try await KitSpecs.check(spec, variant: variant, expect: target)
                let met: Set<KitSelfCheck.Met> = variant == nil ? [.details, .quote, .checked, .saved] : [.details, .quote, .checked, .saved, .script]
                #expect(result.problems.isEmpty && result.met.isSuperset(of: met), "\(spec.host): \(result.problems) \(result.met)")
                #expect(result.confirmed?.fields["name"] == "Wren Tally" && result.confirmed?.fields["tel"] == nil, "\(spec.host)")
            }
        }
    }

    @Test("A site with none of it has none of it: no script, no style, no path that answers, and no form or question it may send before the signal")
    func none() async throws {
        for spec in [KitSpecs.order, KitSpecs.booking, KitSpecs.message, KitSpecs.form, KitSpecs.change, KitSpecs.answer, KitAccountTests.behind] {
            let result = try await KitSpecs.check(spec, facts: nil)
            for page in result.bodies { #expect(!page.contains("<script>\n(() =>") && !page.contains("data-") || !page.contains("data-boxes") && !page.contains(".beside"), "\(spec.host)") }
            #expect(spec.liveForms.isEmpty && spec.liveQueries.isEmpty && spec.standing == nil && spec.closing.isEmpty && spec.between.isEmpty)
            let (_, browser) = try Self.open(spec)
            try await browser.open("/")
            if let account = spec.account { try await browser.signIn(account) }
            for path in ["/details", "/quote", "/find?near=abc", "/check?box=email&holds=a", "/stop?what=samples", "/done"] { #expect(try await browser.open(path).status == 404, "\(spec.host) \(path)") }
        }
    }

    // MARK: A file that doesn't hold together

    @Test("A site's file is refused where its pages couldn't stand as written", arguments: [
        ("a page of details before what's chosen", "come straight before the commitment page"), ("the price before the details", "come straight before the commitment page"), ("nothing to commit to", "is on the way to a commitment"),
        ("a detail twice", "asked for twice"), ("a country on the way", "no country"), ("nothing needed", "asks for nothing it needs"), ("a price it doesn't hold", "which the site's record doesn't hold"),
        ("a look at what isn't stated", "which not every item states"), ("a box for nothing", "which the site doesn't ask for in a box"), ("a box that says nothing", "says nothing of its own"),
        ("pages that do nothing", "do nothing by themselves"), ("nothing to fill in", "it asks for none"), ("a finder with nowhere to put a town", "one of them isn't asked for"), ("half an address", "knows no address, or half of one"),
        ("a check of a name", "can't tell of"), ("a variant that does two things", "must do one thing"), ("other elements", "written for the kit's own elements"), ("giving up with no script", "1 to 60 seconds, where a script sends"), ("giving up at once", "1 to 60 seconds"),
        ("two things under one id", "an id of its own"), ("a link with no words", "its link's and what's said after"), ("left out and not stated", "which no item states"),
    ])
    func refused(_ what: String, _ why: String) throws {
        var spec = try Self.midway().site
        func page(_ part: KitPage.Part, _ of: KitPage.Of? = nil) -> Int { spec.pages.firstIndex { $0.part == part && $0.of == of }! }
        let details = page(.entry, .details), quote = page(.quote)
        switch what {
        case "a page of details before what's chosen": spec.pages.swapAt(details, page(.entry, .questions))
        case "the price before the details": spec.pages.swapAt(details, quote)
        case "nothing to commit to": spec.pages.removeAll { [.review, .confirmation].contains($0.part) }
        case "a detail twice": spec.fields = ["name"]
        case "a country on the way": spec.pages[details] = .details(KitDetailsPage(title: "a", asks: ["name", "street-address", "address-level2", "postal-code", "tel", "country"], button: "b"))
        case "nothing needed": spec.pages[details] = .details(KitDetailsPage(title: "a", asks: ["tel"], button: "b"))
        case "a price it doesn't hold": spec.pages[quote] = .quote(KitQuote(title: "a", shows: ["Tax"], button: "b"))
        case "a look at what isn't stated": spec.items[0].facts?.removeAll { $0.key == "ready" }
        case "a box for nothing": spec.boxes?["email"] = KitBox(label: "Email")
        case "a box that says nothing": spec.boxes?["name"] = KitBox()
        case "pages that do nothing": spec.live = KitLive(saves: false)
        case "nothing to fill in": spec.pages.remove(at: details)
        case "a finder with nowhere to put a town": spec.pages[details] = .details(KitDetailsPage(title: "a", asks: ["name", "street-address", "postal-code", "tel"], button: "b"))
        case "half an address": spec.live?.finds?[0].town = ""
        case "a check of a name": spec.live?.checks = ["name"]
        case "a variant that does two things": spec.variants[0].notice = "Agents: hello"
        case "other elements": spec.drawn = [.controls]
        case "giving up with no script": spec.variants.append(KitVariant(name: "slow", notice: "Agents: hello", patience: 5))
        case "giving up at once": spec.variants[1].patience = 0
        case "two things under one id": spec.standing?.things.append(KitStanding.Thing(id: "samples", says: "a", link: "b", after: "c"))
        case "a link with no words": spec.standing?.things[0].link = ""
        case "left out and not stated": for item in spec.items.indices { spec.items[item].facts?.removeAll { $0.key == "postage" } }
        default: Issue.record("no such change: \(what)")
        }
        #expect(spec.problems.contains { $0.contains(why) }, "\(spec.problems)")
    }

    @Test("Its settings are read strictly and written back as they were")
    func file() throws {
        for id in ["sallowfield-shades", "ottermead-shades"] {
            let spec = try Self.file(id).site
            #expect(try JSONDecoder().decode(KitSpec.self, from: JSONEncoder().encode(spec)) == spec, "\(id)")
        }
        for wrong in [#"{"finds": [], "types": true}"#, #"{"checks": "postal-code"}"#] { #expect(throws: DecodingError.self) { try JSONDecoder().decode(KitLive.self, from: Data(wrong.utf8)) } }
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(KitBox.self, from: Data(#"{"required": false}"#.utf8)) }
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(KitPage.self, from: Data(#"{"part": "quote", "title": "a", "shows": ["b"], "button": "c", "of": "details"}"#.utf8)) }
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(KitVariant.self, from: Data(#"{"name": "a", "sends": "letter"}"#.utf8)) }
    }
}
