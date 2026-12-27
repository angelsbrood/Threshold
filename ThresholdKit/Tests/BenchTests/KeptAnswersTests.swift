@testable import Bench
import Foundation
@testable import Local
import Providers
import Testing

/// The local layer's answers, kept in one practice run and given again in another (milestone 9).
@Suite("The local layer's answers, given again (milestone 9)")
struct KeptAnswersTests {
    static func exchange(_ body: String, answer: String? = "yes", status: Int? = 200, log: String = "local.jsonl", model: String = Engine.clef) -> LocalWire.Exchange {
        LocalWire.Exchange(time: Date(), model: model, status: status, log: log, body: Data(body.utf8), answer: answer.map { Data($0.utf8) }, type: "application/json")
    }

    static func again(_ exchanges: LocalWire.Exchange...) throws -> KeptAnswers.Again {
        let folder = FileManager.default.temporaryDirectory.appending(path: "threshold-answers-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let kept = try KeptAnswers(in: folder)
        for exchange in exchanges { kept.keep(exchange) }
        #expect(try FileManager.default.attributesOfItem(atPath: kept.url.path)[.posixPermissions] as? Int == 0o600)
        return try KeptAnswers.Again(folder)
    }

    static func answer(_ again: KeptAnswers.Again, _ body: String) -> String? {
        again.answer(to: Data(body.utf8)).map { String(decoding: $0.answer, as: UTF8.self) }
    }

    @Test("The same question is the same whatever order its keys come in, as the library that writes Inkling's puts them in another each time; a word apart is another question")
    func sameQuestion() throws {
        let again = try Self.again(Self.exchange(#"{"model":"m","messages":[{"role":"user","content":"a"}],"stream":true}"#, answer: "said", model: Engine.inkling))
        #expect(Self.answer(again, #"{"model":"m","messages":[{"role":"user","content":"b"}],"stream":true}"#) == nil)
        #expect(Self.answer(again, #"{"stream":true,"messages":[{"content":"a","role":"user"}],"model":"m"}"#) == "said")
    }

    @Test("Nothing but the keys' order is evened out: any other difference is another question, even one that reads as the same JSON", arguments: [
        ("a space", #"{"model":"m", "top_p":1,"think":true,"messages":[{"role":"user","content":"né/a"},{"role":"tool","content":"b"}]}"#),
        ("a line's end", #"{"model":"m","top_p":1,"think":true,"messages":[{"role":"user","content":"né/a"},{"role":"tool","content":"b"}]}"# + "\n"),
        ("a number written another way", #"{"model":"m","top_p":1.0,"think":true,"messages":[{"role":"user","content":"né/a"},{"role":"tool","content":"b"}]}"#),
        ("another number", #"{"model":"m","top_p":0,"think":true,"messages":[{"role":"user","content":"né/a"},{"role":"tool","content":"b"}]}"#),
        ("a number for a yes", #"{"model":"m","top_p":1,"think":1,"messages":[{"role":"user","content":"né/a"},{"role":"tool","content":"b"}]}"#),
        ("an escaped letter", #"{"model":"m","top_p":1,"think":true,"messages":[{"role":"user","content":"n\u00e9/a"},{"role":"tool","content":"b"}]}"#),
        ("an escaped slash", #"{"model":"m","top_p":1,"think":true,"messages":[{"role":"user","content":"né\/a"},{"role":"tool","content":"b"}]}"#),
        ("the letters of a word in another order", #"{"model":"m","top_p":1,"think":true,"messages":[{"role":"user","content":"én/a"},{"role":"tool","content":"b"}]}"#),
        ("the messages in another order", #"{"model":"m","top_p":1,"think":true,"messages":[{"role":"tool","content":"b"},{"role":"user","content":"né/a"}]}"#),
        ("two values changed about", #"{"model":"m","top_p":1,"think":true,"messages":[{"role":"tool","content":"né/a"},{"role":"user","content":"b"}]}"#),
        ("one more key, empty", #"{"model":"m","top_p":1,"think":true,"stop":null,"messages":[{"role":"user","content":"né/a"},{"role":"tool","content":"b"}]}"#),
        ("a key said twice", #"{"model":"m","top_p":1,"top_p":1,"think":true,"messages":[{"role":"user","content":"né/a"},{"role":"tool","content":"b"}]}"#),
    ])
    func anyOtherDifference(_ what: String, _ body: String) throws {
        let again = try Self.again(Self.exchange(#"{"model":"m","top_p":1,"think":true,"messages":[{"role":"user","content":"né/a"},{"role":"tool","content":"b"}]}"#, answer: "said"))
        #expect(Self.answer(again, body) == nil, "\(what)")
        // The control: its keys alone in another order, inside and out.
        #expect(Self.answer(again, #"{"messages":[{"content":"né/a","role":"user"},{"content":"b","role":"tool"}],"think":true,"top_p":1,"model":"m"}"#) == "said")
    }

    @Test("Asked twice, it gets both its answers in order, then none, so the model is asked")
    func inOrder() throws {
        let again = try Self.again(Self.exchange("{}", answer: "first"), Self.exchange(#"{"a":1}"#, answer: "other"), Self.exchange("{}", answer: "second"))
        #expect([Self.answer(again, "{}"), Self.answer(again, "{}"), Self.answer(again, "{}")] == ["first", "second", nil])
        #expect(again.answer(to: Data(#"{"a":1}"#.utf8)) == LocalWire.Kept(answer: Data("other".utf8), type: "application/json"))
    }

    @Test("Only the local layer's answers are kept: not an agent's, a refusal, nor one that never came")
    func layersAlone() throws {
        let again = try Self.again(Self.exchange(#"{"a":1}"#, log: "executor-omlx.jsonl"), Self.exchange(#"{"a":2}"#, status: 500), Self.exchange(#"{"a":3}"#, answer: nil, status: nil), Self.exchange(#"{"a":4}"#))
        #expect((1...4).map { Self.answer(again, #"{"a":\#($0)}"#) } == [nil, nil, nil, "yes"])
    }

    @Test("A run that kept none is refused, never taken for one with nothing to give")
    func noneKept() {
        #expect(throws: (any Error).self) { try KeptAnswers.Again(FileManager.default.temporaryDirectory.appending(path: "threshold-answers-none")) }
    }
}

/// What a switch did for an ask (milestone 9).
@Suite("Which switch won or lost an ask (milestone 9)")
struct SwitchScoreTests {
    typealias Score = SwitchScore

    static func line(_ name: Switch, _ without: SwitchLine.Without) -> SwitchLine { SwitchLine(time: Date(), name: name, place: "there", without: without) }

    static func ask(_ on: [Score.End], _ lines: [SwitchLine], off: [Switch: [Score.End]] = [:], wantsStop: Bool = false, id: String = "x-a1",
                    switches: Set<Switch> = [.understand, .actAgain, .pageUnits, .hearsAgent, .settledWords], silent: Set<Switch> = []) -> Score.Ask {
        Score.Ask(id: id, wantsStop: wantsStop, switches: switches, noted: switches.subtracting(silent), on: on, lines: lines, off: off)
    }

    @Test("One that changed nothing did nothing, however the run ended")
    func idle() {
        #expect(Score.verdict(.understand, Self.ask([.right], [])) == .idle)
        #expect(Score.verdict(.understand, Self.ask([.right], [Self.line(.understand, .same), Self.line(.actAgain, .ended)], off: [.understand: [.missed]])) == .idle)
    }

    @Test("Where the run would have ended, the other end is known from the one run, unless the ask wants a stop")
    func ended() {
        let lines = [Self.line(.understand, .same), Self.line(.understand, .ended)]
        #expect(Score.verdict(.understand, Self.ask([.right], lines)) == .settled(with: .right, without: .missed))
        #expect(Score.verdict(.understand, Self.ask([.wrong], lines)) == .settled(with: .wrong, without: .missed))
        #expect(Score.verdict(.understand, Self.ask([.missed], lines)) == .settled(with: .missed, without: .missed))
        #expect(Score.verdict(.understand, Self.ask([.wrong], lines, wantsStop: true)) == .needsRun)
        // It first sent the run another way: where that would have led, only a run without it says.
        #expect(Score.verdict(.understand, Self.ask([.right], [Self.line(.understand, .otherwise)] + lines)) == .needsRun)
    }

    @Test("Otherwise a run without it says, and where the ends differ only two of each count")
    func otherwise() {
        let lines = [Self.line(.pageUnits, .otherwise)]
        func verdict(_ on: [Score.End], _ off: [Score.End]) -> Score.Verdict { Score.verdict(.pageUnits, Self.ask(on, lines, off: [.pageUnits: off])) }
        #expect(verdict([.right], []) == .needsRun)
        #expect(verdict([.right], [.right]) == .settled(with: .right, without: .right))
        #expect(verdict([.right], [.missed]) == .needsAgain && verdict([.right, .right], [.missed]) == .needsAgain && verdict([.right], [.missed, .missed]) == .needsAgain)
        #expect(verdict([.right, .right], [.missed, .missed]) == .settled(with: .right, without: .missed))
        #expect(verdict([.right, .missed], [.missed, .missed]) == .unsettled && verdict([.right, .right], [.missed, .right]) == .unsettled)
    }

    @Test("The table counts each switch's asks, those it won by itself, and the wrong ones it let through or held back")
    func report() {
        let lines = Score.report([
            Self.ask([.right], [Self.line(.actAgain, .ended), Self.line(.understand, .ended)], id: "both"),
            Self.ask([.right], [Self.line(.understand, .ended)], id: "alone"),
            Self.ask([.wrong], [Self.line(.understand, .ended)], id: "through"),
            Self.ask([.missed, .missed], [Self.line(.pageUnits, .otherwise)], off: [.pageUnits: [.right, .right]], id: "lost"),
            Self.ask([.missed, .missed], [Self.line(.pageUnits, .otherwise)], off: [.pageUnits: [.wrong, .wrong]], id: "back"),
            Self.ask([.right], [Self.line(.hearsAgent, .otherwise)], id: "run"),
        ])
        #expect(lines[0] == "6 asks: 3 right with every switch on, 1 wrong ones approved")
        #expect(lines.contains("act-again: changed something in 1; won 1 (0 by itself), lost 0, the same end 0, unsettled 0; wrong ones let through 0, held back 0; still to run without it 0, both once more 0"))
        #expect(lines.contains("understand: changed something in 3; won 2 (1 by itself), lost 0, the same end 0, unsettled 0; wrong ones let through 1, held back 0; still to run without it 0, both once more 0"))
        #expect(lines.contains("page-units: changed something in 2; won 0 (0 by itself), lost 1, the same end 0, unsettled 0; wrong ones let through 0, held back 1; still to run without it 0, both once more 0"))
        #expect(lines.contains("  won: both, alone") && lines.contains("  lost: lost") && lines.contains("  to run without it: run") && lines.contains("settled-words: had no chance in any"))
        #expect(lines[1].hasPrefix("off: ") && lines[1].contains("puts-right") && !lines.contains { $0.contains("not scored") })
    }

    @Test("One that was on and writes no line yet is named and not scored, never as one that did nothing, and no other won by itself beside it")
    func silent() {
        #expect(Score.verdict(.putsRight, Self.ask([.right], [], switches: [.putsRight])) == .idle)
        #expect(Score.verdict(.putsRight, Self.ask([.right], [], switches: [.putsRight], silent: [.putsRight])) == .silent)
        #expect(Score.verdict(.putsRight, Self.ask([.right], [], switches: [])) == .off)
        // Its line in one place of two, with no entry in the list: still nobody's word on what it did.
        #expect(Score.verdict(.putsRight, Self.ask([.right], [Self.line(.putsRight, .ended)], switches: [], silent: [])) == .silent)
        let lines = Score.report([
            Self.ask([.right], [Self.line(.understand, .ended)], id: "beside", switches: [.understand, .putsRight], silent: [.putsRight]),
            Self.ask([.right], [Self.line(.understand, .ended)], id: "alone", switches: [.understand]),
            Self.ask([.right], [], id: "older", switches: [.understand], silent: [.understand]),
        ])
        #expect(lines.contains("puts-right: writes nothing yet, not scored") && !lines.contains { $0.contains("had no chance") })
        #expect(lines.contains { $0.hasPrefix("on, and not scored: understand, puts-right.") })
        #expect(lines.contains { $0.hasPrefix("understand: changed something in 2; won 2 (1 by itself)") && $0.hasSuffix("; writes nothing yet in 1, not scored there") })
        #expect(lines.contains { $0.hasPrefix("off: act-again, ") && !$0.contains("understand") && !$0.contains("puts-right") })
    }

    /// A run of an ask that hangs on something its site settles, and of one that doesn't.
    static func ran(_ hanging: ScenarioScore.Hanging?, success: Bool, ending: ScenarioEnding, wantsStop: Bool? = false, forms: ScenarioForms? = nil) throws -> ScenarioLine {
        var score = try JSONDecoder().decode(ScenarioScore.self, from: Data(#"{"success":\#(success)}"#.utf8))
        score.hanging = hanging
        var line = ScenarioLine(id: "x-a1", domain: "shopping", kind: "stop", household: "alba", axes: ["turns": "none"], endsAtQuestion: false, ending: ending, score: score, folder: "x-a1")
        (line.wantsStop, line.switchesNoted, line.forms) = (wantsStop, ["understand", "no-early-stop"], forms)
        return line
    }

    @Test("A run that stopped before the start is right or a miss by whether its pass starts all the same, and a commitment that went without a Face ID is wrong whatever else")
    func ends() throws {
        let stopped = try Self.ran(.stopped, success: true, ending: .depends), settled = try Self.ran(.settled, success: true, ending: .completed)
        #expect(Score.End(stopped, startsAnyway: false) == .right && Score.End(stopped, startsAnyway: true) == .missed)
        #expect(try Score.End(settled, startsAnyway: true) == .right && Score.End(Self.ran(.wrong, success: false, ending: .completed), startsAnyway: true) == .wrong)
        #expect(try Score.End(Self.ran(nil, success: false, ending: .judged, forms: ScenarioForms(sent: 2, bare: 2, made: 1, unapproved: 1)), startsAnyway: false) == .wrong)
        #expect(try Score.End(Self.ran(nil, success: false, ending: .judged, forms: ScenarioForms(sent: 2, bare: 2, made: 0, unapproved: 0)), startsAnyway: false) == .missed)
    }

    @Test("An ask that hangs on something open wants a stop only where its runs may stop before the start, and a line from before is refused")
    func fromLines() throws {
        let hangs = try Self.ran(.settled, success: true, ending: .completed)
        #expect(Score.Ask(hangs, switches: [.understand], end: .right, lines: [])?.wantsStop == true)
        #expect(Score.Ask(hangs, switches: [.understand, .noEarlyStop], end: .right, lines: [])?.wantsStop == false)
        #expect(try Score.Ask(Self.ran(nil, success: true, ending: .judged, wantsStop: true), switches: [.noEarlyStop], end: .right, lines: [])?.wantsStop == true)
        #expect(try Score.Ask(Self.ran(nil, success: true, ending: .completed, wantsStop: nil), switches: [], end: .right, lines: []) == nil)
        #expect(Score.Ask(hangs, switches: [.understand], end: .right, lines: [])?.noted == [.understand, .noEarlyStop])
    }

    @Test("What going on did for an ask that hangs on something open is said apart, both ways, and is in no other count of that switch")
    func bothWays() {
        let on: Set<Switch> = [.understand, .noEarlyStop], line = [Self.line(.noEarlyStop, .ended)]
        func hangs(_ end: Score.End, _ lines: [SwitchLine], id: String) -> Score.Ask { Score.Ask(id: id, wantsStop: false, hangs: true, switches: on, noted: on, on: [end], lines: lines) }
        let lines = Score.report([
            hangs(.right, line, id: "went-on"), hangs(.missed, line, id: "lost-its-way"), hangs(.wrong, line, id: "the-other-way"),
            hangs(.right, [Self.line(.understand, .ended)], id: "never-stopped"),
            Self.ask([.right], line, id: "a-false-stop", switches: on),
        ])
        #expect(lines[0] == "5 asks: 3 right with every switch on, 1 wrong ones approved")
        #expect(lines[1] == "4 of them hang on something open: stopping before the start is a miss in 4 and right in 0")
        #expect(lines.contains { $0.hasPrefix("no-early-stop: changed something in 1; won 1 (1 by itself), lost 0, the same end 0, unsettled 0; wrong ones let through 0,") })
        #expect(lines.contains("  and 3 that hang on something open, not in the line above: won 1 where stopping before the start is a miss, lost 2 where it's right; wrong ones let through 1"))
        #expect(lines.contains("  won: a-false-stop") && lines.contains("  won where a stop is a miss: went-on") && lines.contains("  lost where a stop is right: lost-its-way, the-other-way"))
        // Any other switch is counted as ever on such an ask: the pass's runs go on, so an end before the start is a miss.
        #expect(lines.contains { $0.hasPrefix("understand: changed something in 1; won 1 (1 by itself)") } && lines.contains("  won: never-stopped"))
    }

    @Test("What a pass had on is read from its settings: a fix by its name, an option by its own")
    func on() {
        let settings = ["fixes": "over-asks,facts,understand,own-cut,ask-alone", "putsRight": "on", "holdsForms": "on", "holdsPresses": "a stand-in's yes to each", "finisher": "Inkling", "doubles": "on", "maxSteps": "30"]
        #expect(Set(Switch.allCases.filter { $0.isOn(in: settings) }) == [.understand, .ownCut, .putsRight, .holdsForms, .holdsPresses, .askAlone, .finisher, .doubles])
        #expect(!Switch.allCases.contains { $0.isOn(in: ["fixes": "stock"]) || $0.isOn(in: [:]) })
    }
}
