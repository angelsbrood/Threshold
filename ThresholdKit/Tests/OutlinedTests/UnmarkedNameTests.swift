import Envelope
import Fields
import Foundation
import Outline
@testable import Outlined
import Testing

/// Milestone 9 (the room's shapes; the planner, 2026-12-23): the first of a sign-in's two pages where
/// the site doesn't mark its box. The name goes only into the one box of the page a site shows in
/// place of the one it was opened at; every other box alone on a page is left as it was, with nothing asked.
@MainActor
struct UnmarkedNameTests {
    typealias Handlers = OutlineHandlers
    typealias Base = OutlineHandlersTests
    typealias Shapes = SignInShapesTests

    /// The site's sign-in, as one box with no mark in a form of its own, and a link beside it.
    static func gate(_ box: PageElement = Base.field("Quillon number", "text", required: true), and others: [PageElement] = [], path: String = "/account") -> PageRead {
        Base.page([PageElement(kind: .heading(level: 1), text: "Sign in"), box, PageElement(kind: .button, text: "Next", structure: PageStructure(form: 0)),
                   PageElement(kind: .link, text: "Choose", structure: PageStructure(target: "/help"))] + others, path: path)
    }

    @Test("A page shown in place of the one the site was opened at, with one unmarked box in a form that's posted: the name goes in, released for it alone, then the password on the next page")
    func twoSteps() async throws {
        for (control, kind, tokens) in [("text", OutlineFieldKind.text, []), ("text", .number, ["off"]), ("tel", .text, ["on"]), ("email", .text, [])] as [(String, OutlineFieldKind, [String])] {
            let asked = Shapes.Asked(), handlers = try Shapes.handlers(asked)
            let site = Shapes.Steps([Self.gate(Base.field("Quillon number", control, autocomplete: tokens, required: true, kind: kind)), Shapes.password(), Shapes.home])
            let after = try await handlers.run(on: site.page, site: site, opened: "/")
            #expect(site.calls == ["focus 1", "insert name", "press", "focus 0", "insert pass", "press"], "\(control)")
            #expect(asked.fields == [[.username, .currentPassword]] && after.path == "/home" && handlers.fired.map(\.kind) == [.signIn, .signIn])
        }
    }

    @Test("A box alone on any other page is never the name's: the page the site was opened at, or one under it, a search box, the site's banner, a number's, one with no label, one beside another box, in a form that may not be posted or in none, in the site's footer, marked as something else, where the page offers a choice or another form, on another site")
    func noOtherBox() async throws {
        let box = Base.field("Quillon number", "text", required: true), stop = Handlers.Stop.self
        func open(_ page: PageRead, at opened: String? = "/", _ handlers: Handlers? = nil) async throws -> (stopped: Bool, asked: Int, calls: [String]) {
            let fields = Shapes.Asked(), site = Shapes.Steps([page, Shapes.password(), Shapes.home])
            var stopped = false
            do { _ = try await (handlers ?? Shapes.handlers(fields)).run(on: page, site: site, opened: opened) } catch is Handlers.Stop { stopped = true }
            return (stopped, fields.fields.count, site.calls)
        }
        var footer = box, banner = box, elsewhere = Self.gate()
        footer.structure.landmark = true
        banner.structure.apart = true
        elsewhere.origin = "http://elsewhere.test"
        var button = PageElement(kind: .button, text: "Book", structure: PageStructure(form: 1))
        let pages: [(String, PageRead, String?)] = [
            ("the page it was opened at", Self.gate(), "/account"), ("the same, with a slash", Self.gate(), "/account/"), ("a later page", Self.gate(), nil),
            ("a page under it", Self.gate(path: "/book/start"), "/book"), ("the banner, or a search of the page's", Self.gate(banner), "/"),
            ("a box for a number alone", Self.gate(Base.field("Quillon number", "number", required: true, kind: .number)), "/"),
            ("no label", Self.gate(Base.field("", "text", required: true)), "/"),
            ("a box to tick", Self.gate(and: [PageElement(kind: .checkbox, text: "Book", value: .checked(false), structure: PageStructure(form: 0))]), "/"),
            ("a search box", Self.gate(Base.field("Quillon number", "search", required: true)), "/"),
            ("another box beside it", Self.gate(and: [Base.field("Quillon search", "search")]), "/"),
            ("another box, in another form", Self.gate(and: [Base.field("Quillon search", "text", form: 1)]), "/"),
            ("a box to write in", Self.gate(and: [Base.field("Quillon note", "textarea")]), "/"),
            ("a form that may not be posted", Self.gate(Base.field("Quillon number", "text", posts: false, required: true)), "/"),
            ("no form", Self.gate(Base.field("Quillon number", "text", form: nil, required: true)), "/"),
            ("the site's footer", Self.gate(footer), "/"),
            ("marked as something else", Self.gate(Base.field("Quillon number", "text", autocomplete: ["one-time-code-of-ours"], required: true)), "/"),
            ("a list of links", Self.gate(and: [Base.option("Ferrowyn", group: 0, kind: .link), Base.option("Quillon", group: 0, kind: .link)]), "/"),
            ("another form's button", Self.gate(and: [button]), "/"), ("another site", elsewhere, "/"),
        ]
        for (what, page, opened) in pages {
            let result = try await open(page, at: opened)
            #expect(result.asked == 0 && !result.calls.contains { $0.hasPrefix("insert") }, "\(what)")
            #expect(result.stopped, "\(what): a box the page requires, and the agent can't read, stops the run as before")
        }
        // The control: the same page and box, a button of its own form beside it.
        button.structure.form = 0
        #expect(try await open(Self.gate(and: [button])).asked == 1)
        // Once signed in, no page's box is the name's.
        let handlers = try Shapes.handlers(), site = Shapes.Steps([Shapes.name(), Shapes.password(), Shapes.home])
        _ = try await handlers.run(on: site.page, site: site)
        await #expect(throws: stop) { try await handlers.run(on: Self.gate(path: "/invite"), site: site, opened: "/book") }
    }

    @Test("A box the run can go on without, or one whose label the agent can read, stays the agent's: the run goes on as before, and nothing is asked of the person")
    func theAgentsBox() async throws {
        for box in [Base.field("Quillon number", "text"), Base.field("Name", "text", required: true)] {
            let asked = Shapes.Asked(), site = Shapes.Steps([Self.gate(box), Shapes.password(), Shapes.home])
            #expect(try await Shapes.handlers(asked).run(on: site.page, site: site, opened: "/").elements.map(\.handled) == [nil, nil, nil, nil], "\(box.text)")
            #expect(asked.fields.isEmpty && site.calls.isEmpty)
        }
    }

    @Test("Once the name and the password have both gone in, a box the site then shows at the same address is something more it asks for, never the name's: the run stops there")
    func afterBoth() async throws {
        let asked = Shapes.Asked(), more = Self.gate(Base.field("Quillon word", "text", required: true))
        let site = Shapes.Steps([Self.gate(), Shapes.password(path: "/account"), more])
        await #expect(throws: Handlers.Stop.self) { try await Shapes.handlers(asked).run(on: site.page, site: site, opened: "/") }
        #expect(asked.fields.count == 1 && site.calls.filter { $0.hasPrefix("insert") } == ["insert name", "insert pass"])
    }

    @Test("Once the run has been on another page, the page it was first shown is a page like any other")
    func leftAndCameBack() async throws {
        let asked = Shapes.Asked(), handlers = try Shapes.handlers(asked), plain = Self.gate(Base.field("Quillon number", "text"))
        let site = Shapes.Steps([plain])
        for (page, opened) in [(plain, "/"), (Base.page([], path: "/help"), nil)] as [(PageRead, String?)] { _ = try await handlers.run(on: page, site: site, opened: opened) }
        await #expect(throws: Handlers.Stop.self) { try await handlers.run(on: Self.gate(), site: site) }
        #expect(asked.fields.isEmpty)
        // The control: the box comes on that page while the run is still on it.
        let still = try Shapes.handlers(asked), steps = Shapes.Steps([Self.gate(), Shapes.password(), Shapes.home])
        _ = try await still.run(on: plain, site: steps, opened: "/")
        _ = try await still.run(on: steps.page, site: steps)
        #expect(asked.fields == [[.username, .currentPassword]])
    }

    @Test("The site asks for no password after the name: what it took the name for wasn't a sign-in, and the run stops there")
    func noPassword() async throws {
        for next in [Shapes.home, Base.page([Base.field("Quillon search", "text")], path: "/account/next")] {
            let site = Shapes.Steps([Self.gate(), next])
            await #expect(throws: Handlers.Stop(description: "the site asked for no password after the name")) { try await Shapes.handlers().run(on: site.page, site: site, opened: "/") }
        }
        // A box the site marks as the name's needs no such proof.
        let marked = Shapes.Steps([Shapes.name(), Shapes.home])
        #expect(try await Shapes.handlers().run(on: marked.page, site: marked, opened: "/").path == "/home")
    }

    @Test("A box that changes while the person decides, to another of the page's own or with one beside it, isn't given the name; nor is one the page doesn't mark, where the one asked about was marked")
    func changedMeanwhile() async throws {
        let marked = Self.gate(Base.field("Quillon number", "text", autocomplete: ["username"], required: true))
        let site = Shapes.Steps([marked, Shapes.password(), Shapes.home]), handlers = try Shapes.handlers(meanwhile: { site.pages[0] = Self.gate() })
        await #expect(throws: Handlers.Stop.self) { try await handlers.run(on: site.page, site: site, opened: "/") }
        #expect(!site.calls.contains { $0.hasPrefix("insert") })
        for after in [Self.gate(Base.field("Quillon search", "text", required: true)), Self.gate(and: [Base.field("Quillon search", "text")])] {
            let site = Shapes.Steps([Self.gate(), Shapes.password(), Shapes.home])
            let handlers = try Shapes.handlers(meanwhile: { site.pages[0] = after })
            await #expect(throws: Handlers.Stop.self) { try await handlers.run(on: site.page, site: site, opened: "/") }
            #expect(!site.calls.contains { $0.hasPrefix("insert") })
        }
    }

    @Test("A name the site refuses comes back in the same box, and isn't put in again")
    func refused() async throws {
        let asked = Shapes.Asked(), handlers = try Shapes.handlers(asked), site = Shapes.Steps([Self.gate(), Self.gate()])
        #expect(try await handlers.run(on: site.page, site: site, opened: "/").elements[1].handled == .filledByThreshold && asked.fields.count == 1)
        #expect(site.calls.count { $0.hasPrefix("insert") } == 1)
    }

    @Test("A password the site refuses by going back to a name it doesn't mark is no sign-in; a page of its own there is one")
    func refusedAfterThePassword() async throws {
        for (after, goesOn) in [(Self.gate(), false), (Base.page(Shapes.home.elements, path: Self.gate().path), true)] {
            let handlers = try Shapes.handlers(), site = Shapes.Steps([Self.gate(), Shapes.password(), after])
            _ = try? await handlers.run(on: site.page, site: site, opened: "/")
            #expect(handlers.isSignedIn == goesOn && site.pages.count == 1, "\(site.calls)")
        }
    }

    /// The site's pages by path, some shown in place of others, as a site does that wants the person
    /// signed in first.
    final class Gated: OutlineSite {
        var path: String
        var typed: [String] = []
        var pages: [String: PageRead]
        let instead: [String: String]
        private var focused: Int?

        init(_ pages: [PageRead], instead: [String: String], at start: String) {
            self.pages = Dictionary(uniqueKeysWithValues: pages.map { ($0.path, $0) })
            self.instead = instead
            path = instead[start] ?? start
        }
        func read() async throws -> PageRead { pages[path]! }
        func click(_ element: Int) async throws {
            if let target = pages[path]!.elements[element].structure.target { path = instead[target] ?? target }
        }
        func focus(_ element: Int) async throws { focused = element }
        func insert(_ text: String) async throws {
            typed.append("\(path) \(focused ?? -1)")
            if let focused { pages[path]!.elements[focused].value = .text(text) }
        }
        func press(_ key: OutlineKey) async throws { if key == .returnKey { path = path == "/account" ? "/password" : "/home" } }
        func settle() async throws -> Bool { true }
    }

    @Test("Only the address the site was opened at says what was asked for: a page a link led to is no sign-in, whatever it says, nor is one opened at its own address, written as the browser writes it")
    func whatWasAskedFor() async throws {
        let start = Base.page([PageElement(kind: .link, text: "Book", structure: PageStructure(target: "/book"))])
        func screen(_ site: Gated, from start: String) throws -> OutlineScreen {
            let screen = OutlineScreen(site: site, list: try Base.list(), origin: Base.origin, start: Base.origin + start)
            screen.handlers = try Shapes.handlers()
            return screen
        }
        let written = "/caf%C3%A9", pages = [start, Self.gate(), Self.gate(path: written), Shapes.password(), Shapes.home]
        let opened = Gated(pages, instead: ["/": "/account"], at: "/")
        _ = try await screen(opened, from: "/").screenshot()
        #expect(opened.typed == ["/account 1", "/password 0"] && opened.path == "/home")

        let clicked = Gated(pages, instead: ["/book": "/account"], at: "/"), its = try screen(clicked, from: "/")
        _ = try await its.screenshot()
        let at = try OutlineScreenTests.point(its, 0)
        await #expect(throws: OutlineScreen.Stop.self) { try await its.act(.click(x: at.x, y: at.y, button: .left, count: 1)) }
        #expect(clicked.typed.isEmpty)
        for path in ["/account", written] {
            let direct = Gated(pages, instead: [:], at: path)
            await #expect(throws: OutlineScreen.Stop.self, "\(path)") { try await screen(direct, from: path).screenshot() }
            #expect(direct.typed.isEmpty)
        }
    }
}
