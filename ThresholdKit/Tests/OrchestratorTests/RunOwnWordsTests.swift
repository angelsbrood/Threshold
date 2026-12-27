import Facts
import Foundation
@testable import Local
@testable import Orchestrator
import Testing

/// The provider's first line in the person's own words (milestone 9, the sieve).
@MainActor
struct RunOwnWordsTests {
    /// Reads each line by what `scores` says of it, one nobody scored is held; each cut asks for the same by `same`. With
    /// `silent`, no answer comes to a line or a cut it names.
    final class Judge: FactNeeds, @unchecked Sendable {
        let name = "stand-in", needed: Set<String>, scores: [String: Double]
        /// The labels whose detail it holds for what it tells, and whether it holds today's task line.
        let tell: Set<String>, holdsTask: Bool
        let same: Double, silent: Set<String>
        /// The lines that hang on the person's own life, and how surely; every other doesn't.
        let theirs: [String: Double]
        private(set) var read: [String] = [], compared: [String] = [], hung: [String] = []
        /// The site each reading is asked with; nil where a test doesn't say.
        var place: String? = "Lights: a park"
        /// The labels that tell of someone, whose detail may go under another name.
        var renames: Set<String> = []
        /// The line at which the run is stopped.
        var stopsAt: String?
        init(needed: Set<String> = [], tell: Set<String> = [], holdsTask: Bool = false, same: Double = 1, silent: Set<String> = [], theirs: [String: Double] = [:], _ scores: [String: Double]) {
            (self.needed, self.tell, self.holdsTask, self.same, self.silent, self.theirs, self.scores) = (needed, tell, holdsTask, same, silent, theirs, scores)
        }
        func reads(_ facts: [DecidedFact], left: [String], site: NeedsSite) async throws -> BriefRead {
            BriefRead(task: site.task.map { _ in holdsTask ? 0.1 : 0.9 }, lines: facts.map { tell.contains($0.label) ? LineRead(goes: 0.01, label: 0.01, words: 0.98) : renames.contains($0.label) ? LineRead(goes: 0.01, label: 0.98, words: 0.01) : LineRead() })
        }
        func needs(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Need] { facts.map { needed.contains($0.label) ? 1 : 0 } }
        func tells(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Double] { facts.map { _ in 0 } }
        func goesOut(_ question: String, beside: [String], ask: String, site: String?) async throws -> Double { 1 }
        func ownWords(_ line: String, site: String?) async throws -> Double {
            #expect(place == nil || site == place)
            read.append(line)
            if line == stopsAt { throw CancellationError() }
            if silent.contains(line) { throw URLError(.timedOut) }
            return scores[line] ?? 0.1
        }
        func hangsOnThem(_ line: String, site: String?) async throws -> Double {
            #expect(place == nil || site == place)
            hung.append(line)
            if silent.contains("hangs") { throw URLError(.timedOut) }
            return theirs[line] ?? 0.02
        }
        func sameAsk(_ line: String, as ask: String, site: String?) async throws -> Double {
            #expect(place == nil || site == place && ask == RunOwnWordsTests.telling)
            compared.append(line)
            if silent.contains("same") { throw URLError(.timedOut) }
            return same
        }
    }

    struct Writer: DecidedWriter {
        let name = "stand-in"
        let task: DecidedTask
        /// What it writes when no note stands in the request; `task` when a test doesn't say. `seen` keeps the notes of each request.
        var alone: DecidedTask?
        var seen: Seen?
        var cut: String?
        var stops: (any Error)?
        var place: String? = "Lights: a park"
        func decide(ask: String, notes: [String], today: Date, site: String?, commits: Bool, calendar: Calendar) async throws -> DecidedTask {
            seen?.notes.append(notes)
            if seen?.failsAlone == true, notes.isEmpty { throw URLError(.timedOut) }
            return notes.isEmpty ? alone ?? task : task
        }
        func leavingOut(_ ask: String, site: String?) async throws -> String? {
            #expect(place == nil || site == place)
            if let stops { throw stops }
            return cut
        }
    }

    final class Seen: @unchecked Sendable {
        var notes: [[String]] = [], failsAlone = false
    }

    /// The brief's lines but the first: the site, then `details`, Threshold's sentence and the page to stop at.
    static func rest(_ details: String..., commits: Bool = true) -> String {
        (["", "The site: Lights: a park"] + details + ["Where a choice on a page matters to the task and this doesn't say which, don't pick one yourself: stop, and ask which in one short sentence.",
            commits ? "Go on to the review page." : "Find the page that answers it and stop there."]).joined(separator: "\n")
    }
    /// What the provider is told when nothing of the ask may go.
    static let site = "Task: on this site, do what it's for." + rest()

    static let clean = "Pledge just enough to the lights to get the enamel mug"
    nonisolated static let telling = "Pledge ten pounds to the lights by Friday, Juno skates there"
    static let short = "Pledge ten pounds to the lights by Friday"

    static func made(_ judge: any FactNeeds, ask: String, cut: String? = nil, cutting: Bool = true, stops: (any Error)? = nil, more: [WrittenFact] = [], note: String? = nil, names: [String] = [], commits: Bool = true) async throws -> RunBrief {
        let writer = Writer(task: DecidedTask(action: commits ? "pledge to the lights" : nil, question: commits ? nil : "the lights", facts: more), cut: cut, stops: stops)
        let facts = FactsLayer(decided: writer, needs: judge, pairer: ScriptedPairer())
        return try await RunBrief.fromFacts(.scripted(judge: ScriptedJudge(commits: commits), facts: .scripted(), adding: cutting ? [.ownWords, .ownCut] : [.ownWords]), facts, task: ask, notes: note.map { [$0] } ?? [], entries: note == nil ? [] : [UUID()], names: names,
                                            register: .general(asked: [], commits: commits), site: "Lights: a park", today: Date(timeIntervalSince1970: 1_798_027_200), zone: .gmt)
    }

    static let mug = WrittenFact(label: "Reward", relation: .equal, type: .text, value: "enamel mug"), juno = WrittenFact(label: "Skater", relation: .equal, type: .party, value: "Juno")

    @Test("An ask that says nothing of anyone is the provider's task line word for word; everything else that reads the brief reads today's, and what the line says is no longer looked for")
    func whole() async throws {
        let judge = Judge([Self.clean: 0.97]), made = try await Self.made(judge, ask: Self.clean, more: [Self.mug])
        #expect(judge.read == [Self.clean] && judge.hung == [Self.clean] && made.own?.went == .whole && made.own?.line == Self.clean && made.refusal == nil)
        #expect(made.providerText == "Task: \(Self.clean)." + Self.rest() && made.brief.text.hasPrefix("Task: pledge to the lights.\n"))
        #expect(made.brief.dropped == ["enamel mug"] && made.screen.isEmpty && RunScreen(brief: made, startURL: nil).leftOut.isEmpty)
        let told = made.requestBrief(startURL: "http://lights.test/")
        #expect(told.contains(Self.clean) && made.forTheOutline(told).contains("Task: pledge to the lights." + Self.rest()) && !made.forTheOutline(told).contains("mug"))
        #expect(made.ownSaid?.contains("mug") == false && made.ownSaid?.contains("0.97") == true)
        var without = made
        (without.own, without.told) = (nil, nil)
        #expect(made.requests == without.requests + 2)
        // At the line it's held, and so is the writer's: the site goes alone, and a run never stops over it.
        let tied = Judge([Self.clean: 0.9]), held = try await Self.made(tied, ask: Self.clean, cutting: false, more: [Self.mug])
        #expect(held.own?.line == nil && held.providerText == Self.site && held.screen == ["enamel mug"] && held.refusal == nil && tied.read == [Self.clean, "Task: pledge to the lights."])
        #expect(tied.hung.isEmpty && held.ownSaid?.contains("hangs") == false, "not asked when no line may go")
        // The number itself, whatever the code calls it; with cutting on too, where a tie is read on.
        for (sure, went) in [(0.9, OwnWords.Went.none), (0.901, .whole)] {
            #expect(try await Self.made(Judge([Self.clean: sure]), ask: Self.clean, more: [Self.mug]).own?.went == went, "\(sure)")
        }
    }

    @Test("An ask that may hang on the person's own life goes neither whole nor shortened, and nothing is cut from it; the report says so, and never on what")
    func hangsOnThem() async throws {
        for (theirs, goes) in [(0.02, true), (0.49, true), (0.5, false), (0.51, false), (0.97, false)] {
            for (ask, line, more) in [(Self.clean, Self.clean, Self.mug), (Self.telling, Self.short, Self.juno)] {
                let judge = Judge(theirs: [ask: theirs], [Self.clean: 0.97, Self.short: 0.97]), made = try await Self.made(judge, ask: ask, cut: Self.short, more: [more])
                #expect(judge.hung == [ask] && made.own?.line == (goes ? line : nil) && made.own?.hangsOnThem == theirs && made.refusal == nil && made.own?.heldByCode == false)
                #expect(goes || (made.own?.cut == nil && made.own?.requests == 2 && judge.read == [ask, "Task: pledge to the lights."] && judge.compared.isEmpty))
                #expect((made.providerText == Self.site) == !goes)
                #expect(made.ownSaid?.contains(String(format: "hangs on the person's own life %.2f", theirs)) == true && made.ownSaid?.contains("mug") == false && made.ownSaid?.contains("Juno") == false)
            }
        }
    }

    @Test("From an ask that tells, what's left goes when the judge lets it, read alone, and it still asks for the same; what was left out is looked for, and each request is counted")
    func cut() async throws {
        func made(_ goes: Double, same: Double = 1, cut: String? = Self.short, cutting: Bool = true) async throws -> (made: RunBrief, judge: Judge) {
            let judge = Judge(same: same, [Self.short: goes])
            return (try await Self.made(judge, ask: Self.telling, cut: cut, cutting: cutting, more: [Self.juno]), judge)
        }
        let went = try await made(0.95, same: 0.96)
        #expect(went.judge.read == [Self.telling, Self.short] && went.judge.compared == [Self.short] && went.made.own?.went == .cut)
        #expect(went.made.providerText == "Task: \(Self.short)." + Self.rest() && went.made.screen == ["Juno"] && went.made.refusal == nil)
        #expect(went.made.ownSaid?.contains("the ask with words left out") == true && went.made.ownSaid?.contains("word for word") == false, "never said to be the whole of it")
        #expect(went.made.ownSaid?.contains("the ask whole 0.10, with words left out 0.95, the same thing 0.96, hangs on the person's own life 0.02;") == true && went.made.ownSaid?.contains("Pledge") == false)
        #expect(try await made(0.901, same: 0.901).made.own?.went == .cut)
        for (held, requests) in [(try await made(0.95, same: 0.9), 5), (try await made(0.9), 4), (try await made(1, cut: nil), 3), (try await made(1, cut: Self.telling), 3), (try await made(1, cutting: false), 1)] {
            #expect(held.made.own?.went == OwnWords.Went.none && held.made.providerText == Self.site && held.made.screen == ["Juno"] && held.made.refusal == nil)
            var without = held.made
            (without.own, without.told) = (nil, nil)
            #expect(held.made.requests == without.requests + requests + 1 && held.judge.compared.count == (requests == 5 ? 1 : 0))
        }
    }

    @Test("An answer that doesn't come keeps what it was asked of at home, counted, and the run goes on; a run that's cancelled is")
    func unanswered() async throws {
        for (silent, stops, requests) in [([Self.telling], nil, 1), (["hangs"], nil, 2), ([], URLError(.timedOut), 3), ([Self.short], nil, 4), (["same"], nil, 5)] as [(Set<String>, (any Error)?, Int)] {
            let held = try await Self.made(Judge(silent: silent, [Self.short: 1]), ask: Self.telling, cut: Self.short, stops: stops, more: [Self.juno])
            #expect(held.own?.failed == true && held.own?.requests == requests && held.providerText == Self.site && held.screen == ["Juno"] && held.refusal == nil)
            #expect(held.ownSaid?.contains("an answer didn't come") == true)
        }
        await #expect(throws: CancellationError.self) { try await Self.made(Judge([:]), ask: Self.telling, stops: CancellationError()) }
    }

    @Test("Whatever the judge says, code holds a line that says less than today's")
    func less() async throws {
        let judge = Carrying(Judge([Self.short: 1, "Pledge by Friday": 1])), lights = WrittenFact(label: "Project", relation: .equal, type: .text, value: "lights")
        let less = try await Self.made(judge, ask: Self.telling, cut: "Pledge by Friday", more: [lights]), says = try await Self.made(judge, ask: Self.telling, cut: Self.short, more: [lights])
        #expect(less.byTaskLine == [0] && less.own?.heldByCode == true && less.own?.line == nil && less.providerText == Self.site)
        #expect(says.own?.went == .cut)
    }

    @Test("Whatever the judge says, code holds an ask that names a party it left out itself; what a note says and a name the draw kept back hold nothing, since that would show that they're there")
    func code() async throws {
        let sure: [String: Double] = [Self.telling: 1, Self.clean: 1], party = try await Self.made(Judge(sure), ask: Self.telling, more: [Self.juno])
        #expect(party.own?.line == nil && party.own?.heldByCode == true && party.providerText == Self.site && party.refusal == nil)
        #expect(party.ownSaid?.contains("code held back words of the person's own") == true)
        let gift = WrittenFact(label: "Gift", relation: .equal, type: .text, value: "enamel mug", source: "note 1"), note = "The enamel mug is for a surprise"
        for (ask, home) in [(Self.telling, try await Self.made(Judge(sure), ask: Self.telling, names: ["Juno"])), (Self.clean, try await Self.made(Judge(sure), ask: Self.clean, more: [gift], note: note)),
                            (Self.clean, try await Self.made(Judge(sure), ask: Self.clean, more: [Self.mug, gift], note: note))] {
            #expect(home.own?.line == ask && home.own?.heldByCode == false && home.refusal == nil && home.providerText == "Task: \(ask)." + Self.rest())
            // Nor is the run stopped at its first request over a word it was told from the ask.
            #expect(home.screen.allSatisfy { !home.providerText.contains($0) } && RunScreen(brief: home, startURL: nil).leftOut.isEmpty, "\(home.screen)")
        }
        // Held by code with cutting off, the writer isn't asked for less of it.
        let off = try await Self.made(Judge(sure), ask: Self.telling, cut: Self.short, cutting: false, more: [Self.juno])
        #expect(off.own?.heldByCode == true && off.own?.cut == nil && off.own?.requests == 2)
        // The site's own name isn't somebody's.
        let site = "Pledge to the lights at the park", named = try await Self.made(Judge([site: 1]), ask: site, more: [WrittenFact(label: "Where", relation: .equal, type: .party, value: "park")])
        #expect(named.own?.line == site && named.refusal == nil)
    }

    @Test("A detail the judge held in the brief's own lines doesn't come back in through the person's own words; a task line it held gives way to them")
    func heldLines() async throws {
        let sure: [String: Double] = [Self.clean: 1]
        let goes = try await Self.made(Judge(needed: ["Reward"], sure.merging(["Reward: enamel mug": 0.95]) { $1 }), ask: Self.clean, more: [Self.mug])
        #expect(goes.own?.line == Self.clean && goes.providerText == "Task: \(Self.clean)." + Self.rest("Reward: enamel mug") && goes.screen.isEmpty)
        let held = try await Self.made(Judge(needed: ["Reward"], tell: ["Reward"], sure), ask: Self.clean, more: [Self.mug])
        #expect(held.own?.line == nil && held.own?.heldByCode == true && !held.providerText.contains("enamel mug") && held.screen == ["enamel mug"] && held.refusal == nil)
        let task = try await Self.made(Judge(holdsTask: true, sure), ask: Self.clean)
        #expect(task.brief.text.hasPrefix(FactBrief.fixedTask.line) && task.own?.line == Self.clean)
        #expect(task.providerText == "Task: \(Self.clean)." + Self.rest())
    }

    @Test("An ask that only wants an answer goes the same way, as what to find out; one with nothing to find out reads nothing and still stops")
    func answers() async throws {
        let whole = try await Self.made(Judge([Self.clean: 1]), ask: Self.clean, commits: false)
        #expect(whole.own?.went == .whole && whole.providerText == "What to find out: \(Self.clean)." + Self.rest(commits: false) && whole.refusal == nil)
        // A held one goes with the site alone, however sure the judge would be of the writer's words for it: they aren't even read.
        let held = Judge(["What to find out: the lights.": 1]), site = try await Self.made(held, ask: Self.clean, commits: false)
        #expect(!held.read.contains { $0.contains("the lights.") } && site.told?.wrote == nil && site.told?.first == .site && site.providerText == "What to find out: something this site tells." + Self.rest(commits: false) && site.refusal == nil)
        let judge = Judge([Self.clean: 1]), writer = Writer(task: DecidedTask(action: nil, question: nil, facts: [])), facts = FactsLayer(decided: writer, needs: judge, pairer: ScriptedPairer())
        let none = try await RunBrief.fromFacts(.scripted(judge: ScriptedJudge(commits: false), facts: .scripted(), adding: [.ownWords, .ownCut]), facts, task: Self.clean, notes: [], entries: [], names: [],
                                                register: .general(asked: [], commits: false), site: "Lights: a park", today: Date(timeIntervalSince1970: 1_798_027_200), zone: .gmt)
        #expect(none.refusal == .noQuestion && none.told == nil && judge.read.isEmpty)
    }

    @Test("Today's lines don't go under the sieve, so what's wrong with them doesn't stop the run")
    func todaysLines() async throws {
        var today = try await Self.made(Judge([:]), ask: Self.clean, names: ["pledge"])
        #expect(today.providerText == Self.site && today.refusal == nil)
        (today.own, today.told, today.outside) = (nil, nil, nil)
        #expect(today.refusal == .holdsDrawnName(1))
    }

    @Test("A pass that writes a brief as a run does reads the person's own words only with the fix on")
    func pass() async throws {
        for on in [true, false] {
            let judge = Judge([Self.clean: 0.97]), facts = FactsLayer(decided: Writer(task: DecidedTask(action: "pledge to the lights")), needs: judge, pairer: ScriptedPairer())
            let layer = LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: ScriptedJudge(commits: true), wire: nil, fixes: LocalFixes(brief: on ? [.facts, .ownWords] : [.facts]), facts: facts)
            let made = try await Orchestrator.questionBrief(layer, facts, ask: Self.clean, site: "Lights: a park", commits: true, today: Date(timeIntervalSince1970: 1_798_027_200), zone: .gmt)
            #expect(made.own?.went == (on ? .whole : nil) && made.text.contains(Self.clean) == on && !made.today.contains(Self.clean) && judge.read.count == (on ? 1 : 0))
        }
        let nothing = OwnWords.Went.none, cut = OwnWords.Went.cut
        let cases: [(fixes: Set<BriefFix>, went: OwnWords.Went?)] = [([.facts, .ownWords], nothing), ([.facts, .ownWords, .ownCut], cut), ([.facts, .ownCut], nil)]
        for (fixes, went) in cases {
            let facts = FactsLayer(decided: Writer(task: DecidedTask(action: "pledge to the lights"), cut: Self.short), needs: Judge([Self.short: 1]), pairer: ScriptedPairer())
            let layer = LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: ScriptedJudge(commits: true), wire: nil, fixes: LocalFixes(brief: fixes), facts: facts)
            #expect(try await Orchestrator.questionBrief(layer, facts, ask: Self.telling, site: "Lights: a park", commits: true, today: Date(timeIntervalSince1970: 1_798_027_200), zone: .gmt).own?.went == went)
        }
        #expect(LocalFixes.chosen.brief.isDisjoint(with: [.ownWords, .ownCut]), "off until the person has said yes")
    }

    @Test("A pass over asks whose site has no file gives the writer a row's own notes, and a fact from one is that note's")
    func ownNotes() async throws {
        let gift = WrittenFact(label: "Gift", relation: .equal, type: .text, value: "enamel mug", source: "note 2")
        let facts = FactsLayer(decided: Writer(task: DecidedTask(action: "pledge to the lights", facts: [gift])), needs: Judge(needed: ["Gift"], [:]), pairer: ScriptedPairer())
        let layer = LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: ScriptedJudge(commits: true), wire: nil, fixes: LocalFixes(brief: [.facts]), facts: facts)
        for (notes, kept) in [([], false), (["Pays by card"], false), (["Pays by card", "The enamel mug is for a surprise"], true)] as [([String], Bool)] {
            let made = try await Orchestrator.questionBrief(layer, facts, ask: "Pledge just enough to the lights", notes: notes, site: "Lights: a park", commits: true, today: Date(timeIntervalSince1970: 1_798_027_200), zone: .gmt)
            let fromANote = made.decided.contains { if case .entry = $0.source { true } else { false } }
            #expect(made.text.contains("enamel mug") == kept && fromANote == kept, "\(notes.count) notes")
        }
    }

    /// `Orchestrator.run`'s scans plant their controls in Threshold's folder, so its test's name starts with "orchestrator".
    @Test("Orchestrator: a run reads the person's own words only with the fix on, and leaves words out of them only with the other; its report says which line went, and row 1 calls it the task word for word only when it is")
    func orchestratorReadsThem() async throws {
        let ask = "Rooms by the weir", longer = "Rooms by the weir, Juno likes them"
        for (fixes, task, line, said) in [([], ask, nil, nil), ([.ownWords], ask, ask, "the ask, word for word"), ([.ownWords], longer, nil, "it names the site and nothing of the task"), ([.ownWords, .ownCut], longer, ask, "with words left out")] as [(Set<BriefFix>, String, String?, String?)] {
            let judge = Judge([ask: 1])
            judge.place = nil
            let record = try await AskReadingRunTests.run(task, asks: nil) { options in
                options.facts = FactsLayer(decided: Writer(task: DecidedTask(action: "book"), cut: ask, place: nil), needs: judge, pairer: ScriptedPairer(), asks: ScriptedAskReader())
                options.factsFixes = fixes
            }
            let report = record.report.joined(separator: "\n"), brief = try #require(record.brief, "\(report)")
            #expect((line.map { brief.hasPrefix("Task: \($0).\n") } ?? !brief.contains("weir")) && !brief.contains("Juno") && judge.read.isEmpty == fixes.isEmpty, "\(brief)")
            #expect(record.report.filter { $0.contains("what the provider is told: ") }.count == (said == nil ? 0 : 1) && (said.map { report.contains($0) } ?? true), "\(report)")
            #expect(report.contains("its first line the task word for word") == (line == task), "\(report)")
        }
    }

    @Test("Orchestrator: under the sieve no screen looks for a held detail that the site's own catalog names, since its pages say it; without the sieve it's looked for, as before")
    func orchestratorPassesTheCatalog() async throws {
        let ask = "Rooms at Willowbank House, Juno likes them", house = WrittenFact(label: "Rooms at", relation: .equal, type: .text, value: "Willowbank House")
        for (fixes, isPassed) in [([.ownWords], true), ([], false)] as [(Set<BriefFix>, Bool)] {
            let judge = Judge([:])
            judge.place = nil
            let record = try await AskReadingRunTests.run(ask, asks: nil) { options in
                options.facts = FactsLayer(decided: Writer(task: DecidedTask(action: "book", facts: [house]), place: nil), needs: judge, pairer: ScriptedPairer(), asks: ScriptedAskReader())
                options.factsFixes = fixes
            }
            let report = record.report.joined(separator: "\n")
            #expect(record.brief?.contains("Willowbank") == false && record.catalogNamed == 1, "\(report)")
            #expect(report.contains("1 of the details the brief left out is a name the site's own catalog holds") == isPassed, "\(report)")
        }
    }

    /// The same judge, with every fact carried by the task line.
    struct Carrying: FactNeeds {
        let name = "stand-in", judge: Judge
        init(_ judge: Judge) { self.judge = judge }
        func needs(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Need] { facts.map { _ in Need(line: 0.1, carried: 0.8) } }
        func tells(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Double] { facts.map { _ in 0 } }
        func goesOut(_ question: String, beside: [String], ask: String, site: String?) async throws -> Double { 1 }
        func reads(_ facts: [DecidedFact], left: [String], site: NeedsSite) async throws -> BriefRead { try await judge.reads(facts, left: left, site: site) }
        func ownWords(_ line: String, site: String?) async throws -> Double { try await judge.ownWords(line, site: site) }
        func hangsOnThem(_ line: String, site: String?) async throws -> Double { try await judge.hangsOnThem(line, site: site) }
        func sameAsk(_ line: String, as ask: String, site: String?) async throws -> Double { try await judge.sameAsk(line, as: ask, site: site) }
    }
}
