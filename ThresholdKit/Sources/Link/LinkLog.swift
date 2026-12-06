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

        public init(time: Date, session: Int, event: Event, direction: Direction? = nil, type: String? = nil, size: Int? = nil,
                    code: String? = nil, peer: String? = nil) {
            self.time = time
            self.session = session
            self.event = event
            self.direction = direction
            self.type = type
            self.size = size
            self.code = code
            self.peer = peer
        }
    }

    /// Threshold for macOS's link log: `~/Library/Application Support/Threshold/link/link.jsonl`.
    /// Every run's report reads it (work item 8), from Threshold for macOS or threshold-dev.
    public static var standardURL: URL {
        URL.applicationSupportDirectory.appending(path: "Threshold/link/link.jsonl")
    }

    /// The entries in the log at `url`, in order. A line that doesn't decode is counted, not
    /// thrown: a log being appended to can end mid-line.
    public static func read(_ url: URL) throws -> (entries: [Entry], unreadable: Int) {
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            guard let date = try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "not an ISO 8601 time"))
            }
            return date
        }
        var entries: [Entry] = []
        var unreadable = 0
        for line in data.split(separator: 0x0A) where !line.isEmpty {
            if let entry = try? decoder.decode(Entry.self, from: line) {
                entries.append(entry)
            } else {
                unreadable += 1
            }
        }
        return (entries, unreadable)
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
