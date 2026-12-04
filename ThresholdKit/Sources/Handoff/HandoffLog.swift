import Foundation
import Providers

/// `handoff.jsonl`: one line per stage of a handoff, with its time. It records the endpoint,
/// tokens and counts, what was filled or left empty, the authorization (marked as a stub at
/// milestone 2) and the endpoint's answer. It never records a value, and no hash of one
/// either: a security code's hash is easy to reverse.
public final class HandoffLog: Sendable {
    public struct Entry: Codable, Sendable, Equatable {
        public enum Stage: String, Codable, Sendable {
            /// The browser's top-level pages, and how many are at the endpoint.
            case page
            /// The form chosen, and the plan for each of its controls.
            case form
            /// The release, approved.
            case authorization
            /// The planned controls, filled.
            case filled
            /// Every value read back and compared, in memory, with the release.
            case checked
            /// The form, submitted.
            case submitted
            /// The page the endpoint answered with.
            case answer
            /// How the handoff ended, and whether the release was cleared.
            case end
        }

        public var stage: Stage
        public var time: Date
        public var endpoint: String?
        public var pages: Int?
        public var pagesAtEndpoint: Int?
        public var forms: Int?
        /// The form's controls in order, with what the filler does or did with each.
        public var controls: [ControlNote]?
        public var fields: [AutofillField]?
        public var unanswered: [AutofillField]?
        public var method: Authorization.Method?
        public var approvedAt: Date?
        public var status: Int?
        /// The answering page's origin and path.
        public var url: String?
        public var milliseconds: Int?
        /// `submitted`, `refused` or `failed`.
        public var outcome: String?
        public var reason: String?
        /// `cleared`, or `never released`.
        public var release: String?

        public init(stage: Stage, time: Date) {
            self.stage = stage
            self.time = time
        }
    }

    /// One control, by its token, never its value.
    public struct ControlNote: Codable, Sendable, Equatable {
        /// The `autocomplete` attribute as written, or nil when there is none.
        public var token: String?
        public var type: String
        /// `planned`, `filled` or `left empty`.
        public var result: String
        /// Why a control is left empty.
        public var why: String?

        public init(token: String?, type: String, result: String, why: String? = nil) {
            self.token = token
            self.type = type
            self.result = result
            self.why = why
        }
    }

    private let lines: JSONLines<Entry>

    public var url: URL { lines.url }
    public var entries: [Entry] { lines.records }

    /// Starts a new log at `url`, replacing any file there. The folder must exist.
    public init(url: URL) throws {
        lines = try JSONLines(url: url)
    }

    func append(_ entry: Entry) {
        lines.append(entry)
    }

    public static func read(_ url: URL) throws -> [Entry] {
        try JSONLines<Entry>.read(url)
    }
}
