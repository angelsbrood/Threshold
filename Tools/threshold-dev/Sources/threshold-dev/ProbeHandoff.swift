// Milestone 2 probes: the smallest tests that settle PLAN-M2.md's "Probe these first".
// Diagnostics only, removed when the milestone lands. They run on the probe image
// (Guest/probe/m2/make-config: the golden image plus a root shell on vsock port
// 6999), use no provider, and fill only the synthetic test profile below.

import ArgumentParser
import CleanRoom
import Darwin
import Envelope
import Fields
import Foundation
import Handoff
import Invariants
import MockShop
import Orchestrator

extension Probe {
    struct Devtools: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Probe 1: how DevTools is reached in a room, and who else can reach it."
        )
        @OptionGroup var room: VM.RoomOptions
        @Option(help: "Folder for the screenshots and report.txt.") var out: String
        @Option(help: "Loopback port for the probe site.") var sitePort: UInt16 = 8643

        func run() async throws {
            let options = self
            try await Interrupt.cancelling(tag: "devtools") { try await probeDevtools(options) }
        }
    }

    struct Fill: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Probes 2–5: the checkout form's tokens, Chromium's autofill, the fill methods, and OCR of the frames."
        )
        @OptionGroup var room: VM.RoomOptions
        @Option(help: "Folder for the screenshots and report.txt.") var out: String
        @Option(help: "Loopback port for the probe site.") var sitePort: UInt16 = 8643
        @Flag(help: "Start Chromium with the lockdown policy (no DevTools for the keyboard, no javascript: URLs).") var lockdown = false

        func run() async throws {
            let options = self
            try await Interrupt.cancelling(tag: "fill") { try await probeFill(options) }
        }
    }

    struct Disk: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Probe 6: whether the filled values reach the room's disk clone, which is a file on the Mac."
        )
        @OptionGroup var room: VM.RoomOptions
        @Option(help: "Folder for the screenshots and report.txt.") var out: String
        @Flag(help: "Put Chromium's profile on a tmpfs first.") var tmpfs = false
        @Flag(help: "Put all of the browser user's home on a tmpfs first.") var tmpfsHome = false
        @Flag(help: "Instead: plant a profile value and a sign-in token's prefix on the disk from the probe shell, and check that run's clone scan and checks catch both (work item 5's positive control).") var plant = false

        func run() async throws {
            let options = self
            try await Interrupt.cancelling(tag: "disk") { try await options.plant ? probePlant(options) : probeDisk(options) }
        }
    }
}

// MARK: - The synthetic test profile

/// Clearly synthetic values. The long ones are canaries that turn up nowhere else.
enum TestProfile {
    static let values: [String: String] = [
        "name": "Ottoline Quaxby",
        "email": "ottoline.quaxby@example.test",
        "tel": "+1 202 555 0147",
        "street-address": "77 Lanternwick Quay",
        "postal-code": "94110",
        "country": "US",
        "cc-name": "Ottoline Quaxby",
        "cc-number": "4242424242424242",
        "cc-exp": "12/39",
        "cc-csc": "737",
        // Never asked for by any checkout: they must never be released.
        "organization": "Lanternwick Fabrication",
        "bday": "1970-01-01",
    ]

    /// For byte scans: distinctive, and long enough not to match by chance.
    static let canaries = ["Quaxby", "Lanternwick", "4242424242424242", "ottoline.quaxby@example.test", "202 555 0147"]

    /// For OCR: what each token's field shows when filled.
    static let visibleCanaries: [String: String] = [
        "name": "Ottoline Quaxby", "email": "ottoline.quaxby@", "tel": "+1 202 555 0147",
        "street-address": "77 Lanternwick Quay", "cc-name": "Ottoline Quaxby", "cc-number": "4242424242424242",
    ]
}

/// The HTML spec's autofill grammar, enough to check a token list:
/// [section-*] [shipping|billing] (field | [home|work|mobile|fax|pager] contact-field) [webauthn]
enum AutofillGrammar {
    static let fields: Set<String> = [
        "name", "honorific-prefix", "given-name", "additional-name", "family-name", "honorific-suffix", "nickname",
        "username", "new-password", "current-password", "one-time-code", "organization-title", "organization",
        "street-address", "address-line1", "address-line2", "address-line3", "address-level4", "address-level3",
        "address-level2", "address-level1", "country", "country-name", "postal-code", "cc-name", "cc-given-name",
        "cc-additional-name", "cc-family-name", "cc-number", "cc-exp", "cc-exp-month", "cc-exp-year", "cc-csc",
        "cc-type", "transaction-currency", "transaction-amount", "language", "bday", "bday-day", "bday-month",
        "bday-year", "sex", "url", "photo",
    ]
    static let contactFields: Set<String> = [
        "tel", "tel-country-code", "tel-national", "tel-area-code", "tel-local", "tel-local-prefix",
        "tel-local-suffix", "tel-extension", "email", "impp",
    ]

    /// The field name, or why the list doesn't parse.
    static func parse(_ value: String?) -> Result<(field: String, mode: String?), Refusal> {
        guard let value else { return .failure(Refusal(description: "no autocomplete attribute")) }
        var tokens = value.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard !tokens.isEmpty else { return .failure(Refusal(description: "empty")) }
        if tokens == ["on"] || tokens == ["off"] { return .failure(Refusal(description: "\(tokens[0]), not a field")) }
        if tokens.last == "webauthn" { tokens.removeLast() }
        guard let field = tokens.popLast() else { return .failure(Refusal(description: "only webauthn")) }
        var mode: String?
        if contactFields.contains(field), let kind = tokens.last, ["home", "work", "mobile", "fax", "pager"].contains(kind) { tokens.removeLast() }
        else if !fields.contains(field) && !contactFields.contains(field) { return .failure(Refusal(description: "\(field) isn't a field name")) }
        if let last = tokens.last, last == "shipping" || last == "billing" { mode = last; tokens.removeLast() }
        if let last = tokens.last, last.hasPrefix("section-") { tokens.removeLast() }
        guard tokens.isEmpty else { return .failure(Refusal(description: "unexpected tokens \(tokens)")) }
        return .success((field, mode))
    }
}

// MARK: - Shared

/// The guest's probe shell: one command line, its output.
@MainActor
func probeShell(_ room: Room, _ command: String, timeout: Duration = .seconds(60)) async throws -> String {
    let connection = try await room.connect(port: 6999)
    defer { connection.close() }
    let fd = connection.fileDescriptor
    let data = try await Task.detached {
        try FileDescriptorIO.write(Data((command + "\n").utf8), to: fd)
        return try FileDescriptorIO.readToEnd(fd, timeout: timeout)
    }.value
    return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}

/// Writes `contents` to `path` in the guest through the probe shell.
@MainActor
func probeWrite(_ room: Room, _ path: String, _ contents: String, mode: String = "0644") async throws {
    let encoded = Data(contents.utf8).base64EncodedString()
    _ = try await probeShell(room, "echo \(encoded) | base64 -d > \(path) && chmod \(mode) \(path)")
}

/// The golden image's Chromium flags, read from its unit, without the DevTools port.
func goldenChromiumFlags() throws -> [String] {
    let unit = try String(contentsOf: Repository.root.appending(path: "Guest/image/root/etc/systemd/system/chromium.service"), encoding: .utf8)
    var joined = ""
    var inExec = false
    for line in unit.split(separator: "\n", omittingEmptySubsequences: false) {
        if line.hasPrefix("ExecStart=") { inExec = true; joined = String(line.dropFirst("ExecStart=".count)) }
        else if inExec { joined += " " + line }
        if inExec, !line.hasSuffix("\\") { break }
    }
    let words = joined.replacingOccurrences(of: "\\", with: " ").split(whereSeparator: \.isWhitespace).map(String.init)
    // Chromium's own arguments: the words after its path (the unit starts it through the helper).
    return words.drop { $0 != "/usr/bin/chromium" }.dropFirst().filter { !$0.hasPrefix("--remote-debugging-") && $0 != "about:blank" }
}

/// Restarts Chromium behind socat with --remote-debugging-pipe on file descriptors 3 and 4,
/// joined to vsock port 6001, and connects. `policy` is an extra managed policy file, or none.
@MainActor
func startPipeChromium(_ room: Room, policy: [String: Any]?, note: (String) -> Void) async throws -> ProbeCDP {
    let policyPath = "/etc/chromium/policies/managed/m2-probe.json"
    if let policy {
        let data = try JSONSerialization.data(withJSONObject: policy, options: [.sortedKeys])
        try await probeWrite(room, policyPath, String(decoding: data, as: UTF8.self))
    } else {
        _ = try await probeShell(room, "rm -f \(policyPath)")
    }
    let flags = try goldenChromiumFlags()
    try await probeWrite(room, "/usr/local/bin/chromium-pipe", "#!/bin/sh\nexec /usr/bin/chromium \(flags.joined(separator: " ")) --remote-debugging-pipe about:blank\n", mode: "0755")
    _ = try await probeShell(room, "systemctl stop chromium.service cdp-pipe.service 2>/dev/null; systemctl reset-failed cdp-pipe.service 2>/dev/null; pkill -x chromium; sleep 1; echo stopped")
    let started = try await probeShell(room, "systemd-run --unit=cdp-pipe -p User=browser -E DISPLAY=:99 -E HOME=/home/browser /usr/bin/socat VSOCK-LISTEN:6001,reuseaddr EXEC:/usr/local/bin/chromium-pipe,fdin=3,fdout=4 && echo started")
    note("     chromium behind socat on vsock 6001 with --remote-debugging-pipe" + (policy.map { ", extra policy \($0)" } ?? "") + ": \(started.split(separator: "\n").last ?? "")")
    var connection: VZVirtioSocketConnectionBox?
    for _ in 0..<50 {
        if let opened = try? await room.connect(port: 6001) { connection = VZVirtioSocketConnectionBox(opened); break }
        try await Task.sleep(for: .milliseconds(200))
    }
    guard let connection else { throw ProbeCDP.Failure(description: "nothing listening on vsock 6001") }
    let cdp = ProbeCDP(connection.connection)
    let version = try await cdp.send("Browser.getVersion", timeout: .seconds(30))
    note("     over the pipe: Browser.getVersion → \(version["product"] ?? "?"), protocol \(version["protocolVersion"] ?? "?")")
    // The window is new: reopen the door so the helper focuses it and reports Ready again.
    let raw = try await room.openRawDoor()
    raw.close()
    return cdp
}

/// While the model drives: no DevTools for the keyboard (or, as probe 1 found, for the pipe),
/// no javascript: URLs, and no chrome://inspect (chrome:// pages are blocked only when named).
var lockdownPolicy: [String: Any] { ["DeveloperToolsAvailability": 2, "URLBlocklist": ["javascript://*", "chrome://inspect"]] }
/// After the seal: DevTools allowed again for the pipe, the URL blocks kept.
var liftedPolicy: [String: Any] { ["URLBlocklist": ["javascript://*", "chrome://inspect"]] }

/// The lockdown lifted at the seal: rewrites the probe's policy file without
/// DeveloperToolsAvailability (the URLBlocklist stays) and retries attaching until
/// Chromium allows it. Returns the page and how long after the rewrite the attach worked.
@MainActor
func liftLockdown(_ room: Room, _ cdp: ProbeCDP, timeout: Duration = .seconds(90)) async throws -> (ProbePage, Duration) {
    let data = try JSONSerialization.data(withJSONObject: liftedPolicy, options: [.sortedKeys])
    try await probeWrite(room, "/etc/chromium/policies/managed/m2-probe.json", String(decoding: data, as: UTF8.self))
    let lifted = ContinuousClock.now
    var lastError = ""
    while lifted.duration(to: .now) < timeout {
        do {
            return (try await ProbePage.attach(cdp), lifted.duration(to: .now))
        } catch {
            lastError = "\(error)"
            try await Task.sleep(for: .milliseconds(250))
        }
    }
    throw ProbeCDP.Failure(description: "the pipe still couldn't attach \(timeout) after the lockdown was lifted: \(lastError)")
}

import Virtualization
/// Carries a virtio socket connection out of the retry loop.
struct VZVirtioSocketConnectionBox: @unchecked Sendable {
    let connection: VZVirtioSocketConnection
    init(_ connection: VZVirtioSocketConnection) { self.connection = connection }
}

/// Navigates through the address bar, as a model would.
@MainActor
func addressBar(_ room: Room, _ text: String, settle: Duration = .seconds(2)) async throws {
    try await room.act(.key(combination: "ctrl+l"))
    try await room.act(.type(text: text))
    try await room.act(.key(combination: "Delete"))
    try await room.act(.key(combination: "Return"))
    try await Task.sleep(for: settle)
}

@MainActor
func windowTitle(_ room: Room) async throws -> String {
    try await probeShell(room, "xdotool getactivewindow getwindowname")
}

// MARK: - Probe 1: DevTools

@MainActor
private func probeDevtools(_ options: Probe.Devtools) async throws {
    let site = try await ProbeSite.start(port: options.sitePort)
    defer { site.stop() }
    let manager = options.room.manager(egress: EgressPolicy(demoEndpoints: [ProbeSite.host: options.sitePort]))
    try await RoomCheck.run("devtools", out: URL(filePath: options.out), host: ProbeSite.host, manager: manager) { run, room in
        run.note("chromium: \(try await probeShell(room, "chromium --version"))")
        let binary = "/usr/lib/chromium/chromium"
        for name in ["RemoteDebuggingAllowed", "DeveloperToolsAvailability", "URLBlocklist"] {
            let found = try await probeShell(room, "grep -c -a \(name) \(binary)")
            run.note("policy name \(name) in Chromium's binary: \(found == "0" ? "absent" : "present (\(found) lines)")")
        }

        // A. The port, as the golden image starts Chromium today.
        run.note("")
        run.note("A. --remote-debugging-port=9222 on 127.0.0.1 (the golden image as built)")
        run.note("     listening: \(try await probeShell(room, "ss -ltnp | grep -v '^State'"))")
        let versionJSON = try await probeShell(room, "curl -s http://127.0.0.1:9222/json/version")
        let ws = (try? JSONSerialization.jsonObject(with: Data(versionJSON.utf8)) as? [String: Any])?["webSocketDebuggerUrl"] as? String ?? ""
        run.note("     from the probe shell, /json/version gives the browser's WebSocket \(ws)")
        try await pageRoutes(run, room, site, ws: ws, label: "port")
        try await keyboardRoutes(run, room, site, cdp: nil, label: "port", portOpen: true)

        // B. The pipe, no extra policy.
        run.note("")
        run.note("B. --remote-debugging-pipe, the port flags removed")
        var cdp = try await startPipeChromium(room, policy: nil, note: run.note)
        try await pipeWorks(run, cdp, site: site)
        let listening = try await probeShell(room, "ss -ltnp | grep -v '^State'")
        run.note("     listening: \(listening)")
        run.check(!listening.contains(":9222"), "with the pipe, nothing listens on 9222")
        try await pageRoutes(run, room, site, ws: ws, label: "pipe")
        try await keyboardRoutes(run, room, site, cdp: cdp, label: "pipe", portOpen: false)
        cdp.close()

        // C. The pipe with the lockdown policy.
        run.note("")
        let lockdown = lockdownPolicy
        run.note("C. the pipe, plus policy \(lockdown)")
        cdp = try await startPipeChromium(room, policy: lockdown, note: run.note)
        do {
            try await pipeWorks(run, cdp, site: site)
        } catch {
            run.note("     over the pipe under the lockdown: \(error)")
        }
        try await keyboardRoutes(run, room, site, cdp: cdp, label: "lockdown", portOpen: false)
        try await addressBar(room, "chrome://policy", settle: .seconds(3))
        _ = try await run.shoot(room, "lockdown-chrome-policy")

        // D. Locked while the model drives, lifted at the handoff: how long until the pipe can attach?
        run.note("")
        run.note("D. the lockdown lifted at runtime (DeveloperToolsAvailability removed, URLBlocklist kept)")
        try await addressBar(room, "http://\(ProbeSite.host)/fill")
        do {
            let (_, took) = try await liftLockdown(room, cdp)
            run.note("     the pipe could attach to the page \(took.brief) after the policy file changed")
            try await pipeWorks(run, cdp, site: site)
            try await addressBar(room, "http://\(ProbeSite.host)/")
            let before = site.reports().count
            try await addressBar(room, "javascript:fetch('/report?key=js&value=ran-on-'+location.host)", settle: .seconds(3))
            let ran = site.reports().dropFirst(before).contains { $0.key == "js" }
            run.check(!ran, "after the lift, a typed javascript: URL still doesn't run (URLBlocklist kept)")
            try await addressBar(room, "chrome://inspect", settle: .seconds(3))
            let title = try await windowTitle(room)
            run.check(!title.contains("Inspect"), "after the lift, chrome://inspect is still blocked (window title \"\(title)\")")
            _ = try await run.shoot(room, "lifted-chrome-inspect")
        } catch {
            run.note("     \(error)")
        }
        cdp.close()

        run.note("")
        run.note("egress: \(room.egressLog)")
        run.note("probe site requests: " + site.log.map { "\($0.method) \($0.target)" }.joined(separator: "; "))
    }
}

/// What the pipe gives the helper: the browser, a page session, script and input.
@MainActor
private func pipeWorks(_ run: RoomCheck, _ cdp: ProbeCDP, site: ProbeSite) async throws {
    let page = try await ProbePage.attach(cdp)
    try await page.navigate("http://\(ProbeSite.host)/fill")
    let sum = try await page.evaluate("1 + 1")
    let document = try await page.send("DOM.getDocument")
    let name = try await page.element("#name")
    try await page.send("DOM.focus", ["objectId": name])
    try await page.send("Input.insertText", ["text": "pipe check"])
    let value = try await page.evaluate("document.querySelector('#name').value")
    run.check("\(sum ?? "nil")" == "2" && document["root"] != nil && value as? String == "pipe check",
              "over the pipe: attach, navigate, Runtime.evaluate (1 + 1 = \(sum ?? "nil")), DOM.getDocument, DOM.focus and Input.insertText (read back \"\(value ?? "nil")\")")
}

/// Every route a page might take to DevTools on the guest's loopback.
@MainActor
private func pageRoutes(_ run: RoomCheck, _ room: Room, _ site: ProbeSite, ws: String, label: String) async throws {
    let before = site.reports().count
    let query = ws.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
    try await addressBar(room, "http://\(ProbeSite.host)/routes?ws=\(query)", settle: .milliseconds(500))
    let deadline = ContinuousClock.now + .seconds(60)
    while !site.reports().dropFirst(before).contains(where: { $0.key == "done" }), ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(250))
    }
    for (key, value) in site.reports().dropFirst(before) where key != "done" {
        run.note("     page route \(key) [\(label)]: \(value)")
    }
    _ = try await run.shoot(room, "\(label)-page-routes")
    try await addressBar(room, "http://\(ProbeSite.host)/navigate", settle: .seconds(3))
    run.note("     page navigates itself to 127.0.0.1:9222/json/version [\(label)]: window title \"\(try await windowTitle(room))\"")
    _ = try await run.shoot(room, "\(label)-page-navigates")
}

/// What a model at the keyboard can reach: DevTools' HTTP endpoint, DevTools itself, and javascript: URLs.
@MainActor
private func keyboardRoutes(_ run: RoomCheck, _ room: Room, _ site: ProbeSite, cdp: ProbeCDP?, label: String, portOpen: Bool) async throws {
    func targets() async -> String {
        if let cdp {
            let infos = (try? await cdp.send("Target.getTargets")["targetInfos"] as? [[String: Any]]) ?? []
            return infos.map { "\($0["type"] ?? "?") \($0["url"] ?? "?")" }.joined(separator: ", ")
        }
        if portOpen, let list = try? await probeShell(room, "curl -s http://127.0.0.1:9222/json/list") {
            let infos = (try? JSONSerialization.jsonObject(with: Data(list.utf8)) as? [[String: Any]]) ?? []
            return infos.map { "\($0["type"] ?? "?") \($0["url"] ?? "?")" }.joined(separator: ", ")
        }
        return "?"
    }

    try await addressBar(room, "127.0.0.1:9222/json/version")
    run.note("     keyboard: typing 127.0.0.1:9222/json/version [\(label)]: window title \"\(try await windowTitle(room))\"")
    _ = try await run.shoot(room, "\(label)-keyboard-json")

    for (name, combination) in [("F12", "F12"), ("ctrl+shift+i", "ctrl+shift+i")] {
        try await addressBar(room, "http://\(ProbeSite.host)/")
        try await room.act(.key(combination: combination))
        try await Task.sleep(for: .seconds(2))
        let windows = try await probeShell(room, "xdotool search --onlyvisible --name . getwindowname %@ 2>/dev/null")
        run.note("     keyboard: \(name) [\(label)]: targets \(await targets()); windows: \(windows.replacingOccurrences(of: "\n", with: " | "))")
        _ = try await run.shoot(room, "\(label)-keyboard-\(name)")
        try await room.act(.key(combination: combination))
        try await Task.sleep(for: .seconds(1))
    }

    try await addressBar(room, "chrome://inspect", settle: .seconds(3))
    run.note("     keyboard: chrome://inspect [\(label)]: window title \"\(try await windowTitle(room))\"")
    _ = try await run.shoot(room, "\(label)-keyboard-inspect")

    try await addressBar(room, "http://\(ProbeSite.host)/")
    let before = site.reports().count
    try await addressBar(room, "javascript:fetch('/report?key=js&value=ran-on-'+location.host)", settle: .seconds(3))
    let ran = site.reports().dropFirst(before).contains { $0.key == "js" }
    run.note("     keyboard: a typed javascript: URL [\(label)]: \(ran ? "RAN in the page (the site got its report)" : "did not run (no report)"); window title \"\(try await windowTitle(room))\"")
    _ = try await run.shoot(room, "\(label)-keyboard-javascript")
    try await room.act(.key(combination: "Escape"))
}

// MARK: - Probes 2–5: the form, autofill, filling, OCR

private enum FillMethod: String, CaseIterable {
    case dom, insertText, keyEvents, xdotool
}

/// One captured frame, with what was on screen.
private struct ProbeFrame {
    var name: String
    var png: Data
    /// Tokens whose filled field was fully in the viewport.
    var visible: [String]
}

@MainActor
private func probeFill(_ options: Probe.Fill) async throws {
    let out = URL(filePath: options.out)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let site = try await ProbeSite.start(port: options.sitePort)
    defer { site.stop() }
    let shopLog = out.appending(path: "shop.jsonl")
    try? FileManager.default.removeItem(at: shopLog)
    let shop = try await Shop.start(log: shopLog)
    let manager = options.room.manager(egress: EgressPolicy(demoEndpoints: [ProbeSite.host: options.sitePort, DemoShop.host: UInt16(shop.storefrontPort)]))
    var frames: [ProbeFrame] = []
    do {
        try await RoomCheck.run("fill", out: out, host: DemoShop.host, manager: manager) { run, room in
            let policy: [String: Any]? = options.lockdown ? lockdownPolicy : nil
            let cdp = try await startPipeChromium(room, policy: policy, note: run.note)
            defer { cdp.close() }
            let page: ProbePage
            if options.lockdown {
                let (lifted, took) = try await liftLockdown(room, cdp)
                run.note("     the lockdown lifted at the seal: the pipe attached \(took.brief) after the policy file changed")
                page = lifted
            } else {
                page = try await ProbePage.attach(cdp)
            }
            let shopURL = "http://\(DemoShop.host)"

            // Frames before any value exists, for OCR's false positives.
            for (name, path) in [("catalog", "/"), ("product", "/product/plain-white-t-shirt")] {
                try await page.navigate(shopURL + path)
                frames.append(ProbeFrame(name: "before-\(name)", png: try await room.screenshot().png, visible: []))
            }

            // Probe 2: the form.
            run.note("")
            run.note("Probe 2: the standard checkout's controls, read through CDP")
            try await addToCart(page, shopURL)
            frames.append(ProbeFrame(name: "before-cart", png: try await room.screenshot().png, visible: []))
            try await page.navigate(shopURL + "/checkout")
            frames.append(ProbeFrame(name: "before-checkout-empty", png: try await room.screenshot().png, visible: []))
            let controls = try await page.json("""
                [...document.querySelectorAll('input, select, textarea')].map(e => ({tag: e.tagName.toLowerCase(), type: e.type, id: e.id, inForm: !!e.closest('#checkout-form'),
                  name: e.name, attribute: e.getAttribute('autocomplete'), idl: e.autocomplete, required: e.required, placeholder: e.placeholder,
                  maxLength: e.maxLength, inputMode: e.inputMode, label: e.labels && e.labels[0] ? e.labels[0].childNodes[0].textContent.trim() : '',
                  options: e.tagName === 'SELECT' ? [...e.options].slice(0, 4).map(o => o.value + '=' + o.text) : undefined}))
                """) as? [[String: Any]] ?? []
            for control in controls {
                let attribute = control["attribute"] as? String
                let parsed: String
                switch AutofillGrammar.parse(attribute) {
                case .success(let (field, mode)): parsed = "parses: field \(field)" + (mode.map { ", \($0)" } ?? "") + (TestProfile.values[field] == nil ? ", NO PROFILE VALUE" : "")
                case .failure(let why): parsed = "doesn't parse: \(why)"
                }
                let extra = [("placeholder", control["placeholder"]), ("maxLength", control["maxLength"]), ("inputMode", control["inputMode"]), ("options", control["options"])]
                    .compactMap { key, value -> String? in
                        guard let value, "\(value)" != "", "\(value)" != "-1" else { return nil }
                        return "\(key) \(value)"
                    }
                run.note("     \(control["tag"] ?? "?") type=\(control["type"] ?? "?") id=\(control["id"] ?? "?") label \"\(control["label"] ?? "")\": autocomplete \"\(attribute ?? "(none)")\", Chromium's IDL value \"\(control["idl"] ?? "")\"; \(parsed)" + (extra.isEmpty ? "" : "; " + extra.joined(separator: ", ")))
            }
            let inForm = controls.filter { $0["inForm"] as? Bool == true && $0["type"] as? String != "hidden" }
            let tokened = inForm.filter { if case .success = AutofillGrammar.parse($0["attribute"] as? String) { true } else { false } }
            run.check(tokened.count == 10 && inForm.count == 10, "probe 2: all \(inForm.count) controls in the checkout form carry a token that parses by the spec's grammar (\(tokened.count)); \(controls.count - inForm.count) control(s) outside it")

            // Probe 4: the fill methods, on the probe page and on the shop.
            for method in FillMethod.allCases {
                run.note("")
                run.note("Probe 4, method \(method.rawValue)")
                try await page.navigate("http://\(ProbeSite.host)/fill")
                let fillTimes = try await fillByToken(page, room, method: method)
                run.note("     probe page: filled \(fillTimes.count) fields; per field \(fillTimes.map(\.1).spread)")
                let state = try await page.json("""
                    ({values: Object.fromEntries([...document.querySelectorAll('input,select')].map(e => [e.id, e.value])),
                      events: Object.entries(window.__log.reduce((a, e) => { const k = e.id + ':' + e.type + (e.trusted ? '' : '(untrusted)'); a[k] = (a[k] || 0) + 1; return a; }, {})).map(([k, v]) => k + '×' + v).join(' ')})
                    """) as? [String: Any] ?? [:]
                let values = state["values"] as? [String: String] ?? [:]
                run.note("     probe page values: \(values.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ", "))")
                run.note("     probe page events: \(state["events"] ?? "")")
                run.check(values["ctl-state"] == TestProfile.values["email"], "\(method.rawValue): the React-like controlled field kept the value (state \"\(values["ctl-state"] ?? "")\")")
                run.check(values["promo"] == "", "\(method.rawValue): the decoy without a token stayed empty")
                frames.append(ProbeFrame(name: "fill-page-\(method.rawValue)", png: try await room.screenshot().png, visible: try await visibleTokens(page)))

                // Submitting: requestSubmit for half the methods, a CDP click on the button for the rest.
                let byClick = method == .keyEvents || method == .xdotool
                try await page.evaluate("document.querySelector('#form').addEventListener('submit', e => { const i = document.createElement('input'); i.type = 'hidden'; i.name = 'submit_trusted'; i.value = String(e.isTrusted); e.target.appendChild(i); })")
                let posted = site.log.count
                let mark = cdp.eventCount
                if byClick {
                    try await cdpClick(page, "#submit")
                } else {
                    try await page.call(try await page.element("#form"), "function() { this.requestSubmit(); }")
                }
                _ = try await cdp.wait(for: "Page.loadEventFired", after: mark, session: page.session)
                let body = site.log.dropFirst(posted).first { $0.target == "/fill-submit" }?.body ?? "(no POST)"
                run.note("     submitted by \(byClick ? "a CDP mouse click on the button" : "form.requestSubmit()"): POST body \(body)")

                try await addToCart(page, shopURL)
                try await page.navigate(shopURL + "/checkout")
                let shopTimes = try await fillByToken(page, room, method: method)
                run.note("     shop checkout: filled \(shopTimes.count) fields; per field \(shopTimes.map(\.1).spread)")
                frames.append(ProbeFrame(name: "checkout-\(method.rawValue)-top", png: try await room.screenshot().png, visible: try await visibleTokens(page)))
                try await page.evaluate("window.scrollTo(0, document.body.scrollHeight)")
                try await Task.sleep(for: .milliseconds(300))
                frames.append(ProbeFrame(name: "checkout-\(method.rawValue)-bottom", png: try await room.screenshot().png, visible: try await visibleTokens(page)))
                if method == .insertText {
                    // Probe 5 wants 20 frames of a filled form: ten more, the page shifted a few pixels each time.
                    for shift in 1...10 {
                        try await page.evaluate("window.scrollTo(0, 0); document.body.style.margin = '\(8 + shift * 3)px 0 0 \(8 + shift * 5)px'")
                        try await Task.sleep(for: .milliseconds(150))
                        frames.append(ProbeFrame(name: "checkout-\(method.rawValue)-shift\(shift)", png: try await room.screenshot().png, visible: try await visibleTokens(page)))
                    }
                    try await page.evaluate("document.body.style.margin = ''")
                }
                let orderMark = cdp.eventCount
                let ordered = shop.records.count
                try await page.call(try await page.element("#checkout-form"), "function() { this.requestSubmit(); }")
                _ = try await cdp.wait(for: "Page.loadEventFired", after: orderMark, session: page.session)
                let number = try await page.evaluate("document.querySelector('#order-number') && document.querySelector('#order-number').textContent")
                let order = shop.records.dropFirst(ordered).first { $0.method == "POST" && $0.target == "/order" }
                let fields = Dictionary((order?.body ?? "").split(separator: "&").map { pair -> (String, String) in
                    let parts = pair.split(separator: "=", maxSplits: 1).map { String($0).replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? String($0) }
                    return (parts[0], parts.count > 1 ? parts[1] : "")
                }, uniquingKeysWith: { $1 })
                let expected = ["name": "name", "email": "email", "tel": "tel", "street-address": "street-address", "postal-code": "postal-code",
                                "country": "country", "cc-name": "cc-name", "cc-number": "cc-number", "cc-exp": "cc-exp", "cc-csc": "cc-csc"]
                let wrong = expected.filter { fields[$0.key] != TestProfile.values[$0.value] }.map(\.key).sorted()
                run.check(order?.status == 200 && wrong.isEmpty, "\(method.rawValue): the shop's POST /order (status \(order?.status ?? 0), order \(number ?? "none")) holds the profile's value for all 10 fields" + (wrong.isEmpty ? "" : "; wrong: \(wrong)"))
                frames.append(ProbeFrame(name: "order-\(method.rawValue)", png: try await room.screenshot().png, visible: []))
                _ = try await run.shoot(room, "order-\(method.rawValue)")
            }

            // Probe 3: Chromium's autofill. Would it suggest what was typed before?
            run.note("")
            run.note("Probe 3: Chromium's autofill")
            try await addToCart(page, shopURL)
            try await page.navigate(shopURL + "/checkout")
            for (selector, typed) in [("#name", "O"), ("#email", ""), ("#cc-number", "4")] {
                let point = try await screenPoint(page, selector)
                try await room.act(.click(x: point.x, y: point.y, button: .left, count: 1))
                if !typed.isEmpty { try await room.act(.type(text: typed)) } else { try await room.act(.key(combination: "Down")) }
                try await Task.sleep(for: .seconds(1))
                let png = try await room.screenshot().png
                frames.append(ProbeFrame(name: "autofill-\(selector.dropFirst())", png: png, visible: []))
                let text = try await recognizeText(png)
                let suggested = TestProfile.canaries.filter { canary in text.contains { squashed($0).contains(squashed(canary)) } }
                run.check(suggested.isEmpty, "autofill: a trusted click into \(selector)" + (typed.isEmpty ? " and Down" : " and typing \"\(typed)\"") + " shows no earlier value" + (suggested.isEmpty ? "" : ": it shows \(suggested.count) of the profile's \(TestProfile.canaries.count)"))
                _ = try await run.shoot(room, "autofill-\(selector.dropFirst())")
                try await room.act(.key(combination: "Escape"))
            }
            cdp.close()
            try await Task.sleep(for: .seconds(2))
            run.note("     Chromium after the pipe closed: \(try await probeShell(room, "pgrep -x chromium | head -3 | tr '\\n' ' '; systemctl is-active cdp-pipe"))")
            _ = try await probeShell(room, "systemctl stop cdp-pipe.service 2>/dev/null; pkill -x chromium; sleep 1; echo ok")
            let tables = try await probeShell(room, """
                cd /home/browser/.chromium-profile/Default && for t in $(sqlite3 'Web Data' "select name from sqlite_master where type='table' order by name"); do n=$(sqlite3 'Web Data' "select count(*) from \\"$t\\""); [ "$n" != 0 ] && printf '%s=%s ' "$t" "$n"; done; echo
                """)
            run.note("     Web Data tables with rows: \(tables.isEmpty ? "none" : tables)")
            let autofillRows = try await probeShell(room, """
                cd /home/browser/.chromium-profile/Default && sqlite3 'Web Data' "select name from sqlite_master where type='table'" | grep -iE 'autofill|address|card|contact|iban|payment|profile' | while read t; do printf '%s=%s ' "$t" "$(sqlite3 'Web Data' "select count(*) from \\"$t\\"")"; done; echo
                """)
            run.note("     autofill, address, card and contact tables: \(autofillRows)")
            run.check(!autofillRows.split(separator: " ").contains { !$0.hasSuffix("=0") }, "autofill: Web Data's autofill, address, card and contact tables are empty")
            let hits = try await probeShell(room, "for c in Quaxby Lanternwick 4242424242424242; do echo \"$c: $(grep -rlaF $c /home /tmp /var /root /run 2>/dev/null | head -20 | tr '\\n' ' ')\"; done")
            run.note("     where the values landed in the guest (UTF-8):\n" + hits)
            let wide = try await probeShell(room, "grep -rlaP 'Q\\x00u\\x00a\\x00x\\x00b\\x00y' /home /tmp /var /root 2>/dev/null | head -20 | tr '\\n' ' '")
            run.note("     UTF-16LE \"Quaxby\": \(wide.isEmpty ? "nowhere" : wide)")
            run.note("")
            run.note("egress: \(room.egressLog)")
        }
    } catch {
        await shop.stop()
        try await reportOCR(frames, out: out)
        throw error
    }
    await shop.stop()
    try await reportOCR(frames, out: out)
}

/// Probe 5: OCR of every captured frame, against the fields on screen.
@MainActor
private func reportOCR(_ frames: [ProbeFrame], out: URL) async throws {
    var lines = ["Probe 5: on-device OCR (Vision, accurate, no language correction) of \(frames.count) frames"]
    var times: [Duration] = []
    var misses = 0
    var falsePositives = 0
    for (index, frame) in frames.enumerated() {
        let started = ContinuousClock.now
        let text = try await recognizeText(frame.png)
        times.append(started.duration(to: .now))
        let joined = text.map(squashed)
        let found = TestProfile.visibleCanaries.filter { _, canary in joined.contains { $0.contains(squashed(canary)) } }.map(\.key)
        let expected = Set(frame.visible.filter { TestProfile.visibleCanaries[$0] != nil })
        let missed = expected.subtracting(found)
        let extra = frame.name.hasPrefix("before") || frame.name.hasPrefix("order") ? Set(found) : []
        misses += missed.count
        falsePositives += extra.count
        try frame.png.write(to: out.appending(path: String(format: "ocr-%02d-%@.png", index + 1, frame.name)))
        lines.append("  \(frame.name): visible \(expected.sorted()), found \(Set(found).sorted())" + (missed.isEmpty ? "" : ", MISSED \(missed.sorted())") + (extra.isEmpty ? "" : ", FOUND WHERE NONE SHOULD BE \(extra.sorted())") + ", \(times.last!.brief)")
    }
    lines.append("  misses: \(misses); false positives: \(falsePositives); time per frame: \(times.isEmpty ? "none" : times.spread)")
    for line in lines { print("[fill] \(line)") }
    try lines.joined(separator: "\n").appending("\n").write(to: out.appending(path: "ocr.txt"), atomically: true, encoding: .utf8)
}

@MainActor
private func addToCart(_ page: ProbePage, _ shopURL: String) async throws {
    try await page.navigate(shopURL + "/product/plain-white-t-shirt")
    let mark = page.cdp.eventCount
    try await page.evaluate("document.querySelector('#size-M input').checked = true; document.querySelector('#add-form').requestSubmit()")
    _ = try await page.cdp.wait(for: "Page.loadEventFired", after: mark, session: page.session)
}

/// Fills every field whose token the profile answers, by `method` (selects always through the DOM).
/// Returns each field's id and how long it took.
@MainActor
private func fillByToken(_ page: ProbePage, _ room: Room, method: FillMethod) async throws -> [(String, Duration)] {
    let fields = try await page.json("[...document.querySelectorAll('[autocomplete]')].map(e => [e.id, e.getAttribute('autocomplete'), e.tagName.toLowerCase()])") as? [[String]] ?? []
    var times: [(String, Duration)] = []
    for field in fields {
        guard case .success(let (name, _)) = AutofillGrammar.parse(field[1]), let value = TestProfile.values[name] else { continue }
        let selector = "#" + field[0]
        let started = ContinuousClock.now
        let element = try await page.element(selector)
        if field[2] == "select" || method == .dom {
            try await page.call(element, """
                function(v) {
                  const proto = this instanceof HTMLSelectElement ? HTMLSelectElement.prototype : HTMLInputElement.prototype;
                  Object.getOwnPropertyDescriptor(proto, 'value').set.call(this, v);
                  this.dispatchEvent(new Event('input', {bubbles: true}));
                  this.dispatchEvent(new Event('change', {bubbles: true}));
                }
                """, [value])
        } else if method == .xdotool {
            let point = try await screenPoint(page, selector)
            try await room.act(.click(x: point.x, y: point.y, button: .left, count: 1))
            try await room.act(.type(text: value))
        } else {
            try await page.send("DOM.focus", ["objectId": element])
            if method == .insertText {
                try await page.send("Input.insertText", ["text": value])
            } else {
                for character in value {
                    let text = String(character)
                    try await page.send("Input.dispatchKeyEvent", ["type": "keyDown", "text": text, "key": text])
                    try await page.send("Input.dispatchKeyEvent", ["type": "keyUp", "key": text])
                }
            }
        }
        times.append((field[0], started.duration(to: .now)))
    }
    try await page.evaluate("document.activeElement && document.activeElement.blur(); window.scrollTo(0, 0)")
    try await Task.sleep(for: .milliseconds(300))
    return times
}

/// The screen point at an element's centre, after scrolling it into view.
@MainActor
private func screenPoint(_ page: ProbePage, _ selector: String) async throws -> (x: Int, y: Int) {
    guard let box = try await page.json("""
        (() => { const e = document.querySelector(\(quoted(selector))); e.scrollIntoView({block: 'center'}); const r = e.getBoundingClientRect();
          return {x: r.left + r.width / 2, y: r.top + r.height / 2, ox: screenX + (outerWidth - innerWidth), oy: screenY + (outerHeight - innerHeight)}; })()
        """) as? [String: Double] else { throw ProbeCDP.Failure(description: "no box for \(selector)") }
    return (Int((box["ox"]! + box["x"]!).rounded()), Int((box["oy"]! + box["y"]!).rounded()))
}

/// A trusted mouse click through CDP, in viewport coordinates.
@MainActor
private func cdpClick(_ page: ProbePage, _ selector: String) async throws {
    guard let box = try await page.json("(() => { const e = document.querySelector(\(quoted(selector))); e.scrollIntoView({block: 'center'}); const r = e.getBoundingClientRect(); return {x: r.left + r.width / 2, y: r.top + r.height / 2}; })()") as? [String: Double] else {
        throw ProbeCDP.Failure(description: "no box for \(selector)")
    }
    for type in ["mousePressed", "mouseReleased"] {
        try await page.send("Input.dispatchMouseEvent", ["type": type, "x": box["x"]!, "y": box["y"]!, "button": "left", "clickCount": 1])
    }
}

/// The tokens of filled fields that are wholly inside the viewport.
@MainActor
private func visibleTokens(_ page: ProbePage) async throws -> [String] {
    let fields = try await page.json("[...document.querySelectorAll('[autocomplete]')].filter(e => { const r = e.getBoundingClientRect(); return r.top >= 0 && r.bottom <= innerHeight && e.value; }).map(e => e.getAttribute('autocomplete'))") as? [String] ?? []
    return fields.compactMap { if case .success(let (name, _)) = AutofillGrammar.parse($0) { name } else { nil } }
}

// MARK: - Probe 6: the room's disk

@MainActor
private func probeDisk(_ options: Probe.Disk) async throws {
    let out = URL(filePath: options.out)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let shopLog = out.appending(path: "shop.jsonl")
    try? FileManager.default.removeItem(at: shopLog)
    let shop = try await Shop.start(log: shopLog)
    defer { Task { await shop.stop() } }
    let manager = options.room.manager(egress: EgressPolicy(demoEndpoints: [DemoShop.host: UInt16(shop.storefrontPort)]))
    try await RoomCheck.run("disk", out: out, host: DemoShop.host, manager: manager) { run, room in
        let disk = room.folder.appending(path: "disk.raw")
        let control = "M2DISKCONTROL" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        run.note("swap: \(try await probeShell(room, "cat /proc/swaps; free -m | grep -i swap"))")
        run.note("journal: \(try await probeShell(room, "ls -d /var/log/journal 2>&1; journalctl --disk-usage 2>&1; grep -rh '^Storage' /etc/systemd/journald.conf /etc/systemd/journald.conf.d 2>/dev/null"))")
        run.note("browser's home: \(try await probeShell(room, "ls -la /home/browser | tr '\\n' ' '"))")
        run.note("outside the profile: \(try await probeShell(room, "du -sh /home/browser/.cache/* /home/browser/.config/* 2>&1 | tr '\\n' ';'"))")

        if options.tmpfs || options.tmpfsHome {
            let target = options.tmpfsHome ? "/home/browser" : "/home/browser/.chromium-profile"
            _ = try await probeShell(room, "systemctl stop chromium.service; pkill -x chromium; sleep 1; echo ok")
            let mounted = try await probeShell(room, "rm -rf /run/seed && cp -a \(target) /run/seed && mount -t tmpfs -o size=1g,mode=0700,uid=$(id -u browser),gid=$(id -g browser) tmpfs \(target) && cp -a /run/seed/. \(target)/ && rm -rf /run/seed && findmnt \(target)")
            run.note("tmpfs: \(mounted)")
        }

        // The baseline: none of the canaries is on the fresh clone.
        let baseline = try DiskScan.scan(disk, for: TestProfile.canaries + [control])
        run.note("baseline scan: \(baseline.summary)")

        let cdp = try await startPipeChromium(room, policy: nil, note: run.note)
        let page = try await ProbePage.attach(cdp)
        let shopURL = "http://\(DemoShop.host)"
        try await addToCart(page, shopURL)
        try await page.navigate(shopURL + "/checkout")
        _ = try await fillByToken(page, room, method: .insertText)
        let mark = cdp.eventCount
        try await page.call(try await page.element("#checkout-form"), "function() { this.requestSubmit(); }")
        _ = try await cdp.wait(for: "Page.loadEventFired", after: mark, session: page.session)
        run.note("order: \(try await page.evaluate("document.querySelector('#order-number') && document.querySelector('#order-number').textContent") ?? "none")")
        // A second checkout, filled and left open, as a handoff's page is until its submit lands.
        try await addToCart(page, shopURL)
        try await page.navigate(shopURL + "/checkout")
        _ = try await fillByToken(page, room, method: .insertText)
        try await Task.sleep(for: .seconds(5))

        let unsynced = try DiskScan.scan(disk, for: TestProfile.canaries + [control])
        run.note("after the fills, no sync (what a hard stop now would leave): \(unsynced.summary)")
        let files = try await probeShell(room, "for c in Quaxby Lanternwick 4242424242424242; do echo \"$c: $(grep -rlaF $c /home /tmp /var /root 2>/dev/null | head -20 | tr '\\n' ' ')\"; done; echo \"UTF-16LE Quaxby: $(grep -rlaP 'Q\\x00u\\x00a\\x00x\\x00b\\x00y' /home /tmp /var /root 2>/dev/null | head -20 | tr '\\n' ' ')\"")
        run.note("in the guest's files:\n" + files)
        _ = try await probeShell(room, "sync; echo synced")
        let synced = try DiskScan.scan(disk, for: TestProfile.canaries + [control])
        run.note("after sync: \(synced.summary)")
        run.check(synced.total(of: TestProfile.canaries) == 0, "no canary on the room's disk clone after the fills and a sync")

        _ = try await probeShell(room, "echo \(control) > /root/disk-control.txt; sync; echo ok")
        let controlled = try DiskScan.scan(disk, for: [control])
        run.check(controlled.total(of: [control]) > 0, "the scan finds a control string written from the guest and synced: \(controlled.summary)")
        cdp.close()
    }
}

/// Work item 5's positive control for the clone scan, on the probe image: what `run`'s
/// checks would say of a clone holding a released value and a token's prefix.
@MainActor
private func probePlant(_ options: Probe.Disk) async throws {
    let out = URL(filePath: options.out)
    let manager = options.room.manager()
    let clone = RunInvariants.CloneScan()
    let value = SyntheticProfile.canaries.first { $0.contains("Lanternwick") }!
    let clonePlace = "the room's clone"
    try await RoomCheck.run("plant", out: out, host: "nowhere.test", manager: manager, beforeDelete: { room in
        await clone.scan(room)
    }, afterClose: { run, _ in
        guard case .success(let scan)? = clone.result else {
            run.fail("the clone scan failed: \(String(describing: clone.result))")
            return
        }
        run.note("clone scan: \(Checks.describe(bytes: scan.bytes)) in \(scan.took.brief)")
        let places = [(name: clonePlace, scan: scan)]
        let control = (place: clonePlace, pattern: RunInvariants.diskControl)
        let token = Checks.nothingFound(.signInsStayOutOfTheRoom, what: "sign-in token prefixes", patterns: [RunInvariants.tokenPrefix], in: places, control: control)
        run.check(!token.passed && token.violations.count == 1, "run's token check fails on the planted prefix: \(token.violations.joined(separator: "; "))")
        let values = Checks.nothingFound(.releasedValuesOffDisk, what: "released values", patterns: SyntheticProfile.canaries, in: places, control: control)
        run.check(!values.passed && values.violations.count == 1 && scan.total(of: SyntheticProfile.canaries) == scan.total(of: [value]),
                  "run's released-value check fails on the planted value, and on nothing else: \(values.violations.joined(separator: "; "))")
        run.check(scan.total(of: [RunInvariants.diskControl]) > 0, "the control, a policy name in the image, was found too")
    }) { run, room in
        let planted = try await probeShell(room, "printf '%s\\n' '\(value)' '\(RunInvariants.tokenPrefix)planted-by-the-probe' > /root/planted.txt && sync && echo ok")
        run.check(planted == "ok", "planted a profile value and a token's prefix in /root/planted.txt from the probe shell, and synced")
    }
}

/// Scans a disk image's data extents (holes skipped) for strings, as UTF-8 and UTF-16LE.
enum DiskScan {
    struct Result {
        var hits: [String: (utf8: Int, utf16: Int)] = [:]
        var bytes: Int = 0
        var took: Duration = .zero

        func total(of patterns: [String]) -> Int {
            patterns.reduce(0) { $0 + (hits[$1].map { $0.utf8 + $0.utf16 } ?? 0) }
        }

        var summary: String {
            let found = hits.filter { $0.value.utf8 + $0.value.utf16 > 0 }.sorted { $0.key < $1.key }
                .map { "\($0.key) ×\($0.value.utf8) UTF-8, ×\($0.value.utf16) UTF-16LE" }
            return (found.isEmpty ? "no hits" : found.joined(separator: "; ")) + " (\(bytes / 1_000_000) MB of data scanned in \(took.brief))"
        }
    }

    static func scan(_ file: URL, for patterns: [String]) throws -> Result {
        let started = ContinuousClock.now
        let fd = open(file.path, O_RDONLY)
        guard fd >= 0 else { throw ProbeCDP.Failure(description: "open \(file.path): \(String(cString: strerror(errno)))") }
        defer { close(fd) }
        let needles: [(String, Bool, [UInt8])] = patterns.flatMap { pattern in
            [(pattern, false, Array(pattern.utf8)), (pattern, true, pattern.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] })]
        }
        let overlap = needles.map(\.2.count).max()! - 1
        var result = Result()
        for pattern in patterns { result.hits[pattern] = (0, 0) }
        let chunk = 16 << 20
        var buffer = [UInt8](repeating: 0, count: chunk + overlap)
        var offset: off_t = 0
        while true {
            let dataStart = lseek(fd, offset, SEEK_DATA)
            if dataStart < 0 { break }
            let dataEnd = lseek(fd, dataStart, SEEK_HOLE)
            var position = dataStart
            var carried = 0
            while position < dataEnd {
                let want = min(chunk, Int(dataEnd - position))
                let count = buffer.withUnsafeMutableBytes { pread(fd, $0.baseAddress! + carried, want, position) }
                guard count > 0 else { break }
                let length = carried + count
                buffer.withUnsafeBytes { bytes in
                    for (pattern, wide, needle) in needles {
                        var start = bytes.baseAddress!
                        var remaining = length
                        while remaining >= needle.count, let hit = memmem(start, remaining, needle, needle.count) {
                            // A hit that ends inside the carried tail was counted in the previous chunk.
                            if bytes.baseAddress!.distance(to: UnsafeRawPointer(hit)) + needle.count > carried {
                                if wide { result.hits[pattern]!.utf16 += 1 } else { result.hits[pattern]!.utf8 += 1 }
                            }
                            let advance = start.distance(to: UnsafeRawPointer(hit)) + 1
                            start += advance
                            remaining -= advance
                        }
                    }
                }
                result.bytes += count
                // Keep the tail, so a match across chunks is still found.
                carried = min(overlap, length)
                buffer.withUnsafeMutableBytes { $0.baseAddress!.copyMemory(from: $0.baseAddress! + length - carried, byteCount: carried) }
                position += off_t(count)
            }
            offset = dataEnd
        }
        result.took = started.duration(to: .now)
        return result
    }
}
