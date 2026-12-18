import Foundation
import Household
@testable import Local
import Testing

/// Every stock request, pinned (milestone 5, item 6): the sealed stock pass hasn't run yet, so
/// a fix must leave each stock body as it was when item 5 measured it. The bodies are
/// `RequestSkeleton`'s, the renderer a configuration's identity hashes. A SystemOne body keeps
/// its keys in the order the package writes them, so Clef's are pinned raw: an option moved is
/// a different body. A chat body's keys come out in no fixed order, so Inkling's are pinned
/// with their keys sorted, beside the order of every array in them (the schema's `required`
/// and `enum` lists keep theirs).
@Suite("The stock requests, pinned")
struct RequestPinTests {
    /// Item 5's requests: Clef's raw (the bytes are the same in every process), Inkling's with
    /// their keys sorted.
    static let pins: [RequestSkeleton.Kind: String] = [
        .judgmentClef: "ac81cc905ab8337d6e8561f9442ab0f5bccb72589caa500eb5fadaff7c2edce8",
        .reason: "fcec54892c82734b9baf18905ff18cf2397ff2cd7ddcaf3a4ac273fc692597ed",
        .draw: "52095ef585d6f03b1b1f6b1e5c8672e45454f374a27c873e26c61c925cd6ae95",
        .l2: "24e3c4cc79cc5c5b5f135bf9558a8649a15a8ac2bdd0b97edb36d866c32171dd",
        .l3: "0ec8380d642d5d4115c46c914ed9efe03992429c92a3e60d5b0d422361080986",
        .additions: "f1a6869cb53ffce22b82e8d1dff5c8113b5e5dd787f0591225402d23e3556bfa",
        // Item 6's open issues: the additions check of a brief written from notes, which item 5
        // never sent. Its pass, `draws --briefs`, hashes it apart from every briefs pass.
        .additionsNotes: "0f5e08e5e0d673b27a08bdb470272f551207ff6c5062201acfb0f967b5fe00e3",
        .judgmentInkling: "02aa7e40a6bf4fa1e40ff21dfd79e8561d1fb02d35405e521a8539ec6f878a51",
        // Milestone 4's pin (`noNotesIsMilestoneFour`), the same request.
        .brief: "d4a6acd4c353dbdd818cd785d51cb51322975f3c00323bbee6e3975b5bb9fa16",
        .briefNotes: "6b8efe1ded506a1024623eec5270d83d0ac5baee30642fddb8c9832dee1a0cbd",
    ]

    /// Each role's requests, whose hash a stock pass's configuration names.
    static let roles: [(name: String, kinds: [RequestSkeleton.Kind])] = [
        ("judge", RequestSkeleton.judge), ("writer", RequestSkeleton.writer), ("checks", RequestSkeleton.checks), ("drawer", RequestSkeleton.drawer),
        ("drawn checks", RequestSkeleton.drawnChecks),
    ]

    @Test("The renderer's frame is the tests' fixture frame")
    func frame() {
        #expect(RequestSkeleton.frame == png())
    }

    @Test("Every stock request is item 5's: Clef's bodies byte for byte, Inkling's with their keys sorted", arguments: RequestSkeleton.Kind.allCases)
    func stock(_ kind: RequestSkeleton.Kind) async throws {
        let pin = try await RequestSkeleton.pin(kind)
        #expect(pin == Self.pins[kind], "\(kind.rawValue): \(pin)")
    }

    @Test("The additions check reads a draw's notes as the task's only when there are notes: with none, its request is item 5's")
    func additionsNotes() async throws {
        let withNotes = String(decoding: try await RequestSkeleton.body(.additionsNotes), as: UTF8.self)
        let without = String(decoding: try await RequestSkeleton.body(.additions), as: UTF8.self)
        func holds(_ body: String, _ text: String) -> Bool {
            body.contains(text) || body.contains(String(decoding: try! JSONEncoder().encode(text), as: UTF8.self).dropFirst().dropLast())
        }
        #expect(holds(withNotes, Spec.additionCheckNotes) && holds(withNotes, "Notes:") && holds(withNotes, RequestSkeleton.notes[1]))
        #expect(!holds(without, Spec.additionCheckNotes) && !holds(without, "Notes:"))
    }

    @Test("Clef's bodies are the same bytes on every send, so a raw pin holds")
    func clefIsStable() async throws {
        for kind in RequestSkeleton.Kind.allCases where kind.isClef {
            let first = try await RequestSkeleton.body(kind), second = try await RequestSkeleton.body(kind)
            #expect(first == second, "\(kind.rawValue)")
        }
    }

    @Test("Each role's hash is over its pins, in order")
    func roleHashes() async throws {
        for role in Self.roles {
            let lines = role.kinds.map { "\($0.rawValue) \(Self.pins[$0]!)" }.joined(separator: "\n")
            #expect(try await RequestSkeleton.hash(role.kinds) == Data(lines.utf8).sha256, "\(role.name)")
        }
        #expect(try await RequestSkeleton.hash([.draw, .l2]) != RequestSkeleton.hash([.l2, .draw]))
        #expect(Set(RequestSkeleton.judge + RequestSkeleton.writer + RequestSkeleton.checks + RequestSkeleton.drawer + RequestSkeleton.drawnChecks)
            == Set(RequestSkeleton.Kind.allCases))
    }

    @Test("The models' names are in every request, so another model is another identity")
    func modelsAreSent() async throws {
        var other = OMLXModels()
        other.decision = "clef-other"
        other.reasoning = "Inkling-other"
        for kind in RequestSkeleton.Kind.allCases {
            #expect(try await RequestSkeleton.pin(kind, models: other) != Self.pins[kind], "\(kind.rawValue)")
        }
    }

    @Test("A run's settings: the chosen fixes' requests, Inkling's judgment stock but for its token cap; the identity names the cap, the threshold, the ratio and the fixes; a run's setup has them")
    func runSettings() async throws {
        let run = OMLXModels.run
        #expect(run.escalationCap == 2 && run.deliberationTokens == 12_288 && OMLXModels().escalationCap == nil && OMLXModels().deliberationTokens == nil)
        // Learn-then-Test's choice for the chosen judge fixes on development (item 6's selection).
        #expect(run.unsureBelow == 0.55 && run.decisionRatio == 20)
        #expect(OMLXModels().decisionRatio == nil && OMLXModels().unsureBelow == 0.7 && OMLXModels().fixes == .stock)
        #expect(run.identity == OMLXModels().identity.merging(["escalationCap": "2", "decisionRatio": "20.0", "unsureBelow": "\(run.unsureBelow)",
                                                               "fixes": LocalFixes.chosen.name]) { $1 })
        var chosen = OMLXModels()
        chosen.fixes = .chosen
        for kind in RequestSkeleton.Kind.allCases where kind != .judgmentInkling {
            #expect(try await RequestSkeleton.pin(kind, models: run) == RequestSkeleton.pin(kind, models: chosen), "\(kind.rawValue)")
        }
        var body = try #require(try JSONSerialization.jsonObject(with: try await RequestSkeleton.body(.judgmentInkling, models: run)) as? [String: Any])
        #expect(body.removeValue(forKey: "max_completion_tokens") as? Int == 12_288)
        // Stock but for the facts fix's question at the signal (milestone 9: with facts, no order question).
        var facts = OMLXModels()
        facts.fixes = LocalFixes(brief: [.facts])
        let stock = try #require(try JSONSerialization.jsonObject(with: try await RequestSkeleton.body(.judgmentInkling, models: facts)) as? [String: Any])
        #expect(NSDictionary(dictionary: body).isEqual(to: stock))
        guard case .omlx(_, let models) = LocalLayer.Setup.omlx(key: "k") else { Issue.record("not oMLX"); return }
        #expect(models == .run)
    }

    @Test("What isn't sent is named apart: each line the answers are read by, and the fixes by name")
    func identity() {
        #expect(OMLXModels().identity == ["unsureBelow": "0.7", "reasonAbove": "0.7", "fixes": "stock"])
        var fixed = OMLXModels()
        fixed.fixes = LocalFixes(judge: [.ids, .state])
        #expect(fixed.identity["fixes"] == "state,ids")
        var models = OMLXModels()
        models.unsureBelow = 0.8
        #expect(models.identity != OMLXModels().identity)
        models = OMLXModels()
        models.reasonAbove = 0.6
        #expect(models.identity != OMLXModels().identity)
    }
}
