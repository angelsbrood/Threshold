import Envelope
import Foundation
import Loop
import Outline
@testable import Outlined
import Testing

/// Once one thing of a site's list was picked, an agent inside opens no other, and nothing it can't read (milestone 9; the planner,
/// 2026-12-27, after the 50): by the addresses the site's own pages write, or by its records where there are any, and never by a word.
@MainActor
struct PickedEntriesTests {
    typealias Screens = OutlineScreenTests

    // MARK: The addresses

    static func kept(_ picked: [String], _ others: [String], _ key: String = "list") -> PickedEntries {
        var made = PickedEntries()
        made.keep(key, picked: picked, others: others)
        return made
    }

    @Test("What a way leads to is told by the addresses of the list alone: the one picked and a page under it, another, or nothing known; the closest of two that hold it")
    func byAddress() {
        let its = Self.kept(["/exam/7"], ["/exam/8", "/exam/9", "/exam", "/"])
        for (way, leads) in [("/exam/7", .picked), ("/exam/7?from=search", .picked), ("/exam/7/enter", .picked), ("/exam/8", .another), ("/exam/8/enter", .another), ("/exam/70", .another),
                             ("/exam", .another), ("/", .another), ("/help", nil), ("/examples", nil)] as [(String, PickedEntries.Leads?)] {
            #expect(its.leads(way) { _ in nil } == leads, "\(way)")
        }
        // One of the others may stand under the picked one: the closest of the two says it.
        let under = Self.kept(["/exam/7"], ["/exam/7/harp"])
        #expect(under.leads("/exam/7/harp/enter") { _ in nil } == .another && under.leads("/exam/7/enter") { _ in nil } == .picked)
        // An address told apart by its query: more in it is the same page, another value isn't.
        let asked = Self.kept(["/exam?id=7"], ["/exam?id=8"])
        #expect(asked.leads("/exam?id=7&from=search") { _ in nil } == .picked && asked.leads("/exam?id=8") { _ in nil } == .another && asked.leads("/exam?id=9") { _ in nil } == nil)
        // With none picked, nothing is another; what's in both is the picked one's.
        #expect(Self.kept([], ["/exam/8"]).leads("/exam/8") { _ in nil } == nil && PickedEntries().leads("/exam/8") { _ in nil } == nil)
        #expect(Self.kept(["/exam/7"], ["/exam/7"]).leads("/exam/7") { _ in nil } == .picked)
    }

    @Test("Several picked are each to be opened, whichever list they're from; a list decided again has the last pick alone")
    func several() {
        var its = Self.kept(["/item/1", "/item/3"], ["/item/2", "/item/4"])
        #expect(["/item/1", "/item/2", "/item/3"].map { its.leads($0) { _ in nil } } == [.picked, .another, .picked])
        its.keep("another list", picked: ["/item/4"], others: ["/item/1"])
        #expect(its.leads("/item/4") { _ in nil } == .picked && its.leads("/item/1") { _ in nil } == .picked, "picked in one of them")
        its.keep("list", picked: ["/item/2"], others: ["/item/1", "/item/3", "/item/4"])
        #expect(["/item/1", "/item/2", "/item/3", "/item/4"].map { its.leads($0) { _ in nil } } == [.another, .picked, .another, .picked])
    }

    @Test("The site's records tell a thing by any of its addresses; a part of the one picked isn't the whole of it, and one that an errand for several names is always to be opened")
    func byRecord() {
        func thing(_ address: String) -> PickedEntries.Thing? {
            let parts = address.split(separator: "/").map(String.init)
            guard parts.count > 1, parts[0] != "help" else { return nil }
            return .init(id: parts[1], isWhole: parts[0] != "times", isAsked: parts[1] == "asked")
        }
        let its = Self.kept(["/item/a"], ["/item/b"])
        for (way, leads) in [("/form/a", .picked), ("/form/b", .another), ("/form/c", .another), ("/times/a/one", nil), ("/times/b/one", .another), ("/help/c", nil), ("/item/asked", .picked)] as [(String, PickedEntries.Leads?)] {
            #expect(its.leads(way, thing: thing) == leads, "\(way)")
        }
        // A list of the parts of one: the address says which was picked.
        let parts = Self.kept(["/times/a/one"], ["/times/a/two"])
        #expect(parts.leads("/times/a/one", thing: thing) == .picked && parts.leads("/times/a/two", thing: thing) == .another && parts.leads("/item/a", thing: thing) == .picked)
        #expect(PickedEntries().leads("/item/asked", thing: thing) == .picked && PickedEntries().leads("/item/a", thing: thing) == nil)
    }

    // MARK: The presses

    /// A site of a list, a search and a page for each thing.
    final class Site: OutlineSite {
        let origin = "http://exams.test"
        var path = "/", pages: [String: [PageElement]]
        var clicks: [String] = [], keys: [OutlineKey] = [], focused: Int?
        init(_ pages: [String: [PageElement]]) { self.pages = pages }
        func read() async throws -> PageRead {
            var page = PageRead(origin: origin, path: path, elements: pages[path] ?? [])
            if let focused, page.elements.indices.contains(focused) { page.elements[focused].focused = true }
            return page
        }
        func click(_ element: Int) async throws {
            let its = pages[path]![element]
            clicks.append(its.text)
            if let target = its.structure.target ?? its.structure.action { (path, focused) = (target, nil) }
        }
        func focus(_ element: Int) async throws { focused = element }
        func insert(_ text: String) async throws {}
        func press(_ key: OutlineKey) async throws { keys.append(key) }
        func settle() async throws -> Bool { true }
    }

    static func link(_ text: String, _ target: String?, group: Int? = nil) -> PageElement { PageElement(kind: .link, text: text, structure: PageStructure(group: group, target: target)) }
    static func title(_ text: String) -> PageElement { PageElement(kind: .heading(level: 1), text: text) }
    static func box(_ text: String, form: Int) -> PageElement { PageElement(kind: .field(.text), text: text, value: .text(""), structure: PageStructure(form: form)) }
    static func button(_ text: String, _ action: String, name: String? = nil, sends: String? = nil, form: Int = 0) -> PageElement {
        var its = PageStructure(form: form)
        (its.action, its.name, its.sends) = (action, name, sends)
        return PageElement(kind: .button, text: text, structure: its)
    }

    static let list = [title("Book"), link("Ferrowyn 7", "/exam/7", group: 0), link("Ferrowyn 8", "/exam/8", group: 0), link("Ferrowyn 9", "/exam/9", group: 0)]
    static let pages = [
        "/": list,
        "/exam/7": [title("Book"), link("Continue", "/enter/7"), link("Reference", "/search"), link("Ferrowyn home", "/"), link("Next", "/exam/8")],
        "/search": [title("Reference"), link("Ferrowyn 8", "/exam/8"), link("Ferrowyn 7", "/exam/7"), link("Ferrowyn rules", "/rules"), link("Next", "/more"), link("Ferrowyn home", "/"), link("Review", nil), link("Ferrowyn abroad", "http://other.test/")],
        "/more": [title("Reference"), link("Next", "/buttons"), link("Ferrowyn 9", "/exam/9")],
        "/boxes": [title("Book"), box("Reference", form: 0), button("Continue", "/exam/9/enter"), box("Number", form: 1), button("Continue", "/exam/7/enter", form: 1)],
        "/buttons": [title("Book"), button("Book", "/basket", name: "exam", sends: "8"), button("Book an appointment", "/exam/9/enter", form: 1), button("Ferrowyn", "/elsewhere", form: 2)],
    ]

    /// On the list, with the thing at `place` picked by the person; nil: nothing picks.
    static func screen(picks place: Int? = 0, pages: [String: [PageElement]] = pages, keeps: Bool = true, thing: (@MainActor (String) -> PickedEntries.Thing?)? = nil) async throws -> (screen: OutlineScreen, site: Site) {
        let site = Site(pages), list = try Screens.probeList(), screen = OutlineScreen(site: site, list: list, origin: site.origin)
        var deciders = OutlineHandlers.Deciders(pick: { _ in place.map { .init(index: $0, by: .person) } })
        deciders.thing = thing
        screen.handlers = OutlineHandlers(list: list, signInOrigin: nil, deciders: deciders)
        screen.keepsPicked = keeps
        _ = try await screen.screenshot()
        return (screen, site)
    }

    /// Clicks the element at `index`; what it was refused with, or nil.
    @discardableResult
    static func click(_ screen: OutlineScreen, _ index: Int) async throws -> String? {
        let at = try Screens.point(screen, index)
        do { try await screen.act(.click(x: at.x, y: at.y, button: .left, count: 1)) } catch let refusal as Door.ActionError { return refusal.description }
        return nil
    }

    @Test("Another thing of the list isn't opened, whatever the link is called, and the agent is told where the one picked is; on that one's page, that it's there; the one picked is opened, and what it can read and is no thing of the list")
    func another() async throws {
        let (screen, site) = try await Self.screen()
        #expect(try await Self.click(screen, 1) == nil && site.path == "/exam/7", "chosen by the person")
        // By a word it can read.
        let there = try #require(try await Self.click(screen, 4))
        #expect(there.contains("isn't for the one that was picked") && there.hasSuffix("the one that was picked is this page's: go on from here"))
        #expect(site.path == "/exam/7" && screen.heldBack == (1, 0) && screen.steps.last?.act == .refused)
        #expect(try await Self.click(screen, 2) == nil && site.path == "/search")
        let at = try Screens.point(screen, 2), says = try #require(try await Self.click(screen, 1))
        #expect(says.contains("isn't for the one that was picked") && says.hasSuffix("the one that was picked is the link \u{201C}▢\u{201D}, at \(at.x), \(at.y)"))
        #expect(site.path == "/search" && screen.heldBack == (2, 0) && site.clicks == ["Ferrowyn 7", "Reference"])
        // Where a click on nothing is answered, it's the one picked that's named too, and never another.
        let empty = await #expect(throws: Door.ActionError.self) { try await screen.act(.click(x: at.x, y: OutlineLayout.height - 5, button: .left, count: 1)) }
        #expect(empty?.description.hasSuffix("the one that was picked is the link \u{201C}▢\u{201D}, at \(at.x), \(at.y)") == true && screen.heldBack == (2, 0))
        #expect(try await Self.click(screen, 2) == nil && site.path == "/exam/7")
    }

    @Test("A page with no way to the one picked says so by naming none, and a click on nothing there names no other thing")
    func notHere() async throws {
        let (screen, site) = try await Self.screen()
        for index in [1, 2, 4] { #expect(try await Self.click(screen, index) == nil) }
        #expect(site.path == "/more")
        let says = try #require(try await Self.click(screen, 2))
        #expect(says.hasSuffix("isn't for the one that was picked, so it wasn't pressed"))
        let empty = await #expect(throws: Door.ActionError.self) { try await screen.act(.click(x: 60, y: OutlineLayout.height - 5, button: .left, count: 1)) }
        #expect(empty?.description.contains("the link \u{201C}Next\u{201D}") == true, "the nearest it may press")
    }

    @Test("A link it can't read isn't pressed where no code can tell what it is: with nothing picked, to a page nobody was on, to nowhere, or to another site; one back to where the run has been is, and so is a button it can't read")
    func unread() async throws {
        let (screen, site) = try await Self.screen()
        for index in [1, 2] { #expect(try await Self.click(screen, index) == nil) }
        for index in [3, 7] {
            let says = try #require(try await Self.click(screen, index))
            #expect(says.contains("Threshold can't show you what that link is, so it wasn't pressed: the one that was picked is the link"), "\(index)")
        }
        #expect(screen.heldBack == (0, 2) && site.path == "/search")
        #expect(try await Self.click(screen, 6) == nil, "a link to nowhere, by words it can read")
        #expect(try await Self.click(screen, 5) == nil && site.path == "/", "the run was there")
        // Nothing picked, and the list's links each by themselves.
        var pages = Self.pages
        pages["/"] = [Self.title("Book"), Self.link("Ferrowyn 7", "/exam/7"), Self.link("Next", "/more"), Self.button("Ferrowyn", "/elsewhere")]
        let (none, its) = try await Self.screen(picks: nil, pages: pages)
        #expect(try await Self.click(none, 1)?.hasSuffix("Threshold can't show you what that link is, so it wasn't pressed") == true && none.heldBack == (0, 1) && its.path == "/")
        #expect(try await Self.click(none, 3) == nil && its.path == "/elsewhere")
    }

    @Test("A button is told by what it sends, or by where its form goes, and Return on a link does no more than a click")
    func buttonsAndKeys() async throws {
        var pages = Self.pages
        pages["/"] = [Self.title("Book"), Self.button("Book 7", "/basket", name: "exam", sends: "7"), Self.button("Book 8", "/basket", name: "exam", sends: "8")]
        pages["/"]![1].structure.group = 0
        pages["/"]![2].structure.group = 0
        pages["/basket"] = [Self.title("Book"), Self.button("Continue", "/basket", name: "exam", sends: "8"), Self.button("Next", "/basket", name: "exam", sends: "7", form: 1), Self.button("Review", "/basket", form: 2)]
        let (screen, site) = try await Self.screen(pages: pages)
        #expect(try await Self.click(screen, 1) == nil && site.path == "/basket")
        #expect(try await Self.click(screen, 1)?.contains("that button isn't for the one that was picked") == true && screen.heldBack == (1, 0))
        #expect(try await Self.click(screen, 2) == nil)
        #expect(try await Self.click(screen, 3) == nil, "nothing says that it's another's")

        // The site's records may know the form's address alone, whatever its button sends besides.
        let known = ["/exam/7": "7", "/enter": "9"]
        pages["/exam/7"] = [Self.title("Book"), Self.button("Continue", "/enter", name: "go", sends: "now")]
        pages["/"] = Self.list
        let (told, on) = try await Self.screen(pages: pages) { known[$0].map { .init(id: $0, isWhole: true) } }
        #expect(try await Self.click(told, 1) == nil && on.path == "/exam/7")
        #expect(try await Self.click(told, 1)?.contains("that button isn't for the one that was picked") == true)

        let (other, its) = try await Self.screen()
        its.path = "/buttons"
        _ = try await other.act(.wait(milliseconds: 1))
        #expect(try await Self.click(other, 2)?.contains("that button isn't for the one that was picked") == true, "its form is under another's page")
        #expect(try await Self.click(other, 3) == nil)

        its.path = "/search"
        its.focused = 1
        _ = try await other.act(.wait(milliseconds: 1))
        let refusal = await #expect(throws: Door.ActionError.self) { try await other.act(.key(combination: "Return")) }
        #expect(refusal?.description.contains("isn't for the one that was picked") == true && its.keys.isEmpty && other.heldBack == (2, 0))
        its.focused = 2
        _ = try await other.act(.wait(milliseconds: 1))
        try await other.act(.key(combination: "Return"))
        #expect(its.keys == [.returnKey])
        // In a box, it presses the button of the box's form.
        for (index, isSent) in [(1, false), (3, true)] {
            (its.path, its.focused) = ("/boxes", index)
            _ = try await other.act(.wait(milliseconds: 1))
            var says: String?
            do { try await other.act(.key(combination: "Return")) } catch let refusal as Door.ActionError { says = refusal.description }
            #expect(says?.contains("that button isn't for the one that was picked") == (isSent ? nil : true), "\(index)")
        }
        #expect(its.keys == [.returnKey, .returnKey] && other.heldBack == (3, 0))
    }

    @Test("The site's records say it where the addresses don't, and a pick by code of one link among cards holds as one from a list, with each that's proven where the errand is for several")
    func recordsAndCards() async throws {
        var pages = Self.pages
        pages["/exam/7"] = [Self.title("Book"), Self.link("Ferrowyn 7", "/enter/7"), Self.link("Next", "/enter/8")]
        let thing: @MainActor (String) -> PickedEntries.Thing? = { address in address.split(separator: "/").last.flatMap { Int($0) }.map { .init(id: "\($0)", isWhole: true) } }
        let (screen, site) = try await Self.screen(pages: pages, thing: thing)
        for index in [1, 1] { #expect(try await Self.click(screen, index) == nil) }
        #expect(site.path == "/enter/7", "its name is hidden, and the records say whose it is")
        let (without, _) = try await Self.screen(pages: pages)
        #expect(try await Self.click(without, 1) == nil)
        #expect(try await Self.click(without, 1)?.contains("can't show you what that link is") == true)

        // What they open names none of them again: nothing is picked there.
        let after = [Self.title("Reference"), Self.link("Next", "/more")]
        func card(_ words: String, _ target: String) -> PageElement { PageElement(kind: .link, text: words, structure: PageStructure(target: target, beside: "One of them.")) }
        for (proven, opens) in [(["Ferrowyn 7"], [true, false]), (["Ferrowyn 7", "Ferrowyn 8"], [true, true]), ([], [false, false])] as [([String], [Bool])] {
            let site = Site(["/": [Self.title("Book"), card("Ferrowyn 7", "/exam/7"), card("Ferrowyn 8", "/exam/8"), card("Ferrowyn 9", "/exam/9")], "/exam/7": after, "/exam/8": after])
            let list = try Screens.probeList(), screen = OutlineScreen(site: site, list: list, origin: site.origin)
            screen.handlers = OutlineHandlers(list: list, signInOrigin: nil, deciders: .init(offered: { proven.contains($0.options[0]) ? .one(0) : .none("Exam") }))
            screen.keepsPicked = true
            for (index, isOpen) in opens.enumerated() {
                (site.path, site.focused) = ("/", nil)
                _ = try await screen.act(.wait(milliseconds: 1))
                _ = try await screen.screenshot()
                let says = try await Self.click(screen, index + 1)
                #expect((says == nil) == isOpen, "\(proven) \(index): \(says ?? "opened")")
            }
        }
    }

    @Test("A time that was picked for it to go on by is pressed, though it can't read what it's called; the time beside it, which nobody picked, isn't")
    func times() async throws {
        func time(_ text: String, _ target: String, at when: String) -> PageElement {
            var its = Self.link(text, target, group: 0)
            its.structure.when = when
            return its
        }
        var pages = Self.pages
        pages["/exam/7"] = [Self.title("Book"), time("Ferrowyn early", "/slot/1", at: "2026-12-28T09:00"), time("Ferrowyn late", "/slot/2", at: "2026-12-28T10:00")]
        let (screen, site) = try await Self.screen(pages: pages)
        #expect(try await Self.click(screen, 1) == nil && site.path == "/exam/7")
        #expect(screen.read?.elements[1].handled == .chosenByYou, "\(String(describing: screen.read?.elements[1].handled))")
        #expect(try await Self.click(screen, 2) != nil && site.path == "/exam/7")
        #expect(try await Self.click(screen, 1) == nil && site.path == "/slot/1")
    }

    @Test("An agent that isn't held to it is refused nothing, and told what it was before")
    func off() async throws {
        let (screen, site) = try await Self.screen(keeps: false)
        for index in [1, 2] { #expect(try await Self.click(screen, index) == nil) }
        let empty = await #expect(throws: Door.ActionError.self) { try await screen.act(.click(x: 60, y: OutlineLayout.height - 5, button: .left, count: 1)) }
        #expect(empty?.description.contains("the nearest thing to click") == true && empty?.description.contains("picked") == false)
        #expect(try await Self.click(screen, 1) == nil && site.path == "/exam/8" && screen.heldBack == (0, 0))
    }
}
