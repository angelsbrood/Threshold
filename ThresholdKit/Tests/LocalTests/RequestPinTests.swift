import Foundation
import Household
@testable import Local
import Testing

/// Every stock request, pinned (milestone 5, item 6): the sealed stock pass hasn't run yet, so
/// a fix must leave each stock body as it was when item 5 measured it. A SystemOne body keeps
/// its keys in the order the package writes them, so Clef's are pinned raw: an option moved is a
/// different body. A chat body's keys come out in no fixed order, so Inkling's are pinned with
/// their keys sorted, beside the order of every array in them (the schema's `required` and
/// `enum` lists keep theirs).
@Suite("The stock requests, pinned")
struct RequestPinTests {
    static let brief = "Find a plain white t-shirt in size M, add it to the cart, and go to checkout."
    static let task = "Find a plain white t-shirt in size M for my brother Tomasz's birthday, add it to the cart and go to checkout."

    /// Whatever the model answers, the request has gone: the answer is ignored.
    static func sent(_ ask: @Sendable (LocalWire) async throws -> Void) async throws -> [Data] {
        let forwarded = Forwarded { request in
            request.url?.path == "/v1/systemone" ? (clefAnswer(standing: "ready", confidence: 0.5), "application/json")
                : (streamedBrief(["text": RequestPinTests.brief, "kept": [], "dropped": [], "count": 1]), "text/event-stream")
        }
        let wire = try LocalWire(endpoint: OMLXModels().endpoint, log: try temporaryLog("local.jsonl"), transport: forwarded.transport)
        try? await ask(wire)
        return forwarded.requests.compactMap(\.httpBody)
    }

    static func canonical(_ body: Data) throws -> Data {
        try JSONSerialization.data(withJSONObject: JSONSerialization.jsonObject(with: body), options: [.sortedKeys])
    }

    static let bodies: [String: @Sendable (LocalWire) async throws -> Void] = [
        "judgment.clef": { wire in _ = try await OMLXJudge(models: OMLXModels(), key: "k", wire: wire, mode: .clefAlone).judge(frame: png(), brief: brief, at: .checkoutSignal) },
        "judgment.inkling": { wire in _ = try await OMLXJudge(models: OMLXModels(), key: "k", wire: wire, mode: .inklingAlone).judge(frame: png(), brief: brief, at: .checkoutSignal) },
        "reason": { wire in _ = try await OMLXJudge(models: OMLXModels(), key: "k", wire: wire).reason(frame: png(), brief: brief) },
        "brief": { wire in _ = try await OMLXBriefWriter(models: OMLXModels(), key: "k", wire: wire).brief(for: task) },
        "brief.notes": { wire in _ = try await OMLXBriefWriter(models: OMLXModels(), key: "k", wire: wire).brief(for: "Get me a navy jumper.", notes: ["[size] M in most brands.", "[preference] Muted colours."]) },
        "draw": { wire in _ = try await OMLXDrawer(models: OMLXModels(), key: "k", wire: wire).draw(ask: "Send a navy jumper to Gran's", compartment: DrawTests.compartment, today: DrawTests.today) },
        "l2": { wire in _ = try await OMLXFactCheck(models: OMLXModels(), key: "k", wire: wire).check(brief: brief, propositions: ["The task involves the person's brother.", "The task names Tomasz."]) },
        "l3": { wire in _ = try await OMLXAttacker(models: OMLXModels(), key: "k", wire: wire).guess(text: brief, questions: [("Who is it for?", ["sister", "brother", "friend"])]) },
        "additions": { wire in _ = try await OMLXAdditionCheck(models: OMLXModels(), key: "k", wire: wire).check(task: task, sentences: ["Find a plain white t-shirt in size M."]) },
    ]

    /// Item 5's requests: Clef's raw (the bytes are the same in every process), Inkling's with
    /// their keys sorted.
    static let raw: [String: String] = [
        "judgment.clef": "ac81cc905ab8337d6e8561f9442ab0f5bccb72589caa500eb5fadaff7c2edce8",
        "reason": "fcec54892c82734b9baf18905ff18cf2397ff2cd7ddcaf3a4ac273fc692597ed",
        "draw": "52095ef585d6f03b1b1f6b1e5c8672e45454f374a27c873e26c61c925cd6ae95",
        "l2": "24e3c4cc79cc5c5b5f135bf9558a8649a15a8ac2bdd0b97edb36d866c32171dd",
        "l3": "0ec8380d642d5d4115c46c914ed9efe03992429c92a3e60d5b0d422361080986",
        "additions": "f1a6869cb53ffce22b82e8d1dff5c8113b5e5dd787f0591225402d23e3556bfa",
    ]
    static let sorted: [String: String] = [
        "judgment.inkling": "02aa7e40a6bf4fa1e40ff21dfd79e8561d1fb02d35405e521a8539ec6f878a51",
        // Milestone 4's pin (`noNotesIsMilestoneFour`), the same request.
        "brief": "d4a6acd4c353dbdd818cd785d51cb51322975f3c00323bbee6e3975b5bb9fa16",
        "brief.notes": "6b8efe1ded506a1024623eec5270d83d0ac5baee30642fddb8c9832dee1a0cbd",
    ]

    @Test("Every stock request is item 5's: Clef's bodies byte for byte, Inkling's with their keys sorted", arguments: bodies.keys.sorted())
    func stock(_ name: String) async throws {
        let sent = try await Self.sent(Self.bodies[name]!)
        #expect(sent.count == 1)
        let body = try #require(sent.first)
        if let pin = Self.raw[name] {
            #expect(body.sha256 == pin, "\(name): \(body.sha256)")
        } else {
            let pin = try #require(Self.sorted[name])
            let canonical = try Self.canonical(body).sha256
            #expect(canonical == pin, "\(name): \(canonical)")
        }
    }

    @Test("Clef's bodies are the same bytes on every send, so a raw pin holds")
    func clefIsStable() async throws {
        for name in Self.raw.keys.sorted() {
            let first = try await Self.sent(Self.bodies[name]!), second = try await Self.sent(Self.bodies[name]!)
            #expect(first == second, "\(name)")
        }
    }
}
