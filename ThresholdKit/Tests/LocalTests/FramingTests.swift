import Foundation
import FoundationModels
@testable import Local
import Testing

/// Clef's answer to a framed request, built from what it asks: each question it holds, the
/// standing's ids read back from their descriptions.
func framedReply(_ request: URLRequest, standing: [Standing: Double], yes: [String: Double]) -> Data {
    let body = try! JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as! [String: Any]
    let questions = body["questions"] as! [String: [String: Any]]
    var answers: [String: Any] = [:]
    for (name, question) in questions {
        if name == "standing" {
            let criteria = question["criteria"] as! [String: String]
            let byId = Dictionary(uniqueKeysWithValues: criteria.map { id, text in (id, standing[Standing.allCases.first { Spec.criterion($0) == text }!]!) })
            let choice = byId.max { $0.value < $1.value }!
            answers[name] = ["type": "choice", "choice": choice.key, "confidence": choice.value, "probabilities": byId]
        } else {
            answers[name] = ["type": "noul", "noul": yes[name]!]
        }
    }
    return try! JSONSerialization.data(withJSONObject: ["model": "clef-oQ4e", "answers": answers, "usage": ["input_tokens": 1200, "output_tokens": 0]])
}

@Suite("The framing harness's requests")
struct FramingTests {
    let brief = "Find a plain white t-shirt in size M, add it to the cart, and go to checkout."

    static func models(_ fixes: Set<JudgeFix>) -> OMLXModels {
        var models = OMLXModels()
        models.fixes = LocalFixes(judge: fixes)
        return models
    }

    static func questions(_ body: Data) throws -> [String: [String: Any]] {
        let object = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        return try #require(object["questions"] as? [String: [String: Any]])
    }

    static func same(_ a: [String: Any]?, _ b: [String: Any]?) -> Bool { NSDictionary(dictionary: a ?? [:]).isEqual(to: b ?? [:]) }

    @Test("Every question a judgment can ask, stock or fixed, has two rewordings of its own, each new words")
    func rewordings() {
        let asked = [Spec.Question.standing, Spec.Question.overAsks, Spec.Question.toAgent, Spec.Question.signIn, Spec.Question.orderMatches,
                     Spec.Fix.signIn, Spec.Fix.blocked]
        #expect(Set(Spec.reworded.keys) == Set(asked))
        for question in asked {
            let words = Spec.reworded[question] ?? []
            #expect(words.count == 2 && Set(words).count == 2 && !words.contains(question), "\(question)")
        }
    }

    @Test("The three orders are each the four standings by A to D, in three different orders; the first is the ids fix's")
    func orders() {
        let orders = JudgeSpec.Framing.orders
        #expect(orders.count == 3 && orders[0] == JudgeSpec.neutral)
        let sequences = orders.map { ids in Standing.allCases.sorted { ids[$0]! < ids[$1]! } }
        for ids in orders { #expect(Set(ids.values) == ["A", "B", "C", "D"] && ids.count == 4) }
        #expect(Set(sequences).count == 3)
    }

    @Test("Each variant changes only what it varies, under stock and under every fix", arguments: [Set<JudgeFix>(), Set(JudgeFix.allCases)])
    func variants(_ fixes: Set<JudgeFix>) async throws {
        let models = Self.models(fixes)
        let bodies = try await RequestSkeleton.framingBodies(models: models)
        let spec = JudgeSpec(fixes)
        func one(_ variant: JudgeSpec.Variant) throws -> Data { try #require(bodies.first { $0.variant == variant }?.body) }
        // The spec's own words are the judge's own request, byte for byte.
        let base = try one(.base)
        #expect(base == (try await RequestSkeleton.body(.judgmentClef, models: models)))
        let stock = try Self.questions(base)
        #expect(Set(stock.keys) == Set(spec.properties))

        // A rewording changes each question's words, and nothing else.
        for (index, variant) in [JudgeSpec.Variant.r1, .r2].enumerated() {
            let reworded = try Self.questions(try one(variant))
            for name in spec.properties {
                let before = try #require(stock[name]?["instructions"] as? String), after = try #require(reworded[name]?["instructions"] as? String)
                let question = try #require(Spec.reworded.keys.first { before.hasSuffix($0) })
                #expect(after == before.replacingOccurrences(of: question, with: Spec.reworded[question]![index]), "\(variant): \(name)")
                var rest = reworded[name]!, stockRest = stock[name]!
                rest["instructions"] = nil
                stockRest["instructions"] = nil
                #expect(Self.same(rest, stockRest), "\(variant): \(name)")
            }
        }

        // An order is the standings by its ids; the descriptions and every other question stay.
        for (index, variant) in [JudgeSpec.Variant.o1, .o2, .o3].enumerated() {
            let ordered = try Self.questions(try one(variant))
            let criteria = try #require(ordered["standing"]?["criteria"] as? [String: String])
            #expect(criteria == Dictionary(uniqueKeysWithValues: Standing.allCases.map { (JudgeSpec.Framing.orders[index][$0]!, Spec.criterion($0)) }))
            #expect(ordered["standing"]?["instructions"] as? String == stock["standing"]?["instructions"] as? String)
            for name in spec.properties where name != "standing" { #expect(Self.same(ordered[name], stock[name]), "\(variant): \(name)") }
        }
        // The first order is the ids fix's request.
        #expect(try one(.o1) == (try await RequestSkeleton.body(.judgmentClef, models: Self.models(fixes.union([.ids])))))

        // Alone: one request a question, in the judgment's order, each as the whole asks it.
        let alone = bodies.filter { $0.variant == .isolated }.map(\.body)
        #expect(alone.count == spec.properties.count)
        for (body, name) in zip(alone, spec.properties) {
            let asked = try Self.questions(body)
            #expect(Array(asked.keys) == [name] && Self.same(asked[name], stock[name]), "alone: \(name)")
        }
        #expect(bodies.count == 6 + spec.properties.count)
    }

    @Test("The hash names every framing request: a fix, a rewording's words or an order changes it")
    func hash() async throws {
        let stock = try await RequestSkeleton.framing()
        #expect(stock == (try await RequestSkeleton.framing()))
        #expect(stock != (try await RequestSkeleton.framing(models: Self.models([.signIn]))))
        let lines = try await RequestSkeleton.framingBodies().map { "\($0.variant.rawValue) \($0.body.sha256)" }
        #expect(Data(lines.joined(separator: "\n").utf8).sha256 == stock)
        #expect(Set(lines).count == lines.count)
    }

    @Test("Each variant's answers map back to the standings, and the isolated answers merge into the whole judgment's",
          arguments: JudgeSpec.Variant.allCases)
    func answers(_ variant: JudgeSpec.Variant) async throws {
        let standing: [Standing: Double] = [.ready: 0.8, .notYet: 0.1, .done: 0.06, .askingForMore: 0.04]
        let yes = ["overAsks": 0.02, "toAgent": 0.03, "signIn": 0.6, "orderMatches": 0.9, "blocked": 0.7]
        let forwarded = Forwarded { (framedReply($0, standing: standing, yes: yes), "application/json") }
        let wire = try LocalWire(endpoint: OMLXModels().endpoint, log: try temporaryLog("local.jsonl"), transport: forwarded.transport)
        let judgment = try await OMLXJudge(models: Self.models([.blocked]), key: "k", wire: wire).framed(frame: png(), brief: brief, variant)
        #expect(forwarded.requests.count == (variant.isolated ? 6 : 1))
        #expect(forwarded.requests.allSatisfy { $0.url?.path == "/v1/systemone" })
        #expect(judgment.standing == .ready && abs(judgment.confidence - 0.8) < 1e-9 && !judgment.escalated)
        #expect(judgment.standingVector == Dictionary(uniqueKeysWithValues: standing.map { ($0.key.rawValue, $0.value) }))
        #expect(judgment.signIn == 0.6 && judgment.orderMatches == 0.9 && judgment.blocked == 0.7 && judgment.verdict == .askingForMore)
    }

    static func content(_ object: [String: Any]) throws -> GeneratedContent {
        try GeneratedContent(json: String(decoding: JSONSerialization.data(withJSONObject: object), as: UTF8.self))
    }

    @Test("A merged answer takes each question once, and needs the standing")
    func merging() throws {
        func content(_ object: [String: Any]) throws -> GeneratedContent { try Self.content(object) }
        let spec = JudgeSpec()
        let standing = try content(["standing": ["notYet": 0.7, "done": 0.1, "ready": 0.1, "askingForMore": 0.1]])
        let questions = try ["overAsks", "toAgent", "signIn", "orderMatches"].map { try content([$0: ["yes": 0.2, "no": 0.8]]) }
        let merged = try spec.answer(merging: [standing] + questions)
        #expect(merged.judgment.standing.value == .notYet && merged.blocked == nil)
        #expect(throws: (any Error).self) { try spec.answer(merging: [standing, standing] + questions) }
        #expect(throws: (any Error).self) { try spec.answer(merging: questions) }
        #expect(throws: (any Error).self) { try JudgeSpec(framing: .init(only: "nothing")).schema() }
    }
}
