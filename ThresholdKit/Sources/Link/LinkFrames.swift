import Envelope
import Fields
import Foundation
import Household
import Phases

// Threshold's own frames (work item 5): tasks, cards and authorization. `Release` is the
// only frame whose body may hold a value; `LinkTripwire` refuses any other that does. No
// frame carries an image.

extension LinkWire {
    // MARK: - Tasks (50–52)

    public enum TaskSource: String, Codable, Sendable {
        case typed
        /// The App Intent: Shortcuts or Siri.
        case intent
        /// Started on the Mac, by its development switch (`LinkDesk.perform`). The phone
        /// never sends it.
        case mac
    }

    /// Phone → Mac. The id is the phone's: the same id again is the same task, so a retry
    /// after a lost connection never runs it twice.
    public struct TaskSubmit: WireFrame, Equatable {
        public static let frameType = FrameType.taskSubmit
        public var id: UUID
        public var text: String
        public var source: TaskSource
        /// The task this one replies on (milestone 7, A7): a reply is a new task on the first
        /// one's thread, its brief written fresh from these words. Absent for a first turn, so
        /// its frame is as before.
        public var thread: UUID?

        public init(id: UUID, text: String, source: TaskSource, thread: UUID? = nil) {
            self.id = id
            self.text = text
            self.source = source
            self.thread = thread
        }
    }

    /// Mac → phone, for each `TaskSubmit`, the first and any repeat.
    public struct TaskAccepted: WireFrame, Equatable {
        public static let frameType = FrameType.taskAccepted
        public var id: UUID

        public init(id: UUID) {
            self.id = id
        }
    }

    /// Phone → Mac.
    public struct TaskCancel: WireFrame, Equatable {
        public static let frameType = FrameType.taskCancel
        public var id: UUID

        public init(id: UUID) {
            self.id = id
        }
    }

    // MARK: - Cards (55–56)

    /// A card the phone holds, at its revision.
    public struct Held: Codable, Sendable, Equatable {
        public var id: UUID
        public var revision: Int

        public init(id: UUID, revision: Int) {
            self.id = id
            self.revision = revision
        }
    }

    /// Phone → Mac, on each session: the cards it holds. The Mac answers with every card
    /// newer than that.
    public struct CardsSubscribe: WireFrame, Equatable {
        public static let frameType = FrameType.cardsSubscribe
        public var held: [Held]

        public init(held: [Held]) {
            self.held = held
        }
    }

    public enum CardState: String, Codable, Sendable, CaseIterable {
        /// The Mac has it, and its run hasn't started.
        case accepted
        case working
        /// An authorization is open: Face ID on the phone.
        case waitingForYou = "waiting-for-you"
        case completed
        /// The handoff was refused: declined, expired, withdrawn, or a check refused it.
        case refused
        case failed
        case cancelled

        /// The task is over, and the card won't change again.
        public var isFinal: Bool {
            switch self {
            case .accepted, .working, .waitingForYou: false
            case .completed, .refused, .failed, .cancelled: true
            }
        }
    }

    /// Mac → phone: a task's card, whole. A higher revision replaces a lower one, and
    /// nothing is replayed.
    public struct Card: WireFrame, Equatable {
        public static let frameType = FrameType.card
        public var id: UUID
        public var revision: Int
        public var state: CardState
        /// The task as the person stated it (or as the Mac's development switch gave it), so
        /// a card stands on its own.
        public var text: String?
        /// The provider that drove the room, and its plan, once known.
        public var provider: String?
        public var plan: String?
        /// What the task produced, once completed: the confirmation's reference, such as an
        /// order's or a booking's number.
        public var result: String?
        /// Why it was refused or failed, in the Mac's words, which name no value: for its log
        /// and the card's technical details.
        public var detail: String?
        /// What the task's draw used of the person's context, by id (milestone 5, item 2).
        public var draw: DrawLine?
        /// Why it stopped short, in the person's terms, which the phone words (milestone 6).
        public var reason: StopReason?
        /// Who learned what, once the run has ended (milestone 6, item 5): the phone words it.
        public var footprint: Footprint?
        /// A task split between agents: which part runs (milestone 7, A5), so its Live Activity
        /// counts the task's own steps. Nil for a task that isn't split.
        public var split: Split?
        /// True while an accepted task waits its turn behind another run (milestone 8, B1): the
        /// Mac runs one task at a time. Written only when true, so every other card's bytes are
        /// as they were, and a phone that doesn't know it shows the card as before.
        public var queued: Bool?

        public init(id: UUID, revision: Int, state: CardState, text: String? = nil, provider: String? = nil, plan: String? = nil,
                    result: String? = nil, detail: String? = nil, draw: DrawLine? = nil, reason: StopReason? = nil,
                    footprint: Footprint? = nil, split: Split? = nil, queued: Bool? = nil) {
            self.id = id
            self.revision = revision
            self.state = state
            self.text = text
            self.provider = provider
            self.plan = plan
            self.result = result
            self.detail = detail
            self.draw = draw
            self.reason = reason
            self.footprint = footprint
            self.split = split
            self.queued = queued
        }
    }

    // MARK: - Authorization (60–64)

    /// Mac → phone: the fields a task's endpoint asks for, until `expires`. Sent again on
    /// each new session while it's open. It names the delivery profile they come from, and
    /// the fields the default profile fills (`ReleaseChoice`, milestone 5, item 2). The phone
    /// shows its own label for `profile`; `label` is for the notification. `commitment` is what
    /// the release is for, as the endpoint's threshold signal named it: the sheet shows it before
    /// Face ID, and the release's signature covers it (2026-12-08; any commitment since milestone
    /// 6 breadth, in dialect 2; as its kind's id and typed parts since milestone 7, B4, in dialect
    /// 3; as the site's facts, with what the phone makes, since milestone 9, A1, in dialect 5).
    /// An ask without one doesn't decode, and the phone declines one it can't show
    /// (`Commitment.isShowable`, read from its facts since milestone 9), so it never reviews a
    /// commitment it can't show.
    public struct AuthorizationAsk: WireFrame, ReleaseAsk, Equatable {
        public static let frameType = FrameType.authorizationAsk
        public var request: UUID
        public var task: UUID
        public var endpoint: String
        public var fields: [AutofillField]
        /// The profile the draw suggests, and its label. Neither is sent where the draw isn't sure
        /// (milestone 9): the ask doesn't say which was likeliest, and a phone that can't leave the
        /// choice to the person doesn't read it.
        public var profile: UUID?
        public var label: String?
        public var fromDefault: [AutofillField]
        public var commitment: Commitment
        /// 32 random bytes, which the release's signature covers (item 6).
        public var nonce: Data
        public var expires: Date
        /// The person's own content the phone makes and releases with the values (milestone 8,
        /// C5), a note and their journal's summary: since dialect 5, what the commitment makes
        /// (`Commitment.made`), which the signature covers. Nil for none. Transitional: the
        /// phone's code reads it until C2.
        public var content: [ReleaseContentKind]? {
            let made = Set(commitment.made.map(\.made)).sorted()
            return made.isEmpty ? nil : made
        }
        /// What the person decided that the site's page has no place for (the person's review,
        /// 2026-12-18), in the brief's order: the sheet shows each under the commitment as "not on
        /// the site's page", and the release's signature covers them (`ReleaseProof`). Nil for
        /// none, and then not sent, so an ask without any is the bytes it always was; an older
        /// Mac's ask decodes as none. A phone that doesn't read it signs without them, and the
        /// Mac refuses its release.
        public var notHeld: [DecidedFact]?
        /// The commitment's chosen facts nobody decided, by their places among its facts, ascending
        /// (milestone 9, C3): the sheet marks each, so the person approves knowing it, and the
        /// release's signature covers them. Nil for none, and then not sent, as `notHeld` is; a
        /// phone that doesn't read it signs without them, and the Mac refuses its release.
        public var undecided: [Int]?
        /// The places, among the commitment's facts, of what a note of the person's decided (B2 and
        /// C3): the sheet marks each as from their note, and the release's signature covers them.
        /// Nil for none, and then not sent, as `undecided` is.
        public var noted: [Int]?
        /// Whose details could go, for the sheet's choice (milestone 9): a row for each profile of the
        /// granted vault, in its order, with what it would release. Nil when there's nothing to choose,
        /// and then not sent. The release says which was used, and where that isn't the suggestion its
        /// signature says so too (`ReleaseAsk.terms(from:)`).
        public var whose: [ReleaseRow]?
        /// What the sheet shows beside the commitment (milestone 9, stepping in): what home put in the site's forms on the way,
        /// what the site wants agreed to, and that the form was sent before. The release's signature covers its digest. Nil
        /// for none, and then not sent; a phone that doesn't read it signs without it, and the Mac refuses its release.
        public var beside: SheetLines?

        /// `notHeld` less the whole ask, for a sheet that has it at its top already as `task`, the words this phone sent
        /// (milestone 9, no stop before the first step): it's what was asked, and nothing the site's page fails to say.
        /// Told by its value, never by its label. The release's signature covers all of `notHeld` either way.
        public func notHeld(beside task: String?) -> [DecidedFact] {
            (notHeld ?? []).filter { fact in task.map { fact == DecidedFact(fact.label, .equal, [.text($0)], source: .ask) } != true }
        }

        /// Whether the phone can show all of it: its commitment, with each mark on a fact it holds.
        public var isShowable: Bool { commitment.isShowable && commitment.canMark(undecided ?? [], noted: noted ?? []) && beside?.isShowable != false }

        public init(request: UUID, task: UUID, endpoint: String, fields: [AutofillField], profile: UUID?, label: String?,
                    fromDefault: [AutofillField], commitment: Commitment, notHeld: [DecidedFact] = [], undecided: [Int] = [], noted: [Int] = [],
                    whose: [ReleaseRow] = [], beside: SheetLines? = nil, nonce: Data, expires: Date) {
            self.beside = beside
            self.whose = whose.isEmpty ? nil : whose
            self.noted = noted.isEmpty ? nil : noted
            self.notHeld = notHeld.isEmpty ? nil : notHeld
            self.undecided = undecided.isEmpty ? nil : undecided
            self.request = request
            self.task = task
            self.endpoint = endpoint
            self.fields = fields
            self.profile = profile
            self.label = label
            self.fromDefault = fromDefault
            self.commitment = commitment
            self.nonce = nonce
            self.expires = expires
        }
    }

    /// Phone → Mac: the person said no. Nothing is released.
    public struct AuthorizationDecline: WireFrame, Equatable {
        public static let frameType = FrameType.authorizationDecline
        public var request: UUID
        public var reason: String

        public init(request: UUID, reason: String) {
            self.request = request
            self.reason = reason
        }
    }

    /// One released value.
    public struct ReleasedValue: Codable, Sendable, Equatable {
        public var field: AutofillField
        public var value: ProfileValue

        public init(field: AutofillField, value: ProfileValue) {
            self.field = field
            self.value = value
        }
    }

    /// Phone → Mac: the approved values, with the approval's time and signature. The only
    /// frame whose body may hold a value. The Mac reads `request` first, and reads the
    /// values only if that request is open.
    public struct Release: WireFrame, Equatable {
        public static let frameType = FrameType.release
        public var request: UUID
        /// The profile the values came from, and the fields the default filled: the Mac refuses a
        /// release from a profile the ask neither suggested nor had a row for, or split otherwise.
        public var profile: UUID
        public var fromDefault: [AutofillField]
        public var approvedAt: Date
        /// The release key's signature over the request id, the profile, the nonce, the
        /// endpoint, the fields, the default's fields, the ask's commitment and the approval time,
        /// never the values (`ReleaseProof`). The commitment isn't repeated here: the Mac checks the
        /// signature against its own copy of the ask.
        public var signature: Data
        public var values: [ReleasedValue]
        /// The content the ask named, made on the phone (C5); nil for none.
        public var content: [ReleasedContent]?

        public init(request: UUID, profile: UUID, fromDefault: [AutofillField], approvedAt: Date, signature: Data, values: [ReleasedValue],
                    content: [ReleasedContent]? = nil) {
            self.content = content?.isEmpty == true ? nil : content
            self.request = request
            self.profile = profile
            self.fromDefault = fromDefault
            self.approvedAt = approvedAt
            self.signature = signature
            self.values = values
        }
    }

    /// The part of a `Release` the Mac reads before it knows the request is open.
    struct ReleaseHeader: Decodable {
        var request: UUID
    }

    /// Mac → phone: the values are gone from the Mac, and how long it held them.
    public struct ReleaseCleared: WireFrame, Equatable {
        public static let frameType = FrameType.releaseCleared
        public var request: UUID
        public var heldMilliseconds: Int

        public init(request: UUID, heldMilliseconds: Int) {
            self.request = request
            self.heldMilliseconds = heldMilliseconds
        }
    }

    public enum WithdrawnBecause: String, Codable, Sendable {
        case expired
        case cancelled
        /// The task ended some other way before the ask was answered.
        case taskEnded = "task-ended"
    }

    /// Mac → phone: the ask is closed, unanswered. A draw question is withdrawn with it too,
    /// by its request id.
    public struct AuthorizationWithdrawn: WireFrame, Equatable {
        public static let frameType = FrameType.authorizationWithdrawn
        public var request: UUID
        public var because: WithdrawnBecause

        public init(request: UUID, because: WithdrawnBecause) {
            self.request = request
            self.because = because
        }
    }
}
