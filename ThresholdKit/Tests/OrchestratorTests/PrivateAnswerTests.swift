import Facts
import Fields
import Foundation
@testable import Local
import MockKit
@testable import Orchestrator
import Testing

/// Milestone 9, F7 (the person, 2026-12-24: "Ask me every time"): an answer to a site that only a health or
/// circumstance note gives goes by the person's tap in the site's own question, whatever words the site
/// asks in. The walks and the stand-ins are `RunHomeNotesTests`'.
@MainActor @Suite("An answer only a private note gives")
struct PrivateAnswerTests {
    typealias Kit = RunHomeNotesTests
    static let slow = HomeNotes.Note(id: UUID(), words: "[health] Slow, for my heart."), sample = "Book me on the ridge walk"
    static let on: Set<BriefFix> = [.facts, .homeNotes, .askPrivate, .mendLines]

    /// `sent`: the notes the writer is given. `told`: what the draw's read found, nil without the switch.
    static func made(_ facts: [WrittenFact] = [Kit.walk], sent: [HomeNotes.Note] = [], told: [SiteChoices.Told]?, phone: Kit.Phone?, ask: String = sample, spec: KitSpec = Kit.spec, home notes: HomeNotes = HomeNotes(), needs: any FactNeeds = ScriptedFactNeeds(),
                     fixes: Set<BriefFix> = on) async throws -> (brief: RunBrief, chooser: Kit.Reading) {
        let chooser = Kit.Reading(), home = HomeRead(notes: notes, spec: spec, calendar: KitCalendar(today: Kit.today, timeZone: .gmt), told: told)
        chooser.site = spec
        let layer = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [ask: DecidedTask(action: "book", facts: facts)]), chooser: chooser, needs: needs, pairer: chooser.pairer)
        let local = LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: ScriptedJudge(), wire: nil, fixes: LocalFixes(brief: fixes), facts: layer)
        var made = try await RunBrief.fromFacts(local, layer, task: ask, notes: sent.map(\.words), entries: sent.map(\.id), names: [], register: .general(asked: [], commits: true), site: "Walks: Guided walks",
                                                choices: spec.choices, home: home, template: spec.holds, today: Kit.today)
        try await made.askOpen(home, facts: layer, chooser: phone)
        return (made, chooser)
    }
    static func told(_ option: String = "Slow", _ label: String = "Group", by note: HomeNotes.Note = slow) -> SiteChoices.Told { SiteChoices.Told(label: label, option: option, entry: note.id) }
    static let start = HomeNotes.Note(id: UUID(), words: "[note] From Keswick, always.")

    @Test("Without the switch a sent health note decides the site's choice, and its own word ends the run, as before; with it the person is asked, its answer marked, and their tap goes in the site's words")
    func askedAndTapped() async throws {
        let quiet = Kit.Phone(["Start from": "Grange"]), before = try await Self.made(sent: [Self.slow], told: nil, phone: quiet, fixes: [.facts, .homeNotes])
        #expect(before.brief.decided.first { $0.label == "Group" }?.source == .entry(Self.slow.id) && before.brief.refusal == .holdsCondition(1) && quiet.asked.isEmpty && before.brief.home?.told == nil && before.brief.withheld.isEmpty)

        let phone = Kit.Phone(["Group": "Slow", "Start from": "Grange"]), made = try await Self.made(sent: [Self.slow], told: [Self.told()], phone: phone)
        #expect(phone.asked.map(\.question) == ["Group", "Start from"] && phone.asked[0].rows == ["Slow", "Steady"])
        #expect(phone.asked[0].marks.map(\.note) == [Self.slow.id] && phone.asked[0].marks.map(\.option) == [OpenChoice.id(0)])
        #expect(made.brief.decided.first { $0.label == "Group" }?.source == .person && made.brief.brief.text.contains("Group: Slow") && made.brief.refusal == nil, "the note's own word, by the person's tap")
        #expect(made.brief.home?.told == ["Group"] && made.brief.withheld.isEmpty && made.brief.usedFromHome.isEmpty, "a note the writer was given is on the card already")
        // The read that decides is never given the note.
        #expect(made.chooser.requests.allSatisfy { !$0.notes.contains(Self.slow.words) })
        // The other row is theirs too, and an ask-first note left at home for the question is on the card.
        let other = try await Self.made(told: [Self.told()], phone: Kit.Phone(["Group": "Steady", "Start from": "Grange"]))
        #expect(other.brief.brief.text.contains("Group: Steady") && !other.brief.brief.text.contains("Slow") && other.brief.usedFromHome.isEmpty)
        #expect(try await Self.made(told: [Self.told()], phone: Kit.Phone(["Group": "Slow", "Start from": "Grange"])).brief.usedFromHome == [Self.slow.id])
    }

    @Test("What the ask says goes unasked, the same as the note or not; where they differ the ask's goes and it's counted")
    func theAskSaysIt() async throws {
        for (word, otherwise) in [("slow", nil), ("steady", ["Group"])] as [(String, [String]?)] {
            let phone = Kit.Phone(["Start from": "Grange"]), made = try await Self.made(sent: [Self.slow], told: [Self.told()], phone: phone, ask: "Book me on the ridge walk, the \(word) group")
            #expect(phone.asked.map(\.question) == ["Start from"] && made.brief.home?.told == [] && made.brief.home?.toldOtherwise == otherwise && made.brief.withheld.isEmpty, "\(word)")
        }
    }

    @Test("An answer written from such a note under another label is asked about too, and is in no brief until the tap")
    func written() async throws {
        let pace = WrittenFact(label: "Pace", relation: .equal, type: .option, value: "Slow", source: "note 1"), phone = Kit.Phone(["Group": "Slow", "Start from": "Grange"])
        let made = try await Self.made([Kit.walk, pace], sent: [Self.slow], told: [], phone: phone)
        #expect(phone.asked.map(\.question) == ["Group", "Start from"] && phone.asked[0].marks.map(\.note) == [Self.slow.id] && !made.brief.brief.text.contains("Pace"))
        // What no such note says is decided as before.
        let calm = HomeNotes.Note(id: UUID(), words: "[preference] A slow pace, always."), kept = try await Self.made([Kit.walk, pace], sent: [calm], told: [], phone: Kit.Phone(["Start from": "Grange"]))
        #expect(kept.brief.brief.text.contains("Pace: Slow") && kept.brief.home?.told == [])
        // A pick from another note says which it was among all the notes, though the read had fewer.
        let picks = try #require(try await Self.made(sent: [Self.slow, Self.start], told: [], phone: nil).brief.made?.picks)
        #expect(picks.facts.map(\.source) == [.entry(Self.start.id)] && picks.options.map(\.note) == [1] && picks.chosen.first { $0.label == "Start from" }?.note == 1)
    }

    @Test("\"Not now\" ends the run before a room; with no phone the answer stays on the Mac and the last page is held to it")
    func notNow() async throws {
        await #expect(throws: NoAnswer.self) { try await Self.made(sent: [Self.slow], told: [Self.told()], phone: Kit.Phone([:])) }
        let alone = try await Self.made(sent: [Self.slow], told: [Self.told()], phone: nil).brief, place = try #require(alone.decided.firstIndex { $0.label == "Group" })
        #expect(!alone.brief.text.contains("Slow") && !alone.providerText.contains("Slow") && alone.refusal == nil && alone.withheld == [place] && alone.neededAtTheEnd.contains(place) && !alone.needed.contains(place))
        let rule = RunRule(decided: alone.decided, needed: alone.neededAtTheEnd, pairer: ScriptedPairer(), needs: alone.needs, telling: alone.tellingAtTheEnd, withheld: alone.withheld)
        #expect(!rule.inBrief.contains(alone.decided[place]) && rule.inBrief.count == alone.needed.count, "no agent is told what the brief wasn't")
        #expect(alone.home?.open.contains("Group") == true && alone.home?.asked == false && alone.siteWords == ["Slow"] && !RunScreen(brief: alone, startURL: nil).leftOut.contains("Slow"), "the page says the option itself")
        #expect(alone.toldForPages.count == 1 && alone.quiet(under: LocalFixes(brief: Self.on)) == alone.toldForPages)
        for fixes in [Self.on, [.facts, .askPrivate]] { #expect(try await MendedLinesTests.offered(alone, MendedLinesTests.group, fixes) == .narrowed([0, 1, 2]), "nor does a page's mark tell it") }
        // Nor does a note that shares no word with the answer, which the check can't see.
        let weak = HomeNotes.Note(id: UUID(), words: "[health] My heart is weak."), unseen = try await Self.made(sent: [weak], told: [Self.told(by: weak)], phone: nil).brief
        #expect(!unseen.providerText.contains("Slow") && unseen.mended == 0 && unseen.withheld.count == 1)
    }

    @Test("What such a note says stays quiet on a page of times too when the brief left it out, and is read against them when the brief says it")
    func leftOutOfTheBrief() async throws {
        // Said as a need, so no check of words sees it.
        let weak = HomeNotes.Note(id: UUID(), words: "[health] My heart is weak, so a late start."), late = WrittenFact(label: "Setting off", relation: .equal, type: .text, value: "a late start", source: "note 1")
        for (needs, quiet) in [(Kit.Leaving(labels: ["Setting off"]), true), (Kit.Leaving(labels: []), false)] {
            let made = try await Self.made([Kit.walk, late], sent: [weak], told: [], phone: nil, needs: needs).brief, place = try #require(made.decidedForPages.firstIndex { $0.label == "Setting off" })
            #expect(made.refusal == nil && made.withheld.isEmpty && made.toldForPages == [place] && made.providerText.contains("a late start") != quiet)
            #expect(made.quiet(under: LocalFixes(brief: Self.on)) == (quiet ? [place] : []))
        }
    }

    @Test("The person's tap is theirs to say, though its words are among what the brief left out")
    func tapped() async throws {
        var spec = Kit.spec
        spec.pages = [.items, .questions([KitQuestion(id: "along", label: "Anyone along?", style: .choice, choices: ["With my mother", "Nobody"])])]
        let party = WrittenFact(label: "For", relation: .equal, type: .party, value: "mother", source: "ask"), phone = Kit.Phone(["Anyone along?": "With my mother", "Group": "Steady"])
        let made = try await Self.made([Kit.walk, party], told: [Self.told("With my mother", "Anyone along?")], phone: phone, ask: "Book me on the ridge walk for mother", spec: spec, needs: Kit.Leaving(labels: ["For"])).brief
        #expect(made.brief.dropped == ["mother"] && made.brief.text.contains("Anyone along?: With my mother") && made.refusal == nil)
    }

    /// A form that asks four things about the person.
    nonisolated static func prying(_ count: Int) -> KitSpec {
        KitSpec(host: "pry.test", name: "Pry", tagline: "Walks", description: "", items: [KitItem(id: "ridge", name: "Ridge walk", summary: "")],
                pages: [.items, .questions((0..<count).map { KitQuestion(id: "q\($0)", label: "Question \($0)", style: .choice, choices: ["Yes \($0)", "Never \($0)"]) })],
                commitment: [KitFactSpec("Walk", from: "line.name", origin: .chosen, group: .line), KitFactSpec(nil, from: "answers", origin: .entered)], fields: [])
    }

    @Test("A site that asks for more than three such answers gets none: the run stops before any is asked, and before a room")
    func tooMany() async throws {
        for count in 3...5 {
            let answers = (0..<count).map { Self.told("Yes \($0)", "Question \($0)") }, phone = Kit.Phone(Dictionary(uniqueKeysWithValues: (0..<count).map { ("Question \($0)", "Yes \($0)") }))
            if count == 3 {
                #expect(try await Self.made(told: answers, phone: phone, spec: Self.prying(count)).brief.home?.told?.count == 3 && phone.asked.count == 3)
            } else {
                await #expect(throws: RunBrief.Refusal.asksTooMuch(count)) { try await Self.made(told: answers, phone: phone, spec: Self.prying(count)) }
                #expect(phone.asked.isEmpty)
            }
        }
        #expect(StopReason.beforeTheRoom(RunBrief.Refusal.asksTooMuch(4), otherwise: .writerFailed) == .briefRefused)
        // Choices no private note answers aren't counted.
        let open = Kit.Phone(Dictionary(uniqueKeysWithValues: (0..<5).map { ("Question \($0)", "Yes \($0)") }))
        #expect(try await Self.made(told: [], phone: open, spec: Self.prying(5)).brief.home?.told == [] && open.asked.count == 5)
    }

    @Test("What such a note says to a question that offers no options has no row to tap: it stays out of the brief and the last page is held to it; another note's goes as before")
    func freeQuestion() async throws {
        let spec = KitSpec(host: "walks.test", name: "Walks", tagline: "Guided walks", description: "", items: [KitItem(id: "ridge", name: "Ridge walk", summary: "")],
                           pages: [.items, .questions([KitQuestion(id: "need", label: "Anything we should know?", style: .text)])],
                           commitment: [KitFactSpec("Walk", from: "line.name", origin: .chosen, group: .line), KitFactSpec(nil, from: "answers", origin: .entered)], fields: [])
        let need = WrittenFact(label: "Anything we should know?", relation: .equal, type: .text, value: "a slow start", source: "note 1")
        // Said as a need, so the check for a condition's words lets it go: only its place keeps it back.
        for (kind, held) in [("health", true), ("circumstance", true), ("preference", false)] {
            let made = try await Self.made([Kit.walk, need], sent: [HomeNotes.Note(id: UUID(), words: "[\(kind)] My heart is weak, so a slow start.")], told: [], phone: nil, spec: spec).brief
            #expect(made.brief.text.contains("a slow start") != held && made.withheld.isEmpty != held && made.neededAtTheEnd.count == 2 && made.refusal == nil, "\(kind)")
        }
    }
}
