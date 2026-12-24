import ArgumentParser
import CleanRoom
import Envelope
import Foundation
import Link
import Loop
import Orchestrator
import SystemConfiguration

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
            try await Interrupt.cancelling(tag: "door") { try await vmDoor(options) }
        }
    }
}

@MainActor
private func vmDoor(_ options: VM.DoorCheck) async throws {
    let page = try await GatewayPage.start(host: "127.0.0.1", port: options.pagePort, body: DoorPage.html)
    defer { page.stop() }
    let manager = options.room.manager(egress: EgressPolicy(demoEndpoints: [DoorPage.host: options.pagePort]))
    try await RoomCheck.run("door", out: URL(filePath: options.out), host: DoorPage.host, manager: manager) { run, room in
        try await DoorRun(run: run, page: page, text: options.text).walk(room)
    }
}

/// One pass over the door: each step acts, waits for the page's event, and compares screenshots.
@MainActor
private struct DoorRun {
    let run: RoomCheck
    let page: GatewayPage
    let text: String

    func walk(_ room: Room) async throws {
        run.check(room.ready.width == 1280 && room.ready.height == 800, "Ready reports the Xvfb screen as 1280×800")

        // 1. The screen.
        let first = try await run.shoot(room, "start")
        run.previous = first
        run.check(first.width == 1280 && first.height == 800, "the first screenshot is a PNG that ImageIO decodes at \(first.width)×\(first.height)")

        try await run.focusThePage(room)

        // 2. The address bar on its own sends nothing (item 2's silence, on the golden image).
        let egressBefore = room.egressLog.count
        try await run.chromeStep(room, "address-bar-focus", .key(combination: "ctrl+l"))
        try await run.chromeStep(room, "address-bar-type", .type(text: "example"))
        let waited = try await run.act(room, "address-bar-wait", .wait(milliseconds: 3000))
        run.check(waited.milliseconds >= 3000, "wait 3000: the helper waited \(waited.milliseconds) ms")
        _ = try await run.screenChange(room, "address-bar-after-wait", region: nil)
        let typed = Array(room.egressLog.dropFirst(egressBefore))
        run.check(typed.isEmpty, "typing \"example\" in the address bar, then 3 s of suggestions, sent no egress" + (typed.isEmpty ? "" : ": \(typed)"))
        try await run.chromeStep(room, "address-bar-escape", .key(combination: "Escape"))

        // 3. The test page, through the address bar.
        try await run.chromeStep(room, "navigate-focus", .key(combination: "ctrl+l"))
        try await run.chromeStep(room, "navigate-type", .type(text: "http://\(DoorPage.host)/"))
        let returned = ContinuousClock.now
        try await run.act(room, "navigate-return", .key(combination: "Return"))
        guard let layout = await waitForLayout(timeout: .seconds(20)) else {
            run.fail("the test page didn't report its layout within 20 s of Return; page log: \(page.log)")
            return
        }
        let viewport = "viewport \(layout.fields["iw"] ?? "?")×\(layout.fields["ih"] ?? "?") at device pixel ratio \(layout.fields["dpr"] ?? "?")"
        run.note("     the page loaded and reported its layout \(returned.duration(to: .now).brief) after Return; viewport origin (\(layout.originX), \(layout.originY)), \(viewport)")
        let loaded = try await run.screenChange(room, "page-loaded", region: nil)
        run.check(loaded.pixels > 0, "Return loaded the page: \(loaded.summary)")

        // 4. Every action on the page.
        try await pageActions(room, layout)

        // A new tab sends nothing either. Debian's Chromium makes DuckDuckGo the default search
        // engine, and its new tab page is start.duckduckgo.com; policy opens new tabs on
        // about:blank instead (`NewTabPageLocation`).
        let egressBeforeTab = room.egressLog.count
        try await run.act(room, "new-tab", .key(combination: "ctrl+t"))
        try await run.act(room, "new-tab-wait", .wait(milliseconds: 3000))
        let opened = try await run.screenChange(room, "new-tab-opened", region: nil)
        run.check(opened.pixels > 0, "new-tab: ctrl+t opened a tab: \(opened.summary)")
        let tabbed = Array(room.egressLog.dropFirst(egressBeforeTab))
        run.check(tabbed.isEmpty, "a new tab, then 3 s, sent no egress" + (tabbed.isEmpty ? "" : ": \(tabbed)"))
        try await run.chromeStep(room, "new-tab-close", .key(combination: "ctrl+w"))

        // 5. A page left for good (milestone 9, before a second agent's first step).
        try await leftForGood(room, layout)

        // 6. How the helper treats a peer that breaks the protocol.
        try await protocolErrors(room)

        // 7. Egress: the test page and nothing else.
        run.checkEgress(room)

        // 8. The link is out of the room's reach (work item 3).
        try await linkOutOfReach(room)
    }

    /// Whether the browser brings a page back once it's left, for one its site lets be kept and one it
    /// doesn't. The control first: an address typed over the page doesn't leave it, since back brings it
    /// back to take a click. Left by `LeavingThePage`, no key an agent then still has (`PageOnly`), and none
    /// that turns tabs, does. The keys that open a closed tab again are the last: the note says whether the
    /// page came back, and whether its site was asked.
    private func leftForGood(_ room: Room, _ layout: PageLayout) async throws {
        let box = try layout.target("context")
        for (path, kind) in [("/", "a page its site lets be kept"), (GatewayPage.unkept, "a page its site doesn't let be kept")] {
            let address = "http://\(DoorPage.host)\(path)", name = path == "/" ? "kept" : "unkept"
            func loads() -> Int { page.log.count { $0.contains("GET \(path) ") } }
            /// Whether the page, if it's there, sees a click after `keys`. Its events are counted by the log's
            /// lines: a page loaded again counts its own from one.
            func answers(after keys: String) async throws -> Bool {
                try await run.act(room, "\(name)-\(keys)", .key(combination: keys))
                try await run.act(room, "\(name)-\(keys)-wait", .wait(milliseconds: 1500))
                let before = page.log.count
                try await run.act(room, "\(name)-\(keys)-click", .click(x: box.midX, y: box.midY, button: .left, count: 1))
                try await run.act(room, "\(name)-\(keys)-clicked", .wait(milliseconds: 1000))
                return PageEvent.all(in: Array(page.log.dropFirst(before))).contains { $0.at(box.midX, box.midY) }
            }
            try await TaskLoop.open(address, screen: room, settle: .seconds(1))
            try await TaskLoop.open("about:blank", screen: room, settle: .seconds(1))
            var sent = loads()
            let back = try await answers(after: "alt+Left")
            run.check(back, "control, \(kind): an address typed over it, then back: it's there again and takes a click, \(loads() - sent) requests for it")
            guard back else { continue }
            let started = ContinuousClock.now, left = try await LeavingThePage.leave(room, settle: .milliseconds(500))
            run.check(left, "\(kind) was left in \(started.duration(to: .now).brief): an empty tab in front, seen after its own closed")
            _ = try await run.shoot(room, "\(name)-left")
            sent = loads()
            for keys in ["alt+Left", "alt+Right", "F5", "ctrl+1", "ctrl+Tab"] {
                let there = try await answers(after: keys)
                run.check(!there && loads() == sent, "\(keys) once \(kind) was left: no page took the click, and the site was asked for nothing")
            }
            let again = try await answers(after: "ctrl+shift+t")
            run.note("     ctrl+shift+t, which an agent doesn't have then: \(kind) \(again ? "is there again and takes a click" : "isn't there"), \(loads() - sent) requests for it")
        }
    }

    /// The room asks its proxy for the Mac's LAN address on the link's port and the web's, and
    /// for its `.local` name on the link's port, and each is refused. (The room has no network
    /// interface, so UDP, which the link rides, can't leave it at all.) The lines name no
    /// address or name: they're this Mac's.
    private func linkOutOfReach(_ room: Room) async throws {
        guard let address = Roads.current(port: LinkWire.port).first?.host else {
            run.fail("this Mac has no Wi-Fi or Ethernet address, so the link's reach can't be checked")
            return
        }
        var targets: [(label: String, host: String, port: UInt16)] = [
            ("the Mac's LAN address on the link's port, \(LinkWire.port)", address, LinkWire.port),
            ("the Mac's LAN address on 443", address, 443),
            ("the Mac's LAN address on 80", address, 80),
        ]
        if let name = SCDynamicStoreCopyLocalHostName(nil) as String? {
            targets.append(("the Mac's .local name on the link's port, \(LinkWire.port)", "\(name).local", LinkWire.port))
        } else {
            run.fail("this Mac has no .local name to check")
        }
        for (index, target) in targets.enumerated() {
            let step = "link-\(index + 1)"
            let before = room.egressEntries.count
            try await run.act(room, "\(step)-focus", .key(combination: "ctrl+l"))
            try await run.act(room, "\(step)-type", .type(text: "http://\(target.host):\(target.port)/"))
            try await run.act(room, "\(step)-return", .key(combination: "Return"))
            try await run.act(room, "\(step)-wait", .wait(milliseconds: 2000))
            let asked = room.egressEntries.dropFirst(before).filter { EgressPolicy.normalized($0.host) == EgressPolicy.normalized(target.host) }
            let refused = asked.filter { $0.outcome == .refused }
            run.check(refused.contains { $0.port == target.port } && refused.count == asked.count,
                      "\(target.label): refused by the room's proxy (\(refused.count) of \(asked.count) request\(asked.count == 1 ? "" : "s"))")
        }
    }

    private func pageActions(_ room: Room, _ layout: PageLayout) async throws {
        let hover = try layout.target("hover")
        try await pageStep(room, "move", .move(x: hover.midX, y: hover.midY), region: hover,
                           expect: "mouseover on the hover box at (\(hover.midX), \(hover.midY))") {
            $0.matches("mouseover", on: "hover") && $0.at(hover.midX, hover.midY)
        }

        let words = try layout.target("words")
        try await pageStep(room, "double-click", .click(x: words.midX, y: words.midY, button: .left, count: 2), region: words,
                           expect: "dblclick, left button, detail 2") {
            $0.matches("dblclick", on: "words") && $0.int("button") == 0 && $0.int("detail") == 2 && $0.at(words.midX, words.midY)
        }

        let line = try layout.target("line")
        try await pageStep(room, "triple-click", .click(x: line.midX, y: line.midY, button: .left, count: 3), region: line,
                           expect: "click, left button, detail 3") {
            $0.matches("click", on: "line") && $0.int("button") == 0 && $0.int("detail") == 3 && $0.at(line.midX, line.midY)
        }

        let context = try layout.target("context")
        try await pageStep(room, "right-click", .click(x: context.midX, y: context.midY, button: .right, count: 1), region: context,
                           expect: "contextmenu, right button") {
            $0.matches("contextmenu", on: "context") && $0.int("button") == 2 && $0.at(context.midX, context.midY)
        }

        let middle = try layout.target("middle")
        try await pageStep(room, "middle-click", .click(x: middle.midX, y: middle.midY, button: .middle, count: 1), region: middle,
                           expect: "auxclick, middle button") {
            $0.matches("auxclick", on: "middle") && $0.int("button") == 1 && $0.at(middle.midX, middle.midY)
        }

        let field = try layout.target("field")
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

        let status = try layout.target("status")
        try await pageStep(room, "key-return", .key(combination: "Return"), region: status, expect: "the form submitted with \"\(text)\"") {
            $0.matches("submit", on: "form") && $0.fields["value"] == text
        }

        let canvas = try layout.target("canvas")
        let from = (x: canvas.minX + 60, y: canvas.midY - 40)
        let to = (x: canvas.maxX - 60, y: canvas.midY + 40)
        try await pageStep(room, "drag", .drag(fromX: from.x, fromY: from.y, toX: to.x, toY: to.y), region: canvas,
                           expect: "a drag from (\(from.x), \(from.y)) to (\(to.x), \(to.y)) with moves between") {
            $0.matches("drag", on: "canvas") && $0.near("fromX", "fromY", from.x, from.y) && $0.at(to.x, to.y) && ($0.int("moves") ?? 0) >= 2
        }

        let scroller = try layout.target("scroller")
        let scrolled = try await pageStep(room, "scroll", .scroll(x: scroller.midX, y: scroller.midY, direction: .down, amount: 5), region: scroller,
                                          expect: "wheel events downward at (\(scroller.midX), \(scroller.midY))") {
            $0.matches("wheel", on: "scroller") && $0.int("dy") == 1 && $0.at(scroller.midX, scroller.midY)
        }
        let wheels = PageEvent.all(in: page.log).filter { $0.seq > scrolled && $0.matches("wheel", on: "scroller") }.count
        let settled = await waitForEvent(after: scrolled) { $0.matches("scrolled", on: "scroller") && ($0.int("top") ?? 0) > 0 }
        run.check(settled != nil, "scroll: \(wheels) wheel events for 5 steps, and the area scrolled to \(settled?.fields["top"] ?? "nowhere") px")

        // The timer button changes 1.5 s after a click, so the wait is seen to pass.
        let timer = try layout.target("timer")
        try await pageStep(room, "timer-click", .click(x: timer.midX, y: timer.midY, button: .left, count: 1), region: timer,
                           expect: "click on the timer button") {
            $0.matches("click", on: "timer") && $0.at(timer.midX, timer.midY)
        }
        let early = PageEvent.all(in: page.log).contains { $0.matches("timer", on: "timer") }
        let beforeWait = PageEvent.all(in: page.log).map(\.seq).max() ?? 0
        let result = try await run.act(room, "wait", .wait(milliseconds: 2000))
        let fired = await waitForEvent(after: beforeWait, timeout: .milliseconds(200)) { $0.matches("timer", on: "timer") }
        let change = try await run.screenChange(room, "wait", region: timer)
        run.check(!early && fired != nil && result.milliseconds >= 2000,
                  "wait 2000: the helper waited \(result.milliseconds) ms, and the timer, not yet fired when the wait began (\(!early)), fired during it (\(fired != nil))")
        run.check(change.inRegion > 0, "wait: the timer button changed during the wait: \(change.summary)")
    }

    private func protocolErrors(_ room: Room) async throws {
        // An action the helper must refuse itself: sent as a frame, past the host's own check.
        let raw = try await room.openRawDoor()
        let refused = try await raw.exchange(Door.Act(.click(x: 5000, y: 5000, button: .left, count: 1)), timeout: .seconds(10))
        run.check(refused.type == .errorFrame, "an off-screen click sent past the host's check gets ErrorFrame: \(message(refused))")
        let next = try await raw.exchange(Door.Screenshot(), timeout: .seconds(15))
        run.check(next.type == .image, "the connection stays open after a refused action: the next request got \(next.type)")

        // A frame type outside the vocabulary.
        try await raw.sendRaw(Data([0, 0, 0, 3, 99, 0x7B, 0x7D]))
        let unknown = try await raw.receive(timeout: .seconds(10))
        run.check(unknown.type == .errorFrame, "an unknown frame type (99) gets ErrorFrame: \(message(unknown))")
        try await expectClosed(raw, "after the unknown frame type")

        // A frame only the helper sends.
        let rude = try await room.openRawDoor()
        let answer = try await rude.exchange(Door.Ready(window: "0", width: 1, height: 1), timeout: .seconds(10))
        run.check(answer.type == .errorFrame, "a Ready frame sent to the helper gets ErrorFrame: \(message(answer))")
        try await expectClosed(rude, "after the Ready frame")

        // The room's own door reopens on the next request.
        let reopened = try await run.shoot(room, "after-reconnect")
        run.check(reopened.width == 1280 && reopened.height == 800, "the room's next screenshot reopened its door: \(reopened.width)×\(reopened.height)")
        run.previous = reopened
    }

    private func expectClosed(_ door: DoorConnection, _ when: String) async throws {
        do {
            let extra = try await door.receive(timeout: .seconds(10))
            run.fail("\(when) the helper kept the connection open and sent \(extra.type)")
        } catch CleanRoomError.helper(let detail) where detail.contains("closed") {
            run.check(true, "\(when) the helper closed the connection")
        } catch {
            run.fail("\(when) the helper didn't close the connection: \(error)")
        }
    }

    private func message(_ frame: RawFrame<Door.FrameType>) -> String {
        (try? frame.decode(Door.ErrorFrame.self).message).map { "\"\($0)\"" } ?? "\(frame.type)"
    }

    /// An action on the page: it passes when the page reports the matching event and the
    /// screen changed inside `region`. Returns the last event sequence number before it.
    @discardableResult
    private func pageStep(_ room: Room, _ name: String, _ action: Door.Action, region: Rect, expect: String,
                          _ match: (PageEvent) -> Bool) async throws -> Int {
        let before = PageEvent.all(in: page.log).map(\.seq).max() ?? 0
        try await run.act(room, name, action)
        let event = await waitForEvent(after: before, match)
        let change = try await run.screenChange(room, name, region: region)
        if let event {
            run.check(true, "\(name): the page saw \(expect): \(event.summary)")
        } else {
            let seen = PageEvent.all(in: page.log).filter { $0.seq > before }.map(\.summary)
            run.fail("\(name): the page didn't see \(expect); it saw \(seen)")
        }
        run.check(change.inRegion > 0, "\(name): the screen changed inside \(region): \(change.summary)")
        return before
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

/// A query string from one of the page's requests, as the gateway page logged it.
/// A test page's report, from a GatewayPage log line.
enum PageQuery {
    static func parse(_ line: String, path: String) -> [String: String]? {
        guard let start = line.range(of: "GET \(path)?") else { return nil }
        return QueryString.parse(line[start.upperBound...].split(separator: " ", maxSplits: 1).first ?? "")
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
