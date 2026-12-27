import Foundation
import Fields
import Handoff
@testable import Orchestrator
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
        /// What the page makes of words typed in a box: where they land, and as what.
        var takes: (_ words: String, _ box: Int) -> (words: String, box: Int) = { ($0, $1) }
        private var focused: Int?

        init(_ pages: [PageRead]) { self.pages = pages }
        var page: PageRead { pages[0] }
        func read() async throws -> PageRead { page }
        func click(_ element: Int) async throws { calls.append("click \(element)") }
        func focus(_ element: Int) async throws {
            calls.append("focus \(element)")
            focused = element
        }
        func insert(_ text: String) async throws {
            calls.append("insert \(text)")
            if let focused {
                let taken = takes(text, focused)
                pages[0].elements[taken.box].value = .text(taken.words)
            }
            inserted(self)
        }
        func press(_ key: OutlineKey) async throws {
            calls.append("press")
            if pages.count > 1 { pages.removeFirst() }
        }
        func settle() async throws -> Bool { true }
    }

    /// What the person was asked to release, and what they did.
    final class Asked {
        var fields: [Set<AutofillField>] = []
        var releases: [Release] = []
    }

    /// The handlers of a run whose stand-in for the iPhone refuses what the iPhone does, a name
    /// alone among it (milestone 9): the run's own sign-in, over the stub.
    static func handlers(_ asked: Asked = Asked(), waits: Duration = .seconds(30), meanwhile: @escaping @MainActor () -> Void = {}) throws -> Handlers {
        let stub = StubAuthorizer()
        let signIn = RunSignIn(origin: Base.origin, site: "Portal", choices: nil, waits: waits) { request in
            asked.fields.append(Set(request.fields))
            meanwhile()
            let release = try stub.authorizeSignIn(request, entry: RunSignIn.standIn, values: [.username: "name", .currentPassword: "pass", .oneTimeCode: "code"])
            asked.releases.append(release)
            return release
        }
        return try Base.handlers(deciders: signIn.deciding(.init()))
    }

    static let home = Base.page([PageElement(kind: .heading(level: 1), text: "Book")], path: "/home")
    static func name(_ tokens: [String] = ["username"], label: String = "Email", path: String = "/") -> PageRead {
        Base.page([Base.field(label, "email", autocomplete: tokens), PageElement(kind: .button, text: "Next")], path: path)
    }
    static func password(_ label: String = "Password", path: String = "/password") -> PageRead {
        Base.page([Base.field(label, "password", autocomplete: ["current-password"]), PageElement(kind: .button, text: "Sign in")], path: path)
    }

    @Test("Two steps: the name on the first page, the password on the next, released together and each put in its own page, at one address or two, whatever their labels",
          arguments: [("/password", "Password"), ("/", "Password"), ("/", "Email")])
    func twoSteps(second: (path: String, label: String)) async throws {
        let asked = Asked(), handlers = try Self.handlers(asked)
        let site = Steps([Self.name(), Self.password(second.label, path: second.path), Self.home])
        let after = try await handlers.run(on: site.page, site: site)
        #expect(site.calls == ["focus 0", "insert name", "press", "focus 0", "insert pass", "press"])
        #expect(handlers.signIns == [[.username], [.currentPassword]] && asked.releases.map(\.isCleared) == [true])
        #expect(asked.fields == [[.username, .currentPassword]] && after.path == "/home" && handlers.fired.map(\.kind) == [.signIn, .signIn])
    }

    @Test("Where the name and the password went is on record, by their form and field, with no name for a box that has none")
    func places() async throws {
        var name = Self.name(), password = Self.password()
        (name.elements[0].structure.action, name.elements[0].structure.name) = ("/enter", "member")
        password.elements[0].structure.action = "/enter/2"
        let handlers = try Self.handlers(Asked())
        _ = try await handlers.run(on: name, site: Steps([name, password, Self.home]))
        #expect(handlers.signInPlaces == [.field(form: "/enter", name: "member"), .field(form: "/enter/2", name: "")] && handlers.entered.isEmpty)
    }

    /// A site that fails as the name goes in, or once it has gone; or is never done with it.
    final class Failing: OutlineSite {
        enum Moment { case inserting, settling, reading, never }
        struct Gone: Error {}
        var page: PageRead
        let at: Moment
        var typed: [String] = [], sent = false
        init(_ page: PageRead, at: Moment) { (self.page, self.at) = (page, at) }
        func read() async throws -> PageRead {
            if sent, at == .reading { throw Gone() }
            return page
        }
        func click(_ element: Int) async throws {}
        private var focused = 0
        func focus(_ element: Int) async throws { focused = element }
        func insert(_ text: String) async throws {
            typed.append(text)
            if at == .inserting { throw Gone() }
            page.elements[focused].value = .text(text)
        }
        func press(_ key: OutlineKey) async throws { sent = true }
        func settle() async throws -> Bool {
            if sent, at == .settling { throw Gone() }
            if sent, at == .never { try await Task.sleep(for: .seconds(600)) }
            return true
        }
    }

    @Test("The password released with the name waits for one box on the very next page: at any other page it's cleared at once and never put in")
    func waitsForOnePage() async throws {
        let box = Base.field("Password", "password", autocomplete: ["current-password"])
        var second = box
        second.structure.form = 1
        let pages: [(what: String, page: PageRead)] = [
            ("a page with no password", Self.home), ("the name asked for again", Self.name()), ("a code", Self.code),
            ("two passwords in one form", Base.page([box, box], path: "/password")), ("two passwords in two forms", Base.page([box, second], path: "/password")),
            ("a box asking for something more", Base.page([box, Base.field("Mother's name", "text", autocomplete: ["off"]), Base.field("Reason", "text")], path: "/password")),
            ("a form that isn't certain to be posted", Self.unposted(Self.password())),
            ("another site's page", Base.page([box], origin: "http://elsewhere.test", path: "/password")),
            ("a new password", Base.page([Base.field("Password", "password", autocomplete: ["new-password"])], path: "/password")),
        ]
        for (what, page) in pages {
            let asked = Asked(), handlers = try Self.handlers(asked), site = Steps([Self.name(), page, Self.home])
            _ = try? await handlers.run(on: site.page, site: site)
            #expect(asked.releases.first?.isCleared == true && !site.calls.contains("insert pass"), "\(what): \(site.calls)")
            #expect(asked.fields.first == [.username, .currentPassword] && handlers.signIns.first == [.username], "\(what)")
        }
        // The site failed, or the page changed under the name: nothing waits past the run's stop, and
        // a name that may be on the page is told of.
        for moment in [Failing.Moment.inserting, .settling, .reading] {
            let asked = Asked(), handlers = try Self.handlers(asked), site = Failing(Self.name(), at: moment)
            await #expect(throws: Failing.Gone.self) { try await handlers.run(on: site.page, site: site) }
            #expect(asked.releases.map(\.isCleared) == [true] && site.typed == ["name"] && handlers.signIns == [[.username]], "\(moment)")
        }
        // Cancelled while the site is on its way to the next page.
        let cancelled = Asked(), kept = try Self.handlers(cancelled), slow = Failing(Self.name(), at: .never)
        let run = Task { try await kept.run(on: slow.page, site: slow) }
        for _ in 0..<500 where !slow.sent { try await Task.sleep(for: .milliseconds(10)) }
        #expect(slow.sent && cancelled.releases.map(\.isCleared) == [false], "the password waits meanwhile")
        run.cancel()
        await #expect(throws: CancellationError.self) { try await run.value }
        #expect(cancelled.releases.map(\.isCleared) == [true])
        let asked = Asked(), changed = Steps([Self.name(), Self.home]), handlers = try Self.handlers(asked) { changed.pages[0] = Self.home }
        await #expect(throws: Handlers.Stop.self) { try await handlers.run(on: Self.name(), site: changed) }
        #expect(asked.releases.map(\.isCleared) == [true] && changed.calls.isEmpty && handlers.signIns.isEmpty)
    }

    @Test("At a page that doesn't ask for it the password is gone before anything there is decided: the person may take minutes over a question")
    func goneBeforeTheNextQuestion() async throws {
        final class Seen { var gone: [Bool] = [] }
        let asked = Asked(), handlers = try Self.handlers(asked), seen = Seen()
        handlers.deciders.pick = { _ in
            seen.gone += asked.releases.map(\.isCleared)
            return nil
        }
        let site = Steps([Self.name(), Base.page([Base.option("Quillon", group: 0), Base.option("Ferrowyn", group: 0)], path: "/next")])
        _ = try await handlers.run(on: site.page, site: site)
        #expect(!seen.gone.isEmpty && seen.gone.allSatisfy(\.self))
    }

    @Test("The page after the name never comes: the password is cleared after its time, while the run still waits for the site")
    func thePageNeverComes() async throws {
        let asked = Asked(), handlers = try Self.handlers(asked, waits: .milliseconds(100)), site = Failing(Self.name(), at: .never)
        final class Ended { var run = false }
        let ended = Ended()
        let run = Task {
            defer { ended.run = true }
            return try await handlers.run(on: site.page, site: site)
        }
        for _ in 0..<500 where asked.releases.first?.isCleared != true { try await Task.sleep(for: .milliseconds(10)) }
        #expect(asked.releases.map(\.isCleared) == [true] && site.sent && !ended.run)
        run.cancel()
        await #expect(throws: CancellationError.self) { try await run.value }
        #expect(site.typed == ["name"] && asked.releases.map(\.isCleared) == [true])
    }

    @Test("A site that refuses the password and asks for the name again where the password was: the second release waits for no page once the run is done with this one")
    func refusedOnTwoPages() async throws {
        let asked = Asked(), handlers = try Self.handlers(asked)
        let site = Steps([Self.name(), Self.password(), Self.name(path: "/password"), Self.password(), Self.home])
        _ = try await handlers.run(on: site.page, site: site)
        #expect(asked.releases.map(\.isCleared) == [true, true] && asked.fields.count == 2)
        #expect(handlers.signIns == [[.username], [.currentPassword], [.username]] && site.calls.filter { $0 == "insert pass" }.count == 1)
    }

    @Test("Each box is read back before anything goes on: a page that moved the keyboard's focus, or changed what went in, ends the run with nothing sent and nothing kept")
    func readBack() async throws {
        let stop = Handlers.Stop(description: "a sign-in's box doesn't hold what Threshold put in it")
        let name = 1, password = 2
        for (what, box, takes) in [
            ("the name lands in the password's box", name, { _, _ in ("name", password) }), ("the password lands in the name's", password, { _, _ in ("pass", name) }),
            ("the password is cut short", password, { ("pas", $1) }), ("the box takes nothing", password, { ("", $1) }),
        ] as [(String, Int, (String, Int) -> (words: String, box: Int))] {
            let asked = Asked(), handlers = try Self.handlers(asked), site = Steps([Self.both, Self.home])
            site.takes = { words, at in at == box ? takes(words, at) : (words, at) }
            await #expect(throws: stop, "\(what)") { try await handlers.run(on: site.page, site: site) }
            #expect(!site.calls.contains("press") && asked.releases.map(\.isCleared) == [true] && !handlers.isSignedIn, "\(what)")
        }
        // On the second page of two, with the release that waited for it.
        let asked = Asked(), handlers = try Self.handlers(asked), site = Steps([Self.name(), Self.password(), Self.home])
        site.takes = { words, box in words == "pass" ? ("", box) : (words, box) }
        await #expect(throws: stop) { try await handlers.run(on: site.page, site: site) }
        #expect(site.calls.count { $0 == "press" } == 1 && asked.releases.map(\.isCleared) == [true])
    }

    @Test("Signed in is the site's word: only once it went on, after a password or a code, to a page that asks for neither, nor for the name")
    func signedIn() async throws {
        let newPassword = Base.page([Base.field("Quillon", "password", autocomplete: ["new-password"])], path: "/welcome")
        for (what, pages, goesOn) in [
            ("one page", [Self.both, Self.home], true), ("two pages", [Self.name(), Self.password(), Self.home], true), ("a code after them", [Self.both, Self.code, Self.home], true),
            ("refused", [Self.both, Self.both], false), ("the password refused", [Self.name(), Self.password(), Self.password()], false),
            ("refused at another address", [Self.both, Base.page(Self.both.elements, path: "/again")], false), ("back to the name, at another", [Self.both, Self.name(path: "/again")], false),
            ("the name alone", [Self.name(), Self.home], false), ("the code refused", [Self.both, Self.code, Self.code], false),
            ("a password to choose first", [Self.both, newPassword], false), ("another site", [Self.both, Base.page(Self.home.elements, origin: "http://elsewhere.test")], false),
            ("the password alone again, in a box with no mark", [Self.both, Base.page([Base.field("Quillon", "password")], path: Self.both.path)], false),
            ("the name alone again, in a box with no mark", [Self.both, Base.page([Base.field("Quillon", "text")], path: Self.both.path)], false),
        ] as [(String, [PageRead], Bool)] {
            let handlers = try Self.handlers(), site = Steps(pages)
            _ = try? await handlers.run(on: site.page, site: site)
            #expect(handlers.isSignedIn == goesOn && site.pages.count == 1, "\(what): \(site.calls)")
        }
        #expect(try !Self.handlers().isSignedIn)
        // What went in is told of whole, a page at a time.
        let handlers = try Self.handlers(), site = Steps([Self.both, Self.home])
        _ = try await handlers.run(on: site.page, site: site)
        #expect(handlers.signIns == [[.username, .currentPassword]])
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
        #expect(asked.fields.count == 1 && site.calls.count == 6)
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

    @Test("The second step's form is held to the same: the name went by the first, and the password released with it never goes in")
    func secondStepNotPosted() async throws {
        let asked = Asked(), handlers = try Self.handlers(asked), site = Steps([Self.name(), Self.unposted(Self.password()), Self.home])
        await #expect(throws: Self.notPosted) { try await handlers.run(on: site.page, site: site) }
        #expect(asked.releases.map(\.isCleared) == [true] && site.calls == ["focus 0", "insert name", "press"])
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
