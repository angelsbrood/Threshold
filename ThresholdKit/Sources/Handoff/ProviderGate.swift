import Foundation
import Providers

/// Wraps a provider so that once it's sealed, nothing more reaches it. The seal is
/// one-way: there's no way to unseal a gate. A step refused by the seal never calls the
/// provider, and a reply that arrives after the seal is dropped.
@MainActor
public final class ProviderGate: StepProvider {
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

    public init(_ provider: any StepProvider, now: @escaping () -> Date = Date.init) {
        self.provider = provider
        self.now = now
    }

    public var name: String { provider.name }
    public var isSealed: Bool { sealedAt != nil }

    /// Seals the gate. Sealing again changes nothing, and keeps the first time.
    public func seal() {
        if sealedAt == nil { sealedAt = now() }
    }

    public func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
        guard !isSealed else { throw Sealed(step: request.step, replyDropped: false) }
        let reply = try await provider.step(request, log: log)
        guard !isSealed else { throw Sealed(step: request.step, replyDropped: true) }
        return reply
    }
}
