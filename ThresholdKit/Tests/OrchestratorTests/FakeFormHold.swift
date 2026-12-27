import CleanRoom
import Fields
import Foundation
import Handoff

/// The fake browser's forms, held as the page's own script holds them in Chromium (`FormHoldScript`).
@MainActor
final class FakeFormHold: FormHold {
    /// What a test's site has on `form` beside the kit's own boxes, such as an extra it ticked: nothing's entered there.
    @TaskLocal static var more: @Sendable (_ form: HeldForm) -> [HeldBox] = { _ in [] }
    /// Whether a form that's only heard can't be read.
    @TaskLocal static var isUnreadable = false
    private let browser: FakeBrowser
    private var held: (form: Node, button: Node?)?
    private var boxes: [[Node]] = []
    private(set) var unheld = 0
    private(set) var isClosed = false
    private(set) var letThrough = 0

    /// `holds`: false for one that only reads a form that goes, as `FormWatch` hears it.
    init(_ browser: FakeBrowser, holds: Bool = true) {
        self.browser = browser
        if holds { browser.holder = { [weak self] in self?.held = ($0, $1) } }
    }

    func ready() async throws { guard !isClosed else { throw FakeRoomError("the hold is closed") } }
    func held(within patience: Duration) async throws -> HeldForm? { try await again() }

    func again() async throws -> HeldForm? {
        guard let (form, button) = held else { return nil }
        return look(form, by: button)
    }

    func look(_ form: Node, by button: Node?) -> HeldForm? {
        guard let origin = browser.origin else { return nil }
        boxes = read(form)
        let all = browser.controls(of: form)
        let action = button?.attributes["formaction"] ?? form.attributes["action"] ?? "", to = action.isEmpty ? browser.url : browser.resolve(action)
        var its = HeldForm(page: words(browser.document.descendants.first { $0.name == "h1" }), origin: origin, path: to?.path ?? "", method: (button?.attributes["formmethod"] ?? form.attributes["method"] ?? "get").uppercased(), isSearch: form.attributes["role"] == "search", asksForAPassword: all.contains { FakeBrowser.type(of: $0) == "password" },
                        boxes: boxes.enumerated().map { box($1, at: $0) })
        its.boxes += Self.more(its)
        return its
    }

    func enter(_ value: BoxValue, in box: HeldBox) async throws -> Bool {
        let nodes = boxes[box.place]
        switch value {
        case .answer(let place) where nodes[0].name == "select": nodes[0].value = FakeBrowser.value(ofOption: listed(nodes[0])[place])
        case .answer(let place): for (at, node) in nodes.enumerated() { node.checked = at == place }
        case .tick: nodes[0].checked = true
        case .text(let text): nodes[0].value = text
        }
        return isValid(nodes[0])
    }

    func takeOut(_ box: HeldBox, for answer: Int?) async throws -> Bool {
        guard boxes.indices.contains(box.place), let node = boxes[box.place].first else { return false }
        if let answer { return try await enter(.answer(answer), in: box) }
        node.checked = false
        return FakeBrowser.type(of: node) == "checkbox"
    }

    func putBack(_ box: HeldBox) async throws {
        for node in boxes[box.place] {
            node.checked = node.attributes["checked"] != nil
            if node.name == "select" { node.value = first(node) } else if !["radio", "checkbox"].contains(FakeBrowser.type(of: node)) { node.value = sites(node) }
        }
    }

    func letGo() async throws -> Bool {
        guard let (form, button) = held else { return false }
        held = nil
        // As Chromium does: a form that isn't valid stays, and the page says why.
        guard browser.controls(of: form).allSatisfy(isValid) else { return false }
        letThrough += 1
        browser.heard?(button ?? form, false, true)
        try await browser.submit(form, by: button)
        return true
    }

    private(set) var presses: FakePressHold?
    func holdPresses() async throws -> any PressHold {
        let made = FakePressHold(browser)
        presses = made
        return made
    }

    func tabStays(back: Bool) async throws -> Bool { true }
    func asksSomething() async throws -> Bool {
        browser.document.descendants.contains { form in form.name == "form" && read(form).contains { let its = box($0, at: 0); return its.asks != nil && its.isShown && !its.isDetail } }
    }

    func now() async throws -> PageNow? {
        let node = browser.focused.flatMap { FakeBrowser.takesText($0) ? $0 : nil }
        return PageNow(state: browser.now, holds: node.flatMap { FakeBrowser.type(of: $0) == "password" ? nil : $0.value ?? "" })
    }

    func stop() async throws { browser.holder = nil }
    /// As in Chromium, the page goes on holding what it was told to.
    func close() { isClosed = true }

    private func read(_ form: Node) -> [[Node]] {
        var found: [[Node]] = [], groups: [String: Int] = [:]
        for node in browser.controls(of: form) where node.name != "button" && !["hidden", "submit", "button", "reset", "image"].contains(FakeBrowser.type(of: node)) {
            guard FakeBrowser.type(of: node) == "radio", let name = node.attributes["name"] else { found.append([node]); continue }
            if let at = groups[name] { found[at].append(node) } else { groups[name] = found.count; found.append([node]) }
        }
        return found
    }

    private func box(_ nodes: [Node], at place: Int) -> HeldBox {
        let node = nodes[0], type = FakeBrowser.type(of: node), required = nodes.contains { $0.attributes["required"] != nil }
        let isDetail = ["email", "tel", "password"].contains(type) || !["", "on", "off"].contains((node.attributes["autocomplete"] ?? "").lowercased())
        let kind: FormBox.Kind? = switch type {
        case "radio", "select": .list
        case "checkbox": .tick
        case "number": .number
        case "date": .day
        case "time": .time
        case "text", "textarea": .words
        default: nil
        }
        let question = type == "radio" ? words(node.ancestor("fieldset")?.children.first { $0.name == "legend" }) : label(node)
        let answers = type == "radio" ? nodes.map(label) : type == "select" ? listed(node).map(words) : []
        let holds: BoxValue? = switch type {
        case "radio": nodes.firstIndex(where: \.checked).map(BoxValue.answer)
        case "select": listed(node).firstIndex { FakeBrowser.value(ofOption: $0) == node.value }.map(BoxValue.answer)
        case "checkbox": node.checked ? .tick : nil
        default: (node.value ?? "").isEmpty ? nil : .text(isDetail ? "" : node.value!)
        }
        let isSites = switch type {
        case "radio", "checkbox": nodes.allSatisfy { $0.checked == ($0.attributes["checked"] != nil) }
        case "select": node.value == first(node)
        default: node.value == sites(node)
        }
        let wasSet = switch type {
        case "radio", "checkbox": nodes.contains { $0.attributes["checked"] != nil }
        case "select": !first(node).isEmpty
        default: !sites(node).isEmpty
        }
        let sends = switch type {
        case "radio", "checkbox": nodes.first(where: \.checked).map { $0.attributes["value"] ?? "on" }
        default: node.value
        }
        return HeldBox(place: place, asks: kind.map { FormBox(question, $0, answers: answers, isRequired: required) }, holds: holds, isSites: isSites, wasSet: wasSet,
                       isShown: nodes.allSatisfy(FakeBrowser.isShown), isDetail: isDetail, isLines: type == "textarea", field: node.attributes["name"] ?? "", sends: isDetail || holds == nil ? nil : sends)
    }

    private func words(_ node: Node?) -> String { (node?.textContent ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ") }
    private func label(_ node: Node) -> String {
        words(node.ancestor("label") ?? browser.document.descendants.first { $0.name == "label" && $0.attributes["for"] != nil && $0.attributes["for"] == node.attributes["id"] })
    }
    private func options(_ node: Node) -> [Node] { node.descendants.filter { $0.name == "option" } }
    private func listed(_ node: Node) -> [Node] { options(node).filter { !FakeBrowser.value(ofOption: $0).isEmpty } }
    private func first(_ node: Node) -> String { (options(node).first { $0.attributes["selected"] != nil } ?? options(node).first).map(FakeBrowser.value(ofOption:)) ?? "" }
    private func sites(_ node: Node) -> String { node.name == "textarea" ? node.textContent : node.attributes["value"] ?? "" }
    private func isValid(_ node: Node) -> Bool {
        guard FakeBrowser.type(of: node) == "radio" else { return FakeBrowser.isValid(node) }
        let group = browser.document.descendants.filter { FakeBrowser.type(of: $0) == "radio" && $0.attributes["name"] == node.attributes["name"] }
        return !group.contains { $0.attributes["required"] != nil } || group.contains(where: \.checked)
    }
}

/// The fake browser's requests, held as Chromium's are: each waits until it's let go or refused.
@MainActor
final class FakePressHold: PressHold {
    let events: AsyncStream<PressEvent>
    private let tell: AsyncStream<PressEvent>.Continuation
    private let browser: FakeBrowser
    private var waiting: [String: CheckedContinuation<Bool, Never>] = [:]
    private var pressed: (page: PressedPage, node: Node)?
    private(set) var held = 0, refused = 0, isOff = false

    init(_ browser: FakeBrowser) {
        self.browser = browser
        (events, tell) = AsyncStream.makeStream(of: PressEvent.self)
        browser.heard = { [weak self] node, isLink, goes in self?.heard(node, isLink, goes) }
        browser.gate = { [weak self] method, target, body in await self?.waits(method, target, body) ?? true }
        if browser.opensALine { tell.yield(.line) }
    }

    private func heard(_ node: Node?, _ isLink: Bool, _ goes: Bool) {
        guard let node else {
            pressed = nil
            tell.yield(.opened)
            return
        }
        let page = PressedPage(origin: browser.origin ?? "", title: words(browser.document.descendants.first { $0.name == "title" }), lines: [.text(words(browser.document)), .pressed(words(node))], thing: isLink ? .link : .button)
        pressed = (page, node)
        tell.yield(goes ? .letGo(page) : isLink ? .link(page) : .thing(page, isAgain: false))
    }

    private func waits(_ method: String, _ target: URL, _ body: String?) async -> Bool {
        held += 1
        let id = "\(held)", names = Set((body ?? "").split(separator: "&").map { String($0.prefix { $0 != "=" }) }), origin = Origin.of(target.absoluteString) ?? ""
        return await withCheckedContinuation {
            waiting[id] = $0
            tell.yield(.waiting(WaitingRequest(id: id, method: method, type: "Document", origin: origin, sort: .init(method, origin, target.path, names: names))))
        }
    }

    func letGo(_ request: WaitingRequest) async throws -> Bool { answer(request, true) }
    func refuse(_ request: WaitingRequest) async throws { if answer(request, false) { refused += 1 } }
    private func answer(_ request: WaitingRequest, _ goes: Bool) -> Bool {
        guard let its = waiting.removeValue(forKey: request.id) else { return false }
        its.resume(returning: goes)
        return true
    }
    func page(box: Bool) async throws -> PressedPage? { pressed?.page }
    func pressAgain() async throws -> Bool { false }
    func stop() async throws {
        (browser.gate, browser.heard, isOff) = (nil, nil, true)
        for id in Array(waiting.keys) { waiting.removeValue(forKey: id)?.resume(returning: true) }
    }
    private func words(_ node: Node?) -> String { (node?.textContent ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ") }
}
