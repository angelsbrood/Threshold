import Fields
import Foundation
@testable import Local
@testable import Orchestrator
import Testing

/// What the sieve, words left out of the ask and the start of one that hangs on something note of a brief, for a pass that counts its switches (milestone 9).
@Suite("What the brief's switches changed, a line for each")
@MainActor
struct RunBriefSwitchesTests {
    typealias Made = RunOwnWordsTests

    /// The lines `brief` leaves with `fixes` on, less their times.
    static func lines(_ brief: RunBrief, _ fixes: Set<BriefFix>, noAnswer: StopReason? = nil) throws -> [SwitchLine] {
        let folder = FileManager.default.temporaryDirectory.appending(path: "brief-switches-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        brief.note(fixes, in: SwitchLog(in: folder), noAnswer: noAnswer)
        return try SwitchLog.read(folder)
    }

    static func hash(_ text: String) -> String { Data(text.utf8).sha256 }

    @Test("The sieve: something else goes than the brief at home; without it a refused brief, and an ask that hangs on something, would have ended the run; where the run ends all the same, it changed nothing")
    func ownWords() async throws {
        let made = try await Made.made(Made.Judge([Made.clean: 0.97]), ask: Made.clean, more: [Made.mug]), line = try Self.lines(made, [.ownWords])
        #expect(line.count == 1 && line[0].name == .ownWords && line[0].place == "brief" && line[0].step == nil && line[0].without == .otherwise && line[0].reason == nil)
        #expect(line[0].went == Self.hash(made.providerText) && line[0].wouldHave == Self.hash(made.homeText) && line[0].went != line[0].wouldHave)
        // At home the brief holds what it left out.
        var refused = made
        refused.brief = Brief(text: made.brief.text + "\nReward: enamel mug", kept: [], dropped: ["enamel mug"])
        let ended = try Self.lines(refused, [.ownWords])
        #expect(refused.refusal == nil && ended.map(\.without) == [.ended] && ended[0].reason == "brief-refused" && ended[0].went == nil)
        var hanging = made
        hanging.hangs = true
        #expect(try hanging.refusal == nil && Self.lines(hanging, [.ownWords]).map(\.reason) == ["depends"])
        // What's told is refused: by itself it ended the run, and beside a brief at home that would have ended it too, or an ask on the person's life, nothing.
        var stopped = made
        stopped.told?.line += ", for the enamel mug"
        stopped.outside?.told?.line += ", for the enamel mug"
        stopped.outside?.ownDropped = ["enamel mug"]
        let other = try Self.lines(stopped, [.ownWords])
        #expect(stopped.refusal != nil && other.map(\.without) == [.otherwise] && other[0].went == Self.hash("stopped") && other[0].wouldHave == Self.hash(made.homeText))
        stopped.hangs = true
        #expect(try Self.lines(stopped, [.ownWords]).map(\.without) == [.same])
        #expect(try Self.lines(made, []).isEmpty && Self.lines(made, [.ownCut]).map(\.name) == [], "a switch that's off writes nothing")
    }

    @Test("Words left out: a line of its own only where the ask doesn't go whole, and it changed something only where the shortened one goes")
    func ownCut() async throws {
        let both: Set<BriefFix> = [.ownWords, .ownCut], judge = Made.Judge([Made.clean: 0.97, Made.short: 0.97])
        let whole = try await Made.made(judge, ask: Made.clean), cut = try await Made.made(judge, ask: Made.telling, cut: Made.short), held = try await Made.made(Made.Judge([:]), ask: Made.telling, cut: Made.short)
        #expect(whole.told?.first == .whole && cut.told?.first == .cut && held.told?.first == .site)
        #expect(try Self.lines(whole, both).map(\.name) == [.ownWords])
        let went = try Self.lines(cut, both), stayed = try Self.lines(held, both)
        #expect(went.map(\.name) == [.ownWords, .ownCut] && went[1].without == .otherwise && went[1].went == Self.hash(cut.providerText) && went[1].wouldHave == nil && went[1].place == "brief")
        #expect(stayed.map(\.name) == [.ownWords, .ownCut] && stayed[1].without == .same && stayed[1].went == nil)
    }

    @Test("No early stop: an ask that hangs on something, or a question nobody answered in time, would have ended the run; one that hangs by its own words alone is told otherwise; else, and where the run ends all the same, it changed nothing")
    func noEarlyStop() async throws {
        let made = try await Made.made(Made.Judge([Made.clean: 0.97]), ask: Made.clean)
        func lines(_ noAnswer: StopReason? = nil, _ change: (inout RunBrief) -> Void = { _ in }) throws -> [SwitchLine] {
            var brief = made
            change(&brief)
            return try Self.lines(brief, [.noEarlyStop], noAnswer: noAnswer)
        }
        let nothing = try lines()
        #expect(nothing.count == 1 && nothing[0].name == .noEarlyStop && nothing[0].place == "start" && nothing[0].without == .same)
        let hangs = try lines { $0.hangs = true }, late = try lines(.noAnswer), both = try lines(.noPick) { $0.hangs = true }
        #expect(hangs.map(\.without) == [.ended] && hangs[0].reason == "depends" && late.map(\.without) == [.ended] && late[0].reason == "no-answer" && both.map(\.reason) == ["depends"])
        let settled = try lines { $0.told?.depends = 0.97 }
        #expect(settled.map(\.without) == [.otherwise] && settled[0].went != nil && settled[0].went != Self.hash(made.providerText), "it's told that it hangs")
        #expect(try lines { $0.told?.depends = 0.02 }.map(\.without) == [.same])
        // It hangs on the person's own life, so it doesn't start.
        #expect(try lines { $0.hangs = true; $0.own?.hangsOnThem = 0.9 }.map(\.without) == [.same])
    }
}
