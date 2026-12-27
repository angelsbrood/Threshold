@testable import CleanRoom
import CoreGraphics
import CoreText
import Envelope
import Fields
import Foundation
import Handoff
import ImageIO
import Loop
@testable import Orchestrator
import Outlined
import UniformTypeIdentifiers

// The fake room (milestone 6 breadth, item 4, decided by the person 2026-12-09): test binaries
// can't boot a VM, so a test runs `Orchestrator.run` in a room that serves the mock sites' pages
// through a small browser of its own. Its egress is a real `EgressProxy` with the run's policy,
// spoken to over a socket pair as the guest speaks to it over vsock, so the egress log and the
// narrowing are the proxy's own. Its screen is blank, so it takes no local frame, and it has no
// disk clone: OCR of the filled form and the clone's scans stay on real rooms.
//
// The browser reads the pages' links and forms only, which is all the mock sites use: a click
// follows a link, submits a form or focuses a control; typing goes to the focused control or
// the address bar; Return submits or navigates. In check mode it reports where each element
// with an id is, as the pages' script does in Chromium, from a grid of its own.

struct FakeRoomError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

/// Opens fake rooms for runs. Keeps each, so a test can look at it afterwards.
@MainActor
final class FakeRooms: RoomOpener {
    let settings: RoomManager.Settings
    /// The keys its browser never gets, as a slow or busy one loses them.
    var lost: Set<String> = []
    /// Its pages open a line of their own to the site, which nothing can hold.
    var opensALine = false
    /// The path whose form the page sends by itself, once, as soon as it's shown: a script's doing, or an agent's that didn't stop.
    var sendsByItself: String?
    /// Its rooms give no picture of the screen, so a run stops before the agent's first step.
    var blind = false
    /// A page, and each state of its boxes, has a picture of its own, as a real one has; otherwise all of them have one picture.
    var tellsApart = false
    /// What its pages call an option in place of what the option sends, by what it sends, as a site that sends a code for it does.
    var calls: [String: String] = [:]
    /// The words every page of its browser's shows, for a test of what's read off the screen.
    var words: [String] = []
    /// What comes back when the handoff submits its form, in place of the site's answer; the site gets nothing.
    private let answer: (@MainActor () throws -> EndpointAnswer)?
    /// Whether the handoff gets the room's browser once the lockdown is lifted.
    private let opensForTheHandoff: Bool
    private(set) var opened: [FakeRoom] = []

    init(settings: RoomManager.Settings, answer: (@MainActor () throws -> EndpointAnswer)? = nil, opensForTheHandoff: Bool = true) {
        self.settings = settings
        self.opensForTheHandoff = opensForTheHandoff
        self.answer = answer
    }

    func withRunRoom<T>(beforeDelete: (@MainActor (any RunRoom) async -> Void)?, _ body: @MainActor (any RunRoom) async throws -> T) async throws -> T {
        let room = FakeRoom(settings: settings)
        room.browser.answer = answer
        room.browser.lost = lost
        room.browser.opensALine = opensALine
        room.browser.sendsByItself = sendsByItself
        room.browser.calls = calls
        (room.blind, room.tellsApart) = (blind, tellsApart)
        if !words.isEmpty { room.browser.page = FakeBrowser.picture(page: true, words: words) }
        room.opensForTheHandoff = opensForTheHandoff
        opened.append(room)
        do {
            let result = try await body(room)
            await close(room, beforeDelete)
            return result
        } catch {
            await close(room, beforeDelete)
            throw error
        }
    }

    private func close(_ room: FakeRoom, _ beforeDelete: (@MainActor (any RunRoom) async -> Void)?) async {
        room.isStopped = true
        await beforeDelete?(room)
        room.removed = true
    }
}

@MainActor
final class FakeRoom: RunRoom {
    let id = "fake-" + UUID().uuidString.prefix(8).lowercased()
    let ready = Door.Ready(window: "fake", width: 1280, height: 800)
    let timings = Room.Timings(clone: .zero, start: .zero, ready: .milliseconds(1), total: .milliseconds(1))
    var removed: Bool?
    var isStopped = false
    let browser: FakeBrowser
    private let egress: EgressProxy
    private let watch: TrafficWatch
    private(set) var lifted = false
    var opensForTheHandoff = true
    var blind = false, tellsApart = false
    private(set) var holds: [FakeFormHold] = []

    init(settings: RoomManager.Settings) {
        egress = EgressProxy(policy: settings.egress)
        watch = TrafficWatch(patterns: settings.outboundPatterns)
        browser = FakeBrowser(egress: egress)
    }

    var width: Int { ready.width }
    var height: Int { ready.height }
    var outbound: TrafficWatch.Snapshot { watch.snapshot }
    var egressLog: [String] { egress.log }
    var egressEntries: [EgressProxy.Entry] { egress.entries }
    var egressNarrowing: EgressProxy.Narrowing? { egress.narrowing }
    var clone: URL? { nil }
    var rendersPages: Bool { false }

    @discardableResult
    func narrowEgress(to endpoint: String) -> EgressProxy.Narrowing { egress.narrow(to: endpoint) }

    func screenshot() async throws -> Door.Image {
        guard !blind else { throw FakeRoomError("the room shows nothing") }
        return Door.Image(width: width, height: height, png: (browser.url == nil ? FakeBrowser.blank : browser.page) + (tellsApart ? Data(browser.now.utf8) : Data()))
    }

    @discardableResult
    func act(_ action: Door.Action) async throws -> Door.ActResult {
        try action.validate(width: width, height: height)
        // What the host sends the room, watched as the door's frames are.
        watch.observe(try JSONEncoder().encode(Door.Act(action)))
        try await browser.act(action)
        return Door.ActResult(milliseconds: 1)
    }

    /// Answers as the guest's lift does.
    func liftLockdown(timeout: Duration) async throws -> String {
        defer { lifted = true }
        return lifted ? "already lifted" : "lifted"
    }

    func openBrowser(rowWords: Bool) async throws -> any RoomBrowser {
        guard lifted else { throw FakeRoomError("the browser is locked down until the lift") }
        guard opensForTheHandoff else { throw FakeRoomError("the browser won't open") }
        guard holds.allSatisfy(\.isClosed) else { throw FakeRoomError("the relay serves one pipe at a time, and the hold has it") }
        return FakeRoomBrowser(browser, watch: watch, rowWords: rowWords)
    }

    func openOutlinePage(url: String, forms: FormWatch?) async throws -> any OutlinePage {
        guard lifted, let start = URL(string: url) else { throw FakeRoomError("the browser is locked down until the lift") }
        browser.forms = forms
        try await browser.load(start, method: "GET", body: nil)
        return FakeOutlinePage(browser, watch: watch)
    }

    func openFormHold() async throws -> any FormHold {
        guard lifted else { throw FakeRoomError("the browser is locked down until the lift") }
        guard holds.allSatisfy(\.isClosed) else { throw FakeRoomError("the relay serves one pipe at a time, and the hold has it") }
        let hold = FakeFormHold(browser)
        holds.append(hold)
        return hold
    }
}

// MARK: - The handoff's browser

final class FakeRoomBrowser: RoomBrowser {
    let browser: FakeBrowser
    let watch: TrafficWatch
    let rowWords: Bool

    init(_ browser: FakeBrowser, watch: TrafficWatch, rowWords: Bool) {
        self.browser = browser
        self.watch = watch
        self.rowWords = rowWords
    }

    func pages() async throws -> [BrowserPage] {
        await browser.pages()
    }

    func open(_ page: BrowserPage) async throws -> any FillerPage {
        await FakeFillerPage.make(browser, watch: watch, rowWords: rowWords)
    }

    func waitUntilAllowed(timeout: Duration) async throws -> Int { 0 }

    func evaluate(at origin: String, _ expression: String) async throws -> JSONValue? {
        throw FakeRoomError("the fake room runs no script")
    }

    func activate(_ origin: String) async throws {}

    func close() {}
}

@MainActor
final class FakeFillerPage: FillerPage {
    let browser: FakeBrowser
    let watch: TrafficWatch
    /// What the pages write beside a box, by the words in its label.
    @TaskLocal static var beside: [String: String] = [:]
    private let rowWords: Bool
    private var forms: [String: Node] = [:]
    private var buttons: [String: Node] = [:]
    private var controls: [String: Node] = [:]

    private init(_ browser: FakeBrowser, watch: TrafficWatch, rowWords: Bool) {
        self.browser = browser
        self.watch = watch
        self.rowWords = rowWords
    }

    static func make(_ browser: FakeBrowser, watch: TrafficWatch, rowWords: Bool) -> any FillerPage {
        FakeFillerPage(browser, watch: watch, rowWords: rowWords)
    }

    func origin() async throws -> String {
        guard let origin = browser.origin else { throw FakeRoomError("no page is open") }
        return origin
    }

    func forms() async throws -> [PageForm] {
        forms = [:]
        buttons = [:]
        controls = [:]
        return browser.document.descendants.filter { $0.name == "form" }.enumerated().map { index, form in
            let handle = "form-\(index)"
            forms[handle] = form
            let sent = sending(form, handle)
            let listed = browser.controls(of: form).filter { $0.name != "button" && !["submit", "button", "reset", "image"].contains(FakeBrowser.type(of: $0)) }
            return PageForm(handle: handle, method: sent.method, address: sent.address, buttons: sent.buttons, controls: listed.enumerated().map { number, node in
                let id = "\(handle)-control-\(number)"
                controls[id] = node
                var control = Self.control(node, id: id)
                if control.type == "checkbox", control.required, !node.checked { control.agreement = whole(label(node)) }
                return control
            }, set: set(form, listed, handle))
        }
    }

    /// What the form has set, as the filler's own script reads it (`SetControls`), on the kits' pages.
    private func set(_ form: Node, _ listed: [Node], _ handle: String) -> [AlreadySet] {
        let own = listed.enumerated().compactMap { number, node -> AlreadySet? in
            let type = FakeBrowser.type(of: node), id = "\(handle)-control-\(number)"
            let label = label(node)
            switch type {
            case "hidden", "file": return nil
            case "checkbox": return node.checked ? AlreadySet(control: id, type: type, label: label, state: .on) : nil
            case "radio":
                let legend = node.ancestor("fieldset")?.children.first { $0.name == "legend" }
                return node.checked ? AlreadySet(control: id, type: type, label: words(legend), state: .chosen(label)) : nil
            default:
                guard let value = node.value, !value.isEmpty else { return nil }
                if node.name == "select" {
                    let entry = node.descendants.first { $0.name == "option" && FakeBrowser.value(ofOption: $0) == value }
                    return AlreadySet(control: id, type: "select-one", label: label, state: .chosen(words(entry)))
                }
                let isDetail = ["email", "tel", "password"].contains(type) || node.attributes["autocomplete"] != nil
                return AlreadySet(control: id, type: type, label: label, state: isDetail ? .detail : .holds(value))
            }
        }
        let drawn = browser.document.descendants.filter { $0.attributes["aria-checked"] == "true" && $0.ancestor("form") === form }
        return (own + drawn.map { AlreadySet(type: $0.attributes["role"] ?? "", label: words($0), state: .on) }).map { its in
            guard whole(its.label) != its.label else { return its }
            return AlreadySet(control: its.control, type: its.type, label: whole(its.label), state: its.state, own: .init(label: its.label, state: its.state))
        }
    }

    private func words(_ node: Node?) -> String { (node?.textContent ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ") }
    private func label(_ node: Node) -> String {
        words(node.ancestor("label") ?? browser.document.descendants.first { $0.name == "label" && $0.attributes["for"] != nil && $0.attributes["for"] == node.attributes["id"] })
    }
    /// A box's own words with those beside it, where the browser reads them.
    private func whole(_ own: String) -> String { rowWords ? [own, Self.beside[own]].compactMap(\.self).joined(separator: ", ") : own }

    func agree(to control: FormControl) async throws -> Bool {
        guard let node = controls[control.id], let sentence = control.agreement, whole(label(node)) == sentence else { return false }
        node.checked = true
        return true
    }

    /// As the page's own script reads a form nobody holds: a box with the words beside it, where the browser reads those.
    func asHeld(_ form: PageForm) async throws -> HeldForm? {
        guard Self.readsAsHeld, let node = forms[form.handle], var its = reading.look(node, by: nil) else { return nil }
        for place in its.boxes.indices {
            guard let asks = its.boxes[place].asks, whole(asks.question) != asks.question else { continue }
            its.boxes[place].onSheet = FormBox(whole(asks.question), asks.kind, answers: asks.answers, isRequired: asks.isRequired)
        }
        return its
    }
    func takeOut(_ box: HeldBox, for answer: Int?, of form: PageForm) async throws -> Bool {
        let took = try await reading.takeOut(box, for: answer)
        try await Self.follows(browser)
        return took
    }
    /// What the page and its site do of themselves once something came out of the form.
    @TaskLocal static var follows: @MainActor @Sendable (FakeBrowser) async throws -> Void = { _ in }
    func words() async throws -> [String]? {
        browser.document.descendants.filter { $0.name == "#text" && $0.ancestor("script") == nil && $0.ancestor("style") == nil }.map(words).filter { !$0.isEmpty }
    }
    private lazy var reading = FakeFormHold(browser, holds: false)
    /// Whether a page's form can be read box by box.
    @TaskLocal static var readsAsHeld = true

    func again(_ form: PageForm) async throws -> PageForm {
        guard let node = forms[form.handle] else { throw FakeRoomError("no form \(form.handle)") }
        let sent = sending(node, form.handle), listed = form.controls.compactMap { controls[$0.id] }
        return PageForm(handle: form.handle, method: sent.method, address: sent.address, buttons: sent.buttons, controls: form.controls, set: set(node, listed, form.handle))
    }

    /// How a form is sent: its own method and address, and what each submit button sends.
    private func sending(_ form: Node, _ handle: String) -> (method: FormMethod, address: String, buttons: [SubmitButton]) {
        let whole = { (action: String?) in URL(string: action ?? "", relativeTo: self.browser.url)?.absoluteString ?? "" }
        let submits = browser.submits(form).enumerated().map { number, button in
            let id = "\(handle)-button-\(number)"
            buttons[id] = button.node
            let attributes = button.node.attributes, name = attributes["name"] ?? ""
            return SubmitButton(handle: id, method: button.method, name: name, value: name.isEmpty ? "" : attributes["value"] ?? "",
                                address: whole(attributes["formaction"] ?? form.attributes["action"]))
        }
        return (FormMethod(stated: form.attributes["method"]), whole(form.attributes["action"]), submits)
    }

    static func control(_ node: Node, id: String) -> FormControl {
        let type = node.name == "select" ? (node.attributes["multiple"] == nil ? "select-one" : "select-multiple")
            : node.name == "textarea" ? "textarea" : FakeBrowser.type(of: node)
        let hidden = type == "hidden"
        let options = node.descendants.filter { $0.name == "option" }.map { FormControl.Option(value: FakeBrowser.value(ofOption: $0), text: $0.textContent.trimmed) }
        return FormControl(id: id, type: type, autocomplete: node.attributes["autocomplete"], required: node.attributes["required"] != nil,
                           placeholder: node.attributes["placeholder"] ?? "", maxLength: node.attributes["maxlength"].flatMap { Int($0) }, options: options,
                           shown: !hidden, width: hidden ? 0 : 140, height: hidden ? 0 : 20, inPage: true)
    }

    func fill(_ fill: Fill) async throws {
        guard let node = controls[fill.control.id] else { throw FakeRoomError("no control \(fill.control.id)") }
        switch fill.action {
        case .type(let value):
            node.value = value.revealed
            watch.observe(Data(value.revealed.utf8))
        case .select(let optionValue):
            node.value = optionValue.revealed
            watch.observe(Data(optionValue.revealed.utf8))
        }
    }

    func readBack(_ control: FormControl) async throws -> ReadBack {
        guard let node = controls[control.id] else { throw FakeRoomError("no control \(control.id)") }
        return ReadBack(value: Sensitive(node.value ?? ""), valid: FakeBrowser.isValid(node))
    }

    func isValid(_ form: PageForm) async throws -> Bool {
        guard let node = forms[form.handle] else { throw FakeRoomError("no form \(form.handle)") }
        return browser.controls(of: node).allSatisfy(FakeBrowser.isValid)
    }

    func submit(_ form: PageForm, timeout: Duration) async throws -> EndpointAnswer {
        guard let node = forms[form.handle] else { throw FakeRoomError("no form \(form.handle)") }
        if let answer = browser.answer { return try answer() }
        if browser.holder != nil { throw FakeRoomError("nothing loads: the page still holds its forms") }
        // By the button that posts it, or as itself, as `requestSubmit()` sends it.
        try await browser.submit(node, by: form.pressed.flatMap { buttons[$0.handle] })
        guard let url = browser.url, let origin = browser.origin else { throw FakeRoomError("the submit left no page") }
        return EndpointAnswer(status: browser.status, url: origin + (url.path.isEmpty ? "/" : url.path))
    }

    func close() async {}
}

// MARK: - The browser

/// One tab: the page it shows, its controls' values, its cookies, and where it reported each
/// element with an id.
@MainActor
final class FakeBrowser {
    /// Where the window's content starts below the toolbar, in screen points.
    static let chrome = 80
    /// `FakeRooms.answer`.
    var answer: (@MainActor () throws -> EndpointAnswer)?
    /// `FakeRooms.lost`.
    var lost: Set<String> = []
    /// The path whose form a page sends by itself, once, as soon as it's shown.
    var sendsByItself: String?
    /// `FakeRooms.calls`.
    var calls: [String: String] = [:]
    /// An empty tab, and the same with something on the page: all the fake's screenshots tell.
    nonisolated static let blank = picture(page: false), shown = picture(page: true)
    /// What a page of a site looks like, whichever it is.
    var page = FakeBrowser.shown
    nonisolated static func picture(page: Bool, words: [String] = []) -> Data {
        let context = CGContext(data: nil, width: 1280, height: 800, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1280, height: 800))
        if page {
            context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
            context.fill(CGRect(x: 200, y: 300, width: 400, height: 40))
        }
        for (place, line) in words.enumerated() {
            let font = CTFontCreateWithName("Helvetica" as CFString, 36, nil)
            let text = CFAttributedStringCreate(nil, line as CFString, [kCTFontAttributeName: font] as CFDictionary)!
            context.textPosition = CGPoint(x: 100, y: 700 - 80 * place)
            CTLineDraw(CTLineCreateWithAttributedString(text), context)
        }
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
        return data as Data
    }

    struct Box {
        let node: Node
        let x: Int, y: Int, width: Int, height: Int
        func contains(_ px: Int, _ py: Int) -> Bool { abs(px - x) * 2 <= width && abs(py - y) * 2 <= height }
    }

    let egress: EgressProxy
    private(set) var url: URL?
    private(set) var status = 0
    private(set) var document = Node("#document")
    private(set) var boxes: [Box] = []
    /// Every page shown, as method, URL and status, for a test to read.
    private(set) var visits: [String] = []
    var opensALine = false
    private var cookies: [String: [String: String]] = [:]
    /// The tabs opened beside its own to look at a page, signed in as it is, and whether this is one that's closed again.
    private(set) var looks: [FakeBrowser] = []
    var isClosed = false
    func beside() -> FakeBrowser {
        let made = FakeBrowser(egress: egress)
        (made.cookies, made.calls, made.sendsByItself) = (cookies, calls, sendsByItself)
        looks.append(made)
        return made
    }
    /// A page a test already has, as if this tab had asked for it.
    func holds(_ html: String, at path: String) { (url, status, document) = (URL(string: "http://site.test" + path), 200, MiniHTML.parse(html)) }
    /// Its page and what its boxes hold.
    var now: String {
        let boxes = document.descendants.filter { ["input", "select", "textarea"].contains($0.name) }
        return "\(url?.absoluteString ?? "") \(boxes.map { "\($0.value ?? "") \($0.checked)" })"
    }
    private(set) var focused: Node? { didSet { typedDate = "" } }
    /// The keys typed in the focused date box, as the room's browser takes them: its month, its day
    /// and its year in turn. The box holds a date once they make one, and nothing before.
    private var typedDate = ""
    private var address: String?
    private var replaceNext = false

    /// A page as a tab keeps it: brought back it's as it was, with nothing asked of its site.
    @MainActor private struct Kept { var url: URL?, status = 0, document = Node("#document"), boxes: [Box] = [] }
    @MainActor private struct Tab { var page = Kept(), behind: [Kept] = [], ahead: [Kept] = [] }
    /// Its tabs; the front one's page is what's shown, and `page` here is as it was left.
    private var tabs = [Tab()], front = 0, closed: [Tab] = []
    private var shows: Kept {
        get { Kept(url: url, status: status, document: document, boxes: boxes) }
        set { (url, status, document, boxes, focused, address) = (newValue.url, newValue.status, newValue.document, newValue.boxes, nil, nil) }
    }
    private func turn(to tab: Int) {
        guard tabs.indices.contains(tab) else { return }
        tabs[front].page = shows
        front = tab
        shows = tabs[tab].page
    }
    private func closeTab() {
        tabs[front].page = shows
        closed.append(tabs.remove(at: front))
        // With its last tab the browser goes, and comes back with nothing.
        if tabs.isEmpty { (tabs, cookies) = ([Tab()], [:]) }
        front = min(front, tabs.count - 1)
        shows = tabs[front].page
    }
    private func turnBack() {
        guard let page = tabs[front].behind.popLast() else { return }
        tabs[front].ahead.append(shows)
        shows = page
    }
    private func turnAhead() {
        guard let page = tabs[front].ahead.popLast() else { return }
        tabs[front].behind.append(shows)
        shows = page
    }

    init(egress: EgressProxy) {
        self.egress = egress
    }

    var origin: String? { url.flatMap { Origin.of($0.absoluteString) } }

    func pages() -> [BrowserPage] {
        url.map { [BrowserPage(id: "fake-tab", url: $0.absoluteString)] } ?? []
    }

    // MARK: Input

    func act(_ action: Door.Action) async throws {
        switch action {
        case .key(let combination) where lost.contains(combination.lowercased()):
            break
        case .key(let combination):
            switch combination.lowercased() {
            case "ctrl+t":
                tabs.append(Tab())
                turn(to: tabs.count - 1)
                address = ""
            case "ctrl+w": closeTab()
            case let tab where tab.hasPrefix("ctrl+") && tab.last?.wholeNumberValue.map { (1...8).contains($0) } == true:
                turn(to: Int(String(tab.last!))! - 1)
            // The last one closed again, as it was: its site let its pages be kept.
            case "ctrl+shift+t":
                guard let tab = closed.popLast() else { break }
                tabs.append(tab)
                turn(to: tabs.count - 1)
            case "alt+left": turnBack()
            case "alt+right": turnAhead()
            case "ctrl+l":
                address = ""
                focused = nil
            case "return", "kp_enter":
                try await enter()
            case "backspace":
                if let typed = address { address = String(typed.dropLast()) } else if let focused, Self.type(of: focused) == "date" {
                    focused.value = ""
                    typedDate = ""
                } else if let focused { focused.value = String((focused.value ?? "").dropLast()) }
            case "ctrl+a":
                replaceNext = true
            default:
                break
            }
        case .type(let text):
            for character in text {
                if character == "\n" {
                    try await enter()
                } else if address != nil {
                    address?.append(character)
                } else if let focused, Self.type(of: focused) == "date" {
                    if character.isNumber { typedDate.append(character) }
                    focused.value = Self.date(typed: typedDate)
                } else if let focused, Self.takesText(focused) {
                    if replaceNext { focused.value = "" }
                    focused.value = (focused.value ?? "") + String(character)
                }
                replaceNext = false
            }
        case .click(let x, let y, _, _):
            address = nil
            replaceNext = false
            guard let hit = boxes.last(where: { $0.contains(x, y) })?.node else {
                focused = nil
                return
            }
            try await activate(hit)
        case .move, .drag, .scroll, .wait:
            break
        }
    }

    private func enter() async throws {
        if let typed = address {
            address = nil
            guard let target = URL(string: typed.contains("://") ? typed : "http://" + typed) else { return }
            try await load(target, method: "GET", body: nil)
        } else if let focused {
            if focused.name == "textarea" {
                focused.value = (focused.value ?? "") + "\n"
            } else if let form = form(of: focused) {
                try await press(form, by: defaultButton(form))
            }
        }
    }

    func activate(_ node: Node) async throws {
        var target = node
        if let label = node.ancestor("label") {
            if let id = label.attributes["for"], let control = element(id) {
                target = control
            } else if let control = label.descendants.first(where: { ["input", "select", "textarea"].contains($0.name) }) {
                target = control
            }
        }
        if let link = target.ancestor("a"), let href = link.attributes["href"], let destination = resolve(href) {
            focused = nil
            heard?(link, true, false)
            try await load(destination, method: "GET", body: nil)
            return
        }
        if let button = target.ancestor("button") {
            focused = nil
            heard?(button, false, false)
            if (button.attributes["type"] ?? "submit").lowercased() == "submit", let form = form(of: button) {
                try await press(form, by: button)
            }
            return
        }
        guard ["input", "select", "textarea"].contains(target.name) else {
            focused = nil
            return
        }
        switch Self.type(of: target) {
        case "submit", "image":
            if let form = form(of: target) { try await press(form, by: target) }
        case "radio":
            let name = target.attributes["name"]
            for other in document.descendants where other.name == "input" && Self.type(of: other) == "radio" && other.attributes["name"] == name {
                other.checked = false
            }
            target.checked = true
        case "checkbox":
            target.checked.toggle()
        default:
            focused = target
        }
    }

    // MARK: Forms

    func element(_ id: String) -> Node? {
        document.descendants.first { $0.attributes["id"] == id }
    }

    func form(of node: Node) -> Node? {
        if let id = node.attributes["form"] { return element(id) }
        return node.ancestor("form")
    }

    /// The form's controls, in the document's order.
    func controls(of form: Node) -> [Node] {
        document.descendants.filter { ["input", "select", "textarea", "button"].contains($0.name) && self.form(of: $0) === form }
    }

    func defaultButton(_ form: Node) -> Node? {
        controls(of: form).first(where: Self.isSubmit)
    }

    /// The form's submit buttons, and what each sends it by: its own method, or the form's.
    func submits(_ form: Node) -> [(node: Node, method: FormMethod)] {
        controls(of: form).filter(Self.isSubmit).map { ($0, FormMethod(stated: $0.attributes["formmethod"] ?? form.attributes["method"])) }
    }

    static func isSubmit(_ node: Node) -> Bool {
        node.name == "button" ? (node.attributes["type"] ?? "submit").lowercased() == "submit" : ["submit", "image"].contains(type(of: node))
    }

    static func type(of node: Node) -> String {
        node.name == "input" ? (node.attributes["type"] ?? "text").lowercased() : node.name
    }

    static func takesText(_ node: Node) -> Bool {
        node.name == "textarea" || (node.name == "input" && !["submit", "button", "reset", "image", "radio", "checkbox", "hidden", "file"].contains(type(of: node)))
    }

    /// The date that a date box's keys make, as its page sends it; empty when they make none.
    static func date(typed: String) -> String {
        guard typed.count == 8 else { return "" }
        return CalendarDay("\(typed.suffix(4))-\(typed.prefix(2))-\(typed.dropFirst(2).prefix(2))")?.description ?? ""
    }

    static func value(ofOption option: Node) -> String {
        option.attributes["value"] ?? option.textContent.trimmed
    }

    /// As the control's own validation says: required and empty, an email with no "@", or longer
    /// than its limit, fails.
    static func isValid(_ node: Node) -> Bool {
        let value = node.value ?? ""
        if node.attributes["required"] != nil {
            let empty = ["radio", "checkbox"].contains(type(of: node)) ? !node.checked : value.isEmpty
            if empty { return false }
        }
        if type(of: node) == "email", !value.isEmpty, !value.contains("@") { return false }
        if let limit = node.attributes["maxlength"].flatMap({ Int($0) }), value.count > limit { return false }
        return true
    }

    /// Whether a request may leave, asked before each (`FakePressHold`). One that may not leaves the page as it is.
    var gate: (@MainActor (_ method: String, _ target: URL, _ body: String?) async -> Bool)?
    /// Hears what's pressed on the page, and that another page stands in the tab.
    var heard: ((_ pressed: Node?, _ isLink: Bool, _ goes: Bool) -> Void)?

    /// Takes a press that would submit a form, in place of the submitting (`FakeFormHold`).
    var holder: ((_ form: Node, _ button: Node?) -> Void)?

    /// Hears each form that goes, for as long as the outline's pipe is open.
    var forms: FormWatch?

    private func press(_ form: Node, by button: Node?) async throws {
        heard?(button ?? form, false, false)
        if let holder { holder(form, button) } else { try await submit(form, by: button) }
    }

    /// Submits `form` as a person would, with `submitter`'s name and value among its entries.
    func submit(_ form: Node, by submitter: Node?) async throws {
        forms?.heard(FakeFormHold.isUnreadable ? nil : FakeFormHold(self, holds: false).look(form, by: submitter))
        var pairs: [(String, String)] = []
        for control in controls(of: form) where control.attributes["disabled"] == nil {
            guard let name = control.attributes["name"], !name.isEmpty else { continue }
            switch Self.type(of: control) {
            case "button", "submit", "image", "reset":
                if control === submitter { pairs.append((name, control.attributes["value"] ?? "")) }
            case "radio", "checkbox":
                if control.checked { pairs.append((name, control.attributes["value"] ?? "on")) }
            case "file":
                break
            default:
                pairs.append((name, control.value ?? ""))
            }
        }
        let body = pairs.map { "\(Self.formEncoded($0.0))=\(Self.formEncoded($0.1))" }.joined(separator: "&")
        let method = (submitter?.attributes["formmethod"] ?? form.attributes["method"] ?? "get").uppercased()
        let action = submitter?.attributes["formaction"] ?? form.attributes["action"] ?? ""
        guard let target = action.isEmpty ? url : resolve(action) else { throw FakeRoomError("the form has nowhere to go") }
        if method == "POST" {
            try await load(target, method: "POST", body: body)
        } else {
            var parts = URLComponents(url: target, resolvingAgainstBaseURL: true)
            parts?.percentEncodedQuery = body
            guard let query = parts?.url else { throw FakeRoomError("the form's query made no URL") }
            try await load(query, method: "GET", body: nil)
        }
    }

    static func formEncoded(_ text: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789*-._ ")
        return (text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text).replacingOccurrences(of: " ", with: "+")
    }

    func resolve(_ href: String) -> URL? {
        URL(string: href, relativeTo: url)?.absoluteURL
    }

    // MARK: Loading

    /// Loads `target`, following redirects, and shows the page it ends at.
    func load(_ target: URL, method: String, body: String?) async throws {
        var target = target, method = method, body = body
        for _ in 0..<6 {
            if let gate, await !gate(method, target, body) { return }
            let response = try await fetch(target, method: method, body: body)
            if [301, 302, 303, 307, 308].contains(response.status), let location = response.header("location"),
               let next = URL(string: location, relativeTo: target)?.absoluteURL {
                if ![307, 308].contains(response.status) {
                    method = "GET"
                    body = nil
                }
                target = next
                continue
            }
            try await show(response, at: target, method: method)
            return
        }
        throw FakeRoomError("more than five redirects from \(target)")
    }

    private func show(_ response: HTTPResponseData, at target: URL, method: String) async throws {
        if url != nil { tabs[front].behind.append(shows) }
        tabs[front].ahead = []
        url = target
        status = response.status
        visits.append("\(method) \(target.absoluteString) → \(response.status)")
        document = MiniHTML.parse(calls.reduce(String(decoding: response.body, as: UTF8.self)) { page, its in
            page.replacingOccurrences(of: "<span>\(its.key)</span></label>", with: "<span>\(its.value)</span></label>")
        })
        focused = nil
        address = nil
        for node in document.descendants {
            switch node.name {
            case "input": node.value = node.attributes["value"] ?? ""; node.checked = node.attributes["checked"] != nil
            case "textarea": node.value = node.textContent
            case "select":
                let options = node.descendants.filter { $0.name == "option" }
                node.value = (options.first { $0.attributes["selected"] != nil } ?? options.first).map(Self.value(ofOption:)) ?? ""
            default: break
            }
        }
        layOut()
        heard?(nil, false, false)
        // Check mode: the page's script reports where its elements are, as Chromium runs it.
        if document.descendants.contains(where: { $0.name == "script" && $0.text.contains("/__layout?") }) {
            try await reportLayout()
        }
        if let path = sendsByItself, let form = document.descendants.first(where: { $0.name == "form" && $0.attributes["action"].flatMap(resolve)?.path == path }) {
            sendsByItself = nil
            try await submit(form, by: submits(form).first?.node)
        }
    }

    /// Each shown element with an id gets a cell of a grid below the toolbar, 30 to a column.
    private func layOut() {
        let shown = document.descendants.filter { $0.attributes["id"] != nil && Self.isShown($0) }
        boxes = shown.prefix(240).enumerated().map { index, node in
            Box(node: node, x: 20 + (index / 30) * 150 + 70, y: Self.chrome + 10 + (index % 30) * 22 + 10, width: 140, height: 20)
        }
    }

    static func isShown(_ node: Node) -> Bool {
        var current: Node? = node
        while let element = current {
            if ["head", "script", "style", "template", "title"].contains(element.name) || element.attributes["hidden"] != nil { return false }
            if element.name == "input" && type(of: element) == "hidden" { return false }
            current = element.parent
        }
        return true
    }

    private func reportLayout() async throws {
        guard let url, let parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return }
        var items = [("page", parts.percentEncodedPath.removingPercentEncoding.map { $0.isEmpty ? "/" : $0 } ?? "/" + (parts.query.map { "?" + $0 } ?? "")),
                     ("ox", "0"), ("oy", String(Self.chrome))]
        if let query = parts.query { items[0].1 += "?" + query }
        for box in boxes {
            if let id = box.node.attributes["id"] { items.append((id, "\(box.x),\(box.y),\(box.width),\(box.height)")) }
        }
        for node in document.descendants {
            for (name, value) in node.attributes where name.hasPrefix("data-eval-") {
                let words = name.dropFirst("data-".count).split(separator: "-")
                items.append((words.first.map(String.init)! + words.dropFirst().map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(), value))
            }
        }
        let query = items.map { "\(Self.formEncoded($0.0))=\(Self.formEncoded($0.1))" }.joined(separator: "&")
        guard let report = URL(string: "/__layout?" + query, relativeTo: url)?.absoluteURL else { return }
        if let gate, await !gate("GET", report, nil) { return }
        _ = try await fetch(report, method: "GET", body: nil)
    }

    /// One request, through the room's egress proxy, with the tab's cookies.
    private func fetch(_ target: URL, method: String, body: String?) async throws -> HTTPResponseData {
        guard let host = target.host?.lowercased(), let parts = URLComponents(url: target, resolvingAgainstBaseURL: true) else {
            throw FakeRoomError("no host in \(target)")
        }
        let port = UInt16(target.port ?? 80)
        let path = (parts.percentEncodedPath.isEmpty ? "/" : parts.percentEncodedPath) + (parts.percentEncodedQuery.map { "?" + $0 } ?? "")
        var lines = ["\(method) \(path) HTTP/1.1", "Host: \(host)" + (target.port.map { ":\($0)" } ?? ""),
                     "User-Agent: Mozilla/5.0 (X11; Linux x86_64) Threshold fake room", "Accept: text/html,*/*", "Connection: close"]
        if let jar = cookies[host], !jar.isEmpty {
            lines.append("Cookie: " + jar.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "; "))
        }
        let payload = Data((body ?? "").utf8)
        if method == "POST" {
            lines += ["Content-Type: application/x-www-form-urlencoded", "Content-Length: \(payload.count)", "Origin: \(Origin.of(target.absoluteString) ?? "null")"]
        }
        let request = Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8) + payload
        let egress = egress
        let raw = try await SocksWire.answer(egress, host: host, port: port, request: request)
        let response = try HTTPResponseData(raw)
        for (name, value) in response.headers where name.lowercased() == "set-cookie" {
            let pair = value.split(separator: ";", maxSplits: 1).first.map(String.init) ?? ""
            if let equals = pair.firstIndex(of: "=") {
                cookies[host, default: [:]][pair[..<equals].trimmed] = String(pair[pair.index(after: equals)...])
            }
        }
        return response
    }
}

// MARK: - The wire

/// A response as the wire brought it.
struct HTTPResponseData: Sendable {
    var status: Int
    var headers: [(String, String)]
    var body: Data

    init(_ raw: Data) throws {
        guard let end = raw.range(of: Data("\r\n\r\n".utf8)) else { throw FakeRoomError("a response with no head") }
        let head = String(decoding: raw[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let statusLine = head.first?.split(separator: " ") ?? []
        guard statusLine.count >= 2, let status = Int(statusLine[1]) else { throw FakeRoomError("a response with no status: \(head.first ?? "")") }
        self.status = status
        headers = head.dropFirst().compactMap { line in
            line.firstIndex(of: ":").map { (String(line[..<$0]), line[line.index(after: $0)...].trimmed) }
        }
        var body = Data(raw[end.upperBound...])
        if headers.contains(where: { $0.0.lowercased() == "transfer-encoding" && $0.1.lowercased().contains("chunked") }) {
            body = Self.unchunked(body)
        }
        self.body = body
    }

    func header(_ name: String) -> String? {
        headers.first { $0.0.lowercased() == name }?.1
    }

    static func unchunked(_ data: Data) -> Data {
        var out = Data(), rest = data[...]
        while let lineEnd = rest.range(of: Data("\r\n".utf8)) {
            let size = Int(String(decoding: rest[..<lineEnd.lowerBound], as: UTF8.self).split(separator: ";").first.map(String.init) ?? "", radix: 16) ?? 0
            guard size > 0, rest.distance(from: lineEnd.upperBound, to: rest.endIndex) >= size else { break }
            let start = lineEnd.upperBound
            out.append(rest[start..<rest.index(start, offsetBy: size)])
            rest = rest[min(rest.index(start, offsetBy: size + 2), rest.endIndex)...]
        }
        return out
    }
}

/// The guest's side of the egress proxy: SOCKS5 CONNECT by name over one end of a socket pair,
/// the proxy serving the other, then one HTTP exchange.
enum SocksWire {
    /// One exchange, on a thread of its own: it blocks until the answer is whole. The mock sites
    /// answer on Swift's own few threads, one a core, so as many exchanges waiting on those would
    /// leave none to answer them.
    static func answer(_ egress: EgressProxy, host: String, port: UInt16, request: Data) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            Thread.detachNewThread {
                continuation.resume(with: Result { try exchange(egress, host: host, port: port, request: request) })
            }
        }
    }

    static func exchange(_ egress: EgressProxy, host: String, port: UInt16, request: Data) throws -> Data {
        var pair: [Int32] = [-1, -1]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0 else { throw FakeRoomError("socketpair failed: \(errno)") }
        egress.serve(pair[0])
        let socket = pair[1]
        defer { Darwin.close(socket) }
        var on: Int32 = 1
        setsockopt(socket, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        // A minute: every suite at once can keep a site from answering for longer than its page takes.
        var timeout = timeval(tv_sec: 60, tv_usec: 0)
        setsockopt(socket, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        try send(socket, [5, 1, 0])
        guard try receive(socket, 2) == [5, 0] else { throw FakeRoomError("the egress proxy refused the greeting") }
        let name = Array(host.utf8)
        try send(socket, [5, 1, 0, 3, UInt8(name.count)] + name + [UInt8(port >> 8), UInt8(port & 0xFF)])
        let reply = try receive(socket, 10)
        guard reply[1] == 0 else { throw FakeRoomError("the egress proxy refused \(host):\(port) (SOCKS reply \(reply[1]))") }

        try send(socket, Array(request))
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while true {
            let count = Darwin.read(socket, &buffer, buffer.count)
            if count > 0 {
                data.append(contentsOf: buffer[0..<count])
                if isComplete(data) { break }
            } else if count == 0 {
                break
            } else if errno != EINTR {
                throw FakeRoomError("reading \(host)'s answer failed: \(errno)")
            }
        }
        return data
    }

    /// Whether `data` holds a whole response: a head, then as much body as it says, or none for
    /// a 204 or a 304.
    static func isComplete(_ data: Data) -> Bool {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { return false }
        let head = String(decoding: data[..<end.lowerBound], as: UTF8.self).lowercased().components(separatedBy: "\r\n")
        if let status = head.first?.split(separator: " ").dropFirst().first, ["204", "304"].contains(String(status)) { return true }
        guard let line = head.first(where: { $0.hasPrefix("content-length:") }), let length = Int(line.dropFirst("content-length:".count).trimmed) else {
            return false
        }
        return data.count - end.upperBound >= length
    }

    static func send(_ socket: Int32, _ bytes: [UInt8]) throws {
        var sent = 0
        while sent < bytes.count {
            let count = bytes[sent...].withUnsafeBytes { Darwin.write(socket, $0.baseAddress, $0.count) }
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { throw FakeRoomError("writing to the egress proxy failed: \(errno)") }
            sent += count
        }
    }

    static func receive(_ socket: Int32, _ wanted: Int) throws -> [UInt8] {
        var out: [UInt8] = []
        var buffer = [UInt8](repeating: 0, count: wanted)
        while out.count < wanted {
            let count = Darwin.read(socket, &buffer, wanted - out.count)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { throw FakeRoomError("the egress proxy closed the connection") }
            out += buffer[0..<count]
        }
        return out
    }
}

// MARK: - The pages

/// An element or a text, with what a control holds now.
@MainActor
final class Node {
    let name: String
    var attributes: [String: String]
    var children: [Node] = []
    weak var parent: Node?
    /// A text's text, or a script's or style's source.
    var text = ""
    /// A control's value now.
    var value: String?
    var checked = false

    init(_ name: String, _ attributes: [String: String] = [:]) {
        self.name = name
        self.attributes = attributes
    }

    var descendants: [Node] { children.flatMap { [$0] + $0.descendants } }

    var textContent: String { name == "#text" ? text : children.map(\.textContent).joined() }

    /// The nearest element named `name`, itself included.
    func ancestor(_ name: String) -> Node? {
        var current: Node? = self
        while let element = current {
            if element.name == name { return element }
            current = element.parent
        }
        return nil
    }
}

/// Just enough HTML for the mock sites' pages: elements, attributes, text, comments and raw
/// text, with the common entities.
@MainActor
enum MiniHTML {
    static let void: Set<String> = ["area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr"]
    static let raw: Set<String> = ["script", "style", "textarea", "title"]
    /// An open element a new one of these names closes.
    static let closedBy: [String: Set<String>] = ["option": ["option"], "li": ["li"], "p": ["p", "div", "form", "ul", "ol", "table", "h1", "h2", "h3"]]

    static func parse(_ html: String) -> Node {
        let c = Array(html)
        let root = Node("#document")
        var stack = [root]
        var i = 0

        func starts(_ prefix: String, at index: Int) -> Bool {
            let p = Array(prefix)
            return index + p.count <= c.count && String(c[index..<index + p.count]).lowercased() == prefix
        }
        func find(_ needle: String, from index: Int) -> Int? {
            var j = index
            while j < c.count {
                if starts(needle, at: j) { return j }
                j += 1
            }
            return nil
        }
        func append(_ node: Node) {
            node.parent = stack.last
            stack.last!.children.append(node)
        }

        while i < c.count {
            guard c[i] == "<" else {
                var j = i
                while j < c.count, c[j] != "<" { j += 1 }
                let text = Node("#text")
                text.text = decode(String(c[i..<j]))
                append(text)
                i = j
                continue
            }
            if starts("<!--", at: i) {
                i = (find("-->", from: i + 4) ?? c.count) + 3
                continue
            }
            if starts("<!", at: i) || starts("<?", at: i) {
                i = (find(">", from: i) ?? c.count) + 1
                continue
            }
            if starts("</", at: i) {
                let end = find(">", from: i) ?? c.count
                let name = String(c[min(i + 2, end)..<end]).trimmed.lowercased()
                if let index = stack.lastIndex(where: { $0.name == name }), index > 0 { stack.removeSubrange(index...) }
                i = end + 1
                continue
            }
            var j = i + 1
            var name = ""
            while j < c.count, !c[j].isWhitespace, c[j] != ">", c[j] != "/" {
                name.append(c[j])
                j += 1
            }
            guard !name.isEmpty else {
                let text = Node("#text")
                text.text = "<"
                append(text)
                i += 1
                continue
            }
            name = name.lowercased()
            var attributes: [String: String] = [:]
            var selfClosing = false
            while j < c.count {
                while j < c.count, c[j].isWhitespace { j += 1 }
                guard j < c.count else { break }
                if c[j] == ">" {
                    j += 1
                    break
                }
                if c[j] == "/" {
                    selfClosing = true
                    j += 1
                    continue
                }
                var key = ""
                while j < c.count, !c[j].isWhitespace, c[j] != "=", c[j] != ">", c[j] != "/" {
                    key.append(c[j])
                    j += 1
                }
                while j < c.count, c[j].isWhitespace { j += 1 }
                var value = ""
                if j < c.count, c[j] == "=" {
                    j += 1
                    while j < c.count, c[j].isWhitespace { j += 1 }
                    if j < c.count, c[j] == "\"" || c[j] == "'" {
                        let quote = c[j]
                        j += 1
                        while j < c.count, c[j] != quote {
                            value.append(c[j])
                            j += 1
                        }
                        j += 1
                    } else {
                        while j < c.count, !c[j].isWhitespace, c[j] != ">" {
                            value.append(c[j])
                            j += 1
                        }
                    }
                }
                if !key.isEmpty { attributes[key.lowercased()] = decode(value) }
                if key.isEmpty { j += 1 }
            }
            if let closes = closedBy[name], let open = stack.last, open !== root, closes.contains(name) || closedBy[open.name]?.contains(name) == true,
               open.name == name || closedBy[open.name] != nil {
                stack.removeLast()
            }
            let node = Node(name, attributes)
            append(node)
            if raw.contains(name) {
                let close = find("</\(name)", from: j) ?? c.count
                let inner = String(c[min(j, close)..<close])
                if name == "textarea" || name == "title" {
                    let text = Node("#text")
                    text.text = decode(inner)
                    text.parent = node
                    node.children.append(text)
                } else {
                    node.text = inner
                }
                i = (find(">", from: close) ?? c.count) + 1
                continue
            }
            if !void.contains(name) && !selfClosing { stack.append(node) }
            i = j
        }
        return root
    }

    static let named: [String: String] = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}", "times": "×", "middot": "·",
                                          "ndash": "–", "mdash": "—", "hellip": "…", "pound": "£", "euro": "€", "rarr": "→", "larr": "←", "rsquo": "’", "lsquo": "‘"]

    static func decode(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var out = ""
        var index = text.startIndex
        while index < text.endIndex {
            if text[index] == "&", let semicolon = text[index...].prefix(12).firstIndex(of: ";") {
                let entity = String(text[text.index(after: index)..<semicolon])
                var replacement = named[entity]
                if replacement == nil, entity.hasPrefix("#") {
                    let digits = entity.dropFirst()
                    let scalar = digits.lowercased().hasPrefix("x") ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
                    replacement = scalar.flatMap(Unicode.Scalar.init).map { String($0) }
                }
                if let replacement {
                    out += replacement
                    index = text.index(after: semicolon)
                    continue
                }
            }
            out.append(text[index])
            index = text.index(after: index)
        }
        return out
    }
}

extension StringProtocol {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
