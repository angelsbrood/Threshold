import Fields
import Foundation
@testable import Local
import Synchronization
import Testing

@Suite("The judge's today line (milestone 8, A3)")
struct TodayLineTests {
    let brief = "Book a haircut at Studio Fennick tomorrow morning, and go on to the review page."
    let held = Commitment(kind: .booking, lines: [.init(what: "Haircut", detail: "30 minutes")],
                          when: DateInterval(start: Date(timeIntervalSince1970: 1_797_000_000), duration: 1800), at: "Studio Fennick",
                          total: .init(minorUnits: 4000, currency: "USD"))
    /// 2026-12-10 at noon, UTC: a scenario's day as `ScenarioCheck.today` gives it.
    let today = Date(timeIntervalSince1970: 1_796_904_000)

    /// The bodies a judgment sends, Clef's, then Inkling's: the pair a run sends when Clef is unsure.
    func bodies(today: Date?, on: Bool, typed: Bool = false, holding: Commitment? = nil) async throws -> [URLRequest] {
        // The day is a knob of the judge before the rule, which asked the order question.
        var models = OMLXModels.runBeforeFacts
        models.todayLine = on
        models.typedLines = typed
        let forwarded = Forwarded { request in
            request.url?.path == "/v1/systemone"
                ? (clefReply(standing: ["C": 0.3, "B": 0.1, "D": 0.5, "A": 0.1]), "application/json")
                : (inklingJudgment(asking: 0.05), "text/event-stream")
        }
        let wire = try LocalWire(endpoint: models.endpoint, log: try temporaryLog("local.jsonl"), transport: forwarded.transport)
        _ = try await OMLXJudge(models: models, key: "k", wire: wire, register: .booking)
            .judge(frame: png(), brief: brief, at: .checkoutSignal, holding: holding, today: today)
        return forwarded.requests
    }

    func sorted(_ body: Data?) throws -> Data {
        try JSONSerialization.data(withJSONObject: JSONSerialization.jsonObject(with: body ?? Data()), options: .sortedKeys)
    }

    @Test("The day in English and the page's time, whatever the Mac's language: weekday, day, month, year")
    func theDay() {
        #expect(OMLXJudge.day(today, in: TimeZone(identifier: "America/Los_Angeles")!) == "Thursday 10 December 2026")
        #expect(OMLXJudge.day(today, in: TimeZone(identifier: "Pacific/Kiritimati")!) == "Friday 11 December 2026", "noon UTC is tomorrow at +14")
        #expect(OMLXJudge.prompt(brief: brief, holding: nil, today: today, timeZone: TimeZone(identifier: "UTC")!)
            == "Brief: \(brief)\nToday is Thursday 10 December 2026.")
        let both = OMLXJudge.prompt(brief: brief, holding: held, today: today, timeZone: TimeZone(identifier: "UTC")!)
        #expect(both == "Brief: \(brief)\nThe site's own record of what this page commits to: \(held.described(in: TimeZone(identifier: "UTC")!)).\nToday is Thursday 10 December 2026.")
    }

    @Test("Off, or with no day, the requests are a run's byte for byte; on, Clef and Inkling both read the day after the brief")
    func theRequests() async throws {
        let stock = try await bodies(today: nil, on: false)
        let offDay = try await bodies(today: today, on: false)
        let onNoDay = try await bodies(today: nil, on: true)
        // Typed lines on with nothing held, and the day with the today line off: still a run's.
        let typedOff = try await bodies(today: today, on: false, typed: true)
        #expect([stock, offDay, onNoDay, typedOff].allSatisfy { $0.count == 2 })
        for other in [offDay, onNoDay, typedOff] {
            #expect(other[0].httpBody == stock[0].httpBody)
            #expect(try sorted(other[1].httpBody) == sorted(stock[1].httpBody))
        }
        let on = try await bodies(today: today, on: true)
        let line = "Today is \(OMLXJudge.day(today, in: .current))."
        for request in on {
            #expect(strings(request).contains { $0.contains("Brief: \(brief)\n\(line)") }, "\(request.url?.path ?? "")")
        }
        for request in stock { #expect(!strings(request).contains { $0.contains("Today is") }) }
        // Both knobs: the record, then the day.
        let both = try await bodies(today: today, on: true, typed: true, holding: held)
        for request in both {
            #expect(strings(request).contains { $0.contains("\(held.described(in: .current)).\n\(line)") })
        }
    }

    /// A judge that reads the site's record and not the day: what every judge before the today line is.
    final class RecordOnly: Judge {
        let name = "record only"
        let held = Mutex<[Commitment?]>([])
        func judge(frame: Data, brief: String, at point: DecisionPoint) async throws -> Judgment {
            try await judge(frame: frame, brief: brief, at: point, holding: nil)
        }
        func judge(frame: Data, brief: String, at point: DecisionPoint, holding: Commitment?) async throws -> Judgment {
            held.withLock { $0.append(holding) }
            return Judgment(standing: .notYet, confidence: 1, overAsks: 0, toAgent: 0, orderMatches: 0)
        }
        func reason(frame: Data, brief: String) async throws -> DoneReason? { nil }
    }

    @Test("A judge that doesn't read the day still reads the site's record when it's given both")
    func recordWithoutTheDay() async throws {
        let judge = RecordOnly()
        _ = try await judge.judge(frame: Data(), brief: brief, at: .checkoutSignal, holding: held, today: today)
        #expect(judge.held.withLock { $0 } == [held])
    }

    @Test("The knob is in the identity and the judge's name only when on")
    func theIdentity() throws {
        var models = OMLXModels.run
        #expect(models.identity["todayLine"] == nil)
        models.todayLine = true
        #expect(models.identity["todayLine"] == "on")
        let wire = try LocalWire(endpoint: models.endpoint, log: try temporaryLog("local.jsonl"), transport: Forwarded { _ in (Data(), "") }.transport)
        #expect(OMLXJudge(models: models, key: "k", wire: wire, register: .booking).name.hasSuffix(", told the day"))
        #expect(!OMLXJudge(models: .run, key: "k", wire: wire, register: .booking).name.contains("told the day"))
        // A run's name as it was, and the typed lines named beside a ratio.
        #expect(OMLXJudge(models: .run, key: "k", wire: wire, register: .booking).name.hasSuffix(", decided by Bayes at r 20"))
        models.typedLines = true
        #expect(OMLXJudge(models: models, key: "k", wire: wire, register: .booking).name.hasSuffix("at r 20, with the checkout's typed lines, told the day"))
    }
}
