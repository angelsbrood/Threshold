import Foundation
import Local
import MCP
import Providers

/// Claude in the planning seat (milestone 7, A4): outside, so it reads the brief alone, and
/// answers once with the plan through Claude Code's one-answer route, as a seat's request: the
/// budget first, the planner's request log armed as every agent's, its process tree followed, and
/// the ledger's line naming the planning seat.
@MainActor
public final class ClaudePlanner: PlanProvider, Overseer {
    public let provider: ClaudeProvider
    public let register: Register

    public init(provider: ClaudeProvider, register: Register) {
        self.provider = provider
        self.register = register
    }

    public var name: String { provider.name }

    /// The plan's one tool: the plan, as the instructions ask.
    nonisolated static var planTool: Tool {
        Tool(name: "plan", description: "The plan, as the instructions ask: its numbered steps, one a line.", inputSchema: .object([
            "type": "object",
            "properties": .object(["plan": .object(["type": "string", "description": "The numbered steps, one a line."])]),
            "required": .array([.string("plan")]),
            "additionalProperties": .bool(false),
        ]))
    }

    /// The planner's instructions, and that the answer is the tool call.
    nonisolated static func instructions(_ register: Register) -> String {
        PlanSpec.instructions(register) + "\nAnswer by calling the plan tool with the numbered steps, and nothing else."
    }

    /// The overseer's one tool: its answer, and the line when it steps in.
    nonisolated static var overseeTool: Tool {
        Tool(name: "oversee", description: "Your answer, as the instructions ask.", inputSchema: .object([
            "type": "object",
            "properties": .object([
                "answer": .object(["type": "string", "enum": .array([.string("go on"), .string("step in"), .string("stop")])]),
                "line": .object(["type": "string", "description": "With step in: one short sentence to the agent. Otherwise empty."]),
            ]),
            "required": .array([.string("answer"), .string("line")]),
            "additionalProperties": .bool(false),
        ]))
    }

    /// The overseer's answer through the oversee tool: step in needs a line, which is cut at
    /// `Oversight.maxLine`; one without words is unreadable, and goes on, counted.
    public private(set) var unreadable = 0

    public func oversee(_ request: OversightRequest, log: RequestLog, step: Int) async throws -> Oversight {
        let instructions = OverseeSpec.instructions(register).replacingOccurrences(of: "Answer with one line, and nothing else:", with: "Answer by calling the oversee tool:")
        let arguments = try await provider.answer(systemPrompt: instructions, tool: Self.overseeTool, text: OverseeSpec.prompt(request), frame: request.frame,
                                                  brief: request.brief, step: step, kind: "oversee", log: log)
        let line: String = if case .string(let line)? = arguments["line"] { line } else { "" }
        switch arguments["answer"] {
        case .string("go on")?: return .goOn
        case .string("stop")?: return .stop
        case .string("step in")?:
            if case .stepIn(let read)? = Oversight.read("STEP IN: " + line.split(whereSeparator: \.isNewline).joined(separator: " ")) { return .stepIn(read) }
            fallthrough
        default:
            unreadable += 1
            return .goOn
        }
    }

    public func plan(_ request: PlanRequest, log: RequestLog) async throws -> String {
        let text = PlanSpec.prompt(brief: request.brief)
        let arguments = try await provider.answer(systemPrompt: Self.instructions(register), tool: Self.planTool, text: text, brief: request.brief,
                                                  step: 1, kind: "plan", log: log)
        guard case .string(let written)? = arguments["plan"], let plan = PlanSpec.plan(from: written) else { throw OMLXPlanner.Failure.noPlan }
        return plan
    }
}
