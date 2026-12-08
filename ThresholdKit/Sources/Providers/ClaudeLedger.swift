import Foundation
import Synchronization

/// Every Claude request milestone 5 makes, in one file (decision 5: about 400 in all, in
/// stopping passes): the eval's answers and checks, and the runs' steps. Each line is one
/// request, written when it ends, whatever happened, and holds no text: the time, the pass,
/// what asked, the step, the plan's windows, and whether it drew on extra usage. A pass's cap
/// is checked against it before each request.
public final class ClaudeLedger: Sendable {
    public struct Entry: Codable, Sendable, Equatable {
        public var time: Date
        /// The pass's folder name.
        public var pass: String
        /// What asked: "brief", "judgment", "done reason", "L2", "run step".
        public var kind: String
        public var step: Int
        public var fiveHour: Double?
        public var sevenDay: Double?
        public var rateLimitSeen: Bool
        public var overage: Bool
        public var failure: String?

        public init(time: Date = Date(), pass: String, kind: String, step: Int, fiveHour: Double? = nil, sevenDay: Double? = nil,
                    rateLimitSeen: Bool, overage: Bool, failure: String? = nil) {
            self.time = time
            self.pass = pass
            self.kind = kind
            self.step = step
            self.fiveHour = fiveHour
            self.sevenDay = sevenDay
            self.rateLimitSeen = rateLimitSeen
            self.overage = overage
            self.failure = failure
        }

        public init(_ record: ClaudeStepRecord, pass: String, kind: String) {
            self.init(pass: pass, kind: kind, step: record.step, fiveHour: record.fiveHour, sevenDay: record.sevenDay,
                      rateLimitSeen: record.rateLimitSeen, overage: record.overage, failure: record.failure)
        }
    }

    public let url: URL
    private let lock = Mutex<Void>(())

    /// The ledger at `url`, made empty if it isn't there.
    public init(url: URL) throws {
        self.url = url
        if !FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: url)
        }
    }

    /// Every entry, read from the file each time, so another process's count too.
    public var entries: [Entry] {
        lock.withLock { _ in
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return ((try? String(contentsOf: url, encoding: .utf8)) ?? "").split(whereSeparator: \.isNewline)
                .compactMap { try? decoder.decode(Entry.self, from: Data($0.utf8)) }
        }
    }

    public var used: Int { entries.count }

    public func append(_ entry: Entry) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        var line = try encoder.encode(entry)
        line.append(0x0A)
        try lock.withLock { _ in
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
        }
    }

    /// Why the next request mustn't go after `record`, or nil: it drew on extra usage, had no
    /// rate-limit event (so it can't say whether it did), or shows the five-hour window at 90%
    /// or more.
    public static func stop(after record: ClaudeStepRecord) -> String? {
        if record.overage { return "step \(record.step) drew on extra usage" }
        if !record.rateLimitSeen { return "step \(record.step) had no rate-limit event, so it can't say whether it drew on extra usage" }
        if let fiveHour = record.fiveHour, fiveHour >= 0.9 { return "step \(record.step) shows the five-hour window at \(Int((100 * fiveHour).rounded()))%" }
        return nil
    }
}

/// One pass's share of the ledger: checked before each request, and each request entered.
public final class ClaudeBudget: Sendable {
    /// The milestone's requests in all (decision 5), until the pre-registration holds it.
    public static let milestoneCap = 400

    public let ledger: ClaudeLedger
    public let pass: String
    /// The most this pass may ask; nil for no cap of its own.
    public let cap: Int?
    public let milestoneCap: Int
    private let asked = Mutex<[ClaudeLedger.Entry]>([])

    /// Refuses a pass whose cap the ledger can't cover.
    public init(ledger: ClaudeLedger, pass: String, cap: Int?, milestoneCap: Int = ClaudeBudget.milestoneCap) throws {
        self.ledger = ledger
        self.pass = pass
        self.cap = cap
        self.milestoneCap = milestoneCap
        let left = milestoneCap - ledger.used
        if let cap, cap > left { throw ClaudeBudgetError.notEnough(asked: cap, left: max(0, left)) }
        if let why = Self.stop(ledger.entries, asked: [], cap: cap, needing: 1, milestoneCap: milestoneCap) { throw ClaudeBudgetError.stopped(why) }
    }

    /// This pass's requests so far.
    public var requests: Int { asked.withLock { $0.count } }

    /// Why the next `needing` requests mustn't go, or nil: an item that takes two asks for room
    /// for both, so it isn't cut off between them.
    public func stop(needing: Int = 1) -> String? {
        Self.stop(ledger.entries, asked: asked.withLock { $0 }, cap: cap, needing: needing, milestoneCap: milestoneCap)
    }

    /// Enters a request that was made.
    public func enter(_ entry: ClaudeLedger.Entry) throws {
        asked.withLock { $0.append(entry) }
        try ledger.append(entry)
    }

    static func stop(_ entries: [ClaudeLedger.Entry], asked: [ClaudeLedger.Entry], cap: Int?, needing: Int, now: Date = Date(), milestoneCap: Int) -> String? {
        if let drew = entries.last(where: \.overage) {
            return "a request of \(drew.pass) drew on extra usage: nothing more goes without the person's yes"
        }
        if let last = asked.last, !last.rateLimitSeen {
            return "step \(last.step) had no rate-limit event, so it can't say whether it drew on extra usage"
        }
        if let latest = entries.last, let fiveHour = latest.fiveHour, fiveHour >= 0.9, now.timeIntervalSince(latest.time) < 5 * 3600 {
            return "the five-hour window was at \(Int((100 * fiveHour).rounded()))% at the last request"
        }
        if entries.count + needing > milestoneCap { return "the milestone's \(milestoneCap) Claude requests can't cover the next \(needing)" }
        if let cap, asked.count + needing > cap { return "this pass's cap of \(cap) requests can't cover the next \(needing)" }
        return nil
    }
}

public enum ClaudeBudgetError: Error, Equatable, CustomStringConvertible {
    case notEnough(asked: Int, left: Int)
    case stopped(String)

    public var description: String {
        switch self {
        case .notEnough(let asked, let left): "the pass's cap is \(asked) Claude requests, and the milestone's ledger has \(left) left: nothing was sent"
        case .stopped(let why): "stopped before the next Claude request: \(why)"
        }
    }
}
