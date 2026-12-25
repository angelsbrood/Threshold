import Fields
import Foundation
import Providers

/// `handoff.jsonl`: one line per stage of a handoff, with its time, from the checkout signal
/// to the end. It records the endpoint, the seal, the provider's processes, tokens and counts,
/// what was filled or left empty, the authorization (marked as a stub at milestone 2), the
/// endpoint's cart as it held it after the approval, the
/// hashes of the frames taken after the fill, and the endpoint's answer. It never records a
/// value, and no hash of one either: a security code's hash is easy to reverse.
public final class HandoffLog: Sendable {
    public struct Entry: Codable, Sendable, Equatable {
        public enum Stage: String, Codable, Sendable {
            /// The endpoint's checkout signal.
            case signal
            /// The provider, sealed: nothing more reaches it.
            case sealed
            /// No process of the provider's is left running.
            case providerGone
            /// The DevTools lockdown, lifted.
            case lifted
            /// DevTools allowed an attach, and how many attempts it refused before.
            case attached
            /// The browser's top-level pages, and how many are at the endpoint.
            case page
            /// The form chosen, and the plan for each of its controls.
            case form
            /// The release, approved.
            case authorization
            /// The endpoint's cart, held where the room can't reach (2026-12-08): its order, which
            /// must be the order approved before anything is filled.
            case held
            /// The planned controls, filled.
            case filled
            /// Every value read back and compared, in memory, with the release.
            case checked
            /// Frames of the filled form, taken in memory only: their hashes, and which
            /// fields' values text recognition looked for and found in them.
            case frame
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
        /// The delivery profile released from, by id, and the fields the default filled
        /// (milestone 5, item 2): an id and field names, never a label.
        public var profile: UUID?
        public var fromDefault: [AutofillField]?
        /// That the person chose that profile, and the one the ask had suggested, by id.
        public var pick: Authorization.Pick?
        /// The commitment approved (2026-12-08), or on the `held` line the endpoint's: for an
        /// order, its cart's items, sizes, quantities and total, as the endpoint named them. Never
        /// a value of the person's.
        public var commitment: Commitment?
        public var approvedAt: Date?
        /// A Face ID approval's request id, nonce and signature (item 6): no value.
        public var proof: Authorization.Proof?
        /// The kinds of the person's own content released (milestone 8, C5): a note, a summary.
        /// Never the words.
        public var content: [ReleaseContentKind]?
        public var status: Int?
        /// The answering page's origin and path.
        public var url: String?
        public var milliseconds: Int?
        /// `submitted`, `refused` or `failed`.
        public var outcome: String?
        public var reason: String?
        /// `cleared`, `never released` or `not cleared`.
        public var release: String?
        /// The provider's processes still running.
        public var processes: Int?
        /// Attach attempts DevTools refused before it allowed one.
        public var refused: Int?
        /// SHA-256 of each frame taken after the fill, in order.
        public var frames: [String]?
        /// The fields whose values text recognition found in the frames.
        public var seen: [AutofillField]?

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

    public func append(_ entry: Entry) {
        lines.append(entry)
    }

    public static func read(_ url: URL) throws -> [Entry] {
        try JSONLines<Entry>.read(url)
    }

    /// `date` as a line of this log keeps it (`JSONLines.kept`): what an approval's time reads
    /// back as once its authorization line is written.
    public static func kept(_ date: Date) -> Date? {
        JSONLines<Entry>.kept(date)
    }
}
