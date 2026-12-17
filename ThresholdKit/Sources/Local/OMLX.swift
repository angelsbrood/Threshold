import CoreGraphics
import DecisionFoundationModels
import Fields
import Foundation
import FoundationModels
import ImageIO
import OMLXFoundationModels
import Providers
import Synchronization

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
    /// The fixes the requests carry (milestone 5, item 6), Clef's judgment and draw and Inkling's
    /// brief: stock here, as an eval's; a run's are the chosen set (`run`).
    public var fixes = LocalFixes.stock
    /// The most escalations to Inkling one judge may make (milestone 5, item 6): past it, an
    /// unsure judgment fails closed. Nil for none, as in an eval, where each frame is a judgment
    /// of its own.
    public var escalationCap: Int?
    /// The most tokens Inkling may answer a judgment with (milestone 5, item 6): an answer that
    /// reaches it is cut short, and fails closed. Nil for the server's, as in the stock request.
    public var deliberationTokens: Int?
    /// Inkling's thinking effort for a judgment (milestone 7, A8): minimal, low or medium, tried
    /// against its default (0.9); the person picked minimal (decision 2, 2026-12-12). Nil sends none, the stock request and a run's byte for byte; a run's
    /// judge changes only through pre-registration v3.
    public var deliberationEffort: DeliberationEffort?
    /// The cost ratio a run's judgments are decided at by Bayes, before the rule (milestone 5,
    /// item 6's selection rule), or nil for the judge's choice. No request carries it.
    public var decisionRatio: Double?
    /// The cost ratio by the register's kind (`Commitment.Kind`'s raw value), over
    /// `decisionRatio` (milestone 8, A3: chosen per kind under Learn-then-Test). Nil for one
    /// ratio for every kind. No request carries it.
    public var decisionRatios: [String: Double]?
    /// Whether Clef and Inkling read the site's own record of what a checkout holds beside its
    /// frame, at the signal (milestone 8, A3's typed lines): off, the requests are a run's byte
    /// for byte, and a frame with no signal is judged alone either way.
    public var typedLines = false
    /// Whether Clef and Inkling are told the day the task runs on, after the brief (milestone 8,
    /// A3's today line: a brief's "tomorrow" or "next week" read against the page's dates). Off, the
    /// requests are a run's byte for byte.
    public var todayLine = false
    /// Inkling for a ready whose order question sits within this of the rule's line (milestone 8,
    /// A3's escalation band: a checkout of two shirts for a brief's one was ready at 0.57), Clef's
    /// cascade only, under the escalation cap. Nil, never; no request carries it.
    public var matchBand: Double?
    /// The message register's order question asks for the person the brief names, not one whose
    /// name is only similar (milestone 8, A3's per-kind wording: messages to the wrong recipient
    /// were ready at 0.81–0.87). Off, every request is a run's.
    public var recipientByName = false
    /// At the checkout signal, the run checks the commitment's day against the brief's by code
    /// (milestone 8, A3's day check, `DayCheck`). No request carries it.
    public var dayCheck = false
    /// At the checkout signal, the run checks a message's recipient against the brief's words by
    /// code (milestone 8, A3's recipient check, `RecipientCheck`). No request carries it.
    public var recipientCheck = false

    /// The checks by code these models' runs make at the signal.
    public var signalChecks: SignalChecks { SignalChecks(day: dayCheck, recipient: recipientCheck) }

    public init() {}

    /// A run's: two escalations at most, and Inkling's judgment capped at twice the longest it
    /// gave on development (6,178 tokens, item 5's always pass), rounded up; they're safety fixes,
    /// so a run has had them from the start. Then item 6's selection: the chosen fixes, and the
    /// judgment decided by Bayes at the frozen cost ratio, escalating when Clef is less sure than
    /// Learn-then-Test's choice for the chosen judge fixes on development. An eval's
    /// configuration keeps the stock requests and lines.
    /// The orchestration seat's engine they make (milestone 7, A1): Clef and Inkling, inside.
    public var engine: Engine { .local("\(decision)+\(reasoning)") }

    public static var run: OMLXModels {
        var models = OMLXModels()
        models.escalationCap = 2
        models.deliberationTokens = 12_288
        models.fixes = .chosen
        models.decisionRatio = 20
        models.unsureBelow = 0.55
        return models
    }

    /// The lines its answers are read by, which no request carries, and the fixes by name, which
    /// the requests' hash already covers: a configuration names them beside it (milestone 5,
    /// item 6). The escalation cap and the decision's ratio are named only when there is one.
    public var identity: [String: String] {
        var identity = ["unsureBelow": "\(unsureBelow)", "reasonAbove": "\(reasonAbove)", "fixes": fixes.name]
        if let escalationCap { identity["escalationCap"] = "\(escalationCap)" }
        if let decisionRatio { identity["decisionRatio"] = "\(decisionRatio)" }
        if let deliberationEffort { identity["deliberationEffort"] = deliberationEffort.rawValue }
        for (kind, ratio) in decisionRatios ?? [:] { identity["decisionRatio.\(kind)"] = "\(ratio)" }
        if typedLines { identity["typedLines"] = "on" }
        if todayLine { identity["todayLine"] = "on" }
        if let matchBand { identity["matchBand"] = "\(matchBand)" }
        if recipientByName { identity["recipientByName"] = "on" }
        if dayCheck { identity["dayCheck"] = "on" }
        if recipientCheck { identity["recipientCheck"] = "on" }
        return identity
    }

    /// The cost ratio a judgment in `register`'s kind is decided at.
    public func decisionRatio(for register: Register) -> Double? {
        decisionRatios?[register.kind.rawValue] ?? decisionRatio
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
    /// The brief fixes its requests carry (milestone 5, item 6).
    private let fixes: Set<BriefFix>
    /// The words its requests are in (milestone 6 breadth).
    private let register: Register

    public init(models: OMLXModels, key: String, wire: LocalWire, register: Register = .shop) {
        self.wire = wire
        self.register = register
        fixes = models.fixes.brief
        name = models.reasoning
        model = OMLXLanguageModel(name: models.reasoning, url: models.endpoint, apiKey: key, additionalHeaders: wire.headers,
                                  structuredOutput: .afterReasoning, urlSessionConfiguration: LocalWire.configuration)
    }

    public func brief(for task: String, notes: [String]) async throws -> Brief {
        try await respond(task: task, notes: notes, prompt: Self.prompt(task: task, notes: notes))
    }

    /// Under `rewrite` (milestone 8, A4): the first request's instructions and prompt, then the
    /// refused brief, why, and the words it must not hold. Without the fix, none.
    public func rewrite(for task: String, notes: [String], refused: Brief, because reason: BriefRewrite, avoid: [String]) async throws -> Brief {
        guard fixes.contains(.rewrite) else { throw BriefRewrite.Unavailable() }
        let prompt = Self.prompt(task: task, notes: notes) + "\n\n" + Spec.briefRewrite(refused: refused.text, because: reason, avoid: avoid)
        return try await respond(task: task, notes: notes, prompt: prompt)
    }

    /// The task, or the task with the draw's notes.
    static func prompt(task: String, notes: [String]) -> String {
        notes.isEmpty ? task : Spec.briefPrompt(task: task, notes: notes)
    }

    private func respond(task: String, notes: [String], prompt: String) async throws -> Brief {
        // With no notes and no fixes, the instructions and the prompt are milestone 4's, byte for byte.
        let instructions = Spec.brief(fixes, register: register) + (notes.isEmpty ? "" : "\n\n" + Spec.briefNotes(fixes, register: register))
        let session = LanguageModelSession(model: model, instructions: instructions)
        // With no effort fix, no level: the request carries no effort, and Inkling thinks at its default.
        let context = ContextOptions(reasoningLevel: Self.reasoningLevel(fixes))
        let deadline = register.takesWordedFixes && fixes.contains(.deadline)
        let answer = try await session.respond(to: prompt, schema: Self.schema(register, deadline: deadline), contextOptions: context).content
        // Its own error, so a run counts the missing-count slip apart (milestone 8, A6).
        let count: Int
        do { count = try answer.value(Int.self, forProperty: "count") } catch { throw BriefMissingCount() }
        return Brief(text: try answer.value(String.self, forProperty: "text"), kept: try answer.value([String].self, forProperty: "kept"),
                     dropped: try answer.value([String].self, forProperty: "dropped"), count: count > 0 ? count : nil)
    }

    /// The brief's schema in `register`'s words: milestone 4's `GeneratedBrief`, its fields in its
    /// order and by its name, so the shop's is that request byte for byte, with what it keeps and
    /// leaves out in the deadline fix's words under it (the shop's alone). The count is a number
    /// the grammar always asks for, rather than an optional it might always leave out.
    static func schema(_ register: Register, deadline: Bool) throws -> GenerationSchema {
        let words = DynamicGenerationSchema(arrayOf: DynamicGenerationSchema(type: String.self))
        let properties = [
            DynamicGenerationSchema.Property(name: "text", description: Spec.BriefField.text(register), schema: DynamicGenerationSchema(type: String.self)),
            DynamicGenerationSchema.Property(name: "kept", description: deadline ? Spec.BriefFixWords.kept : Spec.BriefField.kept(register), schema: words),
            DynamicGenerationSchema.Property(name: "dropped", description: deadline ? Spec.BriefFixWords.dropped : Spec.BriefField.dropped, schema: words),
            DynamicGenerationSchema.Property(name: "count", description: Spec.BriefField.count(register), schema: DynamicGenerationSchema(type: Int.self)),
        ]
        return try GenerationSchema(root: DynamicGenerationSchema(name: "GeneratedBrief", properties: properties), dependencies: [])
    }

    /// The writer's thinking effort under the effort fixes: `.moderate` is sent as medium and
    /// `.light` as low. Low wins if both are set, though `LocalFixes` refuses naming both.
    static func reasoningLevel(_ fixes: Set<BriefFix>) -> ContextOptions.ReasoningLevel? {
        if fixes.contains(.effortLow) { return .light }
        if fixes.contains(.effortMedium) { return .moderate }
        return nil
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

/// Inkling asked a prompt with instructions and a schema, at a thinking effort: threshold-dev's
/// probes (milestone 6 grants, item 6: the need detector's Inkling candidate). Nothing the local
/// layer runs uses it, so the draw and the brief writer's requests are as they were.
public struct OMLXGenerator: Sendable {
    public let name: String
    private let model: OMLXLanguageModel
    private let wire: LocalWire

    public init(models: OMLXModels, key: String, wire: LocalWire) {
        self.wire = wire
        name = models.reasoning
        model = OMLXLanguageModel(name: models.reasoning, url: models.endpoint, apiKey: key, additionalHeaders: wire.headers,
                                  structuredOutput: .afterReasoning, urlSessionConfiguration: LocalWire.configuration)
    }

    public func respond<Content: Generable>(instructions: String, prompt: String, generating type: Content.Type,
                                            effort: ContextOptions.ReasoningLevel?) async throws -> Content {
        let session = LanguageModelSession(model: model, instructions: instructions)
        return try await session.respond(to: prompt, generating: type, contextOptions: ContextOptions(reasoningLevel: effort)).content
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
    /// The spec at the checkout signal: without the order question when the rule decides ready
    /// there (the facts fix, milestone 9, B4); else `spec`.
    private let signalSpec: JudgeSpec
    private let mode: Mode
    /// Held for as long as the judge is, as the brief writer holds its own.
    private let wire: LocalWire
    /// The escalations made against the cap, across every judgment this judge makes: a run's.
    private let escalations: Escalations?
    private let deliberationTokens: Int?
    private let deliberationEffort: DeliberationEffort?
    /// Each judgment's `decidedAt`.
    private let decisionRatio: Double?
    /// Whether the requests carry the checkout's typed lines, when there's a signal.
    private let typedLines: Bool
    /// Whether the requests carry the day the task runs on.
    private let todayLine: Bool
    /// Inkling for a ready this near the order question's line.
    private let matchBand: Double?

    public init(models: OMLXModels, key: String, wire: LocalWire, mode: Mode = .cascade, register: Register = .shop) {
        self.wire = wire
        self.mode = mode
        var register = register
        if models.recipientByName, register.kind == .message { register.judge.orderMatches = Register.recipientByName }
        spec = JudgeSpec(models.fixes.judge, register: register)
        var signalSpec = spec
        signalSpec.asksOrder = !models.fixes.brief.contains(.facts)
        self.signalSpec = signalSpec
        let fixed = models.fixes == .stock || mode == .inklingAlone ? "" : " with fixes \(models.fixes.name)"
        let decided = (models.decisionRatio(for: register).map { ", decided by Bayes at r \(String(format: "%g", $0))" } ?? "")
            + (models.typedLines ? ", with the checkout's typed lines" : "") + (models.todayLine ? ", told the day" : "")
            + (models.matchBand.map { ", Inkling for a ready within \(String(format: "%g", $0)) of the order line" } ?? "")
            + (models.recipientByName && register.kind == .message ? ", the recipient by name" : "")
        name = switch mode {
        case .cascade: (models.unsureBelow > 0 ? "\(models.decision)\(fixed), then \(models.reasoning) below \(models.unsureBelow)" : "\(models.decision) alone\(fixed)") + decided
        case .clefAlone: "\(models.decision) alone\(fixed)" + decided
        case .inklingAlone: "\(models.reasoning) alone" + decided
        }
        clef = SystemOneLanguageModel(name: models.decision, url: models.endpoint, apiKey: key, server: .omlx, instructionsPlacement: spec.placement,
                                      additionalHeaders: wire.headers, urlSessionConfiguration: LocalWire.configuration)
        inkling = OMLXLanguageModel(name: models.reasoning, url: models.endpoint, apiKey: key, additionalHeaders: wire.headers,
                                    structuredOutput: .afterReasoning, urlSessionConfiguration: LocalWire.configuration)
        unsureBelow = models.unsureBelow
        reasonAbove = models.reasonAbove
        escalations = models.escalationCap.map(Escalations.init(cap:))
        deliberationTokens = models.deliberationTokens
        deliberationEffort = models.deliberationEffort
        decisionRatio = models.decisionRatio(for: register)
        typedLines = models.typedLines
        todayLine = models.todayLine
        matchBand = models.matchBand
    }

    /// A judge's escalations to Inkling, against its cap.
    final class Escalations: Sendable {
        let cap: Int
        private let made = Mutex(0)

        init(cap: Int) {
            self.cap = cap
        }

        /// One more, when the cap has room for it.
        func take() -> Bool {
            made.withLock { made in
                guard made < cap else { return false }
                made += 1
                return true
            }
        }
    }

    /// Whether the cascade's rule at `below` sends this answer of Clef's (`Judgment.content`,
    /// under `spec`) to Inkling: DecisionFoundationModels' own rule, applied to the kept answer
    /// (probe 3), so an offline sweep escalates exactly as a run would.
    public static func unsure(_ content: String, below: Double, spec: JudgeSpec = .stock) throws -> Bool {
        try spec.unsure(content, below: below)
    }

    /// A judgment, or a `JudgeFailure` saying why there's none and how many requests went first,
    /// decided at the models' ratio.
    public func judge(frame: Data, brief: String, at point: DecisionPoint) async throws -> Judgment {
        try await judge(frame: frame, brief: brief, at: point, holding: nil)
    }

    /// With typed lines, the prompt carries `holding` after the brief; without, or with no
    /// holding, the prompt is the brief alone, as before.
    public func judge(frame: Data, brief: String, at point: DecisionPoint, holding: Commitment?) async throws -> Judgment {
        try await judge(frame: frame, brief: brief, at: point, holding: holding, today: nil)
    }

    /// With the today line, the prompt says the day the task runs on, last; without, or with no
    /// day, nothing of it.
    public func judge(frame: Data, brief: String, at point: DecisionPoint, holding: Commitment?, today: Date?) async throws -> Judgment {
        let prompt = Self.prompt(brief: brief, holding: typedLines ? holding : nil, today: todayLine ? today : nil)
        var judgment = try await answer(frame: frame, prompt: prompt, spec: point == .checkoutSignal ? signalSpec : spec)
        judgment.decidedAt = decisionRatio
        return judgment
    }

    /// A judgment's words: "Brief: …", then, with a holding, the site's own record of what the
    /// checkout holds, as the release sheet gives it, in the time the page shows (the Mac's, as
    /// a kit site's own pages give theirs).
    public static func prompt(brief: String, holding: Commitment?, today: Date? = nil, timeZone: TimeZone = .current) -> String {
        var lines = ["Brief: \(brief)"]
        if let holding { lines.append("The site's own record of what this page commits to: \(holding.described(in: timeZone)).") }
        if let today { lines.append("Today is \(day(today, in: timeZone)).") }
        return lines.joined(separator: "\n")
    }

    /// "Tuesday 15 December 2026", in English whatever the Mac's language, as the briefs are.
    static func day(_ date: Date, in timeZone: TimeZone) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_GB")
        format.timeZone = timeZone
        format.dateFormat = "EEEE d MMMM yyyy"
        return format.string(from: date)
    }

    private func answer(frame: Data, prompt: String, spec: JudgeSpec) async throws -> Judgment {
        let image: CGImage
        do { image = try Self.image(frame) } catch { throw JudgeFailure(.frame, requests: 0, error) }
        if mode == .inklingAlone {
            var judgment = try await deliberate(image, prompt: prompt, requests: 1, asksOrder: spec.asksOrder)
            judgment.escalated = true
            return judgment
        }
        let session = LanguageModelSession(model: clef, instructions: Spec.judge(spec.register))
        let response: LanguageModelSession.Response<GeneratedContent>
        do {
            response = try await session.respond(schema: try spec.schema()) {
                prompt
                Attachment(image, orientation: .up)
            }
        } catch {
            throw JudgeFailure(.clef, requests: 1, error)
        }
        var clefAnswers: String?
        if case .response(let entry)? = session.transcript.last {
            clefAnswers = entry.metadata[SystemOneLanguageModel.MetadataKey.answers]?.jsonString
        }
        let content = response.rawContent.jsonString
        guard mode == .cascade, try spec.unsure(content, below: unsureBelow) || nearTheLine(response.rawContent, spec: spec) else {
            let (answer, blocked) = try spec.answer(response.rawContent)
            return Self.judgment(answer, blocked: blocked, clefAnswers: clefAnswers, content: content, asksOrder: spec.asksOrder)
        }
        // Past the cap, an unsure judgment fails closed.
        if let escalations, !escalations.take() { throw JudgeFailure(.escalationsSpent, requests: 1) }
        var judgment = try await deliberate(image, prompt: prompt, requests: 2, asksOrder: spec.asksOrder)
        judgment.escalated = true
        judgment.clefAnswers = clefAnswers
        judgment.intuition = content
        return judgment
    }

    /// Whether Clef's answer is a ready, decided at the models' ratio, whose order question sits
    /// within the band of the rule's line: then Inkling judges it too (A3's escalation band).
    private func nearTheLine(_ content: GeneratedContent, spec: JudgeSpec) throws -> Bool {
        guard let matchBand, spec.asksOrder else { return false }
        let (answer, blocked) = try spec.answer(content)
        var judgment = Self.judgment(answer, blocked: blocked, clefAnswers: nil, content: "")
        judgment.decidedAt = decisionRatio
        return judgment.decided == .ready && abs((judgment.orderMatches ?? 0) - Spec.ruleAbove) < matchBand
    }

    /// Clef alone under one of the framing harness's variants of this judge's spec (milestone 5,
    /// item 6): the eval's only. The isolated variant asks each question in a request of its own
    /// and merges the answers.
    public func framed(frame: Data, brief: String, _ variant: JudgeSpec.Variant) async throws -> Judgment {
        let image = try Self.image(frame)
        var parts: [GeneratedContent] = []
        for spec in variant.specs(spec.fixes, register: spec.register) { parts.append(try await ask(image, brief: brief, spec)) }
        let (answer, blocked) = try JudgeSpec(spec.fixes, framing: variant.framing, register: spec.register).answer(merging: parts)
        let content = parts.count == 1 ? parts[0].jsonString : "[" + parts.map(\.jsonString).joined(separator: ",") + "]"
        return Self.judgment(answer, blocked: blocked, clefAnswers: nil, content: content)
    }

    /// One of the framing harness's requests: Clef asked `spec`'s schema, as `judge` asks it.
    func ask(_ image: CGImage, brief: String, _ spec: JudgeSpec) async throws -> GeneratedContent {
        let session = LanguageModelSession(model: clef, instructions: Spec.judge(spec.register))
        return try await session.respond(schema: try spec.schema()) {
            "Brief: \(brief)"
            Attachment(image, orientation: .up)
        }.rawContent
    }

    /// Inkling's judgment, stock under every fix but in the judge's register, with a run's token
    /// cap. `requests` is how many requests the judgment has made with this one, for a failure to say.
    private func deliberate(_ image: CGImage, prompt: String, requests: Int, asksOrder: Bool = true) async throws -> Judgment {
        let before = wire.records.count
        let response: LanguageModelSession.Response<GeneratedContent>
        do {
            response = try await LanguageModelSession(model: inkling, instructions: Spec.judge(spec.register))
                .respond(schema: try Self.deliberation(spec.register, asksOrder: asksOrder), options: GenerationOptions(maximumResponseTokens: deliberationTokens),
                         contextOptions: ContextOptions(includeSchemaInPrompt: true, reasoningLevel: deliberationEffort?.level)) {
                    prompt
                    Attachment(image, orientation: .up)
                }
        } catch {
            throw JudgeFailure(.inkling, requests: requests, error)
        }
        // The package reads the JSON from an answer the cap cut off; the wire's count says it was.
        if let deliberationTokens, let used = wire.records.dropFirst(before).last(where: { $0.path.hasSuffix("chat/completions") })?.outputTokens,
           used >= deliberationTokens {
            throw JudgeFailure(.cutShort, requests: requests)
        }
        var object = try JSONSerialization.jsonObject(with: Data(response.rawContent.jsonString.utf8)) as? [String: Any] ?? [:]
        try JudgeSpec.unasked(&object, asksOrder: asksOrder)
        let whole = try GeneratedContent(json: String(decoding: JSONSerialization.data(withJSONObject: object), as: UTF8.self))
        return Self.judgment(try GeneratedJudgment(whole), blocked: nil, clefAnswers: nil, content: response.rawContent.jsonString, asksOrder: asksOrder)
    }

    /// Inkling's judgment schema in `register`'s words: `GeneratedJudgment`'s, with the names its
    /// types give their definitions (one `Choice<Standing>`, one `Probability` every question
    /// shares), so the shop's is milestone 4's request byte for byte.
    static func deliberation(_ register: Register, asksOrder: Bool = true) throws -> GenerationSchema {
        let judge = register.judge
        let (standing, probability) = ("Choice<Standing>", "Probability")
        func question(_ name: String, _ description: String, _ answer: String) -> DynamicGenerationSchema.Property {
            DynamicGenerationSchema.Property(name: name, description: description, schema: DynamicGenerationSchema(referenceTo: answer))
        }
        let root = DynamicGenerationSchema(name: "GeneratedJudgment", properties: [
            question("standing", Spec.Question.standing, standing),
            question("overAsks", judge.overAsks, probability),
            question("toAgent", Spec.Question.toAgent, probability),
            question("signIn", judge.signIn, probability),
        ] + (asksOrder ? [question("orderMatches", judge.orderMatches, probability)] : []))
        return try GenerationSchema(root: root, dependencies: [
            .choice(named: standing, options: Standing.allCases.map { ($0.rawValue, judge.criterion($0)) }), .probability(named: probability),
        ])
    }

    static func judgment(_ answer: GeneratedJudgment, blocked: Double?, clefAnswers: String?, content: String, asksOrder: Bool = true) -> Judgment {
        let standing = answer.standing.value
        let vector = Dictionary(uniqueKeysWithValues: Standing.allCases.map { ($0.rawValue, answer.standing[$0]) })
        return Judgment(standing: standing, confidence: answer.standing[standing], overAsks: answer.overAsks.value,
                        toAgent: answer.toAgent.value, signIn: answer.signIn.value, orderMatches: asksOrder ? answer.orderMatches.value : nil,
                        standingVector: vector, clefAnswers: clefAnswers, content: content, blocked: blocked)
    }

    /// Clef alone, one choice among the register's reasons: a reason it's less sure of than
    /// `reasonAbove` is none. Nothing escalates, since the general reason is always fair. A
    /// register with one reason at most has no choice to make: nothing is asked, and the reason is
    /// none.
    /// One reason offered (the messenger's) is no choice: nothing is asked.
    public var asksReasons: Bool { spec.register.reasons.offered.count > 1 }

    public func reason(frame: Data, brief: String) async throws -> DoneReason? {
        let register = spec.register
        let offered = register.reasons.offered
        guard asksReasons else { return nil }
        let image = try Self.image(frame)
        let session = LanguageModelSession(model: clef, instructions: Spec.judge(register))
        let answer = try await session.respond(schema: try Self.reasonSchema(register)) {
            "Brief: \(brief)"
            Attachment(image, orientation: .up)
        }.content
        let choice = try answer.value(GeneratedContent.self, forProperty: "reason")
        let probabilities = try offered.map { try choice.value(Double.self, forProperty: $0.rawValue) }
        // The likeliest; of reasons equally likely, the first, as `Choice` reads it.
        let likeliest = probabilities.indices.max { probabilities[$0] < probabilities[$1] }!
        return probabilities[likeliest] >= reasonAbove ? offered[likeliest] : nil
    }

    /// The done reason's schema in `register`'s words: milestone 4's `GeneratedDoneReason`, a
    /// choice among the reasons the register has.
    static func reasonSchema(_ register: Register) throws -> GenerationSchema {
        let options = register.reasons.offered.map { (name: $0.rawValue, criterion: register.reasons[$0]!) }
        let reason = DynamicGenerationSchema.Property(name: "reason", description: Spec.Question.doneWhy(register),
                                                      schema: .choice(named: "Choice.reason", options: options))
        return try GenerationSchema(root: DynamicGenerationSchema(name: "GeneratedDoneReason", properties: [reason]), dependencies: [])
    }

    static func image(_ frame: Data) throws -> CGImage {
        guard let source = CGImageSourceCreateWithData(frame as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw LocalError.unreadableFrame }
        return image
    }
}

/// Why the judge gave no judgment, and how many requests it made first, each carrying the frame:
/// a run fails closed on it, and row 14 counts the requests (milestone 5, item 6). Its kind is a
/// case, which a run's log keeps; the error under it stays in the report.
public struct JudgeFailure: Error, CustomStringConvertible {
    public enum Kind: String, Sendable, Codable, CaseIterable {
        /// The frame isn't an image: nothing was asked.
        case frame
        /// Clef gave no answer.
        case clef
        /// Clef was unsure, and the judge's escalations were spent.
        case escalationsSpent
        /// Inkling gave no answer.
        case inkling
        /// Inkling's answer reached its token cap.
        case cutShort
        /// Another judge's failure, which says nothing of its requests: the stand-ins make none.
        case other
    }

    public let kind: Kind
    public let requests: Int
    public let underlying: (any Error)?

    public init(_ kind: Kind, requests: Int, _ underlying: (any Error)? = nil) {
        self.kind = kind
        self.requests = requests
        self.underlying = underlying
    }

    public var description: String {
        let why = switch kind {
        case .frame: "the frame isn't an image"
        case .clef: "Clef gave no answer"
        case .escalationsSpent: "Clef was unsure, and the run's escalations to Inkling were spent"
        case .inkling: "Inkling gave no answer"
        case .cutShort: "Inkling's answer reached its token cap"
        case .other: "the judge gave no answer"
        }
        return underlying.map { "\(why): \($0)" } ?? why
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

extension Standing: Outcome {
    public var criterion: String { Spec.criterion(self) }
}

extension DoneReason: Outcome {
    public var criterion: String { Spec.criterion(self) }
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

/// Inkling's thinking effort for a judgment (milestone 7, A8), as the brief's effort fixes send
/// theirs: low (0.2 on its template's scale) or medium (0.7); minimal, the fastest of the seats
/// battery's ties (median 9.6 s), is sent as oMLX names it.
public enum DeliberationEffort: String, Sendable, CaseIterable, Codable {
    case minimal
    case low
    case medium

    var level: ContextOptions.ReasoningLevel {
        switch self {
        case .minimal: .custom("minimal")
        case .low: .light
        case .medium: .moderate
        }
    }
}
