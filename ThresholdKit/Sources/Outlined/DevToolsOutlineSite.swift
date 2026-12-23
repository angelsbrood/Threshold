import CleanRoom
import Foundation
import Outline

/// The real page in Threshold's room, over the DevTools pipe (DESIGN-Outline, sections 4 and 5).
/// The pipe is attached for the whole run, from the first page, with the lockdown lifted: no
/// agent ever sees this room. What it reads stays here; the outline screen turns it into numbers.
///
/// Its reader is the probe's (P4): headings, text, list items, the summary's terms, buttons,
/// links, fields, choices and options, in document order, each visible one once. C2's builder
/// replaces it.
@MainActor
public final class DevToolsOutlineSite: OutlineSite {
    public struct Failure: Error, CustomStringConvertible {
        public var description: String
    }

    /// Every remote object the site holds is in this group, released before each read.
    static let group = "threshold-outline"

    private let session: DevToolsSession
    private let target: String
    /// The elements of the latest read, as handles.
    private var handles: [String] = []
    /// The main frame, whose navigations the settle waits for.
    private let mainFrame: String
    /// What the main frame did since the last action was armed.
    private var navigationStarted = false
    private var loaded = false
    private var listener: Task<Void, Never>?

    init(session: DevToolsSession, target: String, mainFrame: String) {
        self.session = session
        self.target = target
        self.mainFrame = mainFrame
    }

    /// Attaches to the room's page once the lockdown's lift has reached Chromium, enables what
    /// the reader needs, and opens `url` there (the address bar is never used).
    public static func open(_ session: DevToolsSession, url: String, timeout: Duration = .seconds(30)) async throws -> DevToolsOutlineSite {
        guard let page = try await session.targets().first(where: { $0.type == "page" }) else {
            throw Failure(description: "the room's browser has no page")
        }
        let started = ContinuousClock.now
        var attached: String?
        while attached == nil {
            do {
                attached = try await session.attach(to: page.id, timeout: .seconds(10))
            } catch DevToolsError.protocolError(_, _, "Not allowed") where started.duration(to: .now) < timeout {
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        let target = attached!
        try await session.send("Page.enable", session: target)
        try await session.send("Runtime.enable", session: target)
        try await session.send("Page.bringToFront", session: target)
        let load = session.expect("Page.loadEventFired", session: target)
        try await session.send("Page.navigate", ["url": .string(url)], session: target)
        _ = try await load.wait(timeout: .seconds(20))
        let tree = try await session.send("Page.getFrameTree", session: target)
        guard let frame = tree["frameTree"]?["frame"]?["id"]?.string else { throw Failure(description: "the page has no main frame") }
        return DevToolsOutlineSite(session: session, target: target, mainFrame: frame)
    }

    /// Closes the pipe: before the handoff attaches its own, as the room's relay serves one.
    public func close() { session.close() }

    public func read() async throws -> PageRead {
        _ = try? await session.send("Runtime.releaseObjectGroup", ["objectGroup": .string(Self.group)], session: target, timeout: .seconds(5))
        let list = try await evaluateReference(Self.scan)
        handles = try await items(of: list)
        let described = try await call(list, Self.describe)["value"]?.array ?? []
        guard described.count == handles.count else { throw Failure(description: "the page changed while it was read") }
        let page = try await evaluate("({origin: location.origin, path: location.pathname})")
        return PageRead(origin: page["origin"]?.string ?? "", path: page["path"]?.string ?? "", elements: described.map(Self.element))
    }

    public func click(_ element: Int) async throws {
        let handle = try self.handle(element)
        arm()
        // An option of a select is chosen as the filler chooses one; anything else gets a real click.
        let chosen = try await call(handle, Self.chooseOption)["value"]?.bool ?? false
        if chosen { return }
        try await session.send("DOM.scrollIntoViewIfNeeded", ["objectId": .string(handle)], session: target)
        let model = try await session.send("DOM.getBoxModel", ["objectId": .string(handle)], session: target)
        guard let quad = model["model"]?["border"]?.array?.compactMap(Self.number), quad.count == 8 else {
            throw Failure(description: "the element has no box to click")
        }
        let x = (quad[0] + quad[2] + quad[4] + quad[6]) / 4, y = (quad[1] + quad[3] + quad[5] + quad[7]) / 4
        try await session.send("Input.dispatchMouseEvent", ["type": "mouseMoved", "x": .double(x), "y": .double(y)], session: target)
        try await session.send("Input.dispatchMouseEvent", ["type": "mousePressed", "x": .double(x), "y": .double(y), "button": "left", "clickCount": 1], session: target)
        try await session.send("Input.dispatchMouseEvent", ["type": "mouseReleased", "x": .double(x), "y": .double(y), "button": "left", "clickCount": 1], session: target)
    }

    public func focus(_ element: Int) async throws {
        arm()
        try await session.send("DOM.focus", ["objectId": .string(try handle(element))], session: target)
    }

    public func insert(_ text: String) async throws {
        arm()
        _ = try await evaluate("(() => { const e = document.activeElement; if (e && typeof e.select === 'function') e.select(); return true; })()")
        try await session.send("Input.insertText", ["text": .string(text)], session: target)
    }

    public func press(_ key: OutlineKey) async throws {
        arm()
        let event = key.event
        var down: [String: JSONValue] = ["type": event.text == nil ? "rawKeyDown" : "keyDown", "key": .string(event.key), "code": .string(event.code),
                                         "windowsVirtualKeyCode": .int(event.keyCode), "nativeVirtualKeyCode": .int(event.keyCode), "modifiers": .int(event.modifiers)]
        if let text = event.text { down["text"] = .string(text); down["unmodifiedText"] = .string(text) }
        try await session.send("Input.dispatchKeyEvent", .object(down), session: target)
        try await session.send("Input.dispatchKeyEvent", ["type": "keyUp", "key": .string(event.key), "code": .string(event.code),
                                                          "windowsVirtualKeyCode": .int(event.keyCode), "nativeVirtualKeyCode": .int(event.keyCode),
                                                          "modifiers": .int(event.modifiers)], session: target)
    }

    /// Listens for the main frame's navigation from now on: armed before each action, so no
    /// event can come before the listening.
    private func arm() {
        listener?.cancel()
        navigationStarted = false
        loaded = false
        let events = session.events(), target = target, frame = mainFrame
        listener = Task { @MainActor [weak self] in
            for await event in events where event.session == target {
                switch event.method {
                case "Page.frameRequestedNavigation", "Page.frameStartedLoading":
                    if event.params["frameId"]?.string == frame { self?.navigationStarted = true }
                case "Page.frameNavigated":
                    if event.params["frame"]?["id"]?.string == frame { self?.navigationStarted = true }
                case "Page.loadEventFired":
                    self?.loaded = true
                default:
                    break
                }
            }
        }
    }

    /// The probe's settle: a navigation the action started within 500 ms is waited for to its
    /// load event, at most 5 s; then 200 ms more. C2's adds the design's quiet (no request in
    /// flight for 300 ms, no DOM change for 200 ms).
    @discardableResult
    public func settle() async throws -> Bool {
        defer {
            listener?.cancel()
            listener = nil
            navigationStarted = false
            loaded = false
        }
        let started = ContinuousClock.now
        while !navigationStarted, started.duration(to: .now) < .milliseconds(500) { try await Task.sleep(for: .milliseconds(25)) }
        if navigationStarted {
            while !loaded, started.duration(to: .now) < .seconds(5) { try await Task.sleep(for: .milliseconds(50)) }
            guard loaded else { throw Failure(description: "the page didn't load in 5 s") }
        }
        try await Task.sleep(for: .milliseconds(200))
        return navigationStarted
    }

    /// Which element of the latest read is the one with this DOM id: for the probe's scripted
    /// walk, which knows the kit's pages by their ids. Nil when none is.
    public func index(ofElementID id: String) async throws -> Int? {
        try await index { try await call($0, "function(id) { return this.id === id; }", [.string(id)]) }
    }

    /// Which element of the latest read is a link to `path`: for the probe's walk, which reaches
    /// by links the pages the kit's walk opens by their address.
    public func index(ofLinkTo path: String) async throws -> Int? {
        try await index { try await call($0, "function(path) { return this.tagName === 'A' && this.getAttribute('href') === path; }", [.string(path)]) }
    }

    /// The DOM ids of the latest read's elements that start with `prefix`, in its order.
    public func elementIDs(withPrefix prefix: String) async throws -> [String] {
        var ids: [String] = []
        for handle in handles {
            let result = try await call(handle, "function(prefix) { return this.id.startsWith(prefix) ? this.id : ''; }", [.string(prefix)])
            if let id = result["value"]?.string, !id.isEmpty { ids.append(id) }
        }
        return ids
    }

    private func index(_ matches: (String) async throws -> JSONValue) async throws -> Int? {
        for (index, handle) in handles.enumerated() where try await matches(handle)["value"]?.bool == true {
            return index
        }
        return nil
    }

    // MARK: - The page's side

    /// The elements, in document order, each visible one once.
    static let scan = """
        (() => {
          const interactive = 'a,button,input,select,textarea,label';
          const shown = e => typeof e.checkVisibility !== 'function' || e.checkVisibility({visibilityProperty: true, opacityProperty: true});
          const ownText = e => {
            const copy = e.cloneNode(true);
            copy.querySelectorAll(interactive).forEach(c => c.remove());
            return (copy.textContent || '').replace(/\\s+/g, ' ').trim();
          };
          const picked = [];
          for (const e of document.body.querySelectorAll('h1,h2,h3,p,li,dt,dd,th,td,aside,a,button,input,select,textarea,label.choice')) {
            if (!shown(e)) continue;
            if (e.closest('label.choice') && !e.matches('label.choice')) continue;
            if (e.matches('input[type=hidden]')) continue;
            if (e.matches('h1,h2,h3,p,li,dt,dd,th,td,aside') && ownText(e) === '') continue;
            picked.push(e);
            if (e instanceof HTMLSelectElement) for (const o of e.options) if (o.value !== '') picked.push(o);
          }
          return picked;
        })()
        """

    /// What each element is, by value.
    static let describe = """
        function() {
          const ownText = e => {
            const copy = e.cloneNode(true);
            copy.querySelectorAll('a,button,input,select,textarea,label').forEach(c => c.remove());
            return (copy.textContent || '').replace(/\\s+/g, ' ').trim();
          };
          const text = e => (e.innerText || e.textContent || '').replace(/\\s+/g, ' ').trim();
          const labelOf = e => (e.labels && e.labels[0] ? text(e.labels[0]) : '') || e.getAttribute('aria-label') || e.placeholder || '';
          // The handlers' structure (C3): the control, its form, its choice, the date or time it states.
          const forms = Array.from(document.forms);
          const groups = new Map();
          const inputOf = e => e.matches('label.choice') ? e.querySelector('input') : e;
          const groupOf = e => {
            let key = null;
            const input = inputOf(e);
            if (e instanceof HTMLOptionElement) key = e.closest('select');
            else if (e instanceof HTMLSelectElement) key = e;
            else if (input && input.type === 'radio') key = forms.indexOf(input.form) + ':' + input.name;
            else if ((e.tagName === 'A' || e.tagName === 'BUTTON') && whenOf(e)) key = 'slots';
            else if (e.tagName === 'A' || e.tagName === 'BUTTON') key = e.closest('ul,ol,table,[role=list]');
            if (key === null) return null;
            if (!groups.has(key)) groups.set(key, groups.size);
            return groups.get(key);
          };
          const stated = /^\\d{4}-\\d{2}-\\d{2}(T\\d{2}:\\d{2}(:\\d{2})?)?$|^\\d{2}:\\d{2}$/;
          const whenOf = e => {
            const time = e.matches('time[datetime]') ? e : e.querySelector('time[datetime]');
            if (time) return time.getAttribute('datetime');
            const input = inputOf(e);
            const value = e instanceof HTMLOptionElement ? e.value : (input && input.type === 'radio' ? input.value : '');
            return value && stated.test(value) ? value : null;
          };
          const controlOf = e => e instanceof HTMLSelectElement ? 'select' : e.tagName === 'TEXTAREA' ? 'textarea'
            : e.tagName === 'INPUT' ? (e.type || 'text') : e.matches('label.choice') ? 'radio' : '';
          // A choice's question as the page writes it (C6): a radio's fieldset legend, a select's label.
          const legendOf = e => {
            const input = inputOf(e);
            if (input && input.type === 'radio') {
              const legend = input.closest('fieldset') && input.closest('fieldset').querySelector('legend');
              return legend ? text(legend) : null;
            }
            const select = e instanceof HTMLOptionElement ? e.closest('select') : e instanceof HTMLSelectElement ? e : null;
            return select ? (labelOf(select) || null) : null;
          };
          const structureOf = e => {
            const input = inputOf(e) || e;
            const form = input.form || null;
            return {autocomplete: (input.getAttribute('autocomplete') || '').toLowerCase().split(/\\s+/).filter(t => t),
                    control: controlOf(e), required: !!input.required, form: form ? forms.indexOf(form) : null,
                    group: groupOf(e), when: whenOf(e), target: e.tagName === 'A' ? e.getAttribute('href') : null, legend: legendOf(e),
                    takes: input.tagName === 'INPUT' && input.type === 'number'
                      ? {min: input.getAttribute('min'), max: input.getAttribute('max'), step: input.getAttribute('step'), value: input.getAttribute('value')} : null};
          };
          return this.map(e => {
            const base = {type: e.type || '', autocomplete: e.getAttribute ? (e.getAttribute('autocomplete') || '') : '', focused: e === document.activeElement, depth: 0,
                          structure: structureOf(e)};
            if (e instanceof HTMLOptionElement) return {...base, kind: 'option', text: text(e), selected: e.selected, depth: 1, focused: false};
            if (e.matches('label.choice')) {
              const input = e.querySelector('input');
              return {...base, kind: 'option', text: text(e), selected: !!(input && input.checked), focused: !!input && input === document.activeElement};
            }
            if (/^H[1-3]$/.test(e.tagName)) return {...base, kind: 'heading', level: Number(e.tagName[1]), text: ownText(e)};
            if (e.tagName === 'LI') return {...base, kind: 'listItem', text: ownText(e)};
            if (e.tagName === 'TD' || e.tagName === 'TH') return {...base, kind: 'cell', text: ownText(e)};
            if (e.matches('p,dt,dd,aside')) return {...base, kind: 'text', text: ownText(e)};
            if (e.tagName === 'A') return {...base, kind: 'link', text: text(e)};
            if (e.tagName === 'BUTTON' || (e.tagName === 'INPUT' && /^(submit|button|reset)$/.test(e.type))) return {...base, kind: 'button', text: text(e) || e.value || ''};
            if (e.type === 'checkbox') return {...base, kind: 'checkbox', text: labelOf(e), checked: e.checked};
            if (e.type === 'radio') return {...base, kind: 'option', text: labelOf(e), selected: e.checked};
            if (e instanceof HTMLSelectElement) return {...base, kind: 'field', field: 'choice', text: labelOf(e)};
            const numeric = e.type === 'number' || (e.tagName === 'INPUT' && ['decimal', 'numeric'].includes((e.inputMode || '').toLowerCase()));
            const field = e.tagName === 'TEXTAREA' ? 'text' : numeric ? 'number' : e.type === 'date' ? 'date'
              : e.type === 'time' ? 'time' : e.type === 'file' ? 'file' : 'text';
            return {...base, kind: 'field', field: field, text: labelOf(e), value: e.type === 'file' ? (e.files && e.files.length ? 'file' : '') : (e.value || '')};
          });
        }
        """

    /// Chooses the option, if it's one of a select's, and says whether it was.
    static let chooseOption = """
        function() {
          if (!(this instanceof HTMLOptionElement) || !this.parentElement) return false;
          const select = this.closest('select');
          Object.getOwnPropertyDescriptor(HTMLSelectElement.prototype, 'value').set.call(select, this.value);
          select.dispatchEvent(new Event('input', {bubbles: true}));
          select.dispatchEvent(new Event('change', {bubbles: true}));
          return true;
        }
        """

    static func element(_ described: JSONValue) -> PageElement {
        var element = kindOf(described)
        element.structure = structure(described["structure"])
        return element
    }

    static func structure(_ value: JSONValue?) -> PageStructure {
        guard let value else { return PageStructure() }
        return PageStructure(autocomplete: value["autocomplete"]?.array?.compactMap(\.string) ?? [], control: value["control"]?.string ?? "",
                             required: value["required"]?.bool ?? false, form: value["form"]?.int, group: value["group"]?.int, when: value["when"]?.string,
                             target: value["target"]?.string, legend: value["legend"]?.string,
                             takes: value["takes"].flatMap { taken in
                                 taken.object == nil ? nil : NumbersTaken(min: taken["min"]?.string, max: taken["max"]?.string, step: taken["step"]?.string, value: taken["value"]?.string)
                             })
    }

    static func kindOf(_ described: JSONValue) -> PageElement {
        let text = described["text"]?.string ?? ""
        let focused = described["focused"]?.bool ?? false
        let depth = UInt8(clamping: described["depth"]?.int ?? 0)
        switch described["kind"]?.string {
        case "heading":
            return PageElement(kind: .heading(level: UInt8(clamping: described["level"]?.int ?? 1)), text: text, depth: depth)
        case "listItem": return PageElement(kind: .listItem, text: text, depth: depth)
        case "cell": return PageElement(kind: .cell, text: text, depth: depth)
        case "link": return PageElement(kind: .link, text: text, depth: depth, focused: focused)
        case "button": return PageElement(kind: .button, text: text, depth: depth, focused: focused)
        case "checkbox": return PageElement(kind: .checkbox, text: text, value: .checked(described["checked"]?.bool ?? false), depth: depth, focused: focused)
        case "option": return PageElement(kind: .option, text: text, value: .selected(described["selected"]?.bool ?? false), depth: depth, focused: focused)
        case "field":
            let kind: OutlineFieldKind = switch described["field"]?.string {
            case "choice": .choice
            case "number": .number
            case "date": .date
            case "time": .time
            case "file": .file
            default: .text
            }
            let value: PageElement.Value = kind == .choice ? .none : .text(described["value"]?.string ?? "")
            return PageElement(kind: .field(kind), text: text, hint: OutlineFieldHint(inputType: described["type"]?.string ?? "", autocomplete: described["autocomplete"]?.string ?? ""),
                               value: value, depth: depth, focused: focused)
        default:
            return PageElement(kind: .text, text: text, depth: depth)
        }
    }

    // MARK: - Remote calls

    private func handle(_ element: Int) throws -> String {
        guard handles.indices.contains(element) else { throw Failure(description: "no such element in the latest read") }
        return handles[element]
    }

    private func evaluate(_ expression: String) async throws -> JSONValue {
        let result = try await session.send("Runtime.evaluate", ["expression": .string(expression), "returnByValue": true], session: target)
        try Self.check(result)
        return result["result"]?["value"] ?? nil
    }

    private func evaluateReference(_ expression: String) async throws -> String {
        let result = try await session.send("Runtime.evaluate", ["expression": .string(expression), "objectGroup": .string(Self.group)], session: target)
        try Self.check(result)
        guard let handle = result["result"]?["objectId"]?.string else { throw Failure(description: "the page's scan gave no object") }
        return handle
    }

    @discardableResult
    private func call(_ handle: String, _ function: String, _ arguments: [JSONValue] = []) async throws -> JSONValue {
        let result = try await session.send("Runtime.callFunctionOn", [
            "objectId": .string(handle), "functionDeclaration": .string(function), "returnByValue": true, "objectGroup": .string(Self.group),
            "arguments": .array(arguments.map { ["value": $0] }),
        ], session: target)
        try Self.check(result)
        return result["result"] ?? nil
    }

    private func items(of array: String) async throws -> [String] {
        let properties = try await session.send("Runtime.getProperties", ["objectId": .string(array), "ownProperties": true], session: target)
        let indexed = (properties["result"]?.array ?? []).compactMap { property -> (Int, String)? in
            guard let index = property["name"]?.string.flatMap({ Int($0) }), let handle = property["value"]?["objectId"]?.string else { return nil }
            return (index, handle)
        }
        return indexed.sorted { $0.0 < $1.0 }.map(\.1)
    }

    /// A script that threw. Only the exception's kind is kept: its message could quote the page.
    private static func check(_ result: JSONValue) throws {
        guard let exception = result["exceptionDetails"] else { return }
        let kind = exception["exception"]?["className"]?.string ?? "an exception"
        throw Failure(description: "a script in the page threw \(kind)")
    }

    private static func number(_ value: JSONValue?) -> Double? {
        switch value {
        case .int(let number)?: Double(number)
        case .double(let number)?: number
        default: nil
        }
    }
}
