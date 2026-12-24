import Foundation
import Fields
import Outline
@testable import Outlined
import Testing

/// Milestone 9 (review 5, finding 5): a sign-in in two steps, and one whose boxes the page doesn't
/// mark, with the entry the person saved for that site. Nothing else on it takes a password.
@MainActor
struct SignInShapesTests {
    typealias Handlers = OutlineHandlers
    typealias Base = OutlineHandlersTests

    /// A site that goes on to the next of `pages` at each Return.
    final class Steps: OutlineSite {
        var pages: [PageRead]
        var calls: [String] = []
        /// What the page does as words go in.
        var inserted: (Steps) -> Void = { _ in }

        init(_ pages: [PageRead]) { self.pages = pages }
        var page: PageRead { pages[0] }
        func read() async throws -> PageRead { page }
        func click(_ element: Int) async throws { calls.append("click \(element)") }
        func focus(_ element: Int) async throws { calls.append("focus \(element)") }
        func insert(_ text: String) async throws {
            calls.append("insert \(text)")
            inserted(self)
        }
        func press(_ key: OutlineKey) async throws {
            calls.append("press")
            if pages.count > 1 { pages.removeFirst() }
        }
        func settle() async throws -> Bool { true }
    }

    final class Asked { var fields: [Set<AutofillField>] = [] }

    static func handlers(_ asked: Asked = Asked(), meanwhile: @escaping @MainActor () -> Void = {}) throws -> Handlers {
        try Base.handlers(deciders: .init(credential: { _, fields in
            asked.fields.append(fields)
            meanwhile()
            return Handlers.Credential([AutofillField.username: "name", .currentPassword: "pass", .oneTimeCode: "code"].filter { fields.contains($0.key) })
        }))
    }

    static let home = Base.page([PageElement(kind: .heading(level: 1), text: "Book")], path: "/home")
    static func name(_ tokens: [String] = ["username"], label: String = "Email", path: String = "/") -> PageRead {
        Base.page([Base.field(label, "email", autocomplete: tokens), PageElement(kind: .button, text: "Next")], path: path)
    }
    static func password(_ label: String = "Password", path: String = "/password") -> PageRead {
        Base.page([Base.field(label, "password", autocomplete: ["current-password"]), PageElement(kind: .button, text: "Sign in")], path: path)
    }

    @Test("Two steps: the name on the first page, the password on the next, each released for its own page, at one address or two, whatever their labels",
          arguments: [("/password", "Password"), ("/", "Password"), ("/", "Email")])
    func twoSteps(second: (path: String, label: String)) async throws {
        let asked = Asked(), handlers = try Self.handlers(asked)
        let site = Steps([Self.name(), Self.password(second.label, path: second.path), Self.home])
        let after = try await handlers.run(on: site.page, site: site)
        #expect(site.calls == ["focus 0", "insert name", "press", "focus 0", "insert pass", "press"])
        #expect(asked.fields == [[.username], [.currentPassword]] && after.path == "/home" && handlers.fired.map(\.kind) == [.signIn, .signIn])
    }

    @Test("A name marked for a passkey too is a name")
    func passkey() async throws {
        let site = Steps([Self.name(["username", "webauthn"]), Self.password(), Self.home])
        _ = try await Self.handlers().run(on: site.page, site: site)
        #expect(site.calls.filter { $0.hasPrefix("insert") } == ["insert name", "insert pass"])
    }

    @Test("A name or password the site refuses comes back marked, and isn't put in again")
    func refused() async throws {
        let asked = Asked(), handlers = try Self.handlers(asked)
        let name = Steps([Self.name(), Self.name()])
        #expect(try await handlers.run(on: name.page, site: name).elements[0].handled == .filledByThreshold && asked.fields.count == 1)
        name.pages = [Self.password(), Self.password()]
        #expect(try await handlers.run(on: name.page, site: name).elements[0].handled == .filledByThreshold && asked.fields.count == 2)
        #expect(try await handlers.run(on: name.page, site: name).elements[0].handled == .filledByThreshold && asked.fields.count == 2)
    }

    @Test("The one unmarked box beside a password is the name, a card's number too; once signed in it isn't, and the run stops")
    func unmarked() async throws {
        for (control, kind, tokens) in [("text", OutlineFieldKind.text, []), ("text", .number, ["off"]), ("tel", .text, ["on"])] as [(String, OutlineFieldKind, [String])] {
            let page = Base.page([Base.field("Quillon", control, autocomplete: tokens, kind: kind), Base.field("Ferrowyn", "password")])
            let asked = Asked(), handlers = try Self.handlers(asked), site = Steps([page, Self.home])
            _ = try await handlers.run(on: site.page, site: site)
            #expect(site.calls == ["focus 0", "insert name", "focus 1", "insert pass", "press"] && asked.fields == [[.username, .currentPassword]])
            // A new address confirmed with the password: nothing is released.
            #expect(throws: Handlers.Stop(description: "a password field beside other fields")) { try handlers.find(Base.page(page.elements, path: "/account")) }
        }
        // Marked as something else, or no box of words, it was never the name.
        for other in [Base.field("Name", "text", autocomplete: ["name"]), Base.field("Reason", "textarea"), Base.field("Day", "date", kind: .date), Base.field("Password", "password")] {
            #expect(throws: Handlers.Stop.self) { try Self.handlers().find(Base.page([other, Base.field("Password", "password")])) }
        }
    }

    @Test("A password alone is the sign-in's only right after the name: with no name given, or once signed in, the run stops and nothing is released")
    func passwordAlone() async throws {
        let stop = Handlers.Stop(description: "a password field with no name to sign in with")
        #expect(throws: stop) { try Self.handlers().find(Self.password()) }
        // Asked again to confirm something, on another page.
        let asked = Asked(), handlers = try Self.handlers(asked), site = Steps([Self.name(), Self.password(), Self.home])
        _ = try await handlers.run(on: site.page, site: site)
        await #expect(throws: stop) { try await handlers.run(on: Self.password(path: "/confirm"), site: site) }
        #expect(asked.fields.count == 2 && site.calls.count == 6)
    }

    @Test("A name asked for alone is the sign-in's only when marked as one, alone in its form, the only one, on the sign-in's own origin, before the run has signed in")
    func nameAlone() async throws {
        func found(_ page: PageRead, _ handlers: Handlers? = nil) throws -> [Handlers.Kind] { try Base.kinds((handlers ?? Self.handlers()).find(page)) }
        #expect(try found(Self.name()) == [.signIn])
        // A newsletter's box, or an unmarked one, is no sign-in.
        #expect(try !found(Self.name(["email"])).contains(.signIn) && !found(Self.name([])).contains(.signIn))
        #expect(try !found(Base.page(Self.name().elements, origin: "http://elsewhere.test")).contains(.signIn))
        #expect(try !found(Base.page(Self.name().elements + [Base.field("Reason", "text")])).contains(.signIn))
        var two = Self.name().elements + Self.name().elements
        two[2].structure.form = 1
        #expect(try !found(Base.page(two)).contains(.signIn))
        let handlers = try Self.handlers(), site = Steps([Self.name(), Self.password(), Self.home])
        _ = try await handlers.run(on: site.page, site: site)
        #expect(try !found(Self.name(path: "/invite"), handlers).contains(.signIn))
    }

    // MARK: - How its form is sent (milestone 9)

    static let notPosted = Handlers.Stop(description: "a sign-in form that isn't certain to be posted")
    static let code = Base.page([Base.field("Code", "text", autocomplete: ["one-time-code"])], path: "/code")
    static let both = Base.page(Base.signInPage)

    /// The page with its forms no longer certain to be posted.
    static func unposted(_ page: PageRead) -> PageRead {
        var page = page
        for index in page.elements.indices { page.elements[index].structure.posts = false }
        return page
    }

    @Test("A form that isn't certain to be posted takes no part of a sign-in: the run stops, with nothing asked and nothing typed")
    func unpostedForm() async throws {
        for page in [Self.both, Self.name(), Self.code] {
            let asked = Asked(), site = Steps([Self.unposted(page), Self.home])
            await #expect(throws: Self.notPosted) { try await Self.handlers(asked).run(on: site.page, site: site) }
            #expect(asked.fields.isEmpty && site.calls.isEmpty)
            // The control: posted, it's signed in to.
            let posted = Steps([page, Self.home])
            _ = try await Self.handlers(asked).run(on: posted.page, site: posted)
            #expect(asked.fields.count == 1 && posted.calls.last == "press")
        }
    }

    @Test("The second step's form is held to the same: the name went by the first, and the password is never asked for")
    func secondStepNotPosted() async throws {
        let asked = Asked(), site = Steps([Self.name(), Self.unposted(Self.password()), Self.home])
        await #expect(throws: Self.notPosted) { try await Self.handlers(asked).run(on: site.page, site: site) }
        #expect(asked.fields == [[.username]] && site.calls == ["focus 0", "insert name", "press"])
    }

    @Test("A password in no form stops the run: nothing says how it would be sent")
    func noForm() async throws {
        for elements in [[Base.field("Password", "password", form: nil)], [Base.field("Email", "email", autocomplete: ["username"], form: nil), Base.field("Password", "password", form: nil)]] {
            let asked = Asked(), site = Steps([Base.page(elements), Self.home])
            await #expect(throws: Handlers.Stop(description: "a password field in no form")) { try await Self.handlers(asked).run(on: site.page, site: site) }
            #expect(asked.fields.isEmpty && site.calls.isEmpty)
        }
    }

    @Test("A form that stops being posted while the person decides gets nothing, and one that does as the name goes in never gets the password")
    func changedSince() async throws {
        let asked = Asked(), site = Steps([Self.both, Self.home])
        await #expect(throws: Self.notPosted) {
            try await Self.handlers(asked) { site.pages[0] = Self.unposted(Self.both) }.run(on: Self.both, site: site)
        }
        #expect(asked.fields.count == 1 && site.calls.isEmpty)

        let later = Steps([Self.both, Self.home])
        later.inserted = { $0.pages[0] = Self.unposted(Self.both) }
        await #expect(throws: Self.notPosted) { try await Self.handlers().run(on: later.page, site: later) }
        #expect(later.calls == ["focus 1", "insert name"])

        // Gone altogether, or on to another page: nothing's typed there.
        for (now, stop) in [(Base.page([PageElement(kind: .heading(level: 1), text: "Book")]), "the page changed under the sign-in"), (Self.home, "the page changed under a handler")] {
            let gone = Steps([Self.both, Self.home])
            await #expect(throws: Handlers.Stop(description: stop)) { try await Self.handlers { gone.pages[0] = now }.run(on: Self.both, site: gone) }
            #expect(gone.calls.isEmpty)
        }
    }

    @Test("A page that only moved its boxes while the person decided is signed in to, each value in its own box")
    func movedSince() async throws {
        let site = Steps([Self.both, Self.home])
        let moved = Base.page([PageElement(kind: .text, text: "Next")] + Base.signInPage)
        _ = try await Self.handlers { site.pages[0] = moved }.run(on: Self.both, site: site)
        #expect(site.calls == ["focus 2", "insert name", "focus 3", "insert pass", "press"])
    }
}
