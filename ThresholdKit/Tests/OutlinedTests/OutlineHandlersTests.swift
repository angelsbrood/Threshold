import Foundation
import Loop
import Outline
@testable import Outlined
import Testing

/// A page that keeps no boxes of its own for a day takes one as it takes words.
extension OutlineSite {
    func set(_ value: String, in element: Int) async throws -> Bool {
        try await focus(element)
        try await insert(value)
        return true
    }
}

/// Milestone 8, C3: each handler fires on its structure and nowhere else, and each mutation of
/// that structure is caught: it stops the run, or leaves the element to the agent.
@MainActor
struct OutlineHandlersTests {
    static let origin = "http://portal.test"

    static func list() throws -> WordList {
        try WordList(id: .probe, text: "sign\nin\nemail\npassword\ncode\nnext\nchoose\nreason\ntime\nnote\nfile\ntickets\nname\nbook\n")
    }

    static func handlers(signIn: String? = origin, deciders: OutlineHandlers.Deciders = .init()) throws -> OutlineHandlers {
        OutlineHandlers(list: try list(), signInOrigin: signIn, deciders: deciders)
    }

    static func field(_ text: String, _ control: String, autocomplete: [String] = [], form: Int? = 0, posts: Bool = true, required: Bool = false, kind: OutlineFieldKind = .text) -> PageElement {
        PageElement(kind: .field(kind), text: text, value: .text(""),
                    structure: PageStructure(autocomplete: autocomplete, control: control, required: required, form: form, posts: form != nil && posts))
    }

    static var signInPage: [PageElement] {
        [PageElement(kind: .heading(level: 1), text: "Sign in"),
         field("Email", "email", autocomplete: ["username"]),
         field("Password", "password", autocomplete: ["current-password"]),
         PageElement(kind: .button, text: "Sign in")]
    }

    static func page(_ elements: [PageElement], origin: String = origin, path: String = "/") -> PageRead {
        PageRead(origin: origin, path: path, elements: elements)
    }

    static func kinds(_ found: [OutlineHandlers.Found]) -> [OutlineHandlers.Kind] { found.map(\.kind) }

    // MARK: - The sign-in

    @Test("The sign-in fires on a username and a current password in one form on its own origin, and nowhere else")
    func signIn() throws {
        let handlers = try Self.handlers()
        let found = try handlers.find(Self.page(Self.signInPage))
        #expect(found == [OutlineHandlers.Found(kind: .signIn, elements: [1, 2], options: [])])
        // A lone one-time code on the origin is the sign-in's too.
        #expect(Self.kinds(try handlers.find(Self.page([Self.field("Code", "text", autocomplete: ["one-time-code"])]))) == [.signIn])
        // Mutations: on another origin, as a new password, beside another field, or with no
        // sign-in in the vault, the password stops the run.
        #expect(throws: OutlineHandlers.Stop(description: "a password field off the sign-in's own page")) {
            try handlers.find(Self.page(Self.signInPage, origin: "http://elsewhere.test"))
        }
        #expect(throws: OutlineHandlers.Stop(description: "a password field off the sign-in's own page")) {
            try Self.handlers(signIn: nil).find(Self.page(Self.signInPage))
        }
        var renewed = Self.signInPage
        renewed[2].structure.autocomplete = ["new-password"]
        #expect(throws: OutlineHandlers.Stop(description: "a new-password field")) { try handlers.find(Self.page(renewed)) }
        let beside = Self.signInPage + [Self.field("Name", "text", autocomplete: ["name"])]
        #expect(throws: OutlineHandlers.Stop(description: "a password field beside other fields")) { try handlers.find(Self.page(beside)) }
        // A one-time code off the origin isn't the sign-in's: left to the general rule.
        #expect(try handlers.find(Self.page([Self.field("Code", "text", autocomplete: ["one-time-code"])], origin: "http://elsewhere.test")).isEmpty)
    }

    // MARK: - The handoff's fields

    @Test("A note box, a file field and the person's details are the handoff's, marked and not filled on the outline")
    func handoffFields() throws {
        let handlers = try Self.handlers()
        let found = try handlers.find(Self.page([Self.field("Note", "textarea"), Self.field("File", "file", kind: .file),
                                                 Self.field("Name", "text", autocomplete: ["name"]), Self.field("Next", "text")]))
        #expect(Self.kinds(found) == [.note, .attachment, .details])
        // A field with no token, readable, is the agent's.
        #expect(!found.contains { $0.elements.contains(3) })
        // A sign-in token outside a sign-in isn't a detail: beside another field it's no first step
        // of one either (`SignInShapesTests`).
        #expect(try handlers.find(Self.page([Self.field("Name", "text", autocomplete: ["username"]), Self.field("Next", "text")])).isEmpty)
    }

    @Test("Running: each handoff field is reported once, a detail with its token, a read-again page not again; nothing is filled on the outline (C6, the planner's (c))")
    func handoffReported() async throws {
        final class Told { var kinds: [String] = [] }
        let told = Told()
        let handlers = try Self.handlers(deciders: .init(handedOff: { kind, field in told.kinds.append("\(kind.rawValue) \(field?.rawValue ?? "-")") }))
        let page = Self.page([Self.field("Note", "textarea"), Self.field("File", "file", kind: .file), Self.field("Phone", "tel", autocomplete: ["tel"]),
                              Self.field("Born", "text", autocomplete: ["bday"])])
        let site = Site(page)
        let after = try await handlers.run(on: page, site: site)
        #expect(told.kinds == ["note -", "attachment -", "details tel", "details bday"])
        #expect(site.calls.isEmpty && after.elements.allSatisfy { $0.handled == .filledByThreshold })
        _ = try await handlers.run(on: page, site: site)
        #expect(told.kinds.count == 4)
    }

    /// A select and its options as the page reader gives them: the menu a field with the select's
    /// group, each option an option in it.
    static func menu(_ label: String, autocomplete: [String] = [], group: Int, options: [String]) -> [PageElement] {
        [PageElement(kind: .field(.choice), text: label, value: .text(""), structure: PageStructure(autocomplete: autocomplete, control: "select", form: 0, group: group))]
            + options.map { PageElement(kind: .option, text: $0, value: .selected(false), depth: 1, structure: PageStructure(group: group)) }
    }

    @Test("A menu of the person's details takes its options with it to the handoff: no choice is left of them, and a menu with no detail's token stays a choice (milestone 9, C3)")
    func detailsMenuTakesItsOptions() async throws {
        let handlers = try Self.handlers()
        // None of the countries' words is on the list: alone, they'd be a choice no one could make.
        let country = Self.menu("Country", autocomplete: ["country"], group: 7, options: ["Aldovia", "Brennmark", "Corvanne"])
        let found = try handlers.find(Self.page(country))
        #expect(Self.kinds(found) == [.details])
        #expect(found.first?.elements == [0] && found.first?.options == [1, 2, 3])

        // Running it: the menu and its options are the handoff's, marked, and nothing is chosen
        // on the outline.
        final class Told { var kinds: [String] = [] }
        let told = Told()
        let running = try Self.handlers(deciders: .init(handedOff: { kind, field in told.kinds.append("\(kind.rawValue) \(field?.rawValue ?? "-")") }))
        let page = Self.page(country)
        let site = Site(page)
        let after = try await running.run(on: page, site: site)
        #expect(told.kinds == ["details country"])
        #expect(site.calls.isEmpty && after.elements.allSatisfy { $0.handled == .filledByThreshold })

        // A menu with no detail's token, the same options: still a choice no one could make.
        #expect(Self.kinds(try handlers.find(Self.page(Self.menu("Pick one", group: 7, options: ["Aldovia", "Brennmark", "Corvanne"])))) == [.choice])
        // Another group beside the country menu isn't taken with it.
        let beside = country + Self.menu("Pick one", group: 8, options: ["Aldovia", "Brennmark"])
        #expect(Self.kinds(try handlers.find(Self.page(beside))) == [.details, .choice])
    }

    // MARK: - Choices, times and counts

    static func option(_ text: String, group: Int, when: String? = nil, kind: OutlineKind = .option, required: Bool = false, selected: Bool = false) -> PageElement {
        PageElement(kind: kind, text: text, value: kind == .option ? .selected(selected) : .none,
                    structure: PageStructure(control: kind == .option ? "radio" : "", required: required, group: group, when: when))
    }

    @Test("A choice fires on a group with an option the agent can't read; a readable group is the agent's")
    func choice() throws {
        let handlers = try Self.handlers()
        let unreadable = [PageElement(kind: .heading(level: 2), text: "Choose a reason"), Self.option("Ferrowyn review", group: 0), Self.option("Next", group: 0)]
        #expect(try handlers.find(Self.page(unreadable)) == [OutlineHandlers.Found(kind: .choice, elements: [], options: [1, 2])])
        // Mutation: every option readable, so nothing fires.
        let readable = [Self.option("Next", group: 0), Self.option("Book", group: 0)]
        #expect(try handlers.find(Self.page(readable)).isEmpty)
        // A list of links the agent can't read is a choice; one link alone isn't a group.
        let links = [Self.option("Dr Quillon", group: 1, kind: .link), Self.option("Dr Sabran", group: 1, kind: .link)]
        #expect(Self.kinds(try handlers.find(Self.page(links))) == [.choice])
        #expect(try handlers.find(Self.page([Self.option("Dr Quillon", group: 1, kind: .link)])).isEmpty)
    }

    @Test("A time fires on a date or time field, or a group whose options all state one; a count on whole numbers")
    func timesAndCounts() throws {
        let handlers = try Self.handlers()
        let slots = [Self.option("9:30", group: 0, when: "2026-12-16T09:30", kind: .link), Self.option("14:00", group: 0, when: "2026-12-16T14:00", kind: .link)]
        #expect(Self.kinds(try handlers.find(Self.page(slots))) == [.dateAndTime])
        #expect(Self.kinds(try handlers.find(Self.page([Self.field("Time", "date", kind: .date)]))) == [.dateAndTime])
        // Mutation: one slot that states no time makes the group a choice, not a time's.
        var mixed = slots
        mixed[1].structure.when = nil
        mixed[1].text = "Quillon"
        #expect(Self.kinds(try handlers.find(Self.page(mixed))) == [.choice])
        let counts = [Self.option("1", group: 2), Self.option("2", group: 2), Self.option("3", group: 2)]
        #expect(Self.kinds(try handlers.find(Self.page(counts))) == [.count])
    }

    // MARK: - Failing closed

    @Test("A required field the agent can't read that no handler fills stops the run; an optional one is left")
    func failClosed() throws {
        let handlers = try Self.handlers()
        #expect(throws: OutlineHandlers.Stop(description: "outlineUnfilled: 1 required field the agent can't read and no handler fills")) {
            try handlers.find(Self.page([Self.field("Ferrowyn number", "text", required: true)]))
        }
        #expect(try handlers.find(Self.page([Self.field("Ferrowyn number", "text")])).isEmpty)
        // A required field the agent can read is the agent's.
        #expect(try handlers.find(Self.page([Self.field("Name", "text", required: true)])).isEmpty)
    }

    // MARK: - Running

    final class Site: OutlineSite {
        var page: PageRead
        var calls: [String] = []
        /// The page Return goes on to, as a form's submit does; nil: it stays.
        var next: PageRead?

        init(_ page: PageRead) { self.page = page }
        func read() async throws -> PageRead { page }
        func click(_ element: Int) async throws {
            calls.append("click \(element)")
            page.elements[element].value = .selected(true)
        }
        private var focused: Int?
        func focus(_ element: Int) async throws {
            calls.append("focus \(element)")
            focused = element
            for index in page.elements.indices { page.elements[index].focused = index == element }
        }
        func insert(_ text: String) async throws {
            calls.append("insert")
            if let focused { page.elements[focused].value = .text(text) }
        }
        func press(_ key: OutlineKey) async throws {
            calls.append("press \(key.rawValue)")
            if key == .returnKey, let next { page = next }
        }
        func settle() async throws -> Bool { false }
    }

    @Test("Running: the sign-in fills after its decider and Threshold submits it, once, its next page's handlers running before the agent sees it; a declined sign-in or no pick stops the run; marks go on the page")
    func running() async throws {
        final class Count { var asked = 0 }
        let count = Count()
        let handlers = try Self.handlers(deciders: .init(credential: { origin, fields in
            count.asked += 1
            #expect(origin == Self.origin && fields == [.username, .currentPassword])
            return OutlineHandlers.Credential(username: "u", password: "p")
        }))
        let site = Site(Self.page(Self.signInPage))
        // Signed in, the site goes on to its next page, whose own handler runs there (a reason
        // the agent can't read, decided by the local layer).
        let reasons = [Self.option("Ferrowyn review", group: 0), Self.option("Quillon visit", group: 0)]
        site.next = Self.page(reasons, path: "/home")
        let deciding = try Self.handlers(deciders: .init(credential: handlers.deciders.credential, pick: { _ in OutlineHandlers.Pick(index: 0, by: .localLayer) }))
        let after = try await deciding.run(on: site.page, site: site)
        #expect(site.calls == ["focus 1", "insert", "focus 2", "insert", "press Return", "click 0"])
        #expect(after.path == "/home" && after.elements.map(\.handled) == [.chosenByThreshold, .handledElsewhere])
        #expect(deciding.fired.map(\.kind) == [.signIn, .choice] && deciding.fired[0] == OutlineHandlers.Firing(kind: .signIn, elements: 2, decidedBy: .person, disclosure: .signIn))
        // A refused sign-in brings the same page back: it's marked, and not asked again.
        let refused = Site(Self.page(Self.signInPage))
        let marked = try await handlers.run(on: refused.page, site: refused)
        #expect(refused.calls == ["focus 1", "insert", "focus 2", "insert", "press Return"])
        #expect(marked.elements[1].handled == .filledByThreshold && marked.elements[2].handled == .filledByThreshold && marked.elements[3].handled == nil)
        #expect(handlers.fired == [OutlineHandlers.Firing(kind: .signIn, elements: 2, decidedBy: .person, disclosure: .signIn)])
        // Read again, the page isn't asked again.
        _ = try await handlers.run(on: refused.page, site: refused)
        #expect(count.asked == 2 && refused.calls.count == 5)

        let declined = try Self.handlers(deciders: .init(credential: { _, _ in nil }))
        await #expect(throws: OutlineHandlers.Stop(description: "the sign-in was declined")) {
            try await declined.run(on: Self.page(Self.signInPage), site: Site(Self.page(Self.signInPage)))
        }
        let choice = [Self.option("Ferrowyn review", group: 0, required: true), Self.option("Quillon visit", group: 0, required: true)]
        await #expect(throws: OutlineHandlers.Stop(description: "nothing picked a choice the agent can't read")) {
            try await Self.handlers().run(on: Self.page(choice), site: Site(Self.page(choice)))
        }
    }

    @Test("Nothing decided and nothing picked (milestone 9, C3): the site's option stays and an optional control is left, no one asked and nothing clicked; a required one with nothing set stops; after pairing, the site's option doesn't stand")
    func keepsThePage() async throws {
        final class Asked { var choices: [OutlineHandlers.Choice] = [] }
        let asked = Asked()
        let nothing = OutlineHandlers.Deciders(pick: { choice in asked.choices.append(choice); return nil }, offered: { _ in .unchecked })
        // The site set the second: it stays, marked, with nothing clicked, and the pick was told so.
        let preset = [Self.option("Ferrowyn review", group: 0, required: true), Self.option("Quillon visit", group: 0, required: true, selected: true)]
        let handlers = try Self.handlers(deciders: nothing)
        let site = Site(Self.page(preset))
        let kept = try await handlers.run(on: site.page, site: site)
        #expect(site.calls.isEmpty && kept.elements.map(\.handled) == [.handledElsewhere, .chosenByThreshold])
        #expect(handlers.fired.map(\.decidedBy) == [.site] && asked.choices.first?.preset == 1 && asked.choices.first?.keepsThePage == true)
        // Read again, it isn't asked again.
        _ = try await handlers.run(on: site.page, site: site)
        #expect(asked.choices.count == 1)
        // Optional, nothing set: left as it is.
        let optional = [Self.option("Ferrowyn review", group: 0), Self.option("Quillon visit", group: 0)]
        let left = try await Self.handlers(deciders: nothing).run(on: Self.page(optional), site: Site(Self.page(optional)))
        #expect(left.elements.allSatisfy { $0.handled == .handledElsewhere })
        // Required, nothing set: the run stops, as before.
        let required = [Self.option("Ferrowyn review", group: 0, required: true), Self.option("Quillon visit", group: 0, required: true)]
        await #expect(throws: OutlineHandlers.Stop(description: "nothing picked a choice the agent can't read")) {
            try await Self.handlers(deciders: nothing).run(on: Self.page(required), site: Site(Self.page(required)))
        }
        // Mutation: something decided pairs with it and the check narrowed it; nothing picks: the
        // site's option doesn't stand, and the run stops.
        let paired = OutlineHandlers.Deciders(pick: { _ in nil }, offered: { _ in .narrowed([0, 1]) })
        await #expect(throws: OutlineHandlers.Stop(description: "nothing picked a choice the agent can't read")) {
            try await Self.handlers(deciders: paired).run(on: Self.page(preset), site: Site(Self.page(preset)))
        }
        // Links need a pick to go on: never left.
        let links = [Self.option("Ferrowyn review", group: 0, kind: .link), Self.option("Quillon visit", group: 0, kind: .link)]
        await #expect(throws: OutlineHandlers.Stop(description: "nothing picked a choice the agent can't read")) {
            try await Self.handlers(deciders: nothing).run(on: Self.page(links), site: Site(Self.page(links)))
        }
    }

    @Test("A free field nothing decides (milestone 9, C3): a value the site set stays, an optional empty one is left; a required empty one stops")
    func freeFieldKeepsThePage() async throws {
        func number(_ value: String, required: Bool) -> [PageElement] {
            [PageElement(kind: .field(.number), text: "Quillon", value: .text(value), structure: PageStructure(control: "number", required: required, form: 0))]
        }
        let none = OutlineHandlers.Deciders(value: { _, _, _ in nil })
        let set = number("1", required: true)
        let handlers = try Self.handlers(deciders: none)
        let site = Site(Self.page(set))
        let kept = try await handlers.run(on: site.page, site: site)
        #expect(site.calls.isEmpty && kept.elements[0].handled == .handledElsewhere && handlers.fired.map(\.decidedBy) == [.site])
        let again = try await handlers.run(on: site.page, site: site)
        #expect(again.elements[0].handled == .handledElsewhere && handlers.fired.count == 1)
        let empty = number("", required: false)
        #expect(try await Self.handlers(deciders: none).run(on: Self.page(empty), site: Site(Self.page(empty))).elements[0].handled == .handledElsewhere)
        // Mutation: required and empty.
        let needed = number("", required: true)
        await #expect(throws: OutlineHandlers.Stop(description: "nothing decided a count the agent can't fill", missing: .count)) {
            try await Self.handlers(deciders: none).run(on: Self.page(needed), site: Site(Self.page(needed)))
        }
        // A day and a time of day are said apart from a number.
        for kind in [OutlineFieldKind.date, .time] {
            let day = [PageElement(kind: .field(kind), text: "Quillon", value: .text(""), structure: PageStructure(control: "\(kind)", required: true, form: 0))]
            await #expect(throws: OutlineHandlers.Stop(description: "nothing decided a date or time the agent can't fill", missing: .dateAndTime)) {
                try await Self.handlers(deciders: none).run(on: Self.page(day), site: Site(Self.page(day)))
            }
        }
    }

    @Test("Where the run may leave a box open (milestone 9), one the site requires and nothing settles stays empty, asked about once and not the agent's, and the run goes on; whatever is in it later stands; links, a box the site set, one it doesn't require and the person's no end it as before")
    func leavesOpen() async throws {
        final class Asked { var count = 0, saidNo = false }
        let asked = Asked()
        func deciders(_ offered: OutlineHandlers.Offered = .unchecked) -> OutlineHandlers.Deciders {
            var made = OutlineHandlers.Deciders(pick: { _ in asked.count += 1; return nil }, value: { _, _, _ in asked.count += 1; return nil }, offered: { _ in offered })
            made.leavesOpen = { !asked.saidNo }
            return made
        }
        let number = PageElement(kind: .field(.number), text: "Quillon", value: .text(""), structure: PageStructure(control: "number", required: true, form: 0))
        let reasons = [Self.option("Ferrowyn review", group: 0, required: true), Self.option("Quillon visit", group: 0, required: true)]
        let send = PageElement(kind: .button, text: "Book")
        let handlers = try Self.handlers(deciders: deciders()), site = Site(Self.page([number] + reasons + [send]))
        for _ in 0..<2 {
            let left = try await handlers.run(on: site.page, site: site)
            #expect(left.elements.map(\.handled) == [.handledElsewhere, .handledElsewhere, .handledElsewhere, nil], "the form's button stays the agent's")
        }
        #expect(site.calls.isEmpty && asked.count == 2 && handlers.fired.isEmpty && handlers.leftOpen == [.choice, .count])
        // Its groups are looked at before its free boxes, wherever each stands on the page.
        #expect(handlers.notSettled == OutlineHandlers.Stop(description: "nothing picked a choice the agent can't read"))
        // Answered since, by a hand that isn't the agent's: both stand, as the page holds them.
        (site.page.elements[0].value, site.page.elements[2].value) = (.text("3"), .selected(true))
        #expect(try await handlers.run(on: site.page, site: site).elements.map(\.handled) == [.handledElsewhere, .handledElsewhere, .chosenByThreshold, nil])
        #expect(site.calls.isEmpty && handlers.notSettled == nil && handlers.leftOpen.count == 2)
        // On a page with none, the run doesn't end for the one before it.
        let gone = try Self.handlers(deciders: deciders())
        _ = try await gone.run(on: Self.page([number]), site: Site(Self.page([number])))
        _ = try await gone.run(on: Self.page([send], path: "/next"), site: Site(Self.page([send], path: "/next")))
        #expect(gone.notSettled == nil)

        // Mutations. Links need a pick to go on; one the site set would go as it is; one it doesn't
        // require could go empty, though something decided is about it; and the person's no is a no.
        let links = [Self.option("Ferrowyn review", group: 0, kind: .link, required: true), Self.option("Quillon visit", group: 0, kind: .link, required: true)]
        let set = [reasons[0], Self.option("Quillon visit", group: 0, required: true, selected: true)]
        let optional = [Self.option("Ferrowyn review", group: 0), Self.option("Quillon visit", group: 0)]
        for (page, offered) in [(links, OutlineHandlers.Offered.unchecked), (set, .narrowed([0, 1])), (optional, .narrowed([0, 1]))] {
            await #expect(throws: OutlineHandlers.Stop(description: "nothing picked a choice the agent can't read")) {
                try await Self.handlers(deciders: deciders(offered)).run(on: Self.page(page), site: Site(Self.page(page)))
            }
        }
        asked.saidNo = true
        await #expect(throws: OutlineHandlers.Stop.self) { try await Self.handlers(deciders: deciders()).run(on: Self.page(reasons), site: Site(Self.page(reasons))) }
        // Nothing the page offers fits what was decided: never left open.
        asked.saidNo = false
        await #expect(throws: OutlineHandlers.nothingFits(": Reason")) {
            try await Self.handlers(deciders: deciders(.none("Reason"))).run(on: Self.page(reasons), site: Site(Self.page(reasons)))
        }
    }

    @Test("A choice's question is the page's own for it, a legend (C6: \"How many\"), else the heading above it")
    func question() async throws {
        final class Asked { var headings: [String] = [] }
        let asked = Asked()
        let handlers = try Self.handlers(deciders: .init(pick: { choice in
            asked.headings.append(choice.heading)
            return OutlineHandlers.Pick(index: 1, by: .localLayer)
        }))
        var counts = (1...3).map { Self.option("\($0)", group: 0) }
        for index in counts.indices { counts[index].structure.legend = "How many" }
        let film = [PageElement(kind: .heading(level: 1), text: "Ferrowyn Lights")]
        _ = try await handlers.run(on: Self.page(film + counts), site: Site(Self.page(film + counts)))
        let plain = (1...3).map { Self.option("\($0)", group: 0) }
        _ = try await handlers.run(on: Self.page(film + plain, path: "/other"), site: Site(Self.page(film + plain, path: "/other")))
        #expect(asked.headings == ["How many", "Ferrowyn Lights"])
    }

    @Test("Running: a picked option is chosen on the page and marked, the rest handled elsewhere; the person's pick is theirs; a link is the agent's to follow")
    func picks() async throws {
        let choice = [Self.option("Ferrowyn review", group: 0), Self.option("Quillon visit", group: 0)]
        let site = Site(Self.page(choice))
        let handlers = try Self.handlers(deciders: .init(pick: { asked in
            #expect(asked.options == ["Ferrowyn review", "Quillon visit"] && asked.kind == .choice)
            return OutlineHandlers.Pick(index: 1, by: .localLayer)
        }))
        let marked = try await handlers.run(on: site.page, site: site)
        #expect(site.calls == ["click 1"])
        #expect(marked.elements.map(\.handled) == [.handledElsewhere, .chosenByThreshold])
        #expect(handlers.fired.map(\.decidedBy) == [.localLayer] && handlers.fired.map(\.disclosure) == [.draft])

        let links = [Self.option("Dr Quillon", group: 0, kind: .link), Self.option("Dr Sabran", group: 0, kind: .link)]
        let linkSite = Site(Self.page(links))
        let person = try Self.handlers(deciders: .init(pick: { _ in OutlineHandlers.Pick(index: 0, by: .person) }))
        let chosen = try await person.run(on: linkSite.page, site: linkSite)
        #expect(linkSite.calls.isEmpty)
        #expect(chosen.elements.map(\.handled) == [.chosenByYou, .handledElsewhere])
        // A pick out of range is no pick.
        let wild = try Self.handlers(deciders: .init(pick: { _ in OutlineHandlers.Pick(index: 7, by: .localLayer) }))
        await #expect(throws: OutlineHandlers.Stop(description: "nothing picked a choice the agent can't read")) {
            try await wild.run(on: Self.page(choice), site: Site(Self.page(choice)))
        }
    }
}
