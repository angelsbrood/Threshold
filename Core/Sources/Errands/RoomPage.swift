import CleanRoom
import Foundation
import Mask

/// The real page in the room, over the browser's DevTools line. It holds only what's real.
@MainActor
public final class RoomPage: SitePage {
    /// Something of ours or the browser's went wrong. Its words stay home.
    public struct Failure: Error, CustomStringConvertible {
        public var description: String
    }

    /// How long a page may take to come to rest.
    static let patience: Duration = .seconds(30)
    private let session: DevToolsSession
    private let tab: String
    private let target: String
    private let frame: String
    private var gate: Gate!
    private var dialogs: Task<Void, Never>?
    /// The world the latest page was read in, gone with that page.
    private var world: Int?
    /// Whether anything was done to the page since it last came to rest.
    private var hasMoved = true
    /// How many pages there were before the errand's first.
    private var firstEntry = 0
    /// Whether this is a decoy, in a tab of its own beside the errand's.
    private var isBeside = false

    /// Opens `address` in the room's one tab, with everything it sends held first. `log` gets a line of JSON for each request.
    public static func open(_ session: DevToolsSession, address: String, madeUp: @escaping @Sendable (String) -> [String], log: @escaping @MainActor (Data) -> Void) async throws -> RoomPage {
        guard let tab = try await session.targets().first(where: { $0.type == "page" }) else { throw Failure(description: "the room's browser has no tab") }
        let started = ContinuousClock.now
        var attached: String?
        while attached == nil {
            do { attached = try await session.attach(to: tab.id, timeout: .seconds(10)) } catch DevToolsError.protocolError(_, _, "Not allowed") where started.duration(to: .now) < patience {
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        let target = attached!
        let page = try await RoomPage.ready(session, tab: tab.id, target: target)
        try await session.send("Page.bringToFront", session: target)
        page.gate = try await Gate(session, target: target, site: Gate.origin(of: address), madeUp: madeUp) { passing in
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            encoder.dateEncodingStrategy = .iso8601
            if let line = try? encoder.encode(passing) { log(line) }
        }
        try await page.go(to: address)
        page.firstEntry = try await page.entries().current
        return page
    }

    private static func ready(_ session: DevToolsSession, tab: String, target: String) async throws -> RoomPage {
        for domain in ["Page.enable", "Runtime.enable"] { try await session.send(domain, session: target) }
        try await session.send("Page.addScriptToEvaluateOnNewDocument", ["source": .string(PageScript.withoutSideDoors)], session: target)
        guard let frame = try await session.send("Page.getFrameTree", session: target)["frameTree"]?["frame"]?["id"]?.string else { throw Failure(description: "the page has no main frame") }
        return RoomPage(session, tab: tab, target: target, frame: frame)
    }

    private init(_ session: DevToolsSession, tab: String, target: String, frame: String) {
        self.session = session
        self.tab = tab
        self.target = target
        self.frame = frame
        let events = session.events()
        dialogs = Task {
            // A window of the page's own stops everything until it's answered.
            for await event in events where event.method == "Page.javascriptDialogOpening" {
                // A yes to "Are you sure?" sends nothing by itself: whatever follows waits at the gate.
                _ = try? await session.send("Page.handleJavaScriptDialog", ["accept": .bool(event.params["type"]?.string != "prompt")], session: target)
            }
        }
    }

    /// Lets go of the page, but keeps the browser's line open for the next. A decoy's tab is closed.
    public func leave() async {
        dialogs?.cancel()
        if isBeside { _ = try? await session.send("Target.closeTarget", ["targetId": .string(tab)]) } else { gate.close() }
    }

    /// Where the thing with this id stands on the page last read: for a walk that knows a demo site's pages by their ids.
    public func place(ofID id: String, isStart: Bool = false) async throws -> Int {
        let script = "threshold.places.findIndex(e => [e.id, e.closest?.('label')?.id].some(i => i && (\(isStart) ? i.startsWith(\(PageScript.quoted(id))) : i === \(PageScript.quoted(id)))))"
        guard let place = try await evaluate(script).int, place >= 0 else { throw Failure(description: "nothing on the page has the id \(id)") }
        return place
    }

    /// Goes to `address` as the address bar would.
    public func go(to address: String) async throws {
        gate.clear(decoy: isBeside ? address : nil)
        hasMoved = true
        if let error = try await session.send("Page.navigate", ["url": .string(address)], session: target)["errorText"]?.string, gate.heldBack == nil { throw Failure(description: "the page didn't open: \(error)") }
        try await rest()
        if let held = gate.heldBack { throw held }
    }

    // MARK: - SitePage

    public func read() async throws -> Page {
        try await rest()
        // Something may have been held back only after the deed was over.
        if let held = gate.heldBack { gate.forget(); throw held }
        let read = try await evaluate(PageScript.read)
        guard let lines = read["lines"]?.array else { throw Failure(description: "the page couldn't be read") }
        return Page(title: read["title"]?.string ?? "", lines: try lines.map(Self.line))
    }

    public func act(_ deed: Deed, mayLeave: MayLeave?) async throws {
        if isBeside, case .press(let place) = deed {
            // A decoy is only looked at: its links are opened, and nothing else of it is pressed.
            guard let address = try await evaluate(PageScript.address(place)).string else { throw HeldBack(.declined) }
            return try await go(to: address)
        }
        gate.clear(mayLeave)
        hasMoved = true
        switch deed {
        case .press(let place): try await press(place)
        case .choose(let place):
            if try await evaluate(PageScript.choose(place)).bool != true { try await press(place) }
        case .write(let words, let place):
            switch try await evaluate(PageScript.ready(place, for: words)).string {
            case "type": try await session.send("Input.insertText", ["text": .string(words)], session: target)
            case "set": break
            case "shape": throw Snag.wrongShape
            default: throw Snag.gone
            }
        case .back:
            let (all, current) = try await entries()
            guard current > firstEntry else { throw Snag.first }
            try await session.send("Page.navigateToHistoryEntry", ["entryId": .int(all[current - 1])], session: target)
        }
        try await rest()
        // Said once. What's held back later is found by the next look.
        if let held = gate.heldBack { gate.forget(); throw held }
    }

    public func beside(place: Int) async throws -> (any SitePage)? {
        guard let address = try await evaluate(PageScript.address(place)).string, let tab = try await session.send("Target.createTarget", ["url": "about:blank", "background": true])["targetId"]?.string else { return nil }
        let decoy = try await RoomPage.ready(session, tab: tab, target: try await session.attach(to: tab, timeout: .seconds(10)))
        (decoy.gate, decoy.isBeside) = (gate, true)
        try await decoy.go(to: address)
        return decoy
    }

    public func picture(of shown: Page, around place: Int) async throws -> Data {
        guard let shapes = Drawing.Shapes(try await evaluate(PageScript.shapes(around: place))), let picture = Drawing.png(shapes, words: shown) else { throw Failure(description: "the page couldn't be drawn") }
        return picture
    }

    private func press(_ place: Int) async throws {
        guard let at = try await evaluate(PageScript.point(place)).array?.compactMap(Self.number), at.count == 2 else { throw Snag.gone }
        for (type, buttons) in [("mouseMoved", 0), ("mousePressed", 1), ("mouseReleased", 0)] {
            var event: [String: JSONValue] = ["type": .string(type), "x": .double(at[0]), "y": .double(at[1]), "buttons": .int(buttons)]
            if type != "mouseMoved" { event["button"] = "left"; event["clickCount"] = 1 }
            try await session.send("Input.dispatchMouseEvent", .object(event), session: target)
        }
    }

    /// The tab's pages by their entries, and which of them stands now.
    private func entries() async throws -> (all: [Int], current: Int) {
        let history = try await session.send("Page.getNavigationHistory", session: target)
        return (history["entries"]?.array?.compactMap { $0["id"]?.int } ?? [], history["currentIndex"]?.int ?? 0)
    }

    /// Waits until the page is loaded, nothing it could still change by is under way, and nothing on it has changed for
    /// a moment. One that never holds still, as a clock doesn't, is taken as it is after three seconds without a request.
    private func rest() async throws {
        var started = ContinuousClock.now, busy = started
        if !hasMoved, !gate.isBusy, !gate.isAsking, let state = try? await evaluate("threshold.rest()"), state["ready"]?.bool == true, state["quiet"].flatMap(Self.number) ?? 0 > 150 { return }
        defer { hasMoved = false }
        while true {
            try await Task.sleep(for: .milliseconds(25))
            let state = gate.isAsking ? nil : try? await evaluate("threshold.rest()")
            // Home's time and the person's isn't the site's. The page may have been asked just before that began, and answers only after it.
            if gate.isAsking || gate.asked > started { (started, busy) = (.now, .now); continue }
            if gate.isBusy || state?["ready"]?.bool != true { busy = .now }
            let calm = busy.duration(to: .now), quiet = state?["quiet"].flatMap(Self.number) ?? 0
            if calm > .milliseconds(150), quiet > 150 || calm > .seconds(3) { return }
            if started.duration(to: .now) > Self.patience { throw Snag.slow }
        }
    }

    // MARK: - The page's side

    /// Runs `script` in Threshold's own world of the page that stands now.
    private func evaluate(_ script: String) async throws -> JSONValue {
        guard let made = try await session.send("Page.createIsolatedWorld", ["frameId": .string(frame), "worldName": .string(PageScript.world)], session: target)["executionContextId"]?.int else { throw Failure(description: "the page has no world for Threshold") }
        if made != world {
            _ = try await run(PageScript.shared, in: made)
            world = made
        }
        return try await run(script, in: made)
    }

    private func run(_ script: String, in world: Int) async throws -> JSONValue {
        let result = try await session.send("Runtime.evaluate", ["expression": .string(script), "contextId": .int(world), "returnByValue": true], session: target)
        if let exception = result["exceptionDetails"] { throw Failure(description: "a script of Threshold's threw: \(exception["exception"]?["description"]?.string ?? "?")") }
        return result["result"]?["value"] ?? nil
    }

    private static func line(_ read: JSONValue) throws -> Line {
        guard let kind = read["kind"]?.string.flatMap(Line.Kind.init), let place = read["place"]?.int else { throw Failure(description: "a line of the page couldn't be read") }
        return Line(kind, read["words"]?.string ?? "", question: read["question"]?.string, group: read["group"]?.int, holds: read["holds"]?.string, isOn: read["isOn"]?.bool,
                    place: place, asks: read["asks"]?.array?.compactMap(\.string) ?? [])
    }

    nonisolated static func number(_ value: JSONValue) -> Double? {
        switch value {
        case .int(let number): Double(number)
        case .double(let number): number
        default: nil
        }
    }
}
