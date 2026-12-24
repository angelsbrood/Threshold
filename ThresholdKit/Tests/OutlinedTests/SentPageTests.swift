import Envelope
import Foundation
import Loop
import Outline
@testable import Outlined
import Testing

/// Milestone 9 (review 3, findings 7 and 8): what putting a choice back must never do. A page
/// whose form went and that comes back empty takes a new entry, so sending it again would add the
/// same thing twice: nothing is put back there, and its form doesn't go again. And a number the
/// page writes its own way is still the number, so the focus stays with the agent.
@MainActor
struct SentPageTests {
    /// A shop of three pages: an item with its choices and a button that adds it, the basket it
    /// goes on to, and home. The item's page opens empty each time, or as it was with `remembers`.
    final class Shop: OutlineSite {
        var page: PageRead
        var calls: [String] = []
        /// What was sent, each time its form went.
        var sent: [[String]] = []
        var remembers = false, leaves = false
        private var navigated = false
        private var kept: [PageElement]?
        private let item: [PageElement]
        private var focused: Int?

        init(_ item: [PageElement]) {
            self.item = item
            page = PageRead(origin: "http://portal.test", path: "/item", elements: item)
        }

        func read() async throws -> PageRead {
            var page = page
            for index in page.elements.indices { page.elements[index].focused = index == focused }
            return page
        }
        func settle() async throws -> Bool { defer { navigated = false }; return navigated }
        func press(_ key: OutlineKey) async throws {
            calls.append(key.rawValue)
            if key == .returnKey, let focused, let form = page.elements[focused].structure.form { send(form) }
        }
        func insert(_ text: String) async throws { calls.append("insert") }
        func focus(_ element: Int) async throws { focused = element }
        func click(_ element: Int) async throws {
            let clicked = page.elements[element]
            calls.append("click \(clicked.text)")
            focused = element
            switch clicked.kind {
            case .option:
                for index in page.elements.indices where page.elements[index].kind == .option && page.elements[index].structure.group == clicked.structure.group {
                    page.elements[index].value = .selected(index == element)
                }
            case .link: go(clicked.structure.target ?? "/")
            case .button: if let form = clicked.structure.form { send(form) }
            default: break
            }
        }
        /// As a browser sends a form: not while a required choice of its own is open. A form with
        /// nothing to choose does its work on the page, or goes on to another with `leaves`.
        private func send(_ form: Int) {
            let options = page.elements.filter { $0.kind == .option && $0.structure.form == form }
            guard !options.isEmpty else { return leaves ? go("/basket") : () }
            let chosen = options.filter { $0.value == .selected(true) }
            guard Set(chosen.map(\.structure.group)) == Set(options.map(\.structure.group)) else { return }
            sent.append(chosen.map(\.text))
            go("/basket")
        }
        private func go(_ path: String) {
            if page.path == "/item" { kept = page.elements }
            page = PageRead(origin: page.origin, path: path, elements: path == "/item" ? (remembers ? kept ?? item : item) : [SentPageTests.link("Next", to: "/item")])
            (navigated, focused) = (true, nil)
        }
    }

    static func link(_ words: String, to target: String) -> PageElement {
        PageElement(kind: .link, text: words, structure: PageStructure(target: target))
    }
    static func button(_ words: String, form: Int?, asks: Bool = false) -> PageElement {
        PageElement(kind: .button, text: words, structure: PageStructure(form: form, asks: asks))
    }
    static func field(_ words: String, form: Int) -> PageElement {
        PageElement(kind: .field(.text), text: words, value: .text(""), structure: PageStructure(control: "text", form: form))
    }
    /// An item with a colour and a count to choose, its button, and a link home.
    static func item(asks: Bool = false) -> [PageElement] {
        let options = ReopenedPageTests.options(["Ferrowyn", "Sabran"]) + ReopenedPageTests.options(["1", "2", "3"], group: 1, legend: "Corvanne")
        return options.map { option in
            var option = option
            option.structure.asks = asks
            return option
        } + [field("Reference", form: 0), button("Continue", form: 0, asks: asks), button("Confirm", form: 1), link("Review", to: "/home")]
    }

    @MainActor final class Asked { var count = 0 }

    static func screen(_ shop: Shop, _ asked: Asked = Asked()) throws -> OutlineScreen {
        let screen = OutlineScreen(site: shop, list: try OutlineScreenTests.probeList(), origin: "http://portal.test")
        screen.handlers = try OutlineHandlersTests.handlers(deciders: .init(pick: { choice in
            asked.count += 1
            return choice.options.firstIndex { ["Sabran", "2"].contains($0) }.map { OutlineHandlers.Pick(index: $0, by: .person) }
        }))
        return screen
    }

    /// The agent's click on the page's element of those words.
    static func click(_ words: String, _ screen: OutlineScreen) async throws {
        _ = try await screen.screenshot()
        let index = try #require(screen.read?.elements.firstIndex { $0.text == words })
        let at = try OutlineScreenTests.point(screen, index)
        try await screen.act(.click(x: at.x, y: at.y, button: .left, count: 1))
    }
    static func marks(_ screen: OutlineScreen) -> [String] {
        (screen.read?.elements ?? []).filter { OutlineScreen.isChosen($0.handled) }.map(\.text)
    }
    static let refusal = Door.ActionError("what was chosen on this page was already sent from it, and sending it again could add it twice: go on from the page it led to")

    @Test("An item sent once isn't sent twice: its page opened again shows nothing chosen, nothing is put back, and its button and Return are refused, saying why; the page's other form and its links are as they were")
    func sentOnce() async throws {
        let shop = Shop(Self.item()), asked = Asked(), screen = try Self.screen(shop, asked)
        try await Self.click("Continue", screen)
        #expect(shop.sent == [["Sabran", "2"]] && shop.page.path == "/basket" && asked.count == 2)
        try await Self.click("Next", screen)
        let before = shop.calls
        #expect(shop.page.path == "/item" && Self.marks(screen).isEmpty)
        await #expect(throws: Self.refusal) { try await Self.click("Continue", screen) }
        await #expect(throws: Self.refusal) { try await Self.click("Sabran", screen) }
        try await Self.click("Reference", screen)
        await #expect(throws: Self.refusal) { try await screen.act(.key(combination: "Return")) }
        try await screen.act(.type(text: "next"))
        #expect(shop.calls == before + ["insert"] && shop.sent.count == 1 && asked.count == 2)
        #expect(screen.handlers?.madeAgain == 0 && screen.handlers?.sentAlready == 1)
        try await Self.click("Confirm", screen)
        #expect(shop.calls.last == "click Confirm" && shop.page.path == "/item")
        try await Self.click("Review", screen)
        #expect(shop.page.path == "/home" && shop.sent.count == 1)
    }

    @Test("Left before its form went, the page gets its choices back and goes once; sent by Return, it's sent")
    func leftBeforeSending() async throws {
        let shop = Shop(Self.item()), asked = Asked(), screen = try Self.screen(shop, asked)
        try await Self.click("Review", screen)
        try await Self.click("Next", screen)
        #expect(Self.marks(screen) == ["Sabran", "2"] && screen.handlers?.madeAgain == 2 && asked.count == 2)
        try await Self.click("Reference", screen)
        try await screen.act(.key(combination: "Return"))
        #expect(shop.sent == [["Sabran", "2"]])
        try await Self.click("Next", screen)
        await #expect(throws: Self.refusal) { try await Self.click("Continue", screen) }
        #expect(shop.sent.count == 1)
    }

    @Test("The page's other form takes nothing Threshold chose with it: the choices are put back, and go once")
    func theOtherFormWent() async throws {
        let shop = Shop(Self.item()), asked = Asked(), screen = try Self.screen(shop, asked)
        shop.leaves = true
        try await Self.click("Confirm", screen)
        #expect(shop.page.path == "/basket" && shop.sent.isEmpty)
        try await Self.click("Next", screen)
        #expect(Self.marks(screen) == ["Sabran", "2"] && screen.handlers?.madeAgain == 2 && screen.handlers?.sentAlready == 0)
        try await Self.click("Continue", screen)
        #expect(shop.sent == [["Sabran", "2"]] && asked.count == 2)
    }

    @Test("A page that still shows what was chosen after its form went, and a form that only asks (a GET), can go again")
    func canGoAgain() async throws {
        for (remembers, asks) in [(true, false), (false, true)] {
            let shop = Shop(Self.item(asks: asks)), asked = Asked(), screen = try Self.screen(shop, asked)
            shop.remembers = remembers
            try await Self.click("Continue", screen)
            try await Self.click("Next", screen)
            #expect(Self.marks(screen) == ["Sabran", "2"] && screen.handlers?.madeAgain == (remembers ? 0 : 2))
            try await Self.click("Continue", screen)
            #expect(shop.sent.count == 2 && asked.count == 2 && screen.handlers?.sentAlready == 0)
        }
    }

    // MARK: - A number the page writes its own way

    /// A form with an amount Threshold fills and a box of the agent's. Leaving the amount's box,
    /// the page writes the amount by `rewrites`.
    final class Amounts: OutlineSite {
        var amount = "", words = "", typed: [String] = []
        var focused: Int?
        var rewrites: (String) -> String
        init(_ rewrites: @escaping (String) -> String) { self.rewrites = rewrites }

        func read() async throws -> PageRead {
            PageRead(origin: "http://portal.test", path: "/", elements: [
                PageElement(kind: .field(.number), text: "Quillon", value: .text(amount), focused: focused == 0, structure: PageStructure(control: "text", form: 0)),
                PageElement(kind: .field(.text), text: "Reference", value: .text(words), focused: focused == 1, structure: PageStructure(control: "text", form: 0)),
            ])
        }
        func focus(_ element: Int) async throws {
            if focused == 0, element != 0 { amount = rewrites(amount) }
            focused = element
        }
        func click(_ element: Int) async throws { try await focus(element) }
        func insert(_ text: String) async throws {
            typed.append(text)
            if focused == 0 { amount = text } else { words = text }
        }
        func press(_ key: OutlineKey) async throws {}
        func settle() async throws -> Bool { false }
    }

    static func screen(_ site: Amounts) throws -> OutlineScreen {
        let screen = OutlineScreen(site: site, list: try OutlineScreenTests.probeList(), origin: "http://portal.test")
        screen.handlers = try OutlineHandlersTests.handlers(deciders: .init(value: { _, _, _ in .fill("1250.00") }))
        return screen
    }

    @Test("An amount the page writes its own way is still the amount: it's typed once, and the agent's box keeps the focus",
          arguments: ["1,250.00", "£1,250.00", "1.250,00", "1 250", "1250"])
    func ownWay(shown: String) async throws {
        let site = Amounts { _ in shown }, screen = try Self.screen(site)
        try await Self.click("Reference", screen)
        try await screen.act(.type(text: "next"))
        try await screen.act(.wait(milliseconds: 0))
        #expect(site.typed == ["1250.00", "next"] && site.amount == shown && site.words == "next" && site.focused == 1)
        #expect(screen.read?.elements[0].handled == .filledByThreshold && screen.handlers?.madeAgain == 0)
    }

    @Test("Another number isn't the amount: it's put back, and the focus goes back to the agent's box", arguments: ["", "3", "12,500", "12,50", "-1250.00", "125"])
    func anotherNumber(shown: String) async throws {
        let site = Amounts { $0 }, screen = try Self.screen(site)
        try await Self.click("Reference", screen)
        site.amount = shown
        try await screen.act(.type(text: "next"))
        #expect(site.typed == ["1250.00", "next", "1250.00"] && site.amount == "1250.00" && site.focused == 1 && screen.handlers?.madeAgain == 1)
        try await screen.act(.type(text: "review"))
        #expect(site.words == "review")
    }

    @Test("A page that turns the amount into another each time it's left stops the run: the outline never calls it filled")
    func neverTheAmount() async throws {
        let site = Amounts { _ in "1" }, screen = try Self.screen(site)
        await #expect(throws: OutlineScreen.Stop(description: "the page didn't take back a count made on it earlier")) { try await Self.click("Reference", screen) }
    }
}
