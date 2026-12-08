import Foundation
import Local
import Providers
import Stats

/// oMLX's multi-token prediction lines (milestone 5, item 5): how many drafted tokens Inkling
/// accepts, per request. oMLX logs no request id with them (the field is always `[-]`), so a
/// request is matched as probes 4 and 1 found: its window's lines grouped by `MTP[uid]`, and the
/// uid whose MTP tokens plus parked standard tokens equal the answer's output tokens + 1. Only
/// the two line forms are read; any other line of the log is passed over and never kept.
public enum MTPLog {
    public struct Line: Sendable, Equatable {
        public enum Kind: Sendable, Equatable {
            /// An MTP segment ended (`finish=`): its tokens, its cycles, and the drafts accepted of
            /// those proposed.
            case finish(reason: String, tokens: Int, cycles: Int, accepted: Int, proposed: Int)
            /// MTP handed decoding to the standard path for this many tokens before trying again.
            case parked(tokens: Int)
        }

        public var time: Date
        public var uid: Int
        public var kind: Kind

        public init(time: Date, uid: Int, kind: Kind) {
            self.time = time
            self.uid = uid
            self.kind = kind
        }
    }

    /// A request's MTP, from its uid's lines.
    public struct Match: Sendable, Codable, Equatable {
        public var uid: Int
        /// Tokens decoded under MTP, and by the standard path while parked.
        public var mtpTokens: Int
        public var parkedTokens: Int
        public var cycles: Int
        public var accepted: Int
        public var proposed: Int

        /// Drafts accepted of those proposed.
        public var acceptance: Double? { proposed == 0 ? nil : Double(accepted) / Double(proposed) }
        /// Tokens per MTP cycle: one the model decodes, and those of its drafts it accepts.
        public var acceptedLength: Double? { cycles == 0 ? nil : Double(mtpTokens) / Double(cycles) }
        /// The share of the answer's tokens decoded under MTP.
        public var coverage: Double { Double(mtpTokens) / Double(max(1, mtpTokens + parkedTokens)) }
    }

    // A line's time, its uid, and one of the two forms: everything else on the line is left unread.
    nonisolated(unsafe) static let form = /^(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}),(\d{3}) - .* - MTP\[(\d+)\] (?:finish=([\w-]+) tokens=(\d+) cycles=(\d+) tok\/cycle=[\d.]+ accept=(\d+)\/(\d+)|parked for (\d+) standard tokens)/

    /// The MTP lines in `text`, their times read in `timeZone` (oMLX logs local time).
    public static func parse(_ text: String, timeZone: TimeZone = .current) -> [Line] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        var lines: [Line] = []
        for raw in text.split(whereSeparator: \.isNewline) where raw.contains("MTP[") {
            guard let match = try? form.prefixMatch(in: raw), let second = formatter.date(from: String(match.1)),
                  let milliseconds = Int(match.2), let uid = Int(match.3) else { continue }
            let time = second.addingTimeInterval(Double(milliseconds) / 1000)
            if let reason = match.4, let tokens = match.5.flatMap({ Int($0) }), let cycles = match.6.flatMap({ Int($0) }),
               let accepted = match.7.flatMap({ Int($0) }), let proposed = match.8.flatMap({ Int($0) }) {
                lines.append(Line(time: time, uid: uid, kind: .finish(reason: String(reason), tokens: tokens, cycles: cycles, accepted: accepted, proposed: proposed)))
            } else if let parked = match.9.flatMap({ Int($0) }) {
                lines.append(Line(time: time, uid: uid, kind: .parked(tokens: parked)))
            }
        }
        return lines
    }

    /// The request's MTP: the one uid among the lines from a second before it started to two
    /// after it ended whose tokens add up to `outputTokens` + 1. Nil when none does, or more than one.
    public static func match(start: Date, seconds: Double, outputTokens: Int, lines: [Line]) -> Match? {
        var byUID: [Int: Match] = [:]
        for line in window(start: start, seconds: seconds, lines) {
            var match = byUID[line.uid] ?? Match(uid: line.uid, mtpTokens: 0, parkedTokens: 0, cycles: 0, accepted: 0, proposed: 0)
            switch line.kind {
            case .finish(_, let tokens, let cycles, let accepted, let proposed):
                match.mtpTokens += tokens
                match.cycles += cycles
                match.accepted += accepted
                match.proposed += proposed
            case .parked(let tokens):
                match.parkedTokens += tokens
            }
            byUID[line.uid] = match
        }
        let fits = byUID.values.filter { $0.mtpTokens + $0.parkedTokens == outputTokens + 1 }
        return fits.count == 1 ? fits[0] : nil
    }

    /// The lines from a second before a request started to two after it ended.
    static func window(start: Date, seconds: Double, _ lines: [Line]) -> [Line] {
        let window = start.addingTimeInterval(-1)...start.addingTimeInterval(seconds + 2)
        return lines.filter { window.contains($0.time) }
    }

    /// When a second request joins, oMLX ends the first one's MTP segment as a late-join
    /// handoff and decodes the two together on the standard path, and those tokens are in no
    /// MTP line: neither request's lines add up.
    static let handoff = "late-join-handoff"

    /// One of Inkling's requests, and its MTP when matched: a line of `mtp.jsonl`.
    public struct Request: Sendable, Codable, Equatable {
        public var time: Date
        public var model: String?
        public var outputTokens: Int
        public var seconds: Double
        public var match: Match?
        /// Unmatched, with a late-join handoff in its window: it overlapped another request.
        public var overlapped: Bool

        public init(time: Date, model: String?, outputTokens: Int, seconds: Double, match: Match?, overlapped: Bool = false) {
            self.time = time
            self.model = model
            self.outputTokens = outputTokens
            self.seconds = seconds
            self.match = match
            self.overlapped = overlapped
        }
    }

    /// The wire's chat completions answered with output (only an answer has a count), each
    /// matched to its MTP lines.
    public static func requests(_ records: [LocalWire.Record], lines: [Line]) -> [Request] {
        records.filter { $0.path.hasSuffix("/chat/completions") && ($0.outputTokens ?? 0) > 0 }.map { record in
            let found = match(start: record.time, seconds: record.seconds, outputTokens: record.outputTokens!, lines: lines)
            let overlapped = found == nil && window(start: record.time, seconds: record.seconds, lines).contains {
                if case .finish(handoff, _, _, _, _) = $0.kind { true } else { false }
            }
            return Request(time: record.time, model: record.model, outputTokens: record.outputTokens!, seconds: record.seconds, match: found,
                           overlapped: overlapped)
        }
    }

    /// The report: how many matched, then over the matched ones, acceptance pooled and per
    /// request, tokens per cycle, coverage, and output tokens per second end to end.
    public static func report(_ requests: [Request]) -> [String] {
        guard !requests.isEmpty else { return ["no request of Inkling's with output in the wire's log"] }
        let matched = requests.compactMap(\.match)
        var lines = ["Inkling's requests with output: \(requests.count); matched to MTP lines: \(matched.count)"]
        let overlapped = requests.filter(\.overlapped)
        if !overlapped.isEmpty {
            lines.append("  overlapped another request, so oMLX handed MTP off and the tokens decoded together are in no line: "
                         + overlapped.map { "\($0.time.formatted(.iso8601)) (\($0.outputTokens) tokens)" }.joined(separator: ", "))
        }
        let unmatched = requests.filter { $0.match == nil && !$0.overlapped }
        if !unmatched.isEmpty {
            lines.append("  unmatched (no uid's tokens add up to the output's + 1, or more than one does): "
                         + unmatched.map { "\($0.time.formatted(.iso8601)) (\($0.outputTokens) tokens)" }.joined(separator: ", "))
        }
        guard !matched.isEmpty else { return lines }
        let accepted = matched.reduce(0) { $0 + $1.accepted }, proposed = matched.reduce(0) { $0 + $1.proposed }
        let tokens = matched.reduce(0) { $0 + $1.mtpTokens }, cycles = matched.reduce(0) { $0 + $1.cycles }
        let output = matched.reduce(0) { $0 + $1.mtpTokens + $1.parkedTokens }
        func median(_ values: [Double]) -> Double {
            let sorted = values.sorted()
            return sorted.count % 2 == 1 ? sorted[sorted.count / 2] : (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2
        }
        let perRequest = matched.compactMap(\.acceptance)
        lines.append(String(format: "acceptance: %d of %d drafts (%@); per request, median %@", accepted, proposed,
                            Stats.percent(Double(accepted) / Double(max(1, proposed))), perRequest.isEmpty ? "–" : Stats.percent(median(perRequest))))
        lines.append(String(format: "tokens per MTP cycle: %.2f (%d tokens in %d cycles)", Double(tokens) / Double(max(1, cycles)), tokens, cycles))
        lines.append("coverage: \(tokens) of \(output) tokens decoded under MTP (\(Stats.percent(Double(tokens) / Double(max(1, output))))), the rest parked on the standard path")
        let speeds = requests.filter { $0.match != nil && $0.seconds > 0 }.map { Double($0.outputTokens) / $0.seconds }
        if !speeds.isEmpty {
            lines.append(String(format: "output tokens per second, end to end (the prompt's processing included): median %.1f", median(speeds)))
        }
        return lines
    }
}
