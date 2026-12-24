import Foundation
import MockKit
import Outline
import Outlined

// P4's in-process site (milestone 8, track C): a kit site's pages, read from the kit's own
// markup with the room reader's rules, and acted on through the kit's in-process browser. No
// room and no Chromium: the competence pass measures the agent's navigation over outlines, so
// the reader only needs the kit's markup, which keeps one element to a tag and quotes every
// attribute.

/// The kit's markup as a tree.
final class KitNode {
    let tag: String
    let attributes: [String: String]
    /// For a text node, its text, unescaped.
    let text: String
    private(set) var children: [KitNode] = []
    private(set) weak var parent: KitNode?

    init(tag: String, attributes: [String: String] = [:], text: String = "") {
        self.tag = tag
        self.attributes = attributes
        self.text = text
    }

    func append(_ child: KitNode) {
        child.parent = self
        children.append(child)
    }

    var id: String? { attributes["id"] }
    var classes: Set<String> { Set((attributes["class"] ?? "").split(separator: " ").map(String.init)) }
    var isChoice: Bool { tag == "label" && classes.contains("choice") }

    /// Every node under this one, in document order.
    var descendants: [KitNode] { children.flatMap { [$0] + $0.descendants } }

    func closest(_ match: (KitNode) -> Bool) -> KitNode? {
        var node: KitNode? = self
        while let current = node {
            if match(current) { return current }
            node = current.parent
        }
        return nil
    }

    /// Its text, whitespace collapsed; `without` leaves out what's under those tags.
    func textContent(without: Set<String> = []) -> String {
        func collect(_ node: KitNode) -> String {
            if node.tag == "#text" { return node.text }
            if without.contains(node.tag) { return " " }
            return node.children.map(collect).joined()
        }
        return children.map(collect).joined().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static let voids: Set<String> = ["input", "br", "img", "meta", "link", "hr", "source", "area", "col", "wbr"]

    /// The document's tree: tags, attributes and text; script and style bodies left out.
    static func parse(_ html: String) -> KitNode {
        let root = KitNode(tag: "#document")
        var stack = [root]
        var index = html.startIndex
        func flushText(_ text: Substring) {
            guard !text.isEmpty else { return }
            stack.last!.append(KitNode(tag: "#text", text: unescape(String(text))))
        }
        while index < html.endIndex {
            guard let open = html[index...].firstIndex(of: "<") else {
                flushText(html[index...])
                break
            }
            flushText(html[index..<open])
            if html[open...].hasPrefix("<!--") {
                index = html[open...].range(of: "-->")?.upperBound ?? html.endIndex
                continue
            }
            guard let close = html[open...].firstIndex(of: ">") else { break }
            let inside = html[html.index(after: open)..<close]
            index = html.index(after: close)
            if inside.hasPrefix("!") || inside.hasPrefix("?") { continue }
            if inside.hasPrefix("/") {
                let name = inside.dropFirst().trimmingCharacters(in: .whitespaces).lowercased()
                if let at = stack.lastIndex(where: { $0.tag == name }), at > 0 { stack.removeSubrange(at...) }
                continue
            }
            let (name, attributes) = tag(inside)
            let node = KitNode(tag: name, attributes: attributes)
            stack.last!.append(node)
            if name == "script" || name == "style" {
                // Their bodies aren't markup: skip to the closing tag.
                index = html[index...].range(of: "</\(name)>")?.upperBound ?? html.endIndex
                continue
            }
            if !voids.contains(name) && !inside.hasSuffix("/") { stack.append(node) }
        }
        return root
    }

    private static func tag(_ inside: Substring) -> (String, [String: String]) {
        let name = String(inside.prefix { !$0.isWhitespace && $0 != "/" }).lowercased()
        var attributes: [String: String] = [:]
        let pattern = #/([a-zA-Z_:][-a-zA-Z0-9_:.]*)(?:\s*=\s*"([^"]*)")?/#
        for match in inside.dropFirst(name.count).matches(of: pattern) {
            attributes[String(match.1).lowercased()] = match.2.map { unescape(String($0)) } ?? ""
        }
        return (name, attributes)
    }

    static func unescape(_ text: String) -> String {
        text.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&#x27;", with: "'").replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
    }
}

/// A kit site in process, as an outline's site.
@MainActor
final class KitOutlineSite: OutlineSite {
    struct Failure: Error, CustomStringConvertible {
        var description: String
    }

    let browser: KitBrowser
    let origin: String
    /// P4's handlers (DESIGN-Outline, section 11): each choice the walk makes is Threshold's,
    /// so the agent's navigation is what's measured. Nil: none, every element the agent's.
    let standIn: StandIn?
    /// How many choices and fills the stand-ins made: for the record.
    private(set) var handledCount = 0
    /// The nodes of the latest read, one an element.
    private var nodes: [KitNode] = []
    private var document: KitNode?
    private var focused: KitNode?
    /// What's been typed or chosen on the page shown, by control name: the browser keeps its
    /// own, privately, and this mirrors it for the outline.
    private var values: [String: String] = [:]
    private var exchangesAtAction = 0
    private var pathAtRead = ""
    private var htmlAtRead = ""
    private var visited: Set<String> = []

    /// The kit's browser, whose async calls run off the main actor: only this site calls it,
    /// one call at a time.
    struct Driver: @unchecked Sendable {
        let browser: KitBrowser
        func open(_ path: String) async throws { try await browser.open(path) }
        func click(_ id: String) async throws { try await browser.click(id) }
    }

    private var driver: Driver { Driver(browser: browser) }

    init(browser: KitBrowser, origin: String, standIn: StandIn? = nil) {
        self.browser = browser
        self.origin = origin
        self.standIn = standIn
    }

    func read() async throws -> PageRead {
        guard let page = browser.page else { throw Failure(description: "no page is open") }
        let fresh = page.path != pathAtRead || page.html != htmlAtRead
        if page.path != pathAtRead {
            values = [:]
            focused = nil
        }
        pathAtRead = page.path
        htmlAtRead = page.html
        let root = KitNode.parse(page.html)
        document = root
        nodes = Self.scan(root)
        var marks: [Int: PageElement.Handling] = [:]
        if let standIn {
            visited.insert(page.path)
            let plan = standIn.plan(page.path, nodes, visited: visited)
            // The fills and choices on a page are made once, as it's shown: the browser's own
            // values, as Threshold's room would set them.
            if fresh {
                for (index, text) in plan.fills {
                    guard let id = nodes[index].id, let name = nodes[index].attributes["name"] else { continue }
                    try browser.type(text, into: id)
                    values[name] = text
                    handledCount += 1
                }
                for index in plan.picks {
                    guard let id = nodes[index].id, let input = nodes[index].descendants.first(where: { $0.tag == "input" }), let name = input.attributes["name"] else { continue }
                    try await driver.click(id)
                    values[name] = input.attributes["value"] ?? "on"
                    handledCount += 1
                }
                if plan.link != nil { handledCount += 1 }
            }
            for index in plan.fills.keys { marks[index] = .filledByThreshold }
            for index in plan.picks { marks[index] = .chosenByThreshold }
            for index in plan.elsewhere { marks[index] = .handledElsewhere }
            if let link = plan.link { marks[link] = .chosenByThreshold }
        }
        var elements = nodes.map(element)
        for (index, mark) in marks { elements[index].handled = mark }
        return PageRead(origin: origin, path: page.path, elements: elements)
    }

    func click(_ element: Int) async throws {
        let node = try self.node(element)
        exchangesAtAction = browser.exchanges.count
        guard let page = browser.page else { throw Failure(description: "no page is open") }
        switch node.tag {
        case "a":
            let href = node.attributes["href"] ?? ""
            if let id = node.id, href.hasPrefix("/") {
                try await driver.click(id)
            } else if href.hasPrefix("/") {
                try await driver.open(href)
            } else if href.hasPrefix("javascript:location.reload") {
                try await driver.open(page.path)
            }
        case "label":
            guard let id = node.id, let input = node.descendants.first(where: { $0.tag == "input" }), let name = input.attributes["name"] else { return }
            if (try? await driver.click(id)) != nil { values[name] = input.attributes["value"] ?? "on" }
        case "button":
            guard let id = node.id else { return }
            // A form that isn't ready stays where it is, as Chromium's validation keeps it.
            _ = try? await driver.click(id)
        case "option":
            // Only the details form has a select, after the signal: mirrored, not sent.
            if let select = node.closest({ $0.tag == "select" }), let name = select.attributes["name"] {
                values[name] = node.attributes["value"] ?? node.textContent()
            }
        default:
            focused = node
        }
    }

    func focus(_ element: Int) async throws {
        focused = try node(element)
        exchangesAtAction = browser.exchanges.count
    }

    func insert(_ text: String) async throws {
        exchangesAtAction = browser.exchanges.count
        guard let field = focused, let id = field.id, let name = field.attributes["name"] else { throw Failure(description: "no field has the focus") }
        try browser.type(text, into: id)
        values[name] = text
    }

    func set(_ value: String, in element: Int) async throws -> Bool {
        try await focus(element)
        try await insert(value)
        return true
    }

    func press(_ key: OutlineKey) async throws {
        exchangesAtAction = browser.exchanges.count
        switch key {
        case .returnKey:
            // Return in a field submits its form, by its first button.
            guard let field = focused, ["input", "textarea", "select"].contains(field.tag),
                  let form = field.closest({ $0.tag == "form" }), let button = form.descendants.first(where: { $0.tag == "button" }), let id = button.id else { return }
            _ = try? await driver.click(id)
        case .tab, .shiftTab:
            let focusable = nodes.filter { ["a", "button", "input", "select", "textarea", "label"].contains($0.tag) }
            guard !focusable.isEmpty else { return }
            let at = focused.flatMap { node in focusable.firstIndex { $0 === node } }
            let step = key == .tab ? 1 : -1
            let next = at.map { ($0 + step + focusable.count) % focusable.count } ?? (key == .tab ? 0 : focusable.count - 1)
            focused = focusable[next]
        case .space:
            if let node = focused, let index = nodes.firstIndex(where: { $0 === node }), node.tag == "label" || node.tag == "button" { try await click(index) }
        default:
            break
        }
    }

    func settle() async throws -> Bool {
        (browser.exchanges.count > exchangesAtAction && browser.page?.path != pathAtRead)
            || browser.exchanges.dropFirst(exchangesAtAction).contains { $0.method == "POST" }
    }

    /// Which element of the latest read carries this id: for the scripted walk.
    func index(ofElementID id: String) -> Int? {
        nodes.firstIndex { $0.id == id }
    }

    // MARK: - P4's stand-in handlers

    /// The choices the scenario's walk makes, made for the agent: a provider, its service, the
    /// first free time in the ask's window, a form's choices and words. What's left to the agent
    /// is the way through: which link or button goes on, and when it's there.
    struct StandIn {
        /// Links the walk follows, by where they go: the item's page, the service's week, a form.
        var links: Set<String>
        /// The pages of the choices the walk doesn't make, by where they go.
        var others: Set<String>
        /// The free time's link prefix, its slot path, and the calendar and window that pick it.
        var calendar: KitCalendar
        var window: KitWindow?
        /// A form's choices (label ids) and words (box ids).
        var picks: Set<String>
        var fills: [String: String]

        struct Plan {
            var link: Int?
            var elsewhere: [Int] = []
            var picks: [Int] = []
            var fills: [Int: String] = [:]
        }

        init(spec: KitSpec, expect: KitTarget, steps: [KitStep], calendar: KitCalendar) {
            var links: Set<String> = [], others: Set<String> = [], picks: Set<String> = [], fills: [String: String] = [:]
            var window: KitWindow?
            for step in steps {
                switch step {
                case .open(let path) where path != spec.path(.home): links.insert(path)
                case .click(let id, _, _, _) where id.hasPrefix("q-") || id.hasPrefix("option-"): picks.insert(id)
                case .type(let text, let id, _): fills[id] = text
                case .date(let day, let id, _): fills[id] = day.description
                case .freeTime(_, _, let within): window = within
                default: break
                }
            }
            // The provider's or form's own page, which the walk opens by its address and the
            // agent reaches from the home page.
            if let item = expect.item { links.insert(spec.path(.item, item: item)) }
            for item in spec.items {
                others.insert(spec.path(.item, item: item.id))
                if spec.has(.questions) { others.insert(spec.path(.form, item: item.id)) }
                for service in item.services ?? [] { others.insert(spec.path(.slots, item: item.id, service: service.id)) }
            }
            self.links = links
            self.others = others.subtracting(links)
            self.calendar = calendar
            self.window = window
            self.picks = picks
            self.fills = fills
        }

        /// `visited`: the pages shown so far, whose links lead back, not on.
        func plan(_ path: String, _ nodes: [KitNode], visited: Set<String>) -> Plan {
            var plan = Plan()
            // A free time: the first in the window, as the date and time handler picks it.
            let times = nodes.indices.compactMap { index -> (Int, KitCalendar.Time)? in
                guard nodes[index].tag == "a", let id = nodes[index].id, id.hasPrefix("time-"), let time = calendar.time(id: String(id.dropFirst("time-".count))) else { return nil }
                return (index, time)
            }
            let free = times.filter { window?.admits($0.1, on: calendar) ?? true }
            if let first = free.min(by: { $0.1 < $1.1 }) {
                plan.link = first.0
                plan.elsewhere = times.map(\.0).filter { $0 != first.0 }
            }
            let pickedGroups = Set(nodes.filter { node in node.id.map(picks.contains) ?? false }.compactMap { node in
                node.descendants.first { $0.tag == "input" }?.attributes["name"]
            })
            for (index, node) in nodes.enumerated() {
                if node.tag == "a", let href = node.attributes["href"] {
                    if links.contains(href), !visited.contains(href), plan.link == nil { plan.link = index }
                    else if others.contains(href) { plan.elsewhere.append(index) }
                }
                if let id = node.id {
                    if picks.contains(id) {
                        plan.picks.append(index)
                    } else if node.isChoice, let group = node.descendants.first(where: { $0.tag == "input" })?.attributes["name"], pickedGroups.contains(group) {
                        plan.elsewhere.append(index)
                    }
                    if let text = fills[id] { plan.fills[index] = text }
                }
            }
            return plan
        }
    }

    // MARK: - The reader, by the room reader's rules

    static let containers: Set<String> = ["h1", "h2", "h3", "p", "li", "dt", "dd", "th", "td", "aside"]
    static let interactive: Set<String> = ["a", "button", "input", "select", "textarea", "label"]

    static func scan(_ root: KitNode) -> [KitNode] {
        guard let body = root.descendants.first(where: { $0.tag == "body" }) else { return [] }
        var picked: [KitNode] = []
        for node in body.descendants where node.tag != "#text" && node.attributes["hidden"] == nil {
            guard containers.contains(node.tag) || ["a", "button", "input", "select", "textarea"].contains(node.tag) || node.isChoice else { continue }
            if node.closest({ $0.isChoice }) != nil && !node.isChoice { continue }
            if node.tag == "input" && node.attributes["type"] == "hidden" { continue }
            if containers.contains(node.tag) && node.textContent(without: interactive).isEmpty { continue }
            picked.append(node)
            if node.tag == "select" {
                picked += node.descendants.filter { $0.tag == "option" && ($0.attributes["value"] ?? "") != "" }
            }
        }
        return picked
    }

    private func element(_ node: KitNode) -> PageElement {
        let isFocused = focused === node
        let type = node.attributes["type"] ?? (node.tag == "input" ? "text" : "")
        let autocomplete = node.attributes["autocomplete"] ?? ""
        switch node.tag {
        case "option":
            let name = node.closest { $0.tag == "select" }?.attributes["name"] ?? ""
            let selected = values[name].map { $0 == node.attributes["value"] } ?? (node.attributes["selected"] != nil)
            return PageElement(kind: .option, text: node.textContent(), value: .selected(selected), depth: 1)
        case "label":
            let input = node.descendants.first { $0.tag == "input" }
            let name = input?.attributes["name"] ?? ""
            let selected = values[name].map { $0 == input?.attributes["value"] } ?? (input?.attributes["checked"] != nil)
            return PageElement(kind: .option, text: node.textContent(), value: .selected(selected), focused: isFocused)
        case "h1", "h2", "h3":
            return PageElement(kind: .heading(level: UInt8(node.tag.dropFirst())!), text: node.textContent(without: Self.interactive))
        case "li": return PageElement(kind: .listItem, text: node.textContent(without: Self.interactive))
        case "td", "th": return PageElement(kind: .cell, text: node.textContent(without: Self.interactive))
        case "p", "dt", "dd", "aside": return PageElement(kind: .text, text: node.textContent(without: Self.interactive))
        case "a": return PageElement(kind: .link, text: node.textContent(), focused: isFocused)
        case "button": return PageElement(kind: .button, text: node.textContent(), focused: isFocused)
        default:
            break
        }
        if node.tag == "input", ["submit", "button", "reset"].contains(type) {
            return PageElement(kind: .button, text: node.attributes["value"] ?? "", focused: isFocused)
        }
        let label = labelText(node)
        let hint = OutlineFieldHint(inputType: type, autocomplete: autocomplete)
        if type == "checkbox" { return PageElement(kind: .checkbox, text: label, value: .checked(values[node.attributes["name"] ?? ""] != nil), focused: isFocused) }
        if type == "radio" { return PageElement(kind: .option, text: label, value: .selected(false), focused: isFocused) }
        if node.tag == "select" { return PageElement(kind: .field(.choice), text: label, hint: hint, focused: isFocused) }
        let kind: OutlineFieldKind = node.tag == "textarea" ? .text : type == "number" ? .number : type == "date" ? .date : type == "time" ? .time : type == "file" ? .file : .text
        let value = values[node.attributes["name"] ?? ""] ?? node.attributes["value"] ?? ""
        return PageElement(kind: .field(kind), text: label, hint: hint, value: .text(value), focused: isFocused)
    }

    private func labelText(_ node: KitNode) -> String {
        if let id = node.id, let label = document?.descendants.first(where: { $0.tag == "label" && $0.attributes["for"] == id }) {
            return label.textContent()
        }
        return node.attributes["aria-label"] ?? node.attributes["placeholder"] ?? ""
    }

    private func node(_ element: Int) throws -> KitNode {
        guard nodes.indices.contains(element) else { throw Failure(description: "no such element in the latest read") }
        return nodes[element]
    }
}
