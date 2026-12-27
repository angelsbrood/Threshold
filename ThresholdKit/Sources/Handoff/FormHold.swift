import CleanRoom
import Fields
import Foundation
import Providers

// Every form a web agent is about to send is held in the page before its site gets anything (milestone 9, stepping
// in; the planner, 2026-12-25), so Threshold can look at it and enter what the agent wasn't told. That it's held is
// the page's structure alone: a press that would send a form, whatever the page, the words or the box. No model says
// whether, and no site, kind of site or word is named here.

/// One box of a held form, as the page has it now.
public struct HeldBox: Sendable, Equatable {
    /// Its place among the form's boxes.
    public var place: Int
    /// What it asks; nil for a kind nothing here can fill, such as a file or a month.
    public var asks: FormBox?
    /// The same with the words of its row, as the approval sheet shows it (`RowWords`): what it costs, say. Nil where they add nothing.
    /// For a kind nothing here can fill it's the site's words for it.
    public var onSheet: FormBox?
    /// What it's called by itself, where its row's words may be another box's as well (`RowWords`): what a reader of what it has set is shown,
    /// while the sheet shows them all (the planner, 2026-12-27). Nil where they're its own.
    public var alone: FormBox?
    /// The heading of the group it's in, where its question starts with that.
    public var heading: String
    /// What it holds; nil when it's empty.
    public var holds: BoxValue?
    /// Whether it's as the site sent it: nobody has touched it.
    public var isSites: Bool
    /// Whether the site sent it with something in it, or chosen, or ticked.
    public var wasSet: Bool
    /// Whether the page shows it, by the rule the hand fills by (`FormControl.isShown`). A round button or a tick box
    /// the site draws itself is shown where its label is.
    public var isShown: Bool
    /// Whether it asks for a detail of the person's, by its token or its type: theirs to release and never filled here.
    public var isDetail: Bool
    /// Whether it takes several lines: a text to write, which no answer picked among the person's words is (the planner, 2026-12-25).
    public var isLines: Bool
    /// The field it's sent as, and what the form would send in it now; nil for one it doesn't send, and for a detail, which is never read.
    public var field: String
    public var sends: String?
    /// How many of the form's boxes before it go by the same name, as the rows of a list may.
    public fileprivate(set) var nth = 0
    fileprivate var name: String { field.isEmpty ? asks?.question ?? "" : field }
    /// What it's known by from one look at the form to the next, wherever it stands by then.
    public var key: String { "\(name) \(nth)" }

    public init(place: Int, asks: FormBox?, onSheet: FormBox? = nil, heading: String = "", holds: BoxValue? = nil, isSites: Bool = true, wasSet: Bool? = nil, isShown: Bool = true, isDetail: Bool = false, isLines: Bool = false, field: String = "", sends: String? = nil, alone: FormBox? = nil) {
        self.place = place
        self.asks = asks
        self.onSheet = onSheet
        self.alone = alone
        self.heading = heading
        self.holds = holds
        self.isSites = isSites
        self.wasSet = wasSet ?? (isSites && holds != nil)
        self.isShown = isShown
        self.isDetail = isDetail
        self.isLines = isLines
        self.field = field
        self.sends = sends
    }
}

/// A form the page was about to send.
public struct HeldForm: Sendable, Equatable {
    /// The page's heading, or what it's called where it has none, and what it shows, the first of it where it's long: the site's words.
    public var page: String
    public var shown: String
    /// The page's origin, and the one the form is sent to.
    public var origin: String
    public var sentTo: String
    /// Where on it the form is sent, without a query, and how.
    public var path: String
    public var method: String
    /// Whether it only looks something up on the site: a search, by its role or its box's type.
    public var isSearch: Bool
    /// Whether it has a password box, shown or not.
    public var asksForAPassword: Bool
    /// Whether it has a box for a code that was sent to the person, or for a card's details: the security code has three digits, as
    /// a harmless number may.
    public var asksForACode: Bool
    public var boxes: [HeldBox]
    /// Those the site draws itself with no real one in them, on or off: the sheet alone has them, and nothing is entered there or read for an
    /// answer. Their places go on from the boxes'.
    public var drawn: [HeldBox]

    public init(page: String = "", shown: String = "", origin: String, sentTo: String? = nil, path: String = "", method: String = "GET", isSearch: Bool = false, asksForAPassword: Bool = false, asksForACode: Bool = false, boxes: [HeldBox], drawn: [HeldBox] = []) {
        self.page = page
        self.shown = shown
        self.origin = origin
        self.sentTo = sentTo ?? origin
        self.path = path
        self.method = method
        self.isSearch = isSearch
        self.asksForAPassword = asksForAPassword
        self.asksForACode = asksForACode
        self.boxes = boxes
        self.drawn = drawn
        var seen: [String: Int] = [:]
        for index in boxes.indices {
            self.boxes[index].nth = seen[boxes[index].name, default: 0]
            seen[boxes[index].name, default: 0] += 1
        }
    }
}

/// The page an agent works on, with its forms held: Chromium over a DevTools session, or a test's stand-in.
/// The page in front as it is now, for an agent inside that goes on from it (milestone 9; the planner, 2026-12-27).
public struct PageNow: Sendable, Equatable {
    /// Its address, its words and what its boxes hold, as a hash.
    public var state: String
    /// What the box that has the focus holds, whole; nil where none that takes words does, and for a detail of the person's.
    public var holds: String?

    public init(state: String, holds: String? = nil) { (self.state, self.holds) = (state, holds) }
}

@MainActor
public protocol FormHold: AnyObject {
    /// Makes sure the page in front holds its forms. Throws when it can't: then nothing is pressed.
    func ready() async throws
    /// The form a press just now was about to send, waited for at most `patience`; nil when it was about to send none.
    func held(within patience: Duration) async throws -> HeldForm?
    /// The held form as it is now.
    func again() async throws -> HeldForm?
    /// Whether the box held it once entered.
    func enter(_ value: BoxValue, in box: HeldBox) async throws -> Bool
    /// Takes out what the site had set in a box: a tick comes off, or the site's own answer at `answer` stands instead. Whether the box took it.
    func takeOut(_ box: HeldBox, for answer: Int?) async throws -> Bool
    /// Puts a box back as the site sent it.
    func putBack(_ box: HeldBox) async throws
    /// Lets the held form go, by the press that was held. False when it stayed, the page's own check having kept it.
    func letGo() async throws -> Bool
    /// Whether the Tab key, or shift with it, goes to something else on the page and not on to the browser's own buttons.
    func tabStays(back: Bool) async throws -> Bool
    /// Whether the page in front has a form that asks something nobody's details answer: a question about a box is about one of its own.
    func asksSomething() async throws -> Bool
    /// The page in front as it is now; nil where it can't say.
    func now() async throws -> PageNow?
    /// The forms the page sent that weren't held: by its own script, or from a frame.
    var unheld: Int { get }
    /// Holds every request the browser is about to send as well, over the same way to the page. Before the site opens: a page
    /// that's open already sends as before.
    func holdPresses() async throws -> any PressHold
    /// Holds nothing from here on: what's pressed next, Threshold's own press of the last button among it, goes at once.
    func stop() async throws
    /// Closes the way to the page. What the page was told to hold it goes on holding, with nobody to let it go: `stop` comes first.
    func close()
}

extension FormHold {
    public func now() async throws -> PageNow? { nil }
    public func holdPresses() async throws -> any PressHold { throw FillerPageError(description: "this page's requests can't be held") }
    public func takeOut(_ box: HeldBox, for answer: Int?) async throws -> Bool { false }
}

/// The page's side, in a world of its own that the page's scripts can't see or change.
enum FormHoldScript {
    /// Holds each press that would send a form, from before any script of the page's runs. A press on a button that sends
    /// one is held as a click, and Return makes that click itself; a form sent another way, but by a script's bare `submit()`,
    /// is held as it's sent. The main frame's alone.
    static let world = "threshold-hold"
    /// The host's ear in it, for the forms of a page that isn't held (`FormWatch`). Without it a page tells nothing.
    static let ear = "thresholdSent"
    /// The most characters of the page's own words read beside a form.
    static let shown = 2000
    /// What reads a form's boxes and changes one, for a page that holds its forms and for one that doesn't.
    private static let reading = """
        // What was pressed on this page, by which it's known what the agent changed of the boxes a site draws itself.
        const touched = new WeakSet();
        const words = text => (text ?? '').replace(/\\s+/g, ' ').trim();
        const own = node => {
          const copy = node.cloneNode(true);
          copy.querySelectorAll('input, select, textarea, button, script, style, template').forEach(e => e.remove());
          return words(copy.textContent);
        };
        const named = ids => words(words(ids).split(' ').map(id => document.getElementById(id)).filter(e => e).map(own).join(' '));
        const said = e => named(e.getAttribute('aria-labelledby')) || words(e.getAttribute('aria-label'));
        const label = e => words([...(e.labels ?? [])].map(own).join(' ')) || said(e) || words(e.getAttribute('title')) || words(e.getAttribute('placeholder'));
        const group = e => e.parentElement?.closest('[role=radiogroup], [role=group], fieldset');
        const heading = e => {
          const its = group(e), legend = its?.querySelector(':scope > legend');
          return its ? (legend ? own(legend) : '') || said(its) : '';
        };
        const hinted = (question, e) => {
          const hint = e ? named(e.getAttribute('aria-describedby')) : '';
          return hint && !question.includes(hint) ? words(question + ' (' + hint + ')') : question;
        };
        const isSeen = e => {
          const r = e.getBoundingClientRect(), d = document.documentElement;
          return e.checkVisibility({opacityProperty: true, visibilityProperty: true}) && r.width >= \(FieldCheck.shortestSide) && r.height >= \(FieldCheck.shortestSide)
            && r.right + scrollX > 0 && r.bottom + scrollY > 0 && r.left + scrollX < d.scrollWidth && r.top + scrollY < d.scrollHeight;
        };
        const isDrawn = e => isSeen(e) || [...(e.labels ?? [])].some(isSeen);
        const isDetail = e => {
          const token = words(e.getAttribute('autocomplete')).toLowerCase();
          return ['email', 'tel', 'password'].includes(e.type) || !['', 'on', 'off'].includes(token);
        };
        \(RowWords.script())
        const kinds = {text: 'words', search: 'words', url: 'words', textarea: 'words', email: 'words', tel: 'words', password: 'words', number: 'number', range: 'number', date: 'day', time: 'time'};
        // A box of words that asks for a number's keys is one for a number.
        const kind = e => e.type === 'text' && ['decimal', 'numeric'].includes(e.inputMode) ? 'number' : kinds[e.type] ?? null;
        const listed = select => [...select.options].filter(o => o.value !== '' && !o.disabled);
        // What the browser makes of the site's own value: it gives a slider and a colour one where the site gave none.
        const sent = e => {
          const its = document.createElement(e.localName);
          for (const name of ['type', 'min', 'max', 'step']) if (e.hasAttribute(name)) its.setAttribute(name, e.getAttribute(name));
          its.value = e.defaultValue;
          return its.value;
        };
        const first = select => [...select.options].find(o => o.defaultSelected) ?? [...select.options].find(o => !o.disabled) ?? null;

        // The form's boxes in order: a group of round buttons is one, with the site's answers its buttons.
        const read = form => {
          const result = [], groups = new Map();
          for (const e of form.elements) {
            const isControl = e instanceof HTMLInputElement || e instanceof HTMLSelectElement || e instanceof HTMLTextAreaElement;
            if (!isControl || e.matches(':disabled') || ['hidden', 'submit', 'button', 'reset', 'image'].includes(e.type)) continue;
            if (e.type === 'radio') {
              const name = e.name || '#' + result.length;
              if (!groups.has(name)) { groups.set(name, {type: 'radio', elements: []}); result.push(groups.get(name)); }
              groups.get(name).elements.push(e);
            } else result.push({type: e.type, elements: [e]});
          }
          return result;
        };
        const isSearch = (form, boxes) => form.getAttribute('role') === 'search' || !!form.closest('[role=search], search') || boxes.some(b => b.type === 'search');
        // A box as `told` has it, with the words of its row: a tick, a choice or a number, whose price may stand there, or what nothing here can fill.
        const onSheet = (rows, {type, elements}, box) => ({
          question: type === 'radio' || !['tick', 'list', 'number', null].includes(box.kind) ? box.question : rows(elements[0], box.question, true),
          answers: type === 'radio' ? elements.map((e, i) => rows(e, box.answers[i], true)) : box.answers,
          shared: type === 'radio' ? elements.some(rows.isShared) : ['tick', 'list', 'number', null].includes(box.kind) && rows.isShared(elements[0]),
        });
        const told = ({type, elements}, place) => {
          const e = elements[0], box = {place, name: e.name, detail: isDetail(e), required: elements.some(e => e.required) || group(e)?.getAttribute('aria-required') === 'true', answers: []};
          if (type === 'radio') {
            const on = elements.findIndex(e => e.checked);
            return {...box, kind: 'list', question: hinted(heading(e), group(e)), answers: elements.map(label), answer: on < 0 ? null : on, sends: on < 0 ? null : elements[on].value,
                    sites: elements.every(e => e.checked === e.defaultChecked), set: elements.some(e => e.defaultChecked), shown: elements.every(isDrawn)};
          }
          const under = type === 'checkbox' ? heading(e) : '', question = hinted(under ? under + ': ' + label(e) : label(e), e);
          if (type === 'checkbox') return {...box, kind: 'tick', question, under, ticked: e.checked, sends: e.checked ? e.value : null, sites: e.checked === e.defaultChecked, set: e.defaultChecked, shown: isDrawn(e)};
          if (type === 'select-one') {
            const answers = listed(e), on = answers.indexOf(e.selectedOptions[0]);
            return {...box, kind: 'list', question, answers: answers.map(o => words(o.text)), answer: on < 0 ? null : on, sends: on < 0 ? null : e.value, sites: (e.selectedOptions[0] ?? null) === first(e), set: answers.includes(first(e)), shown: isSeen(e)};
          }
          // A list of which several can be chosen: nothing here answers one, but the site's own choices are the site's.
          if (type === 'select-multiple') {
            const all = [...e.options];
            return {...box, kind: null, question, text: all.some(o => o.selected) ? all.filter(o => o.selected).map(o => words(o.text)).join(', ') : null, sends: null, sites: all.every(o => o.selected === o.defaultSelected), set: all.some(o => o.defaultSelected), shown: isSeen(e)};
          }
          // What a detail's box holds is never read.
          const holds = words(e.value) !== '';
          return {...box, kind: kind(e), lines: e.type === 'textarea', question, text: box.detail || type === 'file' ? (holds ? '' : null) : holds ? e.value : null, sends: box.detail || !(type in kinds) || !holds ? null : e.value,
                  sites: e.value === sent(e), set: words(sent(e)) !== '', shown: isSeen(e)};
        };
        // As the last page's are read (`SetControls.ofForm`), whether on or off.
        const drawnIn = (form, rows) => [...form.querySelectorAll('[aria-checked]:not(input)')].filter(e => !e.querySelector('input')).map(e => {
          const isOne = ['radio', 'menuitemradio'].includes(words(e.getAttribute('role'))), alone = said(e) || own(e), name = rows(e, alone);
          const labels = words(e.getAttribute('aria-labelledby')).split(' ').map(id => document.getElementById(id));
          return {question: isOne ? heading(e) : name, answers: isOne ? [name] : [], alone: rows.isShared(e) ? alone : null, shown: isSeen(e), sites: ![e, ...labels].some(e => touched.has(e)),
                  on: e.getAttribute('aria-checked') === 'true' && e.getAttribute('aria-disabled') !== 'true'};
        });
        const set = (e, value) => {
          const proto = e instanceof HTMLSelectElement ? HTMLSelectElement.prototype : e instanceof HTMLTextAreaElement ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
          Object.getOwnPropertyDescriptor(proto, 'value').set.call(e, value);
          changed(e);
        };
        const changed = e => { for (const name of ['input', 'change']) e.dispatchEvent(new Event(name, {bubbles: true})); };
        // A round button or a tick box is pressed as a person presses it, so the page's own script hears of it.
        const press = (e, on) => { if (e.checked !== on) e.click(); if (e.checked !== on) { e.checked = on; changed(e); } };
        const option = (e, o) => { e.selectedIndex = o ? [...e.options].indexOf(o) : -1; changed(e); };

        // A form with its boxes, as they are now.
        const look = ({form, button}, boxes) => {
          const of = name => Object.getOwnPropertyDescriptor(HTMLFormElement.prototype, name).get.call(form);
          const to = new URL(button?.hasAttribute('formaction') ? button.formAction : of('action'), location.href), way = button?.hasAttribute('formmethod') ? button.formMethod : of('method');
          const rows = rowsOf(form), heads = [...document.querySelectorAll('h1')].find(isSeen);
          return {page: words(heads?.textContent) || words(document.title), shown: (document.querySelector('main') ?? document.body).innerText.slice(0, \(shown)), origin: location.origin, to: to.origin, path: to.pathname, method: way.toUpperCase(), boxes: boxes.map(told).map((box, i) => !box.detail ? {...box, sheet: onSheet(rows, boxes[i], box)} : box),
                  drawn: drawnIn(form, rows),
                  search: isSearch(form, boxes),
                  password: [...form.elements].some(e => e.type === 'password'),
                  code: [...form.elements].some(e => words(e.getAttribute('autocomplete')).toLowerCase().split(' ').some(t => t === 'one-time-code' || t.startsWith('cc-')))};
        };
        // Takes out what the site had set: a tick comes off, or the site's own answer at that place stands instead.
        const takeOut = ({type, elements}, answer) => {
          const e = elements[0];
          if (type === 'checkbox' && answer === null) { press(e, false); return !e.checked; }
          if (type === 'radio' && answer !== null) { press(elements[answer], true); return elements[answer].checked; }
          if (type === 'select-one' && answer !== null) { const o = listed(e)[answer]; option(e, o); return e.selectedOptions[0] === o; }
          return false;
        };
        """
    static let install = """
        (() => {
          if (window !== window.top) return;
          if (globalThis.hold) { hold.start(); return; }
          let held = null, boxes = [], letting = false, going = null, off = false;
        \(reading)
          // One that goes while nothing is held, to a host that listens for it (`FormWatch`). By which button, only its submitting says.
          let gone = null;
          const goes = form => {
            const ear = globalThis.\(ear);
            if (!off || typeof ear !== 'function') return;
            let its = null;
            try { its = look({form, button: gone?.form === form ? gone.button : null}, read(form)); } catch {}
            ear(JSON.stringify(its));
          };
        \(PressScript.part)
          globalThis.hold = {
        \(PressScript.calls)
            start() { off = false; },
            stop() { off = true; held = null; boxes = []; return true; },
            read() {
              if (!held) return null;
              boxes = read(held.form);
              return look(held, boxes);
            },
            touch(all) { for (const e of all) if (e instanceof Element) touched.add(e); return true; },
            enter(place, value) {
              const {type, elements} = boxes[place], e = elements[0];
              if (type === 'radio') { press(elements[value.answer], true); return elements[value.answer].checked; }
              if (type === 'checkbox') { press(e, true); return e.checked; }
              if (type === 'select-one') { const o = listed(e)[value.answer]; option(e, o); return e.selectedOptions[0] === o; }
              set(e, value.text);
              return e.value === value.text && e.validity.valid;
            },
            takeOut(place, answer) { return takeOut(boxes[place], answer); },
            putBack(place) {
              const {type, elements} = boxes[place], e = elements[0];
              if (type === 'radio') for (const e of elements) { if (e.checked !== e.defaultChecked) { e.checked = e.defaultChecked; changed(e); } }
              else if (type === 'checkbox') press(e, e.defaultChecked);
              else if (type === 'select-one') option(e, first(e));
              else if (type === 'select-multiple') { for (const o of e.options) o.selected = o.defaultSelected; changed(e); }
              else set(e, e.defaultValue);
            },
            letGo() {
              if (!held) return {went: false, browser: false};
              const {form, button} = held;
              held = null; boxes = []; letting = true; going = null;
              // What goes is the form as home leaves it: that's the page to read, and not the one that was pressed.
              announce(button ?? pressed ?? form, 'go');
              try { button ? button.click() : form.requestSubmit(); } finally { letting = false; }
              // A page's own script may keep the browser from sending it, and send it itself.
              return {went: !!going, browser: !!going && !going.defaultPrevented};
            },
            asks() {
              return [...document.forms].some(form => {
                const its = read(form);
                return !isSearch(form, its) && its.map(told).some(b => b.kind && b.shown && !b.detail);
              });
            },
            now() {
              const e = document.activeElement, isText = e instanceof HTMLTextAreaElement || (e instanceof HTMLInputElement && e.type in kinds);
              // Of a detail's box no more than how much it holds.
              const holds = e => isDetail(e) ? e.value.length : ['radio', 'checkbox'].includes(e.type) ? e.checked : e.type === 'select-multiple' ? [...e.selectedOptions].map(o => o.index) : e.value;
              const boxes = [...document.querySelectorAll('input, select, textarea')].map(holds);
              const drawn = [...document.querySelectorAll('[aria-checked], [aria-selected], [aria-pressed]')].map(e => ['checked', 'selected', 'pressed'].map(a => e.getAttribute('aria-' + a)));
              return {state: JSON.stringify([location.href, document.body?.innerText, boxes, drawn]), holds: isText && !isDetail(e) ? e.value : null};
            },
            tabStays(back) {
              if (!document.hasFocus()) return false;
              const all = [...document.querySelectorAll('a[href], area[href], button, input, select, textarea, summary, iframe, audio[controls], video[controls], [contenteditable], [tabindex]')]
                .filter(e => e.tabIndex >= 0 && !e.matches(':disabled') && e.type !== 'hidden' && e.checkVisibility({visibilityProperty: true}));
              const on = document.activeElement, is = side => e => !!(on.compareDocumentPosition(e) & side) && !on.contains(e);
              if (!on || on === document.body) return !back && all.length > 0;
              return all.some(is(back ? Node.DOCUMENT_POSITION_PRECEDING : Node.DOCUMENT_POSITION_FOLLOWING));
            }
          };
          const take = (event, form, button) => {
            event.preventDefault();
            event.stopImmediatePropagation();
            held = {form, button};
          };
          const sends = e => (e instanceof HTMLButtonElement || e instanceof HTMLInputElement) && ['submit', 'image'].includes(e.type) && e.form && !e.matches(':disabled');
          for (const name of ['click', 'keydown']) window.addEventListener(name, event => { if (event.isTrusted) hold.touch(event.composedPath()); }, true);
          window.addEventListener('click', event => {
            const button = event.composedPath().find(sends);
            if (button && !letting && !off) take(event, button.form, button);
          }, true);
          window.addEventListener('submit', event => {
            if (letting) going = event; else if (!off) take(event, event.target, event.submitter);
            else { gone = {form: event.target, button: event.submitter}; goes(event.target); }
          }, true);
          window.addEventListener('formdata', event => goes(event.target), true);
        })()
        """
    /// A form nobody holds, such as the last page's, read as a held one is.
    static let ofForm = "function() { \(reading)\n return look({form: this, button: null}, read(this)); }"
    /// What a page says, line by line as it shows it.
    static let words = "document.body.innerText.split('\\n').map(line => line.split(/\\s+/).join(' ').trim()).filter(line => line)"
    /// Takes something out of one of its boxes (`FormHold.takeOut`).
    static let takeOut = "function(place, answer) { \(reading)\n const box = read(this)[place]; return !!box && takeOut(box, answer); }"

    /// The same holding nothing: a page tells of each form as it goes, where a host listens.
    static let watch = install + "\n; globalThis.hold?.stop();"

    /// The held form, as the page gave it.
    static func form(_ read: JSONValue) throws -> HeldForm {
        guard let origin = read["origin"]?.string, let boxes = read["boxes"]?.array else { throw FillerPageError(description: "a held form couldn't be read") }
        let drawn = (read["drawn"]?.array ?? []).enumerated().map { place, box in
            let answers = (box["answers"]?.array ?? []).map { $0.string ?? "" }
            func called(_ words: String) -> FormBox { answers.isEmpty ? FormBox(words, .tick) : FormBox(box["question"]?.string ?? "", .list, answers: [words]) }
            return HeldBox(place: boxes.count + place, asks: nil, onSheet: FormBox(box["question"]?.string ?? "", answers.isEmpty ? .tick : .list, answers: answers),
                           holds: box["on"]?.bool == true ? answers.isEmpty ? .tick : .answer(0) : nil, isSites: box["sites"]?.bool ?? false, wasSet: true, isShown: box["shown"]?.bool ?? false, alone: box["alone"]?.string.map(called))
        }
        return HeldForm(page: read["page"]?.string ?? "", shown: read["shown"]?.string ?? "", origin: origin, sentTo: read["to"]?.string ?? "", path: read["path"]?.string ?? "", method: read["method"]?.string ?? "", isSearch: read["search"]?.bool ?? false, asksForAPassword: read["password"]?.bool ?? true, asksForACode: read["code"]?.bool ?? true,
                        boxes: boxes.enumerated().map { place, box in
            let kind = box["kind"]?.string.flatMap(FormBox.Kind.init)
            let holds: BoxValue? = switch kind {
            case .list: box["answer"]?.int.map(BoxValue.answer)
            case .tick: box["ticked"]?.bool == true ? .tick : nil
            default: box["text"]?.string.map(BoxValue.text)
            }
            func asks(_ said: JSONValue?, _ kind: FormBox.Kind?) -> FormBox? {
                kind.map { FormBox(said?["question"]?.string ?? "", $0, answers: (said?["answers"]?.array ?? []).map { $0.string ?? "" }, isRequired: box["required"]?.bool ?? false) }
            }
            let onSheet = box["sheet"].flatMap { asks($0, kind ?? .words) }
            return HeldBox(place: place, asks: asks(box, kind), onSheet: onSheet == asks(box, kind) ? nil : onSheet, heading: box["under"]?.string ?? "",
                           // What the read didn't give counts as touched, as not shown and as a detail.
                           holds: holds, isSites: box["sites"]?.bool ?? false, wasSet: box["set"]?.bool ?? false, isShown: box["shown"]?.bool ?? false, isDetail: box["detail"]?.bool ?? true, isLines: box["lines"]?.bool ?? false, field: box["name"]?.string ?? "", sends: box["sends"]?.string, alone: box["sheet"]?["shared"]?.bool == true ? asks(box, kind ?? .words) : nil)
        }, drawn: drawn)
    }

    /// `hold`'s own `call`, for the page to run.
    static func enter(_ value: BoxValue, in box: HeldBox) throws -> String {
        let held: JSONValue = switch value {
        case .text(let text): ["text": .string(text)]
        case .tick: [:]
        case .answer(let place): ["answer": .int(place)]
        }
        return "hold.enter(\(box.place), \(String(decoding: try JSONEncoder().encode(held), as: UTF8.self)))"
    }
}

/// Chromium's page, over the room's DevTools session. It's attached for the whole run, with the lockdown lifted, so the
/// agent on it is kept to the page (`PageOnly`), and it's for made-up sites alone.
@MainActor
public final class DevToolsFormHold: FormHold {
    private let session: DevToolsSession
    private let target: String
    private var listener: Task<Void, Never>?
    /// What puts the hold in every page the tab opens.
    private var script: String?
    /// The forms the browser says it was asked to send, and those let go here.
    private var sent = 0, letThrough = 0

    private init(_ session: DevToolsSession, target: String) {
        self.session = session
        self.target = target
        let events = session.events()
        listener = Task { @MainActor [weak self] in
            for await event in events where event.session == target && event.method == "Page.frameRequestedNavigation" {
                if event.params["reason"]?.string?.hasPrefix("formSubmission") == true { self?.sent += 1 }
            }
        }
    }

    public var unheld: Int { max(0, sent - letThrough) }

    /// Attaches to the room's one page, once the lockdown's lift has reached Chromium, and holds the forms of every page it opens.
    public static func open(_ session: DevToolsSession) async throws -> DevToolsFormHold {
        _ = try await DevToolsBrowser.waitUntilAllowed(session)
        let pages = try await session.targets().filter { $0.type == "page" }
        guard pages.count == 1, let page = pages.first else { throw FillerPageError(description: "the browser has \(pages.count) pages, not one") }
        let target = try await session.attach(to: page.id)
        let hold = DevToolsFormHold(session, target: target)
        try await session.send("Page.enable", session: target)
        try await session.send("Runtime.enable", session: target)
        hold.script = try await session.send("Page.addScriptToEvaluateOnNewDocument", ["source": .string(FormHoldScript.install), "worldName": .string(FormHoldScript.world)], session: target)["identifier"]?.string
        try await hold.ready()
        return hold
    }

    public func ready() async throws {
        // A page of its own that a link opened has no hold on it, and nobody attached to it.
        let pages = try await session.targets().count { $0.type == "page" }
        guard pages == 1 else { throw FillerPageError(description: "the browser has \(pages) pages, not one") }
        guard try await evaluate(FormHoldScript.install + "; !!globalThis.hold", within: .seconds(3)).bool == true else { throw FillerPageError(description: "the page doesn't hold its forms") }
    }

    public func held(within patience: Duration) async throws -> HeldForm? {
        let until = ContinuousClock.now + patience
        while true {
            do {
                if let form = try await again() { return form }
            } catch DevToolsError.protocolError {
                // The page is on its way to another, which holds its own.
            }
            guard .now < until else { return nil }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    public func again() async throws -> HeldForm? {
        let read = try await evaluate("globalThis.hold?.read() ?? null")
        return read == .null ? nil : try FormHoldScript.form(read)
    }

    public func enter(_ value: BoxValue, in box: HeldBox) async throws -> Bool { try await evaluate(try FormHoldScript.enter(value, in: box)).bool ?? false }

    public func takeOut(_ box: HeldBox, for answer: Int?) async throws -> Bool { try await evaluate("hold.takeOut(\(box.place), \(answer.map(String.init) ?? "null"))").bool ?? false }

    public func putBack(_ box: HeldBox) async throws { _ = try await evaluate("hold.putBack(\(box.place)); true") }

    public func letGo() async throws -> Bool {
        let gone = try await evaluate("hold.letGo()")
        if gone["browser"]?.bool == true { letThrough += 1 }
        return gone["went"]?.bool ?? false
    }

    public func holdPresses() async throws -> any PressHold {
        try await DevToolsPressHold.open(session, target: target) { [weak self] call in try await self?.evaluate(call, within: .seconds(1)) ?? .null }
    }

    public func tabStays(back: Bool) async throws -> Bool { try await evaluate("globalThis.hold?.tabStays(\(back)) ?? false", within: .seconds(1)).bool ?? false }

    public func asksSomething() async throws -> Bool { try await evaluate("globalThis.hold?.asks() ?? false", within: .seconds(1)).bool ?? false }

    public func now() async throws -> PageNow? {
        let read = try await evaluate("globalThis.hold?.now() ?? null", within: .seconds(1))
        return read["state"]?.string.map { PageNow(state: Data($0.utf8).sha256, holds: read["holds"]?.string) }
    }

    public func stop() async throws {
        // First no later page gets it, then the page in front lets go, which closing the pipe alone doesn't make it do.
        if let script { try await session.send("Page.removeScriptToEvaluateOnNewDocument", ["identifier": .string(script)], session: target) }
        script = nil
        guard try await evaluate("globalThis.hold?.stop() ?? true", within: .seconds(3)).bool == true else { throw FillerPageError(description: "the page still holds its forms") }
    }

    /// Closes the pipe: before the handoff attaches its own, as the room's relay serves one.
    public func close() {
        listener?.cancel()
        session.close()
    }

    /// An expression's value in the hold's own world of the main frame as it is now. While the page goes to another there's
    /// no world to ask, so a question that changes nothing is asked again for at most `patience`.
    private func evaluate(_ expression: String, within patience: Duration = .zero) async throws -> JSONValue {
        let until = ContinuousClock.now + patience
        while true {
            do { return try await evaluateNow(expression) } catch DevToolsError.protocolError where ContinuousClock.now < until { try await Task.sleep(for: .milliseconds(100)) }
        }
    }

    private func evaluateNow(_ expression: String) async throws -> JSONValue {
        let tree = try await session.send("Page.getFrameTree", session: target)
        guard let frame = tree["frameTree"]?["frame"]?["id"]?.string else { throw FillerPageError(description: "the page has no main frame") }
        let world = try await session.send("Page.createIsolatedWorld", ["frameId": .string(frame), "worldName": .string(FormHoldScript.world)], session: target)
        guard let context = world["executionContextId"]?.int else { throw FillerPageError(description: "the hold has no world in the page") }
        let result = try await session.send("Runtime.evaluate", ["expression": .string(expression), "contextId": .int(context), "returnByValue": true, "userGesture": true], session: target)
        // Only the exception's kind is kept: its message could quote a value.
        if let exception = result["exceptionDetails"] {
            throw FillerPageError(description: "the hold's script threw \(exception["exception"]?["className"]?.string ?? "an exception")")
        }
        return result["result"]?["value"] ?? .null
    }
}
