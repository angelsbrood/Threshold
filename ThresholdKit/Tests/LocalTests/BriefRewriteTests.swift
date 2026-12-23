import Foundation
@testable import Local
import Testing

/// The writer's one rewrite (milestone 8, A4) and the needs fix in words the note doesn't use:
/// what the second request carries, and that neither fix touches a request without it.
@Suite("The writer's rewrite")
struct BriefRewriteTests {
    static let task = "Find a plain white t-shirt in size M for my brother Tomasz's birthday, add it to the cart and go to checkout."
    static let refused = Brief(text: "Find a white t-shirt in size M for Tomasz.", kept: ["white t-shirt", "size M"], dropped: ["Tomasz", "brother"], count: 1)

    static func writer(_ fixes: Set<BriefFix>, _ forwarded: Forwarded) throws -> OMLXBriefWriter {
        var models = OMLXModels()
        models.fixes = LocalFixes(brief: fixes)
        let wire = try LocalWire(endpoint: models.endpoint, log: try temporaryLog("local.jsonl"), transport: forwarded.transport)
        return OMLXBriefWriter(models: models, key: "test-key", wire: wire)
    }

    static func answer() -> Forwarded {
        Forwarded { _ in
            (streamedBrief(["text": "Find a plain white t-shirt in size M, add it to the cart, and go to checkout.", "kept": ["plain white t-shirt", "size M"],
                            "dropped": ["Tomasz", "brother", "birthday"], "count": 1]), "text/event-stream")
        }
    }

    /// The messages a request sent: its instructions, then its prompt.
    static func messages(_ request: URLRequest) throws -> [String] {
        let body = try #require(request.httpBody)
        let object = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        let messages = try #require(object["messages"] as? [[String: Any]])
        // A message's content is its text, or its parts' texts.
        return messages.compactMap { message in
            (message["content"] as? String) ?? (message["content"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined()
        }
    }

    @Test("Under rewrite, the second request is the first's instructions and prompt, then the refused brief, why in fixed words and the words it must not hold")
    func secondRequest() async throws {
        let once = Self.answer(), twice = Self.answer()
        _ = try await Self.writer([.rewrite], once).brief(for: Self.task, notes: [])
        _ = try await Self.writer([.rewrite], twice).rewrite(for: Self.task, notes: [], refused: Self.refused, because: .leftOut, avoid: ["Tomasz"])
        let asked = try Self.messages(try #require(once.requests.first)), again = try Self.messages(try #require(twice.requests.first))
        try #require(asked.count == 2 && again.count == 2, "\(asked.count) \(again.count)")
        #expect(again[0] == asked[0])
        // The session puts the schema after the prompt: the prompts are what comes before it, and the schema is the same.
        let schema = "Respond with JSON that conforms to this JSON Schema:"
        let first = asked[1].components(separatedBy: schema), second = again[1].components(separatedBy: schema)
        try #require(first.count == 2 && second.count == 2)
        #expect(second[1] == first[1])
        #expect(second[0] == first[0] + "\n\n" + Spec.briefRewrite(refused: Self.refused.text, because: .leftOut, avoid: ["Tomasz"]))
        #expect(second[0].contains(Self.refused.text) && second[0].contains(BriefRewrite.leftOut.words) && second[0].contains("It must not hold \"Tomasz\"."))
        // With notes, the prompt it repeats is the notes' prompt.
        let noted = Self.answer()
        _ = try await Self.writer([.rewrite], noted).rewrite(for: Self.task, notes: ["[size] Size M."], refused: Self.refused, because: .noCount, avoid: [])
        let withNotes = try Self.messages(try #require(noted.requests.first))
        try #require(withNotes.count == 2)
        #expect(withNotes[1].components(separatedBy: schema)[0]
                == Spec.briefPrompt(task: Self.task, notes: ["[size] Size M."]) + "\n\n" + Spec.briefRewrite(refused: Self.refused.text, because: .noCount, avoid: []))
        #expect(withNotes[1].contains(BriefRewrite.noCount.words) && !withNotes[1].contains("It must not hold"))
    }

    @Test("Without rewrite, the writer has no second request and sends nothing; with it, the first request is the same, byte for byte")
    func offSendsNothing() async throws {
        let off = Self.answer()
        await #expect(throws: BriefRewrite.Unavailable.self) {
            _ = try await Self.writer([], off).rewrite(for: Self.task, notes: [], refused: Self.refused, because: .leftOut, avoid: ["Tomasz"])
        }
        #expect(off.requests.isEmpty)
        let plain = Self.answer(), with = Self.answer()
        _ = try await Self.writer([], plain).brief(for: Self.task, notes: [])
        _ = try await Self.writer([.rewrite], with).brief(for: Self.task, notes: [])
        #expect(try Self.messages(try #require(plain.requests.first)) == Self.messages(try #require(with.requests.first)))
    }

    @Test("Each reason's words name no value, and a stand-in writer's rewrite takes out the words it must not hold")
    func reasonsAndStandIn() async throws {
        for reason in BriefRewrite.allCases { #expect(!reason.words.isEmpty && !reason.words.contains("Tomasz")) }
        let stand = ScriptedBriefWriter()
        let second = try await stand.rewrite(for: Self.task, notes: [], refused: Brief(text: "A tee for Tomasz.", dropped: ["Tomasz"]), because: .leftOut, avoid: ["Tomasz"])
        #expect(!second.text.contains("Tomasz") && second.count == 1)
        let fixed = ScriptedBriefWriter(rewrites: [Self.task: Brief(text: "A tee.", count: 2)])
        #expect(try await fixed.rewrite(for: Self.task, notes: [], refused: Self.refused, because: .noCount, avoid: []).count == 2)
    }

    @Test("needs-words says the need in words the note doesn't use in needs' line alone, only with needs; needs alone is as it was")
    func needsWords() throws {
        for register in RegisterTests.registers {
            let needs = Spec.brief([.needs], register: register), words = Spec.brief([.needs, .needsWords], register: register)
            #expect(needs.contains(Spec.BriefFixWords.needs) && !needs.contains(Spec.BriefFixWords.needsWords))
            #expect(words.contains(Spec.BriefFixWords.needsWords) && !words.contains(Spec.BriefFixWords.needs))
            // The notes' sentence is needs' own: it already keeps the note's words out.
            #expect(Spec.briefNotes([.needs, .needsWords], register: register) == Spec.briefNotes([.needs], register: register))
            #expect(Spec.BriefFixWords.needsWords == Spec.BriefFixWords.needs.replacingOccurrences(of: "said plainly,", with: "said plainly in words the note doesn't use,"))
            // Without needs, needs-words changes nothing (the fixes refuse naming it alone).
            #expect(Spec.brief([.needsWords], register: register) == Spec.brief([], register: register))
        }
        #expect(throws: LocalFixes.NeedsWordsAlone.self) { try LocalFixes("needs-words") }
        #expect(try LocalFixes("needs,needs-words").brief == [.needs, .needsWords])
        // Both are off in a run's fixes, so pass D's requests are unchanged.
        #expect(!LocalFixes.chosen.brief.contains(.rewrite) && !LocalFixes.chosen.brief.contains(.needsWords))
        #expect(LocalFixes.chosen.name == "over-asks,ids,wishes,deadline,unshown,effort-low,facts,home-notes,owner")
    }
}
