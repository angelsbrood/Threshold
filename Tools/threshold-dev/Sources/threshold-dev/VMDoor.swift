import ArgumentParser
import CleanRoom
import CoreGraphics
import Envelope
import Foundation
import ImageIO

// MARK: - vm door

extension VM {
    struct DoorCheck: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "door",
            abstract: "Check the narrow door end to end in one room: screenshots, every action, and the helper's protocol errors.",
            discussion: """
                Serves a test page on the Mac's loopback as shop.threshold.test and opens it through the address bar. \
                Each action passes when the page reports the matching event at the action's coordinates and the screen \
                changed where the page said it would. Writes numbered screenshots and report.txt to --out, and exits \
                non-zero if any check fails.
                """
        )
        @OptionGroup var room: RoomOptions
        @Option(help: "Folder for the screenshots and report.txt.") var out: String
        @Option(help: "Loopback port the test page is served on.") var pagePort: UInt16 = 8642
        @Option(help: "What the type step types into the page's text field.") var text: String = "blue socks café 東京"

        func run() async throws {
            let options = self
            try await Interrupt.cancelling { try await vmDoor(options) }
        }
    }
}

@MainActor
private func vmDoor(_ options: VM.DoorCheck) async throws {
    let out = URL(filePath: options.out)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let page = try await GatewayPage.start(host: "127.0.0.1", port: options.pagePort, body: DoorPage.html)
    defer { page.stop() }
    let manager = options.room.manager(egress: EgressPolicy(demoEndpoints: [DoorPage.host: options.pagePort]))
    let run = DoorRun(out: out, page: page, text: options.text)
    do {
        try await manager.withRoom { room in try await run.run(room) }
    } catch {
        run.fail("stopped early: \(error)")
    }
    run.summarize()
    try run.report.joined(separator: "\n").appending("\n").write(to: out.appending(path: "report.txt"), atomically: true, encoding: .utf8)
    print("[door] \(run.failures == 0 ? "all checks passed" : "\(run.failures) checks failed"); screenshots and report.txt in \(out.path)")
    if run.failures > 0 { throw ExitCode.failure }
}

/// One pass over the door: each step acts, waits for the page's event, and compares screenshots.
@MainActor
private final class DoorRun {
    let out: URL
    let page: GatewayPage
    let text: String
    private(set) var report: [String] = []
    private(set) var failures = 0
    private var shots = 0
    private var previous: Bitmap?
    private var screenshotTimes: [Duration] = []
    private var pngBytes: [Int] = []
    private var actTimes: [(name: String, roundTrip: Duration, guest: Int)] = []
    private var egressSeen = 0
    private let started = ContinuousClock.now

    init(out: URL, page: GatewayPage, text: String) {
        self.out = out
        self.page = page
        self.text = text
    }

    func note(_ line: String) {
        print("[door] \(line)")
        report.append(line)
    }

    func check(_ ok: Bool, _ what: String) {
        note((ok ? "PASS " : "FAIL ") + what)
        if !ok { failures += 1 }
    }

    func fail(_ what: String) { check(false, what) }

    func run(_ room: Room) async throws {
        note("room \(room.id) ready in \(ms(room.timings.ready)): Chromium window \(room.ready.window), screen \(room.ready.width)×\(room.ready.height)")
        check(room.ready.width == 1280 && room.ready.height == 800, "Ready reports the Xvfb screen as 1280×800")

        // 1. The screen.
        let first = try await shoot(room, "start")
        previous = first
        check(first.width == 1280 && first.height == 800, "the first screenshot is a PNG that ImageIO decodes at \(first.width)×\(first.height)")

        // 2. The address bar on its own sends nothing (item 2's silence, on the golden image).
        let egressBefore = room.egressLog.count
        try await chromeStep(room, "address-bar-focus", .key(combination: "ctrl+l"))
        try await chromeStep(room, "address-bar-type", .type(text: "example"))
        let waited = try await act(room, "address-bar-wait", .wait(milliseconds: 3000))
        check(waited.milliseconds >= 3000, "wait 3000: the helper waited \(waited.milliseconds) ms")
        _ = try await screenChange(room, "address-bar-after-wait", region: nil)
        let typed = Array(room.egressLog.dropFirst(egressBefore))
        check(typed.isEmpty, "typing \"example\" in the address bar, then 3 s of suggestions, sent no egress" + (typed.isEmpty ? "" : ": \(typed)"))
        try await chromeStep(room, "address-bar-escape", .key(combination: "Escape"))

        // 3. The test page, through the address bar.
        try await chromeStep(room, "navigate-focus", .key(combination: "ctrl+l"))
        try await chromeStep(room, "navigate-type", .type(text: "http://\(DoorPage.host)/"))
        let returned = ContinuousClock.now
        _ = try await act(room, "navigate-return", .key(combination: "Return"))
        guard let layout = await waitForLayout(timeout: .seconds(20)) else {
            fail("the test page didn't report its layout within 20 s of Return; page log: \(page.log)")
            return
        }
        note("     the page loaded and reported its layout \(ms(returned.duration(to: .now))) after Return; viewport origin (\(layout.originX), \(layout.originY)), \(layout.viewport)")
        let loaded = try await screenChange(room, "page-loaded", region: nil)
        check(loaded.pixels > 0, "Return loaded the page: \(loaded.summary)")

        // 4. Every action on the page.
        try await pageActions(room, layout)

        // 5. How the helper treats a peer that breaks the protocol.
        try await protocolErrors(room)

        // 6. Egress: the test page and nothing else.
        let egress = room.egressLog
        let elsewhere = egress.filter { !$0.contains(DoorPage.host) }
        check(elsewhere.isEmpty, "the room's egress was \(egress.count) connections, all to \(DoorPage.host)" + (elsewhere.isEmpty ? "" : "; elsewhere: \(elsewhere)"))
        let notConnected = egress.filter { !$0.hasPrefix("connected") }
        if !notConnected.isEmpty { note("     refused or unreachable: \(notConnected)") }
    }

    private func pageActions(_ room: Room, _ layout: PageLayout) async throws {
        func target(_ id: String) throws -> Rect {
            guard let rect = layout.targets[id] else { throw ValidationError("the page's layout has no \(id)") }
            return rect
        }

        let hover = try target("hover")
        try await pageStep(room, "move", .move(x: hover.midX, y: hover.midY), region: hover,
                           expect: "mouseover on the hover box at (\(hover.midX), \(hover.midY))") {
            $0.matches("mouseover", on: "hover") && $0.at(hover.midX, hover.midY)
        }

        let words = try target("words")
        try await pageStep(room, "double-click", .click(x: words.midX, y: words.midY, button: .left, count: 2), region: words,
                           expect: "dblclick, left button, detail 2") {
            $0.matches("dblclick", on: "words") && $0.int("button") == 0 && $0.int("detail") == 2 && $0.at(words.midX, words.midY)
        }

        let line = try target("line")
        try await pageStep(room, "triple-click", .click(x: line.midX, y: line.midY, button: .left, count: 3), region: line,
                           expect: "click, left button, detail 3") {
            $0.matches("click", on: "line") && $0.int("button") == 0 && $0.int("detail") == 3 && $0.at(line.midX, line.midY)
        }

        let context = try target("context")
        try await pageStep(room, "right-click", .click(x: context.midX, y: context.midY, button: .right, count: 1), region: context,
                           expect: "contextmenu, right button") {
            $0.matches("contextmenu", on: "context") && $0.int("button") == 2 && $0.at(context.midX, context.midY)
        }

        let middle = try target("middle")
        try await pageStep(room, "middle-click", .click(x: middle.midX, y: middle.midY, button: .middle, count: 1), region: middle,
                           expect: "auxclick, middle button") {
            $0.matches("auxclick", on: "middle") && $0.int("button") == 1 && $0.at(middle.midX, middle.midY)
        }

        let field = try target("field")
        try await pageStep(room, "left-click", .click(x: field.midX, y: field.midY, button: .left, count: 1), region: field,
                           expect: "click, left button, detail 1, on the text field") {
            $0.matches("click", on: "field") && $0.int("button") == 0 && $0.int("detail") == 1 && $0.at(field.midX, field.midY)
        }

        try await pageStep(room, "type", .type(text: text), region: field, expect: "the field's value become \"\(text)\"") {
            $0.matches("input", on: "field") && $0.fields["value"] == text
        }

        try await pageStep(room, "key-ctrl-a", .key(combination: "ctrl+a"), region: field, expect: "keydown a with ctrl held") {
            $0.matches("keydown", on: "field") && $0.fields["key"] == "a" && $0.int("ctrl") == 1
        }

        let status = try target("status")
        try await pageStep(room, "key-return", .key(combination: "Return"), region: status, expect: "the form submitted with \"\(text)\"") {
            $0.matches("submit", on: "form") && $0.fields["value"] == text
        }

        let canvas = try target("canvas")
        let from = (x: canvas.minX + 60, y: canvas.midY - 40)
        let to = (x: canvas.maxX - 60, y: canvas.midY + 40)
        try await pageStep(room, "drag", .drag(fromX: from.x, fromY: from.y, toX: to.x, toY: to.y), region: canvas,
                           expect: "a drag from (\(from.x), \(from.y)) to (\(to.x), \(to.y)) with moves between") {
            $0.matches("drag", on: "canvas") && $0.near("fromX", "fromY", from.x, from.y) && $0.at(to.x, to.y) && ($0.int("moves") ?? 0) >= 2
        }

        let scroller = try target("scroller")
        let scrolled = try await pageStep(room, "scroll", .scroll(x: scroller.midX, y: scroller.midY, direction: .down, amount: 5), region: scroller,
                                          expect: "wheel events downward at (\(scroller.midX), \(scroller.midY))") {
            $0.matches("wheel", on: "scroller") && $0.int("dy") == 1 && $0.at(scroller.midX, scroller.midY)
        }
        let wheels = PageEvent.all(in: page.log).filter { $0.seq > scrolled && $0.matches("wheel", on: "scroller") }.count
        let settled = await waitForEvent(after: scrolled) { $0.matches("scrolled", on: "scroller") && ($0.int("top") ?? 0) > 0 }
        check(settled != nil, "scroll: \(wheels) wheel events for 5 steps, and the area scrolled to \(settled?.fields["top"] ?? "nowhere") px")

        // The timer button changes 1.5 s after a click, so the wait is seen to pass.
        let timer = try target("timer")
        try await pageStep(room, "timer-click", .click(x: timer.midX, y: timer.midY, button: .left, count: 1), region: timer,
                           expect: "click on the timer button") {
            $0.matches("click", on: "timer") && $0.at(timer.midX, timer.midY)
        }
        let early = PageEvent.all(in: page.log).contains { $0.matches("timer", on: "timer") }
        let beforeWait = PageEvent.all(in: page.log).map(\.seq).max() ?? 0
        let result = try await act(room, "wait", .wait(milliseconds: 2000))
        let fired = await waitForEvent(after: beforeWait, timeout: .milliseconds(200)) { $0.matches("timer", on: "timer") }
        let change = try await screenChange(room, "wait", region: timer)
        check(!early && fired != nil && result.milliseconds >= 2000,
              "wait 2000: the helper waited \(result.milliseconds) ms, and the timer, not yet fired when the wait began (\(!early)), fired during it (\(fired != nil))")
        check(change.inRegion > 0, "wait: the timer button changed during the wait: \(change.summary)")
    }

    private func protocolErrors(_ room: Room) async throws {
        // An action the helper must refuse itself: sent as a frame, past the host's own check.
        let raw = try await room.openRawDoor()
        let refused = try await raw.exchange(Door.Act(.click(x: 5000, y: 5000, button: .left, count: 1)), timeout: .seconds(10))
        check(refused.type == .errorFrame, "an off-screen click sent past the host's check gets ErrorFrame: \(message(refused))")
        let next = try await raw.exchange(Door.Screenshot(), timeout: .seconds(15))
        check(next.type == .image, "the connection stays open after a refused action: the next request got \(next.type)")

        // A frame type outside the vocabulary.
        try await raw.sendRaw(Data([0, 0, 0, 3, 99, 0x7B, 0x7D]))
        let unknown = try await raw.receive(timeout: .seconds(10))
        check(unknown.type == .errorFrame, "an unknown frame type (99) gets ErrorFrame: \(message(unknown))")
        try await expectClosed(raw, "after the unknown frame type")

        // A frame only the helper sends.
        let rude = try await room.openRawDoor()
        let answer = try await rude.exchange(Door.Ready(window: "0", width: 1, height: 1), timeout: .seconds(10))
        check(answer.type == .errorFrame, "a Ready frame sent to the helper gets ErrorFrame: \(message(answer))")
        try await expectClosed(rude, "after the Ready frame")

        // The room's own door reopens on the next request.
        let reopened = try await shoot(room, "after-reconnect")
        check(reopened.width == 1280 && reopened.height == 800, "the room's next screenshot reopened its door: \(reopened.width)×\(reopened.height)")
        previous = reopened
    }

    private func expectClosed(_ door: DoorConnection, _ when: String) async throws {
        do {
            let extra = try await door.receive(timeout: .seconds(10))
            fail("\(when) the helper kept the connection open and sent \(extra.type)")
        } catch CleanRoomError.helper(let detail) where detail.contains("closed") {
            check(true, "\(when) the helper closed the connection")
        } catch {
            fail("\(when) the helper didn't close the connection: \(error)")
        }
    }

    private func message(_ frame: RawFrame) -> String {
        (try? frame.decode(Door.ErrorFrame.self).message).map { "\"\($0)\"" } ?? "\(frame.type)"
    }

    // MARK: Steps

    /// An action on the browser's own controls: it passes when the screen changes.
    private func chromeStep(_ room: Room, _ name: String, _ action: Door.Action) async throws {
        _ = try await act(room, name, action)
        let change = try await screenChange(room, name, region: nil)
        check(change.pixels > 0, "\(name): \(change.summary)")
    }

    /// An action on the page: it passes when the page reports the matching event and the
    /// screen changed inside `region`. Returns the last event sequence number before it.
    @discardableResult
    private func pageStep(_ room: Room, _ name: String, _ action: Door.Action, region: Rect, expect: String,
                          _ match: (PageEvent) -> Bool) async throws -> Int {
        let before = PageEvent.all(in: page.log).map(\.seq).max() ?? 0
        _ = try await act(room, name, action)
        let event = await waitForEvent(after: before, match)
        let change = try await screenChange(room, name, region: region)
        if let event {
            check(true, "\(name): the page saw \(expect): \(event.summary)")
        } else {
            let seen = PageEvent.all(in: page.log).filter { $0.seq > before }.map(\.summary)
            fail("\(name): the page didn't see \(expect); it saw \(seen)")
        }
        check(change.inRegion > 0, "\(name): the screen changed inside \(region): \(change.summary)")
        return before
    }

    private func act(_ room: Room, _ name: String, _ action: Door.Action) async throws -> Door.ActResult {
        let started = ContinuousClock.now
        let result = try await room.act(action)
        let took = started.duration(to: .now)
        actTimes.append((name, took, result.milliseconds))
        note("     \(name): round trip \(ms(took)), \(result.milliseconds) ms in the guest")
        return result
    }

    /// Takes a screenshot, writes it as the next numbered PNG, and decodes it.
    private func shoot(_ room: Room, _ name: String) async throws -> Bitmap {
        let started = ContinuousClock.now
        let image = try await room.screenshot()
        screenshotTimes.append(started.duration(to: .now))
        pngBytes.append(image.png.count)
        shots += 1
        try image.png.write(to: out.appending(path: String(format: "%02d-", shots) + name + ".png"))
        let bitmap = try Bitmap(png: image.png)
        guard bitmap.width == image.width, bitmap.height == image.height else {
            throw ValidationError("the screenshot says \(image.width)×\(image.height) but decodes at \(bitmap.width)×\(bitmap.height)")
        }
        return bitmap
    }

    /// The screen now, compared with the last screenshot. Any egress since the last step
    /// that isn't the test page's is named with this step, so the report says what caused it.
    private func screenChange(_ room: Room, _ name: String, region: Rect?) async throws -> Bitmap.Change {
        let after = try await shoot(room, name)
        let egress = room.egressLog
        for line in egress.dropFirst(egressSeen) where !line.contains(DoorPage.host) {
            note("     egress by the end of \(name), \(ms(started.duration(to: .now))) into the run: \(line)")
        }
        egressSeen = egress.count
        defer { previous = after }
        guard let before = previous else { return Bitmap.Change(pixels: 0, box: nil, inRegion: 0) }
        return before.change(to: after, within: region)
    }

    private func waitForEvent(after seq: Int, timeout: Duration = .seconds(5), _ match: (PageEvent) -> Bool) async -> PageEvent? {
        let deadline = ContinuousClock.now + timeout
        while true {
            if let found = PageEvent.all(in: page.log).first(where: { $0.seq > seq && match($0) }) { return found }
            guard ContinuousClock.now < deadline else { return nil }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    private func waitForLayout(timeout: Duration) async -> PageLayout? {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if let layout = page.log.lazy.compactMap({ PageQuery.parse($0, path: "/layout") }).first.flatMap(PageLayout.init) {
                return layout
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return nil
    }

    func summarize() {
        guard !screenshotTimes.isEmpty else { return }
        note("")
        note("screenshots: \(screenshotTimes.count), round trip \(spread(screenshotTimes)); PNG \(pngBytes.min()! / 1024)–\(pngBytes.max()! / 1024) KiB")
        let instant = actTimes.filter { !$0.name.contains("wait") }
        if !instant.isEmpty {
            note("actions other than waits: \(instant.count), round trip \(spread(instant.map(\.roundTrip)))")
            let overhead = instant.map { $0.roundTrip - .milliseconds($0.guest) }
            note("round trip less the guest's own time: \(spread(overhead))")
        }
        for (name, roundTrip, guest) in actTimes {
            note("  \(name.padding(toLength: 22, withPad: " ", startingAt: 0)) \(ms(roundTrip)) (guest \(guest) ms)")
        }
    }
}

// MARK: - The test page

private enum DoorPage {
    static let host = "shop.threshold.test"

    /// A target for each action. Every event shows in the log line at the bottom and is
    /// sent as GET /event?…, with screen coordinates, button and click count where it has
    /// them. On load the page sends GET /layout?… with each target's centre and size in
    /// screen coordinates. The pointer starts at the screen's centre, which is clear of
    /// every target.
    static let html = """
        <!doctype html>
        <html><head><meta charset="utf-8"><title>Threshold door check</title>
        <style>
        html,body{margin:0;height:100%;overflow:hidden;background:#fff;font:20px sans-serif;color:#111;user-select:none}
        .box{position:absolute;box-sizing:border-box;width:220px;height:110px;border:3px solid #333;background:#eee;
             display:flex;align-items:center;justify-content:center;text-align:center;font:20px sans-serif}
        .box.on{background:#fc3}
        #hover{left:30px;top:30px}
        #words{left:280px;top:30px;width:280px;user-select:text}
        #line{left:600px;top:30px;width:340px;user-select:text}
        #context{left:980px;top:30px}
        #middle{left:30px;top:170px}
        #form{position:absolute;left:280px;top:170px;margin:0}
        #field{box-sizing:border-box;width:640px;height:56px;font:26px sans-serif;padding:0 10px;border:3px solid #333;
               outline:none;caret-color:transparent}
        #field:focus{background:#cef}
        #status{position:absolute;left:280px;top:236px;width:640px;height:34px;font:22px sans-serif}
        #canvas{position:absolute;left:30px;top:310px;border:3px solid #333;background:#fafafa}
        #scroller{position:absolute;left:670px;top:310px;width:300px;height:200px;overflow:auto;border:3px solid #333;box-sizing:border-box}
        #scroller div{height:40px;font:22px monospace;padding-left:10px;line-height:40px}
        #scroller div:nth-child(odd){background:#cde}
        #timer{left:1000px;top:310px}
        #log{position:absolute;left:30px;top:560px;font:22px monospace;white-space:nowrap}
        </style></head><body>
        <div id="hover" class="box">Hover here</div>
        <div id="words" class="box">Doubleclickme</div>
        <div id="line" class="box">Triple-click selects this line</div>
        <div id="context" class="box">Right-click here</div>
        <div id="middle" class="box">Middle-click here</div>
        <form id="form" autocomplete="off"><input id="field" name="q" placeholder="Type here" autocomplete="off"></form>
        <div id="status">Nothing submitted yet.</div>
        <canvas id="canvas" width="560" height="200"></canvas>
        <div id="scroller"></div>
        <button id="timer" class="box">Start the timer</button>
        <div id="log">No events yet.</div>
        <script>
        const $ = (id) => document.getElementById(id);
        let seq = 0;
        function report(type, target, e, extra) {
          const p = new URLSearchParams({seq: ++seq, type: type, target: target});
          const pointer = e && e.screenX !== undefined;
          if (pointer) { p.set('x', e.screenX); p.set('y', e.screenY); p.set('button', e.button); p.set('detail', e.detail); }
          for (const k in (extra || {})) p.set(k, extra[k]);
          $('log').textContent = seq + ' ' + type + ' on ' + target + (pointer ? ' at ' + e.screenX + ',' + e.screenY : '');
          fetch('/event?' + p).catch(() => {});
        }
        const idOf = (e) => { const t = e.target.closest ? e.target.closest('[id]') : null; return t ? t.id : 'page'; };
        for (const type of ['click', 'dblclick', 'auxclick', 'contextmenu']) {
          document.addEventListener(type, (e) => {
            if (type === 'contextmenu') e.preventDefault();
            const id = idOf(e);
            report(type, id, e);
            const lights = {dblclick: 'words', contextmenu: 'context', auxclick: 'middle'};
            if (lights[type] === id) $(id).classList.add('on');
            if (type === 'click' && id === 'line' && e.detail === 3) $(id).classList.add('on');
          });
        }
        document.addEventListener('mousedown', (e) => { if (e.button === 1) e.preventDefault(); });
        $('hover').addEventListener('mouseover', (e) => { $('hover').classList.add('on'); report('mouseover', 'hover', e); });

        const field = $('field');
        let typing;
        field.addEventListener('input', () => {
          clearTimeout(typing);
          typing = setTimeout(() => report('input', 'field', null, {value: field.value}), 300);
        });
        field.addEventListener('keydown', (e) => {
          if (e.ctrlKey || e.altKey || e.metaKey || e.key.length > 1)
            report('keydown', 'field', null, {key: e.key, ctrl: +e.ctrlKey, shift: +e.shiftKey, alt: +e.altKey});
        });
        field.addEventListener('select', () => report('select', 'field', null, {start: field.selectionStart, end: field.selectionEnd}));
        $('form').addEventListener('submit', (e) => {
          e.preventDefault();
          $('status').textContent = 'Submitted: ' + field.value;
          report('submit', 'form', null, {value: field.value});
        });

        const canvas = $('canvas'), pen = canvas.getContext('2d');
        let drag = null;
        canvas.addEventListener('mousedown', (e) => {
          if (e.button !== 0) return;
          e.preventDefault();
          drag = {x: e.screenX, y: e.screenY, moves: 0};
          pen.lineWidth = 8; pen.strokeStyle = '#c33'; pen.lineCap = 'round';
          pen.beginPath(); pen.moveTo(e.offsetX, e.offsetY);
        });
        document.addEventListener('mousemove', (e) => {
          if (!drag || !(e.buttons & 1)) return;
          drag.moves++;
          const r = canvas.getBoundingClientRect();
          pen.lineTo(e.clientX - r.left - 3, e.clientY - r.top - 3); pen.stroke();
        });
        document.addEventListener('mouseup', (e) => {
          if (!drag || e.button !== 0) return;
          report('drag', 'canvas', e, {fromX: drag.x, fromY: drag.y, moves: drag.moves});
          drag = null;
        });

        const scroller = $('scroller');
        for (let i = 1; i <= 40; i++) { const row = document.createElement('div'); row.textContent = 'Row ' + i; scroller.appendChild(row); }
        scroller.addEventListener('wheel', (e) => report('wheel', 'scroller', e, {dy: Math.sign(e.deltaY), dx: Math.sign(e.deltaX)}), {passive: true});
        let settling;
        scroller.addEventListener('scroll', () => {
          clearTimeout(settling);
          settling = setTimeout(() => report('scrolled', 'scroller', null, {top: Math.round(scroller.scrollTop), left: Math.round(scroller.scrollLeft)}), 400);
        });

        $('timer').addEventListener('click', () => {
          const t = $('timer');
          t.textContent = 'Timer started';
          setTimeout(() => { t.textContent = 'Timer fired'; t.classList.add('on'); report('timer', 'timer'); }, 1500);
        });

        function layout() {
          const ox = window.screenX + (window.outerWidth - window.innerWidth);
          const oy = window.screenY + (window.outerHeight - window.innerHeight);
          const p = new URLSearchParams({ox: ox, oy: oy, iw: innerWidth, ih: innerHeight, dpr: devicePixelRatio});
          for (const id of ['hover', 'words', 'line', 'context', 'middle', 'field', 'status', 'canvas', 'scroller', 'timer']) {
            const r = $(id).getBoundingClientRect();
            p.set(id, [ox + r.left + r.width / 2, oy + r.top + r.height / 2, r.width, r.height].map(Math.round).join(','));
          }
          fetch('/layout?' + p).catch(() => {});
        }
        addEventListener('load', () => setTimeout(layout, 500));
        </script></body></html>
        """
}

/// A rectangle in screen coordinates.
private struct Rect: CustomStringConvertible {
    var minX: Int, minY: Int, width: Int, height: Int
    var maxX: Int { minX + width - 1 }
    var maxY: Int { minY + height - 1 }
    var midX: Int { minX + width / 2 }
    var midY: Int { minY + height / 2 }
    var description: String { "(\(minX), \(minY))–(\(maxX), \(maxY))" }
}

/// A query string from one of the page's requests, as the gateway page logged it.
private enum PageQuery {
    static func parse(_ line: String, path: String) -> [String: String]? {
        guard let start = line.range(of: "GET \(path)?") else { return nil }
        let query = line[start.upperBound...].split(separator: " ", maxSplits: 1).first ?? ""
        var fields: [String: String] = [:]
        for pair in query.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            // URLSearchParams writes spaces as "+", and a real "+" as %2B.
            func decode(_ s: Substring) -> String {
                s.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? String(s)
            }
            fields[decode(parts[0])] = parts.count > 1 ? decode(parts[1]) : ""
        }
        return fields
    }
}

private struct PageEvent {
    let fields: [String: String]

    var seq: Int { Int(fields["seq"] ?? "") ?? 0 }

    func matches(_ type: String, on target: String) -> Bool {
        fields["type"] == type && fields["target"] == target
    }

    func int(_ key: String) -> Int? {
        fields[key].flatMap(Double.init).map { Int($0.rounded()) }
    }

    /// Whether the event's screen position is within a pixel of (x, y).
    func at(_ x: Int, _ y: Int) -> Bool { near("x", "y", x, y) }

    func near(_ xKey: String, _ yKey: String, _ x: Int, _ y: Int) -> Bool {
        guard let ex = fields[xKey].flatMap(Double.init), let ey = fields[yKey].flatMap(Double.init) else { return false }
        return abs(ex - Double(x)) <= 1 && abs(ey - Double(y)) <= 1
    }

    var summary: String {
        fields.filter { $0.key != "seq" }.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
    }

    static func all(in log: [String]) -> [PageEvent] {
        log.compactMap { PageQuery.parse($0, path: "/event").map(PageEvent.init) }.sorted { $0.seq < $1.seq }
    }
}

private struct PageLayout {
    var originX: Int, originY: Int
    var viewport: String
    var targets: [String: Rect]

    init?(_ fields: [String: String]) {
        guard let ox = fields["ox"].flatMap(Int.init), let oy = fields["oy"].flatMap(Int.init) else { return nil }
        originX = ox
        originY = oy
        viewport = "viewport \(fields["iw"] ?? "?")×\(fields["ih"] ?? "?") at device pixel ratio \(fields["dpr"] ?? "?")"
        targets = [:]
        for (key, value) in fields {
            let numbers = value.split(separator: ",").compactMap { Int($0) }
            guard numbers.count == 4 else { continue }
            targets[key] = Rect(minX: numbers[0] - numbers[2] / 2, minY: numbers[1] - numbers[3] / 2, width: numbers[2], height: numbers[3])
        }
    }
}

// MARK: - Screenshots

/// A screenshot decoded with ImageIO into RGBA bytes, top row first.
private struct Bitmap {
    let width: Int
    let height: Int
    let pixels: [UInt8]

    init(png: Data) throws {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
              CGImageSourceGetType(source) as String? == "public.png",
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw ValidationError("ImageIO couldn't decode the screenshot as a PNG")
        }
        width = image.width
        height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        guard drawn else { throw ValidationError("couldn't draw the screenshot into a bitmap") }
        self.pixels = pixels
    }

    struct Change {
        var pixels: Int
        var box: Rect?
        var inRegion: Int

        var summary: String {
            guard let box else { return "no pixel changed" }
            return "\(pixels) pixels changed within \(box)" + (inRegion == pixels ? "" : ", \(inRegion) in the target")
        }
    }

    /// The pixels that differ from `other`, their bounding box, and how many fall inside `region`
    /// (the whole screen when nil).
    func change(to other: Bitmap, within region: Rect?) -> Change {
        guard width == other.width, height == other.height else {
            return Change(pixels: width * height, box: Rect(minX: 0, minY: 0, width: width, height: height), inRegion: width * height)
        }
        var count = 0, inRegion = 0
        var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1
        pixels.withUnsafeBufferPointer { a in
            other.pixels.withUnsafeBufferPointer { b in
                for y in 0..<height {
                    for x in 0..<width {
                        let i = (y * width + x) * 4
                        guard a[i] != b[i] || a[i + 1] != b[i + 1] || a[i + 2] != b[i + 2] else { continue }
                        count += 1
                        minX = min(minX, x); maxX = max(maxX, x)
                        minY = min(minY, y); maxY = max(maxY, y)
                        if let region {
                            if (region.minX...region.maxX).contains(x), (region.minY...region.maxY).contains(y) { inRegion += 1 }
                        } else {
                            inRegion += 1
                        }
                    }
                }
            }
        }
        let box = count == 0 ? nil : Rect(minX: minX, minY: minY, width: maxX - minX + 1, height: maxY - minY + 1)
        return Change(pixels: count, box: box, inRegion: inRegion)
    }
}

// MARK: - Formatting

private func ms(_ duration: Duration) -> String {
    let milliseconds = Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
    return milliseconds >= 1000 ? String(format: "%.2f s", milliseconds / 1000) : String(format: "%.0f ms", milliseconds)
}

private func spread(_ values: [Duration]) -> String {
    let sorted = values.sorted()
    return "min \(ms(sorted.first!)), median \(ms(sorted[sorted.count / 2])), max \(ms(sorted.last!))"
}
