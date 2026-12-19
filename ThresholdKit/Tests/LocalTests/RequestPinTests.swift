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
    /// The stock requests, item 5's shapes in the general register's words since A5 part 3
    /// (milestone 9): Clef's raw (the bytes are the same in every process), Inkling's with their
    /// keys sorted.
    static let pins: [RequestSkeleton.Kind: String] = [
        .judgmentClef: "918ed1ddaa3afc5a79ecbfa524e5cf4a522b3c7065fe49608cedb634a6cca258",
        .draw: "af0711b9cb477182f2c805a7eb66d6d881884ad6fac4b75a80c76eef0f3c7644",
        .l2: "383e78393558493a805c41da7ab5f52f96f3dc3e421df0578a18f9ea07295736",
        .l3: "522455c02955a65cdbab8a2af78d447d633c51435935928ec56791180d65a5a3",
        .additions: "eed105c9dc9829934368ad85fd88d1f65f43b6931aa217eec261167c25011e33",
        // Item 6's open issues: the additions check of a brief written from notes, which item 5
        // never sent. Its pass, `draws --briefs`, hashes it apart from every briefs pass.
        .additionsNotes: "c01ac6f3f57c21ed650c957ffd4ea20668e79d63dbed375f61bbb8d3e6d251dd",
        .judgmentInkling: "c736df5ff77fe5a5f22a68297aed20883ad0bed73795c1a56cfeba7e10345183",
        // Milestone 4's pin (`noNotesIsMilestoneFour`), the same request.
        .brief: "15953962c463437e269f576dcee3f0c20219eb61b027e5dff6343883e88bb2e7",
        .briefNotes: "5269bf6074c6b5db3674a23281a19501548e0f3c289c16874443d9508c3e3b78",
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
        #expect(OMLXModels().identity == ["unsureBelow": "0.7", "fixes": "stock"])
        var fixed = OMLXModels()
        fixed.fixes = LocalFixes(judge: [.ids, .state])
        #expect(fixed.identity["fixes"] == "state,ids")
        var models = OMLXModels()
        models.unsureBelow = 0.8
        #expect(models.identity != OMLXModels().identity)
    }
}
