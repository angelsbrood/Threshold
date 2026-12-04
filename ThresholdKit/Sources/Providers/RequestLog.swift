import Foundation
import Synchronization

/// Every request sent to a provider: which provider, which step, when, how many bytes,
/// and hashes of the bytes and of each frame carried. Never the content, and never a
/// token. It's how a run shows one request per step and none after the checkout signal.
public final class RequestLog: Sendable {
    public struct Record: Codable, Sendable, Equatable {
        public var provider: String
        public var step: Int
        public var time: Date
        /// The size of the exact bytes sent.
        public var bytes: Int
        /// SHA-256 of those bytes.
        public var sha256: String
        /// SHA-256 of each frame the request carried, in order.
        public var frames: [String]
    }

    /// A request the tripwire stopped: it held one of the tripwire's values, and wasn't sent.
    public struct Trip: Sendable, Equatable {
        public var provider: String
        public var step: Int
        public var time: Date
    }

    /// The error a tripped request throws. It never says which value was found.
    public struct Tripped: Error, Equatable, CustomStringConvertible {
        public var trip: Trip
        public var description: String {
            "the request for step \(trip.step) held a value from the request log's tripwire, so it wasn't sent"
        }
    }

    private let lines: JSONLines<Record>
    private let needles: [Data]
    private let tripped = Mutex<[Trip]>([])

    public var url: URL { lines.url }
    public var records: [Record] { lines.records }
    /// How many values the tripwire looks for.
    public var tripwireSize: Int { needles.count }
    /// Requests the tripwire stopped.
    public var trips: [Trip] { tripped.withLock { $0 } }

    /// Starts a new log at `url`, replacing any file there. The folder must exist. A request
    /// whose bytes hold any of `tripwire` (UTF-8, such as the synthetic profile's canaries)
    /// is refused, never logged and never sent.
    public init(url: URL, tripwire: [String] = []) throws {
        lines = try JSONLines(url: url)
        needles = tripwire.map { Data($0.utf8) }.filter { !$0.isEmpty }
    }

    /// Records a request as it's sent: `body` is exactly what goes to the provider. Call it
    /// before sending, because it throws `Tripped` if the tripwire finds a value in `body`.
    @discardableResult
    public func record(provider: String, step: Int, body: Data, frames: [Frame]) throws -> Record {
        if needles.contains(where: { body.range(of: $0) != nil }) {
            let trip = Trip(provider: provider, step: step, time: Date())
            tripped.withLock { $0.append(trip) }
            throw Tripped(trip: trip)
        }
        let record = Record(provider: provider, step: step, time: Date(), bytes: body.count, sha256: body.sha256, frames: frames.map(\.sha256))
        lines.append(record)
        return record
    }

    public static func read(_ url: URL) throws -> [Record] {
        try JSONLines<Record>.read(url)
    }
}

/// A log file of JSON lines with sorted keys, written one record at a time, and kept in
/// memory too. Times are ISO 8601 with milliseconds.
public final class JSONLines<Record: Codable & Sendable>: Sendable {
    public let url: URL
    private let state: Mutex<(handle: FileHandle, records: [Record])>

    /// Starts a new file at `url`, replacing any file there. The folder must exist.
    public init(url: URL) throws {
        self.url = url
        guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
        }
        state = Mutex((try FileHandle(forWritingTo: url), []))
    }

    deinit {
        state.withLock { try? $0.handle.close() }
    }

    public func append(_ record: Record) {
        // A record that can't be encoded or written is a bug in Threshold; say so loudly.
        let line = try! Self.encoder.encode(record) + Data("\n".utf8)
        state.withLock { state in
            try! state.handle.write(contentsOf: line)
            state.records.append(record)
        }
    }

    public var records: [Record] {
        state.withLock { $0.records }
    }

    public static func read(_ url: URL) throws -> [Record] {
        try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map {
            try decoder.decode(Record.self, from: Data($0.utf8))
        }
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(date.formatted(timeFormat))
        }
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            try timeFormat.parse(try decoder.singleValueContainer().decode(String.self))
        }
        return decoder
    }
}

private let timeFormat = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
