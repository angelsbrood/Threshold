import Foundation
import Local
import Providers

/// Inkling's words in a practice run, in `words.jsonl` in the run's own folder: what it was asked
/// with, its thinking, its answer and its calls, as the writer and as the agent. A run's other logs
/// hold shapes alone, so without this nobody can say afterwards why an agent did what it did.
///
/// It's `Orchestrator.Options.words`' listener, for invented people's runs only: the run refuses
/// it otherwise. The file is its owner's alone to read. Only threshold-dev links this module.
///
/// A request is kept as it was sent, byte for byte, but for the agent's pictures: each PNG is named
/// by its SHA-256 in place of its bytes, as `frames.jsonl` names the run's frames, and
/// `body(of:frames:)` puts them back. The judge's one picture is a JPEG made for it alone, and stays.
public final class KeptWords: Sendable {
    public struct Line: Codable, Sendable, Equatable {
        /// The time, status and SHA-256 its record in `log` has.
        public var time: Date
        public var status: Int?
        public var sha256: String
        /// The log of the wire it went by: the local layer's (the writer's), the executor's or the planner's.
        public var log: String
        public var request: String
        public var thinking: String?
        public var answer: String?
        /// Its tool calls, as JSON.
        public var calls: String?
        /// Why it ended, in oMLX's word: "length" when it ran into its cap.
        public var finish: String?
        /// What came back when it held no message, as it came: oMLX's refusal, say.
        public var other: String?
    }

    public static let name = "words.jsonl"

    private let lines: JSONLines<Line>
    public var url: URL { lines.url }

    /// A new file in the run's `folder`, which is made if it isn't there.
    public init(in folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        lines = try JSONLines(url: folder.appending(path: Self.name))
    }

    /// Keeps `exchange` when it's Inkling's; Clef answers fixed choices, and says nothing.
    public func keep(_ exchange: LocalWire.Exchange) {
        guard exchange.model == Engine.inkling else { return }
        var line = Line(time: exchange.time, status: exchange.status, sha256: exchange.body.sha256, log: exchange.log,
                        request: String(decoding: Self.namingPictures(exchange.body), as: UTF8.self))
        if let answer = exchange.answer {
            if let said = Self.said(answer) {
                (line.thinking, line.answer, line.calls, line.finish) = said
            } else {
                line.other = String(decoding: answer, as: UTF8.self)
            }
        }
        lines.append(line)
    }

    public static func read(_ url: URL) throws -> [Line] {
        try JSONLines<Line>.read(url)
    }

    // MARK: - The answer

    /// The message in oMLX's answer, whole or in a stream's pieces. Nil when it holds none, broke off
    /// with an error, or calls tools in pieces: that answer is kept as it came.
    static func said(_ data: Data) -> (thinking: String?, answer: String?, calls: String?, finish: String?)? {
        func object(_ json: Data) -> [String: Any]? { (try? JSONSerialization.jsonObject(with: json)) as? [String: Any] }
        let events = object(data).map { [$0] }
            ?? data.split(separator: UInt8(ascii: "\n")).filter { $0.starts(with: Data("data:".utf8)) }.compactMap { object(Data($0.dropFirst(5))) }
        let choices = events.compactMap { ($0["choices"] as? [[String: Any]])?.first }
        let parts = choices.compactMap { ($0["message"] ?? $0["delta"]) as? [String: Any] }
        guard !parts.isEmpty, !events.contains(where: { $0["error"] != nil }), parts.count == 1 || !parts.contains(where: { $0["tool_calls"] is [Any] }) else { return nil }
        func joined(_ keys: String...) -> String? {
            let text = parts.compactMap { part in keys.lazy.compactMap { part[$0] as? String }.first }.joined()
            return text.isEmpty ? nil : text
        }
        let calls = (parts[0]["tool_calls"] as? [Any]).flatMap { try? JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys, .withoutEscapingSlashes]) }
        return (joined("reasoning_content", "reasoning"), joined("content"), calls.map { String(decoding: $0, as: UTF8.self) },
                choices.lazy.compactMap { $0["finish_reason"] as? String }.last)
    }

    // MARK: - The request's pictures

    private static let bytes = ";base64,", named = ";sha256,"

    /// `body` with each PNG's bytes replaced by its name; one that couldn't be put back exactly stays as it is.
    static func namingPictures(_ body: Data) -> Data {
        replacing(bytes, in: body) { value, escaped in
            let text = String(decoding: value, as: UTF8.self)
            guard let png = Data(base64Encoded: escaped ? text.replacing("\\/", with: "/") : text), Data(encoded(png, escaped: escaped).utf8) == value else { return nil }
            return named + png.sha256
        }
    }

    /// The request's bytes as they were sent, its pictures from `frames`, by their SHA-256. Nil when one isn't there.
    public static func body(of line: Line, frames: [String: Data]) -> Data? {
        var missing = false
        let body = replacing(named, in: Data(line.request.utf8)) { value, escaped in
            guard let png = frames[String(decoding: value, as: UTF8.self)] else {
                missing = true
                return nil
            }
            return bytes + encoded(png, escaped: escaped)
        }
        return missing ? nil : body
    }

    /// A PNG as a JSON string holds it, its slashes escaped or not, as the request's maker writes them.
    private static func encoded(_ png: Data, escaped: Bool) -> String {
        let text = png.base64EncodedString()
        return escaped ? text.replacing("/", with: "\\/") : text
    }

    /// `body` with each PNG data URL's value, which follows `mark` up to its closing quote, and the mark given to
    /// `replacement` with whether its slashes are escaped; nil leaves both.
    private static func replacing(_ mark: String, in body: Data, with replacement: (Data, Bool) -> String?) -> Data {
        var out = Data(), rest = body[...]
        let ends = [("\\/png" + mark, true), ("/png" + mark, false)]
        while let (found, escaped) = ends.compactMap({ end in rest.range(of: Data(("data:image" + end.0).utf8)).map { ($0, end.1) } }).min(by: { $0.0.lowerBound < $1.0.lowerBound }) {
            let start = found.upperBound - mark.utf8.count
            guard let end = rest[found.upperBound...].firstIndex(of: UInt8(ascii: "\"")) else { break }
            out += rest[..<start]
            out += replacement(Data(rest[found.upperBound..<end]), escaped).map { Data($0.utf8) } ?? Data(rest[start..<end])
            rest = rest[end...]
        }
        return out + rest
    }
}
