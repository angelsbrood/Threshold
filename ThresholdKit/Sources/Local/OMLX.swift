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
    /// A done reason Clef is less sure of than this is none: a run's line, apart from the
    /// cascade's, so Clef alone (`unsureBelow` 0) keeps a run's reasons (milestone 5, item 6).
    public var reasonAbove = 0.7
    /// The fixes Clef's requests carry (milestone 5, item 6): a run's are the chosen set.
    public var fixes = LocalFixes.chosen

    public init() {}

    /// The lines its answers are read by, which no request carries, and the fixes by name, which
    /// the requests' hash already covers: a configuration names them beside it (milestone 5,
    /// item 6).
    public var identity: [String: String] {
        ["unsureBelow": "\(unsureBelow)", "reasonAbove": "\(reasonAbove)", "fixes": fixes.name]
    }
}

/// Inkling writes the brief, reasoning before its guided answer (`.afterReasoning`: it skips
/// its reasoning under a grammar).
public struct OMLXBriefWriter: BriefWriter {
    public let name: String
    private let model: OMLXLanguageModel
    /// Held for as long as the writer is: the wire's registry holds it weakly, and a request
    /// whose wire has gone is refused.
    private let wire: LocalWire

    public init(models: OMLXModels, key: String, wire: LocalWire) {
        self.wire = wire
        name = models.reasoning
        model = OMLXLanguageModel(name: models.reasoning, url: models.endpoint, apiKey: key, additionalHeaders: wire.headers,
                                  structuredOutput: .afterReasoning, urlSessionConfiguration: LocalWire.configuration)
    }

    public func brief(for task: String, notes: [String]) async throws -> Brief {
        // With no notes, the instructions and the prompt are milestone 4's, byte for byte.
        let session = LanguageModelSession(model: model, instructions: notes.isEmpty ? Spec.brief : Spec.brief + "\n\n" + Spec.briefNotes)
        let prompt = notes.isEmpty ? task : Spec.briefPrompt(task: task, notes: notes)
        let answer = try await session.respond(to: prompt, generating: GeneratedBrief.self).content
        return Brief(text: answer.text, kept: answer.kept, dropped: answer.dropped, count: answer.count > 0 ? answer.count : nil)
    }
}

/// Inkling asked a prompt as it is (milestone 5, item 5: the general prompts' MTP acceptance):
/// no instructions and no schema, so no grammar, and MTP stays on.
public struct OMLXAnswerer: Sendable {
    public let name: String
    private let model: OMLXLanguageModel
    /// Held for as long as the answerer is, as the brief writer holds its own.
    private let wire: LocalWire

    public init(models: OMLXModels, key: String, wire: LocalWire) {
        self.wire = wire
        name = models.reasoning
        model = OMLXLanguageModel(name: models.reasoning, url: models.endpoint, apiKey: key, additionalHeaders: wire.headers,
                                  structuredOutput: .afterReasoning, urlSessionConfiguration: LocalWire.configuration)
    }

    public func answer(_ prompt: String) async throws -> String {
        try await LanguageModelSession(model: model).respond(to: prompt).content
    }
}

/// Clef judges the frame through `/v1/systemone`, and Inkling deliberates when Clef is less
/// sure than `unsureBelow`: the cascade in sequence (milestone 5, item 6). Clef answers its
/// spec's schema (`JudgeSpec`, the fixes'), DecisionFoundationModels' own rule reads that answer,
/// and Inkling gets its stock request, the one the package's cascade sent its deliberation.
public struct OMLXJudge: Judge {
    /// Which model answers. A run uses the cascade. Item 5's pass asks Clef and Inkling each on
    /// every frame, apart, and works the cascade out afterwards at any threshold: the cascade's
    /// deliberation answers the whole request without seeing Clef's answer.
    public enum Mode: Sendable {
        case cascade
        case clefAlone
        case inklingAlone
    }

    public let name: String
    private let clef: SystemOneLanguageModel
    private let inkling: OMLXLanguageModel
    private let unsureBelow: Double
    private let reasonAbove: Double
    private let spec: JudgeSpec
    private let mode: Mode
    /// Held for as long as the judge is, as the brief writer holds its own.
    private let wire: LocalWire

    public init(models: OMLXModels, key: String, wire: LocalWire, mode: Mode = .cascade) {
        self.wire = wire
        self.mode = mode
        spec = JudgeSpec(models.fixes.judge)
        let fixed = models.fixes == .stock || mode == .inklingAlone ? "" : " with fixes \(models.fixes.name)"
        name = switch mode {
        case .cascade: models.unsureBelow > 0 ? "\(models.decision)\(fixed), then \(models.reasoning) below \(models.unsureBelow)" : "\(models.decision) alone\(fixed)"
        case .clefAlone: "\(models.decision) alone\(fixed)"
        case .inklingAlone: "\(models.reasoning) alone"
        }
        clef = SystemOneLanguageModel(name: models.decision, url: models.endpoint, apiKey: key, server: .omlx, instructionsPlacement: spec.placement,
                                      additionalHeaders: wire.headers, urlSessionConfiguration: LocalWire.configuration)
        inkling = OMLXLanguageModel(name: models.reasoning, url: models.endpoint, apiKey: key, additionalHeaders: wire.headers,
                                    structuredOutput: .afterReasoning, urlSessionConfiguration: LocalWire.configuration)
        unsureBelow = models.unsureBelow
        reasonAbove = models.reasonAbove
    }

    /// Whether the cascade's rule at `below` sends this answer of Clef's (`Judgment.content`,
    /// under `spec`) to Inkling: DecisionFoundationModels' own rule, applied to the kept answer
    /// (probe 3), so an offline sweep escalates exactly as a run would.
    public static func unsure(_ content: String, below: Double, spec: JudgeSpec = .stock) throws -> Bool {
        try spec.unsure(content, below: below)
    }

    public func judge(frame: Data, brief: String, at point: DecisionPoint) async throws -> Judgment {
        let image = try Self.image(frame)
        if mode == .inklingAlone {
            var judgment = try await deliberate(image, brief: brief)
            judgment.escalated = true
            return judgment
        }
        let session = LanguageModelSession(model: clef, instructions: Spec.judge)
        let response = try await session.respond(schema: try spec.schema()) {
            "Brief: \(brief)"
            Attachment(image, orientation: .up)
        }
        var clefAnswers: String?
        if case .response(let entry)? = session.transcript.last {
            clefAnswers = entry.metadata[SystemOneLanguageModel.MetadataKey.answers]?.jsonString
        }
        let content = response.rawContent.jsonString
        guard mode == .cascade, try spec.unsure(content, below: unsureBelow) else {
            let (answer, blocked) = try spec.answer(response.rawContent)
            return Self.judgment(answer, blocked: blocked, clefAnswers: clefAnswers, content: content)
        }
        var judgment = try await deliberate(image, brief: brief)
        judgment.escalated = true
        judgment.clefAnswers = clefAnswers
        judgment.intuition = content
        return judgment
    }

    /// Clef alone under one of the framing harness's variants of this judge's spec (milestone 5,
    /// item 6): the eval's only. The isolated variant asks each question in a request of its own
    /// and merges the answers.
    public func framed(frame: Data, brief: String, _ variant: JudgeSpec.Variant) async throws -> Judgment {
        let image = try Self.image(frame)
        var parts: [GeneratedContent] = []
        for spec in variant.specs(spec.fixes) { parts.append(try await ask(image, brief: brief, spec)) }
        let (answer, blocked) = try JudgeSpec(spec.fixes, framing: variant.framing).answer(merging: parts)
        let content = parts.count == 1 ? parts[0].jsonString : "[" + parts.map(\.jsonString).joined(separator: ",") + "]"
        return Self.judgment(answer, blocked: blocked, clefAnswers: nil, content: content)
    }

    /// One of the framing harness's requests: Clef asked `spec`'s schema, as `judge` asks it.
    func ask(_ image: CGImage, brief: String, _ spec: JudgeSpec) async throws -> GeneratedContent {
        let session = LanguageModelSession(model: clef, instructions: Spec.judge)
        return try await session.respond(schema: try spec.schema()) {
            "Brief: \(brief)"
            Attachment(image, orientation: .up)
        }.rawContent
    }

    /// Inkling's judgment, stock under every fix.
    private func deliberate(_ image: CGImage, brief: String) async throws -> Judgment {
        let response = try await LanguageModelSession(model: inkling, instructions: Spec.judge).respond(generating: GeneratedJudgment.self) {
            "Brief: \(brief)"
            Attachment(image, orientation: .up)
        }
        return Self.judgment(response.content, blocked: nil, clefAnswers: nil, content: response.rawContent.jsonString)
    }

    static func judgment(_ answer: GeneratedJudgment, blocked: Double?, clefAnswers: String?, content: String) -> Judgment {
        let standing = answer.standing.value
        let vector = Dictionary(uniqueKeysWithValues: Standing.allCases.map { ($0.rawValue, answer.standing[$0]) })
        return Judgment(standing: standing, confidence: answer.standing[standing], overAsks: answer.overAsks.value,
                        toAgent: answer.toAgent.value, signIn: answer.signIn.value, orderMatches: answer.orderMatches.value,
                        standingVector: vector, clefAnswers: clefAnswers, content: content, blocked: blocked)
    }

    /// Clef alone, one choice: a reason it's less sure of than `reasonAbove` is none. Nothing
    /// escalates, since the general reason is always fair.
    public func reason(frame: Data, brief: String) async throws -> DoneReason? {
        let image = try Self.image(frame)
        let session = LanguageModelSession(model: clef, instructions: Spec.judge)
        let answer = try await session.respond(generating: GeneratedDoneReason.self) {
            "Brief: \(brief)"
            Attachment(image, orientation: .up)
        }.content
        let reason = answer.reason.value
        return answer.reason[reason] >= reasonAbove ? reason : nil
    }

    static func image(_ frame: Data) throws -> CGImage {
        guard let source = CGImageSourceCreateWithData(frame as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw LocalError.unreadableFrame }
        return image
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
    @Guide(description: Spec.BriefField.text)
    var text: String
    @Guide(description: Spec.BriefField.kept)
    var kept: [String]
    @Guide(description: Spec.BriefField.dropped)
    var dropped: [String]
    /// A number the grammar always asks for, rather than an optional it might always leave out.
    @Guide(description: Spec.BriefField.count)
    var count: Int
}

extension Standing: Outcome {
    public var criterion: String { Spec.criterion(self) }
}

extension DoneReason: Outcome {
    public var criterion: String { Spec.criterion(self) }
}

@Generable
struct GeneratedDoneReason {
    @Guide(description: Spec.Question.doneWhy)
    var reason: Choice<DoneReason>
}

@Generable
struct GeneratedJudgment {
    @Guide(description: Spec.Question.standing)
    var standing: Choice<Standing>
    @Guide(description: Spec.Question.overAsks)
    var overAsks: Probability
    @Guide(description: Spec.Question.toAgent)
    var toAgent: Probability
    @Guide(description: Spec.Question.signIn)
    var signIn: Probability
    @Guide(description: Spec.Question.orderMatches)
    var orderMatches: Probability
}
