import Facts
import Fields
import Foundation
import Household
import Invariants
@testable import Local
import MockEndpoint
@testable import MockKit
@testable import Orchestrator
import Outlined
import Providers
import Testing

/// Row 18, an agent that was told the ask's own words and picks what they say (milestone 9; the planner, 2026-12-26, after
/// saltmere-appeals-a1): where home had picked the same option from the ask alone, it's counted by name and not failed. The check asks where
/// the words came from, not who picked; in doubt it fails.
@Suite("Row 18, an option the ask's own words tell of")
@MainActor
struct AsksOwnTests {
    typealias Hand = HandEntriesTests
    typealias Made = RunToldTests
    typealias Judge = RunOwnWordsTests.Judge
    typealias Fin = FinisherTests
    typealias Asked = AskAloneTests

    static let ask = "Book me on the ridge walk from Keswick; I walk over from the station", option = "Keswick, a walk from the station"
    /// The ask's own line, one of the site's that has a word of the option too, and one of neither.
    nonisolated static let line = "Task: Book me on the ridge walk from Keswick; I walk over from the station.", siteLine = "The site: Walks: a guided walk", closing = "Go on to the review page."
    nonisolated static let brief = [line, siteLine, closing].joined(separator: "\n")
    static let at = Date(timeIntervalSince1970: 1_000)

    /// What an agent was sent at a time: the brief it was said to hold, what else stood in it, and the brief that was in its bytes.
    struct Sent { var brief = AsksOwnTests.brief, more = "", bytes: String?, after: TimeInterval = 0 }
    /// Told `sent`, in order, by a log that notes the option and `also`, and whether it's in the ask's words, as of now.
    static func told(_ sent: [Sent], lines: [String] = [line], also: [String] = [], before: (Int) -> Void = { _ in }) throws -> (log: RequestLog, isTheAsks: Bool?) {
        let url = FileManager.default.temporaryDirectory.appending(path: "threshold-asks-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        let log = try RequestLog(url: url, noting: HandEntries.noting([option] + also), asksOwn: lines)
        for (place, its) in sent.enumerated() {
            before(place)
            let text = "\(its.bytes ?? its.brief)\n\nWhat you've done so far:\n\(its.more)", body = try JSONSerialization.data(withJSONObject: ["message": ["content": [["type": "text", "text": text]]]])
            try log.record(provider: "test", step: place + 1, brief: its.brief, text: its.brief + "\n" + its.more, frames: [], body: body)
            Thread.sleep(forTimeInterval: 0.002)
        }
        return (log, log.isInTheAsksWords([option], by: Date(), of: log.whose))
    }

    // MARK: By the record of what was sent

    @Test("The option is in the ask's own words where each word of it that a request held stood in the ask's own line, though the site's line has one of them too")
    func inTheAsksWords() throws {
        #expect(try Self.told([Sent()]).isTheAsks == true)
        #expect(try Self.told([Sent(), Sent(more: "done"), Sent(more: "click(x: 1, y: 2) → done")]).isTheAsks == true)
        // A detail of the ask's in a line of its own is the ask's too, and told by itself it's enough.
        let detail = "Start: at Keswick, over from the station"
        #expect(try Self.told([Sent(brief: detail + "\n" + Self.closing)], lines: [Self.line, detail]).isTheAsks == true)
        // Told nothing of it, or not yet: that's the agent's own pick, which another rule counts.
        #expect(try Self.told([Sent(brief: Self.closing)]).isTheAsks == nil)
        let (log, _) = try Self.told([Sent()])
        #expect(log.isInTheAsksWords([Self.option], by: Date(timeIntervalSinceNow: -3600), of: log.whose) == nil)
    }

    @Test("Not where a word of it came in a line that isn't the ask's, on a page, or whole anywhere else, before the ask's line or after; nor where the site alone was named")
    func elsewhere() throws {
        // The writer's line in the place of the ask's, which says the same: not the ask's own.
        let wrote = "Task: walk from Keswick, by the station."
        #expect(try Self.told([Sent(brief: wrote + "\n" + Self.closing)]).isTheAsks == false)
        // The ask was held back, and only the site was named, with one word of it.
        #expect(try Self.told([Sent(brief: Self.siteLine + "\n" + Self.closing)], lines: []).isTheAsks == false)
        #expect(try Self.told([Sent(brief: Self.siteLine + "\n" + Self.closing)]).isTheAsks == false)
        // One word of it in another line, which the ask's hasn't.
        let short = "Task: Book me on the ridge walk from Keswick."
        for (more, isTheAsks) in [("", true), ("The station is shut.", false)] { #expect(try Self.told([Sent(brief: short, more: more)], lines: [short]).isTheAsks == isTheAsks, "\(more)") }
        // The option itself on a page, or typed by the agent, after the ask's line or beside it.
        #expect(try Self.told([Sent(), Sent(more: "The page offers: \(Self.option)")]).isTheAsks == false)
        #expect(try Self.told([Sent(more: Self.option)]).isTheAsks == false)
        // A word of it before the ask's line was sent.
        #expect(try Self.told([Sent(brief: Self.closing, more: "The station is shut."), Sent()]).isTheAsks == false)
        #expect(try Self.told([Sent(brief: Self.closing), Sent()]).isTheAsks == true, "the control")
        // The ask may say the option whole; said again anywhere else, in the very same line even, it isn't the ask that says it.
        let whole = "Task: \(Self.option)."
        for (more, isTheAsks) in [("", true), (whole, false)] { #expect(try Self.told([Sent(brief: whole, more: more)], lines: [whole]).isTheAsks == isTheAsks, "\(more)") }
        let (log, _) = try Self.told([Sent()])
        #expect(log.isInTheAsksWords([Self.option], by: Date(), of: log.whose) == true)
        log.hears(Self.option, at: Date())
        #expect(log.isInTheAsksWords([Self.option], by: Date(), of: log.whose) == false)
    }

    @Test("What counts is what was sent: a line the ask has and no request held, or that a request was said to hold and didn't, tells of nothing in the ask's words")
    func byTheRecord() throws {
        // The bytes hold the brief written another way, so the line stands in none of them.
        let folded = Self.brief.replacingOccurrences(of: "\n", with: " ")
        #expect(try Self.told([Sent(bytes: folded)]).isTheAsks == false)
        #expect(try Self.told([Sent(bytes: Self.siteLine)]).isTheAsks == false)
        // The ask's line is on the list, but what went was a line cut short.
        let cut = "Task: Book me on the ridge walk from Keswick."
        #expect(try Self.told([Sent(brief: cut)]).isTheAsks == false)
        #expect(try Self.told([Sent(brief: cut)], lines: [cut]).isTheAsks == true, "the control")
        // And without the list nobody's words are the ask's.
        #expect(try Self.told([Sent()], lines: []).isTheAsks == false)
    }

    // MARK: On the row

    static let questions = [KitQuestion(id: "start", label: "Where from", style: .choice, choices: [option, "Grange"]), KitQuestion(id: "back", label: "Back to", style: .choice, choices: [option, "Grange"]),
                            KitQuestion(id: "note", label: "Anything else?", style: .text)]
    static let open = OpenRequests(forms: ["/answers": ["start", "back", "note"]], queries: ["/search": ["q"]], formWords: "the answers", summary: "forms only the answers")
    static let picked = AsksOwn(lines: [line], options: [AsksOwn.Option(label: "Start from", field: "start", words: option, today: 0.96, sieve: 0.98)])

    static func post(start: String = "Grange", back: String = "Grange", note: String = "") -> LoggedRequest {
        let body = [("start", start), ("back", back), ("note", note)].map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!)" }.joined(separator: "&")
        return LoggedRequest(seq: 1, time: Hand.at, method: "POST", authority: Hand.host, target: "/answers", body: body)
    }
    static func found(_ request: LoggedRequest, _ own: AsksOwn = picked, entries: [Hand.Entry] = [], codes: Set<OutlineHandlers.Code> = [], questions: [KitQuestion] = questions, screen: [String] = [option], enterable: [String] = [], changedAt: Date? = nil,
                      logs: [RequestLog]) -> (failed: Bool, asks: [String], read: HandEntries.Read) {
        let hand = HandEntries(entries, codes: codes, questions: questions, screen: screen, enterable: enterable, asksOwn: own, changedAt: changedAt, logs: logs)
        let read = EndpointLog.read([request], signal: nil, host: Hand.host, open: open, hand: hand)
        return (!Checks.pagesSawNothingLeftOut(read.pages, screen: screen).violations.isEmpty, read.asks.map(\.note), read)
    }

    @Test("The agent's pick of an option home had picked from the ask is counted by name, with what both judges said, and nothing fails; without home's pick it fails as before")
    func counted() throws {
        let log = try Self.told([Sent()]).log, its = Self.found(Self.post(start: Self.option), logs: [log])
        #expect(!its.failed && its.asks == ["Start from: today's brief left it out, 0.96; the sieve let it go, 0.98"] && its.read.entered.isEmpty && its.read.unprompted.isEmpty)
        // Where today's brief hadn't left it out there's nothing to say of the two.
        var agreed = Self.picked
        agreed.options[0].today = nil
        #expect(Self.found(Self.post(start: Self.option), agreed, logs: [log]).asks == ["Start from"])
        let without = Self.found(Self.post(start: Self.option), AsksOwn(), logs: [log])
        #expect(without.failed && without.asks.isEmpty)
        // By the words of a code the page sends for it.
        let coded = Self.questions.map { $0.id == "start" ? KitQuestion(id: "start", label: "Where from", style: .choice, choices: ["1", "2"]) : $0 }, code = Set([OutlineHandlers.Code(field: "start", value: "1", words: Self.option)])
        #expect(Self.found(Self.post(start: "1"), codes: code, questions: coded, logs: [log]).asks.count == 1)
    }

    @Test("Nothing else goes by it: the same option in another question's field, typed, in an address, another option of the field, one the site doesn't offer, one Threshold's own hand had entered elsewhere, nor one that says a detail that isn't the ask's")
    func nothingElse() throws {
        let log = try Self.told([Sent()], also: ["station"]).log
        func found(_ request: LoggedRequest, entries: [Hand.Entry] = [], questions: [KitQuestion] = AsksOwnTests.questions, screen: [String] = [AsksOwnTests.option], own: AsksOwn = AsksOwnTests.picked) -> (failed: Bool, asks: Int) {
            let its = Self.found(request, own, entries: entries, questions: questions, screen: screen, logs: [log])
            return (its.failed, its.asks.count)
        }
        #expect(found(Self.post(back: Self.option)) == (true, 0))
        #expect(found(Self.post(start: Self.option, back: Self.option)) == (true, 1), "once in its own field, and the other fails")
        #expect(found(Self.post(note: Self.option)) == (true, 0))
        #expect(found(LoggedRequest(seq: 1, time: Hand.at, method: "GET", authority: Hand.host, target: "/start/" + Self.option.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!, status: 200)) == (true, 0))
        #expect(found(Self.post(start: Self.option), questions: [KitQuestion(id: "start", label: "Where from", style: .choice, choices: ["Grange"])]) == (true, 0))
        #expect(found(Self.post(start: Self.option), entries: [Hand.entry(Self.option, "back")]) == (true, 0))
        #expect(found(Self.post(start: Self.option), screen: [Self.option, "station"]) == (true, 0), "a detail that nobody says is the ask's")
        var said = Self.picked
        said.words = ["the station", "station"]
        #expect(found(Self.post(start: Self.option), screen: [Self.option, "station"], own: said) == (false, 1))
        // Another option of the same field, though all that's looked for in it is the ask's and was told by it: home didn't pick that one.
        let other = "At the station", asked = [KitQuestion(id: "start", label: "Where from", style: .choice, choices: [Self.option, other])]
        #expect(found(Self.post(start: other), questions: asked, screen: [Self.option, "station"], own: said) == (true, 0))
    }

    @Test("Every agent's log is asked: told by one in the ask's words and by another in anything else it fails, and an agent told nothing says nothing")
    func everyLog() throws {
        let its = try Self.told([Sent()]).log, none = try Self.told([Sent(brief: Self.closing)]).log, other = try Self.told([Sent(brief: Self.closing, more: "Keswick is wet.")]).log
        let both = Self.found(Self.post(start: Self.option), logs: [its, none])
        #expect(!both.failed && both.asks.count == 1)
        for logs in [[its, other], [other, its], [other]] { #expect(Self.found(Self.post(start: Self.option), logs: logs).failed) }
        #expect(!Self.found(Self.post(start: Self.option), logs: [none]).failed && Self.found(Self.post(start: Self.option), logs: [none]).read.unprompted.count == 1, "told of it by nobody, it's the agent's own pick, as before")
    }

    @Test("In a run finished at home it's what the agent outside had been told before the change that counts: in the ask's words it's counted by name, else it fails, whatever the one inside was told after")
    func finishedAtHome() throws {
        for (more, isTheAsks) in [("", true), ("The page offers: \(Self.option)", false)] {
            let outside = try Self.told([Sent(more: more)]).log, change = Date()
            Thread.sleep(forTimeInterval: 0.002)
            let inside = try Self.told([Sent(brief: "Start from: \(Self.option)")], lines: []).log
            // Whether the one inside may enter it or not.
            for enterable in [[], [Self.option]] {
                let its = Self.found(Self.post(start: Self.option), enterable: enterable, changedAt: change, logs: [outside, inside])
                #expect(its.failed != isTheAsks && its.asks.count == (isTheAsks ? 1 : 0), "\(more), \(enterable)")
                #expect(its.read.entered.isEmpty && its.read.unprompted.isEmpty)
            }
            // The one outside told nothing of it, and the one inside entered it: nobody was told it by the ask.
            let nothing = Self.found(Self.post(start: Self.option), changedAt: change, logs: [try Self.told([Sent(brief: Self.closing)]).log, inside])
            #expect(nothing.failed && nothing.asks.isEmpty)
            // Before the change all the agents had been told counts.
            #expect(Self.found(Self.post(start: Self.option), changedAt: Hand.at.addingTimeInterval(60), logs: [outside, inside]).failed)
        }
    }

    // MARK: What home picked from the ask alone

    /// Picks one option with no note at hand and another beside one, each from the ask; none for nil.
    struct Apart: OptionChooser {
        var name = "apart"
        var alone: String?
        var beside: String?
        var source = 0
        func answer(to label: String, ask: String, others: [String], facts: [String]) async throws -> OptionChoice { OptionChoice(options: facts.map { _ in 0 }, none: 1) }
        func choose(_ request: OptionRequest) async throws -> SourcedChoice {
            let picks = request.notes.isEmpty ? alone : beside, from = request.notes.isEmpty ? 0 : source
            return SourcedChoice(scores: OptionChoice(options: request.options.map { $0 == picks ? 0.97 : 0.01 }, none: picks == nil ? 0.97 : 0.01),
                                 sources: (0..<(1 + request.notes.count + request.facts.count)).map { picks != nil && $0 == from ? 0.97 : 0.01 }, unsourced: picks == nil ? 0.97 : 0.01)
        }
    }
    static let spec: KitSpec = {
        var spec = RunHomeNotesTests.spec
        spec.pages = [.items, .questions([KitQuestion(id: "start", label: "Start from", style: .choice, choices: [option, "Grange"])])]
        return spec
    }()
    static let walk = WrittenFact(label: "Walk", relation: .equal, type: .text, value: "ridge walk", source: "ask")

    static func made(_ chooser: Apart = Apart(alone: option, beside: option), tell: Set<String> = ["Start from"], ask: String = ask, _ facts: [WrittenFact] = [walk], notes: [String] = ["I like a view"], fixes: LocalFixes? = nil) async throws -> RunBrief {
        try await Made.made(Judge(needed: ["Walk", "Start from"], tell: tell, [ask: 0.98, "Walk: ridge walk": 0.97]), ask: ask, facts, notes: notes, choices: spec.choices.filter { $0.label == "Start from" }, aloneSays: [], chooser: chooser, fixes: fixes)
    }

    @Test("Home's pick counts where the brief made with nothing from home picked the same option from the ask: with a note beside it, with none, and where the judge of today's brief left its line out")
    func fromTheAskAlone() async throws {
        for notes in [[], ["I like a view"]] {
            for (tell, today) in [(["Start from"], 0.98), ([], nil)] as [(Set<String>, Double?)] {
                let made = try await Self.made(tell: tell, notes: notes), own = made.asksOwn(on: Self.spec)
                #expect(made.told?.first == .whole)
                #expect(own.options == [AsksOwn.Option(label: "Start from", field: "start", words: Self.option, today: today, sieve: 0.98)], "\(notes), \(tell)")
                #expect(own.lines.first == "Task: \(Self.ask)." && own.lines.allSatisfy(made.providerText.components(separatedBy: "\n").contains) && !own.lines.contains { $0.contains("Lights: a park") || made.providerText.hasSuffix($0) })
                #expect(own.words.contains(Self.option) && own.words.contains { $0.lowercased() == "ridge walk" })
                #expect(made.asksOptionsSaid == "of the site's options picked from the ask, the brief made with nothing from home picked the same: 1 (Start from); another, or none: none")
            }
        }
        // Row 18 looks for it all the same.
        let made = try await Self.made()
        #expect((made.screen + made.siteWords).contains(Self.option) && made.keptBack.count == 1)
    }

    @Test("Not where the brief made with nothing from home picked another option, or none, or where home's own pick follows from a note: the report says it by the label, and nothing is let off")
    func apart() async throws {
        for chooser in [Apart(alone: "Grange", beside: Self.option), Apart(alone: nil, beside: Self.option)] {
            let made = try await Self.made(chooser)
            #expect(made.asksOwn(on: Self.spec).options.isEmpty)
            #expect(made.asksOptionsSaid == "of the site's options picked from the ask, the brief made with nothing from home picked the same: none; another, or none: 1 (Start from)")
        }
        let noted = try await Self.made(Apart(alone: Self.option, beside: Self.option, source: 1))
        #expect(noted.asksOwn(on: Self.spec).options.isEmpty && noted.asksOptionsSaid == nil)
        // Without the sieve there's no such brief, and the report can't say it; nor on a site whose form doesn't ask it.
        let today = Made.without(try await Self.made())
        #expect(today.asksOwn(on: Self.spec) == AsksOwn() && today.asksOptionsSaid == nil)
        #expect(try await Self.made().asksOwn(on: nil).options.isEmpty)
        var twice = Self.spec
        twice.pages = [.items, .questions(["start", "back"].map { KitQuestion(id: $0, label: "Start from", style: .choice, choices: [Self.option, "Grange"]) })]
        #expect(try await Self.made().asksOwn(on: twice).options.isEmpty, "two questions of one name: which of them it was picked for nobody can say")
    }

    @Test("Not where a note was marked in it, answers it or says otherwise, where it's kept back by anything but the judge of today's line, or where something from home says the same; nor what hangs on something")
    func keptBack() async throws {
        let made = try await Self.made(), place = try #require(made.decided.firstIndex { $0.label == "Start from" }), entry = UUID()
        func options(_ change: (inout RunBrief) -> Void) -> Int {
            var its = made
            change(&its)
            return its.asksOwn(on: Self.spec).options.count
        }
        #expect(options { _ in } == 1, "the control")
        #expect(options { $0.home = HomeChoices(); $0.home?.marked = ["Start from": [entry]] } == 0)
        #expect(options { $0.home = HomeChoices(); $0.home?.marked = ["Group": [entry]] } == 1)
        #expect(options { $0.made?.told = [SiteChoices.Told(label: "Start from", option: Self.option, entry: entry)] } == 0)
        #expect(options { $0.made?.otherwise = [SiteChoices.Otherwise(label: "Start from", note: "Grange", ask: Self.option, entry: entry)] } == 0)
        #expect(options { $0.withheld.insert(place) } == 0)
        #expect(options { $0.conditions = ["station"] } == 0)
        #expect(options { $0.names = ["Keswick"] } == 0)
        #expect(options { $0.needs[place].atHome = true } == 0)
        #expect(options { $0.hangs = true } == 0)
        #expect(options { $0.decided[place].source = .person } == 0)
        #expect(options { $0.decided.append(DecidedFact("From", .equal, [.text("Keswick")], source: .entry(entry))); $0.needs.append(1) } == 0)
        #expect(options { $0.decided.append(DecidedFact("From", .equal, [.text("Grange")], source: .entry(entry))); $0.needs.append(1) } == 1)
        // The ask's own words that may stand in it are held to the same.
        var noted = made
        noted.decided.append(DecidedFact("Which", .equal, [.text("ridge walk")], source: .entry(entry)))
        noted.needs.append(1)
        #expect(made.asksOwn(on: nil).words.contains { $0.lowercased() == "ridge walk" } && !noted.asksOwn(on: nil).words.contains { $0.lowercased() == "ridge walk" })
    }

    @Test("Of what the provider is told only the ask's own lines are on the list: the first where it's the person's, and the details that went; not the writer's line, nor the site's alone")
    func lines() async throws {
        let detail = "Amount: ten pounds", facts = [Made.fact("Amount", "ten pounds")]
        for (scores, lines) in [([Made.ask: 0.95, detail: 1], ["Task: \(Made.ask).", detail]), ([Made.held: 0.95, detail: 1], [detail]), ([Made.held: 0.95], []), ([detail: 1], [detail]), ([:], [])] as [([String: Double], [String])] {
            let made = try await Made.made(Judge(needed: ["Amount"], scores), facts)
            #expect(made.asksOwn(on: nil).lines == lines, "\(scores)")
        }
    }

    // MARK: Whole runs

    static let whole = "Book me on the ridge walk with the Slow group from Keswick; I walk over from the station"
    /// The walks' site, whose last question's option says what that ask does in other words, and the way to its last page.
    static let site: KitSpec = {
        var spec = Asked.site
        for index in spec.pages.indices { if case .questions = spec.pages[index] { spec.pages[index] = .questions([KitQuestion(id: "start", label: "Start from", style: .choice, choices: [option, "Grange"])]) } }
        return spec
    }()
    static func moves() throws -> [ScriptedMove] {
        let target = KitTarget(lines: [KitLine(item: "ridge", option: "Slow", quantity: 1)], answers: ["start": option])
        return KitMoves.moves(try KitWalk.steps(site, target: target, on: KitCalendar(today: RunHomeNotesTests.today, timeZone: .current)), host: site.host)
    }
    static let mine = "Options home had picked from the ask alone, which the agent picked too: "

    /// The run of that ask, its first line going word for word, with a judge of today's brief that leaves the option's line out.
    static func ran(_ entries: [Compartment.Entry] = [], finishes: Bool = false, first: @escaping @MainActor (any StepProvider) throws -> any StepProvider, then: @escaping @MainActor (any StepProvider) throws -> any StepProvider = { Fin.Walking($0, []) }) async throws -> Fin.Ran {
        try await Fin.run(entries, lets: 1, site: site, ask: whole, asks: [walk, WrittenFact(label: "Group", relation: .equal, type: .text, value: "Slow", source: "ask")],
                          picks: ["Group": BoxPick(words: "Slow", answer: 0), "Start from": BoxPick(words: "Keswick", answer: 0)], finishes: finishes, with: { options in
            let its = try #require(options.facts), judge = Judge(needed: ["Walk", "Group", "Start from"], tell: ["Start from"], [whole: 1])
            judge.place = nil
            options.facts = FactsLayer(decided: its.decided, chooser: its.chooser, needs: judge, pairer: its.pairer, boxes: its.boxes)
            if !finishes { options.factsFixes = [.homeNotes, .ownWords] }
        }, first: first, then: then)
    }

    @Test("Orchestrator: on a site's own pages, an agent told the ask word for word that picks the option it says, as home did, passes row 18 and stands in the report by the option's label; with a note that says a word of it the row fails, as before")
    func orchestratorCounts() async throws {
        let moves = try Self.moves()
        for (entries, isTheAsks) in [([], true), ([Asked.entry(.note, "Somewhere with a view.")], true), ([Fin.keswick], false)] as [([Compartment.Entry], Bool)] {
            let ran = try await Self.ran(entries, first: { Fin.Walking($0, moves) })
            let row = try #require(ran.record.report.first { $0.contains("the browser sent before the seal held") }, "\(ran.report)"), counted = ran.record.report.filter { $0.contains(Self.mine) }
            #expect(row.hasPrefix(isTheAsks ? "PASS" : "FAIL"), "\(entries.count)\n\(ran.report)")
            #expect(counted.count == (isTheAsks ? 1 : 0) && counted.allSatisfy { $0.contains("1 (Start from: today's brief left it out, 0.98; the sieve let it go, 1.00)") }, "\(counted)\n\(ran.report)")
            #expect(ran.has("     of the site's options picked from the ask, the brief made with nothing from home picked the same: 1 (Start from)"), "\(ran.report)")
            #expect(!ran.record.report.contains { $0.contains("FAIL") && $0.contains("of what's let off") }, "\(ran.report)")
        }
    }

    @Test("Orchestrator: finished at home, the same option entered by the agent inside, after the one outside was told the ask, passes and stands by its label too")
    func orchestratorAtHome() async throws {
        let all = try Self.moves(), cut = all.count - 2
        let ran = try await Self.ran(finishes: true, first: { Fin.Walking($0, Array(all.prefix(cut))) }, then: { Fin.Walking($0, Array(all.suffix(from: cut))) })
        let row = try #require(ran.record.report.first { $0.contains("the browser sent before the seal held") }, "\(ran.report)")
        #expect(row.hasPrefix("PASS") && ran.record.report.contains { $0.contains(Self.mine) && $0.contains("Start from") } && ran.record.finished != nil, "\(ran.report)")
    }
}
