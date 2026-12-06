import Foundation

/// What the filler asks to have released: the endpoint, and exactly the fields its form
/// needs. A request never holds a value.
public struct AuthorizationRequest: Sendable, Equatable {
    /// The origin that sent the checkout signal, such as `http://shop.threshold.test`.
    public let endpoint: String
    /// Sorted, without repeats.
    public let fields: [AutofillField]

    public init(endpoint: String, fields: some Sequence<AutofillField>) {
        self.endpoint = endpoint
        self.fields = Set(fields).sorted()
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

    public let endpoint: String
    public let fields: [AutofillField]
    public let approvedAt: Date
    public let method: Method

    public init(endpoint: String, fields: [AutofillField], approvedAt: Date, method: Method) {
        self.endpoint = endpoint
        self.fields = fields
        self.approvedAt = approvedAt
        self.method = method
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
