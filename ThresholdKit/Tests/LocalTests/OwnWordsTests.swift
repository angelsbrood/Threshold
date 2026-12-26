import Foundation
import Testing
@testable import Facts
@testable import Local

@Suite("The brief's first line in the person's own words")
struct OwnWordsTests {
    static let ask = "My cousin Wim can't see red, so rent the canoe with a white stripe for Sunday, not the long one", cut = "rent the canoe with a white stripe for Sunday, not the long one"

    private func sent(_ ask: @escaping @Sendable (OMLXFactNeeds) async throws -> Double) async throws -> String {
        try await QuestionBriefTests.sent { models, wire in _ = try await ask(OMLXFactNeeds(models: models, key: "k", wire: wire)) }
    }

    @Test("The judge gets the site and the line alone, never the ask a line was cut from; whether it asks for the same is asked beside it")
    func judge() async throws {
        let body = try await sent { try await $0.ownWords(Self.cut, site: "Boats: by the hour") }
        for said in ["The site: Boats: by the hour", "The line: \(Self.cut)", Spec.OwnWords.asked, Spec.OwnWords.goes, Spec.OwnWords.held] { #expect(body.contains(said), "\(said)") }
        #expect(!body.contains("Wim") && !body.contains("What the person asked:"))
        let words = try #require(Spec.OwnWords.instructions.components(separatedBy: "\n").last)
        #expect(body.contains(words), "in its own words")
        let same = try await sent { try await $0.sameAsk(Self.cut, as: Self.ask, site: "Boats: by the hour") }
        for said in ["The site: Boats: by the hour", "What the person asked: \(Self.ask)", "The line: \(Self.cut)", Spec.OwnWords.Same.asked] { #expect(same.contains(said), "\(said)") }
    }

    @Test("What a line hangs on is a pick of three, read from the site and the line alone; only the person's own life counts, and a reader that doesn't say lets nothing go")
    func hangsOnThem() async throws {
        let body = try await sent { try await $0.hangsOnThem(Self.cut, site: "Boats: by the hour") }
        for said in ["The site: Boats: by the hour", "The line: \(Self.cut)", Spec.OwnWords.Hangs.asked] + Spec.OwnWords.Hangs.options.map(\.criterion) { #expect(body.contains(said), "\(said)") }
        #expect(!body.contains("Wim") && !body.contains(Spec.OwnWords.asked))
        let words = try #require(Spec.OwnWords.Hangs.instructions.components(separatedBy: "\n").last)
        #expect(body.contains(words), "in its own words, not the other question's")
        #expect(Set(Spec.OwnWords.words).isSuperset(of: Spec.OwnWords.Hangs.words + [Spec.OwnWords.instructions]), "a pass's hash holds them")
        for (picked, theirs) in [("nothing", 0.04), ("site", 0.3), ("person", 0.9)] {
            let rest = 1 - theirs, reply = Data(#"{"model":"clef-oQ4e","answers":{"line":{"type":"choice","choice":"\#(picked)","confidence":0.9,"probabilities":{"nothing":\#(rest * 0.6),"site":\#(rest * 0.4),"person":\#(theirs)}}}}"#.utf8)
            let forwarded = Forwarded { _ in (reply, "application/json") }, models = OMLXModels.run
            let wire = try LocalWire(endpoint: models.endpoint, log: try temporaryLog("local.jsonl"), transport: forwarded.transport)
            #expect(try await OMLXFactNeeds(models: models, key: "k", wire: wire).hangsOnThem(Self.cut, site: nil) == theirs)
        }
        #expect(try await ScriptedFactNeeds().hangsOnThem(Self.cut, site: nil) == 1)
    }

    @Test("How sure the judge is comes back as it says, for each of the two questions")
    func scores() async throws {
        for sure in [0.97, 0.2] {
            for (yes, no) in [("goes", "held"), ("same", "other")] {
                let reply = Data(#"{"model":"clef-oQ4e","answers":{"line":{"type":"choice","choice":"\#(sure > 0.5 ? yes : no)","confidence":\#(max(sure, 1 - sure)),"probabilities":{"\#(yes)":\#(sure),"\#(no)":\#(1 - sure)}}}}"#.utf8)
                let forwarded = Forwarded { _ in (reply, "application/json") }, models = OMLXModels.run
                let wire = try LocalWire(endpoint: models.endpoint, log: try temporaryLog("local.jsonl"), transport: forwarded.transport), needs = OMLXFactNeeds(models: models, key: "k", wire: wire)
                #expect(try await (yes == "goes" ? needs.ownWords(Self.cut, site: nil) : needs.sameAsk(Self.cut, as: Self.ask, site: nil)) == sure)
            }
        }
    }

    @Test("A line only leaves words out when each is the ask's, in its order and no more often: a word added, changed, moved or said twice isn't")
    func onlyLeavesOut() {
        for line in [Self.cut, "Rent the canoe for Sunday", Self.ask, "rent the canoe, the long one"] {
            #expect(OwnWords.onlyLeavesOut(line, of: Self.ask), "\(line)")
        }
        for line in ["", "rent a canoe", "rent the canoes for Sunday", "for Sunday rent the canoe", "rent rent the canoe", "book the canoe for Sunday", "rent the canoe for Sunday Sunday"] {
            #expect(!OwnWords.onlyLeavesOut(line, of: Self.ask), "\(line)")
        }
    }

    @Test("Named parts come out as whole words wherever they stand, with the marks they leave put right; one the ask doesn't say, or nothing left, is no line")
    func without() {
        #expect(OwnWords.without(["My cousin Wim can't see red, so"], ask: Self.ask) == Self.cut)
        #expect(OwnWords.without(["my cousin Wim can’t see red, so"], ask: Self.ask) == Self.cut, "either apostrophe, either case")
        let kite = "Get the kite mended for Petra by Monday, she's flying it at her brother's wedding"
        #expect(OwnWords.without(["for Petra", "she's flying it at her brother's wedding"], ask: kite) == "Get the kite mended by Monday")
        #expect(OwnWords.without([", she's flying it at her brother's wedding"], ask: kite) == "Get the kite mended for Petra by Monday")
        #expect(OwnWords.without([], ask: kite) == kite && OwnWords.without([" "], ask: kite) == kite, "nothing to leave out")
        for part in ["Pet", "etra"] { #expect(OwnWords.without([part], ask: kite) == nil, "a part of a word") }
        #expect(OwnWords.without(["for Paula"], ask: kite) == nil)
        #expect(OwnWords.without([kite], ask: kite) == nil)
        #expect(OwnWords.without(["Petra"], ask: "Petra's kite is torn. Mend it for Petra, please") == "'s kite is torn. Mend it for, please", "every time it's said: the judge reads what's left")
        #expect(OwnWords.without(["for Wim"], ask: "Pour .5 litres, no more, for Wim .") == "Pour .5 litres, no more", "a number keeps its point")
        for parts in [["for Petra"], ["she's flying it at her brother's wedding"], ["the kite", "by Monday"]] {
            #expect(OwnWords.without(parts, ask: kite).map { OwnWords.onlyLeavesOut($0, of: kite) } == true)
        }
    }

    @Test("The writer names the parts and code takes them out: one the ask doesn't say, and nothing goes")
    func writer() async throws {
        for (parts, line) in [(["My cousin Wim can't see red, so"], Self.cut), (["My cousin Bram"], nil), ([], Self.ask)] as [([String], String?)] {
            let forwarded = Forwarded { _ in (streamedBrief(["parts": parts]), "text/event-stream") }, models = OMLXModels.run
            let wire = try LocalWire(endpoint: models.endpoint, log: try temporaryLog("local.jsonl"), transport: forwarded.transport)
            #expect(try await OMLXDecidedWriter(models: models, key: "k", wire: wire).leavingOut(Self.ask, site: "Boats: by the hour") == line)
            let body = String(decoding: try #require(forwarded.requests.first?.httpBody), as: UTF8.self)
            #expect(body.contains("Ask: \(Self.ask)") && body.contains("Boats: by the hour"))
        }
    }
}
