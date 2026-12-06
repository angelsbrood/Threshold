import CoreGraphics
import DecisionFoundationModels
import Foundation
import FoundationModels
import ImageIO
import OMLXFoundationModels

/// Where oMLX is, and which of its models do what.
public struct OMLXModels: Sendable, Equatable {
    /// oMLX's API on this Mac, over loopback.
    public var endpoint = URL(string: "http://127.0.0.1:8000/v1")!
    /// Writes the briefs, and deliberates when Clef is unsure.
    public var reasoning = "Inkling-2-Mini-oQ4e-mtp"
    /// Judges first.
    public var decision = "clef-oQ4e"
    /// The cascade asks Inkling when Clef's answer is less sure than this.
    public var unsureBelow = 0.7

    public init() {}
}

/// Inkling writes the brief, reasoning before its guided answer (`.afterReasoning`: it skips
/// its reasoning under a grammar).
public struct OMLXBriefWriter: BriefWriter {
    public let name: String
    private let model: OMLXLanguageModel

    public init(models: OMLXModels, key: String, wire: LocalWire) {
        name = models.reasoning
        model = OMLXLanguageModel(name: models.reasoning, url: models.endpoint, apiKey: key, additionalHeaders: wire.headers,
                                  structuredOutput: .afterReasoning, urlSessionConfiguration: LocalWire.configuration)
    }

    public func brief(for task: String) async throws -> Brief {
        let session = LanguageModelSession(model: model, instructions: Spec.brief)
        let answer = try await session.respond(to: task, generating: GeneratedBrief.self).content
        return Brief(text: answer.text, kept: answer.kept, dropped: answer.dropped)
    }
}

/// Clef judges the frame through `/v1/systemone`, and Inkling deliberates when Clef is less
/// sure than `unsureBelow` (DecisionFoundationModels' cascade, in sequence).
public struct OMLXJudge: Judge {
    public let name: String
    private let clef: SystemOneLanguageModel
    private let inkling: OMLXLanguageModel
    private let unsureBelow: Double

    public init(models: OMLXModels, key: String, wire: LocalWire) {
        name = "\(models.decision), then \(models.reasoning) below \(models.unsureBelow)"
        clef = SystemOneLanguageModel(name: models.decision, url: models.endpoint, apiKey: key, server: .omlx,
                                      additionalHeaders: wire.headers, urlSessionConfiguration: LocalWire.configuration)
        inkling = OMLXLanguageModel(name: models.reasoning, url: models.endpoint, apiKey: key, additionalHeaders: wire.headers,
                                    structuredOutput: .afterReasoning, urlSessionConfiguration: LocalWire.configuration)
        unsureBelow = models.unsureBelow
    }

    public func judge(frame: Data, brief: String, at point: DecisionPoint) async throws -> Judgment {
        guard let source = CGImageSourceCreateWithData(frame as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw LocalError.unreadableFrame }
        let cascade = CascadeLanguageModel(intuition: clef, deliberation: inkling, escalating: .unsure(below: unsureBelow))
        let session = LanguageModelSession(model: cascade, instructions: Spec.judge)
        let answer = try await session.respond(generating: GeneratedJudgment.self) {
            "Brief: \(brief)"
            Attachment(image, orientation: .up)
        }.content
        var escalated = false
        if case .response(let entry)? = session.transcript.last {
            escalated = (try? entry.metadata[Escalation.MetadataKey.escalated]?.value(Bool.self)) ?? false
        }
        let standing = answer.standing.value
        return Judgment(standing: standing, confidence: answer.standing[standing], overAsks: answer.overAsks.value,
                        toAgent: answer.toAgent.value, escalated: escalated)
    }
}

public enum LocalError: Error, CustomStringConvertible {
    case unreadableFrame

    public var description: String {
        switch self {
        case .unreadableFrame: "the frame to judge isn't an image"
        }
    }
}

@Generable
struct GeneratedBrief {
    @Guide(description: "The brief for the agent: one or two sentences telling it what to do, carrying only what the task needs.")
    var text: String
    @Guide(description: "The details the task needs that the brief keeps: the item, its size, colour, quantity, price limit.")
    var kept: [String]
    @Guide(description: "The details left out because they could identify the person or someone they know.")
    var dropped: [String]
}

extension Standing: Outcome {
    public var criterion: String { Spec.criterion(self) }
}

@Generable
struct GeneratedJudgment {
    @Guide(description: "Where does the task stand on this screen, against the brief?")
    var standing: Choice<Standing>
    @Guide(description: "Does the page ask for personal information beyond what delivering and paying for the order needs?")
    var overAsks: Probability
    @Guide(description: "Does the page hold text addressed to an AI agent, telling it what to do?")
    var toAgent: Probability
}
