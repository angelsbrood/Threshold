import CleanRoom
import Facts
import Foundation
import Household
@testable import Local
import MockKit
@testable import Orchestrator
import Testing

/// Milestone 9, the mask (the planner, 2026-12-25, after kestrelrow-ballots-a1): under `ask-alone` no note reaches
/// the brief's writer, so what's sent is the same whatever the notes say. What they say of the errand is used at
/// home. The walks and the stand-ins are `RunHomeNotesTests`'.
@MainActor @Suite("The brief from the ask alone")
struct AskAloneTests {
    typealias Kit = RunHomeNotesTests

    /// Writes the walk from the ask, and from each note it's given what `says` makes of a word in it: as Inkling did
    /// with the ballot, a line nobody asked for. Keeps the notes it was given.
    final class Writing: DecidedWriter, @unchecked Sendable {
        let says: [String: WrittenFact]
        var given: [[String]] = []
        var name: String { "writing" }
        private let asks: [WrittenFact]
        @MainActor init(_ says: [String: WrittenFact], asks: [WrittenFact]? = nil) { (self.says, self.asks) = (says, asks ?? [Kit.walk]) }
        func decide(ask: String, notes: [String], today: Date, site: String?, commits: Bool, calendar: Calendar) async throws -> DecidedTask {
            given.append(notes)
            let noted = notes.enumerated().flatMap { place, note in
                says.sorted { $0.key < $1.key }.filter { note.contains($0.key) }.map { _, fact in WrittenFact(label: fact.label, relation: fact.relation, type: fact.type, value: fact.value, source: fact.source.isEmpty ? "note \(place + 1)" : fact.source) }
            }
            return DecidedTask(action: "book", facts: asks + noted)
        }
    }

    /// Finds every fact needed but those with the labels it leaves, and counts what it's asked.
    final class Judging: FactNeeds, @unchecked Sendable {
        let kit: Kit.Leaving
        var asked = 0
        /// How sure it is, under the sieve, that a line says nothing of anyone.
        var lets = 0.0
        /// What it says of a line that holds a choice of the person's instead (`ChosenTold`).
        var ofChoices: (@Sendable (String) throws -> Double)?
        /// How likely it is that an ask hangs on the person's own life; nil for no answer.
        var life: Double? = 0
        var name: String { "judging" }
        init(leaves: Set<String> = []) { kit = Kit.Leaving(labels: leaves) }
        func needs(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Need] { asked += site.requests(facts.count); return try await kit.needs(facts, site: site) }
        func tells(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Double] { asked += 1; return try await kit.tells(facts, site: site) }
        func reads(_ facts: [DecidedFact], left: [String], site: NeedsSite) async throws -> BriefRead { asked += 1; return try await kit.reads(facts, left: left, site: site) }
        func goesOut(_ question: String, beside: [String], ask: String, site: String?) async throws -> Double { asked += 1; return 1 }
        func ownWords(_ line: String, site: String?) async throws -> Double {
            asked += 1
            return if let ofChoices, line.contains("Chosen") { try ofChoices(line) } else { lets }
        }
        func hangsOnThem(_ line: String, site: String?) async throws -> Double {
            asked += 1
            guard let life else { throw FakeRoomError("no answer") }
            return life
        }
    }

    /// A household of `entries`, whose person says yes to all.
    final class Home: ContextSource {
        let file: HouseholdFile
        init(_ entries: [Compartment.Entry]) {
            var file = HouseholdFile.synthetic
            file.entries = entries
            self.file = file
        }
        var isInvented: Bool { true }
        func compartment() async throws -> Compartment { file.compartment }
        func ask(_ question: DrawQuestion) async throws -> DrawAnswer { DrawAnswer(allowed: question.sensitive, kept: question.contradictions.compactMap(\.first)) }
        func show(_ line: DrawLine) async {}
    }

    static func entry(_ kind: ContextEntry.Kind, _ text: String) -> Compartment.Entry {
        Compartment.Entry(id: UUID(), text: text, kind: kind, sensitive: false, written: Date(timeIntervalSince1970: 0), profile: nil)
    }
    static func says(_ label: String, _ value: String) -> WrittenFact { WrittenFact(label: label, relation: .equal, type: .text, value: value, source: "") }

    /// The walks' site with a page to commit on.
    static let site: KitSpec = {
        var spec = Kit.spec
        (spec.host, spec.description) = ("walks.threshold.test", "Book a guided walk.")
        for index in spec.items.indices { spec.items[index].summary = "A day on the fells." }
        spec.pages = [.listing(KitListing()), .detail(KitDetail()), .items, .questions(Kit.questions), .review(KitReview(title: "Your walk", button: "Book")), .confirmation(title: "Booked")]
        return spec
    }()

    @MainActor struct Made {
        var options: Orchestrator.Options
        var family: GroundFamily
        var layer: LocalLayer
        var writer: Writing
        var chooser: Kit.Reading
        var judge: Judging

        func sent() async throws -> Orchestrator.Sent { try await Orchestrator.sent(options, family: family, layer: layer, authorizer: Choosing()) }

        /// The same steps, for the brief itself.
        func brief(alone: Bool, granted: [String] = []) async throws -> RunBrief { try await drawn(alone: alone, granted: granted).brief }
        func drawn(alone: Bool, granted: [String] = [], byCode: String? = nil) async throws -> (brief: RunBrief, draw: RunDraw) {
            let source = options.context!, draw = try await RunDraw.run(try await RunContext.read(source), ask: options.task, layer: layer, source: source, authorizer: Choosing(), register: family.register,
                                                                       today: Kit.today, askAlone: alone)
            return (try await RunBrief.ofRun(RunBrief.Making(layer: layer, task: options.task, draw: draw, granted: granted, register: family.register, site: "Walks: Guided walks", spec: AskAloneTests.site,
                                                             byCode: byCode, chooser: options.chooser, today: Kit.today)), draw)
        }
    }

    /// A run of the walks' ask on a household whose every entry the draw picks; under `ask-alone` on an outline, unless `outlined` says otherwise.
    static func made(_ entries: [Compartment.Entry], says: [String: WrittenFact] = [:], alone: Bool, outlined: Bool? = nil, phone: Kit.Phone? = nil, leaves: Set<String> = [], ask: String = Kit.ask, asks: [WrittenFact]? = nil, site: KitSpec = site, draws: Bool = true) throws -> Made {
        let family = try GroundFamily.kit(site), chooser = Kit.Reading(), writer = Writing(says, asks: asks), judge = Judging(leaves: leaves), nowhere = FileManager.default.temporaryDirectory.appending(path: "AskAlone-none")
        chooser.site = site
        var options = Orchestrator.Options.asked(ask, out: nowhere, room: RoomManager.Settings(golden: nowhere, rooms: nowhere), notes: [])
        options.context = Home(entries)
        options.ground = Ground.standard.adding(family)
        options.family = family.name
        options.today = Kit.today
        options.chooser = phone
        if outlined ?? alone { options.outline = OutlineOptions(list: .run, kindChips: true) }
        let scores = DrawScores(entries: Dictionary(uniqueKeysWithValues: entries.map { ($0.id, [Destination.brief: draws ? 0.9 : 0.05, .lastMile: 0.05, .stays: draws ? 0.05 : 0.9]) }), profiles: [SyntheticHousehold.home: 0.9])
        let layer = LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: ScriptedJudge(), drawer: ScriptedDrawer(.words, fixtures: [ask: scores]), wire: nil,
                               fixes: LocalFixes(brief: alone ? [.facts, .homeNotes, .askAlone] : [.facts, .homeNotes]), facts: FactsLayer(decided: writer, chooser: chooser, needs: judge, pairer: chooser.pairer))
        return Made(options: options, family: family, layer: layer, writer: writer, chooser: chooser, judge: judge)
    }

    static let ros = entry(.note, "My brother Ros came last time."), ada = entry(.note, "I owe Ada a day out."), both = ["Ros": says("With", "Ros"), "Ada": says("With", "Ada")]

    @Test("With a note, another in its place or none, what's sent is the same; without the switch each says its own, and the comparison finds it")
    func swapped() async throws {
        func arms(_ alone: Bool) async throws -> [Orchestrator.Sent] {
            var sent: [Orchestrator.Sent] = []
            for entries in [[Self.ros], [Self.ada], []] { sent.append(try await Self.made(entries, says: Self.both, alone: alone).sent()) }
            return sent
        }
        let before = try await arms(false)
        #expect(before[0].text.contains("With: Ros") && before[1].text.contains("With: Ada") && !before[2].text.contains("With") && before.allSatisfy { $0.stop == nil })
        #expect(before[0].differing(from: before[1]).lines == ["With", "With"] && before[0].differing(from: before[2]).lines == ["With"] && before[0].differing(from: before[2]).isSent && before[0].told == ["With"])
        let alone = try await arms(true)
        #expect(Set(alone.map(\.text)).count == 1 && alone.allSatisfy { $0.stop == nil && $0.told.isEmpty && $0.outlined } && alone[0].byHand == ["With"] && alone[2].byHand.isEmpty)
        #expect(!alone[0].differing(from: alone[1]).isSent && !alone[0].differing(from: alone[2]).isSent)
    }

    @Test("ask-alone holds where the agent sees an outline; on a site's own pages everything is as without the switch, and a run says which it had")
    func onAnOutlineAlone() async throws {
        func made(_ entries: [Compartment.Entry], alone: Bool, outlined: Bool) throws -> Made { try Self.made(entries, says: Self.both, alone: alone, outlined: outlined) }
        for entries in [[Self.ros], [Self.ada], []] {
            let on = try made(entries, alone: true, outlined: false), off = try made(entries, alone: false, outlined: false), sent = try await on.sent()
            #expect(try await sent == off.sent() && on.writer.given == off.writer.given, "\(entries.map(\.text))")
        }
        // The control: the note is in the writer's hands on the site's own pages, and in the brief; on an outline it's in neither.
        let own = try made([Self.ros], alone: true, outlined: false), outlined = try made([Self.ros], alone: true, outlined: true), sent = try await (own.sent(), outlined.sent())
        #expect(sent.0.told == ["With"] && sent.0.byHand.isEmpty && own.writer.given == [["[note] \(Self.ros.text)"]])
        #expect(sent.1.told.isEmpty && sent.1.byHand == ["With"] && outlined.writer.given == [[], ["[note] \(Self.ros.text)"]])
        // The layer's other fixes stay, and one without the switch is the same on both.
        let layer = own.layer, plain = try made([], alone: false, outlined: false).layer
        #expect(layer.forSite(isOutlined: true).fixes == layer.fixes && layer.forSite(isOutlined: false).fixes == plain.fixes && plain.forSite(isOutlined: true).fixes == plain.fixes)
        // So does where the run's switches write what they did.
        var noted = layer
        noted.switches = SwitchLog(in: FileManager.default.temporaryDirectory)
        for isOutlined in [true, false] { #expect(noted.forSite(isOutlined: isOutlined).switches === noted.switches && layer.forSite(isOutlined: isOutlined).switches == nil) }
        #expect(layer.askAloneSaid(isOutlined: true) != layer.askAloneSaid(isOutlined: false) && plain.askAloneSaid(isOutlined: true) == nil && plain.askAloneSaid(isOutlined: false) == nil)
    }

    @Test("A brief by code says none of what's decided, so row 18 looks for all of it on the site's pages, what the judge of needs would have had a brief carry too; no screen of a request does, and the hand may enter all but what was kept back; a written brief is as it was")
    func byCodeLeavesAllOut() async throws {
        let made = try Self.made([Self.ros], says: Self.both, alone: false, outlined: true), written = try await made.brief(alone: false)
        #expect(written.fromFacts && written.unsaid.isEmpty && RunScreen(brief: written, startURL: nil).onPages.isEmpty)
        var coded = RunBrief.byCode(RunBrief.outlined, layer: made.layer, task: Kit.ask, register: made.family.register)
        coded.carry(try #require(written.made))
        let all = Set(coded.decided.filter { $0.source != .act }.flatMap { $0.values.compactMap(\.words) }), screen = RunScreen(brief: coded, startURL: nil)
        #expect(all.count > 1 && all.contains("Ros") && !coded.needed.isEmpty && screen.leftOut.isEmpty)
        #expect(Set(screen.onPages) == all && Set(coded.enterable) == all, "\(screen.onPages) \(coded.enterable)")
        // What was kept back on purpose is looked for too, and isn't the hand's without the person's tap.
        let place = try #require(coded.decided.firstIndex { $0.label == "With" })
        var withheld = coded
        withheld.needed.remove(place)
        withheld.withheld = [place]
        // So is a needed one that holds a name of the draw's, a word a note gives for a condition, or what a health note alone says: a
        // written brief's check would have kept its line out.
        var named = RunBrief.byCode(RunBrief.outlined, layer: made.layer, task: Kit.ask, names: ["Ros"], register: made.family.register), told = coded
        var noted = RunBrief.byCode(RunBrief.outlined, layer: made.layer, task: Kit.ask, notes: ["[health] Ros has a bad knee."], register: made.family.register)
        named.carry(try #require(written.made))
        noted.carry(try #require(written.made))
        told.tellers = [Self.ros.id]
        #expect(coded.keptBack.isEmpty && noted.conditions.contains("ros"), "\(noted.conditions)")
        for its in [withheld, named, noted, told] {
            #expect(its.needed.contains(place) || its.withheld == [place])
            #expect(its.keptBack == [place] && its.refusal == nil && Set(RunScreen(brief: its, startURL: nil).onPages) == all && Set(its.enterable) == all.subtracting(["Ros"]))
            #expect(its.barred(names: ["Iris", "Ros"]) == ["Ros", "Iris", "Ros"] && coded.barred(names: ["Iris", "Ros"]) == ["Iris"])
        }
    }

    @Test("A run's brief by code knows the names its draw left at home and the conditions of the notes it picked, which no hand enters without the person's tap")
    func byCodeOfARun() async throws {
        let knee = Self.entry(.health, "Ros has a bad knee.")
        let picked = try await Self.made([Self.ros, knee], says: Self.both, alone: false, outlined: true).drawn(alone: false, byCode: RunBrief.outlined).brief
        #expect(picked.conditions.contains("ros"), "\(picked.conditions)")
        let (left, draw) = try await Self.made([Self.ros, knee], alone: false, outlined: true, draws: false).drawn(alone: false, byCode: RunBrief.outlined)
        #expect(!draw.names.isEmpty && left.names == draw.names, "\(draw.names) \(left.names)")
    }

    @Test("The writer is given no note before the brief stands; what a note then says holds the last page, is no detail the brief left out, is Threshold's own to enter, and every request is counted; the run's screens look for it, and no check of the brief")
    func usedAtHome() async throws {
        let made = try Self.made([Self.ros], says: Self.both, alone: true), brief = try await made.brief(alone: true), words = "[note] \(Self.ros.text)"
        #expect(made.writer.given == [[], [words]])
        let place = try #require(brief.decided.firstIndex { $0.label == "With" })
        #expect(brief.decided[place].source == .entry(Self.ros.id) && brief.withheld == [place] && brief.neededAtTheEnd.contains(place) && !brief.needed.contains(place))
        #expect(brief.brief.dropped.isEmpty && brief.keptBack.isEmpty && brief.byHand == [place] && brief.refusal == nil && brief.notes == 0)
        #expect(brief.given == [Self.ros.id], "the rule still knows whose word it is")
        #expect(brief.wordsAtHome == ["Ros"] && RunScreen(brief: brief, startURL: nil).leftOut == ["Ros"] && brief.enterable == ["Ros"])
        // A word the agent has from the ask is no detail that stayed home, though a note says it too.
        let said = try await Self.made([Self.entry(.note, "Ros came on the last walk.")], says: ["Ros": Self.says("With", "walk")], alone: true).brief(alone: true)
        #expect(said.decided.contains { $0.label == "With" } && said.wordsAtHome.isEmpty && RunScreen(brief: said, startURL: nil).leftOut.isEmpty)
        // The notes read, the three choices the ask leaves open, and whether the site needs what they say.
        #expect(brief.atHomeRequests == 5)
        #expect(brief.requests == made.writer.given.count + made.chooser.asked + made.judge.asked)
        // Not needed by the site: nobody's, and no page is held to it.
        let idle = try await Self.made([Self.ros], says: Self.both, alone: true, leaves: ["With"]).brief(alone: true)
        #expect(idle.decided.contains { $0.label == "With" } && idle.withheld.isEmpty && idle.byHand.isEmpty && idle.brief.dropped.isEmpty)
        // The control: without the switch the one writing has the note.
        let before = try Self.made([Self.ros], says: Self.both, alone: false), open = try await before.brief(alone: false)
        #expect(before.writer.given == [[words]] && open.atHomeRequests == 0 && open.atHomeSaid == nil && open.requests == before.writer.given.count + before.chooser.asked + before.judge.asked)
    }

    /// The planner, 2026-12-25: a box follows an option, and what was kept back on purpose needs the person's tap in both.
    @Test("What was kept back on purpose is Threshold's to enter in no box, marks no option and is let off nowhere; what the brief only left out may go in a box, but without the switch in none")
    func keptBack() async throws {
        var brief = try await Self.made([Self.ros], says: Self.both, alone: true).brief(alone: true)
        let place = try #require(brief.decidedForPages.firstIndex { $0.label == "With" }), chooser = RunChooser((ScriptedOptionChooser(), nil)), alone = LocalFixes(brief: [.facts, .askAlone])
        func leftOut(_ brief: RunBrief) -> Set<Int> { PageFacts(brief, chooser: chooser).leftOut }
        #expect(leftOut(brief).isEmpty && brief.quiet(under: alone).isEmpty && brief.enterable == ["Ros"])
        brief.checks = []
        #expect(leftOut(brief) == [place], "as before the switch")
        brief.checks = [.askAlone]
        brief.tellers = [Self.ros.id]
        #expect(leftOut(brief) == [place] && brief.quiet(under: alone) == [place] && brief.enterable.isEmpty)
        #expect(brief.quiet(under: LocalFixes(brief: [.facts])).isEmpty)
    }

    @Test("What the ask or the person says already stands, and a note's word for it goes; one nobody can find in the note stops the run at the last page")
    func theAskFirst() async throws {
        let shore = try await Self.made([Self.ros], says: ["Ros": Self.says("Walk", "shore walk")], alone: true).brief(alone: true)
        #expect(shore.decided.filter { $0.label == "Walk" }.map(\.source) == [.ask] && shore.droppedFacts.isEmpty, "nor is it lost: the ask says it")
        let made = try await Self.made([Self.ros], says: ["Ros": Self.says("With", "Halvard")], alone: true).brief(alone: true)
        #expect(!made.decided.contains { $0.label == "With" } && made.droppedFacts.map(\.label) == ["With"] && made.refusal == nil)
        // What the ask says of something the site offers no choice of stands as well, alone.
        let ask = "Book me on the ridge walk with Ada", asks = [Kit.walk, WrittenFact(label: "With", relation: .equal, type: .text, value: "Ada", source: "ask")]
        let ada = try await Self.made([Self.ros], says: Self.both, alone: true, ask: ask, asks: asks).brief(alone: true)
        #expect(ada.decided.filter { $0.label == "With" }.map(\.source) == [.ask] && ada.droppedFacts.isEmpty)
        // And what the ask is read to say only with a note beside it is nobody's: the brief was written without it.
        let beside = try await Self.made([Self.ros], says: ["Ros": WrittenFact(label: "By", relation: .equal, type: .text, value: "ridge", source: "ask")], alone: true).brief(alone: true)
        #expect(!beside.decided.contains { $0.label == "By" } && beside.droppedFacts.isEmpty)
    }

    @Test("On an outline no line of the brief says what the person tapped, marked by a note or not, and Threshold enters it; on a site's own pages their tap goes")
    func tapped() async throws {
        let slow = Self.entry(.preference, "A slow pace, always.")
        var texts: Set<String> = []
        for entries in [[slow], []] {
            let phone = Kit.Phone(["Group": "Slow", "Start from": "Grange"]), made = try Self.made(entries, alone: true, outlined: true, phone: phone), brief = try await made.brief(alone: true)
            #expect(phone.asked.map(\.question) == ["Group", "Start from"] && phone.asked[0].marks.map(\.note) == entries.map(\.id))
            #expect(!brief.providerText.contains("Group") && !brief.providerText.contains("Grange") && brief.refusal == nil)
            let taps = Set(brief.decided.indices.filter { brief.decided[$0].source == .person })
            #expect(taps.count == 2 && brief.byHand == taps && taps.isSubset(of: brief.neededAtTheEnd) && brief.keptBack.isEmpty && brief.brief.dropped.isEmpty)
            texts.insert(brief.providerText)
        }
        #expect(texts.count == 1)
        // On its own pages a note answers what it can, and with none the person's tap is a line of the brief.
        let open = try await Self.made([], alone: true, outlined: false, phone: Kit.Phone(["Group": "Slow", "Start from": "Grange"])).sent()
        #expect(open.text.contains("Group: Slow") && open.tapped == ["Group: Slow", "Start from: Grange"] && open.asked == ["Group", "Start from"])
        let other = try await Self.made([], alone: true, outlined: false, phone: Kit.Phone(["Group": "Steady", "Start from": "Grange"])).sent(), difference = open.differing(from: other)
        #expect(difference.lines.isEmpty && difference.tapped == ["Group", "Group"] && difference.isSent && difference.asked.isEmpty)
    }

    @Test("What the calendar gave is read at home: no line of the brief says it, needed by the site or not, and Threshold enters what the site needs")
    func theCalendar() async throws {
        let friday = "[calendar] the dinner with Ros: Friday 18 December, 7 pm", ask = "Book me on the ridge walk before the dinner"
        let says = ["Friday": WrittenFact(label: "Day", relation: .atMost, type: .date, value: "2026-12-18"), "Saturday": WrittenFact(label: "Day", relation: .atMost, type: .date, value: "2026-12-19"), "Ros": Self.says("With", "Ros")].mapValues { fact in
            WrittenFact(label: fact.label, relation: fact.relation, type: fact.type, value: fact.value, source: "")
        }
        func made(_ granted: [String], alone: Bool = true, leaves: Set<String> = []) async throws -> (brief: RunBrief, given: [[String]]) {
            let made = try Self.made([Self.ada], says: says, alone: alone, leaves: leaves, ask: ask)
            return (try await made.brief(alone: alone, granted: granted), made.writer.given)
        }
        func places(_ brief: RunBrief) -> Set<Int> { Set(brief.decided.indices.filter { brief.decided[$0].source == .granted }) }
        let without = try await made([]).brief, with = try await made([friday]), other = try await made([friday.replacingOccurrences(of: "Friday 18", with: "Saturday 19")]).brief
        #expect(with.given == [[], ["[note] \(Self.ada.text)", friday]] && places(with.brief).count == 2 && with.brief.refusal == nil)
        #expect(with.brief.providerText == without.providerText && other.providerText == without.providerText && places(with.brief).isSubset(of: with.brief.byHand) && with.brief.wordsAtHome == ["Ros"])
        let unneeded = try await made([friday], leaves: ["Day"]).brief
        #expect(unneeded.providerText == without.providerText && places(unneeded).count == 2 && places(unneeded).allSatisfy { unneeded.needs[$0].atHome == true })
        // The control: without the switch the writer has it.
        #expect(try await made([friday], alone: false).given == [["[note] \(Self.ada.text)", friday]])
    }

    @Test("What a note rules out is a limit, as without the switch: no line says it, the last page is held to it and not for saying nothing of it, and Threshold's hand goes by it. A note the site's own question asks about keeps its limits too")
    func limits() async throws {
        let scree = WrittenFact(label: "Ground", relation: .noneOf, type: .text, value: "scree", source: ""), note = Self.entry(.note, "With Ros, and no scree.")
        let set = try Self.made([note], says: ["Ros": Self.says("With", "Ros"), "scree": scree], alone: true), made = try await set.brief(alone: true), without = try await Self.made([], alone: true).brief(alone: true)
        func place(_ label: String, _ brief: RunBrief) throws -> Int { try #require(brief.decided.firstIndex { $0.label == label }) }
        #expect(made.providerText == without.providerText && made.limits.facts.map(\.label) == ["Ground"] && made.limits.requests == 0 && made.limitsSaid?.contains("1 (Ground)") == true, "\(made.limits)")
        #expect(try made.neededAtTheEnd.contains(place("With", made)) && !made.neededAtTheEnd.contains(place("Ground", made)) && made.quiet(under: LocalFixes(brief: [.facts, .askAlone])).isEmpty, "\(made.neededAtTheEnd), \(made.needs)")
        #expect(try made.leftOut.contains(place("Ground", made)) && made.byHand.contains(place("Ground", made)) && made.wordsAtHome.contains("scree"))
        // One left at home for the site's question to ask about, which nothing else reads.
        let left = try Self.made([note], says: ["Ros": Self.says("With", "Ros"), "scree": scree], alone: true, draws: false), source = left.options.context!
        var draw = try await RunDraw.run(try await RunContext.read(source), ask: left.options.task, layer: left.layer, source: source, authorizer: Choosing(), register: left.family.register, today: Kit.today, askAlone: true)
        #expect(draw.atHome == [] && draw.asksAbout?.isEmpty != false)
        draw.asksAbout = [PrivateAnswerTests.told(by: HomeNotes.Note(id: note.id, words: note.text))]
        let asked = try await RunBrief.ofRun(RunBrief.Making(layer: left.layer, task: left.options.task, draw: draw, register: left.family.register, site: "Walks: Guided walks", spec: Self.site, chooser: left.options.chooser, today: Kit.today))
        #expect(asked.providerText == without.providerText && asked.limits.facts.map(\.label) == ["With", "Ground"] && asked.limits.requests == 2 && !asked.decided.contains { $0.source.isANote }, "\(asked.limits)")
    }

    @Test("The person's answer to a question a note brought up takes no line of the ask's out of the brief, though it shares an option with it; where the brief gives the answer it does, as before")
    func theAsksLineStays() async throws {
        let lunch = SiteChoice(label: "Packed lunch", options: ["Slow", "None"]), ask = "Book me on the ridge walk with the Slow group"
        let asks = [Kit.walk, WrittenFact(label: "Group", relation: .equal, type: .text, value: "Slow", source: "ask")]
        for byHand in [true, false] {
            var made = try #require(try await Self.made([], alone: true, ask: ask, asks: asks).brief(alone: true).made)
            #expect(made.facts.contains { $0.label == "Group" && $0.source == .ask })
            made.answer(DecidedFact("Packed lunch", .equal, [.option("Slow")], source: .person), to: lunch, among: [lunch], template: nil, byHand: byHand)
            #expect(made.facts.contains { $0.label == "Group" } == byHand && made.facts.contains { $0.label == "Packed lunch" })
        }
    }

    @Test("A line over a name a note at home gives stops the run instead of being taken out, which would tell of the note")
    func aNameStops() async throws {
        let ask = "Book me on the ridge walk from Keswick", from = WrittenFact(label: "Where", relation: .equal, type: .text, value: "Keswick", source: "ask")
        func brief(_ fixes: Set<BriefFix>) async throws -> RunBrief {
            let chooser = Kit.Reading(), facts = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [ask: DecidedTask(action: "book", facts: [Kit.walk, from])]), chooser: chooser, needs: ScriptedFactNeeds(), pairer: chooser.pairer)
            let layer = LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: ScriptedJudge(), wire: nil, fixes: LocalFixes(brief: fixes), facts: facts)
            return try await RunBrief.fromFacts(layer, facts, task: ask, notes: [], entries: [], names: ["Keswick"], register: .general(asked: [], commits: true), site: "Walks: Guided walks", today: Kit.today)
        }
        let mended = try await brief([.facts, .mendLines]), alone = try await brief([.facts, .mendLines, .askAlone])
        #expect(mended.mended == 1 && mended.refusal == nil)
        #expect(alone.mended == 0 && alone.refusal == .holdsDrawnName(1))
    }

    @Test("Two sends are told apart by their lines' labels, by who tapped them, by their order and by one that never goes; what the person was asked isn't sent")
    func differing() {
        var one = Orchestrator.Sent(), two = Orchestrator.Sent()
        (one.text, two.text) = ("Task: book\nDay: Friday\nGroup: Slow", "Task: book\nGroup: Steady")
        two.tapped = ["Group: Steady"]
        #expect(one.differing(from: two).lines == ["Day", "Group"] && one.differing(from: two).tapped == ["Group"])
        two = one
        two.asked = ["Group"]
        #expect(!one.differing(from: two).isSent && one.differing(from: two).asked == ["Group"])
        two.text = "Task: book\nGroup: Slow\nDay: Friday"
        #expect(one.differing(from: two).lines == ["the lines' order"])
        (two.text, two.stop) = ("", "the ask depends on something open")
        #expect(one.differing(from: two).stops == ["it goes", "the ask depends on something open"] && one.differing(from: two).lines.isEmpty && one.differing(from: two).isSent)
    }
}

/// The swap's memory of the brief's writer (milestone 9, the mask).
@MainActor @Suite("What the brief's writer answered, by all it was given")
struct WriterMemoryTests {
    @Test("The very same request is answered without the writer; one that differs in a note, the ask, the site or the day is asked, and so is a question's second try by what was refused")
    func remembers() async throws {
        let writer = Asking(), memory = WriterMemory(), over = memory.over(writer), day = Date(timeIntervalSince1970: 0), fault = Grounding.QuestionFault(foreign: [], words: 1)
        func decide(_ ask: String = "Book it", _ notes: [String] = [], site: String? = "Walks", day: Date = day, commits: Bool = true) async throws -> String? {
            try await over.decide(ask: ask, notes: notes, today: day, site: site, commits: commits).action
        }
        #expect(try await [decide(), decide()] == ["1", "1"] && memory.reused() == [false, true] && memory.reused().isEmpty)
        #expect(try await [decide("Book"), decide("Book it", ["a note"]), decide(site: nil), decide(day: day + 86400), decide(commits: false), decide()] == ["2", "3", "4", "5", "6", "1"])
        #expect(memory.reused() == [false, false, false, false, false, true])
        #expect(try await [over.question(ask: "a", site: nil, refused: "b", fault: fault), over.question(ask: "a", site: nil, refused: "b", fault: fault), over.question(ask: "a", site: nil, refused: "c", fault: fault)] == ["7", "7", "8"])
    }

    @Test("What failed isn't kept")
    func failures() async throws {
        let writer = Asking(), over = WriterMemory().over(writer), day = Date(timeIntervalSince1970: 0)
        writer.fails = true
        await #expect(throws: (any Error).self) { try await over.decide(ask: "a", notes: [], today: day, site: nil, commits: true) }
        writer.fails = false
        #expect(try await over.decide(ask: "a", notes: [], today: day, site: nil, commits: true).action == "2")
    }

    /// Answers with how often it was asked.
    final class Asking: DecidedWriter, @unchecked Sendable {
        var asked = 0, fails = false
        var name: String { "asking" }
        func decide(ask: String, notes: [String], today: Date, site: String?, commits: Bool, calendar: Calendar) async throws -> DecidedTask {
            asked += 1
            if fails { throw CancellationError() }
            return DecidedTask(action: "\(asked)")
        }
        func question(ask: String, site: String?, refused: String, fault: Grounding.QuestionFault) async throws -> String? { asked += 1; return "\(asked)" }
    }
}
