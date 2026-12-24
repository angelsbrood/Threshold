import Foundation

/// The moment a task reaches its commitment (milestone 6 breadth): the endpoint served the page
/// where something binding happens, and named what it is. It seals the provider, narrows the
/// room's egress to the endpoint, and its commitment is what the phone shows and signs. On the
/// mock endpoints the server emits it, never the page or a model; each endpoint's own record
/// maps onto it (the mock shop's checkout signal, its cart an order).
public struct ThresholdSignal: Sendable, Equatable, Codable {
    /// The request's sequence number in the endpoint's log.
    public var sequence: Int
    public var time: Date
    /// The endpoint's session, whose commitment the handoff holds.
    public var session: String
    public var commitment: Commitment
    /// Where the commitment is posted (milestone 9): its form's path on the endpoint. The page may hold
    /// other forms, such as a newsletter's, and only the one posted here makes the commitment.
    public var postsTo: String

    public init(sequence: Int, time: Date, session: String, commitment: Commitment, postsTo: String) {
        self.sequence = sequence
        self.time = time
        self.session = session
        self.commitment = commitment
        self.postsTo = postsTo
    }
}
