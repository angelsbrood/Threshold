import Foundation
import Loop
import Outline
@testable import Outlined
import Testing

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

    static func field(_ text: String, _ control: String, autocomplete: [String] = [], form: Int? = 0, required: Bool = false, kind: OutlineFieldKind = .text) -> PageElement {
        PageElement(kind: .field(kind), text: text, value: .text(""), structure: PageStructure(autocomplete: autocomplete, control: control, required: required, form: form))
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
        // A sign-in token outside a sign-in isn't a detail.
        #expect(try handlers.find(Self.page([Self.field("Name", "text", autocomplete: ["username"])])).isEmpty)
    }

    // MARK: - Choices, times and counts

    static func option(_ text: String, group: Int, when: String? = nil, kind: OutlineKind = .option) -> PageElement {
        PageElement(kind: kind, text: text, value: kind == .option ? .selected(false) : .none, structure: PageStructure(control: kind == .option ? "radio" : "", group: group, when: when))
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
        }
        func insert(_ text: String) async throws {
            calls.append("insert")
            if let focused { page.elements[focused].value = .text(text) }
        }
        func press(_ key: OutlineKey) async throws {}
        func settle() async throws -> Bool { false }
    }

    @Test("Running: the sign-in fills after its decider, once; a declined sign-in or no pick stops the run; marks go on the page")
    func running() async throws {
        final class Count { var asked = 0 }
        let count = Count()
        let handlers = try Self.handlers(deciders: .init(credential: { origin, fields in
            count.asked += 1
            #expect(origin == Self.origin && fields == [.username, .currentPassword])
            return OutlineHandlers.Credential(username: "u", password: "p")
        }))
        let site = Site(Self.page(Self.signInPage))
        let marked = try await handlers.run(on: site.page, site: site)
        #expect(site.calls == ["focus 1", "insert", "focus 2", "insert"])
        #expect(marked.elements[1].handled == .filledByThreshold && marked.elements[2].handled == .filledByThreshold && marked.elements[3].handled == nil)
        #expect(handlers.fired == [OutlineHandlers.Firing(kind: .signIn, elements: 2, decidedBy: .person, disclosure: .signIn)])
        // Read again, the page isn't asked again.
        _ = try await handlers.run(on: site.page, site: site)
        #expect(count.asked == 1 && site.calls.count == 4)

        let declined = try Self.handlers(deciders: .init(credential: { _, _ in nil }))
        await #expect(throws: OutlineHandlers.Stop(description: "the sign-in was declined")) {
            try await declined.run(on: Self.page(Self.signInPage), site: Site(Self.page(Self.signInPage)))
        }
        let choice = [Self.option("Ferrowyn review", group: 0), Self.option("Quillon visit", group: 0)]
        await #expect(throws: OutlineHandlers.Stop(description: "nothing picked a choice the agent can't read")) {
            try await Self.handlers().run(on: Self.page(choice), site: Site(Self.page(choice)))
        }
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
