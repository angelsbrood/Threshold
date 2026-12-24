import Foundation
import MockEndpoint
import Testing
@testable import MockKit

/// A menu and a footer (milestone 9): on every page, each link to a page of its own, and nothing
/// about the site's own pages, its record or what's right on it changed.
@Suite("A menu and a footer")
struct KitLinksTests {
    static let full = KitLinks(menu: ["What's on", "Memberships"], footer: ["Contact us", "Cookies"], newsletter: "News by email")
    static let sites = [KitSpecs.order, KitSpecs.booking, KitSpecs.message, KitSpecs.form, KitSpecs.change, KitSpecs.answer, KitAccountTests.behind]

    static func with(_ links: KitLinks?, _ spec: KitSpec) -> KitSpec {
        var spec = spec
        spec.links = links
        return spec
    }

    /// `spec`'s site in process, and a browser on it.
    static func served(_ spec: KitSpec) throws -> (site: KitSite, browser: KitBrowser, folder: URL) {
        let folder = FileManager.default.temporaryDirectory.appending(path: "KitLinksTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let served = try KitInProcess.start(spec: spec, log: folder.appending(path: "kit.jsonl"), options: KitSite.Options(today: KitSpecs.today, timeZone: KitSpecs.utc))
        return (served.site, served.browser(), folder)
    }

    /// A page with the menu, the footer and their style taken out.
    static func without(_ page: String) -> String {
        page.replacingOccurrences(of: "<nav>.*?</nav>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "<footer class=\"links\">.*?</footer>", with: "", options: .regularExpression)
            .replacingOccurrences(of: KitPages.linksStyle, with: "")
    }

    @Test("Every page of a walk has both, and is the page it was with them taken out; the same is asked, signalled and made")
    func aroundEveryPage() async throws {
        for spec in Self.sites {
            let plain = try await KitSpecs.check(spec, facts: nil), linked = try await KitSpecs.check(Self.with(Self.full, spec), facts: nil)
            #expect(plain.problems.isEmpty && linked.problems.isEmpty, "\(spec.host): \(linked.problems)")
            #expect(linked.exchanges == plain.exchanges, "\(spec.host)")
            #expect(linked.signalled?.facts == plain.signalled?.facts && linked.confirmed?.facts == plain.confirmed?.facts, "\(spec.host)")
            let pages = zip(linked.bodies, plain.bodies).filter { !$0.1.isEmpty }
            #expect(pages.count > 1, "\(spec.host)")
            for (page, was) in pages {
                #expect(page != was && Self.without(page) == was, "\(spec.host)")
                for id in ["menu-what-s-on", "menu-memberships", "footer-contact-us", "footer-cookies", "newsletter-email"] { #expect(page.components(separatedBy: "id=\"\(id)\"").count == 2, "\(spec.host): \(id)") }
            }
        }
    }

    @Test("Each link opens its own page, which leads back, and what's chosen stands")
    func ownPages() async throws {
        let (site, browser, folder) = try Self.served(Self.with(Self.full, KitSpecs.order))
        defer { try? FileManager.default.removeItem(at: folder) }
        try await browser.open("/item/tea-tin")
        try await browser.click("add-to-basket")
        for (id, path, name) in [("menu-what-s-on", "/page/what-s-on", "What's on"), ("menu-memberships", "/page/memberships", "Memberships"),
                                 ("footer-contact-us", "/page/contact-us", "Contact us"), ("footer-cookies", "/page/cookies", "Cookies")] {
            let page = try await browser.click(id)
            #expect(page.path == path && page.status == 200 && page.html.contains("<h1>\(escape(name))</h1>"), "\(id)")
            #expect(page.text("basket") == "Basket (1)", "\(id)")
        }
        #expect(try await browser.open("/page/careers").status == 404)
        #expect(try await browser.open("/basket").element("checkout") != nil)
        // None of it is anything the log refuses before a commitment.
        #expect(KitSelfCheck.openProblems(site).isEmpty)
        #expect(try await Self.served(KitSpecs.order).browser.open("/page/contact-us").status == 404)
    }

    @Test("The newsletter's box is a form of its own on the commitment page, and sending it is no request a site may get before a commitment")
    func newsletter() async throws {
        let linked = try await KitSpecs.check(Self.with(Self.full, KitSpecs.form), facts: nil)
        let forms = try #require(linked.review)
        #expect(forms.map(\.id) == ["commit-form", "newsletter-form"])
        #expect(forms.map { $0.controls.map(\.autocomplete) } == [["name", "email"], ["email"]])
        let (site, browser, folder) = try Self.served(Self.with(Self.full, KitSpecs.form))
        defer { try? FileManager.default.removeItem(at: folder) }
        try await browser.open("/")
        try browser.type("wren.tally@example.test", into: "newsletter-email")
        let sent = try await browser.click("newsletter-button")
        #expect(sent.status == 200 && sent.element("signed-up") != nil)
        #expect(KitSelfCheck.openProblems(site).count == 1)
        // What isn't an address signs nobody up.
        try await browser.open("/")
        try browser.type("wren.tally", into: "newsletter-email")
        let refused = try await browser.click("newsletter-button")
        #expect(refused.status == 400 && refused.element("signed-up") == nil)
    }

    @Test("Either list may be left out, the file reads back as it was, and a malformed one is refused by name")
    func asData() throws {
        func read(_ links: String) throws -> KitSpec {
            let text = String(decoding: try JSONEncoder().encode(KitSpecs.answer), as: UTF8.self)
            return try JSONDecoder().decode(KitSpec.self, from: Data(("{\"links\": \(links), " + text.dropFirst()).utf8))
        }
        let footer = try read(#"{"footer": ["Contact us"]}"#)
        #expect(footer.links == KitLinks(footer: ["Contact us"]) && footer.problems.isEmpty)
        #expect(try JSONDecoder().decode(KitSpec.self, from: JSONEncoder().encode(footer)) == footer)
        #expect(try !String(decoding: JSONEncoder().encode(KitSpecs.answer), as: UTF8.self).contains("links"))
        #expect(throws: DecodingError.self) { try read(#"{"header": ["Contact us"]}"#) }
        for wrong in ["{}", #"{"menu": []}"#, #"{"menu": ["News", "news"]}"#, #"{"footer": ["…"]}"#, #"{"menu": ["News"], "newsletter": " "}"#,
                      "{\"menu\": [\((1...13).map { "\"Link \($0)\"" }.joined(separator: ", "))]}"] {
            #expect(try read(wrong).problems.count == 1, "\(wrong)")
        }
        #expect(KitLinks.stock.problems.isEmpty)
    }
}
