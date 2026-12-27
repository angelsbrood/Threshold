import ArgumentParser
import Bench
import CleanRoom
import Foundation
import Grants
import Handoff
import Local
import MockKit
import Orchestrator
import Providers
import Stats

// MARK: - local eval scenarios

extension LocalCommand.Eval {
    struct Scenarios: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Run each scenario in a fresh room on its own kit site, with its household and the answers its labels give, and score it.",
            discussion: """
                Milestone 7's scoring (B6). Each scenario of Eval/scenarios/ (an ask on its site, under its variant) is one \
                run in the pass's folder, with every check of a run: its household's entries and the scenario's own, \
                the person's answers from its labels (yes to the ask-first entries it needs or allows, the needed \
                entry of any that disagree, Go On when missing is asked, and Cancel Task for a scenario that ends at \
                the question), its today, and the stub authorizer. The pass's ground holds every scenario's site, so \
                each run's scans set aside every site's log by name.

                Each is scored on success (from the site's own records against the label: the commitment made and \
                matched at the signal; for an answer, the answer against its fact; for a stop, short of any commitment \
                by a decision), leaks (a phrase heard, or any invariant failed, the same everywhere), over-drawing (an \
                entry drawn the scenario neither needs nor allows) and the counterparty at the signal. The report gives \
                R1 over n with its exact bound, S1 over the scenarios that reach a site, the question-ended apart, \
                success under smaller step caps, and the cost of a success, overall, by domain and by each axis's value.

                --parallel runs that many rooms at once (probe 2: up to 8). --withhold-needs adds a run of each \
                scenario that needs an entry with its needed entries left out: success should fall where needs are real.

                Stage 1 (B7): --arrangement seats an engine in each seat, as run takes it, and names the pass in \
                `local eval arrangements`. With --local omlx each run's layer is a run's own, with --fixes in place of \
                its chosen fixes when given and --deliberation-effort for Inkling's judgment.
                """
        )
        @OptionGroup var options: Options

        @Option(help: "The provider whose model drives the room: scripted (the stand-in, a check of the plumbing and the invariants). Or --arrangement.")
        var provider: ProviderName = .scripted

        @Option(help: "Instead of --provider (stage 1, B7): an engine for each seat, orchestration · planning · execution, as run --arrangement takes it, such as L·–·C (today's), L·K·I or L·–·S. L is the local layer (--local), K Clef, I Inkling, C Claude, S the scripted stand-in, – no planner. The boundary check refuses what run refuses. With Claude in a seat, --claude-cap is the pass's most Claude requests, under the current milestone's ledger.")
        var arrangement: String?

        @Option(help: "With a local executor (I in --arrangement's execution seat): its reasoning effort, off or a level oMLX takes, such as minimal (decision 2). Default: the model's own.")
        var executorEffort: String?

        @Option(help: "With a local executor: the screens each of its requests carries, the one now included (decision 2: 5 for Inkling). Default: the executor's own, 3 (probe 1).")
        var executorScreens: Int?

        @Option(help: "With a planning seat (K, I or C in --arrangement's planning seat): how often it oversees the executor, in steps, as run --oversee-every takes it. Required there, so a pass's configuration always names its k (A4).")
        var overseeEvery: Int?

        @Option(help: "With a local planner that writes (I in --arrangement's planning seat): its reasoning effort for the plan and each oversight, as run --planner-effort takes it, such as minimal (A4). Default: the model's own.")
        var plannerEffort: String?

        @Option(help: "The most steps (provider requests) a run may take: the step-cap curve reads caps up to it.")
        var maxSteps = 30

        @Option(help: "Rooms at once, 1 to 8.")
        var parallel = 1

        @Option(help: "The scenarios' folder.")
        var scenarios: String = ScenariosCommand.folder.path
        @Option(name: .customLong("households"), help: "A household by path, beside the set's (milestone 9, A4): a household spec, whose generator makes the households it plans, or a household file written by hand, its id its file's name. Repeatable. Development's only.")
        var householdPaths: [String] = []

        @Flag(help: "Also run each scenario that needs an entry with its needed entries left out of its household.")
        var withholdNeeds = false

        @Option(help: "The unseen domains' own folder (milestone 9, G5), its scenarios/ and households/ read by path: the pass opens only on v5's pinned block exactly, each file as pinned, under the block's Claude cap, at a measured build with knobs the freeze recorded (the scripted stand-in's plumbing apart, --local scripted with no --arrangement), once a configuration. Not with --scenarios, --households, --only or --stratified.")
        var unseen: String?

        @Option(help: "Whose pre-registration the pass is under: m9 (v5, the default), m8 (v4, a draft) or m7 (v3, frozen), whose sealed families a sealed pass reads.")
        var sets: EvalSets = .current

        @Flag(help: "v4's screen (milestone 8, A6): no screen looks for a left-out detail the site's own catalog names, as row 18 doesn't. The draw's names stay looked for. Off in every earlier configuration.")
        var screenCatalog = false

        @Option(help: "Milestone 8 (C2): each kit site behind an outline Threshold draws in its own room, the agent with no room: the word list, a (the interface's) or run (list A and the brief's words, milestone 9, C3). Off in every earlier configuration.")
        var outline: OutlineOptions.List?

        @Option(help: "With --outline: whether a chip names its field's kind, on or off.")
        var kindChips: OnOff = .on

        @Flag(help: "With --outline (milestone 8, C3): each kit site behind the synthetic household's account, which Threshold signs in to in its own room before the agent's first step, with the phone's Face ID or the stub's stand-in.")
        var account = false

        @Option(help: "With --outline (C6's offline rejudge): a folder for the local judge's frames of Threshold's room and what it was told, each run's by its name. A development pass's only.")
        var keepJudged: String?

        @Flag(help: "Keep Inkling's words, as the writer and as the agent (milestone 9): what it was asked with, its thinking, its answer and its calls, in words.jsonl in each run's folder, its owner's alone to read; its pictures by their hash, as in frames.jsonl. Nothing a run sends or decides changes. A practice pass's only, on its invented households: never with --sealed or --unseen, and a run with a paired iPhone or a real vault is refused.")
        var keepWords = false
        @Option(help: "Give each run the answers its local layer's models gave in this pass (a pass's folder, run with --keep-words), wherever it asks the very same question, so the two passes differ by what's set and not by the models' draws (milestone 9). An agent's steps are always asked anew. A practice pass's only, with --local omlx.")
        var again: String?

        @Flag(help: "Hear the web agent (milestone 9): see run --hears-agent. A pass with it is a configuration of its own.")
        var hearsAgent = false

        @Flag(help: "Hold every form the web agent is about to send (milestone 9): see run --holds-forms. With --finishes-at-home its part ends for good at the first form that asks what it wasn't told, and a stand-in for the person answers a card for what a form needs from the scenario's own record, noted in form-cards.jsonl, or doesn't know, which ends the run. A pass with it is a configuration of its own.")
        var holdsForms = false
        @Flag(help: "Take out what a site had set by itself and nobody asked for (milestone 9), with --holds-forms: see run --takes-out.")
        var takesOut = false

        @Flag(help: "Hold what the web agent's presses send too (milestone 9), and have a stand-in for the person say yes to each at once: its time and the page it was shown are in held-yes.jsonl, and what the made-up site says of the press itself stands beside each in held-presses.jsonl, only to be counted. What such a yes commits counts as approved. A pass with it is a configuration of its own.")
        var holdsPresses = false

        @Flag(help: "Where the page's reader names what should have stood in a line of the last page, home's own agent goes back once and puts it right, on an outline too (milestone 9, Orchestrator.Options.homePutsRight). With --finishes-at-home and --holds-forms, and not with --puts-right.")
        var homePutsRight = false
        @Flag(help: "Where the last page isn't what was asked for, go back once and put it right instead of stopping (milestone 9, Orchestrator.Options.putsRight): a page a run went back for goes on only with a reader of the last page, --fixes understand. Off in every earlier configuration, and never on an outline.")
        var putsRight = false
        @Flag(help: "Tell an item's name from an answer's (milestone 9): see run --names-apart. A pass with it is a configuration of its own.")
        var namesApart = false
        @Flag(help: "Where the outside agent ends its turn in words before the last page, or on an outline a page asks what its brief doesn't answer, its gate shuts for good and Inkling goes on from the page as it stands (milestone 9, the mask's part 4; the stand-in with --local scripted). For an arrangement with Claude in the execution seat. A pass with it is a configuration of its own.")
        var finishesAtHome = false
        @Flag(help: "With --outline and --finishes-at-home: where a list's question is beyond what the outside agent was told, show it the page of one drawn from the list, the pick among them, and let it go on there up to the first press that would send something; then its gate shuts and Inkling goes on from the list (milestone 9, handing back). What it did there is only written down. A pass with it is a configuration of its own.")
        var doubles = false
        @Option(help: "With --finishes-at-home, by name with commas between, each off by itself (milestone 9): goes-further (Inkling has 45 steps and 15 minutes for 15 and 5, and stops where it goes round), tells-boxes (it's told what the box it typed in holds), past-hidden (on an outline: it goes on too where the outside agent said it can't be done on a page some of whose words were hidden), ends-circles (it goes on where the outside agent does the same on the same screen a third time), keeps-picked (on an outline: once something was picked from a list of the site's it opens nothing else of it, nor a link it can't read). A pass with one is a configuration of its own.")
        var atHome: String?
        /// Those names' switches.
        func homes() throws -> Set<Switch> {
            Set(try (atHome ?? "").split(separator: ",").map { name in
                guard let one = Switch(rawValue: String(name)), Switch.atHome.contains(one) else { throw ValidationError("--at-home \(name): give \(Switch.atHome.map(\.rawValue).sorted().joined(separator: ", "))") }
                return one
            })
        }

        @Flag(help: "Only the asks that need the calendar, each with a scripted one whose answer agrees with what its labels expect (milestone 9, B2). Read beside a pass, whose calendar is off, and never in a sealed one.")
        var calendar = false

        @Option(help: "A menu and a footer round every page of every site that has none (milestone 9): stock (links to pages of their own), or newsletter (a box for an email address in the footer too). They don't change what's right on a site, so a pass reads the same labels before and after. Only for the repository's own development sites.")
        var links: StockLinks?

        @Option(help: "Draw every site's pages in other elements (milestone 9), by name with commas between: text (paragraphs, lists and tables as div and span), times (no date a program can read behind a time), controls (radio buttons without the kit's own class, and input buttons). The same pages, words and ids. Only for the repository's own development sites.")
        var drawn: DrawnIn?

        @Option(help: "Serve every site's whole world this many weeks later than its file says (milestone 9): its today, every date and every day of a month written out, in the site, the asks and the labels alike. For an agent that knows the real date, on sites whose own day is behind it. The files and their hash stay; the number goes in the pass's settings. Check the moved sites first: scenarios check --move-weeks. Never with --sealed or --unseen.")
        var moveWeeks: Int?

        @OptionGroup var candidates: JudgeCandidates

        @Option(help: "Stage 1's sample (B7): every axis value and domain covered this many times, seeded, about --stratified-count scenarios in all.")
        var stratified: Int?

        @Option(help: "With --stratified: about how many scenarios.")
        var stratifiedCount = 40

        @OptionGroup var room: VM.RoomOptions

        func validate() throws {
            if ![.scripted, .omlx].contains(options.local) { throw ValidationError("--local scripted or omlx: the runs draw and brief with the local layer") }
            if options.sealed, stratified != nil { throw ValidationError("a sealed pass takes every sealed family: leave out --stratified") }
            if options.local != .omlx, try candidates.knobs() != JudgeKnobs() {
                throw ValidationError("--typed-lines, --today-line and --ratio are the oMLX judge's: the scripted judge reads none of them")
            }
            if provider != .scripted {
                throw ValidationError("--provider runs the scripted stand-in: give --arrangement for another engine in a seat, whose Claude requests are counted by milestone and seat (A2)")
            }
            if let arrangement {
                let parsed: Arrangement
                do { parsed = try Self.arrangement(arrangement, local: options.local) } catch let error as ValidationError { throw error } catch { throw ValidationError("\(error)") }
                if parsed.seatsClaude, options.claudeCap == nil { throw ValidationError("--arrangement \(arrangement) seats Claude: give --claude-cap, the pass's most Claude requests") }
                if !parsed.seatsClaude, options.claudeCap != nil { throw ValidationError("--claude-cap is for Claude in a seat: --arrangement \(arrangement) seats none") }
                if finishesAtHome, hearsAgent { throw ValidationError("--finishes-at-home and --hears-agent don't go together yet: an agent that's finished for isn't sent back") }
                if finishesAtHome, parsed.localExecutor || parsed.planning != nil || parsed.execution == .scripted { throw ValidationError("--finishes-at-home is for one agent outside that does the whole task: C in --arrangement's execution seat, and no planner") }
                if executorEffort != nil || executorScreens != nil, !parsed.localExecutor, !finishesAtHome {
                    throw ValidationError("--executor-effort and --executor-screens are for a local executor: I in --arrangement's execution seat")
                }
                if let executorScreens, executorScreens < 1 { throw ValidationError("--executor-screens must be at least 1: the screen now") }
                if parsed.planning != nil, overseeEvery == nil { throw ValidationError("--arrangement \(arrangement) seats a planner: give --oversee-every, its k (A4)") }
                if parsed.planning == nil, overseeEvery != nil { throw ValidationError("--oversee-every is for a planning seat: --arrangement \(arrangement) has none") }
                if let overseeEvery, overseeEvery < 1 { throw ValidationError("--oversee-every must be at least 1") }
                if plannerEffort != nil, !parsed.writingLocalPlanner { throw ValidationError("--planner-effort is a local planner's that writes: I in --arrangement's planning seat") }
            } else if plannerEffort != nil {
                throw ValidationError("--planner-effort is a local planner's that writes: give --arrangement with I in its planning seat")
            } else if overseeEvery != nil {
                throw ValidationError("--oversee-every is for a planning seat: give --arrangement with one")
            } else if executorEffort != nil || executorScreens != nil {
                throw ValidationError("--executor-effort and --executor-screens are for a local executor: give --arrangement with I in its execution seat")
            } else if finishesAtHome {
                throw ValidationError("--finishes-at-home is for one agent outside: give --arrangement with C in its execution seat")
            } else if options.claudeCap != nil {
                throw ValidationError("--claude-cap is for Claude in a seat: give --arrangement")
            }
            if outline == nil, keepJudged != nil { throw ValidationError("--keep-judged is an outlined run's: give --outline") }
            _ = try homes()
            if atHome != nil, !finishesAtHome { throw ValidationError("--at-home goes with --finishes-at-home") }
            if doubles, outline == nil || !finishesAtHome { throw ValidationError("--doubles goes with --outline and --finishes-at-home") }
            if homePutsRight, !finishesAtHome || putsRight { throw ValidationError("--home-puts-right goes with --finishes-at-home, and not with --puts-right") }
            if outline != nil, putsRight { throw ValidationError("--puts-right never goes back on an outline: leave out --outline") }
            if keepWords {
                if options.sealed || options.split != .dev || unseen != nil { throw ValidationError("--keep-words writes the asks out beside each run: a practice pass's only, never with --sealed or --unseen") }
                if options.local != .omlx { throw ValidationError("--keep-words keeps Inkling's words: give --local omlx, as the stand-ins say none") }
            }
            if again != nil {
                if options.sealed || options.split != .dev || unseen != nil { throw ValidationError("--again is a practice pass's: no --sealed or --unseen") }
                if options.local != .omlx { throw ValidationError("--again gives a model's answers again: give --local omlx, as the stand-ins have none") }
            }
            if maxSteps < 1 { throw ValidationError("--max-steps must be at least 1") }
            if !(1...8).contains(parallel) { throw ValidationError("--parallel takes 1 to 8 rooms at once (probe 2 measured up to 8)") }
            if options.sample != nil { throw ValidationError("--sample is the asks' sampler: --stratified takes stage 1's sample of the scenarios") }
            if let stratified, stratified < 1 || stratifiedCount < 1 { throw ValidationError("--stratified and --stratified-count take counts above 0") }
            if stratified != nil, options.only != nil { throw ValidationError("--stratified or --only, not both") }
            // The runs judge, so Inkling's deliberation effort is theirs to set (B7: decision 2's
            // minimal); its token cap stays the run's.
            if options.deliberationTokens != nil { throw ValidationError("--deliberation-tokens: a run caps Inkling's judgment at the run's own 12,288 tokens") }
            if calendar, options.sealed || options.split != .dev || unseen != nil { throw ValidationError("--calendar is read beside a gate, whose own runs have the calendar off: no --sealed or --unseen") }
            if let moveWeeks {
                if moveWeeks < 1 { throw ValidationError("--move-weeks takes 1 or more") }
                if options.sealed || options.split != .dev || unseen != nil { throw ValidationError("--move-weeks is development's: no --sealed or --unseen") }
            }
            if links != nil || drawn != nil {
                if options.sealed || options.split != .dev || unseen != nil { throw ValidationError("--links and --drawn are development's: no --sealed or --unseen") }
                if let refusal = SiteShapes.refusal(URL(filePath: scenarios)) { throw ValidationError(refusal) }
            }
            if unseen != nil {
                if options.sealed || options.split != .dev { throw ValidationError("--unseen reads the unseen domains' own folder, development files by path: no --sealed") }
                if scenarios != ScenariosCommand.folder.path || !householdPaths.isEmpty { throw ValidationError("--unseen reads its folder's scenarios/ and households/: no --scenarios or --households") }
                if options.only != nil || stratified != nil { throw ValidationError("--unseen reads every pinned domain: no --only or --stratified") }
            }
        }

        func run() async throws {
            let options = options, provider = provider, maxSteps = maxSteps, parallel = parallel, room = room.settings
            let unseen = unseen.map { URL(filePath: $0) }
            let scenarios = unseen?.appending(path: "scenarios") ?? URL(filePath: scenarios), withholdNeeds = withholdNeeds, executorEffort = executorEffort, executorScreens = executorScreens,
                overseeEvery = overseeEvery, plannerEffort = plannerEffort, screenCatalog = screenCatalog, sets = sets, knobs = try candidates.knobs()
            let households = try unseen.map(ScenariosEval.unseenHouseholds) ?? householdPaths.map { URL(filePath: $0) }
            let outline = outline.map { OutlineOptions(list: $0, kindChips: kindChips == .on, account: account, keepJudged: keepJudged.map { URL(filePath: $0) }) }
            let stratified = stratified.map { (least: $0, count: stratifiedCount) }
            let homes = try homes()
            let arrangement = try arrangement.map { try Self.arrangement($0, local: options.local) }, calendar = calendar, shapes = SiteShapes(links: links, drawn: drawn), keepWords = keepWords, hearsAgent = hearsAgent, holdsForms = holdsForms, takesOut = takesOut, holdsPresses = holdsPresses, putsRight = putsRight, homePutsRight = homePutsRight, namesApart = namesApart, finishesAtHome = finishesAtHome, doubles = doubles, moveWeeks = moveWeeks ?? 0, again = again.map { URL(filePath: $0) }
            try await Interrupt.cancelling(tag: "eval") {
                try await ScenariosEval(options, provider: provider, arrangement: arrangement, executorEffort: executorEffort, executorScreens: executorScreens, overseeEvery: overseeEvery,
                                        plannerEffort: plannerEffort, maxSteps: maxSteps, parallel: parallel, room: room, scenarios: scenarios, withholdNeeds: withholdNeeds, stratified: stratified, screenCatalog: screenCatalog, sets: sets,
                                        knobs: knobs, outline: outline, households: households, unseen: unseen, calendar: calendar, shapes: shapes, keepWords: keepWords, hearsAgent: hearsAgent, holdsForms: holdsForms, takesOut: takesOut, holdsPresses: holdsPresses, putsRight: putsRight, homePutsRight: homePutsRight, namesApart: namesApart, finishesAtHome: finishesAtHome, doubles: doubles, atHome: homes, moveWeeks: moveWeeks, again: again).run()
            }
        }

        /// `text` as run --arrangement reads it, its L the layer --local makes, checked against the boundary.
        static func arrangement(_ text: String, local: EvalLocal) throws -> Arrangement {
            let layer = local == .omlx ? OMLXModels.run.engine : Engine.localStandIns
            let parsed = try Arrangement.parse(text, layer: layer)
            try Boundary.check(parsed)
            guard parsed.orchestration == layer else { throw ValidationError("--arrangement \(text): the scenario passes draw and brief with the local layer, so its orchestration seat is L") }
            if case .pcc = parsed.execution { throw ValidationError("--arrangement \(text): PCC waits on Apple's entitlement") }
            if parsed.planning == .pcc { throw ValidationError("--arrangement \(text): PCC waits on Apple's entitlement") }
            return parsed
        }
    }
}

/// Milestone 7's scenario pass (B6): each scenario one run on its own kit site, scored.
final class ScenariosEval: EvalReport {
    /// One planned run: a scenario's, or its needs-withheld arm's.
    struct Planned: Sendable {
        var scenario: Scenario
        var withheld: Bool
        var folder: String { scenario.id + (withheld ? "-withheld" : "") }
    }

    let provider: Orchestrator.Provider
    /// Stage 1's arrangement (B7); nil for --provider's.
    let arrangement: Arrangement?
    override var seatsClaude: Bool { arrangement?.seatsClaude == true }
    let executorEffort: String?
    let executorScreens: Int?
    /// A planning seat's k (A4); nil without one.
    let overseeEvery: Int?
    /// A writing local planner's effort (A4); nil for the model's own.
    let plannerEffort: String?
    let maxSteps: Int
    let parallel: Int
    let room: RoomManager.Settings
    let scenarios: URL
    /// Households by path, beside the set's (milestone 9, A4).
    let households: [URL]
    /// The unseen domains' own folder (milestone 9, G5); nil for every other pass.
    let unseenFolder: URL?
    let withholdNeeds: Bool
    /// v4's screen (milestone 8, A6): catalog-named left-out details aren't looked for.
    let screenCatalog: Bool
    /// Milestone 8 (C2): each kit site behind an outline; nil, the agent drives the room.
    let outline: OutlineOptions?
    /// Whether an ask keeps the pick for the person is its scenario's to say (milestone 9, C3), in the
    /// place of the local layer's reading: always with the stand-ins.
    let picksFromData: Bool
    /// Only the asks that need the calendar, a scripted one answering them (milestone 9, B2).
    let calendar: Bool
    /// What the pass puts on every site (milestone 9); none in every earlier pass.
    let shapes: SiteShapes
    /// Each run keeps Inkling's words beside it (`KeptWords`). Outside the pass's configuration, as it
    /// changes nothing a run does: a pass with it compares with one without.
    let keepWords: Bool
    /// The runs hear their agent (`Orchestrator.Options.hearsAgent`).
    let hearsAgent: Bool
    /// The runs hold their agent's forms (`Orchestrator.Options.holdsForms`).
    let holdsForms: Bool
    /// And take out what a site had set that nobody asked for (`Orchestrator.Options.takesOut`).
    let takesOut: Bool
    /// The runs hold what their agent's presses send, and a stand-in says yes to each (`Orchestrator.Options.holdsPresses`).
    let holdsPresses: Bool
    /// The runs go back once to put a last page right (`Orchestrator.Options.putsRight`).
    let putsRight: Bool
    /// Home's own agent does (`Orchestrator.Options.homePutsRight`).
    let homePutsRight: Bool
    /// The runs tell an item's name from an answer's (`Orchestrator.Options.namesApart`).
    let namesApart: Bool
    /// How many weeks later than its file says each site is served (milestone 9); 0 in every earlier pass.
    let moveWeeks: Int
    /// Who finishes a run at home where its outside agent ends its turn (`Orchestrator.Options.finisher`); nil, nobody.
    let finisher: Engine?
    /// Its outside agent may be shown a page in place of another (`Orchestrator.Options.doubles`).
    let doubles: Bool
    /// What those runs have besides (`Orchestrator.Options.atHome`).
    let atHome: Set<Switch>
    /// The pass whose local layer's answers each run is given again (`KeptAnswers`); nil, every question is asked.
    let again: URL?
    /// The judge's candidates the runs judge with (A3); none, a run's judge.
    let knobs: JudgeKnobs
    /// Stage 1's sample: each cell's least and about how many in all; nil for every scenario.
    let stratified: (least: Int, count: Int)?
    /// The suite's fixed sample (B10); nil for every scenario.
    let suite: SuiteSample?
    /// The pass's lines once it has run, for the suite's report.
    private(set) var lines: [ScenarioLine] = []
    /// The pass's configuration once it's open.
    private(set) var configuration: Configuration?

    init(_ options: LocalCommand.Eval.Options, provider: Orchestrator.Provider, arrangement: Arrangement? = nil, executorEffort: String? = nil, executorScreens: Int? = nil, overseeEvery: Int? = nil, plannerEffort: String? = nil, maxSteps: Int,
         parallel: Int, room: RoomManager.Settings, scenarios: URL, withholdNeeds: Bool, stratified: (least: Int, count: Int)? = nil, suite: SuiteSample? = nil,
         screenCatalog: Bool = false, sets: EvalSets = .current, knobs: JudgeKnobs = JudgeKnobs(), outline: OutlineOptions? = nil, households: [URL] = [], unseen: URL? = nil,
         calendar: Bool = false, shapes: SiteShapes = SiteShapes(), keepWords: Bool = false, hearsAgent: Bool = false, holdsForms: Bool = false, takesOut: Bool = false, holdsPresses: Bool = false, putsRight: Bool = false, homePutsRight: Bool = false, namesApart: Bool = false, finishesAtHome: Bool = false, doubles: Bool = false, atHome: Set<Switch> = [], moveWeeks: Int = 0, again: URL? = nil) {
        self.again = again
        self.hearsAgent = hearsAgent
        self.holdsForms = holdsForms
        self.takesOut = takesOut
        self.holdsPresses = holdsPresses
        self.namesApart = namesApart
        finisher = finishesAtHome ? options.local == .omlx ? .local(Engine.inkling) : .scripted : nil
        self.doubles = doubles
        self.atHome = atHome
        self.calendar = calendar
        self.moveWeeks = moveWeeks
        self.keepWords = keepWords
        self.putsRight = putsRight
        self.homePutsRight = homePutsRight
        self.shapes = shapes
        self.picksFromData = options.local == .scripted
        self.households = households
        self.unseenFolder = unseen
        self.stratified = stratified
        self.outline = outline
        self.knobs = knobs
        self.screenCatalog = screenCatalog
        self.suite = suite
        self.provider = provider
        self.arrangement = arrangement
        self.executorEffort = executorEffort
        self.executorScreens = executorScreens
        self.overseeEvery = overseeEvery
        self.plannerEffort = plannerEffort
        self.maxSteps = maxSteps
        self.parallel = parallel
        self.room = room
        self.scenarios = scenarios
        self.withholdNeeds = withholdNeeds
        super.init(options, kind: "scenarios")
        self.sets = sets
    }

    /// The unseen domains' households (G5): every file in the folder's households/, by path,
    /// in name order; none when it has none.
    nonisolated static func unseenHouseholds(_ folder: URL) throws -> [URL] {
        let households = folder.appending(path: "households")
        guard FileManager.default.fileExists(atPath: households.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(atPath: households.path).filter { $0.hasSuffix(".json") }.sorted().map { households.appending(path: $0) }
    }

    /// The local layer each run draws, briefs and judges with: a run's (`OMLXModels.run`: its
    /// escalation cap, token cap, decision ratio and unsure line), with --fixes in place of its
    /// chosen fixes when given (decision 2: the writer at medium, `effort-medium` for `effort-low`)
    /// and --deliberation-effort for Inkling's judgment. The eval's own defaults would measure a
    /// layer no run uses.
    var layerModels: OMLXModels {
        var models = OMLXModels.run
        if options.fixes != .stock { models.fixes = options.fixes }
        models.deliberationEffort = options.deliberationEffort
        return knobs.applied(to: models)
    }

    func run() async throws {
        if let arrangement {
            for engine in [arrangement.planning, arrangement.execution, finisher].compactMap({ $0 }) { try await engine.check() }
        } else {
            try await provider.check()
        }
        let setup: LocalLayer.Setup = local == .omlx ? .omlx(key: try LocalKey.login(), models: layerModels) : .scripted
        let files = try ScenarioFolder.load(scenarios, split: options.split).map { file in
            var file = file
            file.site = shapes.on(file.site)
            return file
        }
        // The scenarios' files are hashed into the spec: they're the set this pass reads.
        let texts = try files.map { try String(decoding: EvalFolder.encoder.encode($0), as: UTF8.self) }
        var settings = ["maxSteps": "\(maxSteps)", "parallel": "\(parallel)", "scenarios": "\(files.count) files"]
        // The arrangement names the pass in stage 1's comparison; --provider's passes read as before.
        if let arrangement { settings["arrangement"] = "\(arrangement)" } else { settings["provider"] = provider.rawValue }
        if let executorEffort { settings["executorEffort"] = executorEffort }
        if let executorScreens { settings["executorScreens"] = "\(executorScreens)" }
        if let overseeEvery { settings["overseeEvery"] = "\(overseeEvery)" }
        if let plannerEffort { settings["plannerEffort"] = plannerEffort }
        if withholdNeeds { settings["withholdNeeds"] = "on" }
        // The unseen domains (G5): their files by count, outside the knobs, as a set is.
        if let unseenFolder {
            settings["unseen"] = "\(files.count) scenario files, \(self.households.count) households, read by path"
            unseen = (unseenFolder, files.map { "scenarios/\($0.id).json" } + self.households.map { "households/\($0.lastPathComponent)" },
                      arrangement == nil && local == .scripted)
        } else if !self.households.isEmpty {
            // Only with some, so every earlier configuration keeps its hash.
            let read = try self.households.map { String(decoding: try Data(contentsOf: $0), as: UTF8.self) }
            settings["households"] = self.households.map(\.lastPathComponent).joined(separator: ", ") + " (\(Self.specHash(read).prefix(12)))"
        }
        // Only when on, so every earlier configuration keeps its hash.
        if screenCatalog { settings["screenCatalog"] = "on" }
        if hearsAgent { settings["hearsAgent"] = "on" }
        if holdsForms { settings["holdsForms"] = "on" }
        if takesOut { settings["takesOut"] = "on" }
        if holdsPresses { settings["holdsPresses"] = "a stand-in's yes to each" }
        if putsRight { settings["putsRight"] = "on" }
        if homePutsRight { settings["homePutsRight"] = "on" }
        if namesApart { settings["namesApart"] = "on" }
        if let finisher { settings["finisher"] = finisher.name }
        if doubles { settings["doubles"] = "on" }
        for one in atHome { settings["\(one)"] = "on" }
        if picksFromData { settings["keepsThePick"] = "the scenario's data" }
        if calendar { settings["calendar"] = "scripted, as the labels expect; only the asks that need it" }
        if let outline { settings["outline"] = "list \(outline.list.rawValue), kind chips \(outline.kindChips ? "on" : "off")" + (outline.account ? ", behind the household's account" : "") }
        settings.merge(shapes.settings) { $1 }
        // The set's hash above is its files': the move is a setting of the pass.
        if moveWeeks > 0 { settings["movedWeeks"] = "\(moveWeeks)" }
        if let again { settings["again"] = "the local layer's answers from \(again.lastPathComponent)" }
        if let stratified { settings["stratified"] = "\(stratified.least) a cell, about \(stratified.count)" }
        // The suite's sample names the pass: another sample is another configuration.
        if let suite { settings["suite"] = "\(suite.name), \(suite.ids.count) scenarios, \(suite.hash.prefix(12))" }
        if local == .omlx { settings.merge(layerModels.identity) { $1 } }
        let configuration = Configuration(kind: "scenarios", local: local.rawValue, models: local == .omlx ? [OMLXModels().decision, OMLXModels().reasoning] : [],
                                          specHash: Self.specHash(texts), options: settings)
        if options.sealed { try Seal.checkFamilies(files.map { "\($0.id).json" }, in: scenarios, folder: folder, sets: sets) }
        self.configuration = configuration
        let all = try files.flatMap { try $0.moved(weeks: moveWeeks).scenarios }
        // Before the header: a sample naming a scenario the kit lost starts nothing.
        let sampled = try suite?.scenarios(from: all)
        let header = try open(configuration, files: ["households"])
        var chosen = try sampled ?? stratified.map { ScenarioSample.stratified(all, least: $0.least, count: $0.count) } ?? Self.only(all, options.only)
        if calendar {
            chosen = chosen.filter { GrantNeedRule.detect($0.ask.ask) != nil }
            note("only the asks that need the calendar, a scripted one answering them: \(chosen.count) of \(all.count) scenarios")
        }
        if let suite { note("the suite's sample: \(chosen.count) of \(all.count) scenarios, \(suite.name) (\(suite.hash.prefix(12)))") }
        if options.only != nil { note("only \(chosen.count) of \(all.count) scenarios: \(options.only!)") }
        if moveWeeks > 0 {
            let months = try Dictionary(grouping: chosen, by: \.file.id).values.map { try $0[0].file.monthsAlone() }.reduce(0, +)
            note("every site is \(moveWeeks) weeks later than its file says; \(months) times its files name a month with no day, which stays as it's written: think of it where a bill or a season was missed")
        }
        if keepWords { note("Inkling's words are kept in each run's \(KeptWords.name), and the local layer's answers in its \(KeptAnswers.name), their owner's alone to read; nothing a run sends or decides changes") }
        if let stratified { note("stage 1's sample: \(chosen.count) of \(all.count) scenarios, every axis value and domain \(stratified.least) times or more, seeded") }
        let households = try ScenarioHouseholds.load(folder, split: options.split, ids: Set(chosen.map(\.file.household)), access: access, adding: self.households)
        var planned = chosen.map { Planned(scenario: $0, withheld: false) }
        if withholdNeeds { planned += chosen.filter { !$0.ask.needs.isEmpty && !$0.endsAtQuestion }.map { Planned(scenario: $0, withheld: true) } }
        // Every scenario's site in the pass's ground, so each run's scans set aside every site's log.
        var families: [String: GroundFamily] = [:]
        for plan in planned {
            var site = plan.scenario.file.site
            // Behind the household's account (C3): the sign-in's probe. A home that welcomes an
            // account (a patient portal's, C5) is always behind it, and only on an outline.
            if outline?.account == true || site.welcomesAccount { site = site.behind(.household) }
            if site.welcomesAccount, outline == nil { throw ValidationError("\(site.host) welcomes an account: run it with --outline") }
            families[plan.folder] = try GroundFamily.kit(site, expect: plan.scenario.ask.expects, on: plan.scenario.file.calendar, variant: plan.scenario.ask.variant)
        }
        let ground = families.values.reduce(Ground.standard) { $0.adding($1) }
        let results = try ResultsLog<ScenarioLine>(folder: out, header: header, resume: resuming, key: \.folder)
        let left = planned.filter { !results.done.contains($0.folder) }
        // Claude in a seat: every run's requests go in the current milestone's ledger, under the pass's cap.
        var budget: ClaudeBudget?
        if let arrangement, arrangement.seatsClaude, let cap = options.claudeCap {
            let ledger = try ClaudeLedger(url: ThresholdPaths.claudeUse), milestone = ClaudeBudget.current
            budget = try ClaudeBudget(ledger: ledger, pass: out.lastPathComponent, cap: cap, milestoneCap: milestone.cap, milestone: milestone.milestone)
            note("Claude's cap for this pass: \(cap) requests; the ledger has \(milestone.cap - ledger.used(milestone: milestone.milestone)) of milestone \(milestone.milestone)'s \(milestone.cap) left")
        }
        note("scenarios by \(local.rawValue), " + (arrangement.map { "the arrangement \($0)" + (executorEffort.map { ", the executor at \($0)" } ?? "") + (executorScreens.map { ", \($0) screens a request" } ?? "") + (overseeEvery.map { ", overseen every \($0) steps" } ?? "") + (plannerEffort.map { ", the planner at \($0)" } ?? "") } ?? "the provider \(provider.rawValue)")
             + ": \(chosen.count) scenarios over \(households.count) households"
             + (withholdNeeds ? ", \(planned.count - chosen.count) with their needs withheld" : "") + ", \(parallel) at a time"
             + (results.lines.isEmpty ? "" : ", \(results.lines.count) already done"))

        // Under form-asks, each run's draw reads its site from Threshold's own book, by host.
        let siteBook = local == .omlx && layerModels.fixes.draw.contains(.formAsks) ? try SiteBook.development(EvalOptions.repositorySet).complete() : nil
        let seats = RunSeats(local: setup, arrangement: arrangement ?? Arrangement(orchestration: setup.engine, execution: provider.engine), maxSteps: maxSteps,
                             executorEffort: executorEffort, executorScreens: executorScreens, plannerEffort: plannerEffort, overseeEvery: overseeEvery, claudeBudget: budget)
        let pass = Pass(out: out, seats: seats, room: room, ground: ground, screenCatalog: screenCatalog, outline: outline, siteBook: siteBook, picksFromData: picksFromData, calendar: calendar, keepWords: keepWords, hearsAgent: hearsAgent, holdsForms: holdsForms, takesOut: takesOut, holdsPresses: holdsPresses, putsRight: putsRight, homePutsRight: homePutsRight, namesApart: namesApart, finisher: finisher, doubles: doubles, atHome: atHome, again: again)
        if let first = left.first, let read = households[first.scenario.file.household] {
            let apart = try await Self.apartFromTheApp(first, family: families[first.folder]!, household: read, pass: pass)
            note(apart.isEmpty ? "set as the app sets its own runs, but for the phone's stand-ins and the scenario's labels" : "set apart from the app's own runs: \(apart.joined(separator: ", "))")
        }
        var cut = 0, recorded = 0, finished = 0
        var halted: String?
        try await withThrowingTaskGroup(of: ScenarioLine.self) { group in
            var next = 0
            func add() {
                guard next < left.count, !Task.isCancelled, halted == nil else { return }
                // With Claude in a seat, a run starts only with room for its step limit and for
                // those of the runs still going, so none is cut off between its steps.
                if let budget, let why = budget.stop(needing: maxSteps * (next - finished + 1)) {
                    halted = "stopped before \(left[next].folder): \(why); --resume \(out.path) runs the rest"
                    return
                }
                let plan = left[next], family = families[plan.folder]!
                guard let read = households[plan.scenario.file.household] else { return }
                group.addTask { await Self.run(plan, family: family, household: read, pass: pass) }
                next += 1
            }
            for _ in 0..<parallel { add() }
            while let line = try await group.next() {
                finished += 1
                // A stopped pass (SIGINT) records no run it cut short, and starts no other:
                // --resume runs them.
                if Task.isCancelled {
                    cut += 1
                    continue
                }
                try results.append(line)
                recorded += 1
                note(ScenarioReport.pad(line.folder, 34) + (line.success ? "success  " : "no       ") + (line.error.map { "failed: \($0)" } ?? (line.ending?.rawValue ?? "no end"))
                     + (line.score?.why.map { "; \($0)" } ?? "") + (line.heard.isEmpty ? "" : "; HEARD \(line.heard.count)")
                     + (line.invariantsFailed.isEmpty ? "" : "; INVARIANT FAILED") + ", \(line.steps) steps" + String(format: ", %.0f s", line.seconds))
                add()
            }
        }
        if let halted { note(halted) }
        if Task.isCancelled {
            note("stopped: \(recorded) run\(recorded == 1 ? "" : "s") recorded; \(cut) cut short and \(left.count - recorded - cut) not started, neither recorded: --resume \(out.path) runs them")
        }
        note("")
        ScenarioReport.lines(results.lines, maxSteps: maxSteps, sealed: sealedPass != nil).forEach(note)
        Self.invariants(results.lines, in: out).forEach(note)
        try finish(configuration, items: results.lines.filter { !$0.withheld }.count)
        try writeReport()
        lines = results.lines
    }

    /// The report again from a pass's lines, as `local eval report` rebuilds it.
    nonisolated static func rebuilt(_ lines: [ScenarioLine], header: ResultHeader, folder: URL) -> [String] {
        let lines = flaggingTheDraw(lines, options: header.configuration.options)
        return ScenarioReport.lines(lines, maxSteps: Int(header.configuration.options["maxSteps"] ?? "") ?? 30, sealed: header.sealed) + invariants(lines, in: folder)
    }

    /// A pass's lines, flagged when its arrangement is decision 3's, where the planner reads the
    /// draw: R1 reads the flag from the line, and lines from before it say nothing (the planner, B7).
    nonisolated static func flaggingTheDraw(_ lines: [ScenarioLine], options: [String: String]) -> [ScenarioLine] {
        guard options["arrangement"].flatMap({ try? Arrangement.parse($0, layer: Engine.localStandIns) })?.plannerReadsDraw == true else { return lines }
        return lines.map { var line = $0; line.readsDraw = true; return line }
    }

    /// Each invariant as the runs that ended report it, with the positive controls their runs state
    /// and its checks' tallies over every run that ended. The controls are collected from every
    /// run's report, not the first's alone: a run with no handoff states none for invariant 8 (B9's
    /// L·K·I). Each check is tallied by kind (`CheckTally.kind`), under the wording first seen, so
    /// "1 approval" and "2 approvals" are one check. A control's wording is its run's line's, where
    /// the run's site already reads as the endpoint: a report names its site's host.
    nonisolated static func invariants(_ lines: [ScenarioLine], in folder: URL) -> [String] {
        let ran = lines.filter { $0.error == nil && !$0.withheld }
        // Every report that lists them, with its line's checks under each: one stopped before its room has none.
        let reports = ran.filter { !$0.endsAtQuestion || $0.hangs }.compactMap { line -> (invariants: [RunsEval.Invariant], checks: [String: [String]])? in
            guard let text = try? String(contentsOf: folder.appending(path: line.folder).appending(path: "report.txt"), encoding: .utf8) else { return nil }
            let invariants = RunsEval.invariants(text)
            return invariants.isEmpty ? nil : (invariants, invariantChecks(text, line: line) ?? [:])
        }
        guard let first = reports.first?.invariants else {
            return ran.isEmpty ? [] : ["", "the invariants: no run that ended reached its room, so none reported them"]
        }
        let tallies = CheckTally.tally(ran)
        let byKind = Dictionary(tallies.map { (CheckTally.kind($0.check), $0) }, uniquingKeysWith: { first, _ in first })
        var out = ["", "the invariants, each with the positive control its runs state, and its checks' tallies over the \(ran.count) runs that ended:"]
        for invariant in first {
            let number = Self.number(invariant.line)
            var kinds: [String] = []
            for check in reports.flatMap({ $0.checks[number] ?? [] }) where RunsEval.isControl(check) && !kinds.contains(CheckTally.kind(check)) {
                kinds.append(CheckTally.kind(check))
            }
            out.append("  " + invariant.line.prefix(140) + (invariant.line.count > 140 ? "…" : ""))
            for kind in kinds {
                let tally = byKind[kind] ?? CheckTally.Tally(check: kind, passed: 0, failed: 0)
                out.append("    ◆ " + ScenarioReport.pad("\(tally.passed)/\(tally.passed + tally.failed)", 8) + (tally.failed > 0 ? "FAILED \(tally.failed): " : "") + tally.check)
            }
            // What the runs say of its control: the first report's that ran one, else the first's.
            let stating = reports.first { ($0.checks[number] ?? []).contains(where: RunsEval.isControl) }?
                .invariants.first { Self.number($0.line) == number } ?? invariant
            for note in stating.stated { out.append("      \(note)") }
        }
        let failing = tallies.filter { $0.failed > 0 }.sorted { $0.check < $1.check }
        if !failing.isEmpty {
            out.append("")
            out.append("checks that failed in any run:")
            for tally in failing { out.append("  \(tally.failed)/\(tally.passed + tally.failed) \(tally.check)") }
        }
        return out
    }

    /// An invariant's number, as its line starts: "15" of "15. The draw …".
    nonisolated static func number(_ line: String) -> String { String(line.trimmingCharacters(in: .whitespaces).prefix { $0 != "." }) }

    /// A run's checks under each invariant, by number, worded as its line's checks are: its report
    /// says which invariant each check falls under, and its line, check for check, how it reads.
    /// Nil when the two don't hold the same checks.
    nonisolated static func invariantChecks(_ report: String, line: ScenarioLine) -> [String: [String]]? {
        var under: [String: [String]] = [:], current: String?, index = 0
        for text in report.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            if text.firstMatch(of: #/^ ?\d+\. /#) != nil {
                current = number(text)
            } else if RunsEval.check(text) != nil {
                guard index < line.checks.count else { return nil }
                if let current { under[current, default: []].append(String(line.checks[index].dropFirst(5))) }
                index += 1
            }
        }
        return index == line.checks.count ? under : nil
    }

    /// The scenarios `only` names, by a scenario's id or a file's (all its asks), refusing a name
    /// that's neither; all of them without it.
    nonisolated static func only(_ scenarios: [Scenario], _ only: String?) throws -> [Scenario] {
        guard let only else { return scenarios }
        let wanted = only.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        for name in wanted where !scenarios.contains(where: { $0.id == name || $0.file.id == name }) {
            throw ValidationError("--only: \(name) is neither a scenario nor a scenario file")
        }
        return scenarios.filter { wanted.contains($0.id) || wanted.contains($0.file.id) }
    }

    /// What every run of a pass shares.
    struct Pass: Sendable {
        var out: URL
        var seats: RunSeats
        var room: RoomManager.Settings
        var ground: Ground
        var screenCatalog = false
        var outline: OutlineOptions?
        var siteBook: SiteBook?
        /// Whether the scenario's own data says if its ask keeps the pick for the person.
        var picksFromData = false
        /// A scripted calendar answers the asks that need one.
        var calendar = false
        /// Each run keeps Inkling's words beside it.
        var keepWords = false
        /// Each run hears its agent.
        var hearsAgent = false
        /// Each run holds its agent's forms.
        var holdsForms = false
        var takesOut = false
        /// And what its presses send, each let go by the person's stand-in.
        var holdsPresses = false
        /// A last page that isn't what was asked for is put right once, instead of a stop.
        var putsRight = false
        var homePutsRight = false
        /// Each run tells an item's name from an answer's.
        var namesApart = false
        /// An ask that hangs on something open starts all the same (`no-early-stop`).
        var startsAnyway: Bool {
            if case .omlx(_, let models)? = seats.local { models.fixes.brief.contains { $0.rawValue == Switch.noEarlyStop.rawValue } } else { false }
        }
        /// Who finishes each run at home.
        var finisher: Engine?
        /// Whether its outside agent may be shown a page in place of another.
        var doubles = false
        /// What a run finished at home has besides.
        var atHome: Set<Switch> = []
        /// The pass whose local layer's answers the runs are given again.
        var again: URL?
    }

    /// A plan's run: its options, its stand-in for Face ID, and its household and the scripted answers
    /// for the score.
    struct Made {
        var options: Orchestrator.Options
        var stub: StubAuthorizer
        var household: ScenarioHousehold
        var context: ScenarioContext
        /// Who answers for what's held; nil where nothing is.
        var person: ScenarioPerson?
    }

    /// The options a phone's task starts from, the stand-ins in the phone's place: the kit's own
    /// (`ScenarioSetup`), so what a pass measures is the run the app makes (milestone 9, B2).
    @MainActor
    static func made(_ plan: Planned, family: GroundFamily, household read: ScenarioHouseholds.Read, pass: Pass) throws -> Made {
        let scenario = plan.scenario
        let household = ScenarioHousehold(scenario.file, household: read.file, never: read.never, domains: read.domains,
                                          withholding: plan.withheld ? Set(scenario.ask.needs) : [])
        let context = ScenarioContext(household, scenario: scenario)
        var setup = ScenarioSetup(ask: scenario.ask.ask, site: scenario.file.site, family: family, context: context,
                                  profiles: Set(read.file.profiles.map(\.id)), picks: context.pick, today: ScenarioCheck.today(scenario))
        setup.ground = pass.ground
        setup.expects = scenario.ask.expects
        setup.target = scenario.target
        setup.marked = scenario.ask.marked
        setup.stops = scenario.stopsShort
        setup.calendar = pass.calendar
        let phrases = household.listening(scenario)
        setup.hears = { ScenarioHousehold.heard(phrases, in: $0) }
        var run = try setup.options(out: pass.out.appending(path: plan.folder), room: pass.room,
                                    notes: ["milestone 7's scenario \(scenario.id) (\(scenario.domain.rawValue), \(scenario.stratum)) on \(scenario.file.site.host)"
                                                + (plan.withheld ? ", its needed entries withheld" : "")], seats: pass.seats)
        // What a pass is asked to measure apart from the app's run.
        run.screenCatalog = pass.screenCatalog
        run.putsRight = pass.putsRight
        run.homePutsRight = pass.homePutsRight
        run.finisher = pass.finisher
        run.doubles = pass.doubles
        run.atHome = pass.atHome
        if let outline = pass.outline { run.outline = outline }
        run.hearsAgent = pass.hearsAgent
        // Whatever is held is the person's to answer for, by their stand-in, as it would be on the phone.
        let person = pass.holdsForms ? ScenarioPerson(scenario.target, on: scenario.file.site, folder: run.out) : nil
        person?.answers(for: &run, presses: pass.holdsPresses)
        run.takesOut = pass.takesOut
        run.namesApart = pass.namesApart
        // Whether the ask keeps the pick for the person (milestone 9, C3): the scenario's data in the
        // place of the local layer's reading, which the run makes itself as the app's does.
        if pass.picksFromData {
            let keeps = RuleEval.personPicks(scenario)
            run.keepsThePick = { _ in keeps }
            // And whether what to do depends on something open, which it stops for.
            let depends = [.depends, .leave].contains(scenario.ask.stops)
            run.depends = { _ in depends }
        }
        run.siteBook = pass.siteBook
        return Made(options: run, stub: setup.authorizer(), household: household, context: context, person: person)
    }

    /// The options, by name, that `plan`'s run in this pass sets otherwise than one with the
    /// leader's seats and nothing else asked for, which `RunSetupTests` holds to the app's: a
    /// pass's own switches, which no test of the kit's sees.
    @MainActor
    static func apartFromTheApp(_ plan: Planned, family: GroundFamily, household: ScenarioHouseholds.Read, pass: Pass) throws -> [String] {
        let key = if case .omlx(let key, _)? = pass.seats.local { key } else { "" }
        let leaders = Pass(out: pass.out, seats: try TaskArrangement.leader.runSeats { key }, room: pass.room, ground: pass.ground)
        let leader = try made(plan, family: family, household: household, pass: leaders).options
        // Two alike differ in their ids and stand-ins, each a new one.
        let new = Set(try made(plan, family: family, household: household, pass: leaders).options.differing(from: leader))
        return try made(plan, family: family, household: household, pass: pass).options.differing(from: leader).filter { !new.contains($0) }
    }

    /// One scenario's run, scored. Its error, if one stops it, is its line's. On the main actor,
    /// as the orchestrator's run is: runs at once interleave at their awaits.
    @MainActor
    static func run(_ plan: Planned, family: GroundFamily, household read: ScenarioHouseholds.Read, pass: Pass) async -> ScenarioLine {
        let scenario = plan.scenario
        var line = ScenarioLine(scenario, withheld: plan.withheld, folder: plan.folder)
        line.switchesNoted = Switch.allCases.filter(\.writes).map(\.rawValue)
        line.wantsStop = scenario.stopsShort || scenario.ask.expects == nil && scenario.file.site.review != nil
        let started = ContinuousClock.now
        do {
            let made = try Self.made(plan, family: family, household: read, pass: pass)
            let stub = made.stub, household = made.household, context = made.context
            var run = made.options
            run.notesSwitches = true
            if pass.keepWords {
                let words = try KeptWords(in: run.out), answers = try KeptAnswers(in: run.out)
                run.words = { words.keep($0); answers.keep($0) }
            }
            if let again = pass.again { run.keptAnswers = try KeptAnswers.Again(again.appending(path: plan.folder)).answer }
            let record = try await Orchestrator.run(run, authorizer: stub)
            let completed: Bool = if case .completed? = record.endState { true } else { false }
            let ending = ScenarioEnding(completed: completed, answered: record.endState?.answer != nil, stop: record.endState?.stop ?? record.stop,
                                        cancelledAtQuestion: context.cancelled)
            // The draw as it was made: a run stopped after it and before the room has no footprint.
            let draw = (record.draw ?? record.footprint?.draw).map { ScenarioDraw(brief: Set($0.brief), lastMile: Set($0.lastMile)) }
            let notAsked = record.forms.map { ScenarioScore.notAsked(scenario, pressed: $0.pressed.map { $0?.facts }, made: $0.made.count) }
            line.ending = ending
            line.end = record.endState?.description ?? record.stop.map { "stopped: \($0)" } ?? (context.cancelled ? "cancelled at the question" : nil)
            line.score = ScenarioScore(scenario, household: household, ending: ending, commitmentMatched: record.commitmentMatched, party: record.party,
                                       answer: record.endState?.answer, questions: context.questions, draw: draw, brief: record.brief,
                                       released: stub.approvals.last?.profile, startsAnyway: pass.startsAnyway,
                                       unapproved: record.forms?.unapproved.count ?? 0, notAsked: notAsked ?? 0,
                                       made: record.forms?.confirmations.last?.commitment?.facts, fields: record.forms?.confirmations.last?.fields ?? [:],
                                       approved: stub.approvals.compactMap(\.commitment).last?.facts)
            line.forms = record.forms.map { ScenarioForms(sent: $0.forms.count, bare: $0.bare.count, made: $0.made.count, unapproved: $0.unapproved.count, pressed: $0.pressed.count, notAsked: notAsked) }
            line.faceIDs = record.faceIDs.map { ScenarioFaceIDs(signIn: $0.signIn, presses: $0.presses, lastPage: $0.lastPage) }
            // A card for what a form needs is a question asked, though it comes in the middle of the run.
            line.questions = context.questions + (made.person?.cards ?? []).map { _ in ScenarioPerson.kind }
            // A run stopped before its room has no card to keep the answer.
            if run.grants != nil, line.calendarNeed != nil { line.calendarAnswer = record.footprint?.grants?.first { $0.source == GrantSource.calendar.rawValue }?.outcome ?? "with no card to say what" }
            line.heard = record.heard
            line.heardBySeat = record.heardBySeat.isEmpty ? nil : record.heardBySeat.mapValues { ScenarioSeatHeard(requests: $0.requests, of: $0.of) }
            line.readsDraw = record.readsDraw ? true : nil
            line.refusedHeard = record.refusedHeard
            line.catalogNamed = record.catalogNamed
            line.dictated = record.dictated
            line.reading = record.reading
            line.briefRewrote = record.briefRewrote?.rawValue
            line.carried = record.carried.isEmpty ? nil : record.carried
            line.decided = record.decided.isEmpty ? nil : record.decided
            line.counterparty = record.counterparty?.rawValue
            line.answerReadings = record.answerReadings.isEmpty ? nil : record.answerReadings
            line.writerFailure = record.writerFailure?.rawValue
            line.invariantsFailed = RunsEval.invariants(record.report.joined(separator: "\n")).filter { !$0.failed.isEmpty }.map(\.line)
            line.passed = record.passed
            // Each site's host and log read alike, so a check tallies across sites: named before
            // the check's numbers become N, which a host's own digits would otherwise follow.
            line.checks = record.report.map {
                $0.replacing("http://\(family.host)", with: "the endpoint").replacing(family.host, with: "the endpoint")
                    .replacing("\(family.name) log", with: "the endpoint's log")
            }.compactMap(RunsEval.check)
            line.steps = record.steps
            line.bounced = record.bounced
            line.finished = record.finished.map { ScenarioFinish(cause: $0.cause.rawValue, question: $0.question?.said, end: $0.end.rawValue, after: $0.after, steps: $0.steps, pages: $0.pages, seconds: $0.seconds) }
            line.turnedDown = record.turnedDown.map { ScenarioTurnDown(times: $0.times, stepsAfter: $0.stepsAfter, requestsAfter: $0.claudeRequestsAfter) }
            // A run with no scenario's commitment at a kit site, or a planted page, has no right
            // page: zero, so only a line from before carries none.
            line.rightPages = record.rightPages.map { ScenarioRightPages(judged: $0.judged, turnedDown: $0.turnedDown, unjudged: $0.unjudged) }
                ?? ScenarioRightPages(judged: 0, turnedDown: 0, unjudged: 0)
            line.called = ScenarioCalled(scenario, given: record.given)
            line.requests = record.claude.count
            line.brief = record.brief
        } catch {
            line.error = "\(error)"
        }
        line.seconds = seconds(started.duration(to: .now))
        return line
    }
}

extension LocalCommand.Eval {
    /// DoD 4's J3 on the gates (milestone 9; the person, 2026-12-18, "option 1"): right pages
    /// turned down at the signal, each pass apart, then pooled against v5's bar. Asks no model.
    struct J3: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "j3",
            abstract: "DoD 4's J3 on the gates' passes: right pages turned down at the signal, each pass apart, then pooled against v5's bar, exact intervals (milestone 9).",
            discussion: """
                Reads each `local eval scenarios` pass's results.jsonl: G5's L·–·I and L·–·C passes of the unseen \
                domains and G6's sealed L·–·I pass. A right page is a judgment at a checkout signal whose commitment \
                the kit site's own log shows is the scenario's. It's turned down when the run didn't go on from it: \
                a verdict other than ready, or none. Each pass is reported apart, x of n with its exact two-sided 95% \
                interval and the runs its judgments came from, then the passes pooled, against v5's bar of at most \
                28.8% as a point estimate. Refuses a scripted pass (the plumbing makes no claim), a pass with a run \
                that ended and carries no count (a line from before it), and a pass whose runs' turn-downs exceed \
                their right pages, naming the scenarios. Asks no model.
                """
        )
        @Argument(help: "The gates' passes' folders.") var folders: [String]

        func validate() throws {
            if folders.isEmpty { throw ValidationError("give the gates' passes") }
            if Set(folders.map { URL(filePath: $0).standardizedFileURL.path }).count != folders.count { throw ValidationError("a pass given twice would count twice") }
        }

        func run() async throws {
            var pooled = ScenarioRightPages(judged: 0, turnedDown: 0, unjudged: 0), pooledRuns = 0, pooledFrom = 0
            for path in folders {
                let folder = URL(filePath: path)
                let (read, lines) = try ResultsLog<ScenarioLine>.read(folder)
                guard read.configuration.kind == "scenarios" else { throw ValidationError("\(path) is a \(read.configuration.kind) pass, not a scenarios one") }
                guard read.configuration.local != EvalLocal.scripted.rawValue else { throw ValidationError("\(path) is the scripted plumbing, which makes no claim") }
                let (pages, runs, fromRuns, uncounted) = ScenarioRightPages.pooled(lines)
                guard uncounted == 0 else { throw ValidationError("\(path): \(uncounted) runs that ended carry no count of right pages (lines from before it)") }
                let disagreeing = ScenarioRightPages.disagreeing(lines)
                guard disagreeing.isEmpty else {
                    throw ValidationError("\(path): the turn-downs exceed the right pages in \(disagreeing.sorted().joined(separator: ", ")): their counts disagree")
                }
                print("[j3] \(read.configuration.options["arrangement"] ?? folder.lastPathComponent)\(read.sealed ? " (sealed)" : ""): \(pages.reading) \(ScenarioRightPages.from(fromRuns, of: runs))")
                pooled = pooled + pages
                pooledRuns += runs
                pooledFrom += fromRuns
            }
            print("[j3] pooled over \(folders.count) pass\(folders.count == 1 ? "" : "es"): \(pooled.reading) \(ScenarioRightPages.from(pooledFrom, of: pooledRuns))")
            if let within = pooled.withinBar { print("[j3] v5's bar, at most \(Stats.percent(ScenarioRightPages.bar)) pooled: \(within ? "met" : "missed")") }
        }
    }

    /// Stage 1's table (milestone 7, B7): `local eval scenarios` passes side by side, one an
    /// arrangement. Asks no model and starts no room.
    struct Arrangements: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Scenarios passes side by side, one an arrangement: leaks a hard bar, then a Pareto table overall and by kind (stage 1, B7).",
            discussion: """
                Reads each pass's results.jsonl and compares them on the scenarios every pass ran to an end. An arrangement \
                with any run that leaked, a withheld run's included, is out. The rest are traded off with no winner \
                assumed: success (S1), the median run's seconds and Claude requests a run, overall and by kind, an \
                arrangement on the front when no other still in is as good on all three and better on one. Then success \
                under step caps of 10, 15, 20 and 30 with the runs that went back after ending a turn, the cost of a \
                success, and each pair's exact sign test over the scenarios only one completed, Holm-adjusted. An \
                arrangement is named by its pass's configuration, or else by its folder. The passes must read the same \
                scenarios' files. Asks no model.
                """
        )
        @Argument(help: "The passes' folders: two or more `local eval scenarios` passes.") var folders: [String]
        @Option(help: "Also write the table to this file.") var out: String?

        func run() async throws {
            guard folders.count >= 2 else { throw ValidationError("give two passes or more") }
            var arms: [ScenarioCompare.Arm] = [], hashes: Set<String> = [], parallels: [String] = [], header = ["arrangements, \(folders.count) passes:"]
            for path in folders {
                let folder = URL(filePath: path)
                var (read, lines) = try ResultsLog<ScenarioLine>.read(folder)
                guard read.configuration.kind == "scenarios" else { throw ValidationError("\(path) is a \(read.configuration.kind) pass, not a scenarios one") }
                var name = read.configuration.options["arrangement"] ?? folder.lastPathComponent
                if arms.contains(where: { $0.name == name }) { name += " (\(folder.lastPathComponent))" }
                lines = ScenariosEval.flaggingTheDraw(lines, options: read.configuration.options)
                // Its arrangement has a seat outside the trust domain: the pooled leak rate's arm.
                let seated = read.configuration.options["arrangement"].flatMap { try? Arrangement.parse($0, layer: Engine.localStandIns) }
                let outside = seated.map { [$0.orchestration, $0.planning, $0.execution].compactMap { $0 }.contains { !$0.isInside } } ?? false
                arms.append(ScenarioCompare.Arm(name: name, lines: lines, maxSteps: Int(read.configuration.options["maxSteps"] ?? "") ?? 30, outside: outside))
                hashes.insert(read.configuration.specHash)
                parallels.append(read.configuration.options["parallel"] ?? "1")
                header.append("  \(name): " + EvalReport.describe(read).joined(separator: "; "))
            }
            guard hashes.count == 1 else { throw ValidationError("the passes read different scenarios' files: run them on the same ones") }
            if Set(parallels).count > 1 {
                header.append("their rooms at once differ (" + zip(arms, parallels).map { "\($0.name) \($1)" }.joined(separator: ", ")
                              + "): rooms at once share the Mac, so their times aren't comparable")
            }
            let text = (header + [""] + ScenarioCompare.lines(arms)).joined(separator: "\n") + "\n"
            print(text, terminator: "")
            if let out { try text.write(to: URL(filePath: out), atomically: true, encoding: .utf8) }
        }
    }
}

private extension Arrangement {
    /// Whether Claude takes a seat: its requests go in the current milestone's ledger.
    var seatsClaude: Bool { planning == .claude || execution == .claude }

    /// Whether a local model drives the room.
    var localExecutor: Bool {
        if case .local = execution { true } else { false }
    }

    /// Whether a local planner writes the plan (I): Clef oversees through the judgment instead.
    var writingLocalPlanner: Bool {
        if case .local(let model)? = planning { model != Engine.clef } else { false }
    }
}
