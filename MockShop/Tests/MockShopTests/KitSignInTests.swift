import Foundation
import MockEndpoint
import Testing
@testable import MockKit

/// A sign-in that asks its own way (milestone 9): other labels, a page for each box, boxes with no
/// marks, and nothing beyond it changed.
@Suite("How a sign-in asks")
struct KitSignInTests {
    static let card = KitSignIn(username: "Library card number", password: "PIN", steps: 2, marked: false)

    static func library(_ asks: KitSignIn?) -> KitSpec {
        KitAccountTests.behind.behind(KitAccount(username: "20417733", password: "4471", asks: asks))
    }

    @Test("A site's sign-in walks in every way it may ask, and what's booked after it is the same")
    func everyWay() async throws {
        let target = KitTarget(item: "west-wing", service: "review")
        let own = try await KitSpecs.check(Self.library(nil), expect: target)
        #expect(own.problems.isEmpty, "\(own.problems)")
        for username in [nil, "Library card number"] {
            for steps in [nil, 1, 2] {
                for marked in [nil, false, true] where username != nil || steps != nil || marked != nil {
                    let asks = KitSignIn(username: username, password: username.map { _ in "PIN" }, steps: steps, marked: marked)
                    let result = try await KitSpecs.check(Self.library(asks), expect: target)
                    #expect(result.problems.isEmpty, "\(asks): \(result.problems)")
                    #expect(result.met.contains(.account) && result.confirmed?.facts == own.confirmed?.facts, "\(asks)")
                }
            }
        }
    }

    @Test("Each box is under its label, on its page, with a mark or without")
    func boxes() async throws {
        func forms(_ asks: KitSignIn?) async throws -> [KitBrowser.Form] {
            let (_, browser, folder) = try KitLinksTests.served(Self.library(asks))
            defer { try? FileManager.default.removeItem(at: folder) }
            let first = try await browser.open("/")
            guard first.element("account-next") != nil, let box = first.forms.first?.controls.first?.id else { return first.forms }
            try browser.type("20417733", into: box)
            return first.forms + (try await browser.click("account-next")).forms
        }
        func control(_ id: String, _ name: String, _ type: String, _ mark: String?) -> KitBrowser.Control {
            .init(id: id, name: name, type: type, autocomplete: mark, required: true)
        }
        let username = control("username", "username", "email", "username"), password = control("current-password", "password", "password", "current-password")
        #expect(try await forms(nil).map(\.controls) == [[username, password]])
        #expect(try await forms(KitSignIn(steps: 2)).map(\.controls) == [[username], [password]])
        #expect(try await forms(KitSignIn(marked: false)).map(\.controls) == [[control("username", "username", "email", nil), control("current-password", "password", "password", nil)]])
        #expect(try await forms(Self.card).map(\.controls) == [[control("library-card-number", "library-card-number", "text", nil)], [control("pin", "pin", "password", nil)]])
        #expect(try await forms(KitSignIn(username: "Member number")).map(\.controls) == [[control("member-number", "member-number", "text", "username"), password]])
    }

    @Test("In two pages, the second waits for the first, and it alone says a name or a password is wrong")
    func twoPages() async throws {
        let (site, browser, folder) = try KitLinksTests.served(Self.library(Self.card))
        defer { try? FileManager.default.removeItem(at: folder) }
        for path in ["/", "/item/west-wing", "/account/password"] { #expect(try await browser.open(path).path == "/account", "\(path)") }
        for (name, password) in [("20417733", "0000"), ("11111111", "4471")] {
            try await browser.open("/account")
            try browser.type(name, into: "library-card-number")
            let second = try await browser.click("account-next")
            #expect(second.path == "/account/password" && second.element("sign-in-refused") == nil && !second.html.contains(name))
            try browser.type(password, into: "pin")
            #expect(try await browser.click("account-sign-in").text("sign-in-refused") == "Those details don't match an account.")
            #expect(try await browser.open("/").path == "/account")
        }
        #expect(try await browser.signIn(Self.library(Self.card).account!).path == "/")
        #expect(try await browser.open("/account/password").path == "/")
        // Each page's post is one the site may get before its signal, by its own name alone.
        let open = KitState.openRequests(site.spec)
        #expect(open.signIn == ["/account", "/account/password"] && open.forms["/account"] == ["library-card-number"] && open.forms["/account/password"] == ["pin"])
        #expect(KitSelfCheck.openProblems(site).isEmpty)
    }

    @Test("A household's account signs in the way the site asks; a site that asks as every other does is as it was")
    func whoseAccount() throws {
        #expect(Self.library(Self.card).behind(KitAccount(username: "wren.tally@example.test", password: "quillow")).account
                    == KitAccount(username: "wren.tally@example.test", password: "quillow", asks: Self.card))
        let own = Self.library(nil)
        #expect(!String(decoding: try JSONEncoder().encode(own), as: UTF8.self).contains("asks"))
        #expect(KitState.openRequests(own).forms["/account"] == ["username", "password"] && KitState.openRequests(own).forms["/account/password"] == nil)
        let asked = Self.library(Self.card)
        #expect(try JSONDecoder().decode(KitSpec.self, from: JSONEncoder().encode(asked)) == asked)
    }

    @Test("A sign-in the kit can't draw is refused by name")
    func refused() throws {
        #expect(Self.library(Self.card).problems.isEmpty)
        for wrong in [KitSignIn(), KitSignIn(steps: 3), KitSignIn(username: "PIN", password: "Pin"), KitSignIn(username: " "), KitSignIn(username: "Password")] {
            #expect(Self.library(wrong).problems.count == 1, "\(wrong): \(Self.library(wrong).problems)")
        }
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(KitSignIn.self, from: Data(#"{"code": "PIN"}"#.utf8)) }
    }
}
