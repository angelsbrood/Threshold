import Foundation
import Providers

/// An agent's seal (milestone 7, A2): every agent of a run has one, and every one is sealed at
/// the signal.
@MainActor
public protocol AgentSeal: AnyObject {
    var name: String { get }
    /// When the seal closed, or nil while it's open.
    var sealedAt: Date? { get }
    /// How long the agent spent answering, its requests' time summed: its own seconds on the card.
    var busy: Duration { get }
    func seal()
}

/// Wraps a provider so that once it's sealed, nothing more reaches it. The seal is
/// one-way: there's no way to unseal a gate. A step refused by the seal never calls the
/// provider, and a reply that arrives after the seal is dropped.
@MainActor
public final class ProviderGate: StepProvider, AgentSeal {
    /// A step the seal refused, or whose reply it dropped.
    public struct Sealed: Error, Equatable, CustomStringConvertible {
        public let step: Int
        /// The request had gone out before the seal, and its reply came back after it.
        public let replyDropped: Bool

        public var description: String {
            replyDropped ? "step \(step)'s reply came after the seal and was dropped" : "step \(step) refused: the provider is sealed"
        }
    }

    private let provider: any StepProvider
    private let now: () -> Date
    /// When the gate was sealed, or nil while it's open.
    public private(set) var sealedAt: Date?
    public private(set) var busy: Duration = .zero

    public init(_ provider: any StepProvider, now: @escaping () -> Date = Date.init) {
        self.provider = provider
        self.now = now
    }

    public var name: String { provider.name }
    public var isSealed: Bool { sealedAt != nil }

    /// Seals the gate, and shuts the provider's own way out when it has one (the local
    /// executor's wire). Sealing again changes nothing, and keeps the first time.
    public func seal() {
        guard sealedAt == nil else { return }
        sealedAt = now()
        (provider as? any ClosesAtTheSeal)?.close()
    }

    public func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
        guard !isSealed else { throw Sealed(step: request.step, replyDropped: false) }
        let started = ContinuousClock.now
        defer { busy += started.duration(to: .now) }
        let reply = try await provider.step(request, log: log)
        guard !isSealed else { throw Sealed(step: request.step, replyDropped: true) }
        return reply
    }
}

/// The planning seat's gate (milestone 7, A2): a `ProviderGate` for a planner, and for its
/// oversight (A4). Sealed at the signal with the run's other agents; a plan or an answer asked
/// for after it is refused, and one that comes back after it is dropped.
@MainActor
public final class PlanGate: PlanProvider, AgentSeal {
    private let planner: any PlanProvider
    /// The seat's overseer: the planner itself when it oversees too.
    public let overseer: (any Overseer)?
    private let now: () -> Date
    public private(set) var sealedAt: Date?
    public private(set) var busy: Duration = .zero

    public init(_ planner: any PlanProvider, overseer: (any Overseer)? = nil, now: @escaping () -> Date = Date.init) {
        self.planner = planner
        self.overseer = overseer
        self.now = now
    }

    public var name: String { planner.name }

    /// Seals the gate, and shuts the planner's and the overseer's own way out when they have one
    /// (a local planner's wire, milestone 7's A4).
    public func seal() {
        guard sealedAt == nil else { return }
        sealedAt = now()
        (planner as? any ClosesAtTheSeal)?.close()
        if let overseer, overseer !== planner as AnyObject { (overseer as? any ClosesAtTheSeal)?.close() }
    }

    /// The overseer's answer, through the seal as a plan is: `step` is its request's number in the
    /// seat's request log. With no overseer, go on, and nothing is asked.
    public func oversee(_ request: OversightRequest, log: RequestLog, step: Int) async throws -> Oversight {
        guard let overseer else { return .goOn }
        guard sealedAt == nil else { throw ProviderGate.Sealed(step: step, replyDropped: false) }
        let started = ContinuousClock.now
        defer { busy += started.duration(to: .now) }
        let answer = try await overseer.oversee(request, log: log, step: step)
        guard sealedAt == nil else { throw ProviderGate.Sealed(step: step, replyDropped: true) }
        return answer
    }

    public func plan(_ request: PlanRequest, log: RequestLog) async throws -> String {
        guard sealedAt == nil else { throw ProviderGate.Sealed(step: 1, replyDropped: false) }
        let started = ContinuousClock.now
        defer { busy += started.duration(to: .now) }
        let plan = try await planner.plan(request, log: log)
        guard sealedAt == nil else { throw ProviderGate.Sealed(step: 1, replyDropped: true) }
        return plan
    }
}
