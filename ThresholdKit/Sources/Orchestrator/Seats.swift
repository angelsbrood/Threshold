import Foundation
import Providers

/// What the execution seat's injection point (`Orchestrator.Options.executors`) is given:
/// the seat's engine, the run's folder, and the run's stand-in, walking its family's walk.
@MainActor
public struct ExecutorRequest {
    public let engine: Engine
    public let folder: URL
    public let standIn: any StepProvider
}

extension Engine {
    /// Refuses an engine that can't run on this Mac now: OpenAI while it's stubbed, Claude
    /// unless signed in to a Claude plan, PCC until Apple's entitlement, and a local executor
    /// until milestone 7's A3.
    public func check() async throws {
        switch self {
        case .openai: try await Orchestrator.Provider.openai.check()
        case .claude: try await Orchestrator.Provider.claude.check()
        case .scripted: break
        case .pcc: throw Refusal(description: "PCC waits on Apple's entitlement")
        case .local(let model): throw Refusal(description: "a local executor (\(model)) arrives with milestone 7's A3")
        }
    }
}
