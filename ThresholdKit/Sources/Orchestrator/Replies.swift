import Foundation
import MockEndpoint

/// A counterparty's reply after a sent message (milestone 7, A7), read from the endpoint's own
/// log: that it came, and when. Its words stay in the log; the card never carries them
/// (decision 4: only that the counterparty replied, and when).
enum Replies {
    /// What a log line says of itself: its kind, its number and its time. A reply takes the next
    /// number after what came before it.
    private struct Line: Decodable {
        var kind: String
        var seq: Int
        var time: Date
    }

    /// The first reply logged after the request numbered `seq` (the send's), or nil.
    static func first(in log: URL, after seq: Int) -> Date? {
        guard let text = try? String(contentsOf: log, encoding: .utf8) else { return nil }
        return text.split(separator: "\n").lazy
            .compactMap { try? JSONLines.decoder.decode(Line.self, from: Data($0.utf8)) }
            .first { $0.kind == "reply" && $0.seq > seq }?.time
    }

    /// The first reply after `seq`, waiting up to `window` for it.
    static func wait(in log: URL, after seq: Int, window: Duration, every: Duration = .milliseconds(100)) async -> Date? {
        let deadline = ContinuousClock.now + window
        while true {
            if let reply = first(in: log, after: seq) { return reply }
            guard ContinuousClock.now < deadline, !Task.isCancelled else { return nil }
            try? await Task.sleep(for: every)
        }
    }
}
