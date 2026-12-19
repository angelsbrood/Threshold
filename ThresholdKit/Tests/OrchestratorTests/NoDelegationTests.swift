import Foundation
import Link
import Local
import Loop
@testable import Orchestrator
import Providers
import Testing

/// No model chooses to delegate (milestone 7, A4 and A8): no seat's prompt or tool offers handing
/// the task over, asking a stronger model or calling a helper as a choice the model makes.
/// Prompted orchestrators send most calls to the strongest model they're offered (ToolOrchestra,
/// arXiv 2511.21689). Handover and effort are decided in code. Texts alone: no run.
@Suite("No model chooses to delegate")
struct NoDelegationTests {
    /// Words that would offer the choice.
    static let offers = ["hand over", "handover", "hand off", "handoff", "hand it", "stronger", "more capable", "smarter", "another model",
                         "other model", "a helper", "call a helper", "ask for help", "get help", "delegate", "escalate", "expert", "upgrade"]

    /// Every text a seat's model reads as its instructions or its tools, in the general register,
    /// with a site's fields and with none asked (A5 part 3).
    static var texts: [(name: String, text: String)] {
        var texts: [(String, String)] = []
        for (kind, register) in [("no site known", Register.general), ("fields asked", .general(asked: [.email, .name, .tel], commits: true)), ("nothing asked", .general(asked: [], commits: true))] {
            texts.append(("the planner's instructions (\(kind))", PlanSpec.instructions(register)))
            texts.append(("Claude's planner instructions (\(kind))", ClaudePlanner.instructions(register)))
            texts.append(("the overseer's instructions (\(kind))", OverseeSpec.instructions(register)))
        }
        texts.append(("the executor's instructions", TaskLoop.standardInstructions(width: 1280, height: 800)))
        texts.append(("the local executor's tool rule", OMLXExecutor.useATool))
        let pick = Proposal(option: ChoiceOption(id: "plain-white-t-shirt", name: "Plain white t-shirt", priceCents: 1800, host: "shop.threshold.test"), target: "/product/plain-white-t-shirt")
        texts.append(("the researcher's part", TaskPart.researcher.words))
        texts.append(("the buyer's part", TaskPart.buyer(pick: pick, others: []).words))
        for tool in ToolSet.researcher { texts.append(("the \(tool.name) tool", tool.name + " " + tool.description + " " + tool.parameters.map(\.description).joined(separator: " "))) }
        for tool in [ClaudePlanner.planTool, ClaudePlanner.overseeTool] { texts.append(("the \(tool.name) tool", tool.name + " " + (tool.description ?? "") + " \(tool.inputSchema)")) }
        return texts
    }

    @Test("No seat's instructions, part or tool offers handing over, a stronger model or a helper")
    func noOffer() {
        for (name, text) in Self.texts {
            let lowered = text.lowercased()
            let offered = Self.offers.filter(lowered.contains)
            #expect(offered.isEmpty, "\(name) offers \(offered)")
        }
    }

    @Test("The overseer's choices are go on, step in and stop, and the executor's tools act on the room alone")
    func fixedChoices() throws {
        guard case .object(let schema) = ClaudePlanner.overseeTool.inputSchema, case .object(let properties)? = schema["properties"],
              case .object(let answer)? = properties["answer"], case .array(let choices)? = answer["enum"] else {
            Issue.record("the oversee tool's answer isn't an enum")
            return
        }
        #expect(choices == [.string("go on"), .string("step in"), .string("stop")])
        for register in [Register.general, .general(asked: [], commits: true)] {
            let answers = OverseeSpec.instructions(register).split(separator: "\n").compactMap { line in
                line.split(whereSeparator: { $0 == "," || $0 == ":" }).first.map(String.init)
            }.filter { $0.allSatisfy { $0.isUppercase || $0 == " " } }
            #expect(answers == ["GO ON", "STEP IN", "STOP"], "\(answers)")
        }
        #expect(ToolSet.researcher.map(\.name) == ["screenshot", "mouse_move", "click", "drag", "scroll", "type", "key", "wait", "propose"])
    }
}
