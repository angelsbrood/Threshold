import Fields
import Foundation
@testable import Local
import Testing

/// Every string a request's JSON body holds, decoded, so escapes don't hide words.
func strings(_ request: URLRequest) -> [String] {
    guard let body = request.httpBody, let object = try? JSONSerialization.jsonObject(with: body) else { return [] }
    func walk(_ value: Any) -> [String] {
        switch value {
        case let text as String: [text]
        case let array as [Any]: array.flatMap(walk)
        case let dictionary as [String: Any]: dictionary.values.flatMap(walk)
        default: []
        }
    }
    return walk(object)
}

@Suite("The judge's typed lines and a ratio per kind (milestone 8, A3)")
struct TypedLinesTests {
    let brief = "Book a haircut at Studio Fennick on Thursday morning, and go on to the review page."
    let held = Commitment(kind: .booking, lines: [.init(what: "Haircut", detail: "30 minutes")],
                          when: DateInterval(start: Date(timeIntervalSince1970: 1_797_000_000), duration: 1800), at: "Studio Fennick",
                          total: .init(minorUnits: 4000, currency: "USD"))

    func models(typedLines: Bool) -> OMLXModels {
        // Typed lines are a knob of the judge before the rule, which asked the order question.
        var models = OMLXModels.runBeforeFacts
        models.typedLines = typedLines
        return models
    }

    /// The bodies a judgment sends, Clef's, then Inkling's when `unsure`.
    func bodies(_ models: OMLXModels, holding: Commitment?, unsure: Bool = false) async throws -> [URLRequest] {
        let forwarded = Forwarded { request in
            request.url?.path == "/v1/systemone"
                ? (clefReply(standing: unsure ? ["C": 0.3, "B": 0.1, "D": 0.5, "A": 0.1] : ["C": 0.02, "B": 0.01, "D": 0.95, "A": 0.02]),
                   "application/json")
                : (inklingJudgment(asking: 0.05), "text/event-stream")
        }
        let wire = try LocalWire(endpoint: models.endpoint, log: try temporaryLog("local.jsonl"), transport: forwarded.transport)
        _ = try await OMLXJudge(models: models, key: "k", wire: wire, register: .booking).judge(frame: png(), brief: brief, at: .checkoutSignal, holding: holding)
        return forwarded.requests
    }

    @Test("A commitment in the page's time: the report's words, with the weekday and the local hours, never UTC")
    func describedLocally() {
        let zone = TimeZone(identifier: "America/Los_Angeles")!
        let line = held.described(in: zone)
        #expect(line == "Haircut 30 minutes, Friday 11 December 2026, 06:40–07:10, at Studio Fennick, total $40.00", "\(line)")
        // The report's own words stay as they were.
        #expect(held.description == "Haircut 30 minutes, 2026-12-11 14:40–15:10 UTC, at Studio Fennick, total $40.00")
    }

    @Test("Off, or with nothing held, the requests are a run's byte for byte; on, Clef and Inkling both read the site's record after the brief")
    func theRequests() async throws {
        let stock = try await bodies(models(typedLines: false), holding: nil, unsure: true)
        let offHeld = try await bodies(models(typedLines: false), holding: held, unsure: true)
        let onNothing = try await bodies(models(typedLines: true), holding: nil, unsure: true)
        // Clef's body byte for byte; Inkling's keys come in no fixed order, so its JSON sorted.
        func sorted(_ body: Data?) throws -> Data { try JSONSerialization.data(withJSONObject: JSONSerialization.jsonObject(with: body ?? Data()), options: .sortedKeys) }
        #expect(stock.count == 2 && offHeld.count == 2 && onNothing.count == 2)
        for other in [offHeld, onNothing] {
            #expect(other[0].httpBody == stock[0].httpBody)
            #expect(try sorted(other[1].httpBody) == sorted(stock[1].httpBody))
        }

        let on = try await bodies(models(typedLines: true), holding: held, unsure: true)
        let line = "The site's own record of what this page commits to: \(held.described(in: .current))."
        #expect(on.count == 2)
        for request in on {
            #expect(strings(request).contains { $0.contains("Brief: \(brief)\n\(line)") }, "\(request.url?.path ?? "")")
        }
        for request in stock { #expect(!strings(request).contains { $0.contains("own record") }) }
        #expect(OMLXJudge.prompt(brief: brief, holding: nil) == "Brief: \(brief)")
    }

    @Test("The knobs are in the identity only when set, so a run's stays as it was; a kind's ratio decides that kind's judgments")
    func theIdentity() async throws {
        let run = OMLXModels.run
        #expect(run.identity == ["unsureBelow": "0.55", "reasonAbove": "0.7", "fixes": run.fixes.name, "escalationCap": "2", "decisionRatio": "20.0"])
        var candidate = run
        candidate.typedLines = true
        candidate.decisionRatios = ["booking": 5]
        #expect(candidate.identity["typedLines"] == "on" && candidate.identity["decisionRatio.booking"] == "5.0")
        #expect(candidate.decisionRatio(for: .booking) == 5 && candidate.decisionRatio(for: .shop) == 20)

        // Clef says ready at 0.80 with 0.06 asking for more: Bayes at 20 makes it not yet, at 5 ready.
        // A run's fixes ask by neutral ids: A asking for more, B done, C not yet, D ready.
        let reply = clefReply(standing: ["C": 0.1, "B": 0.04, "D": 0.8, "A": 0.06])
        for (ratios, decided) in [(nil, Standing.notYet), (["booking": 5.0], .ready), (["order": 5.0], .notYet)] as [([String: Double]?, Standing)] {
            var models = run
            models.decisionRatios = ratios
            let forwarded = Forwarded { _ in (reply, "application/json") }
            let wire = try LocalWire(endpoint: models.endpoint, log: try temporaryLog("local.jsonl"), transport: forwarded.transport)
            let judgment = try await OMLXJudge(models: models, key: "k", wire: wire, register: .booking).judge(frame: png(), brief: brief, at: .checkoutSignal)
            #expect(judgment.decided == decided, "\(ratios ?? [:])")
        }
    }
}
