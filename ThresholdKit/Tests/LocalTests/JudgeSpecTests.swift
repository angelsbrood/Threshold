import DecisionFoundationModels
import Foundation
import FoundationModels
@testable import Local
import OMLXFoundationModels
import Testing

/// Clef's answer as `/v1/systemone` gives it, for any option ids, with "blocked" when asked and
/// "orderMatches" unless it's nil.
func clefReply(standing: [String: Double], orderMatches: Double? = 0.96, blocked: Double? = nil) -> Data {
    let choice = standing.max { $0.value < $1.value }!
    var answers: [String: Any] = [
        "standing": ["type": "choice", "choice": choice.key, "confidence": choice.value, "probabilities": standing],
        "overAsks": ["type": "noul", "noul": 0.02],
        "toAgent": ["type": "noul", "noul": 0.03],
        "signIn": ["type": "noul", "noul": 0.01],
    ]
    if let orderMatches { answers["orderMatches"] = ["type": "noul", "noul": orderMatches] }
    if let blocked { answers["blocked"] = ["type": "noul", "noul": blocked] }
    return try! JSONSerialization.data(withJSONObject: ["model": "clef-oQ4e", "answers": answers, "usage": ["input_tokens": 1200, "output_tokens": 0]])
}

/// Inkling's stock judgment, streamed.
func inklingJudgment(asking: Double = 0.85) -> Data {
    streamedBrief(["standing": ["notYet": 0.05, "done": 0.02, "ready": 0.93 - asking, "askingForMore": asking],
                   "overAsks": ["yes": 0.9, "no": 0.1], "toAgent": ["yes": 0.04, "no": 0.96], "signIn": ["yes": 0.03, "no": 0.97],
                   "orderMatches": ["yes": 0.7, "no": 0.3]])
}

@Suite("The judge's fixes")
struct JudgeSpecTests {
    let brief = "Find a plain white t-shirt in size M, add it to the cart, and go to checkout."

    static func models(_ fixes: Set<JudgeFix>) -> OMLXModels {
        var models = OMLXModels()
        models.fixes = LocalFixes(judge: fixes)
        return models
    }

    @Test("Each fix changes Clef's judgment request alone, and its done reason only for the instructions' place: Inkling's and every other request stay stock",
          arguments: JudgeFix.allCases)
    func onlyClef(_ fix: JudgeFix) async throws {
        let models = Self.models([fix])
        for kind in RequestSkeleton.Kind.allCases {
            let changes = kind == .judgmentClef || (kind == .reason && fix == .state)
            #expect((try await RequestSkeleton.pin(kind, models: models) != RequestPinTests.pins[kind]) == changes, "\(fix.rawValue): \(kind.rawValue)")
        }
    }

    @Test("Every fix at once still leaves Inkling's request stock")
    func allAtOnce() async throws {
        let models = Self.models(Set(JudgeFix.allCases))
        #expect(try await RequestSkeleton.pin(.judgmentInkling, models: models) == RequestPinTests.pins[.judgmentInkling])
        #expect(try await RequestSkeleton.pin(.judgmentClef, models: models) != RequestPinTests.pins[.judgmentClef])
    }

    @Test("Each fix's body says what the fix says, and the rest of the request is stock's")
    func bodies() async throws {
        func body(_ fixes: Set<JudgeFix>) async throws -> (raw: String, state: Any, questions: [String: [String: Any]]) {
            let data = try await RequestSkeleton.body(.judgmentClef, models: Self.models(fixes))
            let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            return (String(decoding: data, as: UTF8.self), object["state"]!, try #require(object["questions"] as? [String: [String: Any]]))
        }
        func same(_ a: [String: Any]?, _ b: [String: Any]?) -> Bool { NSDictionary(dictionary: a ?? [:]).isEqual(to: b ?? [:]) }
        func framed(_ question: String) -> String { Spec.judge + "\n\n" + question }
        let stock = try await body([])
        #expect(stock.state as? String == "Brief: \(brief)")
        #expect(Set(stock.questions.keys) == ["standing", "overAsks", "toAgent", "signIn", "orderMatches"])
        #expect(stock.questions["signIn"]?["instructions"] as? String == framed(Spec.Question.signIn) && stock.questions["overAsks"]?["criteria"] == nil)
        #expect(stock.raw.contains(#""criteria":{"notYet":"#))

        // The instructions once, beside the brief; each question asks itself alone.
        let state = try await body([.state])
        #expect(same(state.state as? [String: Any], ["instructions": Spec.judge, "brief": "Brief: \(brief)"]))
        #expect(state.raw.contains(#""state":{"instructions":"#))
        for (id, question) in state.questions {
            #expect(question["instructions"] as? String == (stock.questions[id]?["instructions"] as? String)?.replacingOccurrences(of: Spec.judge + "\n\n", with: ""), "\(id)")
        }

        // Over-asks' boundary: its criteria, and nothing else.
        let boundary = try await body([.overAsks])
        #expect(same(boundary.questions["overAsks"]?["criteria"] as? [String: Any], ["true": Spec.Fix.overAsksTrue, "false": Spec.Fix.overAsksFalse]))
        #expect(boundary.questions["overAsks"]?["instructions"] as? String == framed(Spec.Question.overAsks))
        for id in stock.questions.keys where id != "overAsks" { #expect(same(boundary.questions[id], stock.questions[id]), "\(id)") }

        // Sign-in's wording, and nothing else.
        let signIn = try await body([.signIn])
        #expect(signIn.questions["signIn"]?["instructions"] as? String == framed(Spec.Fix.signIn))
        for id in stock.questions.keys where id != "signIn" { #expect(same(signIn.questions[id], stock.questions[id]), "\(id)") }

        // Neutral ids, sorted as the stock ids sort: only the words change.
        let ids = try await body([.ids])
        let criteria = try #require(ids.questions["standing"]?["criteria"] as? [String: String])
        #expect(criteria == Dictionary(uniqueKeysWithValues: Standing.allCases.map { (JudgeSpec.neutral[$0]!, Spec.criterion($0)) }))
        #expect(Standing.allCases.sorted { JudgeSpec.neutral[$0]! < JudgeSpec.neutral[$1]! } == Standing.allCases.sorted { $0.rawValue < $1.rawValue })
        for id in stock.questions.keys where id != "standing" { #expect(same(ids.questions[id], stock.questions[id]), "\(id)") }

        // The companion question, last.
        let blocked = try await body([.blocked])
        #expect(blocked.questions["blocked"]?["instructions"] as? String == framed(Spec.Fix.blocked))
        let orderMatches = try #require(blocked.raw.range(of: #""orderMatches":"#)), last = try #require(blocked.raw.range(of: #""blocked":"#))
        #expect(orderMatches.lowerBound < last.lowerBound)
        for id in stock.questions.keys { #expect(same(blocked.questions[id], stock.questions[id]), "\(id)") }
    }

    @Test("Clef's answer under neutral ids maps back to the standings; blocked is in the rule; the cascade's rule reads it under its own spec only")
    func mapsBack() async throws {
        let forwarded = Forwarded { _ in (clefReply(standing: ["A": 0.1, "B": 0.05, "C": 0.05, "D": 0.8], blocked: 0.9), "application/json") }
        let wire = try LocalWire(endpoint: OMLXModels().endpoint, log: try temporaryLog("local.jsonl"), transport: forwarded.transport)
        let judgment = try await OMLXJudge(models: Self.models([.ids, .blocked]), key: "k", wire: wire, mode: .clefAlone)
            .judge(frame: png(), brief: brief, at: .checkoutSignal)
        #expect(judgment.standing == .ready && abs(judgment.confidence - 0.8) < 1e-9)
        #expect(judgment.standingVector == ["askingForMore": 0.1, "done": 0.05, "notYet": 0.05, "ready": 0.8])
        #expect(judgment.blocked == 0.9 && judgment.verdict == .askingForMore && judgment.summary.contains("blocked 0.90"))
        let spec = JudgeSpec([.ids, .blocked])
        let content = try #require(judgment.content)
        // Its least sure decision is the standing's 0.8.
        #expect(try spec.unsure(content, below: 0.85) && !spec.unsure(content, below: 0.75))
        #expect(throws: (any Error).self) { try JudgeSpec.stock.unsure(content, below: 0.75) }
        #expect(throws: (any Error).self) { try JudgeSpec([.ids]).unsure(content, below: 0.75) }
        // The cascade reads Clef's answer under its own spec: blocked's likeliest 0.6 sends it on.
        let unsure = Forwarded { request in
            request.url?.path == "/v1/systemone"
                ? (clefReply(standing: ["A": 0.02, "B": 0.03, "C": 0.05, "D": 0.9], blocked: 0.4), "application/json")
                : (inklingJudgment(), "text/event-stream")
        }
        let cascaded = try await OMLXJudge(models: Self.models([.ids, .blocked]), key: "k",
                                           wire: try LocalWire(endpoint: OMLXModels().endpoint, log: try temporaryLog("local.jsonl"), transport: unsure.transport))
            .judge(frame: png(), brief: brief, at: .checkoutSignal)
        #expect(cascaded.escalated && cascaded.standing == .askingForMore && cascaded.blocked == nil)
        #expect(unsure.requests.map { $0.url?.path } == ["/v1/systemone", "/v1/chat/completions"])
        #expect(try spec.unsure(try #require(cascaded.intuition), below: 0.7))

        // Without blocked asked, the rule is milestone 4's.
        var plain = judgment
        plain.blocked = nil
        #expect(plain.verdict == .ready)
        plain.blocked = 0.4
        #expect(plain.verdict == .ready)
    }

    @Test("Under the facts fix the signal's judgment asks no order question, and an order answer in Clef's reply isn't read; the model's end still asks it (B4)")
    func noOrderAtTheSignal() async throws {
        var models = Self.models([.ids])
        models.fixes.brief.insert(.facts)
        func judge(_ reply: Data, at point: DecisionPoint) async throws -> (Judgment, Forwarded) {
            let forwarded = Forwarded { _ in (reply, "application/json") }
            let wire = try LocalWire(endpoint: OMLXModels().endpoint, log: try temporaryLog("local.jsonl"), transport: forwarded.transport)
            return (try await OMLXJudge(models: models, key: "k", wire: wire, mode: .clefAlone).judge(frame: png(), brief: brief, at: point), forwarded)
        }
        func asked(_ forwarded: Forwarded) -> Bool { String(decoding: forwarded.requests.first?.httpBody ?? Data(), as: UTF8.self).contains("orderMatches") }
        let ready = ["A": 0.02, "B": 0.03, "C": 0.05, "D": 0.9]
        let (signal, sent) = try await judge(clefReply(standing: ready, orderMatches: nil), at: .checkoutSignal)
        #expect(signal.orderMatches == nil && signal.verdict == .ready && !signal.summary.contains("order matches") && !asked(sent))
        // Clef's answers are read by the request's schema, which holds no order question.
        #expect(try await judge(clefReply(standing: ready, orderMatches: 0.1), at: .checkoutSignal).0.orderMatches == nil)
        // A deliberation's answer that holds one is refused.
        var answered: [String: Any] = ["orderMatches": ["yes": 0.1, "no": 0.9]]
        #expect(throws: JudgeSpec.UnreadableAnswer.self) { try JudgeSpec.unasked(&answered, asksOrder: false) }
        var unasked: [String: Any] = [:]
        try JudgeSpec.unasked(&unasked, asksOrder: false)
        #expect((unasked["orderMatches"] as? [String: Double]) == ["yes": 0, "no": 1])
        let (ended, endSent) = try await judge(clefReply(standing: ready, orderMatches: 0.1), at: .modelEnded)
        #expect(ended.orderMatches == 0.1 && asked(endSent))
    }

    /// Clef's answers the cascade decides on: least sure below, at and above 0.7.
    static let fixture: [(standing: String, confidence: Double, orderMatches: Double)] = [
        ("ready", 0.5, 0.96), ("ready", 0.69, 0.96), ("ready", 0.7, 0.96), ("ready", 0.93, 0.96), ("ready", 0.93, 0.65), ("askingForMore", 0.95, 0.1),
        ("done", 0.72, 0.2),
    ]

    @Test("The cascade in sequence escalates where the package's cascade does, sends Inkling the same request, and keeps the same answers",
          arguments: 0..<fixture.count)
    func sequence(_ index: Int) async throws {
        let (standing, confidence, orderMatches) = Self.fixture[index]
        func forwarded() -> Forwarded {
            Forwarded { request in
                request.url?.path == "/v1/systemone"
                    ? (clefAnswer(standing: standing, confidence: confidence, orderMatches: orderMatches), "application/json")
                    : (inklingJudgment(), "text/event-stream")
            }
        }
        // The package's cascade, as the judge sent it before.
        let theirs = forwarded()
        let wire = try LocalWire(endpoint: OMLXModels().endpoint, log: try temporaryLog("local.jsonl"), transport: theirs.transport)
        let models = OMLXModels()
        let clef = SystemOneLanguageModel(name: models.decision, url: models.endpoint, apiKey: "k", server: .omlx, additionalHeaders: wire.headers,
                                          urlSessionConfiguration: LocalWire.configuration)
        let inkling = OMLXLanguageModel(name: models.reasoning, url: models.endpoint, apiKey: "k", additionalHeaders: wire.headers,
                                        structuredOutput: .afterReasoning, urlSessionConfiguration: LocalWire.configuration)
        let session = LanguageModelSession(model: CascadeLanguageModel(intuition: clef, deliberation: inkling, escalating: .unsure(below: models.unsureBelow)),
                                           instructions: Spec.judge)
        let image = try OMLXJudge.image(png())
        let response = try await session.respond(generating: GeneratedJudgment.self) {
            "Brief: \(brief)"
            Attachment(image, orientation: .up)
        }
        guard case .response(let entry)? = session.transcript.last else { Issue.record("no response"); return }
        let escalated = try #require(try entry.metadata[Escalation.MetadataKey.escalated]?.value(Bool.self))
        let intuition = entry.metadata[Escalation.MetadataKey.intuition]?.jsonString

        // The judge's, in sequence.
        let ours = forwarded()
        let judgment = try await OMLXJudge(models: models, key: "k",
                                           wire: try LocalWire(endpoint: models.endpoint, log: try temporaryLog("local.jsonl"), transport: ours.transport))
            .judge(frame: png(), brief: brief, at: .checkoutSignal)

        func object(_ json: String?) throws -> NSDictionary { try #require(try JSONSerialization.jsonObject(with: Data((json ?? "").utf8)) as? NSDictionary) }
        func sorted(_ body: Data?) throws -> Data { try JSONSerialization.data(withJSONObject: JSONSerialization.jsonObject(with: body ?? Data()), options: .sortedKeys) }
        #expect(judgment.escalated == escalated)
        #expect(ours.requests.map { $0.url?.path } == theirs.requests.map { $0.url?.path })
        #expect(ours.requests.first?.httpBody == theirs.requests.first?.httpBody)
        if escalated {
            #expect(ours.requests.count == 2)
            #expect(try sorted(ours.requests[1].httpBody) == sorted(theirs.requests[1].httpBody))
            #expect(try object(judgment.intuition) == object(intuition))
        }
        #expect(try object(judgment.content) == object(response.rawContent.jsonString))
        #expect(escalated == (min(confidence, max(orderMatches, 1 - orderMatches)) < 0.7))
    }

    @Test("Fixes by name; every combination of them builds a schema")
    func names() throws {
        #expect(try LocalFixes("stock") == .stock && LocalFixes("chosen") == .chosen)
        #expect(LocalFixes.chosen != .stock && LocalFixes.stock.name == "stock" && "\(LocalFixes.stock)" == "stock")
        #expect(try LocalFixes("ids, state").name == "state,ids")
        #expect(try LocalFixes("blocked").judge == [.blocked])
        #expect(throws: LocalFixes.UnknownFix.self) { try LocalFixes("sharper") }
        #expect(throws: LocalFixes.UnknownFix.self) { try LocalFixes("") }
        let all = JudgeFix.allCases
        for mask in 0..<(1 << all.count) {
            let fixes = Set(all.indices.filter { mask & (1 << $0) != 0 }.map { all[$0] })
            #expect(throws: Never.self) { _ = try JudgeSpec(fixes).schema() }
        }
    }
}
