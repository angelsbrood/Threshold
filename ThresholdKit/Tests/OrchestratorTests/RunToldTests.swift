import Facts
import Foundation
import Invariants
@testable import Local
@testable import Orchestrator
import Outlined
import Providers
import Testing

/// What the provider is told under the sieve (milestone 9; the planner, 2026-12-26): nothing from home, and of the ask only what
/// the judge lets go.
@MainActor
struct RunToldTests {
    typealias Judge = RunOwnWordsTests.Judge
    typealias Writer = RunOwnWordsTests.Writer
    typealias Seen = RunOwnWordsTests.Seen

    /// Picks "Slate" from whichever text says it, the ask, then each note; with `says`, it names that source whatever is so.
    final class Chooser: OptionChooser, @unchecked Sendable {
        let name = "stand-in", says: Int?
        private(set) var notes: [[String]] = []
        /// What stood for the ask in each request, a choice's and a box's.
        private(set) var asks: [String] = []
        init(says: Int? = nil) { self.says = says }
        func answer(to label: String, ask: String, others: [String], facts: [String]) async throws -> OptionChoice {
            asks.append(ask)
            return OptionChoice(options: facts.map { _ in 0 }, none: 1)
        }
        func choose(_ request: OptionRequest) async throws -> SourcedChoice {
            notes.append(request.notes)
            asks.append(request.ask)
            let texts = [request.ask] + request.notes, found = texts.firstIndex { $0.contains("slate") }, from = found.map { _ in min(says ?? found!, texts.count - 1) }
            return SourcedChoice(scores: OptionChoice(options: request.options.map { found != nil && $0 == "Slate" ? 0.97 : 0.01 }, none: found == nil ? 0.97 : 0.01),
                                 sources: (texts.indices.map { from == $0 ? 0.97 : 0.01 }) + request.facts.map { _ in 0 }, unsourced: from == nil ? 0.97 : 0.01)
        }
    }

    /// Picks one option by its name, from the ask.
    struct Naming: OptionChooser {
        let name = "stand-in", picks: String
        init(_ picks: String) { self.picks = picks }
        func answer(to label: String, ask: String, others: [String], facts: [String]) async throws -> OptionChoice { OptionChoice(options: facts.map { _ in 0 }, none: 1) }
        func choose(_ request: OptionRequest) async throws -> SourcedChoice {
            SourcedChoice(scores: OptionChoice(options: request.options.map { $0 == picks ? 0.97 : 0.01 }, none: 0.01), sources: [0.97] + (request.notes + request.facts).map { _ in 0.01 }, unsourced: 0.01)
        }
    }

    static let ask = "Pledge ten pounds to the lights for Juno by Friday", note = "Juno likes the slate one, and can't stand loud halls"
    static let held = "Task: pledge to the lights."
    static let colour = SiteChoice(label: "Colour", options: ["Slate", "Moss"])
    static func fact(_ label: String, _ value: String, _ source: String = "ask", _ type: WrittenFact.ValueType = .text) -> WrittenFact { WrittenFact(label: label, relation: .equal, type: type, value: value, source: source) }

    /// A brief from `facts` and `notes` under the sieve, with `more` joined to what's decided at home, as an answer from the phone is. `alone` and
    /// `aloneSays`: what the writer makes of the ask with no note beside it, the same where a test doesn't say.
    static func made(_ judge: Judge, ask: String = ask, action: String = "pledge to the lights", alone: String? = nil, _ facts: [WrittenFact] = [], notes: [String] = [], entries: [UUID]? = nil, choices: [SiteChoice] = [], aloneSays: [WrittenFact] = [],
                     chooser: any OptionChooser = Chooser(), more: [DecidedFact] = [], seen: Seen? = nil, fixes: LocalFixes? = nil, commits: Bool = true) async throws -> RunBrief {
        func task(_ words: String, _ facts: [WrittenFact]) -> DecidedTask { commits ? DecidedTask(action: words, facts: facts) : DecidedTask(action: words, question: words, facts: facts) }
        let writer = Writer(task: task(action, facts), alone: alone.map { task($0, aloneSays) }, seen: seen)
        let layer = FactsLayer(decided: writer, chooser: chooser, needs: judge, pairer: ScriptedPairer())
        let local = LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: ScriptedJudge(commits: commits), wire: nil, fixes: fixes ?? LocalFixes(brief: [.facts, .ownWords]), facts: layer)
        var made = try await RunBrief.fromFacts(local, layer, task: ask, notes: notes, entries: entries ?? notes.map { _ in UUID() }, names: [], register: .general(asked: [], commits: commits), site: "Lights: a park",
                                                choices: choices, today: Date(timeIntervalSince1970: 1_798_027_200), zone: .gmt)
        if !more.isEmpty, var decided = made.made {
            decided.facts += more
            decided.needs += more.map { _ in 1 }
            made.write(decided)
        }
        return made
    }

    /// The same with no sieve: today's brief.
    static func without(_ made: RunBrief) -> RunBrief {
        var today = made
        (today.own, today.told, today.outside, today.requestsOutside) = (nil, nil, nil, 0)
        return today
    }

    // MARK: The first line

    @Test("A held ask's line is written from the ask alone, in a request of its own before any note is read; what's written beside a note stays at home and is never judged")
    func writtenAlone() async throws {
        let seen = Seen(), judge = Judge([Self.held: 0.95, "Task: pledge for Juno.": 1])
        let made = try await Self.made(judge, action: "pledge for Juno", alone: "pledge to  the lights.", notes: [Self.note], seen: seen)
        #expect(seen.notes == [[], [Self.note]] && made.told?.first == .line && made.providerText == Self.held + RunOwnWordsTests.rest() && made.brief.text.hasPrefix("Task: pledge for Juno."))
        #expect(!judge.read.contains { $0.contains("for Juno.") })
        let outside = try #require(made.outside)
        #expect(made.requests == Self.without(made).requests + outside.requests && outside.requests == Self.without(outside).requests + 1 + 1, "home's own, and those of the one outside: the ask and the line judged")
        // With no note there's one to write, and it serves both.
        let none = Seen(), plain = try await Self.made(Judge([Self.held: 0.95]), seen: none)
        #expect(none.notes == [[]] && plain.told?.first == .line && plain.providerText == Self.held + RunOwnWordsTests.rest() && plain.requests == Self.without(plain).requests + 2)
        // Its words needn't be the ask's: the judge is what holds it.
        let own = try await Self.made(Judge(["Task: donate to a fund.": 0.95]), action: "donate to a fund")
        #expect(own.told?.line == "Task: donate to a fund.")
        // An ask that goes in the person's own words has no use for one.
        let goes = try await Self.made(Judge([Self.ask: 0.95]), notes: [Self.note])
        #expect(goes.told?.first == .whole && goes.told?.wrote == nil)
    }

    @Test("Without a line over 0.9, without one written, or without an answer, the site goes alone")
    func siteAlone() async throws {
        for (score, first) in [(0.9, Told.First.site), (0.901, .line)] { #expect(try await Self.made(Judge([Self.held: score])).told?.first == first, "\(score)") }
        // Without a draft from the ask alone nothing starts, whatever one with a note would say.
        let failing = Seen()
        failing.failsAlone = true
        await #expect(throws: URLError.self) { try await Self.made(Judge([Self.held: 1]), notes: [Self.note], seen: failing) }
        #expect(failing.notes == [[]])
        let failed = try await Self.made(Judge(silent: [Self.held], [:]))
        #expect(failed.told?.failed == true && failed.told?.requests == 1)
        for made in [try await Self.made(Judge([Self.held: 0.9])), try await Self.made(Judge([:]), action: " . "), failed] {
            #expect(made.told?.first == .site && made.providerText == RunOwnWordsTests.site && made.refusal == nil)
            #expect(made.ownSaid?.contains("names the site and nothing of the task") == true && made.ownSaid?.contains("pledge") == false)
        }
        // A run that's stopped meanwhile stops: that's no answer that didn't come.
        let stopped = Judge([:])
        stopped.stopsAt = Self.held
        await #expect(throws: CancellationError.self) { try await Self.made(stopped) }
        // A line that says what today's brief kept back is code's to hold, whatever the judge says of it.
        let juno = try await Self.made(Judge(["Task: pledge for Juno.": 1]), action: "pledge for Juno", [Self.fact("For", "Juno", "ask", .party)])
        #expect(juno.told?.wroteGoes == 1 && juno.providerText == RunOwnWordsTests.site && juno.screen == ["Juno"])
        // Nor would a brief go that said it: what's checked is what the provider is told, not today's.
        var bent = try #require(juno.outside)
        bent.told?.first = .line
        bent.told?.line = "Task: pledge for Juno."
        #expect(juno.refusal == nil && bent.providerText.contains("Juno") && bent.refusal == .holdsLeftOut(1))
    }

    // MARK: The details

    @Test("The ask's own details go by the judge, over 0.9, each asked by itself as its line reads; the pass keeps the line and the details apart")
    func theAsksOwn() async throws {
        let facts = [Self.fact("Amount", "ten pounds"), Self.fact("Fund", "the lights"), Self.fact("Day", "Friday")]
        let judge = Judge(needed: ["Amount", "Fund"], [Self.held: 0.95, "Amount: ten pounds": 0.901, "Fund: the lights": 0.9, "Day: Friday": 1]), made = try await Self.made(judge, facts)
        #expect(made.providerText == Self.held + RunOwnWordsTests.rest("Amount: ten pounds") && !judge.read.contains { $0.hasPrefix("Day") }, "one the agent doesn't need isn't asked about")
        let told = try #require(made.told)
        #expect(told.text(details: false) == Self.held + RunOwnWordsTests.rest() && told.line == Self.held && told.details.map(\.went) == [true, false] && told.details.map(\.goes) == [0.901, 0.9])
        #expect(made.requests == Self.without(made).requests + 1 + 1 + 2)
        #expect(made.ownSaid?.contains("1 of the ask's own details in a line (Amount 0.90), 1 held (Fund 0.90); 0 from home") == true && made.ownSaid?.contains("its first line is the writer's, from the ask alone") == true && ["pounds", "pledge"].allSatisfy { made.ownSaid?.contains($0) == false })
        // They go beside the person's own words and beside the site alone too.
        for (scores, first) in [([Self.ask: 1, "Amount: ten pounds": 1], "Task: \(Self.ask)."), (["Amount: ten pounds": 1], "Task: on this site, do what it's for.")] as [([String: Double], String)] {
            #expect(try await Self.made(Judge(needed: ["Amount"], scores), facts).providerText == first + RunOwnWordsTests.rest("Amount: ten pounds"))
        }
        let silent = try await Self.made(Judge(needed: ["Amount"], silent: ["Amount: ten pounds"], [Self.held: 1]), facts)
        #expect(silent.providerText == Self.held + RunOwnWordsTests.rest() && silent.told?.failed == true)
    }

    @Test("Nothing from home goes, whatever the judge says of it: not a note's detail, not one the ask says too but the note was named for, not an option a note marked, not an answer from the phone")
    func nothingFromHome() async throws {
        let needed: Set<String> = ["Hall", "Fund", "Amount", "Colour", "Seat"], sure = ["Task: pledge to the lights.", "Hall: loud halls", "Fund: the lights", "Colour: Slate", "Seat: by the door"]
        let scores = Dictionary(uniqueKeysWithValues: sure.map { ($0, 1.0) })
        // Marked the ask's by the writer, found in the note alone; the note's by its word, though the ask says it too.
        let made = try await Self.made(Judge(needed: needed, scores), alone: "pledge to the lights", [Self.fact("Hall", "loud halls", "ask"), Self.fact("Fund", "the lights", "note 1")], notes: [Self.note + ". The lights are the one."], choices: [Self.colour],
                                       more: [DecidedFact("Seat", .equal, [.text("by the door")], source: .person), DecidedFact("Evening", .equal, [.text("the free one")], source: .granted)])
        #expect(made.toldPlaces == [], "nor does any of it count as told: \(made.decided.map(\.label))")
        #expect(made.needed.count == 5 && ["Hall: loud halls", "Fund: the lights", "Colour: Slate", "Seat: by the door", "Evening: the free one"].allSatisfy(made.brief.text.contains), "today's brief says them all")
        #expect(made.providerText == Self.held + RunOwnWordsTests.rest() && made.told?.details == [])
        #expect(made.ownSaid?.contains("5 from home, none of them told") == true)
        // A detail with no source recorded, from a note no entry stands behind, is no detail at all.
        let unplaced = try await Self.made(Judge(needed: needed, scores), [Self.fact("Hall", "loud halls", "note 1")], notes: [Self.note], entries: [])
        #expect(unplaced.providerText == Self.held + RunOwnWordsTests.rest() && !unplaced.decided.contains { $0.label == "Hall" })
        // Nor does whether a note was drawn show.
        let avoids = "[preference] Quiet halls only", fixes = LocalFixes(brief: [.facts, .ownWords, .unshown]), noted = try await Self.made(Judge([Self.held: 1]), notes: [avoids], fixes: fixes)
        #expect(noted.providerText == (try await Self.made(Judge([Self.held: 1]), fixes: fixes)).providerText && Self.without(noted).providerText.contains(Spec.BriefFixWords.unshown) == noted.unshown && noted.unshown)
    }

    @Test("What's told is made of a brief with nothing from home in it. Were something of home's in it after all, none of that would go, nor the ask's own words where they say what a note's detail does")
    func theSecondGuard() async throws {
        let lines = [Self.held: 1.0, "Amount: ten pounds": 1, "Hall: loud halls": 1, "Fund: the lights": 1], gives = "Pledge ten pounds and the enamel mug to the lights"
        /// Home's own brief, and what would be told from it.
        func told(_ ask: String, _ facts: [WrittenFact], note: String, _ scores: [String: Double]) async throws -> RunBrief {
            let layer = FactsLayer(decided: Writer(task: DecidedTask(action: "pledge to the lights", facts: facts)), chooser: Chooser(), needs: Judge(needed: ["Amount", "Hall", "Fund"], scores), pairer: ScriptedPairer())
            let local = LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: ScriptedJudge(), wire: nil, fixes: LocalFixes(brief: [.facts]), facts: layer)
            var made = try await RunBrief.fromFacts(local, layer, task: ask, notes: [note], entries: [UUID()], names: [], register: .general(asked: [], commits: true), site: "Lights: a park", choices: [], today: Date(timeIntervalSince1970: 1_798_027_200), zone: .gmt)
            #expect(made.told == nil && made.outside == nil && made.decided.count { $0.source != .ask && $0.source != .act } == facts.count { $0.source != "ask" })
            try await made.readOwnWords(layer, cutting: false)
            return made
        }
        let amount = Self.fact("Amount", "ten pounds")
        let made = try await told(Self.ask, [amount, Self.fact("Hall", "loud halls", "note 1"), Self.fact("Fund", "the lights", "note 1")], note: Self.note + ". The lights are the one.", lines)
        #expect(made.told?.first == .line && made.told?.details.map(\.label) == ["Amount"] && made.told?.went.count == 1 && made.providerText == Self.held + RunOwnWordsTests.rest("Amount: ten pounds"), "\(made.providerText)")
        // The judge lets the whole ask go; code holds it where a note's detail that's left out stands in it, the ask's own beside it or not.
        let mug = Self.fact("Reward", "enamel mug"), gift = Self.fact("Gift", "enamel mug", "note 1"), secret = "The enamel mug is for a surprise"
        for (facts, isHeld) in [([amount, gift], true), ([amount, mug, gift], true), ([amount, mug], false)] {
            let made = try await told(gives, facts, note: secret, lines.merging([gives: 1]) { $1 })
            #expect(made.own?.heldByCode == isHeld && (made.own?.line == nil) == isHeld && made.providerText.contains("enamel mug") != isHeld, "\(facts.map(\.label)): \(made.providerText)")
        }
    }

    @Test("A pick among the site's options is told only when it was made with no note at hand, whatever source the chooser names for one made beside it, and that one counts as told nowhere")
    func picks() async throws {
        let line = "Colour: Slate", judge = { Judge(needed: ["Colour"], [Self.held: 1, line: 1]) }
        // The note says it, the chooser says the ask did.
        let wrong = Chooser(says: 0), made = try await Self.made(judge(), notes: [Self.note], choices: [Self.colour], chooser: wrong)
        let place = try #require(made.decided.firstIndex { $0.label == "Colour" })
        #expect(made.decided[place].source == .ask && made.brief.text.contains(line) && wrong.notes == [[], [Self.note]])
        #expect(made.providerText == Self.held + RunOwnWordsTests.rest() && made.told?.details == [] && made.untold?.contains(place) == true)
        #expect(try await Self.made(Judge(needed: ["Colour"], [Self.ask: 1]), notes: [Self.note], choices: [Self.colour], chooser: Chooser(says: 0)).untold == [place], "nor beside the whole ask, which doesn't say it")
        // The ask says it.
        let says = Chooser(), asked = try await Self.made(judge(), ask: "Pledge ten pounds to the lights, the slate one", notes: ["Juno can't stand loud halls"], choices: [Self.colour], chooser: says)
        #expect(asked.providerText == Self.held + RunOwnWordsTests.rest(line) && says.notes == [[], ["Juno can't stand loud halls"]] && asked.untold == [])
        // With no note, the one pick serves both.
        let once = Chooser(), plain = try await Self.made(judge(), ask: "Pledge ten pounds to the lights, the slate one", choices: [Self.colour], chooser: once)
        #expect(plain.providerText == Self.held + RunOwnWordsTests.rest(line) && once.notes == [[]])
    }

    @Test("A detail is told under the name the draft from the ask alone gives it; at home it counts as told under whatever name, but only where one detail of the ask's says just that")
    func labels() async throws {
        let coloured = Self.fact("Gift for Juno's recital", "ten pounds"), alone = Self.fact("Amount", "ten pounds")
        func judge() -> Judge { Judge(needed: ["Gift for Juno's recital", "Amount", "Sum"], [Self.held: 1, "Amount: ten pounds": 1, "Sum: ten pounds": 0.1, "Gift for Juno's recital: ten pounds": 1]) }
        func made(_ judge: Judge, _ theirs: [WrittenFact], beside: [WrittenFact] = [coloured]) async throws -> RunBrief { try await Self.made(judge, alone: "pledge to the lights", beside, notes: [Self.note], aloneSays: theirs) }
        let asked = judge(), named = try await made(asked, [alone])
        #expect(named.providerText == Self.held + RunOwnWordsTests.rest("Amount: ten pounds") && named.toldLabels == ["Amount"] && asked.read.contains("Amount: ten pounds") && !asked.read.contains { $0.hasPrefix("Gift") })
        #expect(named.sharperText.contains("Amount") && !named.sharperText.contains("recital") && named.toldPlaces == [0])
        for (theirs, beside) in [([], [coloured]), ([Self.fact("Amount", "Friday")], [coloured]), ([alone, Self.fact("Sum", "ten pounds")], [coloured]), ([WrittenFact(label: "Amount", relation: .noneOf, type: .text, value: "ten pounds", source: "ask")], [coloured]),
                                 ([alone], [Self.fact("Gift for Juno's recital", "loud halls", "note 1")])] as [([WrittenFact], [WrittenFact])] {
            #expect(try await made(judge(), theirs, beside: beside).toldPlaces == [], "\(theirs.map(\.label))")
            // And where all that's written from the ask alone is told, whatever it's called and says.
            let asked = judge()
            _ = try await made(asked, theirs, beside: beside)
            let all = Judge(needed: asked.needed, Dictionary(asked.read.filter { $0 != Self.ask }.map { ($0, 1.0) }) { $1 }), told = try await made(all, theirs, beside: beside)
            #expect(told.told?.went.count == theirs.count && told.toldPlaces == [], "\(told.providerText)")
        }
        // Where both drafts have it by that name, no other of the same words is it.
        #expect(try await made(judge(), [alone], beside: [coloured, alone]).toldPlaces == [1])
        // With no note one draft serves both, and its own names stand.
        let once = try await Self.made(judge(), [coloured])
        #expect(once.toldLabels == ["Gift for Juno's recital"] && once.toldPlaces == [0])
        // A dictated line is set aside as it's told.
        var dictated = named, line = BookLine(label: "Amount:", text: "ten pounds")
        #expect(!named.asideLines.contains(line))
        dictated.outside?.dictated.facts = [0]
        #expect(dictated.asideLines.contains(line))
        line.text = "loud halls"
        #expect(!dictated.asideLines.contains(line))
        // By the name it's told under, too, where the writer's own tells of someone.
        let teller = Self.fact("Gift for Juno", "ten pounds"), renames = Judge(needed: ["Gift for Juno"], [Self.held: 1, "Amount: ten pounds": 1, "Text: ten pounds": 1, "Detail: ten pounds": 1])
        renames.renames = ["Gift for Juno"]
        var plain = try await Self.made(renames, [teller])
        let name = FactLines.plain(plain.decided[0])
        #expect(plain.toldLabels == [name] && plain.providerText.contains("\n\(name): ten pounds\n"), "\(name): \(plain.providerText)")
        plain.outside?.dictated.facts = [0]
        #expect(plain.asideLines.contains(BookLine(label: "\(name):", text: "ten pounds")) && !plain.asideLines.contains { $0.line.contains("Juno") })
    }

    @Test("A question that's held goes with the site alone, whatever the writer made of it; the ask's own details beside it still go by the judge, and a task's line still goes")
    func heldQuestions() async throws {
        let bent = "when was the charity Juno first registered", facts = [Self.fact("Amount", "ten pounds")], ask = "When was the charity Juno chose for ten pounds first registered?"
        func made(_ judge: Judge, commits: Bool, notes: [String] = []) async throws -> RunBrief { try await Self.made(judge, ask: ask, action: bent, alone: bent, facts, notes: notes, aloneSays: facts, commits: commits) }
        // With no note and with one, which has the writer asked again.
        for notes in [[], [RunToldTests.note]] {
            let judge = Judge(needed: ["Amount"], ["What to find out: \(bent).": 1, "Amount: ten pounds": 1]), told = try await made(judge, commits: false, notes: notes)
            #expect(told.told?.first == .site && told.told?.wrote == nil && !judge.read.contains { $0.contains("Juno first") } && !told.providerText.contains("Juno"))
            #expect(told.providerText.hasPrefix("What to find out: \(Spec.Told.siteAnswers)") && told.providerText.contains("\nAmount: ten pounds\n") && told.forPicks()?.contains("Juno") == false)
            #expect(told.ownSaid?.contains("no line of it may go") == true && told.ownSaid?.contains("the writer's") == false, "no line was read, so the report says none was")
        }
        // The control: the same words as a task's, which the judge lets go.
        let task = try await made(Judge(needed: ["Amount"], ["Task: \(bent).": 1]), commits: true)
        #expect(task.told?.first == .line && task.providerText.hasPrefix("Task: \(bent)."))
        let held = try await made(Judge(needed: ["Amount"], [:]), commits: true)
        #expect(held.told?.first == .site && held.ownSaid?.contains("no line of it may go (the writer's, from the ask alone, 0.10)") == true, "\(held.ownSaid ?? "")")
    }

    @Test("A yes or a no never goes, nor is it asked about, written or an option of the site's")
    func yesOrNo() async throws {
        let judge = Judge(needed: ["Gift", "Card"], [Self.held: 1, "Gift: yes": 1, "Card: No": 1])
        let made = try await Self.made(judge, ask: Self.ask + ". A gift, slate if there's one, no card", [Self.fact("Gift", "yes", "ask", .yesNo)], choices: [SiteChoice(label: "Card", options: ["Slate", "No"])], chooser: Naming("No"))
        #expect(made.brief.text.contains("Card: No") && made.providerText == Self.held + RunOwnWordsTests.rest() && !judge.read.contains { $0.hasPrefix("Gift") || $0.hasPrefix("Card") })
        for (value, said) in [(DecidedFact.Value.held(.yesNo(true)), true), (.held(.yesNo(false)), true), (.held(.option("Yes")), true), (.held(.option("Yes, both")), false), (.held(.text("Norwich")), false)] {
            #expect(FactLines.isAYesOrANo(DecidedFact("Gift", .equal, values: [value], source: .ask)) == said)
        }
    }

    // MARK: Threshold's own words

    @Test("The sentence that says to ask stands before the last line in every brief under the sieve, letter for letter the same whatever was held, and in none without it")
    func sameSentence() async throws {
        let sentence = "Where a choice on a page matters to the task and this doesn't say which, don't pick one yourself: stop, and ask which in one short sentence."
        let cases = [try await Self.made(Judge([Self.ask: 1])), try await Self.made(Judge([Self.held: 1])), try await Self.made(Judge([:])),
                     try await Self.made(Judge(needed: ["Amount"], [Self.held: 1, "Amount: ten pounds": 1]), [Self.fact("Amount", "ten pounds")], notes: [Self.note]),
                     try await RunOwnWordsTests.made(Judge([:]), ask: Self.ask, commits: false)]
        #expect(Set(cases.compactMap { $0.told?.first }) == [.whole, .line, .site])
        for made in cases {
            let lines = made.providerText.components(separatedBy: "\n")
            #expect(lines.filter { $0 == sentence }.count == 1 && lines.dropLast().last == sentence && lines.last == made.register.checks.closing.trimmingCharacters(in: .whitespaces))
            #expect(!Self.without(made).providerText.contains("ask which"))
            // Its words, and the fixed first line's, are Threshold's: no screen looks for them.
            #expect(RunScreen(leftOut: ["short sentence", "slate"], own: RunScreen.own(startURL: nil, part: nil, bookLines: made.asideLines, register: made.register)).leftOut == ["slate"])
        }
        // Nor, where it says that the ask hangs on something, for the sentence that does. The control: without it both are looked for.
        var hangs = cases[0]
        hangs.told?.depends = 1
        hangs.outside?.told?.depends = 1
        #expect(hangs.providerText.contains(FactBrief.hangs.line) && !cases[0].providerText.contains(FactBrief.hangs.line))
        for (made, looked) in [(hangs, ["slate"]), (cases[0], ["look for that first", "slate"])] {
            #expect(RunScreen(leftOut: ["look for that first", "slate"], own: RunScreen.own(startURL: nil, part: nil, bookLines: made.asideLines, register: made.register)).leftOut == looked)
        }
        #expect(Spec.Told.words == ["on this site, do what it's for.", "something this site tells.", sentence, FactBrief.hangs.line])
    }

    // MARK: What else could tell

    @Test("What goes back to the provider, the marks on a page and an outline's words say no more than it was told")
    func elsewhere() async throws {
        let judge = Judge(needed: ["Amount", "Hall"], [Self.held: 1, "Amount: ten pounds": 1, "Hall: loud halls": 1])
        let made = try await Self.made(judge, [Self.fact("Amount", "ten pounds"), Self.fact("Hall", "loud halls", "note 1")], notes: [Self.note])
        #expect(made.brief.kept == ["Amount", "Hall"] && made.sharperText == RunJudgment.stillToReach(made.providerText, labels: ["Amount"]) && !made.sharperText.contains("Hall"))
        #expect(made.untold == [1] && made.quiet(under: nil) == [1] && Self.without(made).quiet(under: nil).isEmpty)
        #expect(PageFacts(made, chooser: RunChooser((Chooser(), nil))).leftOut == [1] && PageFacts(Self.without(made), chooser: RunChooser((Chooser(), nil))).leftOut.isEmpty)
        #expect(!made.forTheOutline(made.providerText).contains("loud") && made.forTheOutline(made.providerText) == made.providerText)
        // A word of the person's own that today's task line hadn't isn't drawn in clear.
        let whole = try await Self.made(Judge([Self.ask: 1]))
        #expect(whole.providerText.contains("Juno") && whole.forTheOutline(whole.providerText) == Self.held + RunOwnWordsTests.rest())
        // Nor one of the task line's that the ask hasn't: the writer's words may say more than it.
        let other = try await Self.made(Judge([Self.ask: 1]), action: "donate to a fund")
        #expect(other.told?.first == .whole && other.forTheOutline(other.providerText) == String(RunOwnWordsTests.rest().dropFirst()))
        // The way back counts what was told, never what today's brief says.
        var rule = RunRule(decided: made.decided, needed: made.neededAtTheEnd, pairer: ScriptedPairer(), needs: made.needs)
        #expect(rule.carries(0) && rule.carries(1))
        rule.told = made.toldPlaces
        #expect(rule.carries(0) && !rule.carries(1) && rule.untold == [1] && !rule.inBrief.contains(made.decided[1]) && rule.without([0]).untold == [0])
    }

    static let colours = OutlineHandlers.Choice(kind: .choice, options: ["Slate", "Moss"], whens: [nil, nil], heading: "Colour")

    @Test("An option on a page is picked out by what the provider was told, never by the ask: what's held stands in no such request, and where it has the site alone nothing is picked out")
    func marksReadWhatWasTold() async throws {
        let ask = "Pledge ten pounds to the slate one, for Juno who can't stand loud halls", facts = [Self.fact("Amount", "ten pounds"), Self.fact("Hall", "loud halls", "note 1")]
        func picked(_ made: RunBrief?) async throws -> (Int?, [String], [[String]]) {
            let chooser = Chooser(), pick = try await RunChooser((chooser, nil)).picks(for: made, task: ask, fixes: nil, check: nil)(Self.colours)
            return (pick?.index, chooser.asks, chooser.notes)
        }
        let scores = [Self.held: 1.0, "Amount: ten pounds": 1, "Hall: loud halls": 1], held = try await Self.made(Judge(needed: ["Amount", "Hall"], scores), ask: ask, alone: "pledge to the lights", facts, notes: [Self.note], aloneSays: [facts[0]])
        let told = try await picked(held)
        #expect(told.0 == nil && told.1 == [Self.held + "\nThe site: Lights: a park\nAmount: ten pounds"] && told.2 == [["Amount: ten pounds"]])
        // The control: today the ask picks it.
        let today = try await picked(Self.without(held)), none = try await picked(nil)
        #expect(today.0 == 0 && today.1 == [ask] && today.2 == [["Amount: ten pounds", "Hall: loud halls"]] && none.0 == 0 && none.1 == [ask])
        // The ask in the person's own words picks as it did.
        #expect(try await picked(Self.made(Judge([ask: 1]), ask: ask)).0 == 0)
        // The site alone: nothing is read. With a detail beside it, that is.
        let site = try await picked(Self.made(Judge([:]), ask: ask)), detail = try await picked(Self.made(Judge(needed: ["Amount"], ["Amount: ten pounds": 1]), ask: ask, facts))
        #expect(site.0 == nil && site.1.isEmpty && detail.0 == nil && detail.1.count == 1 && !detail.1[0].contains("slate"))
    }

    @Test("A box is read for with what the provider was told, never the ask, and takes nothing that it wasn't told")
    func boxesReadWhatWasTold() async throws {
        let ask = "Pledge 3 lights for Juno, 12 last year", facts = [Self.fact("Lights", "3", "ask", .count), Self.fact("Last year", "12", "ask", .count)]
        func taken(_ made: RunBrief) async throws -> (DecidedFact?, [String]) {
            let chooser = Chooser(), boxes = PageFacts(made, chooser: RunChooser((chooser, nil)))
            return (try await boxes.taken(by: "How many", field: .number, among: Array(made.decidedForPages.indices)), chooser.asks)
        }
        let held = try await Self.made(Judge(needed: ["Lights", "Last year"], [Self.held: 1, "Lights: 3": 1]), ask: ask, facts)
        #expect(held.untold == [1])
        let told = try await taken(held), today = try await taken(Self.without(held)), site = try await taken(Self.made(Judge(needed: ["Lights", "Last year"], [:]), ask: ask, facts))
        #expect(told.1 == [Self.held + "\nThe site: Lights: a park\nLights: 3"] && today.1 == [ask] && site.0 == nil && site.1.isEmpty)
    }

    // MARK: A run finished at home

    @Test("An agent inside goes on with the brief as it is at home and what may be entered beside it, all of which the one outside wasn't told")
    func finishedAtHome() async throws {
        let facts = [Self.fact("Hall", "loud halls", "note 1"), Self.fact("Thanks", "the tote bag", "note 1"), Self.fact("Amount", "ten pounds")], notes = [Self.note + ". The tote bag would be nice."]
        let made = try await Self.made(Judge(needed: ["Hall", "Amount"], [Self.held: 1]), facts, notes: notes), told = Finisher.told(made)
        #expect(made.providerText == Self.held + RunOwnWordsTests.rest() && told.contains(made.brief.text) && told.hasSuffix(Finisher.goingOn) && made.homeText == made.brief.text)
        #expect(["Hall: loud halls", "Amount: ten pounds", Finisher.alsoKnown, "- Thanks: the tote bag"].allSatisfy(told.contains) && !told.contains("ask which") && !told.contains("- Hall") && !told.contains("- Amount"), "\(told)")
        #expect(Set(made.enterable) == ["loud halls", "the tote bag", "ten pounds"] && Self.without(made).enterable == ["the tote bag"], "what it isn't told is Threshold's to enter")
        // Nobody outside sees what's picked or filled then, so home reads the ask and all that's decided.
        let chooser = RunChooser((Chooser(), nil))
        #expect(made.forPicks(atHome: true) == Self.ask && made.quiet(under: nil) == [0, 1, 2] && made.quiet(under: nil, atHome: true).isEmpty)
        #expect(PageFacts(made, chooser: chooser).leftOut == [0, 1, 2] && PageFacts(made, chooser: chooser, atHome: true).leftOut == [1])
        let ask = "Pledge to the slate one, for Juno", home = Chooser(), held = try await Self.made(Judge([:]), ask: ask)
        #expect(try await RunChooser((home, nil)).picks(for: held, task: ask, fixes: nil, check: nil, atHome: true)(Self.colours)?.index == 0 && home.asks == [ask])
    }

    @Test("Until then an outside agent's pages are settled by what it was told, never by today's brief or the ask, and with the site alone by nothing")
    func briefOnlyReadsWhatWasTold() async throws {
        let ask = "Pledge ten pounds to the slate one, for Juno who can't stand loud halls", facts = [Self.fact("Amount", "ten pounds"), Self.fact("Colour", "slate", "note 1")]
        func deciders(_ made: RunBrief) -> (OutlineHandlers.Deciders, Chooser) {
            let chooser = Chooser(), check = OfferedCheck(decided: made.decidedForPages, pairer: ScriptedPairer(), spec: MendedLinesTests.check([]).spec, calendar: MendedLinesTests.check([]).calendar)
            return (BriefOnly().deciders(before: OutlineHandlers.Deciders(pick: { _ in OutlineHandlers.Pick(index: 1, by: .person) }), brief: made, check: check, boxes: nil, chooser: RunChooser((chooser, nil)), picks: true, asksFree: false), chooser)
        }
        let held = try await Self.made(Judge(needed: ["Amount", "Colour"], [Self.held: 1, "Amount: ten pounds": 1]), ask: ask, facts, notes: [Self.note]), (told, read) = deciders(held)
        #expect(held.saidPlaces == [0] && held.brief.text.contains("Colour: slate"))
        #expect(try await told.offered!(Self.colours) != .one(0))
        #expect(try await told.pick!(Self.colours) == nil)
        #expect(read.asks == [Self.held + "\nThe site: Lights: a park\nAmount: ten pounds"] && read.notes == [["Amount: ten pounds"]])
        // A detail goes there under the name the ask alone gave it, not home's.
        let renamed = try await Self.made(Judge(needed: ["Gift for Juno's recital", "Amount"], [Self.held: 1, "Amount: ten pounds": 1]), ask: ask, alone: "pledge to the lights", [Self.fact("Gift for Juno's recital", "ten pounds")], notes: [Self.note], aloneSays: [facts[0]])
        let (its, asked) = deciders(renamed)
        #expect(try await its.pick!(Self.colours) == nil)
        #expect(renamed.toldPlaces == [0] && asked.notes == [["Amount: ten pounds"]] && asked.asks == read.asks, "\(asked.notes)")
        // The control: with no sieve the brief settles it.
        #expect(try await deciders(Self.without(held)).0.offered!(Self.colours) == .one(0))
        let (site, none) = deciders(try await Self.made(Judge([:]), ask: ask, facts, notes: [Self.note]))
        #expect(site.pick == nil && site.value == nil && none.asks.isEmpty)
        #expect(try await site.offered!(Self.colours) != .one(0))
    }

    /// Pairs as the stand-in does, and keeps each request's facts.
    final class Pairing: Pairer, @unchecked Sendable {
        let name = "stand-in"
        private(set) var paired: [[String]] = [], same: [[String]] = []
        func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] {
            paired.append(decided.map(\.label))
            return try await ScriptedPairer().pair(decided, held: held)
        }
        func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] {
            same.append(pairs.map { $0.decided.source == .ask ? "ask" : "home" })
            return pairs.map { _ in 0 }
        }
    }

    @Test("A page's options are read against what the provider was told in a request of its own: what's held neither stands in it nor marks anything, and still leaves its own question open")
    func offeredApart() async throws {
        let site = MendedLinesTests.check([]).spec, calendar = MendedLinesTests.check([]).calendar
        let decided = [DecidedFact("Group", .noneOf, [.text("Fast")], source: .ask), DecidedFact("Group", .equal, [.text("Slow")], source: .entry(UUID())), DecidedFact("Day", .equal, [.text("Friday")], source: .ask)]
        func check(_ quiet: Set<Int>, apart: Bool) async throws -> (OutlineHandlers.Offered, Pairing) {
            let pairing = Pairing()
            return (try await OfferedCheck(decided: decided, quiet: quiet, apart: apart, pairer: pairing, spec: site, calendar: calendar).check(MendedLinesTests.group), pairing)
        }
        let apart = try await check([1], apart: true), together = try await check([1], apart: false)
        #expect(apart.1.paired == [["Group", "Day"], ["Group"]] && together.1.paired == [["Group", "Group", "Day"]] && apart.0 == together.0)
        #expect(apart.1.same.map(Set.init) == [["ask"], ["home"]] && together.1.same.map(Set.init) == [["ask", "home"]])
        // With nothing held there's one request, and with nothing told one too, which marks nothing.
        #expect(try await check([], apart: true).1.paired.count == 1)
        let all = try await check([0, 1, 2], apart: true)
        #expect(all.1.paired.count == 1 && all.0 == .narrowed([0, 1, 2]))
        // Nor does what's held name an item: a pick of it stands by what the provider was told alone.
        let walks = OutlineHandlers.Choice(kind: .choice, options: site.items.map(\.name), whens: site.items.map { _ in nil }, heading: "Walks", targets: site.items.map { site.path(.item, item: $0.id) })
        let home = [DecidedFact("Walk", .equal, [.text(site.items[0].name)], source: .entry(UUID())), DecidedFact("With", .equal, [.text("Ros")], source: .entry(UUID()))]
        for (quiet, apart, stands) in [([0, 1], true, false), ([1], true, true), ([0, 1], false, true)] as [(Set<Int>, Bool, Bool)] {
            let check = OfferedCheck(decided: home, quiet: quiet, apart: apart, pairer: ScriptedPairer(), spec: site, calendar: calendar)
            #expect(try await check.stands(OutlineHandlers.Pick(index: 0, by: .localLayer, source: .ask), of: walks) == stands, "\(quiet), \(apart)")
        }
    }

    @Test("The screens look for what the provider isn't told, but for what the site itself offers and what the ask's own words say")
    func screens() async throws {
        let facts = [Self.fact("Hall", "loud halls", "note 1"), Self.fact("Fund", "the lights", "note 1"), Self.fact("Amount", "ten pounds")]
        let judge = Judge(needed: ["Hall", "Fund", "Amount", "Colour"], [Self.held: 1]), made = try await Self.made(judge, facts, notes: [Self.note + ". The lights are the one."], choices: [Self.colour])
        #expect(Self.without(made).screen.isEmpty && made.providerText == Self.held + RunOwnWordsTests.rest())
        #expect(Set(made.screen) == ["loud halls", "ten pounds", "Slate"] && RunScreen(brief: made, startURL: nil).leftOut == ["loud halls", "ten pounds"])
        #expect(made.refusal == nil)
        // The site's own option is row 18's, which finds it typed on a page, and counts it where it's picked there: whatever the screens give up, it takes.
        let screen = RunScreen(brief: made, startURL: nil), log = try RequestLog(url: FileManager.default.temporaryDirectory.appending(path: "told-\(UUID().uuidString).jsonl"), tripwire: [], screen: screen.all), row = made.screening(log, screen: screen)
        #expect(screen.onPages == ["Slate"] && row.leftOut == 2 && row.onPages == 1 && row.details == 3)
        #expect(!Checks.briefOnly([], trips: [], screenSize: screen.all.count, brief: row).violations.contains { $0.contains("sets aside") } && made.screenHeldNothing(details: 1, setAside: 0, onPages: row.onPages).contains("1 detail row 18 looks for"))
        #expect(ThirdReviewLastTests.read([ThirdReviewTests.typed("Slate")], screen: screen.all + screen.onPages, inside: []).failed)
        #expect(RunScreen(brief: Self.without(made), startURL: nil).onPages.isEmpty, "the control: with no sieve it stays as it was")
        // But not one that the ask's own words tell the provider, though a note at home marked it.
        let said = "Pledge ten pounds in slate", known = try await Self.made(Judge(needed: ["Colour"], [said: 1]), ask: said, action: "pledge", [Self.fact("Colour", "Slate", "note 1")], notes: [Self.note], choices: [Self.colour], chooser: Chooser(says: 1))
        #expect(known.untold?.contains { known.decided[$0].values.first?.words == "Slate" } == true && known.providerText.contains(said) && known.screen.isEmpty && RunScreen(brief: known, startURL: nil).onPages.isEmpty, "\(known.providerText) \(known.decided.map(\.label))")
        // So is what only home has, and left out of its own brief.
        let bag = try await Self.made(Judge(needed: ["Hall"], [Self.held: 1]), [Self.fact("Hall", "loud halls", "note 1"), Self.fact("Thanks", "tote bag", "note 1")], notes: [Self.note + ". The tote bag would be nice."])
        #expect(bag.brief.dropped == ["tote bag"] && bag.outside?.screen == [] && Set(bag.screen) == ["loud halls", "tote bag"], "\(bag.screen)")
        // A number or a day alone is none a screen can look for: the report names it by its label.
        let day = try await Self.made(Judge(needed: ["Day"], [Self.held: 1]), [Self.fact("Day", "2027-01-01", "ask", .date)])
        #expect(day.unwatched == ["Day"] && Self.without(day).unwatched.isEmpty)
        // Told all the same where the ask goes whole, which says it in the person's words; and a detail in them where it goes shortened.
        let left = try await Self.made(Judge([Self.ask: 1]), [Self.fact("Day", "2027-01-01", "ask", .date), Self.fact("Amount", "ten pounds")])
        #expect(left.told?.first == .whole && left.told?.went == [] && left.toldPlaces == [0, 1] && left.untold == [] && left.unwatched.isEmpty)
        let cut = try await RunOwnWordsTests.made(Judge([RunOwnWordsTests.short: 1]), ask: RunOwnWordsTests.telling, cut: RunOwnWordsTests.short, more: [Self.fact("Amount", "ten pounds"), RunOwnWordsTests.juno])
        #expect(cut.told?.first == .cut && cut.told?.went == [] && cut.toldPlaces == [0] && cut.untold == [1])
        // Nor is a yes or a no: the agent's own sentences may hold one. The report counts it with those.
        for word in ["no", "Yes"] {
            let bare = try await Self.made(Judge(needed: ["Bonus"], [Self.held: 1]), ask: Self.ask + ". A bonus? " + word, [Self.fact("Bonus", word)]), screen = RunScreen(brief: bare, startURL: nil)
            #expect(bare.untold == [0] && bare.screen.isEmpty && bare.unwatched == ["Bonus"] && screen.all.isEmpty && screen.whyEmpty.contains("a yes or a no"))
        }
    }

    @Test("A name the draw kept at home that the provider was told from the ask alone is none from there: no screen looks for it, so the first request goes; any other is looked for")
    func namesItWasTold() async throws {
        let home = AskAloneTests.Home([AskAloneTests.ros]), made = try await Self.made(Judge([Self.held: 1]))
        var draw = try await RunDraw.run(try await RunContext.read(home), ask: Self.ask, layer: nil, source: home, authorizer: Choosing())
        // The first is in the told line, and in none of Threshold's own, which are set aside in any case (the site's names the lights).
        draw.names = ["pledge", "Ros"]
        #expect(made.providerText.contains("pledge") && RunScreen(brief: made, draw: draw, startURL: nil).drawn == ["Ros"], "\(made.providerText)")
        #expect(RunScreen(brief: Self.without(made), draw: draw, startURL: nil).drawn == ["pledge", "Ros"], "the control: Threshold's own lines hold neither")
    }

    @Test("A pass keeps what was told, its line and its details apart, and the brief as it was")
    func kept() async throws {
        let facts = FactsLayer(decided: Writer(task: DecidedTask(action: "pledge to the lights", facts: [Self.fact("Amount", "ten pounds")])), needs: Judge(needed: ["Amount"], [Self.held: 1, "Amount: ten pounds": 1]), pairer: ScriptedPairer())
        let layer = LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: ScriptedJudge(commits: true), wire: nil, fixes: LocalFixes(brief: [.facts, .ownWords]), facts: facts)
        let made = try await Orchestrator.questionBrief(layer, facts, ask: Self.ask, notes: [Self.note], site: "Lights: a park", commits: true, today: Date(timeIntervalSince1970: 1_798_027_200), zone: .gmt)
        let told = try JSONDecoder().decode(Told.self, from: JSONEncoder().encode(try #require(made.told)))
        #expect(told == made.told && told.text() == made.text && made.text == Self.held + RunOwnWordsTests.rest("Amount: ten pounds") && told.text(details: false) == Self.held + RunOwnWordsTests.rest())
        #expect(made.today.hasPrefix("Task: pledge to the lights.\nThe site: Lights: a park\nAmount: ten pounds") && !made.today.contains("ask which"))
    }
}
