@testable import CleanRoom
import Foundation
import Outline
import Outlined
@testable import Orchestrator

/// The page behind an outlined run in the fake room (milestone 9, B2): the fake browser's own page,
/// read into elements as `DevToolsOutlineSite` reads Chromium's, so a whole outlined run needs no VM
/// and every picture its agent was sent can be looked at.
@MainActor
final class FakeOutlinePage: OutlinePage {
    static let interactive: Set<String> = ["a", "button", "input", "select", "textarea", "label"]
    static let words: Set<String> = ["h1", "h2", "h3", "p", "li", "dt", "dd", "th", "td", "aside"]

    let browser: FakeBrowser
    /// Whether a page can be left for another by its address.
    var opens = true
    /// What the host sends the room for each act, watched as a real page's commands are.
    let watch: TrafficWatch
    private var nodes: [Node] = []
    private var focused: Node?
    private var visits: Int

    init(_ browser: FakeBrowser, watch: TrafficWatch) {
        self.browser = browser
        self.watch = watch
        visits = browser.visits.count
    }

    // MARK: Reading

    private static func squeezed(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
    private static func ownText(_ node: Node) -> String {
        func text(_ node: Node) -> String {
            node.name == "#text" ? node.text : interactive.contains(node.name) ? "" : node.children.map(text).joined()
        }
        return squeezed(node.children.map(text).joined())
    }
    /// An element with words of its own that no other element read holds, outside the site's banner
    /// and footer, as the reader's plain words (a `span` or a `legend`; on the kit's pages each is
    /// a block of its own).
    private static func isPlain(_ node: Node) -> Bool {
        let apart = words.union(interactive).union(["option", "script", "style", "title", "head", "header", "nav", "footer"])
        return !plainText(node).isEmpty && !apart.contains { node.ancestor($0) != nil }
    }
    private static func plainText(_ node: Node) -> String { squeezed(node.children.filter { $0.name == "#text" }.map(\.text).joined(separator: " ")) }
    private static func isChoice(_ node: Node) -> Bool {
        node.name == "label" && (node.attributes["class"] ?? "").split(separator: " ").contains("choice")
    }
    private static func input(of node: Node) -> Node { isChoice(node) ? node.descendants.first { $0.name == "input" } ?? node : node }

    private func scan() -> [Node] {
        browser.document.descendants.filter { node in
            guard FakeBrowser.isShown(node) else { return false }
            if node.name == "option" { return !FakeBrowser.value(ofOption: node).isEmpty }
            if Self.isChoice(node) { return true }
            var parent = node.parent
            while let above = parent {
                if Self.isChoice(above) { return false }
                parent = above.parent
            }
            if Self.words.contains(node.name) { return !Self.ownText(node).isEmpty }
            return ["a", "button", "input", "select", "textarea"].contains(node.name) || Self.isPlain(node)
        }
    }

    private func label(of node: Node) -> String {
        let labels = browser.document.descendants.filter { $0.name == "label" }
        let its = node.attributes["id"].flatMap { id in labels.first { $0.attributes["for"] == id } } ?? node.ancestor("label")
        return its.map { Self.squeezed($0.textContent) }.flatMap { $0.isEmpty ? nil : $0 } ?? node.attributes["aria-label"] ?? node.attributes["placeholder"] ?? ""
    }

    /// The words beside a link in its own part of a row of like parts, outside the site's banner, menu and footer.
    private static func beside(_ node: Node) -> String? {
        guard node.name == "a", ["nav", "footer", "header"].compactMap(node.ancestor).isEmpty else { return nil }
        var part: Node? = node
        while let its = part, its.name != "body", let parent = its.parent {
            let like = parent.children.filter { other in
                other.name == its.name && other.attributes["class"] == its.attributes["class"] && (other.name == "a" || other.descendants.contains { $0.name == "a" })
            }
            if like.count > 1 { return its === node ? "" : squeezed(its.descendants.filter { $0.name == "#text" && $0.ancestor("a") == nil && $0.ancestor("button") == nil }.map(\.text).joined(separator: " ")) }
            part = parent
        }
        return nil
    }

    private func when(_ node: Node) -> String? {
        if let time = ([node] + node.descendants).first(where: { $0.name == "time" && $0.attributes["datetime"] != nil }) { return time.attributes["datetime"] }
        let input = Self.input(of: node)
        let value = node.name == "option" ? FakeBrowser.value(ofOption: node) : FakeBrowser.type(of: input) == "radio" ? input.attributes["value"] ?? "" : ""
        return value.wholeMatch(of: #/\d{4}-\d{2}-\d{2}(T\d{2}:\d{2}(:\d{2})?)?|\d{2}:\d{2}/#) == nil ? nil : value
    }

    func read() async throws -> PageRead {
        nodes = scan()
        let focused = focused
        let forms = browser.document.descendants.filter { $0.name == "form" }
        var groups: [String: Int] = [:]
        func group(_ node: Node) -> Int? {
            let input = Self.input(of: node)
            let key: String? = if let select = node.ancestor("select") { "select \(ObjectIdentifier(select))" }
                else if FakeBrowser.type(of: input) == "radio" { "radio \(input.attributes["name"] ?? "")" }
                else if ["a", "button"].contains(node.name) {
                    when(node) != nil ? "slots" : ["ul", "ol", "table"].compactMap(node.ancestor).first.map { "list \(ObjectIdentifier($0))" }
                } else { nil }
            guard let key else { return nil }
            groups[key] = groups[key] ?? groups.count
            return groups[key]
        }
        let elements = nodes.map { node -> PageElement in
            let input = Self.input(of: node), type = FakeBrowser.type(of: input), form = browser.form(of: input)
            let control = node.name == "select" ? "select" : node.name == "textarea" ? "textarea" : node.name == "input" ? type : Self.isChoice(node) ? "radio" : ""
            let ways: [FormMethod] = form.map { form in
                let buttons = browser.submits(form)
                return buttons.isEmpty ? [FormMethod(stated: form.attributes["method"])] : buttons.map(\.method)
            } ?? []
            let legend: String? = if type == "radio" { input.ancestor("fieldset")?.descendants.first { $0.name == "legend" }.map { Self.squeezed($0.textContent) } }
                else { node.ancestor("select").map(label) }
            let named = node.name == "option" ? node.ancestor("select") : input
            let structure = PageStructure(autocomplete: (input.attributes["autocomplete"] ?? "").lowercased().split(separator: " ").map(String.init), control: control,
                                          required: input.attributes["required"] != nil, form: form.flatMap { form in forms.firstIndex { $0 === form } },
                                          group: group(node), when: Self.isPlain(node) ? nil : when(node), target: node.name == "a" ? node.attributes["href"] : nil, legend: legend,
                                          name: form == nil ? nil : named?.attributes["name"], sends: node.name == "option" ? FakeBrowser.value(ofOption: node) : type == "checkbox" ? input.attributes["value"] ?? "on" : ["radio", "submit"].contains(type) || node.name == "button" ? input.attributes["value"] : nil,
                                          action: form.map { $0.attributes["action"] ?? browser.url?.path ?? "" }, posts: !ways.isEmpty && ways.allSatisfy { $0 == .post }, beside: group(node) == nil ? Self.beside(node) : nil)
            let text = Self.squeezed(node.textContent)
            func made(_ kind: OutlineKind, _ text: String, hint: OutlineFieldHint? = nil, _ value: PageElement.Value = .none, depth: UInt8 = 0) -> PageElement {
                PageElement(kind: kind, text: text, hint: hint, value: value, depth: depth, focused: input === focused, structure: structure)
            }
            switch node.name {
            case "h1", "h2", "h3": return made(.heading(level: UInt8(node.name.dropFirst()) ?? 1), Self.ownText(node))
            case "li": return made(.listItem, Self.ownText(node))
            case "td", "th": return made(.cell, Self.ownText(node))
            case "p", "dt", "dd", "aside": return made(.text, Self.ownText(node))
            case "a": return made(.link, text)
            case "button": return made(.button, text)
            case "label": return made(.option, text, .selected(input.checked))
            case "option": return made(.option, text, .selected(node.ancestor("select")?.value == FakeBrowser.value(ofOption: node)), depth: 1)
            case "select": return made(.field(.choice), label(of: node))
            default:
                if Self.isPlain(node) { return made(.text, Self.plainText(node)) }
                if ["submit", "button", "reset"].contains(type) { return made(.button, node.attributes["value"] ?? "") }
                if type == "checkbox" { return made(.checkbox, label(of: node), .checked(node.checked)) }
                if type == "radio" { return made(.option, label(of: node), .selected(node.checked)) }
                let numeric = type == "number" || ["decimal", "numeric"].contains((node.attributes["inputmode"] ?? "").lowercased())
                let kind: OutlineFieldKind = numeric ? .number : ["date": .date, "time": .time, "file": .file][type] ?? .text
                return made(.field(kind), label(of: node), hint: OutlineFieldHint(inputType: type, autocomplete: node.attributes["autocomplete"] ?? ""), .text(node.value ?? ""))
            }
        }
        return PageRead(origin: browser.origin ?? "", path: browser.url?.path ?? "", query: browser.url?.query.map { "?" + $0 } ?? "", elements: elements)
    }

    // MARK: Acting

    func click(_ element: Int) async throws {
        watch.observe(Data("click \(element)".utf8))
        let node = nodes[element]
        if node.name == "option" { node.ancestor("select")?.value = FakeBrowser.value(ofOption: node) } else { try await browser.activate(node) }
    }

    func open(_ url: String) async throws {
        guard opens else { throw OutlineHandlers.Stop(description: "the page asks before it's left") }
        watch.observe(Data("open \(url)".utf8))
        focused = nil
        guard let next = URL(string: url) else { throw FakeRoomError("no such page") }
        try await browser.load(next, method: "GET", body: nil)
    }

    func focus(_ element: Int) async throws {
        watch.observe(Data("focus \(element)".utf8))
        focused = nodes[element]
    }
    func insert(_ text: String) async throws {
        watch.observe(Data(text.utf8))
        // As Chromium's: a date's or a time's box takes no typed text.
        guard let focused, !["date", "time"].contains(FakeBrowser.type(of: focused)) else { return }
        focused.value = text
    }
    func set(_ value: String, in element: Int) async throws -> Bool {
        watch.observe(Data(value.utf8))
        nodes[element].value = value
        return true
    }
    func press(_ key: OutlineKey) async throws {
        watch.observe(Data("press \(key)".utf8))
        if key == .returnKey, let form = focused.flatMap(browser.form) { try await browser.submit(form, by: browser.defaultButton(form)) }
    }

    @discardableResult
    func settle() async throws -> Bool {
        defer { visits = browser.visits.count }
        return browser.visits.count != visits
    }

    func index(ofElementID id: String) async throws -> Int? { nodes.firstIndex { $0.attributes["id"] == id } }
    func index(ofLinkTo path: String) async throws -> Int? { nodes.firstIndex { $0.name == "a" && $0.attributes["href"] == path } }
    func elementIDs(withPrefix prefix: String) async throws -> [String] { nodes.compactMap { $0.attributes["id"] }.filter { $0.hasPrefix(prefix) } }
    func close() { browser.forms = nil }
    func beside() async throws -> (any SideTab)? { Beside(browser.beside(), watch: watch) }

    /// A tab beside the run's own. (The fake browser runs no script, so there's none to switch off.)
    final class Beside: SideTab {
        let page: FakeOutlinePage
        init(_ browser: FakeBrowser, watch: TrafficWatch) { page = FakeOutlinePage(browser, watch: watch) }
        func open(_ address: String, on origin: String) async throws -> PageRead {
            guard let url = URL(string: origin + address) else { throw FakeRoomError("no address") }
            try await page.browser.load(url, method: "GET", body: nil)
            return try await page.read()
        }
        func close() async throws { page.browser.isClosed = true }
    }
}
