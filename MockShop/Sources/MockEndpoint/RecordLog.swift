import Foundation
import Synchronization

/// How every endpoint's log writes a record: JSON with sorted keys and unescaped slashes, and
/// times in ISO 8601 with fractional seconds.
public enum JSONLines {
    public static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(timeFormat.format(date))
        }
        return encoder
    }()

    public static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            return try timeFormat.parse(text)
        }
        return decoder
    }()

    private static let timeFormat = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
}

/// A log file: JSON lines, appended and flushed one record at a time, readable only by its
/// owner. The records are kept in memory too, for whoever runs the endpoint.
public final class RecordLog<Record: Codable & Sendable>: Sendable {
    public let url: URL
    private let state: Mutex<(handle: FileHandle, records: [Record])>

    /// Appends to `url`, creating it if needed. The folder must exist: the endpoint's owner names it.
    public init(url: URL) throws {
        self.url = url
        if !FileManager.default.fileExists(atPath: url.path) {
            guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
            }
        }
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        state = Mutex((handle, []))
    }

    deinit {
        state.withLock { try? $0.handle.close() }
    }

    public func append(_ record: Record) {
        // A record that can't be encoded or written is a bug in the endpoint; say so loudly.
        let line = try! JSONLines.encoder.encode(record) + Data("\n".utf8)
        state.withLock { state in
            try! state.handle.write(contentsOf: line)
            state.records.append(record)
        }
    }

    public var records: [Record] {
        state.withLock { $0.records }
    }
}
