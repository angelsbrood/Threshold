import CleanRoom
import Foundation

/// Everything the room's browser sends waits here before it leaves. A form, a link, a script's own request and
/// a picture's address all have in common that a request goes, so there's one place to look and no kind to forget.
/// What holds a made-up detail, is for another site or can't be read never leaves.
@MainActor
final class Gate {
    /// One request, as it was about to leave.
    struct Passing: Sendable, Codable, Equatable {
        var time: Date
        var method: String
        var address: String
        var body: String?
        /// The browser's kind for it: a document, a script's fetch, a picture.
        var kind: String
        /// Nil when it went.
        var heldBack: HeldBack.Why?
        /// Whether it only looked at another way than the one that's gone.
        var isDecoy: Bool?

        /// Whether it only asks for something, by its method.
        var isPlainRead: Bool { ["GET", "HEAD", "OPTIONS"].contains(method) }
    }

    private let session: DevToolsSession
    private let target: String
    private let site: String
    private let madeUp: @Sendable (String) -> [String]
    private let passed: @MainActor (Passing) -> Void
    private var listener: Task<Void, Never>?
    /// Requests under way that a page may still change by, and since when.
    private var underWay: [String: ContinuousClock.Instant] = [:]
    /// The first one held back since `clear`, but for a picture or a script from elsewhere, which a page does without.
    private(set) var heldBack: HeldBack?
    /// Asked before anything leaves, after the search. While it's thinking, or the person is, nothing at all leaves.
    private var mayLeave: MayLeave?
    private(set) var isAsking = false { didSet { asked = .now } }
    /// When that last began or ended.
    private(set) var asked = ContinuousClock.now
    /// A decoy's own address, as the site wrote it: nothing of Claude's can be in it.
    private var decoy: String?

    /// `site` is the errand's own origin, such as "http://chimewell.threshold.test".
    init(_ session: DevToolsSession, target: String, site: String, madeUp: @escaping @Sendable (String) -> [String], passed: @escaping @MainActor (Passing) -> Void) async throws {
        self.session = session
        self.target = target
        self.site = site
        self.madeUp = madeUp
        self.passed = passed
        let events = session.events()
        listener = Task { [weak self] in
            for await event in events { await self?.hear(event) }
        }
        try await session.send("Network.enable", ["maxTotalBufferSize": 0, "maxResourceBufferSize": 0], session: target)
        try await session.send("Network.setBypassServiceWorker", ["bypass": true], session: target)
        // To the whole browser, so a page of its own that a press opens is held too.
        try await session.send("Fetch.enable", ["patterns": .array([["urlPattern": "*", "requestStage": "Request"]])])
    }

    func close() { listener?.cancel() }
    func clear(_ mayLeave: MayLeave? = nil, decoy: String? = nil) { (heldBack, self.mayLeave, self.decoy) = (nil, mayLeave, decoy) }

    /// Forgets what was held back, but goes on asking.
    func forget() { heldBack = nil }

    /// Whether the page still waits for something. One that never ends, as a site's own listening line, stops counting.
    var isBusy: Bool { underWay.values.contains { $0.duration(to: .now) < .seconds(8) } }

    private func hear(_ event: DevToolsSession.Event) async {
        switch event.method {
        case "Fetch.requestPaused": await decide(event.params)
        case "Network.requestWillBeSent" where event.session == target:
            if let id = event.params["requestId"]?.string, ["Document", "XHR", "Fetch", "Script", "Stylesheet"].contains(event.params["type"]?.string) { underWay[id] = .now }
        case "Network.loadingFinished" where event.session == target, "Network.loadingFailed" where event.session == target:
            if let id = event.params["requestId"]?.string { underWay[id] = nil }
        default: break
        }
    }

    private func decide(_ params: JSONValue) async {
        guard let id = params["requestId"]?.string else { return }
        // The browser adds a page's cookies only later, so they're asked for.
        let cookies = try? await session.send("Network.getCookies", ["urls": .array([params["request"]?["url"] ?? ""])], session: target, timeout: .seconds(10))["cookies"]?.array?.compactMap { $0["value"]?.string }
        var passing = Self.passing(params, cookies: cookies ?? [], site: site, madeUp: madeUp)
        if let decoy, passing.address == decoy, passing.isPlainRead {
            passing.isDecoy = true
            if passing.heldBack == .madeUp { passing.heldBack = nil }
        }
        if passing.heldBack == nil, let mayLeave, Self.origin(of: passing.address) == site {
            isAsking = true
            if await !mayLeave(passing.isPlainRead) { passing.heldBack = .declined }
            isAsking = false
        }
        if let why = passing.heldBack, heldBack == nil, !(why == .elsewhere && passing.isPlainRead && passing.kind != "Document") { heldBack = HeldBack(why) }
        passed(passing)
        if passing.heldBack == nil {
            if let its = params["networkId"]?.string, underWay[its] != nil { underWay[its] = .now }
            _ = try? await session.send("Fetch.continueRequest", ["requestId": .string(id)], timeout: .seconds(10))
        } else {
            _ = try? await session.send("Fetch.failRequest", ["requestId": .string(id), "errorReason": "Aborted"], timeout: .seconds(10))
        }
    }

    nonisolated static func passing(_ params: JSONValue, cookies: [String] = [], site: String, madeUp: (String) -> [String]) -> Passing {
        let request = params["request"], address = (request?["url"]?.string ?? "") + (request?["urlFragment"]?.string ?? ""), body = body(of: request)
        var passing = Passing(time: Date(), method: request?["method"]?.string ?? "", address: address, body: body.words, kind: params["resourceType"]?.string ?? "")
        // The page's own words for a picture or a letterform, which goes nowhere.
        let isWithin = ["data:", "blob:", "about:"].contains { address.hasPrefix($0) }
        if !isWithin, origin(of: address) != site { passing.heldBack = .elsewhere }
        else if !body.isWhole { passing.heldBack = .unreadable }
        if !isWithin, !madeUp(([address, body.words].compactMap(\.self) + (request?["headers"]?.object?.values.compactMap(\.string) ?? []) + cookies).joined(separator: "\n")).isEmpty { passing.heldBack = .madeUp }
        return passing
    }

    /// What a request carries, and whether that's all of it: a file's part or a body too long to be told isn't.
    private nonisolated static func body(of request: JSONValue?) -> (words: String?, isWhole: Bool) {
        if let parts = request?["postDataEntries"]?.array, !parts.isEmpty {
            let data = parts.map { $0["bytes"]?.string.flatMap { Data(base64Encoded: $0) } }
            return (String(decoding: Data(data.compactMap(\.self).joined()), as: UTF8.self), !data.contains(nil))
        }
        if let words = request?["postData"]?.string { return (words, true) }
        return (nil, request?["hasPostData"]?.bool != true)
    }

    nonisolated static func origin(of address: String) -> String {
        guard let parts = URLComponents(string: address), let scheme = parts.scheme, let host = parts.host else { return "" }
        return "\(scheme)://\(host.lowercased())" + (parts.port.map { ":\($0)" } ?? "")
    }
}
