import Foundation
import Providers

/// Every frame sent to a provider: the PNG, and a line with its step, time and hash. A
/// debug artifact only, kept with the run. A frame is logged the first time a request
/// carries it; the request log lists the hashes each request carried.
@MainActor
public final class FrameLog {
    public struct Record: Codable, Sendable, Equatable {
        /// The step whose request first carried it.
        public var step: Int
        public var time: Date
        public var sha256: String
        public var bytes: Int
        public var width: Int
        public var height: Int
        /// The PNG's name in the frames folder.
        public var file: String
    }

    /// Where the PNGs go.
    public let folder: URL
    private let lines: JSONLines<Record>
    private var logged: Set<String> = []

    public var index: URL { lines.url }
    public var records: [Record] { lines.records }

    /// Starts a new frame log: PNGs in `folder`, which is created, and the lines in `index`.
    public init(folder: URL, index: URL) throws {
        self.folder = folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        lines = try JSONLines(url: index)
    }

    /// Writes `frame` unless a frame with the same hash is already logged. Returns whether it was new.
    @discardableResult
    public func log(_ frame: Frame, step: Int) throws -> Bool {
        guard !logged.contains(frame.sha256) else { return false }
        let file = String(format: "%03d.png", records.count + 1)
        try frame.png.write(to: folder.appending(path: file))
        lines.append(Record(step: step, time: Date(), sha256: frame.sha256, bytes: frame.png.count, width: frame.width, height: frame.height, file: file))
        logged.insert(frame.sha256)
        return true
    }

    public static func read(_ index: URL) throws -> [Record] {
        try JSONLines<Record>.read(index)
    }
}
