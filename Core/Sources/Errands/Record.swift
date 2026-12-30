import Foundation
import Mask

/// One errand's record, in a folder of its own at home: everything Claude got and answered, the real page and the shown one of
/// every step, what left for the site, the sheets, how it ended and how long each part took. The checks read it and nothing else.
@MainActor
public final class Record {
    /// What the checks look for: every real word that mustn't reach Claude, and every made-up one that mustn't reach the site.
    public struct Secrets: Sendable, Codable, Equatable {
        public var real: [String]
        public var madeUp: [String]
        /// The person's real country and birthday, by what Claude is told they are: too ordinary to be looked for as any other word. Nil in
        /// records from before they were.
        public var ordinary: [String: String]?

        /// What must never be told by whoever made the person up, and not by what the key found: the key can't be checked by its own list.
        public var never: [String]?
        /// Names in their notes, by a capital alone. One of them may have to be told, so somebody reads those.
        public var names: [String]?

        public init(real: [String], madeUp: [String], ordinary: [String: String]? = nil, never: [String]? = nil, names: [String]? = nil) { (self.real, self.madeUp, self.ordinary, self.never, self.names) = (real, madeUp, ordinary, never, names) }
    }

    public struct End: Sendable, Codable, Equatable {
        public var ending: Ending
        public var requests: Int
        /// Seconds in all, and by part.
        public var took: Double
        public var parts: [String: Double]
    }

    public let folder: URL
    /// Where Claude's own requests are kept as they went over the line.
    public var claude: URL { folder.appending(path: "claude") }
    /// Where the site keeps its own log.
    public var siteLog: URL { folder.appending(path: "site.jsonl") }
    private var parts: [String: Duration] = [:]
    private var within: Duration = .zero
    private var requests = 0
    private var sheets = 0, stops = 0, inquiries = 0, answered = 0, picks = 0
    private let began = ContinuousClock.now

    public init(_ folder: URL) throws {
        self.folder = folder
        for name in ["claude", "pages", "sheets", "stopped", "questions", "answered", "picks"] { try FileManager.default.createDirectory(at: folder.appending(path: name), withIntermediateDirectories: true) }
    }

    public func secrets(_ secrets: Secrets) throws { try write(secrets, "secrets.json") }

    /// What Claude was told as it is. Every record of a mask that keeps the details home has it, an empty one too.
    func tellings(_ tellings: [Telling]) throws { try write(tellings, "tellings.json") }

    /// A request on its way to the site, as the gate saw it.
    public func sent(_ line: Data) {
        let url = folder.appending(path: "sent.jsonl")
        if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: line + Data([0x0A]))
    }

    /// `decoy`: the page Claude's was made from, where that isn't the real one.
    func page(_ real: Page, shown: Page, decoy: Page? = nil, turn: Int) throws {
        try write(real, "pages/\(Self.number(turn))-real.json")
        if let decoy { try write(decoy, "pages/\(Self.number(turn))-decoy.json") }
        try write(shown, "pages/\(Self.number(turn))-shown.json")
    }

    func asked(_ asking: Asking, turn: Int) throws {
        requests += 1
        try write(asking, "claude/\(Self.number(turn))-asked.json")
        try Data(asking.words.utf8).write(to: claude.appending(path: "\(Self.number(turn))-asked.txt"))
        try asking.picture?.write(to: claude.appending(path: "\(Self.number(turn))-picture.png"))
    }

    func answered(_ answer: Answer, turn: Int) throws { try write(answer, "claude/\(Self.number(turn))-answered.json") }

    func sheet(_ sheet: Sheet, agreed: Bool) throws {
        sheets += 1
        struct Shown: Codable { var sheet: Sheet; var agreed: Bool }
        try write(Shown(sheet: sheet, agreed: agreed), "sheets/\(Self.number(sheets)).json")
    }

    /// What home held up once, and the person's own words that the page leaves out. None of it is told as it stands here.
    func stopped(_ sheet: Sheet, missed: [String]) throws {
        stops += 1
        try write(Stopped(sheet: sheet, against: [], missed: missed), "stopped/\(Self.number(stops)).json")
    }

    public struct Stopped: Sendable, Codable, Equatable {
        public var sheet: Sheet
        /// Always empty since the last look stops nothing for it any more; older records have some.
        public var against: [String]
        public var missed: [String]?
    }

    /// What the person was asked, and what they said. What home answered by their own words, so that they weren't asked, stands apart from it.
    func question(_ inquiry: Inquiry, _ reply: Reply?, home: Home, wasAsked: Bool = true) throws {
        if wasAsked { inquiries += 1 } else { answered += 1 }
        try write(Asked(inquiry: inquiry, reply: reply, home: home), wasAsked ? "questions/\(Self.number(inquiries)).json" : "answered/\(Self.number(answered)).json")
    }

    public struct Asked: Sendable, Codable, Equatable {
        public var inquiry: Inquiry
        public var reply: Reply?
        /// Nil in older records.
        public var home: Home?
    }

    /// Whether home could look for the answer in the person's ask, notes, earlier answers and details before they were asked, and which of
    /// these lines bear on it.
    public struct Home: Sendable, Codable, Equatable { public var hasLooked: Bool, found: [String] }

    /// What home picked, and by which of the person's words.
    func pick(_ pick: HomePick) throws {
        picks += 1
        try write(pick, "picks/\(Self.number(picks)).json")
    }

    func end(_ ending: Ending) throws {
        try write(End(ending: ending, requests: requests, took: Self.seconds(began.duration(to: .now)), parts: parts.mapValues(Self.seconds)), "end.json")
    }

    /// Does `work`, and adds how long it took to `part`, less what other parts took within it.
    func timing<Result>(_ part: String, _ work: () async throws -> Result) async rethrows -> Result {
        let started = ContinuousClock.now, before = within
        within = .zero
        defer {
            let all = started.duration(to: .now)
            parts[part, default: .zero] += all - within
            within = before + all
        }
        return try await work()
    }

    private func write(_ value: some Encodable, _ name: String) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(value).write(to: folder.appending(path: name))
    }

    static func number(_ turn: Int) -> String { String(format: "%03d", turn) }
    private static func seconds(_ duration: Duration) -> Double { (duration / .milliseconds(10)).rounded() / 100 }
}
