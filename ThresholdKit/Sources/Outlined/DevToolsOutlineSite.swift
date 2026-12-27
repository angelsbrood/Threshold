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

    /// How long a page may take to load. A slow one can take more than 5 s (milestone 9, the stop
    /// hunt, cause 7), and one that never loads still ends the run.
    static let mostLoad: Duration = .seconds(30)
    private let patience: Duration
    /// How long each page took to load, the first included.
    public private(set) var loads: [Duration]

    init(session: DevToolsSession, target: String, mainFrame: String, loads: [Duration] = [], patience: Duration = mostLoad) {
        self.session = session
        self.target = target
        self.mainFrame = mainFrame
        self.loads = loads
        self.patience = patience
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
        let load = session.expect("Page.loadEventFired", session: target), asked = ContinuousClock.now
        try await session.send("Page.navigate", ["url": .string(url)], session: target)
        _ = try await load.wait(timeout: mostLoad)
        let took = asked.duration(to: .now)
        let tree = try await session.send("Page.getFrameTree", session: target)
        guard let frame = tree["frameTree"]?["frame"]?["id"]?.string else { throw Failure(description: "the page has no main frame") }
        return DevToolsOutlineSite(session: session, target: target, mainFrame: frame, loads: [took])
    }

    /// A tab for a page that's only looked at: behind this one, so the room's screen stays as it is, and with scripts off before
    /// it opens anything.
    public func beside() async throws -> (any SideTab)? {
        guard let id = try await session.send("Target.createTarget", ["url": "about:blank", "background": true])["targetId"]?.string else { throw Failure(description: "no second tab opened") }
        let made = try await session.attach(to: id)
        for domain in ["Page.enable", "Runtime.enable"] { try await session.send(domain, session: made) }
        try await session.send("Emulation.setScriptExecutionDisabled", ["value": true], session: made)
        return DevToolsSideTab(DevToolsOutlineSite(session: session, target: made, mainFrame: id), id: id, of: session)
    }

    /// Goes to `address` as the address bar would, and waits for its load.
    func go(to address: String) async throws {
        let load = session.expect("Page.loadEventFired", session: target), asked = ContinuousClock.now
        if let error = try await session.send("Page.navigate", ["url": .string(address)], session: target)["errorText"]?.string { throw Failure(description: "the page didn't open: \(error)") }
        _ = try await load.wait(timeout: patience)
        loads.append(asked.duration(to: .now))
    }

    public func open(_ url: String) async throws {
        try await go(to: url)
        _ = try await settle()
    }

    /// Closes the pipe: before the handoff attaches its own, as the room's relay serves one.
    public func close() { session.close() }

    public func read() async throws -> PageRead {
        _ = try? await session.send("Runtime.releaseObjectGroup", ["objectGroup": .string(Self.group)], session: target, timeout: .seconds(5))
        let list = try await evaluateReference(Self.scan)
        handles = try await items(of: list)
        let described = try await call(list, Self.describe)["value"]?.array ?? []
        guard described.count == handles.count else { throw Failure(description: "the page changed while it was read") }
        let page = try await evaluate("({origin: location.origin, path: location.pathname, query: location.search})")
        return PageRead(origin: page["origin"]?.string ?? "", path: page["path"]?.string ?? "", query: page["query"]?.string ?? "", elements: described.map(Self.element))
    }

    public func click(_ element: Int) async throws {
        let handle = try self.handle(element)
        arm()
        // An option of a select is chosen as the filler chooses one; anything else gets a real click.
        let chosen = try await call(handle, Self.chooseOption)["value"]?.bool ?? false
        if chosen { return }
        try await session.send("DOM.scrollIntoViewIfNeeded", ["objectId": .string(handle)], session: target)
        guard let at = try await call(handle, Self.clickPoint)["value"]?.array?.compactMap(Self.number), at.count == 2 else {
            throw Failure(description: "the element has no box to click")
        }
        let (x, y) = (at[0], at[1])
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

    public func set(_ value: String, in element: Int) async throws -> Bool {
        let handle = try handle(element)
        arm()
        return try await call(handle, Self.setBox, [.string(value)])["value"]?.bool ?? false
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
    /// load event, at most `mostLoad`; then 200 ms more. C2's adds the design's quiet (no request in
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
            while !loaded, started.duration(to: .now) < patience { try await Task.sleep(for: .milliseconds(50)) }
            guard loaded else { throw Failure(description: "the page didn't load in \(patience.components.seconds) s") }
            loads.append(started.duration(to: .now))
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
            let result = try await call(handle, "function(prefix) { return (this.id || '').startsWith(prefix) ? this.id : ''; }", [.string(prefix)])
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

    /// What both scripts below know of a page (milestone 9; review 5, finding 4), by HTML and its
    /// roles alone: which elements are controls, which hold words, and any other words the page
    /// writes, in a `div` or a `span`, one run of them at a time.
    static let shared = """
          const native = 'a,button,input,select,textarea,label.choice';
          const roles = '[role=button],[role=link],[role=menuitem],[role=tab],[role=radio],[role=option],[role=checkbox],[role=switch]';
          const holders = 'h1,h2,h3,h4,h5,h6,p,li,dt,dd,th,td,aside';
          const controls = 'a,button,input,select,textarea,label,summary,' + roles;
          const content = 'main,article,aside,section';
          // The site's own navigation and footer, and its banner: the way around it, not what a page is about.
          const isLandmark = e => {
            const footer = e.closest('footer');
            return !!e.closest('nav,[role=navigation],[role=contentinfo]') || (!!footer && !footer.parentElement.closest(content));
          };
          const isBanner = e => {
            const header = e.closest('header');
            return !!e.closest('[role=banner]') || (!!header && !header.parentElement.closest(content));
          };
          const shown = e => typeof e.checkVisibility !== 'function' || e.checkVisibility({visibilityProperty: true, opacityProperty: true});
          const squeezed = words => words.replace(/\\s+/g, ' ').trim();
          const ownText = e => {
            const copy = e.cloneNode(true);
            copy.querySelectorAll(controls).forEach(c => c.remove());
            return squeezed(copy.textContent || '');
          };
          const inLine = e => ['inline', 'contents'].includes(getComputedStyle(e).display);
          const blockOf = node => {
            let e = node.parentElement;
            while (e && e !== document.body && inLine(e)) e = e.parentElement;
            return e;
          };
          // Words in no control, and in no element that holds words already.
          const isPlain = node => {
            const e = node.parentElement;
            return !!e && !!node.data.trim() && !e.closest(holders + ',' + controls + ',option,script,style,noscript,template,svg,math,[aria-hidden=true]')
              && !isLandmark(e) && !isBanner(e) && shown(e);
          };
          // Each run of such words, by its first: broken by a control, by another block, and where its own ends.
          const runs = () => {
            const found = new Map();
            const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT);
            let run = null, block = null;
            while (walker.nextNode()) {
              const node = walker.currentNode;
              if (node.nodeType === Node.ELEMENT_NODE) {
                if (node.matches(controls) || !inLine(node)) run = null;
              } else if (isPlain(node)) {
                const its = blockOf(node);
                if (run && its === block) { run.push(node); continue; }
                run = [node];
                block = its;
                found.set(node, run);
              }
            }
            return found;
          };
          const roleOf = e => e.matches('a,button,input,select,textarea,label') ? '' : e.matches('summary') ? 'button' : e.matches(roles) ? e.getAttribute('role') : '';
        """

    /// The elements, in document order, each visible one once; and the first of each run of words
    /// that's in none of them.
    static let scan = """
        (() => {
        \(shared)
          const picked = [];
          const plain = runs();
          const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT);
          while (walker.nextNode()) {
            const e = walker.currentNode;
            if (e.nodeType !== Node.ELEMENT_NODE) {
              if (plain.has(e)) picked.push(e);
              continue;
            }
            if (!e.matches(holders + ',' + native + ',' + roles + ',summary') || !shown(e)) continue;
            if (e.closest('label.choice') && !e.matches('label.choice')) continue;
            if (e.parentElement.closest(roles + ',summary')) continue;
            if (e.matches('input[type=hidden]')) continue;
            if (e.matches(holders) && !roleOf(e) && ownText(e) === '') continue;
            picked.push(e);
            if (e instanceof HTMLSelectElement) for (const o of e.options) if (o.value !== '') picked.push(o);
          }
          return picked;
        })()
        """

    /// What each element is, by value.
    static let describe = """
        function() {
        \(shared)
          const text = e => squeezed(e.innerText || e.textContent || '');
          const named = e => (e.getAttribute('aria-labelledby') || '').split(/\\s+/).filter(id => id).map(id => document.getElementById(id)).filter(l => l).map(text).join(' ').trim();
          const labelOf = e => (e.labels && e.labels[0] ? text(e.labels[0]) : '') || named(e) || e.getAttribute('aria-label') || e.placeholder || '';
          const isPicked = (e, state) => e.getAttribute('aria-' + state) === 'true';
          // The handlers' structure (C3): the control, its form, its choice, the date or time it states.
          const forms = Array.from(document.forms);
          // Every way each can be sent: by a button, or as itself when it has none.
          const methodOf = \(FormMethod.ofForm), buttonsOf = \(FormMethod.buttonsOfForm), methodsOf = \(FormMethod.ofButtons);
          const ways = new Map(forms.map(form => {
            const method = methodOf.call(form), buttons = buttonsOf.call(form);
            return [form, buttons.length ? methodsOf.call(buttons).map(own => own || method) : [method]];
          }));
          const groups = new Map();
          const inputOf = e => e.matches('label.choice') ? e.querySelector('input') : e;
          const groupOf = e => {
            let key = null;
            const input = inputOf(e);
            if (e instanceof HTMLOptionElement) key = e.closest('select');
            else if (e instanceof HTMLSelectElement) key = e;
            else if (input && input.type === 'radio') key = forms.indexOf(input.form) + ':' + input.name;
            else if ((e.tagName === 'A' || e.tagName === 'BUTTON') && whenOf(e)) key = 'slots';
            else if (roleOf(e) === 'radio') key = e.closest('[role=radiogroup]');
            else if (roleOf(e) === 'option') key = e.closest('[role=listbox]');
            else if (e.tagName === 'A' || e.tagName === 'BUTTON' || roleOf(e) === 'link' || roleOf(e) === 'button') key = e.closest('ul,ol,table,[role=list]');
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
            const asks = ['radio', 'option'].includes(roleOf(e)) ? e.closest('[role=radiogroup],[role=listbox]') : null;
            if (asks) return labelOf(asks) || null;
            const select = e instanceof HTMLOptionElement ? e.closest('select') : e instanceof HTMLSelectElement ? e : null;
            return select ? (labelOf(select) || null) : null;
          };
          // Where a form goes: a path of this site's, or another's whole address.
          const actionOf = form => {
            try {
              const to = new URL(form.getAttribute('action') || location.href, location.href);
              return to.origin === location.origin ? to.pathname : to.href;
            } catch { return null; }
          };
          // The part a link is in, where it's one of a row of like parts that each hold a link, and the words shown beside the link there.
          const partOf = e => {
            for (let part = e; part.parentElement && part !== document.body; part = part.parentElement) {
              const like = Array.from(part.parentElement.children).filter(s => s.tagName === part.tagName && s.className === part.className && (s.matches('a[href]') || s.querySelector('a[href]')));
              if (like.length > 1) return part;
            }
            return null;
          };
          const besideOf = e => {
            const part = e.tagName === 'A' && groupOf(e) === null && !isLandmark(e) && !isBanner(e) ? partOf(e) : null;
            if (!part) return null;
            const walker = document.createTreeWalker(part, NodeFilter.SHOW_TEXT), words = [];
            while (walker.nextNode()) {
              const holder = walker.currentNode.parentElement;
              if (!holder.closest(controls + ',option,script,style,noscript,template,svg,[aria-hidden=true]') && shown(holder)) words.push(walker.currentNode.data);
            }
            return squeezed(words.join(' ')).slice(0, 300);
          };
          const structureOf = e => {
            const input = inputOf(e) || e;
            const form = input.form || null;
            const sent = e instanceof HTMLOptionElement ? e.closest('select') : input;
            return {autocomplete: (input.getAttribute('autocomplete') || '').toLowerCase().split(/\\s+/).filter(t => t),
                    control: controlOf(e), required: !!input.required || !!e.closest('[role=radiogroup][aria-required=true],[role=listbox][aria-required=true]'), form: form ? forms.indexOf(form) : null,
                    group: groupOf(e), when: whenOf(e), target: e.tagName === 'A' ? e.getAttribute('href') : null, legend: legendOf(e),
                    name: form && sent ? (sent.getAttribute('name') || null) : null, action: form ? actionOf(form) : null,
                    sends: form && (e instanceof HTMLOptionElement || ['radio', 'checkbox'].includes(input.type) || input.tagName === 'BUTTON') ? input.value : null,
                    asks: !!form && (form.getAttribute('method') || '').toLowerCase() === 'get', ways: ways.get(form) || [],
                    disabled: input.matches(':disabled') || e.getAttribute('aria-disabled') === 'true',
                    landmark: isLandmark(e), apart: isBanner(e) || !!e.closest('search,[role=search]'), beside: besideOf(e)};
          };
          const plain = runs();
          return this.map(e => {
            if (plain.has(e)) {
              const words = plain.get(e), time = words.map(w => w.parentElement.closest('time[datetime]')).find(t => t);
              return {kind: 'text', text: squeezed(words.map(w => w.data).join(' ')), depth: 0, structure: {when: time ? time.getAttribute('datetime') : null}};
            }
            const base = {type: e.type || '', autocomplete: e.getAttribute ? (e.getAttribute('autocomplete') || '') : '', focused: e === document.activeElement, depth: 0,
                          structure: structureOf(e)};
            if (e instanceof HTMLOptionElement) return {...base, kind: 'option', text: text(e), selected: e.selected, depth: 1, focused: false};
            if (e.matches('label.choice')) {
              const input = e.querySelector('input');
              return {...base, kind: 'option', text: text(e), selected: !!(input && input.checked), focused: !!input && input === document.activeElement};
            }
            switch (roleOf(e)) {
              case 'button': case 'menuitem': case 'tab': return {...base, kind: 'button', text: text(e) || labelOf(e)};
              case 'link': return {...base, kind: 'link', text: text(e) || labelOf(e)};
              case 'radio': return {...base, kind: 'option', text: text(e) || labelOf(e), selected: isPicked(e, 'checked')};
              case 'option': return {...base, kind: 'option', text: text(e) || labelOf(e), selected: isPicked(e, 'selected')};
              case 'checkbox': case 'switch': return {...base, kind: 'checkbox', text: text(e) || labelOf(e), checked: isPicked(e, 'checked')};
            }
            if (/^H[1-6]$/.test(e.tagName)) return {...base, kind: 'heading', level: Math.min(Number(e.tagName[1]), 3), text: ownText(e)};
            if (e.tagName === 'LI') return {...base, kind: 'listItem', text: ownText(e)};
            if (e.tagName === 'TD' || e.tagName === 'TH') return {...base, kind: 'cell', text: ownText(e)};
            if (e.matches('p,dt,dd,aside')) return {...base, kind: 'text', text: ownText(e)};
            if (e.tagName === 'A') return {...base, kind: 'link', text: text(e) || labelOf(e)};
            if (e.tagName === 'BUTTON' || (e.tagName === 'INPUT' && /^(submit|button|reset)$/.test(e.type))) return {...base, kind: 'button', text: text(e) || e.value || labelOf(e)};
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

    /// Where a click on the element lands on it, in the window: the middle of its first piece. A link
    /// that wraps has a piece for each line, and the middle of the box round them all can be the gap
    /// between them (milestone 9, the stop hunt, cause 5). Where something else lies over that point
    /// it's the first place on a piece where the element is on top, then on its label, which chooses
    /// it too: a control the site hides behind its own drawing of one. With none, the first piece's
    /// middle, as if nothing were over it. Null for an element with no box.
    static let clickPoint = """
        function() {
          const root = this.getRootNode(), page = root.elementFromPoint ? root : document;
          const pieces = e => [...e.getClientRects()].filter(r => r.width > 0 && r.height > 0);
          const middle = r => [r.left + r.width / 2, r.top + r.height / 2];
          const places = [[.5, .5], [.25, .5], [.75, .5], [.5, .25], [.5, .75], [.1, .1], [.9, .1], [.1, .9], [.9, .9]];
          const reaches = hit => {
            if (!hit) return false;
            if (this.contains(hit)) return true;
            const label = hit.closest('label');
            return !!label && label.control === this && !hit.closest('a, button');
          };
          for (const e of [this, ...(this.labels || [])]) {
            for (const r of pieces(e)) {
              for (const [u, v] of places) {
                const at = [r.left + r.width * u, r.top + r.height * v];
                if (reaches(page.elementFromPoint(...at))) return at;
              }
            }
          }
          const first = pieces(this)[0];
          return first ? middle(first) : null;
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

    /// Sets a box's value as the filler does, with the events a page listens for, and says whether
    /// the box allows it. One the page has closed is left as it is; so is one whose own bounds don't
    /// hold the value, tried first on a copy the page never sees.
    static let setBox = """
        function(value) {
          if (!(this instanceof HTMLInputElement) || this.disabled || this.readOnly) return false;
          const copy = this.cloneNode();
          copy.value = value;
          if (copy.value === '' || !copy.validity.valid) return false;
          Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(this, value);
          this.dispatchEvent(new Event('input', {bubbles: true}));
          this.dispatchEvent(new Event('change', {bubbles: true}));
          return this.value !== '' && this.validity.valid;
        }
        """

    static func element(_ described: JSONValue) -> PageElement {
        var element = kindOf(described)
        element.structure = structure(described["structure"])
        return element
    }

    static func structure(_ value: JSONValue?) -> PageStructure {
        guard let value else { return PageStructure() }
        let ways = value["ways"]?.array?.map { FormMethod(stated: $0.string) } ?? []
        return PageStructure(autocomplete: value["autocomplete"]?.array?.compactMap(\.string) ?? [], control: value["control"]?.string ?? "",
                             required: value["required"]?.bool ?? false, form: value["form"]?.int, group: value["group"]?.int, when: value["when"]?.string,
                             target: value["target"]?.string, legend: value["legend"]?.string, name: value["name"]?.string, sends: value["sends"]?.string, action: value["action"]?.string, asks: value["asks"]?.bool ?? false,
                             posts: !ways.isEmpty && ways.allSatisfy { $0 == .post },
                             disabled: value["disabled"]?.bool ?? false, landmark: value["landmark"]?.bool ?? false, apart: value["apart"]?.bool ?? false, beside: value["beside"]?.string)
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

/// `DevToolsOutlineSite.beside`'s.
@MainActor
final class DevToolsSideTab: SideTab {
    private let page: DevToolsOutlineSite, id: String, session: DevToolsSession

    init(_ page: DevToolsOutlineSite, id: String, of session: DevToolsSession) { (self.page, self.id, self.session) = (page, id, session) }

    func open(_ address: String, on origin: String) async throws -> PageRead {
        try await page.go(to: origin + address)
        return try await page.read()
    }

    func close() async throws { try await session.send("Target.closeTarget", ["targetId": .string(id)]) }
}
