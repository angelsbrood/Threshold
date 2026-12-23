import Foundation

/// What the filler asks to have released: the endpoint, exactly the fields its form needs, and
/// the commitment they're for. A request never holds a value.
public struct AuthorizationRequest: Sendable, Equatable {
    /// The origin that sent the checkout signal, such as `http://shop.threshold.test`.
    public let endpoint: String
    /// Sorted, without repeats.
    public let fields: [AutofillField]
    /// The commitment at the threshold signal, which the phone shows and its release signs. Nil
    /// only where no phone is asked (the stub's checks); the phone's authorizer refuses a
    /// request without a showable one.
    public let commitment: Commitment?
    /// The person's own content the release also carries (milestone 8, C5): what the commitment
    /// has the phone make (`Commitment.made`, milestone 9, A1), such as a note and the journal's
    /// summary. Sorted, without repeats; empty for most asks.
    public var content: [ReleaseContentKind] {
        Set(commitment?.made.map(\.made) ?? []).sorted()
    }
    /// Whether the site's page is filled with nothing, so the person approves the act alone
    /// (milestone 9, A5): marked by the filler, whose fill set is the site's, and only then may
    /// the request name no field (`asksOnlyForApproval`).
    public let approvalOnly: Bool
    /// What the person decided that the site's page has no place for (the person's review,
    /// 2026-12-18): the sheet shows each under the commitment as "the site's page doesn't say this", and
    /// the release's signature covers them. In the brief's order; empty for most asks.
    public let notHeld: [DecidedFact]
    /// The commitment's chosen facts nobody decided, by their places in its `facts`, ascending
    /// (milestone 9, C3): the sheet marks each, and the release's signature covers them. Empty for
    /// most asks.
    public let undecided: [Int]
    /// Who the commitment is with, by their place in its `facts`, where the ask said that only by a
    /// role and a note of the person's names them (milestone 9, B2): the sheet marks it as theirs,
    /// and the release's signature covers it. Empty for most asks.
    public let noted: [Int]

    public init(endpoint: String, fields: some Sequence<AutofillField>, commitment: Commitment? = nil, approvalOnly: Bool = false,
                notHeld: [DecidedFact] = [], undecided: [Int] = [], noted: [Int] = []) {
        self.endpoint = endpoint
        self.fields = Set(fields).sorted()
        self.commitment = commitment
        self.approvalOnly = approvalOnly
        self.notHeld = notHeld
        self.undecided = undecided
        self.noted = noted
    }
}

/// The record of one approval. Values never appear in it, so it can be logged as it is.
public struct Authorization: Sendable, Equatable, Codable {
    public enum Method: String, Sendable, Codable {
        /// Milestone 2's stand-in for Face ID. Runs with it never count as Face ID's.
        case stub
        /// Approved on the paired iPhone with a fresh Face ID (milestone 3).
        case faceID
    }

    /// A Face ID approval's proof: the ask it answered (the Mac's request id and nonce), and
    /// the phone's release key's signature over `ReleaseProof.message`. None of it is a value.
    public struct Proof: Sendable, Equatable, Codable {
        public let request: UUID
        public let nonce: Data
        public let signature: Data

        public init(request: UUID, nonce: Data, signature: Data) {
            self.request = request
            self.nonce = nonce
            self.signature = signature
        }
    }

    /// An ask, as the Mac sent it to the phone: what a Face ID approval's proof is checked
    /// against.
    public struct Asked: Sendable, Equatable, Codable {
        public let request: UUID
        public let nonce: Data
        public let endpoint: String
        public let fields: [AutofillField]
        /// The delivery profile the ask names, and the fields the default profile fills.
        public let profile: UUID
        public let fromDefault: [AutofillField]
        /// The commitment the ask showed the person.
        public let commitment: Commitment
        /// The content it asked the phone to make (C5); nil for none.
        public let content: [ReleaseContentKind]?
        /// What the person decided that the site's page has no place for, shown with the
        /// commitment; nil for none.
        public let notHeld: [DecidedFact]?
        /// The places of the commitment's chosen facts nobody decided, marked on the sheet; nil for none.
        public let undecided: [Int]?
        /// The places a note of the person's decided, marked on the sheet as theirs; nil for none.
        public let noted: [Int]?

        public init(request: UUID, nonce: Data, endpoint: String, fields: [AutofillField], profile: UUID, fromDefault: [AutofillField],
                    commitment: Commitment, content: [ReleaseContentKind]? = nil, notHeld: [DecidedFact]? = nil, undecided: [Int]? = nil, noted: [Int]? = nil) {
            self.noted = noted?.isEmpty == true ? nil : noted
            self.notHeld = notHeld?.isEmpty == true ? nil : notHeld
            self.undecided = undecided?.isEmpty == true ? nil : undecided
            self.request = request
            self.nonce = nonce
            self.endpoint = endpoint
            self.fields = fields
            self.profile = profile
            self.fromDefault = fromDefault
            self.commitment = commitment
            self.content = content?.isEmpty == true ? nil : content
        }
    }

    public let endpoint: String
    public let fields: [AutofillField]
    /// The delivery profile released from, by id (milestone 5, item 2), and the fields the
    /// default profile filled (`ReleaseChoice`). An id and field names: never a label.
    public let profile: UUID
    public let fromDefault: [AutofillField]
    /// The commitment approved: for `.faceID`, the one the phone showed and signed; for the
    /// stub, the request's, if it named one.
    public let commitment: Commitment?
    public let approvedAt: Date
    public let method: Method
    /// Set for `.faceID`; nil for the stub.
    public let proof: Proof?
    /// The kinds of the person's own content released with it (C5), never the words; nil for none.
    public let content: [ReleaseContentKind]?
    /// What the person decided that the site's page has no place for, approved with the
    /// commitment and signed with it; nil for none.
    public let notHeld: [DecidedFact]?
    /// The places of the commitment's chosen facts nobody decided, which the sheet marked, signed
    /// with it; nil for none.
    public let undecided: [Int]?
    /// The places a note of the person's decided, which the sheet marked as theirs, signed with it;
    /// nil for none.
    public let noted: [Int]?

    public init(endpoint: String, fields: [AutofillField], profile: UUID, fromDefault: [AutofillField] = [], commitment: Commitment? = nil,
                approvedAt: Date, method: Method, proof: Proof? = nil, content: [ReleaseContentKind]? = nil,
                notHeld: [DecidedFact]? = nil, undecided: [Int]? = nil, noted: [Int]? = nil) {
        self.noted = noted?.isEmpty == true ? nil : noted
        self.content = content?.isEmpty == true ? nil : content
        self.notHeld = notHeld?.isEmpty == true ? nil : notHeld
        self.undecided = undecided?.isEmpty == true ? nil : undecided
        self.endpoint = endpoint
        self.fields = fields
        self.profile = profile
        self.fromDefault = fromDefault
        self.commitment = commitment
        self.approvedAt = approvedAt
        self.method = method
        self.proof = proof
    }
}

/// A released value as the filler holds it. Printing, interpolating or dumping it shows a
/// placeholder; only `revealed` gives the value, for the one call that puts it in the page.
public struct Sensitive: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public let revealed: String

    public init(_ value: String) {
        revealed = value
    }

    public var description: String { "‹released value›" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: EmptyCollection<Mirror.Child>()) }
}
