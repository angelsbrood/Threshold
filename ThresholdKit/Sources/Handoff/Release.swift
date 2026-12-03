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
        /// Milestone 2's stand-in for Face ID. The iPhone replaces it at milestone 3.
        case stub
    }

    public let endpoint: String
    public let fields: [AutofillField]
    public let approvedAt: Date
    public let method: Method
}

public enum AuthorizationError: Error, Sendable, Equatable {
    /// A request for nothing.
    case emptyRequest
    /// The request named fields the profile can't answer.
    case unanswerable([AutofillField])
}

/// The seam where a release is approved: a stub at milestone 2, the person's iPhone at 3.
@MainActor
public protocol Authorizer: AnyObject {
    /// The fields a release could hold, so a plan can be made before asking.
    var answerable: Set<AutofillField> { get }
    /// Approves a request, or throws, and returns the released values.
    func authorize(_ request: AuthorizationRequest) async throws -> Release
}

extension Authorizer {
    /// Asks for a release and hands it to `body`, then clears it however `body` ends:
    /// with a result, with an error, or cancelled.
    public func withRelease<T>(_ request: AuthorizationRequest, _ body: (Release) async throws -> T) async throws -> T {
        let release = try await authorize(request)
        defer { release.clear() }
        return try await body(release)
    }
}

/// The values approved for one handoff, held in memory only. `clear()` drops every one,
/// and `Authorizer.withRelease` clears however the handoff ends.
@MainActor
public final class Release {
    public let authorization: Authorization
    private var values: [AutofillField: ProfileValue]
    public private(set) var isCleared = false

    init(authorization: Authorization, values: [AutofillField: ProfileValue]) {
        self.authorization = authorization
        self.values = values
    }

    /// A released value, until the release is cleared.
    func value(for field: AutofillField) -> ProfileValue? {
        values[field]
    }

    public func clear() {
        values.removeAll()
        isCleared = true
    }
}

/// Milestone 2's stand-in for Face ID. It approves any request the synthetic profile can
/// answer, from that profile only, and keeps a record of each approval, marked as a stub.
@MainActor
public final class StubAuthorizer: Authorizer {
    public private(set) var approvals: [Authorization] = []
    private let now: () -> Date

    public init(now: @escaping () -> Date = Date.init) {
        self.now = now
    }

    public var answerable: Set<AutofillField> { SyntheticProfile.fields }

    public func authorize(_ request: AuthorizationRequest) async throws -> Release {
        guard !request.fields.isEmpty else { throw AuthorizationError.emptyRequest }
        let missing = request.fields.filter { SyntheticProfile.values[$0] == nil }
        guard missing.isEmpty else { throw AuthorizationError.unanswerable(missing) }
        let authorization = Authorization(endpoint: request.endpoint, fields: request.fields, approvedAt: now(), method: .stub)
        approvals.append(authorization)
        return Release(authorization: authorization, values: SyntheticProfile.values.filter { request.fields.contains($0.key) })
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
