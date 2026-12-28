import Foundation
import MCP
import Providers

/// One request, exactly as it goes: nothing else is ever sent.
public struct Asking: Sendable, Codable, Equatable {
    public var instructions: String
    public var words: String
    /// A picture of the page as the mask shows it, where its words aren't enough.
    public var picture: Data?
}

/// Whoever does the errand: Claude, or a test's stand-in.
@MainActor
public protocol Doing: AnyObject {
    /// The answer to the `turn`th request.
    func answer(_ asking: Asking, turn: Int) async throws -> Answer
}

/// Claude, on the person's own plan, each request a fresh one.
@MainActor
public final class Claude: Doing {
    private let provider: ClaudeProvider
    private let log: RequestLog

    public init(_ settings: ClaudeProvider.Settings, log: URL) throws {
        provider = ClaudeProvider(settings: settings)
        self.log = try RequestLog(url: log)
    }

    public func answer(_ asking: Asking, turn: Int) async throws -> Answer {
        let frame = asking.picture.map { Frame(png: $0, width: 0, height: 0) }
        return Answer(try await provider.answer(systemPrompt: asking.instructions, tool: Talk.tool, text: asking.words, frame: frame, brief: asking.words, step: turn, kind: "errand", log: log))
    }
}
