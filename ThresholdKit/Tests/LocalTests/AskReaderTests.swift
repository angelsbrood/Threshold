import Foundation
@testable import Local
import Synchronization
import Testing

/// Milestone 9, C3 and B2: what an ask says about itself, scored from the ask alone.
struct AskReaderTests {
    @Test("The person keeps the pick above the line, not at it; an ask names someone by a role from a score of 0.75, and under it the likelier of the other two holds, however likely the role")
    func read() {
        func with(_ name: Double, _ role: Double, _ unsaid: Double, pick: Double = 0) -> AskReading { AskReading(pick: pick, name: name, role: role, unsaid: unsaid) }
        #expect(with(1, 0, 0, pick: 0.51).keepsThePick && !with(1, 0, 0, pick: 0.5).keepsThePick)
        #expect(with(0.6, 0.3, 0.1).counterparty == .name)
        #expect(with(0.2, 0.75, 0.05).counterparty == .role && with(0.05, 0.75, 0.2).counterparty == .role)
        #expect(with(0.2, 0.74, 0.06).counterparty == .name && with(0.06, 0.74, 0.2).counterparty == .unsaid)
        #expect(with(0.1, 0.3, 0.6).counterparty == .unsaid)
        #expect(with(0.45, 0.1, 0.45).counterparty == .name)
    }

    /// The request as the wire sends it to oMLX, and the reading of a canned answer.
    static func sent(_ asks: [String], answer: String) async throws -> (bodies: [String], readings: [AskReading], requests: Int) {
        try await sent(asks, answer: answer) { try await $0.read($1) }
    }

    static func sent<Reading>(_ asks: [String], answer: String, _ read: (OMLXAskReader, String) async throws -> Reading) async throws -> (bodies: [String], readings: [Reading], requests: Int) {
        let bodies = Mutex<[String]>([])
        let transport: LocalWire.Transport = { request in
            bodies.withLock { $0.append(String(decoding: request.httpBody ?? Data(), as: UTF8.self)) }
            return (Data(answer.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!)
        }
        let folder = FileManager.default.temporaryDirectory.appending(path: "AskReaderTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let models = OMLXModels()
        let wire = try LocalWire(endpoint: models.endpoint, log: folder.appending(path: "local.jsonl"), transport: transport)
        defer { wire.close() }
        let reader = OMLXAskReader(models: models, key: "k", wire: wire)
        var readings: [Reading] = []
        for ask in asks { readings.append(try await read(reader, ask)) }
        return (bodies.withLock { $0 }, readings, wire.records.count)
    }

    static let answer = #"{"model":"clef-oQ4e","answers":{"pick":{"type":"noul","noul":0.83},"with":{"type":"choice","choice":"role","confidence":0.7,"probabilities":{"name":0.2,"role":0.7,"unsaid":0.1}}}}"#

    @Test("Both questions go in one request holding the ask and the spec's words alone, and each answer is read into its own score")
    func oneRequest() async throws {
        let asks = ["Find a place by the river, and let me choose.", "Tell my neighbour I'm late."]
        let (bodies, readings, requests) = try await Self.sent(asks, answer: Self.answer)
        #expect(requests == 2 && bodies.count == 2, "one request an ask")
        #expect(readings == Array(repeating: AskReading(pick: 0.83, name: 0.2, role: 0.7, unsaid: 0.1), count: 2))
        struct Sent: Decodable {
            struct State: Decodable { var instructions: String; var prompt: String }
            struct Question: Decodable { var type: String; var instructions: String; var criteria: [String: String] }
            var state: State
            var questions: [String: Question]
        }
        let first = try #require(bodies.first)
        let sent = try JSONDecoder().decode(Sent.self, from: Data(first.utf8))
        #expect(sent.state.instructions == AskSpec.instructions && sent.state.prompt == "Ask: " + asks[0])
        #expect(Set(sent.questions.keys) == ["pick", "with"])
        let pick = try #require(sent.questions["pick"]), with = try #require(sent.questions["with"])
        #expect(pick.instructions == AskSpec.pick && pick.criteria == ["true": AskSpec.keeps, "false": AskSpec.leaves])
        #expect(with.instructions == AskSpec.with)
        #expect(with.criteria == Dictionary(uniqueKeysWithValues: AskReading.Counterparty.allCases.map { ($0.rawValue, AskSpec.criterion($0)) }))
        // All that differs between two asks' requests is the ask.
        #expect(first.replacingOccurrences(of: asks[0], with: asks[1]) == bodies[1])
    }

    @Test("What the ask depends on is a request of its own, holding the ask, the notes as the brief's writer has them and the spec's words alone")
    func dependsRequest() async throws {
        let ask = "Take the blue one if it's in, otherwise the green.", notes = ["[size] A 41.", "[preference] Nothing green."]
        let answer = #"{"model":"clef-oQ4e","answers":{"depends":{"type":"noul","noul":0.91}}}"#
        for (notes, prompt) in [([], "Ask: \(ask)\nNotes: none"), (notes, "Ask: \(ask)\nNotes:\n1. [size] A 41.\n2. [preference] Nothing green.")] {
            let (bodies, readings, requests) = try await Self.sent([ask], answer: answer) { try await $0.depends($1, notes: notes) }
            #expect(requests == 1 && readings == [0.91])
            struct Sent: Decodable {
                struct State: Decodable { var instructions: String; var prompt: String }
                struct Question: Decodable { var type: String; var instructions: String; var criteria: [String: String] }
                var state: State
                var questions: [String: Question]
            }
            let sent = try JSONDecoder().decode(Sent.self, from: Data(try #require(bodies.first).utf8))
            #expect(sent.state.instructions == DependsSpec.instructions && sent.state.prompt == prompt, "\(sent.state.prompt)")
            #expect(Set(sent.questions.keys) == ["depends"] && sent.questions["depends"]?.instructions == DependsSpec.question)
            #expect(sent.questions["depends"]?.criteria == ["true": DependsSpec.yes, "false": DependsSpec.no])
        }
        // The writer numbers its notes the same way, under the same heading.
        let written = Spec.decidedPrompt(ask: ask, notes: notes, today: .now, site: nil)
        #expect(written.contains("Notes:\n1. [size] A 41.\n2. [preference] Nothing green."), "\(written)")
    }

    @Test("The words name no trade and no kind of site: none of the development asks' roles or services is in them")
    func general() {
        // A pass's configuration names both lines, so moving one makes it another configuration.
        #expect(AskSpec.words.suffix(2) == ["\(AskSpec.line)", "\(AskSpec.roleLine)"])
        #expect(DependsSpec.words.last == "\(DependsSpec.line)")
        let words = (AskSpec.words + DependsSpec.words).joined(separator: " ").lowercased()
        for told in ["plumber", "dentist", "hairdresser", "barber", "doctor", "coach", "teacher", "landlord", "neighbour", "optician", "physio", "cleaner", "room", "ticket", "book",
                     "shop", "restaurant", "let me", "usual"] {
            #expect(!words.contains(told), "\(told)")
        }
        #expect(!AskSpec.words.joined(separator: " ").contains("choose"))
        for told in ["otherwise", "unless", "sold", "full", "free", "price", "appeal", "pay"] { #expect(!DependsSpec.words.joined(separator: " ").contains(told), "\(told)") }
    }

    @Test("The stand-in reads only the asks it's told; the facts layer's stand-ins are told none")
    func standIn() async throws {
        let told = ScriptedAskReader(kept: ["a"], roles: ["b"], depending: ["c"])
        #expect(try await told.depends("c", notes: []) == 1)
        #expect(try await told.depends("a", notes: ["n"]) == 0)
        #expect(try await told.read("a") == AskReading(pick: 1, name: 0, role: 0, unsaid: 1))
        #expect(try await told.read("b") == AskReading(pick: 0, name: 0, role: 1, unsaid: 0))
        let plain = try await FactsLayer.scripted().asks.read("Let me choose my plumber.")
        #expect(!plain.keepsThePick && plain.counterparty == .unsaid)
        #expect(try await FactsLayer.scripted().asks.depends("The blue one if it's in.", notes: []) == 0)
    }

    @Test("oMLX's layer reads the ask with Clef when it has a facts layer, and has no reader without one")
    func layer() throws {
        let log = FileManager.default.temporaryDirectory.appending(path: "AskReaderTests-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: log) }
        var models = OMLXModels()
        models.fixes = LocalFixes(brief: [.facts])
        let layer = try LocalLayer.omlx(key: "k", log: log, models: models)
        defer { layer.close() }
        #expect(layer.facts?.asks is OMLXAskReader)
        #expect(try LocalLayer.omlx(key: "k", log: log).facts == nil)
    }
}
