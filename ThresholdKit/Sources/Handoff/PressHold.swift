import CleanRoom
import Fields
import Foundation

// What a press sets off is held in the browser before it leaves (milestone 9, m9-press.md; the planner, 2026-12-25). A form
// is held in its page (`FormHold`); a button in no form, a link that does something by a script and a box that sends itself
// aren't forms, and all they have in common is that a request leaves. So every request is held there, and code lets go
// those nothing pressed can have set off. No model says whether a request is held, and no site, address or word is named.

/// A request the browser holds back. Its values are never read, only the names it sends them under.
public struct WaitingRequest: Sendable, Equatable {
    /// What tells one kind of request from another: where it goes, how, and the names of what it sends.
    public struct Sort: Sendable, Hashable {
        public var method: String
        public var origin: String
        public var path: String
        public var names: Set<String>

        public init(_ method: String, _ origin: String, _ path: String, names: Set<String> = []) {
            self.method = method
            self.origin = origin
            self.path = path
            self.names = names
        }
    }

    /// The browser's own name for it while it waits.
    public var id: String
    public var method: String
    /// The browser's kind for it: a document, a script's fetch, a beacon.
    public var type: String
    public var origin: String
    /// Nil where the names of what it sends can't be read: it's like no other then.
    public var sort: Sort?

    public init(id: String, method: String, type: String, origin: String, sort: Sort?) {
        self.id = id
        self.method = method
        self.type = type
        self.origin = origin
        self.sort = sort
    }

    /// Whether it only asks for something, by its method. A site can break that rule; what a button sets off counts either way.
    public var isPlainRead: Bool { ["GET", "HEAD", "OPTIONS"].contains(method) }
    /// Whether it opens a page.
    public var opensAPage: Bool { type == "Document" }
    /// Whether it fetches what a page is drawn with. A kind the browser doesn't name isn't one.
    public var isFurniture: Bool { isPlainRead && ["Image", "Stylesheet", "Font", "Script", "Media", "TextTrack", "Manifest"].contains(type) }
}

/// The page as it stood when something on it was pressed: the site's own words and its boxes, and never what a box holds.
public struct PressedPage: Sendable, Equatable {
    public enum Line: Sendable, Equatable {
        case text(String)
        case box(FormBox, Held)
        case button(String)
        /// What's pressed, by its words.
        case pressed(String)
    }
    /// What a box holds, but for the value itself.
    public enum Held: Sendable, Equatable { case empty, filled, ticked, answer(Int) }
    public enum Thing: String, Sendable { case button, link, toggle, other }

    public var origin: String
    public var title: String
    public var lines: [Line]
    /// Whether it's longer than what's told of it: then nothing reads it.
    public var isCut: Bool
    /// The lines of the form it stands in; empty for none.
    public var form: Range<Int>
    public var thing: Thing
    /// Whether its form, or the page where it stands in none, has a box to pay with, and one for a new password.
    public var pays: Bool
    public var opensAccount: Bool
    /// What all its boxes held together, by a mark that says no more than whether another time it was the same. What it was stays
    /// in the page.
    public var holds: String

    public init(origin: String, title: String = "", lines: [Line], isCut: Bool = false, form: Range<Int> = 0..<0, thing: Thing = .button, pays: Bool = false, opensAccount: Bool = false, holds: String = "") {
        self.origin = origin
        self.title = title
        self.lines = lines
        self.isCut = isCut
        self.form = form
        self.thing = thing
        self.pays = pays
        self.opensAccount = opensAccount
        self.holds = holds
    }
}

/// What the browser and its page tell of a press, in the order it's heard.
public enum PressEvent: Sendable, Equatable {
    /// What was pressed: a plain link, which a plain read may follow; a box, for writing in it; or anything else, with the page
    /// as it stood. `isAgain`: the page had changed between the press and its click, and this is what it had become.
    case link(PressedPage), box, thing(PressedPage, isAgain: Bool)
    /// A box has a new answer. A list's own window tells the page of no press, only of this.
    case chosen
    /// A held form goes, as home leaves it: in place of the press that was held, which set nothing off.
    case letGo(PressedPage)
    case waiting(WaitingRequest)
    /// Another page stands in the tab.
    case opened
    /// The page opened a line to its site that no request goes by, or a worker of its own that outlives it: nobody has shown that
    /// what's sent there is held.
    case line
}

/// The browser an agent works in, with every request held before it leaves: Chromium over the forms' own DevTools session, or a
/// test's stand-in.
@MainActor
public protocol PressHold: AnyObject {
    /// Ends with the connection.
    var events: AsyncStream<PressEvent> { get }
    /// Lets it leave. False when the page has given it up.
    func letGo(_ request: WaitingRequest) async throws -> Bool
    /// It never leaves. One the page has given up is refused already.
    func refuse(_ request: WaitingRequest) async throws
    /// The page as it is now, with the box last written in, or the thing last pressed, as what's pressed; nil when there's none.
    func page(box: Bool) async throws -> PressedPage?
    /// Presses the thing last pressed once more. False when the page doesn't have it any more.
    func pressAgain() async throws -> Bool
    /// Holds no request from here on. What still waits would leave, so nothing may.
    func stop() async throws
}

/// The page's part, in the hold's own world, where the page's scripts can neither see nor change it. It's in `FormHoldScript`'s
/// closure for the boxes that one reads, and does nothing until the host asks for presses by `binding`.
enum PressScript {
    /// The host's ear in that world.
    static let binding = "thresholdPressed"
    /// The most of a page's words that are told. Track A's rule reads no page that's longer (`PressRules.most`).
    static let most = 14_000

    static let part = """
          const pressable = 'a[href], area[href], button, input, select, textarea, summary, [contenteditable], [role=button], [role=link], [role=switch], [role=checkbox], [role=radio], [role=menuitem], [role=option], [role=tab]';
          const tell = heard => { if (typeof globalThis.\(binding) === 'function') globalThis.\(binding)(JSON.stringify(heard())); };
          let pressed = null, wrote = null, before = '';
          // What a press lands on: the nearest thing made to be pressed; else what the page itself shows a hand over; else the thing hit.
          const target = path => {
            const nodes = path.filter(n => n instanceof Element), hit = nodes.find(n => n.matches(pressable) || n.matches('label'));
            if (hit?.matches('label')) return hit.control ?? hit;
            if (hit) return hit;
            let at = 0;
            while (nodes[at + 1] && getComputedStyle(nodes[at]).cursor === 'pointer' && getComputedStyle(nodes[at + 1]).cursor === 'pointer') at += 1;
            return nodes[at] ?? null;
          };
          const isWrittenIn = e => e.isContentEditable || e instanceof HTMLTextAreaElement || e instanceof HTMLSelectElement
            || (e instanceof HTMLInputElement && !['submit', 'image', 'button', 'reset', 'checkbox', 'radio'].includes(e.type));
          const isButton = e => e instanceof HTMLButtonElement || e.matches('summary, [role=button]') || (e instanceof HTMLInputElement && ['submit', 'image', 'button', 'reset'].includes(e.type));
          const isPlainLink = e => {
            if (!(e instanceof HTMLAnchorElement || e instanceof HTMLAreaElement) || !['http:', 'https:'].includes(e.protocol)) return false;
            const here = new URL(location.href), there = new URL(e.href);
            // One that only goes to a place on the same page is a button by another name.
            return !(e.getAttribute('href').includes('#') && here.origin + here.pathname + here.search === there.origin + there.pathname + there.search);
          };
          const wordsOf = e => isWrittenIn(e) || ['checkbox', 'radio'].includes(e.type) ? label(e)
            : words(e.innerText) || (e instanceof HTMLInputElement ? words(e.value) || words(e.alt) : '') || said(e) || words(e.getAttribute('title')) || words([...e.querySelectorAll('img[alt]')].map(i => i.alt).join(' '));
          const kindOf = e => e.matches('a[href], area[href], [role=link]') ? 'link' : ['checkbox', 'radio'].includes(e.type) || e.matches('[role=switch], [role=checkbox], [role=radio]') ? 'toggle' : isButton(e) ? 'button' : 'other';

          // Two pages that say the same differ where a box holds something else. The host is told which of all it has held so far
          // this is, never what, and the mark is this document's own.
          const stood = [], here = crypto.getRandomValues(new Uint32Array(4)).join('-');
          const markOf = boxes => {
            const held = JSON.stringify(boxes.map(e => [e.name, e.value, e.checked, [...(e.selectedOptions ?? [])].map(o => o.value), [...(e.files ?? [])].map(f => [f.name, f.size, f.lastModified])]));
            if (!stood.includes(held)) stood.push(held);
            return here + '.' + stood.indexOf(held);
          };
          // Everything the page shows, in order, with `thing` marked.
          const whole = thing => {
            const lines = [], groups = new Set(), every = new Set(), form = thing.form ?? thing.closest('form');
            let line = '', size = 0, first = -1, last = -1, inside = false, isCut = false;
            const add = (it, own) => {
              if (own) { if (first < 0) first = lines.length; last = lines.length; }
              lines.push(it);
              size += JSON.stringify(it).length;
            };
            const flush = () => { const text = words(line); line = ''; if (text) add({text}, inside); };
            const boxOf = e => {
              const elements = e.type === 'radio' && e.name ? [...document.querySelectorAll('input[type=radio]')].filter(o => o.name === e.name && o.form === e.form) : [e];
              if (groups.has(elements[0])) return null;
              groups.add(elements[0]);
              const b = told({type: e.type, elements}, 0);
              return {kind: b.kind ?? 'words', question: b.question, answers: b.answers, required: b.required, answer: b.answer ?? null, on: b.kind === 'tick' ? b.ticked : b.text !== null};
            };
            const walk = node => {
              if (size > \(most)) { isCut = true; return; }
              if (node instanceof Text) { if (node.parentElement?.checkVisibility({visibilityProperty: true})) line += node.data; return; }
              if (!(node instanceof Element) || node.matches('script, style, template, noscript') || !node.checkVisibility({opacityProperty: true})) return;
              const was = inside;
              if (node === form) { flush(); inside = true; }
              const its = inside || (!!form && node.form === form), isControl = node instanceof HTMLInputElement || node instanceof HTMLSelectElement || node instanceof HTMLTextAreaElement;
              if (isControl) every.add(node);
              if (node === thing) {
                flush();
                // A box is pressed as a box: its state is told beside it.
                if (isControl && !isButton(node)) { const box = boxOf(node); if (box) add({box}, its); }
                add({pressed: wordsOf(node)}, its);
              } else if (isButton(node)) { flush(); add({button: wordsOf(node)}, its); }
              else if (isControl) { if (node.type !== 'hidden') { flush(); const box = boxOf(node); if (box) add({box}, its); } }
              else {
                const isApart = !getComputedStyle(node).display.startsWith('inline') && getComputedStyle(node).display !== 'contents';
                if (isApart || node instanceof HTMLBRElement) flush(); else if (node instanceof HTMLImageElement) line += ' ' + node.alt + ' ';
                for (const child of (node.shadowRoot ?? node).childNodes) walk(child);
                if (isApart) flush();
              }
              if (node === form) { flush(); inside = was; }
            };
            walk(document.body);
            flush();
            // What's sent with nothing shown of it counts as well.
            for (const e of form ? form.elements : document.querySelectorAll('input, select, textarea')) every.add(e);
            const asked = [...(form ? form.elements : document.querySelectorAll('input, select'))].map(e => words(e.getAttribute('autocomplete')).toLowerCase());
            return {origin: location.origin, title: words(document.title), lines, cut: isCut, form: first < 0 ? null : [first, last + 1], thing: kindOf(thing), holds: markOf([...every]),
                    pays: asked.some(a => a.split(' ').some(t => t.startsWith('cc-'))), opens: asked.some(a => a.split(' ').includes('new-password'))};
          };
          const announce = (e, what = isPlainLink(e) ? 'link' : 'thing') => {
            pressed = e;
            tell(() => { const page = whole(e); before = JSON.stringify(page); return {what, page}; });
          };
          const landed = e => { if (isWrittenIn(e)) { wrote = e; before = ''; tell(() => ({what: 'box'})); } else announce(e); };
          // The way a form goes by Return in one of its boxes is its first button.
          const byReturn = e => e instanceof HTMLButtonElement || !e.form || e instanceof HTMLTextAreaElement ? e : [...e.form.elements].find(b => sends(b)) ?? e;
          if (window === window.top) {
            window.addEventListener('pointerdown', event => { const e = event.isTrusted && target(event.composedPath()); if (e) landed(e); }, true);
            window.addEventListener('keydown', event => {
              if (!event.isTrusted) return;
              const e = event.composedPath().find(n => n instanceof Element), isReturn = event.key === 'Enter';
              if (!e) return;
              if (isWrittenIn(e)) wrote = e;
              if (!isReturn && event.key !== ' ') return;
              // Return in a longer text and a space in any box are writing.
              if (isWrittenIn(e) && (!isReturn || e instanceof HTMLTextAreaElement || e.isContentEditable)) { tell(() => ({what: 'box'})); return; }
              const by = isReturn ? byReturn(e) : e;
              announce(by);
            }, true);
            // Not `change`, which also comes as one leaves a box by pressing something else.
            window.addEventListener('input', event => {
              const e = event.composedPath()[0];
              if (event.isTrusted && e instanceof Element && isWrittenIn(e)) { wrote = e; tell(() => ({what: 'chosen'})); }
            }, true);
            window.addEventListener('click', event => {
              if (!event.isTrusted || !pressed?.isConnected || typeof globalThis.\(binding) !== 'function') return;
              const page = whole(pressed);
              if (before && JSON.stringify(page) !== before) tell(() => ({what: 'again', page}));
            }, true);
          }
        """

    /// What the host asks of it, among the hold's own calls.
    static let calls = """
            page(box) {
              const e = box ? wrote : pressed;
              return e?.isConnected ? whole(e) : null;
            },
            pressAgain() {
              if (!pressed?.isConnected || typeof pressed.click !== 'function') return false;
              letting = true;
              try { pressed.click(); } finally { letting = false; }
              return true;
            },
        """

    /// A page as the script told it. Nil when it isn't one, and then nothing is read of it.
    static func page(_ told: JSONValue?) -> PressedPage? {
        guard let told, let origin = told["origin"]?.string, let lines = told["lines"]?.array, let thing = told["thing"]?.string.flatMap(PressedPage.Thing.init) else { return nil }
        var read: [PressedPage.Line] = []
        for line in lines {
            if let words = line["text"]?.string { read.append(.text(words)) } else if let words = line["button"]?.string { read.append(.button(words)) } else if let words = line["pressed"]?.string { read.append(.pressed(words)) } else if let box = line["box"], let kind = box["kind"]?.string.flatMap(FormBox.Kind.init) {
                let isOn = box["on"]?.bool ?? true
                let held: PressedPage.Held = switch kind {
                case .list: box["answer"]?.int.map(PressedPage.Held.answer) ?? .empty
                case .tick: isOn ? .ticked : .empty
                default: isOn ? .filled : .empty
                }
                read.append(.box(FormBox(box["question"]?.string ?? "", kind, answers: (box["answers"]?.array ?? []).map { $0.string ?? "" }, isRequired: box["required"]?.bool ?? false), held))
            } else { return nil }
        }
        let ends = (told["form"]?.array ?? []).compactMap(\.int)
        // What it didn't say of its length, a payment or an account counts as said, and what its boxes hold as never the same.
        return PressedPage(origin: origin, title: told["title"]?.string ?? "", lines: read, isCut: told["cut"]?.bool ?? true, form: ends.count == 2 && ends[0] <= ends[1] ? ends[0]..<ends[1] : 0..<0, thing: thing,
                           pays: told["pays"]?.bool ?? true, opensAccount: told["opens"]?.bool ?? true, holds: told["holds"]?.string ?? UUID().uuidString)
    }

    static func event(_ payload: String) -> PressEvent? {
        guard let told = try? JSONDecoder().decode(JSONValue.self, from: Data(payload.utf8)) else { return nil }
        let page = page(told["page"])
        return switch told["what"]?.string {
        case "box": .box
        case "chosen": .chosen
        case "link": page.map { .link($0) }
        case "thing": page.map { .thing($0, isAgain: false) }
        case "again": page.map { .thing($0, isAgain: true) }
        case "go": page.map { .letGo($0) }
        default: nil
        }
    }
}

extension WaitingRequest {
    /// From `Fetch.requestPaused`. Nil when it doesn't even say which it is.
    init?(paused params: JSONValue) {
        guard let id = params["requestId"]?.string else { return nil }
        let request = params["request"], method = request?["method"]?.string ?? "", type = params["resourceType"]?.string ?? ""
        let address = request?["url"]?.string.flatMap { URLComponents(string: $0) }
        let origin = address.map { "\($0.scheme ?? "")://\($0.host ?? "")\($0.port.map { ":\($0)" } ?? "")" } ?? ""
        let asked = Set(address?.queryItems?.map(\.name) ?? [])
        let kind = request?["headers"]?.object?.first { $0.key.lowercased() == "content-type" }?.value.string ?? ""
        let sent = request?["hasPostData"]?.bool == true || request?["postData"] != nil ? Self.names(in: request?["postData"]?.string, kind) : []
        self.init(id: id, method: method, type: type, origin: origin, sort: address.flatMap { address in sent.map { Sort(method, origin, address.path, names: asked.union($0)) } })
    }

    /// The names of what a body sends, by the form it's in; nil for one that can't be read.
    static func names(in body: String?, _ type: String) -> Set<String>? {
        guard let body else { return nil }
        if body.isEmpty { return [] }
        if type.lowercased().contains("json") || type.lowercased().hasPrefix("text/plain"), let json = try? JSONDecoder().decode(JSONValue.self, from: Data(body.utf8)) { return names(in: json) }
        if type.lowercased().hasPrefix("application/x-www-form-urlencoded") {
            return Set(body.split(separator: "&").map { String($0.prefix { $0 != "=" }) })
        }
        if type.lowercased().hasPrefix("multipart/form-data") {
            return Set(body.matches(of: /(?i)content-disposition: form-data; name="([^"]*)"/).map { String($0.1) })
        }
        return nil
    }

    /// Every name in it, each by the way that leads to it. A list's things have one name between them.
    private static func names(in json: JSONValue, under way: String = "") -> Set<String> {
        if let object = json.object { return object.reduce(into: []) { $0.formUnion([way + "." + $1.key]); $0.formUnion(names(in: $1.value, under: way + "." + $1.key)) } }
        if let array = json.array { return array.reduce(into: []) { $0.formUnion(names(in: $1, under: way + "[]")) } }
        return []
    }
}

/// Chromium's requests, over the same DevTools session as the page's forms: the room's relay serves one.
@MainActor
final class DevToolsPressHold: PressHold {
    private let session: DevToolsSession
    private let target: String
    private let ask: (String) async throws -> JSONValue
    let events: AsyncStream<PressEvent>
    private var listener: Task<Void, Never>?

    /// Stops every request in the browser from here on, in a page it opens itself too. `ask` runs one of the hold's own calls.
    static func open(_ session: DevToolsSession, target: String, ask: @escaping (String) async throws -> JSONValue) async throws -> DevToolsPressHold {
        let hold = DevToolsPressHold(session, target: target, ask: ask)
        do {
            try await session.send("Runtime.addBinding", ["name": .string(PressScript.binding), "executionContextName": .string(FormHoldScript.world)], session: target)
            try await session.send("Network.enable", ["maxTotalBufferSize": 0, "maxResourceBufferSize": 0], session: target)
            try await session.send("Target.setDiscoverTargets", ["discover": true, "filter": .array([["type": "service_worker"]])])
            // To the browser, not to one page: a page of its own that a press opens is stopped too. No kind is left out here, so
            // a kind nobody thought of waits.
            try await session.send("Fetch.enable", ["patterns": .array([["urlPattern": "*", "requestStage": "Request"]])])
        } catch {
            hold.listener?.cancel()
            throw error
        }
        return hold
    }

    private init(_ session: DevToolsSession, target: String, ask: @escaping (String) async throws -> JSONValue) {
        self.session = session
        self.target = target
        self.ask = ask
        let heard = session.events(), (events, tell) = AsyncStream.makeStream(of: PressEvent.self)
        self.events = events
        listener = Task {
            for await event in heard {
                if let event = Self.event(event, target: target) { tell.yield(event) }
            }
            tell.finish()
        }
    }

    static func event(_ event: DevToolsSession.Event, target: String) -> PressEvent? {
        switch event.method {
        case "Fetch.requestPaused": WaitingRequest(paused: event.params).map(PressEvent.waiting)
        case "Runtime.bindingCalled" where event.session == target && event.params["name"]?.string == PressScript.binding: event.params["payload"]?.string.flatMap(PressScript.event)
        case "Page.frameNavigated" where event.session == target && event.params["frame"]?["parentId"] == nil: .opened
        case "Network.webSocketCreated", "Network.webTransportCreated": .line
        case "Target.targetCreated" where event.params["targetInfo"]?["type"]?.string == "service_worker": .line
        default: nil
        }
    }

    func letGo(_ request: WaitingRequest) async throws -> Bool { try await answer("Fetch.continueRequest", request) }

    func refuse(_ request: WaitingRequest) async throws { _ = try await answer("Fetch.failRequest", request, ["errorReason": "Aborted"]) }

    /// Whether the browser still had it.
    private func answer(_ method: String, _ request: WaitingRequest, _ more: [String: JSONValue] = [:]) async throws -> Bool {
        do {
            try await session.send(method, .object(more.merging(["requestId": .string(request.id)]) { $1 }), timeout: .seconds(5))
            return true
        } catch DevToolsError.protocolError { return false }
    }

    func page(box: Bool) async throws -> PressedPage? { PressScript.page(try await ask("globalThis.hold?.page(\(box)) ?? null")) }

    func pressAgain() async throws -> Bool { try await ask("globalThis.hold?.pressAgain() ?? false").bool ?? false }

    func stop() async throws {
        try await session.send("Fetch.disable")
        try await session.send("Network.disable", session: target)
        listener?.cancel()
    }
}
