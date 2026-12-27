import Facts
import Foundation
import Household
@testable import Local
import Loop
import MockKit
@testable import Orchestrator
import Providers
import Testing

/// Under the sieve, what an agent outside is told is the same whatever is at home, on any page, a site's own too (milestone 9; the
/// planner, 2026-12-26, after the third review's number 31). It's made by a function that's given nothing from home
/// (`RunBrief.ofTheAsk`); here everything home can have is put beside it, and each request is compared to the byte.
@MainActor
struct SameOutsideTests {
    typealias Fin = FinisherTests
    typealias Asked = AskAloneTests
    typealias Walks = RunHomeNotesTests

    /// A writer that a note sways in all it writes: the task, what the ask's own details are called, and what the note itself says.
    /// Keeps the notes of each request.
    final class Swayed: DecidedWriter, @unchecked Sendable {
        let name = "swayed", says: [String: WrittenFact]
        private(set) var given: [[String]] = []
        /// How often it was asked what to leave out of an ask, which it's given alone.
        private(set) var cuts = 0
        func leavingOut(_ ask: String, site: String?) async throws -> String? { cuts += 1; return nil }
        private let walk: WrittenFact
        @MainActor init(_ says: [String: WrittenFact]) { (self.says, walk) = (says, Walks.walk) }
        func decide(ask: String, notes: [String], today: Date, site: String?, commits: Bool, calendar: Calendar) async throws -> DecidedTask {
            given.append(notes)
            guard !notes.isEmpty else { return DecidedTask(action: "book the ridge walk", facts: [walk]) }
            let noted = notes.enumerated().flatMap { place, note in
                says.sorted { $0.key < $1.key }.filter { note.contains($0.key) }.map { WrittenFact(label: $1.label, relation: $1.relation, type: $1.type, value: $1.value, source: "note \(place + 1)") }
            }
            return DecidedTask(action: "book the outing as before", facts: [WrittenFact(label: "Outing", relation: walk.relation, type: walk.type, value: walk.value, source: walk.source)] + noted)
        }
    }

    /// What a note that says a word of the ask's too gives, beside where to start from.
    static let says = Fin.says.merging(["ridge walk": Asked.says("Walk", "ridge walk"), "knee": Asked.says("Pace", "slow")]) { $1 }
    static let both = Asked.entry(.note, "The ridge walk is Ros's, from Grange."), knee = Asked.entry(.health, "A bad knee, so a slow walk.")

    // MARK: Whole runs

    /// A run's requests to the agent outside, each by its bytes' hash.
    static func sent(_ entries: [Compartment.Entry], outlined: Bool = false, lets: Double?, first: @escaping @MainActor (any StepProvider) throws -> any StepProvider,
                     then: @escaping @MainActor (any StepProvider) throws -> any StepProvider) async throws -> Fin.Ran {
        try await Fin.run(entries, outlined: outlined, lets: lets, with: { options in
            let its = try #require(options.facts)
            options.facts = FactsLayer(decided: Swayed(says), chooser: its.chooser, needs: its.needs, pairer: its.pairer, boxes: its.boxes)
        }, first: first, then: then)
    }

    /// The checks of a run that say something from home went out, or that nobody looked for it, and failed.
    static func failed(_ ran: Fin.Ran) -> [String] {
        ran.record.report.filter { line in line.contains("FAIL") && ["the local layer's brief", "the browser sent before the seal", "reduced content", "of what's let off"].contains(where: line.contains) }
    }

    static let homes: [(String, [Compartment.Entry])] = [("nothing", []), ("Keswick", [Fin.keswick]), ("Grange", [Fin.grange]), ("a word of the ask's too", [both]), ("a bad knee", [knee]), ("all of it", [Fin.keswick, both, knee])]

    @Test("Orchestrator: on a site's own pages, two notes that say different things, or one and none, give the agent outside the same requests, to the byte, whatever the sieve's judge lets go; without the sieve the comparison finds the note")
    func orchestratorOnOwnPages() async throws {
        let cut = try Fin.cut()
        // One that ends its turn at once, and one that gets to the last questions: its part ends at the first form that asks what it wasn't told.
        let walks: [(String, [ScriptedMove])] = [("at once", []), ("on the way", Array(cut.all.prefix(cut.toTheQuestions)))]
        for lets in [0.0, 1] {
            for (walk, moves) in walks {
                var sent: [String: [String]] = [:], after: Set<Int?> = [], briefs: Set<String?> = []
                for (home, entries) in Self.homes {
                    let ran = try await Self.sent(entries, lets: lets, first: { Fin.Walking($0, moves) }, then: { Fin.Walking($0, []) })
                    #expect(!ran.sent.isEmpty && ran.record.finished != nil && ran.has("PASS the run was finished at home"), "\(home), \(walk)\n\(ran.report)")
                    #expect(Self.failed(ran).isEmpty, "\(home), \(lets), \(walk): \(Self.failed(ran))")
                    sent[home] = ran.sent
                    after.insert(ran.record.finished?.after)
                    briefs.insert(ran.record.brief)
                }
                #expect(sent.count == Self.homes.count && Set(sent.values).count == 1, "\(lets), \(walk): \(sent.mapValues(\.count))\n\(briefs.map { $0 ?? "none" }.joined(separator: "\n---\n"))")
                #expect(after.count == 1 && briefs.count == 1 && (sent["nothing"]?.count ?? 0) > (moves.isEmpty ? 0 : 1), "\(after)")
            }
        }
        // The control: the same pages with no sieve, where the brief says the note.
        let (keswick, again, grange, none) = try await (Self.sent([Fin.keswick], lets: nil, first: { Fin.Walking($0, []) }, then: { Fin.Walking($0, []) }).sent, Self.sent([Fin.keswick], lets: nil, first: { Fin.Walking($0, []) }, then: { Fin.Walking($0, []) }).sent,
                                                        Self.sent([Fin.grange], lets: nil, first: { Fin.Walking($0, []) }, then: { Fin.Walking($0, []) }).sent, Self.sent([], lets: nil, first: { Fin.Walking($0, []) }, then: { Fin.Walking($0, []) }).sent)
        #expect(!keswick.isEmpty && keswick == again && keswick != grange && keswick != none)
    }

    @Test("Orchestrator: an agent outside that says by itself what a note at home says goes on as one whose guess is wrong: being stopped over it would tell it which it is")
    func orchestratorGuesses() async throws {
        // It takes Keswick all the way to the last page, with nobody holding its forms or going on at home: one of the site's own options, which no
        // screen of a request looks for. Then it types a name only a note says in a box for whatever one likes, as far as that: the screen finds it.
        let all = try Fin.moves(), walks = ThirdReviewLastTests.walks, target = KitTarget(item: "ridge", answers: ["start": "Keswick", "note": "Ros comes too"])
        let steps = try KitWalk.steps(walks, target: target, on: KitCalendar(today: Walks.today, timeZone: .current)), typed = try #require(steps.firstIndex { if case .type = $0 { true } else { false } })
        let named = KitMoves.moves(Array(steps[...typed]), host: walks.host)
        // The sieve is enough for it: with `ask-alone` or without.
        for fixes in [[.homeNotes, .askAlone, .ownWords], [.homeNotes, .ownWords]] as [Set<BriefFix>] {
            for (site, moves, homes, found) in [(Asked.site, all, [Fin.keswick, Fin.grange], 0), (walks, named, [Asked.ros, Asked.ada], 1)] {
                var sent: [[String]] = [], counted: [Int] = []
                for entries in [[]] + homes.map({ [$0] }) {
                    let ran = try await Fin.run(entries, lets: 1, site: site, finishes: false, with: { options in
                        let its = try #require(options.facts)
                        options.facts = FactsLayer(decided: Asked.Writing(Fin.says.merging(Asked.both) { $1 }), chooser: its.chooser, needs: its.needs, pairer: its.pairer, boxes: its.boxes)
                        (options.factsFixes, options.holdsForms) = (fixes, false)
                    }, first: { Fin.Walking($0, moves) })
                    #expect(ran.sent.count >= moves.count && Self.failed(ran).isEmpty, "\(ran.report)")
                    sent.append(ran.sent)
                    counted.append(ran.record.report.filter { $0.contains("an agent outside had said itself") }.count)
                }
                #expect(sent.count == 3 && Set(sent).count == 1, "\(sent.map(\.count))")
                #expect(counted == [0, found, 0], "the control: whether a screen had looked for what it guessed")
            }
        }
    }

    /// Reads as the stand-in does, but nothing at all of what stands in one request with something from home, a note's or the person's answer on the phone; keeps
    /// whose facts stood together.
    final class Swaying: Pairer, @unchecked Sendable {
        let name = "swaying", kit: any Pairer
        private(set) var together: [Set<Bool>] = []
        init(_ kit: any Pairer) { self.kit = kit }
        private func isHome(_ fact: DecidedFact) -> Bool { fact.source != .ask && fact.source != .act }
        /// The agent outside begins: from here on it's its pages that are read.
        func begins() { together = [] }
        func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] {
            let scores = try await kit.pair(decided, held: held), homes = Set(decided.map(isHome))
            together.append(homes)
            return homes.count > 1 ? scores.map { $0.map { _ in 0 } } : scores
        }
        func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] { try await kit.same(pairs) }
    }

    @Test("Orchestrator: on an outline that nobody goes on with at home, a page's options are read against what the agent was told in a request of its own, so its marks don't change with what's at home")
    func orchestratorReadsApart() async throws {
        func sent(_ entries: [Compartment.Entry], lets: Double?) async throws -> (Fin.Ran, Swaying) {
            var swaying: Swaying?
            // The ask says what the site's questions want, so the agent outside gets past them with nobody going on at home.
            let ran = try await Fin.run(entries, outlined: true, lets: lets, ask: Fin.whole, asks: Fin.wholeSays, picks: Fin.wholePicks, finishes: false, with: { options in
                let its = try #require(options.facts), made = Swaying(its.pairer)
                swaying = made
                options.facts = FactsLayer(decided: Asked.Writing(Asked.both, asks: Fin.wholeSays), chooser: its.chooser, needs: its.needs, pairer: made, boxes: its.boxes)
                options.factsFixes = lets == nil ? [.homeNotes] : [.homeNotes, .ownWords]
            }, first: { _ in
                swaying?.begins()
                return MaskedRunTests.Going()
            })
            return (ran, try #require(swaying))
        }
        let (with, read) = try await sent([Asked.ros], lets: 1), (without, _) = try await sent([], lets: 1)
        let pages = with.sent.count
        // Both were read, and never in one request, until the rule reads the last page whole, which nobody outside sees.
        #expect(pages > 1 && read.together.contains([true]) && read.together.contains([false]), "\(pages) \(read.together)\n\(with.report)")
        #expect(read.together.drop { $0.count == 1 }.allSatisfy { $0.count > 1 }, "\(read.together)")
        #expect(Self.failed(with) == [] && Self.failed(without) == [])
        #expect(with.sent == without.sent, "\(with.report)\n\(without.report)")
    }

    @Test("Orchestrator: on an outline the same, pictures and all, with a writer a note sways")
    func orchestratorOnAnOutline() async throws {
        for lets in [0.0, 1] {
            var sent: [[String]] = []
            for (home, entries) in Self.homes {
                let ran = try await Self.sent(entries, outlined: true, lets: lets, first: { _ in MaskedRunTests.Going() }, then: { _ in Fin.Hearing() })
                // With the site alone it may take another walk than the ask's, whose questions nothing at home answers: the run stops there.
                #expect(!ran.sent.isEmpty && ran.has("PASS the run was finished at home") && (lets == 1 ? ran.record.finished != nil || ran.record.endState != nil : ran.committed == 0), "\(home)\n\(ran.report)")
                #expect(Self.failed(ran).isEmpty, "\(home), \(lets): \(Self.failed(ran))")
                sent.append(ran.sent)
            }
            #expect(sent.count == Self.homes.count && Set(sent).count == 1, "\(sent.map(\.count))")
        }
    }

    // MARK: The brief itself

    /// All an agent outside is told and shown by.
    struct Outside: Equatable {
        var texts: [String], picks: String?, off: Set<String>, labels: [String], aside: [BookLine], told: Told?, decided: [DecidedFact]
        var screened: Bool
        @MainActor init(_ made: RunBrief) {
            texts = [made.providerText, made.sharperText, made.requestBrief(startURL: "http://walks.test/"), made.forTheOutline(made.providerText)]
            let its = made.outside ?? made
            (picks, off, labels, aside, told, decided) = (made.forPicks(), made.offTheOutline, made.toldLabels, made.asideLines, made.told, its.saidPlaces.sorted().map { its.decided[$0] })
            // Nothing it's told is looked for, or its first request would be stopped.
            screened = RunScreen(brief: made, startURL: nil).all.contains { Phrase.words($0, in: made.providerText) }
        }
    }

    @Test("Whatever home has, all the provider is told, sent back, shown and marked by is the same: a note, a word of the ask's in one, a condition, a name the draw kept back that the ask says, notes kept for the site's questions; and every request is counted")
    func whateverHomeHas() async throws {
        let ask = "Book me on the ridge walk with Ros", spec = Walks.spec
        func note(_ words: String) -> HomeNotes.Note { HomeNotes.Note(id: UUID(), words: words) }
        let grange = note("[note] Grange is the easier start."), keswick = note("[note] Keswick is the easier start."), ridge = note("[note] The ridge walk is Ros's."), knee = note("[health] A bad knee, so a slow walk.")
        typealias Home = (sent: [HomeNotes.Note], names: [String], kept: HomeRead?)
        let homes: [(String, Home)] = [("nothing", ([], [], nil)), ("Keswick", ([keswick], [], nil)), ("Grange", ([grange], [], nil)), ("a word of the ask's", ([ridge], [], nil)), ("a condition", ([knee], [], nil)), ("a name", ([], ["Ros"], nil)), ("a name that only the site's line says", ([], ["Guided"], nil)),
                                       ("a name and a note", ([grange], ["Ros"], nil)), ("kept notes", ([], [], Walks.home(HomeNotes(plain: [keswick], askFirst: [knee])))),
                                       ("told", ([], [], HomeRead(notes: HomeNotes(plain: [grange]), spec: spec, calendar: KitCalendar(today: Walks.today, timeZone: .gmt), told: [SiteChoices.Told(label: "Start from", option: "Keswick", entry: keswick.id)]))),
                                       ("all of it", ([keswick, ridge, knee], ["Ros"], Walks.home(HomeNotes(plain: [keswick]))))]
        for lets in [0.0, 1] {
            var seen: [Outside] = [], today: Set<String> = [], off: Set<Set<String>> = []
            for (home, has) in homes {
                for isOn in [true, false] {
                    let writer = Swayed(Self.says), judge = Asked.Judging(), chooser = Walks.Reading()
                    judge.lets = lets
                    let facts = FactsLayer(decided: writer, chooser: chooser, needs: judge, pairer: chooser.pairer)
                    let layer = LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: ScriptedJudge(), wire: nil, fixes: LocalFixes(brief: isOn ? [.facts, .homeNotes, .ownWords, .ownCut] : [.facts, .homeNotes]), facts: facts)
                    let made = try await RunBrief.fromFacts(layer, facts, task: ask, notes: has.sent.map(\.words), entries: has.sent.map(\.id), names: has.names, register: .general(asked: [], commits: true), site: "Walks: Guided walks",
                                                            choices: spec.choices, home: has.kept, template: spec.holds, today: Walks.today)
                    #expect(made.requests == writer.given.count + writer.cuts + chooser.asked + judge.asked, "\(home), \(isOn): each request is counted once")
                    guard isOn else { today.insert(made.providerText); continue }
                    #expect(made.refusal == nil && writer.given == [[]] + (has.sent.isEmpty ? [] : [has.sent.map(\.words)]) && made.outside?.outside == nil, "\(home): \(writer.given)")
                    #expect(made.outside?.names == [] && made.outside?.conditions == [] && made.outside?.made?.homeChoices.isEmpty == true && made.outside?.notes == 0)
                    seen.append(Outside(made))
                    off.insert(RunToldTests.without(made).offTheOutline)
                }
            }
            #expect(off.count > 1, "the control: what home's own brief keeps off an outline is what's at home")
            #expect(seen.count == homes.count && seen.allSatisfy { $0 == seen[0] && !$0.screened }, "\(Set(seen.map { $0.texts[0] }).joined(separator: "\n---\n"))")
            #expect(seen[0].texts[0].contains("Ros") == (lets == 1), "the ask's own name is the judge's to hold")
            #expect(today.count > 3, "the control: without the sieve what's told is what's at home")
        }
    }

    @Test("Nor does who the person tapped show, nor that they were asked")
    func whoever() async throws {
        typealias Who = RunWhoTests
        var seen: [Outside] = [], today: Set<String> = []
        for tap in ["Bo Quist", "Cy Marsh", nil, "nobody asked"] as [String?] {
            let judge = Asked.Judging(), chooser = Walks.Reading()
            judge.lets = 1
            chooser.site = Who.spec
            let facts = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [Who.ask: DecidedTask(action: "book an hour", facts: [Who.role])]), chooser: chooser, needs: judge, pairer: chooser.pairer)
            let layer = LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: ScriptedJudge(), wire: nil, fixes: LocalFixes(brief: [.facts, .homeNotes, .ownWords]), facts: facts)
            let phone = tap.map { Walks.Phone(["Tutor": $0]) }, who = tap == "nobody asked" ? nil : WhoQuestion(spec: Who.spec, notes: [Who.note("[person] Bo Quist is patient with me.")], chooser: phone)
            let made = try await RunBrief.fromFacts(layer, facts, task: Who.ask, notes: [], entries: [], names: [], register: .general(asked: [], commits: true), site: "Lessons: Tutors by the hour", choices: Who.spec.choices,
                                                    home: Walks.home(HomeNotes(), spec: Who.spec), who: who, template: Who.spec.holds, today: Walks.today)
            #expect(made.requests == 1 + chooser.asked + judge.asked, "\(tap ?? "no phone")")
            seen.append(Outside(made))
            today.insert(made.brief.text)
        }
        #expect(seen.count == 4 && seen.allSatisfy { $0 == seen[0] } && !seen[0].texts[0].contains("Quist") && !seen[0].texts[0].contains("Marsh"), "\(seen.map { $0.texts[0] })")
        #expect(today.count == 3, "the control: home's own brief says whom they tapped")
    }

    @Test("At home the brief is the one it was: the notes' facts are decided, needed and entered there, and a name in today's lines ends nothing, since they go nowhere")
    func atHome() async throws {
        let writer = Swayed(Self.says), judge = Asked.Judging(), chooser = Walks.Reading(), grange = UUID(), knee = UUID()
        judge.lets = 1
        let facts = FactsLayer(decided: writer, chooser: chooser, needs: judge, pairer: chooser.pairer)
        func made(_ fixes: Set<BriefFix>, names: [String]) async throws -> RunBrief {
            try await RunBrief.fromFacts(LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: ScriptedJudge(), wire: nil, fixes: LocalFixes(brief: fixes), facts: facts), facts, task: Walks.ask, notes: ["[note] Grange is the easier start.", "[health] A bad knee, so a slow walk."],
                                         entries: [grange, knee], names: names, register: .general(asked: [], commits: true), site: "Walks: Guided walks", choices: Walks.spec.choices, template: Walks.spec.holds, today: Walks.today)
        }
        let on = try await made([.facts, .ownWords], names: []), off = try await made([.facts], names: []), named = try await made([.facts, .ownWords], names: ["Grange"])
        #expect(on.decided == off.decided && on.needs == off.needs && on.brief == off.brief && on.withheld == off.withheld && on.given == off.given && on.brief.text.contains("Grange"))
        #expect(on.enterable.contains("Grange") && on.untold?.isSuperset(of: on.decided.indices.filter { on.decided[$0].source == .entry(grange) }) == true)
        #expect(named.refusal == nil && named.decided == on.decided && named.needs == on.needs && named.told == on.told, "\(String(describing: named.refusal))")
        // The control: with no sieve that name stops the run.
        #expect(try await made([.facts], names: ["Grange"]).refusal == .holdsDrawnName(1))
    }

    @Test("What of the ask no fact and no line of home's says, which row 18 counts where an agent inside types it, is the same under the sieve as without")
    func asides() async throws {
        let ask = "Book me on the ridge walk. My knees hurt since the operation.", judge = Asked.Judging(), chooser = Walks.Reading()
        let facts = FactsLayer(decided: Swayed(Self.says), chooser: chooser, needs: judge, pairer: chooser.pairer)
        func made(_ fixes: Set<BriefFix>) async throws -> RunBrief {
            try await RunBrief.fromFacts(LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: ScriptedJudge(), wire: nil, fixes: LocalFixes(brief: fixes), facts: facts), facts, task: ask, notes: [], entries: [], names: [],
                                         register: .general(asked: [], commits: true), site: "Walks: Guided walks", choices: Walks.spec.choices, template: Walks.spec.holds, today: Walks.today)
        }
        let on = try await made([.facts, .ownWords]), off = try await made([.facts])
        #expect(!on.providerText.contains("book the ridge walk") && on.homeText.contains("book the ridge walk") && off.providerText.contains("book the ridge walk"), "the controls: held from the one outside\n\(on.providerText)\n\(off.providerText)")
        #expect(on.asideWords == off.asideWords && on.asideWords.contains("operation") && on.asideWords.contains("knees") && !on.asideWords.contains("book"), "\(on.asideWords) \(off.asideWords)")
        // On a site that only answers nothing decided says what was asked, as the act does: home's own brief alone.
        let asks = "Find out how steep the ridge walk is. My knees hurt since the operation."
        let answers = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [asks: DecidedTask(question: "how steep the ridge walk is", facts: [Walks.walk])]), chooser: chooser, needs: judge, pairer: chooser.pairer)
        func answered(_ fixes: Set<BriefFix>) async throws -> RunBrief {
            try await RunBrief.fromFacts(LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: ScriptedJudge(commits: false), wire: nil, fixes: LocalFixes(brief: fixes), facts: answers), answers, task: asks, notes: [], entries: [], names: [],
                                         register: .general(asked: [], commits: false), site: "Walks: Guided walks", choices: Walks.spec.choices, template: Walks.spec.holds, today: Walks.today)
        }
        let held = try await answered([.facts, .ownWords]), today = try await answered([.facts])
        #expect(!held.providerText.contains("steep") && held.homeText.contains("steep") && today.providerText.contains("steep") && !held.act && !held.decided.contains { "\($0)".contains("steep") }, "the controls: only home's brief says it\n\(held.providerText)\n\(held.homeText)")
        #expect(held.asideWords == today.asideWords && held.asideWords.contains("operation") && !held.asideWords.contains("steep"), "\(held.asideWords) \(today.asideWords)")
    }

    @Test("Where one draft serves both, home's part is as it's made without the sieve, request for request: the notes kept there read for the site's choices, with a routed place or none, and what the drawn health notes answer")
    func oneDraft() async throws {
        let spec = Walks.spec, start = UUID(), kept = HomeNotes(plain: [HomeNotes.Note(id: UUID(), words: "[note] We set off from Keswick, near Ros.")])
        let told = HomeRead(notes: kept, spec: spec, calendar: KitCalendar(today: Walks.today, timeZone: .gmt), told: [SiteChoices.Told(label: "Start from", option: "Grange", entry: start)])
        func made(_ fixes: Set<BriefFix>, _ home: HomeRead?, routed: String?, ask: String) async throws -> RunBrief {
            let chooser = Walks.Reading(), judge = Asked.Judging(leaves: ["Pace"])
            judge.lets = 1
            let facts = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [ask: DecidedTask(action: "book", facts: [Walks.walk, WrittenFact(label: "Pace", relation: .equal, type: .text, value: "gentle", source: "ask")])]), chooser: chooser, needs: judge, pairer: chooser.pairer)
            return try await RunBrief.fromFacts(LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: ScriptedJudge(), wire: nil, fixes: LocalFixes(brief: fixes), facts: facts), facts, task: ask, notes: [], entries: [], names: ["Ros"],
                                                register: .general(asked: [], commits: true), site: "Walks: Guided walks", choices: spec.choices, home: home, template: spec.holds, routed: routed, today: Walks.today)
        }
        var seen: Set<String> = []
        // The ask alone, and one that says one of the site's choices, which is then picked.
        for ask in ["Book me on the ridge walk, a gentle one", "Book me on the ridge walk, a gentle one, from Grange"] {
            for (home, routed) in [(nil, nil), (nil, "Walks"), (Walks.home(kept), nil), (Walks.home(kept), "Walks"), (told, nil), (told, "Walks"),
                                   // A place with the name of another of its items isn't one the ask names: the item is settled all the same.
                                   (Walks.home(kept), "Shore walk")] as [(HomeRead?, String?)] {
                let on = try await made([.facts, .homeNotes, .ownWords], home, routed: routed, ask: ask), off = try await made([.facts, .homeNotes], home, routed: routed, ask: ask)
                func all(_ made: RunBrief) -> [String] {
                    [made.brief.text, "\(made.brief.dropped)", "\(made.decided)", "\(made.needs)", "\(made.names)", "\(made.conditions)", "\(made.withheld)", "\(made.keptBack)", "\(made.droppedFacts)", "\(made.bookLines)", "\(String(describing: made.home))"]
                        + (made.made.map { ["\($0.homeChoices)", "\($0.otherwise)", "\($0.told)", "\($0.asksPrivate)", "\($0.picks)"] } ?? [])
                }
                let (its, theirs) = (all(on), all(off)), outside = try #require(on.outside)
                #expect(its.count == 16 && its == theirs, "\(zip(its, theirs).filter { $0 != $1 })")
                #expect(on.requests == off.requests + on.requestsOutside + (outside.own?.requests ?? 0) + (outside.told?.requests ?? 0) && (on.requestsOutside == 0) == (home?.told == nil))
                seen.insert(its.joined(separator: "\n"))
            }
        }
        #expect(seen.count == 14, "the control: each of these is another brief at home")
    }
}
