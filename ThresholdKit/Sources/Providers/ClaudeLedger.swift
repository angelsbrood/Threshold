import Foundation
import Synchronization

/// Every Claude request milestone 5 makes, in one file (decision 5: about 400 in all, in
/// stopping passes): the eval's answers and checks, and the runs' steps. Each line is one
/// request, written when it ends, whatever happened, and holds no text: the time, the pass,
/// what asked, the step, the plan's windows, and whether it drew on extra usage. A pass's cap
/// is checked against it before each request.
///
/// From milestone 7 (A2) a line also says its milestone and its seat, so a milestone's budget
/// counts its own lines alone. The lines before carry neither, and read as they were written.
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
        /// The milestone whose budget the request counts against (milestone 7 on); nil before.
        public var milestone: Int?
        /// The seat the request was for: orchestration, planning or execution (milestone 7 on).
        public var seat: String?

        public init(time: Date = Date(), pass: String, kind: String, step: Int, fiveHour: Double? = nil, sevenDay: Double? = nil,
                    rateLimitSeen: Bool, overage: Bool, failure: String? = nil, milestone: Int? = nil, seat: String? = nil) {
            self.time = time
            self.pass = pass
            self.kind = kind
            self.step = step
            self.fiveHour = fiveHour
            self.sevenDay = sevenDay
            self.rateLimitSeen = rateLimitSeen
            self.overage = overage
            self.failure = failure
            self.milestone = milestone
            self.seat = seat
        }

        public init(_ record: ClaudeStepRecord, pass: String, kind: String, seat: Seat? = nil) {
            self.init(pass: pass, kind: kind, step: record.step, fiveHour: record.fiveHour, sevenDay: record.sevenDay,
                      rateLimitSeen: record.rateLimitSeen, overage: record.overage, failure: record.failure, seat: seat?.rawValue)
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
    public var entries: [Entry] { (read() ?? []).compactMap(\.self) }

    /// Every line, nil for one that can't be read; nil when the file can't be.
    private func read() -> [Entry?]? {
        lock.withLock { _ in
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return (try? String(contentsOf: url, encoding: .utf8))?.split(whereSeparator: \.isNewline)
                .map { try? decoder.decode(Entry.self, from: Data($0.utf8)) }
        }
    }

    /// How many requests `pass` has entered since `start`, or nil when the file or a line of it
    /// can't be read: only a ledger read whole says that nobody was asked (milestone 9). A line's
    /// time is in whole seconds, so one entered within `start`'s own second counts.
    public func requests(of pass: String, since start: Date) -> Int? {
        guard let lines = read(), !lines.contains(nil) else { return nil }
        let second = Date(timeIntervalSince1970: start.timeIntervalSince1970.rounded(.down))
        return lines.compactMap(\.self).filter { $0.pass == pass && $0.time >= second }.count
    }

    public var used: Int { entries.count }

    /// The requests counted against `milestone`'s budget; every line when it's nil.
    public func used(milestone: Int?) -> Int {
        Self.counted(entries, milestone: milestone).count
    }

    /// The requests of each seat, counted against `milestone`'s budget: the seat's name, or
    /// "unnamed" for lines that name none.
    public func bySeat(milestone: Int?) -> [String: Int] {
        Dictionary(grouping: Self.counted(entries, milestone: milestone)) { $0.seat ?? "unnamed" }.mapValues(\.count)
    }

    /// The lines a milestone's budget counts: its own, or every line when it's nil.
    static func counted(_ entries: [Entry], milestone: Int?) -> [Entry] {
        guard let milestone else { return entries }
        return entries.filter { $0.milestone == milestone }
    }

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
    /// Milestone 7's requests in all, for stage 1 and track A: about 1,100 (the person,
    /// 2026-12-10), raised to 1,250 so stage 1 runs at three scenarios a cell, about 1,150
    /// (the person, 2026-12-12).
    public static let milestone7 = (milestone: 7, cap: 1_250)
    /// Milestone 8's requests in all: 450 (the person, 2026-12-15, decision 1 of PLAN-M8).
    public static let milestone8 = (milestone: 8, cap: 450)
    /// Milestone 9's requests in all: 400 (the person, 2026-12-16, decision 1 of PLAN-M9), raised
    /// to 600 (the person, 2026-12-23) and to 2,500 (the person, 2026-12-24: "Yes, raise it"), once
    /// Claude doing the web work became what Threshold is measured on.
    public static let milestone9 = (milestone: 9, cap: 2_500)
    /// Milestone 10's requests in all: what milestone 9 left of its 2,500, about 1,500 (the person, 2026-12-28). The new core's alone:
    /// `current` stays the old core's.
    public static let milestone10 = (milestone: 10, cap: 1_500)
    /// The milestone a request is counted under unless a caller names another: the Mac app's
    /// tasks, `run` and the scenarios pass take their budgets here (milestone 8, B1), so moving
    /// to the next milestone is this one line.
    public static let current = milestone9

    public let ledger: ClaudeLedger
    public let pass: String
    /// The most this pass may ask; nil for no cap of its own.
    public let cap: Int?
    public let milestoneCap: Int
    /// The milestone whose lines `milestoneCap` counts, and which every request entered names
    /// (milestone 7 on); nil counts every line, as milestones 5 and 6 did.
    public let milestone: Int?
    private let asked = Mutex<[ClaudeLedger.Entry]>([])

    /// Refuses a pass whose cap the ledger can't cover.
    public init(ledger: ClaudeLedger, pass: String, cap: Int?, milestoneCap: Int = ClaudeBudget.milestoneCap, milestone: Int? = nil) throws {
        self.ledger = ledger
        self.pass = pass
        self.cap = cap
        self.milestoneCap = milestoneCap
        self.milestone = milestone
        let left = milestoneCap - ledger.used(milestone: milestone)
        if let cap, cap > left { throw ClaudeBudgetError.notEnough(asked: cap, left: max(0, left)) }
        if let why = Self.stop(ledger.entries, asked: [], cap: cap, needing: 1, milestoneCap: milestoneCap, milestone: milestone) { throw ClaudeBudgetError.stopped(why) }
    }

    /// The milestone's requests so far, this pass's included.
    public var used: Int { ledger.used(milestone: milestone) }

    /// This pass's requests so far.
    public var requests: Int { asked.withLock { $0.count } }

    /// Why the next `needing` requests mustn't go, or nil: an item that takes two asks for room
    /// for both, so it isn't cut off between them.
    public func stop(needing: Int = 1) -> String? {
        Self.stop(ledger.entries, asked: asked.withLock { $0 }, cap: cap, needing: needing, milestoneCap: milestoneCap, milestone: milestone)
    }

    /// Enters a request that was made, under the budget's milestone.
    public func enter(_ entry: ClaudeLedger.Entry) throws {
        var entry = entry
        if entry.milestone == nil { entry.milestone = milestone }
        asked.withLock { $0.append(entry) }
        try ledger.append(entry)
    }

    /// Any line's extra usage stops every pass, whichever milestone's it was, and so does the
    /// five-hour window: the plan is one. The cap counts the milestone's own lines.
    static func stop(_ entries: [ClaudeLedger.Entry], asked: [ClaudeLedger.Entry], cap: Int?, needing: Int, now: Date = Date(), milestoneCap: Int,
                     milestone: Int? = nil) -> String? {
        if let drew = entries.last(where: \.overage) {
            return "a request of \(drew.pass) drew on extra usage: nothing more goes without the person's yes"
        }
        if let last = asked.last, !last.rateLimitSeen {
            return "step \(last.step) had no rate-limit event, so it can't say whether it drew on extra usage"
        }
        if let latest = entries.last, let fiveHour = latest.fiveHour, fiveHour >= 0.9, now.timeIntervalSince(latest.time) < 5 * 3600 {
            return "the five-hour window was at \(Int((100 * fiveHour).rounded()))% at the last request"
        }
        if ClaudeLedger.counted(entries, milestone: milestone).count + needing > milestoneCap {
            return "the milestone's \(milestoneCap) Claude requests can't cover the next \(needing)"
        }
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
