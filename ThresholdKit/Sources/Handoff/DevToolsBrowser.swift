import CleanRoom
import Fields
import Foundation

/// Chromium, as the filler sees it, over a DevTools session (milestone 2's probe 4):
/// - Text goes in by `DOM.focus` and `Input.insertText`, over whatever the control held
///   (selected first, so the insert replaces it). The page sees trusted `focus`,
///   `beforeinput`, `input`, `change` and `blur`.
/// - Selects, and number, month and date inputs, take the native value setter, then `input`
///   and `change`.
/// - The form is submitted by `requestSubmit()`, which runs its validation and fires its
///   submit event, and needs no place on the screen. Given the button that posts the form, it
///   sends the form as that button's press would: its `formmethod`, `formaction` and name.
@MainActor
public final class DevToolsBrowser: FillerBrowser {
    private let session: DevToolsSession
    private let rowWords: Bool

    /// `rowWords`: whether what a form has set, and what it wants agreed to, is read with the words the page has beside its box
    /// (`RowWords`). One browser reads them for the sheet and another for the form that goes: both have to say the same.
    public init(_ session: DevToolsSession, rowWords: Bool = false) {
        self.session = session
        self.rowWords = rowWords
    }

    /// Waits until Chromium allows an attach after the lockdown's lift, which takes from a
    /// few milliseconds to seconds, as Chromium reloads its policy. Tries a top-level page
    /// every 100 ms, and returns how many attempts it refused ("Not allowed").
    public static func waitUntilAllowed(_ session: DevToolsSession, timeout: Duration = .seconds(30)) async throws -> Int {
        let started = ContinuousClock.now
        guard let page = try await session.targets().first(where: { $0.type == "page" }) else {
            throw FillerPageError(description: "the browser has no page to attach to")
        }
        var refused = 0
        while true {
            do {
                let target = try await session.attach(to: page.id, timeout: .seconds(10))
                try await session.send("Target.detachFromTarget", ["sessionId": .string(target)])
                return refused
            } catch DevToolsError.protocolError(_, _, "Not allowed") where started.duration(to: .now) < timeout {
                refused += 1
                try await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    public func pages() async throws -> [BrowserPage] {
        try await session.targets().filter { $0.type == "page" }.map { BrowserPage(id: $0.id, url: $0.url) }
    }

    public func open(_ page: BrowserPage) async throws -> any FillerPage {
        let target = try await session.attach(to: page.id)
        try await session.send("Page.enable", session: target)
        try await session.send("Page.bringToFront", session: target)
        return DevToolsFormPage(session, target: target, rowWords: rowWords)
    }
}

struct FillerPageError: Error, CustomStringConvertible {
    let description: String
}

@MainActor
final class DevToolsFormPage: FillerPage {
    /// Every remote object the filler holds is in this group, released when it lets go.
    static let group = "threshold-filler"

    private let session: DevToolsSession
    private let target: String
    private let rowWords: Bool

    init(_ session: DevToolsSession, target: String, rowWords: Bool = false) {
        self.session = session
        self.target = target
        self.rowWords = rowWords
    }

    func origin() async throws -> String {
        guard let origin = try await evaluate("location.origin").string else {
            throw FillerPageError(description: "the page reported no origin")
        }
        return origin
    }

    func forms() async throws -> [PageForm] {
        // The main frame's document only: `document.forms` never holds a frame's forms.
        let forms = try await evaluateReference("[...document.forms]")
        var result: [PageForm] = []
        for form in try await items(of: forms) {
            let controls = try await call(form, Self.controlsOfForm, byValue: false)
            guard let list = controls["objectId"]?.string else { throw FillerPageError(description: "a form's controls came back without a handle") }
            let handles = try await items(of: list)
            let described = try await call(list, Self.describeControls(rowWords: rowWords))["value"]?.array ?? []
            guard described.count == handles.count else {
                throw FillerPageError(description: "a form's controls changed while they were read")
            }
            result.append(try await reading(form, controls: zip(handles, described).map(Self.control)))
        }
        return result
    }

    func again(_ form: PageForm) async throws -> PageForm { try await reading(form.handle, controls: form.controls) }

    /// A form as the page has it now: how it's sent, and what it has set.
    private func reading(_ form: String, controls: [FormControl]) async throws -> PageForm {
        var read = try await sending(form, controls: controls)
        guard let set = try await call(form, SetControls.ofForm(rowWords: rowWords))["value"]?.array else { throw FillerPageError(description: "what a form has set couldn't be read") }
        read.set = try set.map { try SetControls.read($0, controls: controls) }
        return read
    }

    /// A form with how it's sent: its own method and address, and what each submit button sends.
    private func sending(_ form: String, controls: [FormControl]) async throws -> PageForm {
        let buttons = try await call(form, FormMethod.buttonsOfForm, byValue: false)
        guard let list = buttons["objectId"]?.string else { throw FillerPageError(description: "a form's buttons came back without a handle") }
        let handles = try await items(of: list)
        let method = try await call(form, FormMethod.ofForm)["value"]?.string
        let address = try await call(form, Self.addressOfForm)["value"]?.string ?? ""
        let described = try await call(list, Self.describeButtons)["value"]?.array ?? []
        guard described.count == handles.count else { throw FillerPageError(description: "a form's buttons changed while they were read") }
        return PageForm(handle: form, method: FormMethod(stated: method), address: address, buttons: zip(handles, described).map { handle, button in
            // A button with no `formmethod` sends the form by the form's own method.
            SubmitButton(handle: handle, method: FormMethod(stated: button["method"]?.string ?? method), name: button["name"]?.string ?? "",
                         value: button["value"]?.string ?? "", address: button["address"]?.string ?? "")
        }, controls: controls)
    }

    func fill(_ fill: Fill) async throws {
        switch fill.action {
        case .type(let text) where Shaper.textTypes.contains(fill.control.type):
            try await session.send("DOM.focus", ["objectId": .string(fill.control.id)], session: target)
            try await call(fill.control.id, "function() { this.select(); }")
            try await session.send("Input.insertText", ["text": .string(text.revealed)], session: target)
        case .type(let value), .select(optionValue: let value):
            try await call(fill.control.id, Self.setValue, [.string(value.revealed)])
        }
    }

    func put(_ content: ReleasedContent, into control: FormControl) async throws {
        switch control.type {
        case "textarea":
            try await session.send("DOM.focus", ["objectId": .string(control.id)], session: target)
            try await call(control.id, "function() { this.select(); }")
            try await session.send("Input.insertText", ["text": .string(content.text)], session: target)
            let back = try await readBack(control)
            guard back.value.revealed == content.text else { throw FillerPageError(description: "the note box didn't hold the released note") }
        case "file":
            // A file made in the page from the released words, as a person's chosen file is set.
            let held = try await call(control.id, Self.attachFile, [.string(content.fileName ?? "summary.txt"), .string(content.fileType ?? "text/plain"),
                                                                     .string(content.text)])["value"]?.bool
            guard held == true else { throw FillerPageError(description: "the file control didn't hold the released file") }
        default:
            throw FillerPageError(description: "a \(control.type) takes no content of the person's own")
        }
    }

    func agree(to control: FormControl) async throws -> Bool {
        guard let sentence = control.agreement else { return false }
        return try await call(control.id, Self.tick(rowWords: rowWords), [.string(sentence)])["value"]?.bool ?? false
    }

    func asHeld(_ form: PageForm) async throws -> HeldForm? {
        guard let read = try await call(form.handle, FormHoldScript.ofForm)["value"] else { return nil }
        return try FormHoldScript.form(read)
    }

    func takeOut(_ box: HeldBox, for answer: Int?, of form: PageForm) async throws -> Bool {
        try await call(form.handle, FormHoldScript.takeOut, [.int(box.place), answer.map(JSONValue.int) ?? .null])["value"]?.bool ?? false
    }

    static func tick(rowWords: Bool) -> String { """
        function(sentence) {
          \(SetControls.wording)
          \(RowWords.script(rowWords))
          if (rowsOf(this.form)(this, label(this)) !== sentence) return false;
          if (!this.checked) this.click();
          return this.checked;
        }
        """ }

    private static let attachFile = """
        function(name, type, text) {
          const transfer = new DataTransfer();
          transfer.items.add(new File([text], name, {type}));
          this.files = transfer.files;
          this.dispatchEvent(new Event('input', {bubbles: true}));
          this.dispatchEvent(new Event('change', {bubbles: true}));
          return this.files.length === 1 && this.files[0].name === name && this.files[0].size === new Blob([text]).size;
        }
        """

    func readBack(_ control: FormControl) async throws -> ReadBack {
        let result = try await call(control.id, "function() { return {value: this.value, valid: this.validity.valid}; }")["value"]
        guard let value = result?["value"]?.string, let valid = result?["valid"]?.bool else {
            throw FillerPageError(description: "a control's value couldn't be read back")
        }
        return ReadBack(value: Sensitive(value), valid: valid)
    }

    func isValid(_ form: PageForm) async throws -> Bool {
        // `validity` rather than `checkValidity()`, which would fire `invalid` events.
        let result = try await call(form.handle, "function() { return [...this.elements].every(e => !e.willValidate || e.validity.valid); }")
        return result["value"]?.bool ?? false
    }

    func submit(_ form: PageForm, timeout: Duration) async throws -> EndpointAnswer {
        let load = session.expect("Page.loadEventFired", session: target)
        if let button = form.pressed {
            try await call(button.handle, "function() { this.form.requestSubmit(this); }")
        } else {
            try await call(form.handle, "function() { this.requestSubmit(); }")
        }
        _ = try await load.wait(timeout: timeout)
        let answer = try await evaluate("({url: location.origin + location.pathname, status: performance.getEntriesByType('navigation')[0]?.responseStatus ?? 0})")
        return EndpointAnswer(status: answer["status"]?.int ?? 0, url: answer["url"]?.string ?? "")
    }

    func words() async throws -> [String]? { try await evaluate(FormHoldScript.words).array?.compactMap(\.string) }

    private var waiting: Set<String> = []
    private var listening: Task<Void, Never>?
    var isWaiting: Bool { !waiting.isEmpty }

    func listens() async throws {
        guard listening == nil else { return }
        let events = session.events(), target = target
        listening = Task { @MainActor [weak self] in
            for await event in events where event.session == target {
                guard let self, let id = event.params["requestId"]?.string else { continue }
                switch event.method {
                case "Network.requestWillBeSent": waiting.insert(id)
                case "Network.loadingFinished", "Network.loadingFailed": waiting.remove(id)
                default: break
                }
            }
        }
        try await session.send("Network.enable", ["maxTotalBufferSize": 0, "maxResourceBufferSize": 0], session: target)
    }

    func close() async {
        listening?.cancel()
        _ = try? await session.send("Runtime.releaseObjectGroup", ["objectGroup": .string(Self.group)], session: target, timeout: .seconds(5))
        _ = try? await session.send("Target.detachFromTarget", ["sessionId": .string(target)], timeout: .seconds(5))
    }

    // MARK: - Remote calls

    nonisolated static let controlsOfForm = """
        function() {
          return [...this.elements].filter(e => e instanceof HTMLInputElement || e instanceof HTMLSelectElement || e instanceof HTMLTextAreaElement);
        }
        """

    /// Where a form is sent, whole. Read by the prototype's getter, since a control named "action"
    /// hides the form's own.
    static let addressOfForm = "function() { return Object.getOwnPropertyDescriptor(HTMLFormElement.prototype, 'action').get.call(this); }"

    /// What each of a form's buttons sends. An image sends the place it's pressed at, under names of
    /// its own, and never its value.
    static let describeButtons = """
        function() {
          const methods = (\(FormMethod.ofButtons)).call(this);
          const address = \(addressOfForm);
          return this.map((e, i) => {
            const isImage = e.type === 'image', name = isImage ? (e.name ? e.name + '.x' : 'x') : e.name;
            return {method: methods[i], name, value: name && !isImage ? e.value : '', address: e.hasAttribute('formaction') ? e.formAction : address.call(e.form)};
          });
        }
        """

    /// Each control, with where the page shows it (the field check's rule A, probe 5): one
    /// call for the form, so the read adds no round trip.
    static func describeControls(rowWords: Bool) -> String { """
        function() {
          \(SetControls.wording)
          \(RowWords.script(rowWords))
          const d = document.documentElement, isSeen = e => e.checkVisibility({opacityProperty: true, visibilityProperty: true});
          const asks = e => e.type === 'checkbox' && e.required && !e.checked && !e.matches(':disabled') && [e, ...(e.labels ?? [])].some(isSeen);
          return this.map(e => {
            const r = e.getBoundingClientRect();
            return {
              type: e.type,
              autocomplete: e.getAttribute('autocomplete'),
              required: e.required,
              placeholder: e.placeholder ?? '',
              maxLength: typeof e.maxLength === 'number' && e.maxLength >= 0 ? e.maxLength : null,
              options: e instanceof HTMLSelectElement ? [...e.options].map(o => ({value: o.value, text: o.text})) : [],
              shown: typeof e.checkVisibility === 'function' ? e.checkVisibility({opacityProperty: true, visibilityProperty: true}) : false,
              width: r.width,
              height: r.height,
              inPage: r.right + window.scrollX > 0 && r.bottom + window.scrollY > 0 && r.left + window.scrollX < d.scrollWidth && r.top + window.scrollY < d.scrollHeight,
              agreement: asks(e) ? rowsOf(e.form)(e, label(e)) || null : null
            };
          });
        }
        """ }

    private static let setValue = """
        function(value) {
          const proto = this instanceof HTMLSelectElement ? HTMLSelectElement.prototype
            : this instanceof HTMLTextAreaElement ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
          Object.getOwnPropertyDescriptor(proto, 'value').set.call(this, value);
          this.dispatchEvent(new Event('input', {bubbles: true}));
          this.dispatchEvent(new Event('change', {bubbles: true}));
        }
        """

    private static func control(_ handle: String, _ described: JSONValue) -> FormControl {
        FormControl(
            id: handle,
            type: described["type"]?.string ?? "",
            autocomplete: described["autocomplete"]?.string,
            required: described["required"]?.bool ?? false,
            placeholder: described["placeholder"]?.string ?? "",
            maxLength: described["maxLength"]?.int,
            options: (described["options"]?.array ?? []).map {
                FormControl.Option(value: $0["value"]?.string ?? "", text: $0["text"]?.string ?? "")
            },
            // What the read didn't give counts as not shown.
            shown: described["shown"]?.bool ?? false,
            width: number(described["width"]) ?? 0,
            height: number(described["height"]) ?? 0,
            inPage: described["inPage"]?.bool ?? false,
            agreement: described["agreement"]?.string
        )
    }

    private static func number(_ value: JSONValue?) -> Double? {
        switch value {
        case .int(let number)?: Double(number)
        case .double(let number)?: number
        default: nil
        }
    }

    /// An expression's value.
    private func evaluate(_ expression: String) async throws -> JSONValue {
        let result = try await session.send("Runtime.evaluate", ["expression": .string(expression), "returnByValue": true], session: target)
        try Self.check(result)
        return result["result"]?["value"] ?? nil
    }

    /// A handle for an expression's object.
    private func evaluateReference(_ expression: String) async throws -> String {
        let result = try await session.send("Runtime.evaluate", ["expression": .string(expression), "objectGroup": .string(Self.group)], session: target)
        try Self.check(result)
        guard let handle = result["result"]?["objectId"]?.string else { throw FillerPageError(description: "\(expression) gave no object") }
        return handle
    }

    /// Calls `function` on an object: its result's value, or (by reference) a handle for it.
    @discardableResult
    private func call(_ handle: String, _ function: String, _ arguments: [JSONValue] = [], byValue: Bool = true) async throws -> JSONValue {
        let result = try await session.send("Runtime.callFunctionOn", [
            "objectId": .string(handle),
            "functionDeclaration": .string(function),
            "arguments": .array(arguments.map { ["value": $0] }),
            "returnByValue": .bool(byValue),
            "objectGroup": .string(Self.group),
        ], session: target)
        try Self.check(result)
        return result["result"] ?? nil
    }

    /// Handles for an array's items, in order.
    private func items(of array: String) async throws -> [String] {
        let properties = try await session.send("Runtime.getProperties", ["objectId": .string(array), "ownProperties": true], session: target)
        let indexed = (properties["result"]?.array ?? []).compactMap { property -> (Int, String)? in
            guard let index = property["name"]?.string.flatMap({ Int($0) }), let handle = property["value"]?["objectId"]?.string else { return nil }
            return (index, handle)
        }
        return indexed.sorted { $0.0 < $1.0 }.map(\.1)
    }

    /// A script that threw. Only the exception's kind is kept: its message could quote a value.
    private static func check(_ result: JSONValue) throws {
        guard let exception = result["exceptionDetails"] else { return }
        let kind = exception["exception"]?["className"]?.string ?? exception["text"]?.string ?? "an exception"
        throw FillerPageError(description: "a script in the page threw \(kind)")
    }
}
