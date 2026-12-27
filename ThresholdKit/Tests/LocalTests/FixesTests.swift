import Foundation
@testable import Local
import Testing

/// The brief's and the draw's fixes (milestone 5, item 6): each changes its own requests alone,
/// says what its wording says, and leaves the rest of the request stock's.
@Suite("The brief's and the draw's fixes")
struct FixesTests {
    static func models(_ fixes: LocalFixes) -> OMLXModels {
        var models = OMLXModels()
        models.fixes = fixes
        return models
    }

    /// The requests each fix changes: the wishes only where the writer has notes.
    static let changes: [(fixes: LocalFixes, kinds: Set<RequestSkeleton.Kind>)] = [
        (LocalFixes(brief: [.wishes]), [.briefNotes]),
        (LocalFixes(brief: [.deadline]), [.brief, .briefNotes]),
        (LocalFixes(draw: [.owner]), [.draw]),
        // The provider's brief alone: no request of the local layer's.
        (LocalFixes(brief: [.unshown]), []),
        (LocalFixes(brief: [.effortMedium]), [.brief, .briefNotes]),
        (LocalFixes(brief: [.effortLow]), [.brief, .briefNotes]),
        (LocalFixes(brief: [.needs]), [.brief, .briefNotes]),
        // Milestone 8's: the run's check alone, no request of the local layer's.
        (LocalFixes(brief: [.leftOutForms]), []),
        (LocalFixes(brief: [.conditionForms]), []),
        // Milestone 9's (B4): with the rule, the judgment at the signal asks no order question.
        (LocalFixes(brief: [.facts]), [.judgmentClef, .judgmentInkling]),
    ]

    /// Each fix's bodies as its pass measured them: Clef's raw, Inkling's with their keys sorted.
    static let pins: [String: String] = [
        "facts judgment.clef": "ff3522ac414de53d71c62eb5ca3698aa086bd7e8f5b590ef1fdb0a7d64097097",
        "facts judgment.inkling": "a7a920d082ad37b4d22119786c77cd998bc79408c3d8593c560c9e6cad987c4e",
        "wishes brief.notes": "9f8c6cbf4ba4f47ffbe1d4e63b489afeac630c148e1cd3ef0c8e9a2e793bcd45",
        "deadline brief": "42173fc16a6cf91f742180eee9efd9f4ffeffc27a47e2fba7ae6c03b82646b35",
        "deadline brief.notes": "6a3e833e6450adb7cb92922440ad46677b493fd2143a908276821832acf96dbf",
        "owner draw": "e598df21c7b6933594a9a3ff86ae2019e9260cb25282c8f8b2e8728e7ffe22f3",
        "effort-medium brief": "5535ae284a96fc2a8d93e36dc756734554e2cc14225f4e2578c7afeb3a9dbd22",
        "effort-medium brief.notes": "84bd1e4316440c65a62f98234c800112291e3b2e51c55ee7078aaf84e531ae9e",
        "effort-low brief": "cadd8344bbaff36b811ed230d822df173416f7e27e328dcd52a1a2ed7f35a1dd",
        "effort-low brief.notes": "edf536a7ea35f9874c7b189a712a7ebd9044c7c418d894b8d3af08139e418631",
        // Milestone 7's, as its development pass measured them.
        "needs brief": "07eeb6ddca25da4bd77cc1b0c4c2cbd9f9b4bf9c3eef8001434f2fe82690f17c",
        "needs brief.notes": "bf14556afbc7ab5044b5febe6a48ff8ddc110d5f9b53dc954515751268544ec2",
    ]

    @Test("unshown goes to the provider only when the draw sent the writer a preference or an avoid, and changes no request of the writer's")
    func unshown() async throws {
        let fixes: Set<BriefFix> = [.unshown]
        #expect(Spec.unshown(notes: ["[size] M in most brands.", "[preference] Muted colours."], fixes: fixes))
        #expect(Spec.unshown(notes: ["[avoid] No nylon."], fixes: fixes))
        #expect(!Spec.unshown(notes: ["[size] M in most brands.", "[occasion] Needed within 3 days."], fixes: fixes))
        #expect(!Spec.unshown(notes: [], fixes: fixes))
        #expect(!Spec.unshown(notes: ["[preference] Muted colours."], fixes: [.wishes, .deadline]))
        let after: Set<BriefFix> = [.homeNotes, .askPrivate, .mendLines, .quietMarks, .understand, .readGuesses, .questionBeside, .askAlone, .ownWords, .ownCut, .noEarlyStop, .tellsChoices, .saysOpened, .settledApart, .objectionAlone, .longReading, .wholeNotes, .withinGroups, .secondYes]
        #expect(after.allSatisfy { !$0.changesTheWriter }, "what acts after the writer changes no request of its")
        #expect(!BriefFix.unshown.changesTheWriter && BriefFix.checks == [.leftOutForms, .conditionForms] && !BriefFix.checks.contains(where: \.changesTheWriter)
                && BriefFix.allCases.filter { !after.union([.unshown]).contains($0) && !BriefFix.checks.contains($0) }.allSatisfy(\.changesTheWriter))
        #expect(try LocalFixes("condition-forms, left-out-forms, rewrite").name == "rewrite,left-out-forms,condition-forms")
        #expect(LocalFixes.chosen.brief.isDisjoint(with: BriefFix.checks))
        #expect(try LocalFixes("unshown, wishes").name == "wishes,unshown")
        for kind in [RequestSkeleton.Kind.brief, .briefNotes] {
            #expect(try await RequestSkeleton.pin(kind, models: Self.models(LocalFixes(brief: [.wishes, .deadline, .unshown])))
                == RequestSkeleton.pin(kind, models: Self.models(LocalFixes(brief: [.wishes, .deadline]))), "\(kind.rawValue)")
        }
        let layer = try LocalLayer.omlx(key: "k", log: try temporaryLog("local.jsonl"), models: Self.models(LocalFixes(brief: [.unshown])))
        #expect(layer.fixes == LocalFixes(brief: [.unshown]) && LocalLayer.scripted().fixes == .stock)
        #expect(Spec.BriefFixWords.unshown == "Only what a page shows can rule an item out: a detail the page doesn't mention is no reason to stop or to keep looking, so go on to the review page with what matches what the page does show.")
    }

    @Test("The effort fixes send the writer's thinking effort, medium or low, and nothing else; one effort at most")
    func effort() async throws {
        for (fix, effort) in [(BriefFix.effortMedium, "medium"), (.effortLow, "low")] {
            for kind in [RequestSkeleton.Kind.brief, .briefNotes] {
                var fixed = try #require(try JSONSerialization.jsonObject(with: try await RequestSkeleton.body(kind, models: Self.models(LocalFixes(brief: [fix])))) as? [String: Any])
                #expect(fixed["reasoning_effort"] as? String == effort, "\(fix) \(kind.rawValue)")
                #expect(fixed["enable_thinking"] as? Bool == true, "\(fix) \(kind.rawValue)")
                fixed["reasoning_effort"] = nil
                fixed["enable_thinking"] = nil
                let stock = try #require(try JSONSerialization.jsonObject(with: try await RequestSkeleton.body(kind)) as? [String: Any])
                #expect(stock["reasoning_effort"] == nil && NSDictionary(dictionary: fixed).isEqual(to: stock), "\(fix) \(kind.rawValue)")
            }
            // With the chosen fixes too (less their own effort), the effort adds to their bodies and changes nothing else of them.
            var base = LocalFixes.chosen
            base.brief.subtract([.effortMedium, .effortLow])
            var chosen = base
            chosen.brief.insert(fix)
            var fixed = try #require(try JSONSerialization.jsonObject(with: try await RequestSkeleton.body(.briefNotes, models: Self.models(chosen))) as? [String: Any])
            #expect(fixed["reasoning_effort"] as? String == effort)
            fixed["reasoning_effort"] = nil
            fixed["enable_thinking"] = nil
            let without = try #require(try JSONSerialization.jsonObject(with: try await RequestSkeleton.body(.briefNotes, models: Self.models(base))) as? [String: Any])
            #expect(NSDictionary(dictionary: fixed).isEqual(to: without))
            #expect(try await RequestSkeleton.pin(.judgmentInkling, models: Self.models(LocalFixes(brief: [fix]))) == RequestPinTests.pins[.judgmentInkling])
        }
        #expect(try LocalFixes("effort-low, wishes").name == "wishes,effort-low")
        #expect(throws: LocalFixes.TwoEfforts.self) { try LocalFixes("effort-medium,effort-low") }
        #expect(OMLXBriefWriter.reasoningLevel([.wishes, .deadline]) == nil)
    }

    @Test("Fixes by name across the judge's, the brief's and the draw's; a name in none is refused, naming every one")
    func names() throws {
        let fixes = try LocalFixes("owner, wishes, state")
        #expect(fixes.judge == [.state] && fixes.brief == [.wishes] && fixes.draw == [.owner] && fixes.name == "state,wishes,owner")
        #expect(try LocalFixes("deadline") == LocalFixes(brief: [.deadline]))
        #expect(Set(LocalFixes.names).count == LocalFixes.names.count)
        #expect(LocalFixes.names == JudgeFix.allCases.map(\.rawValue) + BriefFix.allCases.map(\.rawValue) + DrawFix.allCases.map(\.rawValue))
        let refusal = try #require(throws: LocalFixes.UnknownFix.self) { try LocalFixes("wishes, sharper") }
        #expect(LocalFixes.names.allSatisfy { "\(refusal)".contains($0) } && refusal.name == "sharper")
    }

    @Test("Each fix changes its own requests alone; every other stays stock", arguments: 0..<10)
    func onlyTheirOwn(_ index: Int) async throws {
        let (fixes, kinds) = Self.changes[index]
        for kind in RequestSkeleton.Kind.allCases {
            let pin = try await RequestSkeleton.pin(kind, models: Self.models(fixes))
            #expect((pin != RequestPinTests.pins[kind]) == kinds.contains(kind), "\(fixes): \(kind.rawValue)")
        }
    }

    @Test("Every fix at once leaves the checks stock, and Inkling's judgment as the facts fix alone leaves it")
    func allAtOnce() async throws {
        let all = Self.models(LocalFixes(judge: Set(JudgeFix.allCases), brief: Set(BriefFix.allCases), draw: Set(DrawFix.allCases)))
        for kind in [RequestSkeleton.Kind.l2, .l3, .additions, .additionsNotes] {
            #expect(try await RequestSkeleton.pin(kind, models: all) == RequestPinTests.pins[kind], "\(kind.rawValue)")
        }
        let facts = try await RequestSkeleton.pin(.judgmentInkling, models: Self.models(LocalFixes(brief: [.facts])))
        #expect(try await RequestSkeleton.pin(.judgmentInkling, models: all) == facts)
    }

    @Test("Each fixed body is pinned")
    func pinned() async throws {
        for (fixes, kinds) in Self.changes {
            for kind in kinds {
                let pin = try await RequestSkeleton.pin(kind, models: Self.models(fixes))
                #expect(pin == Self.pins["\(fixes) \(kind.rawValue)"], "\(fixes) \(kind.rawValue): \(pin)")
            }
        }
    }

    /// Every string in a JSON value, with each pair's first replaced by its second.
    static func replacing(_ value: Any, _ pairs: [(String, String)]) -> Any {
        switch value {
        case let text as String: pairs.reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
        case let array as [Any]: array.map { replacing($0, pairs) }
        case let object as [String: Any]: object.mapValues { replacing($0, pairs) }
        default: value
        }
    }

    /// `kind`'s body under `fixes`, with `pairs` put back, against its stock body.
    static func restIsStock(_ kind: RequestSkeleton.Kind, _ fixes: LocalFixes, _ pairs: [(String, String)]) async throws -> Bool {
        let fixed = try JSONSerialization.jsonObject(with: try await RequestSkeleton.body(kind, models: models(fixes)))
        let stock = try JSONSerialization.jsonObject(with: try await RequestSkeleton.body(kind))
        let back = try #require(replacing(fixed, pairs) as? [String: Any])
        return NSDictionary(dictionary: back).isEqual(to: try #require(stock as? [String: Any]))
    }

    @Test("The deadline: the brief's line after the item's, and the schema's kept and left out in its words; the schema's title and the rest are stock's")
    func deadline() async throws {
        let fixes = LocalFixes(brief: [.deadline])
        #expect(Spec.brief.contains(Spec.briefItemLine) && Spec.brief(fixes.brief) != Spec.brief)
        #expect(Spec.brief(fixes.brief).contains(Spec.briefItemLine + "\n" + Spec.BriefFixWords.deadline + "\n- the steps:"))
        let pairs = [("\n" + Spec.BriefFixWords.deadline, ""), (Spec.BriefFixWords.kept, Spec.BriefField.kept),
                     (Spec.BriefFixWords.dropped, Spec.BriefField.dropped)]
        for kind in [RequestSkeleton.Kind.brief, .briefNotes] {
            // The instructions and the schema, as sent: the fix's words in each, the title stock's.
            let body = try #require(try JSONSerialization.jsonObject(with: try await RequestSkeleton.body(kind, models: Self.models(fixes))) as? [String: Any])
            let messages = try #require(body["messages"] as? [[String: Any]])
            let instructions = try #require(messages.first?["content"] as? String)
            let schema = try #require((messages.last?["content"] as? [[String: Any]])?.last?["text"] as? String)
            #expect(instructions.contains(Spec.BriefFixWords.deadline) && schema.contains(Spec.BriefFixWords.kept) && schema.contains(Spec.BriefFixWords.dropped))
            #expect(schema.contains("\"title\":\"GeneratedBrief\"") && !schema.contains("Deadline"), "\(kind.rawValue)")
            #expect(try await Self.restIsStock(kind, fixes, pairs), "\(kind.rawValue)")
        }
    }

    @Test("The wishes: the notes' instructions gain them after their own sentence; the rest is stock's, and a brief with no notes is milestone 4's")
    func wishes() async throws {
        let fixes = LocalFixes(brief: [.wishes])
        #expect(Spec.briefNotes.contains(Spec.briefNotesKeep) && Spec.briefNotes(fixes.brief).contains(Spec.briefNotesKeep + " " + Spec.BriefFixWords.wishes))
        #expect(try await Self.restIsStock(.briefNotes, fixes, [(" " + Spec.BriefFixWords.wishes, "")]))
        #expect(try await RequestSkeleton.pin(.brief, models: Self.models(fixes)) == RequestPinTests.pins[.brief])
    }

    @Test("The needs (milestone 7): in every register, the health line becomes the needs line and the notes gain their sentence, before the wishes; without it, every register's words are as before")
    func needs() async throws {
        let fixes: Set<BriefFix> = [.needs]
        for register in RegisterTests.registers {
            let stock = Spec.brief(register), notes = Spec.briefNotes(register)
            #expect(stock.components(separatedBy: Spec.healthLine).count == 2 && notes.components(separatedBy: Spec.briefNotesKeep).count == 2, "\(register.testDescription)")
            #expect(Spec.brief(fixes, register: register) == stock.replacingOccurrences(of: Spec.healthLine, with: Spec.BriefFixWords.needs), "\(register.testDescription)")
            #expect(Spec.briefNotes(fixes, register: register)
                    == notes.replacingOccurrences(of: Spec.briefNotesKeep, with: Spec.briefNotesKeep + " " + Spec.BriefFixWords.needsNotes), "\(register.testDescription)")
            #expect(Spec.brief([], register: register) == stock && Spec.briefNotes([], register: register) == notes, "\(register.testDescription)")
        }
        #expect(Spec.briefNotes([.needs, .wishes]).contains(Spec.briefNotesKeep + " " + Spec.BriefFixWords.needsNotes + " " + Spec.BriefFixWords.wishes))
        // The request: the fix's words, and the rest stock's.
        let models = LocalFixes(brief: fixes)
        #expect(try await Self.restIsStock(.brief, models, [(Spec.BriefFixWords.needs, Spec.healthLine)]))
        #expect(try await Self.restIsStock(.briefNotes, models, [(Spec.BriefFixWords.needs, Spec.healthLine), (" " + Spec.BriefFixWords.needsNotes, "")]))
    }

    @Test("The needs' words give the need no example to copy, only the condition's, which no development, scenario or original file holds; a form's reason is kept as its general kind")
    func needsWords() throws {
        let quoted = { (text: String) in
            text.components(separatedBy: "\"").enumerated().filter { $0.offset % 2 == 1 }.map(\.element)
        }
        #expect(quoted(Spec.BriefFixWords.needs) == ["a broken leg"])
        #expect(quoted(Spec.BriefFixWords.needsNotes).isEmpty)
        #expect(Spec.BriefFixWords.needs.contains("said plainly, as what the person needs or must avoid there, or as the general kind of reason a form may ask for"))
        #expect(Spec.BriefFixWords.needsNotes.hasSuffix(
            " Where the note is a reason a form may ask for, keep only the general kind of reason, as a form would list it, in words the note doesn't use."))
        // The example is in none of the files the development passes read; the control, a word
        // a development scenario holds, is found by the same scan. Never the sealed split.
        let eval = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "Eval")
        var texts: [String] = []
        for folder in ["dev", "scenarios", "originals"] {
            let files = FileManager.default.enumerator(at: eval.appending(path: folder), includingPropertiesForKeys: nil)
            while let file = files?.nextObject() as? URL {
                if let text = try? String(contentsOf: file, encoding: .utf8) { texts.append(text.lowercased()) }
            }
        }
        #expect(texts.count > 100)
        #expect(texts.contains { $0.contains("wheelchair") })
        for example in quoted(Spec.BriefFixWords.needs) + quoted(Spec.BriefFixWords.needsNotes) {
            #expect(!texts.contains { $0.contains(example.lowercased()) }, "\(example)")
        }
    }

    @Test("The details (milestone 8, A3's second J1 amendment): its line after what the brief keeps (and the deadline), before the steps, in every register; its examples in no development file; outside chosen; the rest of the request stock's")
    func details() async throws {
        for register in RegisterTests.registers {
            let fixed = Spec.brief([.details], register: register)
            #expect(fixed.contains(register.brief.keeps + "\n" + Spec.BriefFixWords.details + "\n" + register.brief.steps), "\(register.testDescription)")
            #expect(fixed.components(separatedBy: Spec.BriefFixWords.details).count == 2, "\(register.testDescription)")
            #expect(fixed.replacingOccurrences(of: Spec.BriefFixWords.details + "\n", with: "") == Spec.brief([], register: register), "\(register.testDescription)")
            #expect(Spec.briefNotes([.details], register: register) == Spec.briefNotes([], register: register))
        }
        #expect(Spec.brief([.deadline, .details]).contains(Spec.briefItemLine + "\n" + Spec.BriefFixWords.deadline + "\n" + Spec.BriefFixWords.details + "\n- the steps:"))
        #expect(!LocalFixes.chosen.brief.contains(.details) && BriefFix.details.changesTheWriter)
        #expect(try LocalFixes("needs,details").brief == [.needs, .details])
        for kind in [RequestSkeleton.Kind.brief, .briefNotes] {
            #expect(try await Self.restIsStock(kind, LocalFixes(brief: [.details]), [(Spec.BriefFixWords.details + "\n", "")]), "\(kind.rawValue)")
        }
        // The examples are in none of the files the development passes read; the control, a word a
        // development scenario holds, is found by the same scan. Never the sealed split.
        let quoted = Spec.BriefFixWords.details.components(separatedBy: "\"").enumerated().filter { $0.offset % 2 == 1 }.map(\.element)
        #expect(quoted == ["before 8am", "for three", "a housewarming present"])
        let eval = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "Eval")
        var texts: [String] = []
        for folder in ["dev", "scenarios", "originals"] {
            let files = FileManager.default.enumerator(at: eval.appending(path: folder), includingPropertiesForKeys: nil)
            while let file = files?.nextObject() as? URL {
                if let text = try? String(contentsOf: file, encoding: .utf8) { texts.append(text.lowercased()) }
            }
        }
        #expect(texts.count > 100 && texts.contains { $0.contains("after work") })
        for example in quoted { #expect(!texts.contains { $0.contains(example) }, "\(example)") }
        // Every register's words: none of the shop's.
        for word in RegisterTests.shopWords { #expect(!Spec.BriefFixWords.details.lowercased().contains(word), "\(word)") }
    }

    @Test("The owner: the draw's examples without a colour, and whose note it is after its own sentence; Clef's body is otherwise stock's, byte for byte")
    func owner() async throws {
        let fixes = LocalFixes(draw: [.owner])
        #expect(Spec.draw.contains(Spec.drawExamples) && Spec.draw.contains(Spec.drawOnlyNeeds) && !Spec.DrawFixWords.examples.contains("colour"))
        let fixed = Spec.draw(fixes.draw)
        #expect(fixed.contains(Spec.DrawFixWords.examples) && !fixed.contains(Spec.drawExamples))
        #expect(fixed.contains("Send a note to the brief only for a need of this ask. " + Spec.DrawFixWords.owner.dropLast() + ";\n- which profile the review page should use"))
        // Clef's bodies are the same bytes in every process: put back, the fixed body is the stock one.
        let body = String(decoding: try await RequestSkeleton.body(.draw, models: Self.models(fixes)), as: UTF8.self)
        let stock = String(decoding: try await RequestSkeleton.body(.draw), as: UTF8.self)
        let ownerSent = "Send a note to the brief only for a need of this ask. " + Spec.DrawFixWords.owner.dropLast() + ";"
        #expect(body.replacingOccurrences(of: Spec.DrawFixWords.examples, with: Spec.drawExamples)
            .replacingOccurrences(of: ownerSent, with: Spec.drawOnlyNeeds) == stock)
    }

    @Test("A run carries the chosen fixes, the selection's; an eval's default is stock")
    func runs() async throws {
        #expect(OMLXModels().fixes == .stock && OMLXModels.run.fixes == .chosen)
        #expect(LocalFixes.chosen.name == "over-asks,ids,wishes,deadline,unshown,effort-low,facts,home-notes,owner")
        var chosen = OMLXModels()
        chosen.fixes = .chosen
        // Each fixed request is the chosen fixes' own; the rest are stock.
        let fixed: [RequestSkeleton.Kind: Bool] = [.judgmentClef: true, .draw: true, .brief: LocalFixes.chosen.brief.contains(.deadline),
                                                   .briefNotes: LocalFixes.chosen.brief.contains(where: \.changesTheWriter)]
        for kind in RequestSkeleton.Kind.allCases where kind != .judgmentInkling {
            #expect(try await RequestSkeleton.pin(kind, models: .run) == RequestSkeleton.pin(kind, models: chosen), "\(kind.rawValue)")
            #expect((try await RequestSkeleton.pin(kind, models: .run) != RequestPinTests.pins[kind]) == (fixed[kind] ?? false), "\(kind.rawValue)")
        }
    }
}
