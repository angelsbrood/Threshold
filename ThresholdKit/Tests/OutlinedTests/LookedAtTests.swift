import Envelope
import Foundation
import Loop
import Outline
@testable import Outlined
import Testing

/// Milestone 9, handing back (the planner, 2026-12-26): where a list's question is home's to settle, the agent goes on in the page of
/// one drawn from the list, which is only looked at, up to the first press that would send something.
@MainActor
struct LookedAtTests {
    static let origin = "http://portal.test"

    static func link(_ words: String, to target: String?, group: Int? = nil, _ change: (inout PageStructure) -> Void = { _ in }) -> PageElement {
        var its = PageStructure(group: group, target: target)
        change(&its)
        return PageElement(kind: .link, text: words, structure: its)
    }
    static func option(_ words: String, _ group: Int = 5, isOn: Bool = false) -> PageElement {
        PageElement(kind: .option, text: words, value: .selected(isOn), structure: PageStructure(control: "radio", form: 0, group: group, legend: "Number"))
    }
    static let heading = PageElement(kind: .heading(level: 1), text: "Book an appointment")
    /// Three things to pick from, one of whose names the agent can't read.
    static let list = [heading, link("Appointment", to: "/a", group: 0), link("Reference", to: "/b", group: 0), link("Sabran", to: "/c", group: 0)]
    /// A thing's own page: two answers and a box to fill in, and a button that sends them.
    static let page = [heading, option("Next"), option("Review"), SentPageTests.field("Reference", form: 0), SentPageTests.button("Continue", form: 0)]

    /// The run's own pages, a list and what it leads to, which note whatever is done to them, and a tab beside them.
    final class Site: OutlineSite {
        var elements: [PageElement], pages: [String: [PageElement]], path = "/"
        private var moved = false
        var done: [String] = []
        var tabs: [Tab] = []
        /// Whether a second tab can be had, and closes, and the origin its pages come from.
        var hasTabs = true, closes = true, leadsTo = LookedAtTests.origin
        init(_ elements: [PageElement] = LookedAtTests.list, _ pages: [String: [PageElement]] = ["/a": LookedAtTests.page, "/b": LookedAtTests.page, "/c": LookedAtTests.page]) {
            (self.elements, self.pages) = (elements, pages)
        }
        func read() async throws -> PageRead { PageRead(origin: LookedAtTests.origin, path: path, elements: elements) }
        func click(_ element: Int) async throws {
            let its = elements[element]
            done.append("click \(its.text)")
            switch its.kind {
            case .option: for index in elements.indices where elements[index].kind == .option && elements[index].structure.group == its.structure.group { elements[index].value = .selected(index == element) }
            case .checkbox: elements[element].value = .checked(its.value != .checked(true))
            case .link: if let target = its.structure.target, let next = pages[target] { (path, elements, moved) = (target, next, true) }
            default: break
            }
        }
        func focus(_ element: Int) async throws { for index in elements.indices { elements[index].focused = index == element } }
        func insert(_ text: String) async throws {
            guard let index = elements.firstIndex(where: \.focused) else { return }
            done.append("\(text) in \(elements[index].text)")
            elements[index].value = .text(text)
        }
        func set(_ value: String, in element: Int) async throws -> Bool { done.append("set"); return true }
        func press(_ key: OutlineKey) async throws { done.append("press") }
        func settle() async throws -> Bool { defer { moved = false }; return moved }
        func beside() async throws -> (any SideTab)? {
            guard hasTabs else { return nil }
            tabs.append(Tab(self))
            return tabs.last
        }
    }
    final class Tab: SideTab {
        let site: Site
        var opened: [String] = [], isClosed = false
        init(_ site: Site) { self.site = site }
        func open(_ address: String, on origin: String) async throws -> PageRead {
            opened.append(address)
            guard let page = site.pages[address] else { throw OutlineHandlers.Stop(description: "no such page") }
            return PageRead(origin: site.leadsTo, path: address, elements: page)
        }
        func close() async throws {
            guard site.closes else { throw OutlineHandlers.Stop(description: "it stays") }
            isClosed = true
        }
    }

    /// What was heard by whom, in order.
    @MainActor final class Heard {
        var said: [String] = [], questions: [OutlineHandlers.Unsettled] = [], drawnFrom: [Int] = []
    }

    /// A run on `site` whose agent's brief says nothing: one is drawn by `place`, and home, once it's asked, picks `home` of the list, or nothing,
    /// and elsewhere what it `knows`, by the question, and `proves` a link by itself; the rest it leaves to the agent. `brief`: what the agent's
    /// own settles of a list after all, and `says` the one link it names. `draws`: whether it's shown another at all.
    static func screen(_ site: Site, _ heard: Heard = Heard(), place: Int = 1, home: Int? = 2, knows: [String: Int] = [:], proves: String? = nil, offered: OutlineHandlers.Offered = .unchecked, brief: Int? = nil, says: String? = nil, draws: Bool = true) throws -> OutlineScreen {
        var full = OutlineHandlers.Deciders(pick: { choice in
            heard.said.append("home picks")
            return (choice.kind != .choice || choice.options.contains("Sabran") ? home : nil).map { OutlineHandlers.Pick(index: $0, by: .localLayer) }
        })
        full.offered = { heard.said.append("home checks"); return $0.options == [proves] ? .one(0) : knows[$0.heading].map { .one($0) } ?? .unchecked }
        var its = OutlineHandlers.Deciders(pick: { _ in brief.map { OutlineHandlers.Pick(index: $0, by: .localLayer) } }, offered: { $0.options == [says] ? .one(0) : offered })
        its.beyond = { question in
            heard.said.append("the gate shuts")
            heard.questions.append(question)
            return full
        }
        if draws { its.looks = { addresses in
            heard.said.append("drawn")
            heard.drawnFrom.append(addresses.count)
            var there = OutlineHandlers.Deciders(pick: { _ in nil }, offered: { _ in .unchecked })
            there.leavesOpen = { true }
            return OutlineHandlers.Deciders.Look(place: place, deciders: there, onRead: { heard.said.append("looks at \($0.path)") })
        } }
        let screen = OutlineScreen(site: site, list: try OutlineScreenTests.probeList(), origin: origin)
        screen.handlers = OutlineHandlers(list: screen.list, signInOrigin: nil, deciders: its)
        return screen
    }
    static func type(_ words: String, in box: String, _ screen: OutlineScreen) async throws {
        try await SentPageTests.click(box, screen)
        try await screen.act(.type(text: words))
    }

    @Test("The agent is shown the drawn one's page in a tab of its own and works on it; till it presses what would send it, home hears nothing and the list's own page isn't touched; then the tab is closed and home's pick is marked on the list")
    func looks() async throws {
        let site = Site(), heard = Heard(), screen = try Self.screen(site, heard)
        _ = try await screen.screenshot()
        #expect(screen.read?.path == "/b" && site.tabs.count == 1 && site.tabs[0].opened == ["/b"] && heard.drawnFrom == [3])
        try await SentPageTests.click("Next", screen)
        #expect(screen.read?.elements[1].value == .selected(true))
        try await SentPageTests.click("Review", screen)
        #expect(screen.read?.elements[1].value == .selected(false) && screen.read?.elements[2].value == .selected(true))
        try await Self.type("12", in: "Reference", screen)
        #expect(screen.read?.elements[3].value == .text("12") && screen.typed == ["12"])
        #expect(!site.tabs[0].isClosed && site.done.isEmpty && !heard.said.contains("the gate shuts") && !heard.said.contains { $0.hasPrefix("home") }, "\(heard.said)")
        let pictures = Set(screen.drawn)
        try await SentPageTests.click("Continue", screen)
        #expect(screen.read?.path == "/" && screen.read?.elements.map(\.handled) == [nil, .handledElsewhere, .handledElsewhere, .chosenByThreshold])
        #expect(site.tabs.count == 1 && site.tabs[0].isClosed && site.tabs[0].opened == ["/b"] && site.done.isEmpty)
        #expect(Array(heard.said.drop { $0 != "the gate shuts" }.prefix(2)) == ["the gate shuts", "home checks"] && heard.said.contains("home picks") && heard.said.prefix(2) == ["drawn", "looks at /b"])
        #expect(heard.questions == [OutlineHandlers.Unsettled(kind: .choice, required: false, preset: false, readable: false)])
        let looked = try #require(screen.looked)
        #expect(looked.of == 3 && looked.place == 1 && looked.address == "/b" && looked.isFromTheStart && looked.isThePick == false && looked.steps == 5 && looked.pages == 1 && looked.end == .sends && looked.pictures == pictures)
        // Each question once, as it was left.
        #expect(looked.answers == [LookedAt.Answer(page: 0, kind: .option, question: "Number", options: ["Next", "Review"], said: .option("Review")),
                                   LookedAt.Answer(page: 0, kind: .field(.text), question: "Reference", options: [], said: .words("12"))], "\(looked.answers)")
        // From there on it's the list's page like any other.
        try await SentPageTests.click("Sabran", screen)
        #expect(site.done.first == "click Sabran" && site.path == "/c" && site.tabs.count == 1)
    }

    /// The same three, a card each, in no list of the page's own.
    static let cards = [heading] + [("Appointment", "/a"), ("Reference", "/b"), ("Sabran", "/c")].map { words, target in link(words, to: target) { $0.beside = "Open today" } }

    @Test("A list laid out as cards is a list like any other: one is drawn from all of it, and then home marks the one it can prove; the one it can't is the next agent's, and the person isn't asked")
    func cards() async throws {
        let site = Site(Self.cards), heard = Heard(), screen = try Self.screen(site, heard, proves: "Sabran")
        _ = try await screen.screenshot()
        #expect(screen.read?.path == "/b" && site.tabs.first?.opened == ["/b"] && heard.drawnFrom == [3] && heard.said == ["drawn", "looks at /b"], "\(heard.said)")
        try await SentPageTests.click("Review", screen)
        try await SentPageTests.click("Continue", screen)
        #expect(screen.read?.path == "/" && screen.read?.elements.map(\.handled) == [nil, nil, nil, .chosenByThreshold] && site.done.isEmpty)
        #expect(heard.questions == [OutlineHandlers.Unsettled(kind: .choice, required: false, preset: false, readable: false)] && screen.looked?.isThePick == false && screen.looked?.of == 3)
        // Once a run, and there's nothing for anyone to pick.
        try await screen.act(.wait(milliseconds: 1))
        #expect(heard.drawnFrom == [3] && site.tabs.count == 1 && !heard.said.contains("home picks"), "\(heard.said)")

        let unsure = Site(Self.cards), other = Heard(), its = try Self.screen(unsure, other)
        _ = try await its.screenshot()
        try await SentPageTests.click("Continue", its)
        #expect(its.read?.path == "/" && its.read?.elements.allSatisfy { $0.handled == nil } == true && !other.said.contains("home picks") && its.looked?.isThePick == nil)
    }

    @Test("No page is drawn from cards the brief settles, from one alone, from links in no row of like parts, or where none may be; with one that may do more than open a page, or leads to this very page, the gate shuts and none is opened")
    func cardsThatStay() async throws {
        func run(_ elements: [PageElement], offered: OutlineHandlers.Offered = .unchecked, brief: Int? = nil, says: String? = nil, draws: Bool = true) async throws -> (said: [String], path: String?, marks: [PageElement.Handling?]) {
            let heard = Heard(), site = Site(elements), screen = try Self.screen(site, heard, offered: offered, brief: brief, says: says, draws: draws)
            _ = try await screen.screenshot()
            // And looked at again, as after anything the agent does there.
            if !heard.said.contains("drawn") { try await screen.act(.wait(milliseconds: 1)) }
            #expect(site.done.isEmpty && site.tabs.count == (heard.said.contains("drawn") ? 1 : 0))
            return (heard.said, screen.read?.path, screen.read?.elements.map(\.handled) ?? [])
        }
        #expect(try await run(Self.cards).said == ["drawn", "looks at /b"], "the control")
        #expect(try await run(Self.cards, brief: 1).said.isEmpty, "its brief picks")
        #expect(try await run(Self.cards, draws: false).said.isEmpty)
        #expect(try await run(Array(Self.cards.prefix(2))).said.isEmpty, "one alone")
        #expect(try await run([Self.heading, Self.link("Appointment", to: "/a"), Self.link("Reference", to: "/b")]).said.isEmpty, "in no row of like parts")
        // One that its brief names is where it goes on.
        let named = try await run(Self.cards, says: "Reference")
        #expect(named.said.isEmpty && named.marks == [nil, nil, .chosenByThreshold, nil], "\(named)")
        var sends = Self.cards
        for target in ["/c?hold=1", "/"] {
            sends[3].structure.target = target
            let shut = try await run(sends)
            #expect(shut.said.first == "the gate shuts" && !shut.said.contains("drawn") && shut.path == "/", "\(target): \(shut.said)")
        }
    }

    typealias Own = (said: LookedAt.Answer.Said, by: OutlineHandlers.Decider?)
    typealias Reads = @MainActor (LookedAt.Answer, PageElement, PageRead) async throws -> Own?
    /// A reader at home that finds nothing of its own, and lets the agent's stand.
    static let asItIs: Reads = { answer, _, _ in (answer.said, nil) }

    /// The pick's page, `picked`, after the agent chose "Review" on the drawn one's, ticked its box and typed "12".
    static func picked(_ picked: [PageElement], drawn: [PageElement] = filled, knows: [String: Int] = [:], reads: Reads? = asItIs) async throws -> (site: Site, screen: OutlineScreen) {
        let site = Site(), screen = try screen(site, knows: knows)
        (site.pages["/b"], site.pages["/c"]) = (drawn, picked)
        screen.readsCarried = reads
        _ = try await screen.screenshot()
        try await SentPageTests.click("Review", screen)
        try await SentPageTests.click("Confirm", screen)
        try await type("12", in: "Reference", screen)
        try await SentPageTests.click("Continue", screen)
        try await SentPageTests.click("Sabran", screen)
        site.done.removeFirst()
        return (site, screen)
    }
    static let tick = PageElement(kind: .checkbox, text: "Confirm", value: .checked(false), structure: PageStructure(control: "checkbox", form: 0))
    static let filled = [heading, option("Next"), option("Review"), tick, SentPageTests.field("Reference", form: 0), SentPageTests.button("Continue", form: 0)]

    @Test("What the agent answered on the drawn one's page goes in the same questions of the pick's, once each, as if it had answered them there, and nothing is sent; what the pick's page doesn't ask is dropped")
    func carries() async throws {
        let (site, screen) = try await Self.picked(Self.filled)
        #expect(site.done == ["click Review", "click Confirm", "12 in Reference"] && screen.looked?.carried == 3 && screen.typed == ["12", "12"], "\(site.done)")
        #expect(screen.read?.elements.map(\.value) == [.none, .selected(false), .selected(true), .checked(true), .text("12"), .none] && screen.read?.elements.allSatisfy { $0.handled == nil } == true)
        #expect(screen.handlers?.entered.contains { $0.shown == "12" || $0.shown == "Review" } == false, "not on record as home's")
        // Somewhere else on the way, and once.
        site.pages["/d"] = Self.filled
        site.elements.append(Self.link("Next", to: "/d"))
        try await screen.act(.wait(milliseconds: 1))
        site.elements[2].value = .selected(false)
        try await screen.act(.wait(milliseconds: 1))
        #expect(site.done.count == 3)

        func done(_ picked: [PageElement]) async throws -> [String] { try await Self.picked(picked).site.done }
        var other = Self.filled
        other[2].text = "Number"
        #expect(try await done(other) == ["click Confirm", "12 in Reference"], "the question has other options")
        #expect(try await done(Array(Self.filled.prefix(3)) + [Self.option("Appointment")] + Self.filled.dropFirst(3)) == ["click Confirm", "12 in Reference"], "and one more")
        other = Self.filled
        other[4].text = "Address"
        #expect(try await done(other) == ["click Review", "click Confirm"], "no such box")
        #expect(try await done(Self.filled + [SentPageTests.field("Reference", form: 1)]) == ["click Review", "click Confirm"], "asked twice")
        other = Self.filled
        other[4].structure.apart = true
        #expect(try await done(other) == ["click Review", "click Confirm"], "not the page's own")
        other = Self.filled
        other[4].structure.disabled = true
        #expect(try await done(other) == ["click Review", "click Confirm"], "closed")
        #expect(try await done([Self.heading]).isEmpty)
        // One with no words of its own reads like any other on any page.
        func unnamed() -> [PageElement] {
            var page = Self.filled
            for place in [1, 2] { page[place].structure.legend = nil }
            return Array(page.dropFirst())
        }
        #expect(try await Self.picked(unnamed(), drawn: unnamed()).site.done == ["click Confirm", "12 in Reference"], "no words of its own")
    }

    @Test("Home comes first: what it knows of the pick's page stays, and so does an answer the site has set there that the agent hadn't seen; one it had seen and changed is changed here too")
    func homeComesFirst() async throws {
        let known = try await Self.picked(Self.filled, knows: ["Number": 0])
        #expect(known.site.done == ["click Next", "click Confirm", "12 in Reference"] && known.screen.read?.elements[1].handled == .chosenByThreshold && known.screen.looked?.carried == 2, "\(known.site.done)")
        func set(_ words: String) -> [PageElement] {
            var page = Self.filled
            page[1].value = .selected(true)
            page[4].value = .text(words)
            return page
        }
        #expect(try await Self.picked(set("1")).site.done == ["click Confirm"])
        #expect(try await Self.picked(set("1"), drawn: set("1")).site.done == ["click Review", "click Confirm", "12 in Reference"])
        #expect(try await Self.picked(set("1"), drawn: set("2")).site.done == ["click Review", "click Confirm"])
        // What the site has set there is what home picks: it's home's all the same.
        let same = try await Self.picked(set("1"), drawn: set("1"), knows: ["Number": 0]).site.done
        #expect(same == ["click Next", "click Confirm", "12 in Reference"], "\(same)")
    }

    @Test("Each answer goes in as home's reader has it: as it is, or home's own, on record as home's, or not at all; and with nobody at home to read them none does")
    func readsWhatItAnswered() async throws {
        // Named, so that what goes in can go on record.
        let named = Self.filled.map { element in
            var element = element
            (element.structure.action, element.structure.name, element.structure.sends) = ("/ask", element.kind == .option ? "number" : element.text.lowercased(), element.kind == .field(.text) ? nil : element.text)
            return element
        }
        func home(_ says: [String: Own?]) async throws -> (site: Site, screen: OutlineScreen) {
            try await Self.picked(named) { answer, _, _ in says[answer.question] ?? (answer.said, nil) }
        }
        let own = try await home([:]), words = try await home(["Reference": (.words("Sabran 12"), .localLayer)]), choice = try await home(["Number": (.option("Next"), .localLayer)])
        #expect(own.screen.handlers?.entered.filter { $0.place != .link }.isEmpty == true && own.screen.typed == ["12", "12"] && own.screen.looked?.carried == 3)
        #expect(words.site.done.last == "Sabran 12 in Reference" && words.screen.typed == ["12"] && words.screen.handlers?.entered.last?.value == "Sabran 12" && words.screen.looked?.carried == 3)
        #expect(choice.site.done == ["click Next", "click Confirm", "12 in Reference"] && choice.screen.handlers?.entered.last.map { [$0.value, $0.by.rawValue] } == ["Next", OutlineHandlers.Decider.localLayer.rawValue])
        // What the site has set there already, by home's reader too.
        let same = try await home(["Confirm": (.isOn(false), .localLayer)])
        #expect(same.site.done == ["click Review", "12 in Reference"] && same.screen.looked?.carried == 2)
        for question in ["Number", "Confirm", "Reference"] {
            #expect(try await home([question: nil]).site.done.count == 2, "\(question)")
        }
        let nobody = try await Self.picked(named, reads: nil)
        #expect(nobody.site.done.isEmpty && nobody.screen.looked?.carried == 0 && nobody.screen.looked?.answers.count == 3)
    }

    @Test("What waits for its question goes in on whatever page of the run's asks it, and an answer taken back on the drawn page isn't one")
    func waits() async throws {
        let site = Site(), screen = try Self.screen(site)
        screen.readsCarried = Self.asItIs
        (site.pages["/b"], site.pages["/c"], site.pages["/c/form"]) = (Self.filled, [Self.heading, Self.link("Next", to: "/c/form")], Self.filled)
        _ = try await screen.screenshot()
        for _ in 0..<2 { try await SentPageTests.click("Confirm", screen) }
        try await Self.type("12", in: "Reference", screen)
        for words in ["Continue", "Sabran"] { try await SentPageTests.click(words, screen) }
        #expect(site.done == ["click Sabran"] && screen.looked?.answers.count == 1)
        try await SentPageTests.click("Next", screen)
        #expect(site.done == ["click Sabran", "click Next", "12 in Reference"] && screen.looked?.carried == 1)
    }

    @Test("What the site had set is what stood on that page of the drawn one's, not on the one before; and a box the agent has emptied has no answer")
    func eachPagesOwn() async throws {
        func page(_ words: String, _ more: PageElement...) -> [PageElement] {
            var box = SentPageTests.field("Reference", form: 0)
            box.value = .text(words)
            return [Self.heading, box, SentPageTests.button("Continue", form: 0)] + more
        }
        let site = Site(), screen = try Self.screen(site)
        (site.pages["/b"], site.pages["/b/form"]) = (page("1", Self.link("Next", to: "/b/form")), page("7"))
        _ = try await screen.screenshot()
        try await SentPageTests.click("Next", screen)
        #expect(screen.read?.path == "/b/form")
        try await Self.type("12", in: "Reference", screen)
        try await SentPageTests.click("Continue", screen)
        #expect(screen.looked?.pages == 2 && screen.looked?.answers == [LookedAt.Answer(page: 1, kind: .field(.text), question: "Reference", options: [], said: .words("12"), was: .words("7"))], "\(screen.looked?.answers ?? [])")

        let emptied = Site(), other = try Self.screen(emptied)
        emptied.pages["/b"] = page("1")
        _ = try await other.screenshot()
        try await SentPageTests.click("Reference", other)
        try await other.act(.key(combination: "BackSpace"))
        #expect(other.read?.elements[1].value == .text(""))
        try await SentPageTests.click("Continue", other)
        #expect(other.looked?.answers == [] && other.looked?.steps == 3)
    }

    @Test("Whatever home picks, whether it's the one drawn, and whether it picks at all, everything the agent is given till its gate shuts is the same, to the byte, in the same order")
    func twins() async throws {
        var given: [[String]] = [], order: [[String]] = []
        for home in [0, 1, 2, nil] {
            let site = Site(), heard = Heard(), screen = try Self.screen(site, heard, home: home)
            _ = try await screen.screenshot()
            try await SentPageTests.click("Next", screen)
            try await Self.type("7", in: "Reference", screen)
            given.append(screen.drawn)
            order.append(heard.said)
            guard let home else {
                // One of the list can't be read, so with nobody to pick the run ends there, its gate shut.
                await #expect(throws: OutlineHandlers.Stop.self) { try await SentPageTests.click("Continue", screen) }
                #expect(heard.said.contains("the gate shuts") && screen.looked?.isThePick == nil && screen.drawn == given[0] && site.tabs[0].isClosed)
                continue
            }
            try await SentPageTests.click("Continue", screen)
            #expect(screen.looked?.isThePick == (home == 1) && screen.chosenToGoOn == home + 1)
        }
        #expect(Set(given).count == 1 && given[0].count == 4 && Set(order).count == 1, "\(given)")
        // The control: another draw is another page, and tells.
        let other = try Self.screen(Site(LookedAtTests.list, ["/a": Self.page + [Self.heading], "/b": Self.page, "/c": Self.page]), place: 0)
        _ = try await other.screenshot()
        #expect(other.drawn.first != given[0].first)
    }

    @Test("It's drawn from the places the brief leaves open, and from the whole list where it says nothing of them")
    func places() async throws {
        for (offered, count, address) in [(OutlineHandlers.Offered.unchecked, 3, "/b"), (.several([0, 2]), 2, "/c"), (.narrowed([1, 2]), 2, "/c")] {
            let site = Site(), heard = Heard(), screen = try Self.screen(site, heard, offered: offered)
            _ = try await screen.screenshot()
            #expect(heard.drawnFrom == [count] && site.tabs.first?.opened == [address], "\(offered)")
        }
        // The brief picks one, or rules them all out: there's nothing to draw.
        for offered in [OutlineHandlers.Offered.one(0), .none("a fact")] {
            let site = Site(), heard = Heard(), screen = try Self.screen(site, heard, offered: offered)
            _ = try await screen.screenshot()
            #expect(heard.drawnFrom.isEmpty && site.tabs.isEmpty && screen.looked == nil, "\(offered)")
        }
    }

    @Test("Only a link of the page's own to another page of the same site is opened to look: not one in its banner, menus or footer, with anything after its path, to the page itself, elsewhere, or that's closed")
    func leads() {
        let page = PageRead(origin: Self.origin, path: "/list", query: "?p=2", elements: [])
        func leads(_ target: String?, _ change: (inout PageStructure) -> Void = { _ in }) -> String? { LookedAt.leads(Self.link("Next", to: target, change), on: page) }
        #expect(leads("/a") == "/a" && leads("a/b") == "/a/b" && leads("http://portal.test/a") == "/a" && leads("/a#top") == "/a")
        for target in [nil, "/a?add=1", "?p=2", "#top", "http://other.test/a", "https://portal.test/a", "javascript:go()", "mailto:a@b.test"] { #expect(leads(target) == nil, "\(target ?? "none")") }
        #expect(leads("/a") { $0.landmark = true } == nil && leads("/a") { $0.apart = true } == nil && leads("/a") { $0.disabled = true } == nil)
        #expect(LookedAt.leads(PageElement(kind: .button, text: "Next", structure: PageStructure(target: "/a")), on: page) == nil)
    }

    @Test("A list that isn't one of pages to look at, each its own, is home's as before: with an entry that leads nowhere to look, two that lead to one page, a single one, options of a form, times or counts; and where no second tab is to be had")
    func noList() async throws {
        let times = ["2026-12-28T09:00", "2026-12-28T10:00"].map { when in Self.link("Next", to: "/t/\(when.suffix(5))", group: 0) { $0.when = when } }
        let lists: [[PageElement]] = [
            [Self.link("Appointment", to: "/a", group: 0), Self.link("Sabran", to: "/c?add=1", group: 0)],
            [Self.link("Appointment", to: "/a", group: 0), Self.link("Sabran", to: "/a", group: 0)],
            [Self.option("Sabran", 0), Self.option("Corvanne", 0)],
            times,
            [Self.link("1", to: "/a", group: 0), Self.link("2", to: "/b", group: 0)],
        ]
        for list in lists {
            let site = Site([Self.heading] + list), heard = Heard(), screen = try Self.screen(site, heard, home: 0)
            _ = try await screen.screenshot()
            #expect(site.tabs.isEmpty && heard.drawnFrom.isEmpty && screen.looked == nil && heard.said.contains("the gate shuts") && heard.said.contains("home picks"), "\(list.map(\.text)): \(heard.said)")
        }
        let site = Site(), heard = Heard(), screen = try Self.screen(site, heard)
        site.hasTabs = false
        _ = try await screen.screenshot()
        #expect(screen.read?.path == "/" && screen.looked?.end == .failed && screen.looked?.steps == 0 && heard.said.contains("home picks") && screen.chosenToGoOn == 3)
    }

    @Test("A page with nothing on it for the agent is never drawn, and home goes on at once: only a button, only what it can't read, a question the brief doesn't settle, a password, no such page, or one from another site")
    func nothingThere() async throws {
        let button = SentPageTests.button("Continue", form: 0), times = ["09:00", "10:00"].map { time in Self.link("Next", to: "/t/\(time)", group: 1) { $0.when = "2026-12-28T\(time)" } }
        let password = PageElement(kind: .field(.text), text: "Password", hint: .password, value: .text(""), structure: PageStructure(control: "password", form: 0))
        let pages: [([PageElement]?, LookedAt.End)] = [
            ([Self.heading, button], .nothing), ([Self.heading, SentPageTests.field("Corvanne", form: 0), button], .nothing),
            ([Self.heading, Self.link("Next", to: "/"), Self.link("Review", to: "/x") { $0.landmark = true }, button], .nothing),
            ([Self.heading] + times, .asks), ([Self.heading, password, button], .asks), (nil, .failed),
        ]
        for (page, end) in pages {
            let site = Site(), heard = Heard(), screen = try Self.screen(site, heard)
            site.pages["/b"] = page
            _ = try await screen.screenshot()
            #expect(screen.read?.path == "/" && screen.drawn.count == 1 && screen.looked?.end == end && screen.looked?.pictures == [] && site.tabs.allSatisfy(\.isClosed) && site.tabs.count == 1 && screen.chosenToGoOn == 3, "\(end), \(String(describing: screen.looked)): \(heard.said)")
        }
        let site = Site(), screen = try Self.screen(site)
        site.leadsTo = "http://other.test"
        _ = try await screen.screenshot()
        #expect(screen.read?.path == "/" && screen.drawn.count == 1 && site.tabs[0].isClosed)
    }

    @Test("The agent goes on by a link that only leads on, each page read by its address; one that may do more, a page that doesn't open and a form's Return end the look, and nothing is pressed")
    func goesOn() async throws {
        let start = [Self.heading, Self.link("Next", to: "/b/form"), Self.link("Review", to: "/b?add=1"), Self.link("Confirm", to: "/gone"), Self.link("Number", to: "#more"), SentPageTests.field("Reference", form: 0)]
        func shown() async throws -> (Site, OutlineScreen) {
            let site = Site(), screen = try Self.screen(site)
            site.pages["/b"] = start
            site.pages["/b/form"] = Self.page
            _ = try await screen.screenshot()
            return (site, screen)
        }
        let (site, screen) = try await shown()
        try await SentPageTests.click("Number", screen)
        #expect(screen.read?.path == "/b" && site.tabs[0].opened == ["/b"])
        try await Self.type("7", in: "Reference", screen)
        try await SentPageTests.click("Next", screen)
        #expect(screen.read?.path == "/b/form" && site.tabs[0].opened == ["/b", "/b/form"])
        try await SentPageTests.click("Next", screen)
        try await SentPageTests.click("Continue", screen)
        #expect(screen.looked?.end == .sends && screen.looked?.pages == 2 && screen.looked?.answers.map(\.page) == [0, 1])
        for (words, end) in [("Review", LookedAt.End.leads), ("Confirm", .failed)] {
            let (site, screen) = try await shown()
            try await SentPageTests.click(words, screen)
            #expect(screen.read?.path == "/" && screen.looked?.end == end && site.done.isEmpty && site.tabs[0].isClosed, "\(words)")
        }
        let (elsewhere, away) = try await shown()
        elsewhere.leadsTo = "http://other.test"
        try await SentPageTests.click("Next", away)
        #expect(away.read?.path == "/" && away.looked?.end == .asks && away.looked?.pages == 1)
        let (_, typed) = try await shown()
        try await Self.type("7", in: "Reference", typed)
        try await typed.act(.key(combination: "Return"))
        #expect(typed.read?.path == "/" && typed.looked?.end == .sends && typed.looked?.answers.count == 1)
    }

    @Test("The keys do on the page looked at what they do in a browser: Tab goes to the next, Space chooses and ticks, an arrow goes to the next answer, BackSpace takes a letter")
    func keys() async throws {
        let site = Site(), screen = try Self.screen(site)
        site.pages["/b"] = [Self.heading, PageElement(kind: .checkbox, text: "Confirm", value: .checked(false), structure: PageStructure(control: "checkbox", form: 0)), Self.option("Next"), Self.option("Review"), SentPageTests.field("Reference", form: 0)]
        func press(_ key: String) async throws { try await screen.act(.key(combination: key)) }
        func values() -> [PageElement.Value] { screen.read!.elements.dropFirst().map(\.value) }
        _ = try await screen.screenshot()
        for key in ["Tab", "space"] { try await press(key) }
        #expect(values()[0] == .checked(true))
        try await press("space")
        #expect(values()[0] == .checked(false))
        for key in ["Tab", "space"] { try await press(key) }
        #expect(values()[1...2] == [.selected(true), .selected(false)])
        try await press("Down")
        #expect(values()[1...2] == [.selected(false), .selected(true)])
        try await press("Tab")
        try await screen.act(.type(text: "12"))
        try await press("BackSpace")
        #expect(values()[3] == .text("1"))
        // A browser's box for a number takes nothing else.
        for (typed, held) in [("a dozen", ""), ("12", "12")] { #expect(try await Self.number(typed) == held) }
        for key in ["shift+Tab", "Up"] { try await press(key) }
        #expect(values()[1...2] == [.selected(true), .selected(false)] && screen.looked?.end == .failed && site.done.isEmpty)
    }

    @Test("Whether the drawn one was the pick is read off the list alone: where home leaves the list to its agent, a page further on that has a link chosen says nothing of it")
    func isThePick() async throws {
        let site = Site([Self.heading, Self.link("Appointment", to: "/a", group: 0), Self.link("Reference", to: "/b", group: 0)]), screen = try Self.screen(site, home: nil)
        _ = try await screen.screenshot()
        try await SentPageTests.click("Continue", screen)
        #expect(screen.read?.path == "/" && screen.chosenToGoOn == nil)
        site.pages["/b"] = Self.list
        screen.handlers?.deciders.pick = { _ in OutlineHandlers.Pick(index: 2, by: .localLayer) }
        try await SentPageTests.click("Reference", screen)
        #expect(screen.read?.path == "/b" && screen.chosenToGoOn == 3 && screen.looked != nil && screen.looked?.isThePick == nil)
    }

    @Test("Where the site's last page came up on it, its tab is closed and that's how it ended, still shown or not, and nobody goes on from the list; a tab that doesn't close is told of")
    func lastPage() async throws {
        for (isShown, closes) in [(true, true), (false, true), (true, false)] {
            let site = Site(), heard = Heard(), screen = try Self.screen(site, heard)
            if !isShown { site.pages["/b"] = [Self.heading] }
            site.closes = closes
            _ = try await screen.screenshot()
            let before = heard.said
            await screen.lastPageCame()
            #expect(screen.looked?.end == .last && screen.looked?.isLeftOpen == !closes && site.tabs.map(\.isClosed) == [closes] && site.done.isEmpty)
            #expect(heard.said == before + (isShown ? ["the gate shuts"] : []), "\(heard.said)")
        }
        let screen = try Self.screen(Site())
        await screen.lastPageCame()
        #expect(screen.looked == nil)
    }

    static func number(_ typed: String) async throws -> String? {
        let site = Site(), screen = try screen(site)
        site.pages["/b"] = [heading, PageElement(kind: .field(.number), text: "Number", value: .text(""), structure: PageStructure(control: "number", form: 0))]
        _ = try await screen.screenshot()
        try await type(typed, in: "Number", screen)
        guard case .text(let words)? = screen.read?.elements[1].value else { return nil }
        return words
    }

    @Test("Where the agent ends its turn on it, the run is at the list again, with what it had filled in kept; where there's no such page, nothing changes")
    func endsItsTurn() async throws {
        let site = Site(), heard = Heard(), screen = try Self.screen(site, heard)
        #expect(try await !screen.leavesTheLook(.turn) && screen.drawn.isEmpty)
        _ = try await screen.screenshot()
        try await SentPageTests.click("Next", screen)
        #expect(try await screen.leavesTheLook(.turn))
        #expect(screen.read?.path == "/" && screen.looked?.end == .turn && screen.looked?.answers.count == 1 && site.tabs[0].isClosed && heard.said.last == "home picks" && screen.chosenToGoOn == 3)
        #expect(try await !screen.leavesTheLook(.turn))
    }

    @Test("What the brief settles there is filled in and marked as on any page, and isn't counted as the agent's; what it can't be left to answer isn't its own to press")
    func settledThere() async throws {
        let site = Site(), screen = try Self.screen(site), deciders = try #require(screen.handlers?.deciders.looks)
        site.pages["/b"] = [Self.heading, Self.option("Sabran", 5), Self.option("Corvanne", 5), Self.option("Next", 6), Self.option("Review", 6), SentPageTests.button("Continue", form: 0)]
        screen.handlers?.deciders.looks = { addresses in
            var its = deciders(addresses)
            its?.deciders.pick = { choice in choice.options.firstIndex(of: "Corvanne").map { OutlineHandlers.Pick(index: $0, by: .localLayer) } }
            return its
        }
        _ = try await screen.screenshot()
        #expect(screen.read?.elements.map(\.handled) == [nil, .handledElsewhere, .chosenByThreshold, nil, nil, nil] && screen.read?.elements[2].value == .selected(true))
        try await SentPageTests.click("Review", screen)
        try await SentPageTests.click("Continue", screen)
        #expect(screen.looked?.answers.map(\.said) == [.option("Review")] && site.done.isEmpty)
        #expect(screen.handlers?.entered.contains { $0.shown == "Corvanne" } == false, "the run's own handlers know nothing of it")
    }
}
