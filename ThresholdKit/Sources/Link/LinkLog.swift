import Foundation
import Synchronization

/// The link log, `link.jsonl`: one line for each frame (its time, session, direction, type
/// and size) and for each session's events. It never holds a body: nothing here takes one.
public final class LinkLog: Sendable {
    public enum Event: String, Codable, Sendable {
        /// A frame crossed the stream.
        case frame
        /// `HelloAck` went out.
        case opened
        /// The host sent `ErrorFrame` with `code`, and ended the stream.
        case refused
        /// The stream ended; `code` says how.
        case ended
        /// The pairing ceremony's record was committed: a phone is admitted.
        case paired
        /// The host didn't send a frame its desk queued: the wire's rules or the tripwire
        /// refused it, and `code` says which.
        case withheld
    }

    public enum Direction: String, Codable, Sendable {
        case `in`, out
    }

    public struct Entry: Codable, Sendable, Equatable {
        public var time: Date
        public var session: Int
        public var event: Event
        public var direction: Direction?
        public var type: String?
        /// The frame's size on the wire, header included.
        public var size: Int?
        public var code: String?
        /// On `opened`: the start of the peer leaf's SHA-256, which names the certificate,
        /// not the person.
        public var peer: String?
    }

    private let url: URL?
    private let state = Mutex<(entries: [Entry], nextSession: Int)>(([], 1))

    /// A log written to `url` (appended to), or kept in memory only.
    public init(url: URL?) {
        self.url = url
        if let url {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
    }

    public var entries: [Entry] {
        state.withLock { $0.entries }
    }

    /// A number for the next stream, unique in this log.
    func newSession() -> Int {
        state.withLock { state in
            defer { state.nextSession += 1 }
            return state.nextSession
        }
    }

    func frame(_ session: Int, _ direction: Direction, _ type: LinkWire.FrameType, size: Int) {
        append(Entry(time: Date(), session: session, event: .frame, direction: direction, type: "\(type)", size: size))
    }

    func frame(_ session: Int, _ direction: Direction, _ type: LinkWire.FrameType, bodySize: Int) {
        frame(session, direction, type, size: bodySize + 5)
    }

    func event(_ session: Int, _ event: Event, code: String? = nil, peer: String? = nil) {
        append(Entry(time: Date(), session: session, event: event, code: code, peer: peer))
    }

    private func append(_ entry: Entry) {
        state.withLock { state in
            state.entries.append(entry)
            guard let url else { return }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            encoder.dateEncodingStrategy = .custom { date, encoder in
                var container = encoder.singleValueContainer()
                try container.encode(date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
            }
            guard var line = try? encoder.encode(entry) else { return }
            line.append(0x0A)
            if let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: line)
            } else {
                try? line.write(to: url)
            }
        }
    }
}
