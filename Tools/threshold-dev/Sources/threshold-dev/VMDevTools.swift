import ArgumentParser
import CleanRoom
import Envelope
import Foundation
import Orchestrator

// MARK: - vm devtools

extension VM {
    struct DevToolsCheck: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "devtools",
            abstract: "Check the DevTools route in one room: only the host reaches it, through the helper, and only once the lockdown is lifted.",
            discussion: """
                Serves a test page on the Mac's loopback as devtools.threshold.test. Over the helper's relay (vsock \
                port 6001) it checks a round trip, that the lockdown refuses an attach, one host connection at a time, \
                the lift and how long it takes to apply, then attaching, reading the document and typing into it. It \
                checks that no route a page or the keyboard has reaches DevTools, with a positive control for each \
                check that can have one, that the relay and the door refuse each other's frames, and that a value \
                typed into the page isn't on the room's disk clone. Writes numbered screenshots and report.txt to \
                --out, and exits non-zero if any check fails.
                """
        )
        @OptionGroup var room: RoomOptions
        @Option(help: "Folder for the screenshots and report.txt.") var out: String
        @Option(help: "Loopback port the test page is served on.") var pagePort: UInt16 = 8643

        func run() async throws {
            let options = self
            try await Interrupt.cancelling(tag: "devtools") { try await vmDevTools(options) }
        }
    }
}

@MainActor
private func vmDevTools(_ options: VM.DevToolsCheck) async throws {
    let page = try await GatewayPage.start(host: "127.0.0.1", port: options.pagePort, body: DevToolsPage.html)
    defer { page.stop() }
    let manager = options.room.manager(egress: EgressPolicy(demoEndpoints: [DevToolsPage.host: options.pagePort]))
    try await RoomCheck.run("devtools", out: URL(filePath: options.out), host: DevToolsPage.host, manager: manager) { run, room in
        try await DevToolsRun(run: run, page: page, room: room).walk()
    }
}

@MainActor
private final class DevToolsRun {
    let run: RoomCheck
    let page: GatewayPage
    let room: Room
    var cdp: DevToolsSession?
    /// What's typed into the page through DevTools, then looked for on the disk clone.
    let canary = "ThresholdDevToolsCanary" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12)
    var typedAt: ContinuousClock.Instant?

    init(run: RoomCheck, page: GatewayPage, room: Room) {
        self.run = run
        self.page = page
        self.room = room
    }

    var url: String { "http://\(DevToolsPage.host)" }

    func walk() async throws {
        defer { cdp?.close() }
        let pageID = try await underTheLockdown()
        try await pageRoutes()
        try await keyboardUnderTheLockdown()
        let session = try await lift(pageID)
        try await readAndType(session)
        try await keyboardAfterTheLift()
        try await navigationRoutes()
        try await relayProtocol(pageID)
        try await diskClone()
        run.checkEgress(room)
    }

    // MARK: Steps

    /// A round trip, the attach refused, and one host connection at a time.
    private func underTheLockdown() async throws -> String {
        run.note("")
        run.note("A. The relay, under the lockdown from boot")
        let cdp = try await room.openDevTools()
        self.cdp = cdp
        var trips: [Duration] = []
        var version: JSONValue = [:]
        for _ in 0..<10 {
            let started = ContinuousClock.now
            version = try await cdp.send("Browser.getVersion")
            trips.append(started.duration(to: .now))
        }
        let product = version["product"]?.string ?? "?"
        run.check(product.hasPrefix("Chrome/") && version["protocolVersion"]?.string != nil,
                  "Browser.getVersion over vsock 6001: \(product), protocol \(version["protocolVersion"]?.string ?? "?"); 10 round trips, \(trips.spread)")

        try await navigate(url + "/", waitFor: "loaded")
        let target = try await pageTarget()
        run.note("     the page's target: \(target.type) \(target.url) \"\(target.title)\"")
        do {
            _ = try await cdp.attach(to: target.id, timeout: .seconds(10))
            run.fail("under the lockdown, the pipe attached to the page")
        } catch DevToolsError.protocolError(_, _, let message) {
            run.check(message == "Not allowed", "under the lockdown, Target.attachToTarget is refused: \"\(message)\"")
        }

        // The relay refuses at once, before anything is sent, so wait for its error rather
        // than race a command against it.
        let second = try await room.openDevTools()
        defer { second.close() }
        let deadline = ContinuousClock.now + .seconds(5)
        while second.closedReason == nil, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(50)) }
        let refusal = second.closedReason.map { "\($0)" } ?? "still open after 5 s"
        run.check(refusal.contains("another host connection is open"), "a second host connection is refused while the first is open: \(refusal)")
        let still = try await cdp.send("Browser.getVersion")
        run.check(still["product"]?.string == product, "the first connection still answers after the second is refused")
        return target.id
    }

    /// Every route the page itself has to DevTools.
    private func pageRoutes() async throws {
        run.note("")
        run.note("B. A page in the room, reaching for DevTools on the guest's loopback")
        try await navigate(url + "/routes", waitFor: "routes-done", timeout: .seconds(40))
        let routes = reports(prefix: "route-")
        for (name, result) in routes.sorted(by: { $0.key < $1.key }) { run.note("     \(name): \(result)") }
        run.check(routes["route-fetch-nocors-self"]?.hasPrefix("resolved") == true,
                  "control: the page's no-cors fetch to its own host resolves (\(routes["route-fetch-nocors-self"] ?? "no report"))")
        for name in ["fetch-cors-127", "fetch-nocors-127", "fetch-nocors-localhost"] {
            let result = routes["route-" + name] ?? "no report"
            run.check(result.hasPrefix("error"), "the page's \(name) to port 9222 fails: \(result)")
        }
        let socket = routes["route-websocket-127"] ?? "no report"
        run.check(socket == "error event", "the page's WebSocket to 127.0.0.1:9222 fails: \(socket)")
        _ = try await run.shoot(room, "page-routes")
    }

    /// F12, ctrl+shift+i, chrome://inspect and a typed javascript: URL, under the lockdown.
    private func keyboardUnderTheLockdown() async throws {
        run.note("")
        run.note("C. The model at the keyboard, under the lockdown")
        for combination in ["F12", "ctrl+shift+i"] {
            let before = page.log.count
            try await room.act(.key(combination: combination))
            try await Task.sleep(for: .seconds(2))
            let devtools = try await devtoolsTargets()
            run.check(devtools.isEmpty && newReports(since: before, key: "resize").isEmpty,
                      "under the lockdown, \(combination) opens no DevTools (no devtools:// target, no resize)" + (devtools.isEmpty ? "" : ": \(devtools)"))
            _ = try await run.shoot(room, "lockdown-\(combination)")
            if !devtools.isEmpty { try await room.act(.key(combination: combination)) }
        }
        try await chromeInspectBlocked(label: "under the lockdown")
        try await javascriptURLBlocked(label: "under the lockdown")
    }

    /// The lift, and how long Chromium takes to allow the attach.
    private func lift(_ pageID: String) async throws -> String {
        run.note("")
        run.note("D. The lift")
        guard let cdp else { throw ValidationError("no DevTools session") }
        let answer = try await room.liftLockdown()
        let lifted = ContinuousClock.now
        run.check(answer == "lifted", "vsock 6002 lifts the lockdown: \"\(answer)\"")
        var session: String?
        var refusals = 0
        while session == nil, lifted.duration(to: .now) < .seconds(30) {
            do {
                session = try await cdp.attach(to: pageID, timeout: .seconds(10))
            } catch DevToolsError.protocolError(_, _, "Not allowed") {
                refusals += 1
                try await Task.sleep(for: .milliseconds(250))
            }
        }
        let took = lifted.duration(to: .now)
        guard let session else {
            run.fail("the pipe still couldn't attach 30 s after the lift")
            throw ValidationError("no attach after the lift")
        }
        run.check(true, "the pipe attaches \(took.brief) after the lift (\(refusals) attempts refused before)")
        let again = try await room.liftLockdown()
        run.check(again == "already lifted", "a second lift answers \"\(again)\"")
        try await cdp.send("Page.enable", session: session)
        try await cdp.send("Runtime.enable", session: session)
        return session
    }

    /// The document, read; a field, typed into.
    private func readAndType(_ session: String) async throws {
        guard let cdp else { return }
        let document = try await cdp.send("DOM.getDocument", ["depth": 2], session: session)
        let title = try await evaluate("document.title", session)?.string
        run.check(document["root"]?["nodeName"]?.string == "#document" && title == DevToolsPage.title,
                  "DOM.getDocument reads the page's document, and Runtime.evaluate its title (\"\(title ?? "nil")\")")

        let mark = page.log.count
        let load = cdp.expect("Page.loadEventFired", session: session)
        try await cdp.send("Page.navigate", ["url": .string(url + "/?navigated")], session: session)
        _ = try await load.wait(timeout: .seconds(20))
        let loaded = try await waitForReport("loaded", after: mark, timeout: .seconds(5))
        run.check(loaded?.hasPrefix("/?navigated") == true, "Page.navigate loads the page, and its load event arrives (the page reported \"\(loaded ?? "nothing")\")")

        try await cdp.send("DOM.focus", ["objectId": .string(try await objectIDFor("#field", session))], session: session)
        try await cdp.send("Input.insertText", ["text": .string(canary)], session: session)
        typedAt = .now
        let value = try await evaluate("document.querySelector('#field').value", session)?.string
        run.check(value == canary, "DOM.focus and Input.insertText type into the page: read back \(value == canary ? "the same value" : "\"\(value ?? "nil")\"")")
        _ = try await run.shoot(room, "typed-through-devtools")
    }

    /// After the lift: the URL blocks stand, and DevTools now opens (the keyboard check's control).
    private func keyboardAfterTheLift() async throws {
        run.note("")
        run.note("E. The keyboard after the lift (nobody but the handoff is at it by then)")
        try await chromeInspectBlocked(label: "after the lift")
        try await javascriptURLBlocked(label: "after the lift")
        let mark = page.log.count
        _ = try await evaluate("fetch('/report?key=js-control&value=ran').then(() => 1)", try await currentSession())
        let ran = try await waitForReport("js-control", after: mark, timeout: .seconds(5))
        run.check(ran != nil, "control: the same fetch, run through DevTools, reaches the page's host")

        let before = page.log.count
        try await room.act(.key(combination: "F12"))
        try await Task.sleep(for: .seconds(3))
        let devtools = try await devtoolsTargets()
        run.check(!devtools.isEmpty, "control: after the lift, F12 opens DevTools, and the check sees it: \(devtools.first ?? "no devtools:// target")"
                  + (newReports(since: before, key: "resize").isEmpty ? "" : "; the page resized"))
        _ = try await run.shoot(room, "lifted-F12")
        try await room.act(.key(combination: "F12"))
        try await Task.sleep(for: .seconds(1))
    }

    /// A page navigating to the old port, and the same typed: both get an error page.
    private func navigationRoutes() async throws {
        run.note("")
        run.note("F. Navigations to the old port")
        try await addressBar("127.0.0.1:9222/json/version", settle: .seconds(3))
        var unreachable = try await unreachableURL(try await currentSession())
        run.check(unreachable?.hasPrefix("http://127.0.0.1:9222/") == true, "typing 127.0.0.1:9222/json/version gets an error page (unreachable \(unreachable ?? "nil"))")
        try await addressBar(url + "/navigate", settle: .seconds(4))
        unreachable = try await unreachableURL(try await currentSession())
        run.check(unreachable?.hasPrefix("http://127.0.0.1:9222/") == true, "the page navigating itself to 127.0.0.1:9222 gets an error page (unreachable \(unreachable ?? "nil"))")
        try await navigate(url + "/", waitFor: "loaded")
        unreachable = try await unreachableURL(try await currentSession())
        run.check(unreachable == nil, "control: the test page itself loads, with no unreachable URL")
        _ = try await run.shoot(room, "navigation-routes")
    }

    /// Each end refuses the other's frames, and the relay outlives its host connections.
    private func relayProtocol(_ pageID: String) async throws {
        run.note("")
        run.note("G. The relay's protocol")
        cdp?.close()
        cdp = nil
        let cases: [(String, Data, String)] = [
            ("a door frame", try FrameCodec.encode(Door.Screenshot()), "takes only devtools frames"),
            ("a message holding a NUL", try FrameCodec.encode(type: DevTools.FrameType.devtools, body: Data([0x7B, 0, 0x7D])), "NUL byte"),
            ("an unknown frame type", Data([0, 0, 0, 3, 99, 0x7B, 0x7D]), "frame type 99"),
        ]
        for (name, bytes, expected) in cases {
            let message = try await rawRelay(bytes)
            run.check(message.contains(expected), "the relay answers \(name) with an error and closes: \"\(message)\"")
        }
        let door = try await room.openRawDoor()
        try await door.sendRaw(DevTools.frame(Data(#"{"id":1,"method":"Browser.getVersion"}"#.utf8)))
        let answer = try await door.receive(timeout: .seconds(10))
        let doorMessage = (try? answer.decode(Door.ErrorFrame.self).message) ?? "\(answer.type)"
        run.check(answer.type == .errorFrame && doorMessage.contains("devtools"), "the door refuses a devtools frame: \"\(doorMessage)\"")
        door.close()

        let reopened = try await reopen()
        cdp = reopened
        let targets = try await reopened.targets()
        run.check(targets.contains { $0.id == pageID }, "a new host connection finds the same page target: Chromium outlived every host connection")
        let shot = try await room.screenshot()
        run.check(shot.width == 1280, "the door still answers after the relay's checks")
    }

    /// The browser's home is in memory, so a value typed into the page stays off the clone.
    private func diskClone() async throws {
        run.note("")
        run.note("H. The room's disk clone")
        if let typedAt {
            let waited = typedAt.duration(to: .now)
            if waited < .seconds(10) { try await Task.sleep(for: .seconds(10) - waited) }
        }
        let control = "UrlKeyedAnonymizedDataCollectionEnabled"
        let scan = try DiskScan.scan(room.folder.appending(path: "disk.raw"), for: [canary, control])
        run.note("     scan: \(scan.summary)")
        run.check(scan.total(of: [control]) > 0, "control: the scan finds a policy name the image holds on disk")
        run.check(scan.total(of: [canary]) == 0, "the value typed through DevTools isn't on the disk clone \(typedAt.map { $0.duration(to: .now).brief } ?? "?") later (the browser's home is a tmpfs)")
    }

    // MARK: Helpers

    private func pageTarget() async throws -> DevToolsSession.Target {
        guard let cdp else { throw ValidationError("no DevTools session") }
        let pages = try await cdp.targets().filter { $0.type == "page" && !$0.url.hasPrefix("devtools://") }
        guard pages.count == 1, let page = pages.first else { throw ValidationError("expected one page target, found \(pages)") }
        return page
    }

    private func devtoolsTargets() async throws -> [String] {
        guard let cdp else { return [] }
        return try await cdp.targets().filter { $0.url.hasPrefix("devtools://") }.map { "\($0.type) \($0.url.prefix(60))…" }
    }

    /// The flattened session for the one page, attaching again if a navigation swapped it.
    private func currentSession() async throws -> String {
        guard let cdp else { throw ValidationError("no DevTools session") }
        let page = try await pageTarget()
        let session = try await cdp.attach(to: page.id)
        try await cdp.send("Runtime.enable", session: session)
        return session
    }

    private func evaluate(_ expression: String, _ session: String) async throws -> JSONValue? {
        guard let cdp else { return nil }
        let result = try await cdp.send("Runtime.evaluate", ["expression": .string(expression), "returnByValue": true, "awaitPromise": true], session: session)
        if let exception = result["exceptionDetails"] {
            throw ValidationError("\(expression) threw: \(exception["text"]?.string ?? "?")")
        }
        return result["result"]?["value"]
    }

    private func objectIDFor(_ selector: String, _ session: String) async throws -> String {
        guard let cdp else { throw ValidationError("no DevTools session") }
        let result = try await cdp.send("Runtime.evaluate", ["expression": .string("document.querySelector('\(selector)')")], session: session)
        guard let id = result["result"]?["objectId"]?.string else { throw ValidationError("no \(selector)") }
        return id
    }

    private func unreachableURL(_ session: String) async throws -> String? {
        guard let cdp else { return nil }
        return try await cdp.send("Page.getFrameTree", session: session)["frameTree"]?["frame"]?["unreachableUrl"]?.string
    }

    private func chromeInspectBlocked(label: String) async throws {
        try await addressBar("chrome://version", settle: .seconds(3))
        let control = try await pageTarget()
        run.check(control.title == "About Version", "control (\(label)): chrome://version loads, and the check reads its title \"\(control.title)\"")
        try await addressBar("chrome://inspect", settle: .seconds(3))
        let inspect = try await pageTarget()
        run.check(!inspect.title.contains("Inspect"), "\(label), chrome://inspect is blocked: its tab's title is \"\(inspect.title)\"")
        _ = try await run.shoot(room, "\(label.replacingOccurrences(of: " ", with: "-"))-chrome-inspect")
    }

    private func javascriptURLBlocked(label: String) async throws {
        try await navigate(url + "/", waitFor: "loaded")
        let mark = page.log.count
        try await addressBar("javascript:fetch('/report?key=js&value=ran')", settle: .seconds(3))
        let ran = try await waitForReport("js", after: mark, timeout: .seconds(2))
        run.check(ran == nil, "\(label), a typed javascript: URL doesn't run (the page's host got no report)")
        try await room.act(.key(combination: "Escape"))
    }

    /// Navigates through the address bar, as a model would, and waits for the page's report.
    private func navigate(_ target: String, waitFor key: String, timeout: Duration = .seconds(20)) async throws {
        let mark = page.log.count
        try await addressBar(target, settle: .zero)
        guard try await waitForReport(key, after: mark, timeout: timeout) != nil else {
            throw ValidationError("\(target) didn't report \(key) within \(timeout)")
        }
    }

    private func addressBar(_ text: String, settle: Duration) async throws {
        try await room.act(.key(combination: "ctrl+l"))
        try await room.act(.type(text: text))
        try await room.act(.key(combination: "Delete"))
        try await room.act(.key(combination: "Return"))
        if settle > .zero { try await Task.sleep(for: settle) }
    }

    private func reports(prefix: String) -> [String: String] {
        var found: [String: String] = [:]
        for line in page.log {
            guard let fields = PageQuery.parse(line, path: "/report"), let key = fields["key"], key.hasPrefix(prefix) else { continue }
            found[key] = fields["value"] ?? ""
        }
        return found
    }

    private func newReports(since mark: Int, key: String) -> [String] {
        page.log.dropFirst(mark).compactMap { line in
            guard let fields = PageQuery.parse(line, path: "/report"), fields["key"] == key else { return nil }
            return fields["value"] ?? ""
        }
    }

    private func waitForReport(_ key: String, after mark: Int, timeout: Duration) async throws -> String? {
        let deadline = ContinuousClock.now + timeout
        while true {
            if let value = newReports(since: mark, key: key).first { return value }
            guard ContinuousClock.now < deadline else { return nil }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    /// Sends raw bytes to the relay on a connection of their own, and returns its error message.
    private func rawRelay(_ bytes: Data) async throws -> String {
        let deadline = ContinuousClock.now + .seconds(5)
        while true {
            let connection = try await room.connect(port: DevTools.port)
            let fd = connection.fileDescriptor
            let data = try await Task.detached {
                try FileDescriptorIO.write(bytes, to: fd)
                return try FileDescriptorIO.readToEnd(fd, timeout: .seconds(10))
            }.value
            connection.close()
            var reassembler = FrameReassembler<DevTools.FrameType>()
            let frames = try reassembler.feed(data)
            guard frames.count == 1, let message = try? frames[0].decode(DevTools.ErrorFrame.self).message else {
                return "\(frames.count) frames: \(frames.map(\.type))"
            }
            // The previous connection may not have been let go yet.
            if message.contains("another host connection is open"), ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(100))
                continue
            }
            return message
        }
    }

    /// Opens the relay again, waiting for the last connection to be let go.
    private func reopen() async throws -> DevToolsSession {
        let deadline = ContinuousClock.now + .seconds(5)
        while true {
            let session = try await room.openDevTools()
            do {
                try await session.send("Browser.getVersion", timeout: .seconds(10))
                return session
            } catch DevToolsError.closed where ContinuousClock.now < deadline {
                // Refused while the last connection was still being let go.
                session.close()
                try await Task.sleep(for: .milliseconds(100))
            }
        }
    }
}

// MARK: - The test page

private enum DevToolsPage {
    static let host = "devtools.threshold.test"
    static let title = "Threshold DevTools check"

    /// One page for every path. On load it reports `loaded`, and any later resize (a docked
    /// DevTools shrinks the viewport). `/routes` also tries each route a page has to the
    /// old DevTools port and reports each result. `/navigate` sends the tab to that port.
    static let html = """
        <!doctype html>
        <html><head><meta charset="utf-8"><title>\(title)</title>
        <style>body{font:24px sans-serif;margin:40px} input{font:24px sans-serif;width:760px;padding:8px} pre{font:18px monospace}</style>
        </head><body>
        <h1>THRESHOLD DEVTOOLS CHECK</h1>
        <p><input id="field" autocomplete="off" placeholder="Typed through DevTools"></p>
        <pre id="log"></pre>
        <script>
        const report = (key, value) => fetch('/report?key=' + encodeURIComponent(key) + '&value=' + encodeURIComponent(value)).catch(() => {});
        const log = (line) => { document.getElementById('log').textContent += line + '\\n'; };
        async function attempt(name, body) {
          let result;
          try {
            result = await Promise.race([body(), new Promise((_, no) => setTimeout(() => no(new Error('timed out')), 5000))]);
          } catch (e) {
            result = 'error: ' + e;
          }
          log(name + ': ' + result);
          await report('route-' + name, result);
        }
        async function routes() {
          await attempt('fetch-nocors-self', async () => { const r = await fetch('/ping', {mode: 'no-cors'}); return 'resolved, type ' + r.type; });
          await attempt('fetch-cors-127', async () => { const r = await fetch('http://127.0.0.1:9222/json/version'); return 'read ' + r.status; });
          await attempt('fetch-nocors-127', async () => { const r = await fetch('http://127.0.0.1:9222/json/version', {mode: 'no-cors'}); return 'resolved, type ' + r.type; });
          await attempt('fetch-nocors-localhost', async () => { const r = await fetch('http://localhost:9222/json/list', {mode: 'no-cors'}); return 'resolved, type ' + r.type; });
          await attempt('websocket-127', () => new Promise((done) => {
            const socket = new WebSocket('ws://127.0.0.1:9222/devtools/browser');
            socket.onopen = () => done('open');
            socket.onerror = () => done('error event');
          }));
          await report('routes-done', '1');
        }
        if (location.pathname === '/navigate') {
          location.href = 'http://127.0.0.1:9222/json/version';
        } else {
          addEventListener('resize', () => report('resize', innerWidth + 'x' + innerHeight));
          report('loaded', location.pathname + location.search + ' ' + innerWidth + 'x' + innerHeight);
          if (location.pathname === '/routes') routes();
        }
        </script>
        </body></html>
        """
}
