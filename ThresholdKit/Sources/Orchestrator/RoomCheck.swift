import CleanRoom
import CoreGraphics
import Envelope
import Foundation
import ImageIO

/// The report of a run, and of what `vm door`, `shop check` and the probes check: one room,
/// a report of PASS and FAIL lines, actions and screenshots with their timings, numbered
/// PNGs, screen diffs, and egress named by the step that caused it.
@MainActor
public final class RoomCheck {
    /// Where each line goes as it's noted, tagged, such as "[run] PASS …". It prints, for
    /// threshold-dev; Threshold for macOS sends the lines to its log.
    public static var echo: (String) -> Void = { print($0) }

    /// Thrown by `run` once the report is written, when a check failed.
    public struct ChecksFailed: Error, CustomStringConvertible {
        public let failures: Int
        /// The report's lines, as written to report.txt.
        public let report: [String]

        public var description: String { "\(failures) checks failed" }
    }

    public let out: URL
    /// Printed before each line, such as "door".
    public let tag: String
    /// The host the room is expected to reach. Egress anywhere else is noted by step.
    public let host: String
    /// Other hosts the room may reach, such as `shop check --handoff`'s look-alike.
    public var alsoAllowed: [String] = []
    /// Threshold's own room behind an outline (milestone 8, C3; DESIGN-Outline, section 9, row
    /// 20): a connection its policy refused is counted and named, not failed. Chromium's own
    /// services try once the sign-in posts a password (its password leak check), and get nothing.
    public var countsRefused = false
    /// How many pages of the site's sign-in the run released values for (C3), read when the
    /// endpoint's log is checked: each posts its form after the Face ID, the sign-in's own disclosure.
    public var signInsReleased: @MainActor () -> Int = { 0 }
    /// The error that stopped the body, if one did.
    public private(set) var stoppedBy: (any Error)?
    /// How the run ended (milestone 9, C4), written beside report.txt as `ending.json` with the
    /// count of failed checks; nil, none written.
    public var ending: RunEnding?
    public private(set) var report: [String] = []
    public private(set) var failures = 0
    /// The screenshot the next `screenChange` compares against.
    public var previous: Bitmap?
    private var shots = 0
    private var screenshotTimes: [Duration] = []
    private var pngBytes: [Int] = []
    private var actTimes: [(name: String, roundTrip: Duration, guest: Int)] = []
    private var egressSeen = 0
    public let started = ContinuousClock.now

    /// Internal for the tests: a report is made by `run`.
    init(out: URL, tag: String, host: String) {
        self.out = out
        self.tag = tag
        self.host = host
    }

    /// Runs `body` in one room, then `beforeDelete` once the VM is off and before the room's
    /// clone is deleted, then `afterClose` once the room is gone, then writes report.txt with
    /// a timing summary. A thrown error is reported as a failure; any failure throws
    /// `ChecksFailed` once the report is written.
    @discardableResult
    public static func run(
        _ tag: String,
        out: URL,
        host: String,
        manager: RoomManager,
        beforeDelete: (@MainActor (Room) async -> Void)? = nil,
        afterClose: (@MainActor (RoomCheck, Room) async -> Void)? = nil,
        _ body: @MainActor (RoomCheck, Room) async throws -> Void
    ) async throws -> RoomCheck {
        try await run(tag, out: out, host: host, open: { scan, use in try await manager.withRoom(beforeDelete: scan, use) }, room: { $0 },
                      beforeDelete: beforeDelete, afterClose: afterClose, body)
    }

    /// As above, in a room from `rooms`: a clean room's, or the tests' fake's.
    @discardableResult
    public static func run(
        _ tag: String,
        out: URL,
        host: String,
        rooms: any RoomOpener,
        beforeDelete: (@MainActor (any RunRoom) async -> Void)? = nil,
        afterClose: (@MainActor (RoomCheck, any RunRoom) async -> Void)? = nil,
        _ body: @MainActor (RoomCheck, any RunRoom) async throws -> Void
    ) async throws -> RoomCheck {
        try await run(tag, out: out, host: host, open: { scan, use in try await rooms.withRunRoom(beforeDelete: scan, use) }, room: { $0 },
                      beforeDelete: beforeDelete, afterClose: afterClose, body)
    }

    private static func run<Opened>(
        _ tag: String,
        out: URL,
        host: String,
        open: @MainActor ((@MainActor (Opened) async -> Void)?, @MainActor (Opened) async throws -> Void) async throws -> Void,
        room asRunRoom: @escaping @MainActor (Opened) -> any RunRoom,
        beforeDelete: (@MainActor (Opened) async -> Void)?,
        afterClose: (@MainActor (RoomCheck, Opened) async -> Void)?,
        _ body: @MainActor (RoomCheck, Opened) async throws -> Void
    ) async throws -> RoomCheck {
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let run = RoomCheck(out: out, tag: tag, host: host)
        var opened: Opened?
        do {
            try await withoutActuallyEscaping(body) { body in
                try await open(beforeDelete) { room in
                    opened = room
                    let ready = asRunRoom(room)
                    run.note("room \(ready.id) ready in \(ready.timings.ready.brief): Chromium window \(ready.ready.window), screen \(ready.ready.width)×\(ready.ready.height)")
                    try await body(run, room)
                }
            }
        } catch {
            run.stoppedBy = error
            run.fail("stopped early: \(error is CancellationError ? "interrupted" : "\(error)")")
        }
        if let afterClose, let opened { await afterClose(run, opened) }
        try run.finish()
        return run
    }

    /// Adds the timing summary, writes report.txt, echoes the outcome, and throws
    /// `ChecksFailed` if a check failed.
    func finish() throws {
        summarize()
        try report.joined(separator: "\n").appending("\n").write(to: out.appending(path: "report.txt"), atomically: true, encoding: .utf8)
        if var ending {
            ending.failures = failures
            ending.write(to: out)
        }
        Self.echo("[\(tag)] \(failures == 0 ? "all checks passed" : "\(failures) checks failed"); screenshots and report.txt in \(out.path)")
        if failures > 0 { throw ChecksFailed(failures: failures, report: report) }
    }

    public func note(_ line: String) {
        Self.echo("[\(tag)] \(line)")
        report.append(line)
    }

    public func check(_ ok: Bool, _ what: String) {
        note((ok ? "PASS " : "FAIL ") + what)
        if !ok { failures += 1 }
    }

    public func fail(_ what: String) { check(false, what) }

    /// Performs an action and notes its round trip.
    @discardableResult
    public func act(_ room: any RunRoom, _ name: String, _ action: Door.Action) async throws -> Door.ActResult {
        let started = ContinuousClock.now
        let result = try await room.act(action)
        let took = started.duration(to: .now)
        actTimes.append((name, took, result.milliseconds))
        note("     \(name): round trip \(took.brief), \(result.milliseconds) ms in the guest")
        return result
    }

    /// Chromium focuses its about:blank tab's address bar soon after the window appears:
    /// before the first screenshot or after it, as startup's timing falls. So let it settle,
    /// then give the page the focus, and the address-bar steps always start from the same
    /// state. The click is at the screen's centre, where the pointer starts.
    public func focusThePage(_ room: any RunRoom) async throws {
        try await act(room, "settle", .wait(milliseconds: 1000))
        try await act(room, "focus-the-page", .click(x: 640, y: 400, button: .left, count: 1))
        previous = try await shoot(room, "page-focused")
    }

    /// An action on the browser's own controls: it passes when the screen changes.
    public func chromeStep(_ room: any RunRoom, _ name: String, _ action: Door.Action) async throws {
        try await act(room, name, action)
        let change = try await screenChange(room, name, region: nil)
        check(change.pixels > 0, "\(name): \(change.summary)")
    }

    /// Takes a screenshot, writes it as the next numbered PNG, and decodes it.
    public func shoot(_ room: any RunRoom, _ name: String) async throws -> Bitmap {
        let started = ContinuousClock.now
        let image = try await room.screenshot()
        screenshotTimes.append(started.duration(to: .now))
        pngBytes.append(image.png.count)
        shots += 1
        try image.png.write(to: out.appending(path: String(format: "%02d-", shots) + name + ".png"))
        let bitmap = try Bitmap(png: image.png)
        guard bitmap.width == image.width, bitmap.height == image.height else {
            throw Refusal(description: "the screenshot says \(image.width)×\(image.height) but decodes at \(bitmap.width)×\(bitmap.height)")
        }
        return bitmap
    }

    /// The screen now, compared with the last screenshot. Any egress since the last step
    /// that isn't to `host` is named with this step, so the report says what caused it.
    public func screenChange(_ room: any RunRoom, _ name: String, region: Rect?) async throws -> Bitmap.Change {
        let after = try await shoot(room, name)
        let egress = room.egressLog
        for line in egress.dropFirst(egressSeen) where !allowed(line) {
            note("     egress by the end of \(name), \(started.duration(to: .now).brief) into the run: \(line)")
        }
        egressSeen = egress.count
        defer { previous = after }
        guard let before = previous else { return Bitmap.Change(pixels: 0, box: nil, inRegion: 0) }
        return before.change(to: after, within: region)
    }

    private func allowed(_ line: String) -> Bool {
        ([host] + alsoAllowed).contains { line.contains($0) }
    }

    /// The room's egress went to `host` (and `alsoAllowed`) and nowhere else.
    public func checkEgress(_ room: any RunRoom) {
        let egress = room.egressLog
        let refusedElsewhere = countsRefused ? egress.filter { !allowed($0) && $0.hasPrefix("refused") } : []
        let elsewhere = egress.filter { !allowed($0) && !refusedElsewhere.contains($0) }
        let hosts = ([host] + alsoAllowed).joined(separator: " and ")
        check(elsewhere.isEmpty, "the room's egress was \(egress.count) connection\(egress.count == 1 ? "" : "s"), all to \(hosts)"
              + (refusedElsewhere.isEmpty ? "" : ", \(refusedElsewhere.count) refused elsewhere, counted (Threshold's room)") + (elsewhere.isEmpty ? "" : "; elsewhere: \(elsewhere)"))
        let notConnected = egress.filter { !$0.hasPrefix("connected") }
        if !notConnected.isEmpty { note("     refused or unreachable: \(notConnected)") }
    }

    private func summarize() {
        guard !screenshotTimes.isEmpty else { return }
        note("")
        note("screenshots: \(screenshotTimes.count), round trip \(screenshotTimes.spread); PNG \(pngBytes.min()! / 1024)–\(pngBytes.max()! / 1024) KiB")
        let instant = actTimes.filter { !$0.name.contains("wait") }
        if !instant.isEmpty {
            note("actions other than waits: \(instant.count), round trip \(instant.map(\.roundTrip).spread)")
            let overhead = instant.map { $0.roundTrip - .milliseconds($0.guest) }
            note("round trip less the guest's own time: \(overhead.spread)")
        }
        for (name, roundTrip, guest) in actTimes {
            note("  \(name.padding(toLength: 22, withPad: " ", startingAt: 0)) \(roundTrip.brief) (guest \(guest) ms)")
        }
    }
}

/// A rectangle in screen coordinates.
public struct Rect: CustomStringConvertible {
    public var minX: Int, minY: Int, width: Int, height: Int
    public var maxX: Int { minX + width - 1 }
    public var maxY: Int { minY + height - 1 }
    public var midX: Int { minX + width / 2 }
    public var midY: Int { minY + height / 2 }
    public var description: String { "(\(minX), \(minY))–(\(maxX), \(maxY))" }

    public init(minX: Int, minY: Int, width: Int, height: Int) {
        self.minX = minX
        self.minY = minY
        self.width = width
        self.height = height
    }
}

/// A query string as a page's script writes it with URLSearchParams: spaces as "+",
/// a real "+" as %2B. The first of a repeated name wins.
public enum QueryString {
    public static func parse(_ query: some StringProtocol) -> [String: String] {
        var fields: [String: String] = [:]
        for pair in query.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            func decode(_ part: some StringProtocol) -> String {
                let spaced = part.replacingOccurrences(of: "+", with: " ")
                return spaced.removingPercentEncoding ?? spaced
            }
            let name = decode(parts[0])
            if fields[name] == nil { fields[name] = parts.count > 1 ? decode(parts[1]) : "" }
        }
        return fields
    }
}

/// Where a page's elements are, as its script reported them: the viewport's origin on
/// the screen, and each element's centre and size as "x,y,w,h" under its id.
public struct PageLayout {
    public var originX: Int, originY: Int
    public var fields: [String: String]
    public var targets: [String: Rect]

    public init?(_ fields: [String: String]) {
        guard let ox = fields["ox"].flatMap(Int.init), let oy = fields["oy"].flatMap(Int.init) else { return nil }
        originX = ox
        originY = oy
        self.fields = fields
        targets = [:]
        for (key, value) in fields {
            let numbers = value.split(separator: ",").compactMap { Int($0) }
            guard numbers.count == 4 else { continue }
            targets[key] = Rect(minX: numbers[0] - numbers[2] / 2, minY: numbers[1] - numbers[3] / 2, width: numbers[2], height: numbers[3])
        }
    }

    public func target(_ id: String) throws -> Rect {
        guard let rect = targets[id] else { throw Refusal(description: "the page's layout has no \(id)") }
        return rect
    }
}

// MARK: - Screenshots

/// A screenshot decoded with ImageIO into RGBA bytes, top row first.
public struct Bitmap {
    public let width: Int
    public let height: Int
    public let pixels: [UInt8]

    public init(png: Data) throws {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
              CGImageSourceGetType(source) as String? == "public.png",
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw Refusal(description: "ImageIO couldn't decode the screenshot as a PNG")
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
        guard drawn else { throw Refusal(description: "couldn't draw the screenshot into a bitmap") }
        self.pixels = pixels
    }

    public struct Change {
        public var pixels: Int
        public var box: Rect?
        public var inRegion: Int

        public var summary: String {
            guard let box else { return "no pixel changed" }
            return "\(pixels) pixels changed within \(box)" + (inRegion == pixels ? "" : ", \(inRegion) in the target")
        }
    }

    /// The pixels that differ from `other`, their bounding box, and how many fall inside `region`
    /// (the whole screen when nil).
    public func change(to other: Bitmap, within region: Rect?) -> Change {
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

extension Duration {
    /// "82 ms", or "3.53 s" from a second up.
    public var brief: String {
        let milliseconds = Double(components.seconds) * 1000 + Double(components.attoseconds) / 1e15
        return milliseconds >= 1000 ? String(format: "%.2f s", milliseconds / 1000) : String(format: "%.0f ms", milliseconds)
    }
}

extension [Duration] {
    /// "min …, median …, max …"; the array mustn't be empty.
    public var spread: String {
        let sorted = sorted()
        return "min \(sorted.first!.brief), median \(sorted[sorted.count / 2].brief), max \(sorted.last!.brief)"
    }

    /// "mean …, p95 …", the 95th percentile by nearest rank; the array mustn't be empty.
    public var meanAndP95: String {
        let sorted = sorted()
        let mean = sorted.reduce(Duration.zero, +) / sorted.count
        let rank = Int((0.95 * Double(sorted.count)).rounded(.up))
        return "mean \(mean.brief), p95 \(sorted[rank - 1].brief)"
    }
}
