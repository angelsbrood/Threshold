import Foundation
import MockEndpoint

/// A small browser for the kit's own pages (milestone 7, B2), for the self-check: it keeps the
/// session's cookie, follows a redirect as a browser does, and acts on a page by element id as
/// a person would: a link followed, a choice's label clicked, a box typed into, a form's button
/// pressed, which posts the form's controls in document order, encoded as Chrome encodes them,
/// and refuses while a required control is empty. It reads only the kit's markup, which keeps
/// one element to a tag and quotes every attribute. It runs no script: what a page's own would ask or send by
/// itself as a box is filled in (`KitLive`) it reads from the same attributes, and sends before the next step.
public final class KitBrowser {
    public struct Page: Sendable {
        public var path: String
        public var status: Int
        public var html: String
        /// Every opening tag, in order, parsed once.
        let all: [KitBrowser.Element]

        init(path: String, status: Int, html: String) {
            self.path = path
            self.status = status
            self.html = html
            all = KitBrowser.elements(in: html)
        }

        /// The element with `id`, as its tag's name and attributes, or nil.
        public func element(_ id: String) -> KitBrowser.Element? {
            all.first { $0.attributes["id"] == id }
        }

        /// Every element whose id starts with `prefix`.
        public func elements(prefix: String) -> [KitBrowser.Element] {
            all.filter { $0.attributes["id"]?.hasPrefix(prefix) ?? false }
        }

        /// A `data-eval-*` label anywhere on the page, by its name in kebab case.
        public func label(_ name: String) -> String? {
            all.lazy.compactMap { $0.attributes["data-eval-\(name)"] }.first
        }

        /// The text inside the element with `id`, tags taken out.
        public func text(_ id: String) -> String? {
            guard let element = element(id), let close = html.range(of: "</\(element.tag)>", range: element.range.upperBound..<html.endIndex) else { return nil }
            return KitBrowser.unescape(String(html[element.range.upperBound..<close.lowerBound]).replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        /// Every form on the page, in order, each with its controls as a browser reads them and
        /// never a value (milestone 9, the planner's 17:12: the controls a filler's plan reads).
        public var forms: [KitBrowser.Form] {
            KitBrowser.forms(all, in: html).map { form in
                KitBrowser.Form(id: form.open.attributes["id"], method: form.open.attributes["method"], action: form.open.attributes["action"] ?? path,
                                buttons: KitBrowser.buttons(all, inside: form.inner).map(KitBrowser.Button.init), controls: KitBrowser.controls(all, inside: form.inner).map(KitBrowser.Control.init))
            }
        }
    }

    public struct Element: Sendable {
        public var tag: String
        public var attributes: [String: String]
        var range: Range<String.Index>
    }

    /// A form as a browser reads it: its id, the method it states, or nil, where it's sent, and its
    /// submit buttons and its controls, in document order.
    public struct Form: Sendable, Equatable, Codable {
        public var id: String?
        public var method: String?
        public var action: String
        public var buttons: [Button]
        public var controls: [Control]

        public init(id: String?, method: String?, action: String, buttons: [Button], controls: [Control]) {
            self.id = id
            self.method = method
            self.action = action
            self.buttons = buttons
            self.controls = controls
        }
    }

    /// A form's submit button: its id, its name and value, and the method and address it states
    /// for itself, or nil for each it doesn't.
    public struct Button: Sendable, Equatable, Codable {
        public var id: String?
        public var name: String?
        public var value: String?
        public var method: String?
        public var action: String?

        public init(id: String?, name: String? = nil, value: String? = nil, method: String? = nil, action: String? = nil) {
            self.id = id
            self.name = name
            self.value = value
            self.method = method
            self.action = action
        }

        init(_ element: Element) {
            self.init(id: element.attributes["id"], name: element.attributes["name"], value: element.attributes["value"],
                      method: element.attributes["formmethod"], action: element.attributes["formaction"])
        }
    }

    /// A form's control as a browser reads it, without its value: its id and name, its type as
    /// the `type` IDL value gives it ("text", "email", "date", "file", "hidden", "radio",
    /// "select-one", "textarea"…), its `autocomplete` attribute as written, and whether it's
    /// required.
    public struct Control: Sendable, Equatable, Codable {
        public var id: String?
        public var name: String?
        public var type: String
        public var autocomplete: String?
        public var required: Bool

        public init(id: String?, name: String?, type: String, autocomplete: String?, required: Bool) {
            self.id = id
            self.name = name
            self.type = type
            self.autocomplete = autocomplete
            self.required = required
        }

        init(_ element: Element) {
            let type: String
            switch element.tag {
            case "select": type = element.attributes["multiple"] == nil ? "select-one" : "select-multiple"
            case "textarea": type = "textarea"
            default: type = element.attributes["type"]?.lowercased() ?? "text"
            }
            self.init(id: element.attributes["id"], name: element.attributes["name"], type: type, autocomplete: element.attributes["autocomplete"],
                      required: element.attributes["required"] != nil)
        }
    }

    public struct Failure: Error, CustomStringConvertible {
        public var description: String
    }

    /// One request the browser made, and the status it got.
    public struct Exchange: Sendable, Equatable {
        public var method: String
        public var path: String
        public var body: String?
        public var status: Int
    }

    /// What a request gets back: its status, the headers a browser reads (`Location`,
    /// `Set-Cookie`), and its body.
    public struct Answer: Sendable {
        public var status: Int
        public var headers: [String: String]
        public var body: String

        public init(status: Int, headers: [String: String], body: String) {
            self.status = status
            self.headers = headers
            self.body = body
        }
    }

    /// Sends one request: method, path, headers and body.
    public typealias Transport = (String, String, [String: String], String?) async throws -> Answer

    let transport: Transport
    private var cookie: String?
    /// The page the browser shows.
    public private(set) var page: Page?
    /// Every request made, in order.
    public private(set) var exchanges: [Exchange] = []
    /// Each answer's body, beside `exchanges` (milestone 9, A2: what pins the kit's pages while
    /// its engine changes).
    public private(set) var bodies: [String] = []
    /// What's been typed or chosen on the page shown, by control name, and the names checked.
    private var values: [String: String] = [:]
    /// The boxes ticked or unticked on it since it was served.
    private var ticks: [String: Bool] = [:]
    /// The files chosen for the page's file controls, by name (C5): a name, a type and text.
    private var files: [String: (name: String, type: String, text: String)] = [:]
    /// What the page asks or sends by itself, still to go; and the box somebody is in, whose check goes as they leave it.
    private var waiting: [(method: String, path: String, body: String?)] = []
    private var isIn: (box: Element, holds: String)?

    public init(transport: @escaping Transport) {
        self.transport = transport
    }

    /// The page at `path`, as the address bar loads it.
    @discardableResult
    public func open(_ path: String) async throws -> Page {
        try await settle()
        return try await load("GET", path, body: nil)
    }

    /// A click on `id`: a link followed, a choice's label checked, a form's button pressed.
    @discardableResult
    public func click(_ id: String) async throws -> Page {
        guard let page else { throw Failure(description: "no page is open") }
        guard let element = page.element(id) else { throw Failure(description: "\(page.path) has no \(id)") }
        if let path = page.all.first(where: { $0.tag == "body" })?.attributes["data-counts"] {
            leave()
            waiting.append(("POST", path, Self.encoded([("page", String(page.path.prefix { $0 != "?" })), ("press", id)])))
        }
        switch element.tag {
        case "a":
            guard let href = element.attributes["href"], href.hasPrefix("/") else { throw Failure(description: "\(id) on \(page.path) isn't a link on the site") }
            return try await open(href)
        case "label":
            guard let close = page.html.range(of: "</label>", range: element.range.upperBound..<page.html.endIndex),
                  let input = Self.elements(in: String(page.html[element.range.upperBound..<close.lowerBound])).first(where: { $0.tag == "input" }),
                  let name = input.attributes["name"] else { throw Failure(description: "\(id) on \(page.path) labels no control") }
            guard input.attributes["disabled"] == nil else { throw Failure(description: "\(id) on \(page.path) can't be chosen") }
            values[name] = input.attributes["value"] ?? "on"
            return try await tellsTotal(around: element, name)
        case "button":
            try await settle()
            if element.attributes["disabled"] != nil, !isOpen(element) { throw Failure(description: "\(id) on \(page.path) is closed until its boxes are filled") }
            if let path = element.attributes["data-sends"] { return try await send(element, to: path) }
            return try await submit(element)
        case "input" where element.attributes["type"] == "submit":
            return try await submit(element)
        case "input" where element.attributes["type"] == "checkbox":
            let name = element.attributes["name"] ?? id
            ticks[name] = !(ticks[name] ?? (element.attributes["checked"] != nil))
            return try await tellsTotal(around: element, name)
        default:
            throw Failure(description: "\(id) on \(page.path) is a \(element.tag), which a click does nothing to here")
        }
    }

    /// `text` typed into the box `id`, replacing what it held.
    public func type(_ text: String, into id: String) throws {
        guard let page else { throw Failure(description: "no page is open") }
        guard let element = page.element(id), ["input", "textarea"].contains(element.tag), let name = element.attributes["name"] else {
            throw Failure(description: "\(page.path) has no box \(id)")
        }
        values[name] = text
        changed(element, to: text)
    }

    // MARK: What a page does by itself

    /// The part of the page around `element` that its own script reads the boxes of, and what's inside it.
    private func part(around element: Element) -> (open: Element, inner: Range<String.Index>)? {
        guard let page else { return nil }
        return page.all.lazy.filter { ["form", "section"].contains($0.tag) }.compactMap { opening in
            page.html.range(of: "</\(opening.tag)>", range: opening.range.upperBound..<page.html.endIndex).map { (opening, opening.range.upperBound..<$0.lowerBound) }
        }.first { $0.1.contains(element.range.lowerBound) }
    }

    /// `box` now holds `text`: what its finder asks, what the page saves of all its boxes, and the check of the box left.
    private func changed(_ box: Element, to text: String) {
        if isIn?.box.range != box.range { leave() }
        isIn = (box, text)
        if let path = box.attributes["data-finds"], text.trimmingCharacters(in: .whitespaces).count >= KitLive.least {
            waiting.append(("GET", "\(path)?near=\(Self.formEncoded(text))", nil))
        }
        if let part = part(around: box), let path = part.open.attributes["data-saves"], let pairs = try? filled(part.inner, checksRequired: false).pairs {
            waiting.append(("POST", path, Self.encoded(pairs)))
        }
    }

    /// A box of the site's own changed: where one adds to the total, the page tells the site what's set, and writes what it says.
    private func tellsTotal(around box: Element, _ name: String) async throws -> Page {
        struct Total: Decodable { var total: String }
        guard let page else { throw Failure(description: "no page is open") }
        guard name.hasPrefix(KitPages.setPrefix), let part = part(around: box), let path = part.open.attributes["data-totals"] else { return page }
        let set = try filled(part.inner, checksRequired: false).pairs.filter { $0.0.hasPrefix(KitPages.setPrefix) }, answer = try await request("POST", path, body: Self.encoded(set))
        guard answer.status == 200 else { throw Failure(description: "the page's own POST \(path) got \(answer.status)") }
        guard let whole = page.element("whole"), let end = page.html.range(of: "<", range: whole.range.upperBound..<page.html.endIndex) else { return page }
        let now = page.html.replacingCharacters(in: whole.range.upperBound..<end.lowerBound, with: escape(try JSONDecoder().decode(Total.self, from: Data(answer.body.utf8)).total))
        self.page = Page(path: page.path, status: page.status, html: now)
        return self.page!
    }

    /// Leaves the box somebody is in: the page asks the site about what it holds.
    private func leave() {
        defer { isIn = nil }
        guard let isIn, let path = isIn.box.attributes["data-checks"], let name = isIn.box.attributes["name"], !isIn.holds.isEmpty else { return }
        waiting.append(("GET", "\(path)?box=\(Self.formEncoded(name))&holds=\(Self.formEncoded(isIn.holds))", nil))
    }

    /// Sends what the page would have sent by itself by now. None of it leaves the page.
    private func settle() async throws {
        leave()
        while !waiting.isEmpty {
            let (method, path, body) = waiting.removeFirst(), opens = path == socket
            let answer = try await request(method, path, body: body, opens: opens)
            guard (200..<300).contains(answer.status) || opens && answer.status == 101 else { throw Failure(description: "the page's own \(method) \(path.prefix { $0 != "?" }) got \(answer.status)") }
        }
    }

    /// Where the page opened a WebSocket of its own, or nil.
    private var socket: String? { page?.all.lazy.compactMap { $0.attributes["data-socket"] }.first }

    /// Whether a button the page keeps closed until its boxes are filled is open by now.
    private func isOpen(_ button: Element) -> Bool {
        let part = button.attributes["data-boxes"].flatMap { page?.element($0) }.flatMap { box in page.flatMap { page in
            page.html.range(of: "</\(box.tag)>", range: box.range.upperBound..<page.html.endIndex).map { (open: box, inner: box.range.upperBound..<$0.lowerBound) }
        } } ?? part(around: button)
        guard let part, part.open.attributes["data-waits"] != nil else { return false }
        return (try? filled(part.inner, checksRequired: true)) != nil
    }

    /// A press on a button whose script sends its boxes itself, and goes on to where the site says.
    private func send(_ button: Element, to path: String) async throws -> Page {
        struct Went: Decodable { var next: String }
        guard let page, let box = button.attributes["data-boxes"].flatMap(page.element), let close = page.html.range(of: "</\(box.tag)>", range: box.range.upperBound..<page.html.endIndex) else {
            throw Failure(description: "\(button.attributes["id"] ?? "the button") sends no boxes the page has")
        }
        let method = button.attributes["data-socket"] == nil ? "POST" : KitState.message.rawValue
        let answer = try await request(method, path, body: Self.encoded(try filled(box.range.upperBound..<close.lowerBound, checksRequired: true).pairs))
        guard answer.status == 200 else { throw Failure(description: "the page's own \(method) \(path) got \(answer.status)") }
        return try await load("GET", try JSONDecoder().decode(Went.self, from: Data(answer.body.utf8)).next, body: nil)
    }

    private static func encoded(_ pairs: [(String, String)]) -> String {
        pairs.map { "\(formEncoded($0.0))=\(formEncoded($0.1))" }.joined(separator: "&")
    }

    // MARK: Forms

    /// The form holding `button`, posted with its controls.
    private func submit(_ button: Element) async throws -> Page {
        guard let page else { throw Failure(description: "no page is open") }
        let form = Self.forms(page.all, in: page.html).first { button.range.lowerBound >= $0.inner.lowerBound && button.range.upperBound <= $0.inner.upperBound }
        guard let form else { throw Failure(description: "\(button.attributes["id"] ?? "the button") on \(page.path) is in no form") }
        let (pairs, fileParts) = try filled(form.inner, checksRequired: true)
        let action = form.open.attributes["action"] ?? page.path
        let method = (form.open.attributes["method"] ?? "get").uppercased()
        if method == "POST", form.open.attributes["enctype"] == "multipart/form-data" {
            // A form with a file (C5), as Chrome sends it: each control a part, in order.
            let boundary = "----KitBrowserFormBoundary7MA4YWxkTrZu0gW"
            var body = pairs.map { "--\(boundary)\r\nContent-Disposition: form-data; name=\"\($0.0)\"\r\n\r\n\($0.1)\r\n" }.joined()
            body += fileParts.map { name, file in
                "--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"; filename=\"\(file?.name ?? "")\"\r\n"
                    + "Content-Type: \(file?.type ?? "application/octet-stream")\r\n\r\n\(file?.text ?? "")\r\n"
            }.joined()
            body += "--\(boundary)--\r\n"
            return try await load("POST", action, body: body, contentType: "multipart/form-data; boundary=\(boundary)")
        }
        let body = Self.encoded(pairs)
        if method == "GET" { return try await load("GET", action + (body.isEmpty ? "" : "?" + body), body: nil) }
        return try await load("POST", action, body: body)
    }

    /// What the controls inside `inner` hold, as a form posts them, in document order.
    private func filled(_ inner: Range<String.Index>, checksRequired: Bool) throws -> (pairs: [(String, String)], files: [(String, (name: String, type: String, text: String)?)]) {
        guard let page else { throw Failure(description: "no page is open") }
        var pairs: [(String, String)] = []
        var fileParts: [(String, (name: String, type: String, text: String)?)] = []
        var radiosSeen: Set<String> = []
        let controls = Self.controls(page.all, inside: inner)
        for control in controls {
            guard let name = control.attributes["name"], control.attributes["disabled"] == nil else { continue }
            let type = control.attributes["type"] ?? (control.tag == "input" ? "text" : control.tag)
            switch type {
            case "radio":
                guard !radiosSeen.contains(name) else { continue }
                radiosSeen.insert(name)
                let checked = controls.first { $0.attributes["name"] == name && $0.attributes["checked"] != nil }?.attributes["value"]
                if let chosen = values[name] ?? checked {
                    pairs.append((name, chosen))
                } else if checksRequired, control.attributes["required"] != nil {
                    throw Failure(description: "the form on \(page.path) needs \(name) chosen")
                }
            case "checkbox":
                // As the page ticked it, or as it was pressed since.
                if ticks[name] ?? (control.attributes["checked"] != nil) { pairs.append((name, control.attributes["value"] ?? "on")) }
            case "hidden":
                pairs.append((name, control.attributes["value"] ?? ""))
            case "file":
                // No file chosen: an empty part, as Chrome sends one.
                if checksRequired, files[name] == nil, control.attributes["required"] != nil { throw Failure(description: "the form on \(page.path) needs a file for \(name)") }
                fileParts.append((name, files[name]))
            default:
                let value = values[name] ?? control.attributes["value"] ?? ""
                if checksRequired, value.isEmpty, control.attributes["required"] != nil { throw Failure(description: "the form on \(page.path) needs \(name)") }
                pairs.append((name, value))
            }
        }
        return (pairs, fileParts)
    }

    /// Fills the commitment form's boxes, by name, for a commit.
    public func fill(_ fields: [String: String]) {
        for (name, value) in fields.sorted(by: { $0.key < $1.key }) {
            values[name] = value
            if let box = page?.all.first(where: { $0.attributes["name"] == name && ["input", "textarea"].contains($0.tag) }) { changed(box, to: value) }
        }
    }

    /// Chooses a file of text for the file control named `name` (C5).
    public func attach(_ name: String, file: String, type: String, text: String) {
        files[name] = (file, type, text)
    }

    // MARK: Requests

    /// One request, with the session's cookie, and what it got.
    private func request(_ method: String, _ path: String, body: String?, contentType: String = "application/x-www-form-urlencoded", opens: Bool = false) async throws -> Answer {
        var headers: [String: String] = opens ? ["Upgrade": "websocket"] : [:]
        if let cookie { headers["Cookie"] = cookie }
        if body != nil { headers["Content-Type"] = contentType }
        let answer = try await transport(method, path, headers, body)
        if let set = answer.headers["Set-Cookie"], let pair = set.split(separator: ";").first { cookie = String(pair) }
        exchanges.append(Exchange(method: method, path: path, body: body, status: answer.status))
        bodies.append(answer.body)
        return answer
    }

    private func load(_ method: String, _ path: String, body: String?, contentType: String = "application/x-www-form-urlencoded") async throws -> Page {
        var method = method, path = path, body = body
        for _ in 0..<5 {
            let answer = try await request(method, path, body: body, contentType: contentType)
            if [301, 302, 303].contains(answer.status), let location = answer.headers["Location"] {
                (method, path, body) = ("GET", location, nil)
                continue
            }
            let shown = Page(path: path, status: answer.status, html: answer.body)
            page = shown
            values = [:]
            ticks = [:]
            files = [:]
            waiting = socket.map { [("GET", $0, nil)] } ?? []
            isIn = nil
            return shown
        }
        throw Failure(description: "too many redirects from \(path)")
    }

    // MARK: Markup

    /// Each form among `all`, the opening tags of `html`, with the range inside it, in order.
    static func forms(_ all: [Element], in html: String) -> [(open: Element, inner: Range<String.Index>)] {
        all.filter { $0.tag == "form" }.compactMap { opening in
            html.range(of: "</form>", range: opening.range.upperBound..<html.endIndex).map { (opening, opening.range.upperBound..<$0.lowerBound) }
        }
    }

    /// The controls among `all` that start inside `range`, in document order.
    static func controls(_ all: [Element], inside range: Range<String.Index>) -> [Element] {
        all.filter { range.contains($0.range.lowerBound) && ["input", "textarea", "select"].contains($0.tag) }
    }

    /// The submit buttons among `all` that start inside `range`, in document order.
    static func buttons(_ all: [Element], inside range: Range<String.Index>) -> [Element] {
        all.filter { element in
            let type = element.attributes["type"]?.lowercased()
            return range.contains(element.range.lowerBound) && (element.tag == "button" ? type ?? "submit" == "submit" : element.tag == "input" && (type == "submit" || type == "image"))
        }
    }

    /// Every opening tag in `html`, in order, with its attributes: one pass over its bytes.
    static func elements(in html: String) -> [Element] {
        let bytes = html.utf8
        var found: [Element] = []
        var index = bytes.startIndex
        func isNameByte(_ byte: UInt8) -> Bool {
            (byte >= 0x61 && byte <= 0x7A) || (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x30 && byte <= 0x39) || byte == 0x2D || byte == 0x5F || byte == 0x3A || byte == 0x2E
        }
        func isSpace(_ byte: UInt8) -> Bool { byte == 0x20 || byte == 0x0A || byte == 0x09 || byte == 0x0D }
        while let open = bytes[index...].firstIndex(of: UInt8(ascii: "<")) {
            var cursor = bytes.index(after: open)
            guard cursor < bytes.endIndex, bytes[cursor] >= 0x61, bytes[cursor] <= 0x7A else {
                index = cursor
                continue
            }
            let nameStart = cursor
            while cursor < bytes.endIndex, isNameByte(bytes[cursor]) { cursor = bytes.index(after: cursor) }
            let tag = String(html[nameStart..<cursor])
            var attributes: [String: String] = [:]
            var closed = false
            while cursor < bytes.endIndex {
                let byte = bytes[cursor]
                if byte == UInt8(ascii: ">") {
                    closed = true
                    break
                }
                if isSpace(byte) || byte == UInt8(ascii: "/") {
                    cursor = bytes.index(after: cursor)
                    continue
                }
                guard isNameByte(byte) else { break }
                let attributeStart = cursor
                while cursor < bytes.endIndex, isNameByte(bytes[cursor]) { cursor = bytes.index(after: cursor) }
                let name = String(html[attributeStart..<cursor])
                var value = ""
                if cursor < bytes.endIndex, bytes[cursor] == UInt8(ascii: "=") {
                    cursor = bytes.index(after: cursor)
                    guard cursor < bytes.endIndex, bytes[cursor] == UInt8(ascii: "\"") else { break }
                    let valueStart = bytes.index(after: cursor)
                    guard let valueEnd = bytes[valueStart...].firstIndex(of: UInt8(ascii: "\"")) else { break }
                    value = unescape(String(html[valueStart..<valueEnd]))
                    cursor = bytes.index(after: valueEnd)
                }
                attributes[name] = value
            }
            guard closed else {
                index = cursor < bytes.endIndex ? bytes.index(after: cursor) : bytes.endIndex
                continue
            }
            let end = bytes.index(after: cursor)
            found.append(Element(tag: tag, attributes: attributes, range: open..<end))
            index = end
        }
        return found
    }

    static func unescape(_ text: String) -> String {
        text.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'").replacingOccurrences(of: "&amp;", with: "&")
    }

    /// As Chrome encodes a form's value: letters, digits and `*-._` as they are, a space as `+`,
    /// every other byte as `%XX`.
    public static func formEncoded(_ text: String) -> String {
        var out = ""
        for byte in text.utf8 {
            switch byte {
            case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "0")...UInt8(ascii: "9"),
                 UInt8(ascii: "*"), UInt8(ascii: "-"), UInt8(ascii: "."), UInt8(ascii: "_"):
                out.append(Character(UnicodeScalar(byte)))
            case UInt8(ascii: " "):
                out.append("+")
            default:
                out += String(format: "%%%02X", byte)
            }
        }
        return out
    }
}
