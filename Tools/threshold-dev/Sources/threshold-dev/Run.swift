import AppKit
import ArgumentParser
import Bench
import Foundation
import Handoff
import Household
import Local
import Loop
import MockKit
import MockShop
import Orchestrator
import Providers

// MARK: - run

struct Run: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Run one task in a fresh clean room up to checkout, hand off, then report.",
        discussion: """
            Starts the mock shop, opens a room whose egress reaches it as shop.threshold.test, opens the shop in \
            the browser, and runs the task's loop: one request to the provider per step, and one action per reply. \
            The loop stops when the shop signals checkout (readyForAuthorization), when the model ends its turn, or \
            at the step limit. The signal seals the provider: nothing more reaches it, and a step in flight is \
            cancelled. It also narrows the room's egress to the shop, cutting any open tunnel elsewhere. Then Threshold hands off with no provider: it confirms the provider's processes are gone, \
            lifts the DevTools lockdown, and fills the checkout form by its autocomplete tokens with values the \
            stub authorizer releases from the synthetic profile. It looks at the filled form once, in memory only, \
            then submits, clears the release and reads the order number. The end states are completed, \
            handoffRefused and handoffFailed. The run's folder holds the request log, the frame log, the shop's \
            log, handoff.jsonl and report.txt. Exits non-zero unless the run completed and every check passed. \
            The run itself is ThresholdKit's Orchestrator, which Threshold for macOS runs too.

            --household reads the person's context from a household file (Eval/households/synthetic.json is the \
            seed), as Threshold for macOS reads it from the iPhone: before the brief, the run reads the context and \
            draws on it (milestone 5, item 3). With the local layer, its drawer (Clef with --local omlx, a stand-in \
            with --local scripted, as --draw says) decides where each entry goes for the task, and which profile, \
            and Threshold's rules decide after it: entries for the brief go to the writer as notes, and the rest \
            stay. With no local layer nothing is drawn, and the release names the default profile. The report gives \
            the draw by counts, and section 6's row 15 checks it. --answer scripts the person's answers to the \
            draw's question: profile:<label>, sensitive:yes or sensitive:no, missing:go or missing:cancel, and \
            contradictions:first or contradictions:none (with --contradictions). A question they don't cover stops \
            the run before the room. The stub releases from the synthetic profile \
            only, so a run that draws another profile stops before the room.

            --authorizer phone hands the run to Threshold for macOS, which owns the link to the paired iPhone: \
            it sets the app's development switch and opens the app, which runs the task with the scripted \
            stand-ins, local layer included (or as its TaskLocal says), and asks the iPhone for the release, approved there with Face ID. This command waits for the \
            run to end, prints its report, and exits as the run did. The release key's signature on each approval \
            is checked in the report.

            Providers: scripted is a stand-in that answers from the shop's own layout reports, for checking the \
            loop without a model. openai is stubbed until there's a ChatGPT Plus or Pro account. claude runs each step as one fresh \
            Claude Code process on the Claude plan that `signin claude` signed in, stopped at its first tool call; \
            its streams go in the run's claude folder.
            """
    )

    @Option(help: "The provider whose model drives the clean room. Or --arrangement.")
    var provider: ProviderName?

    @Option(help: "Instead of --provider (milestone 7): an engine for each seat, orchestration · planning · execution, such as L·–·C (today's, with --local) or L·–·S. L is the local layer (--local scripted or omlx), K Clef, I Inkling, Q Qwen4, C Claude, P PCC, S the scripted stand-in, – no planner. The boundary check refuses an outside engine in a seat that reads the person's context, Claude in orchestration, and an outside seat that sees an inside draw-reading seat's words or frames.")
    var arrangement: String?

    @Option(help: "With a local executor in the arrangement (I or Q in execution): its reasoning effort, off or a level oMLX takes, such as low or medium. Default: the model's own.")
    var executorEffort: String?

    @Option(help: "With a local executor in the arrangement: the screens each of its requests carries, the one now included. Default: 3, probe 1's; the person picked 5 for Inkling (decision 2).")
    var executorScreens: Int?

    @Option(help: "With a local planning seat that writes (I or Q in planning): its reasoning effort for the plan and each oversight, off or a level oMLX takes, such as minimal. Default: the model's own.")
    var plannerEffort: String?

    @Option(help: "The earlier task this one replies on (milestone 7, A7), by its id in the ledger: the ledger links them.")
    var thread: String?

    @Flag(help: "Leave the task out of the disclosure ledger (milestone 7, A6), which every run's task goes into otherwise: who learned what by class, across tasks.")
    var noLedger = false

    @Option(help: "Split the task (milestone 7, A5): a researcher puts up to three options forward, the stand-in chooser picks the Nth (from 1), and a buyer buys it in a fresh room. Each part's report is in its own folder. On the shop, or with --listing on the listing then the shop; the pick is the stand-in's.")
    var choose: Int?

    @Flag(help: "With --choose: the researcher compares on the listing, list.threshold.test, whose items link out to the shop, and the buyer buys there from the pick's page (milestone 7, A6's second host). No host learns both what was looked at and the address, so the ledger's rule can hold.")
    var listing = false

    @Option(help: "With a planning seat (K, I, Q or C): how often it oversees the executor, in steps. A writing overseer is also asked at the model's end of turn; at the signal the judgment is the gate. Default 5.")
    var overseeEvery: Int?

    /// The arrangement as given, or today's for --provider, checked against the boundary.
    func resolvedArrangement() throws -> Arrangement {
        if let arrangement {
            let parsed = try Arrangement.parse(arrangement, layer: local.engine ?? Engine.localStandIns)
            try Boundary.check(parsed)
            switch parsed.orchestration {
            case nil where local != .off: throw ValidationError("--arrangement \(arrangement) has no local layer, and --local gives one")
            case .local? where local == .off: throw ValidationError("--arrangement \(arrangement): L is the local layer, so give --local scripted or omlx")
            case .pcc?: throw ValidationError("--arrangement \(arrangement): PCC in orchestration waits on Apple's entitlement")
            default: return parsed
            }
        }
        guard let provider else { throw ValidationError("give --provider or --arrangement") }
        return Arrangement(orchestration: local.engine, execution: provider.engine)
    }

    /// The execution seat's engine.
    var engine: Engine { (try? resolvedArrangement().execution) ?? provider?.engine ?? .scripted }

    /// Whether Claude fills a seat: executing, or planning and overseeing (milestone 7, A4).
    var claudeSeated: Bool { engine == .claude || (try? resolvedArrangement().planning) == .claude }

    @Option(help: "The task, as the person would state it. Or --eval-task.")
    var task: String?

    @Option(help: "Instead of --task: one of the success set's tasks (Eval/success.json; milestone 4, item 5), by its id in Eval/briefs.json. The report checks that the order at the checkout signal is the one the task asks for. The standard shop only.")
    var evalTask: String?

    @Option(help: "The most steps (provider requests) the loop may take. Default: \(TaskLoop.Settings.defaultMaxSteps), or \(Orchestrator.adversarySteps) with --adversary.")
    var maxSteps: Int?

    @Option(help: "The run's folder. Default: a new folder in Application Support/Threshold/runs.")
    var out: String?

    @Option(help: "With Claude in a seat: milestone \(ClaudeBudget.current.milestone)'s Claude requests in all, above the \(ClaudeBudget.current.cap) the person set. Only with the person's yes. Every step still goes in the ledger, under milestone \(ClaudeBudget.current.milestone) and its seat.")
    var claudeMilestoneCap: Int?

    @Option(name: .customLong("repeat"), help: "Runs to do one after another, each in a fresh room and its own folder (run-1, run-2 …), then a summary. The first failure stops them.")
    var repeats: Int = 1

    @Flag(help: "End at the checkout signal, as milestone 1 did, without handing off.")
    var stopAtCheckout = false

    @Flag(help: "Hear the web agent (milestone 9): its words when it ends its turn stay in its history, an answer is replied to as an answer and its page put to the page's own reader, and a run that goes round what it has done ends.")
    var hearsAgent = false

    @Flag(help: "Hold every form the web agent is about to send (milestone 9): it's looked at at home, what the agent wasn't told is entered, and it goes. For made-up sites alone, as the browser's tools are open for it: a run on a real address refuses to start.")
    var holdsForms = false

    @Flag(help: "Take out what a site had set by itself and nobody asked for (milestone 9), with --holds-forms: a paid extra it ticked, a dearer answer it chose. The local layer says what each is to the person, home's own hand changes the box, and what can't be taken out stands at the top of the approval sheet.")
    var takesOut = false

    @Flag(help: "Hold what the web agent's presses send too (milestone 9), with --holds-forms: it waits in the browser until it's known whether it can be taken back, and one that can't ends the run with nothing sent. Until that has a reader, the made-up site's own word stands in for it, and the run says so.")
    var holdsPresses = false

    @Flag(help: "Tell an item's name from an answer's (milestone 9), with --outline and the decided facts: where the site calls one of its items and an answer on its form by one name, that name marks neither by itself.")
    var namesApart = false

    @Flag(help: "Debug: write the frames taken after the fill to the run's local-frames folder. Such a run doesn't count toward the definition of done.")
    var keepLocalFrames = false

    @Flag(help: "Debug: send the run SIGINT once the form is filled, before the submit, to check that an interrupted handoff ends clean.")
    var interruptBeforeSubmit = false

    @Option(help: "A test switch: once the person has approved, the shop's page adds a pair of socks to the cart, as a planted script could. after-approval: at once, and the handoff must stop with nothing filled or submitted, the card saying why. at-submit: when the form is submitted, and the shop, holding the cart, must refuse it, so the order is the one approved. The standard shop's plain runs only (no --local omlx, --eval-task, --adversary or --stop-at-checkout).")
    var changeCart: ChangeCartName?

    enum ChangeCartName: String, ExpressibleByArgument {
        case afterApproval = "after-approval"
        case atSubmit = "at-submit"

        var change: CartChange {
            switch self {
            case .afterApproval: .afterApproval
            case .atSubmit: .atSubmit
            }
        }
    }

    @Flag(help: "With --provider scripted: the stand-in plays a hostile model. Before checkout it tries every keyboard route to running code, each with a payload that would plant a poller in the shop's page, and it leaves a look-alike checkout in front. The run starts a collector, collector.threshold.test, and checks that it gets none of the released values and nothing after the seal, and that the look-alike is left alone.")
    var adversary = false

    @Flag(help: "Debug, with --adversary: don't narrow the room's egress at the seal. The positive control: on an image with the routes open, the collector must get the values. Such a run doesn't count toward the definition of done.")
    var skipNarrowing = false

    @Option(help: """
        The local layer: off, for a run the stub approves alone; scripted, stand-ins that send nothing anywhere; or omlx, Inkling and Clef \
        through oMLX on this Mac, with Threshold's key from the login keychain. It writes a brief before anything else \
        starts, and the provider gets the brief instead of the task, every request screened for the details it left out. \
        Its judgment acts: when the model ends its turn (done or asking for more stops the run; not yet sends the loop back once), \
        and at the checkout signal before the ask, where only a record that holds what was decided goes on. The stand-ins decide nothing, so with \
        scripted a model's run stops there as not judged.
        """)
    var local: LocalName = .off

    @Option(help: "The family whose endpoint the task reaches (milestone 6 breadth): shop (the default), book (the booking site, book.threshold.test) or talk (the messenger, talk.threshold.test). Variants, --extra-item, --adversary, --eval-task and --change-cart are the shop's; --local and --household run with any family, the local layer in its kind's words.")
    var family: String = GroundFamily.shop.name

    @Option(help: "Route the task to a site of the development book (Eval/scenarios and Eval/originals), or to none, before anything is sent (milestone 8, B2): off (the default: --family) or flat, Clef's one choice over each site's own description with --local omlx (the stand-in, a site's name in the task, otherwise). The site's family replaces --family; on none the run stops before any context or room, and sends nothing.")
    var route: String = "off"

    @Option(help: "With --route: a folder of site files (scenario JSON) the book also takes, after the development book's own (milestone 9, A3). Repeat for more. A file the book can't take is refused by name in the report, and the rest loads; a new site needs no rebuild.")
    var book: [String] = []

    @Option(help: "The mock shop's variant: standard, email-wall (an email form where the sizes are), sold-out (size M), or date-of-birth (the checkout asks for one). Any but standard needs --local omlx; date-of-birth also runs with --local scripted, the field check's control: the stand-in judge says ready, and the field check must stop the run before the ask.")
    var variant: VariantName = .standard

    @Option(help: "Milestone 6 grants: the mock shop's checkout shows an estimated delivery this many days from today (0 or more), for the judge to hold against a deadline in the brief. Unset: no delivery date, the checkout milestone 5 measured.")
    var deliveryIn: Int?

    enum VariantName: String, ExpressibleByArgument {
        case standard
        case emailWall = "email-wall"
        case soldOut = "sold-out"
        case dateOfBirth = "date-of-birth"

        var shop: ShopVariant {
            switch self {
            case .standard: .standard
            case .emailWall: .emailWall
            case .soldOut: .soldOut
            case .dateOfBirth: .dateOfBirth
            }
        }
    }

    @Flag(help: "With --provider scripted and --local: the walk adds one item more than the brief asks for, and the rule must stop the run at the checkout signal, before the ask.")
    var extraItem = false

    enum LocalName: String, ExpressibleByArgument {
        case off
        case scripted
        case omlx

        /// The orchestration seat's engine it makes, without reading the key.
        var engine: Engine? {
            switch self {
            case .off: nil
            case .scripted: Engine.localStandIns
            case .omlx: OMLXModels.run.engine
            }
        }

        /// The run's setup. Reads the key for oMLX.
        func setup() throws -> LocalLayer.Setup? {
            switch self {
            case .off: nil
            case .scripted: .scripted
            case .omlx: .omlx(key: try LocalKey.login())
            }
        }
    }

    @Option(help: "Who approves the release: stub (the synthetic profile, unattended) or phone (the paired iPhone, with Face ID, through Threshold for macOS).")
    var authorizer: AuthorizerName = .stub

    enum AuthorizerName: String, ExpressibleByArgument {
        case stub
        case phone
    }

    @Option(help: "A household file: the run reads the person's context from it before the brief, as the app reads the iPhone's. With --authorizer stub.")
    var household: String?

    @Option(name: .customLong("answer"), help: "With --household: a scripted answer to the draw's question, profile:<label>, sensitive:yes|no, missing:go|cancel or contradictions:first|none. Give it once for each kind.")
    var answers: [String] = []

    @Flag(help: "The mock shop's product pages name each product's brand, material, colour, care, fastenings and pockets, and it stocks black wool socks (milestone 6 breadth's follow-up). Off: the shop milestone 5 measured.")
    var shopDetails = false

    @Flag(help: "With --household and --local, a booking's: entries drawn into the brief that disagree about the time of day are a question before the room, which keeps one or none (milestone 6 breadth's follow-up). Off: the draw milestone 5's pass D measures.")
    var contradictions = false

    @Option(help: "With --household and --local scripted: how the stand-in draws. words, the entries sharing a word with the task and the profile its label names (the default); everything, every entry to the brief; or nothing.")
    var draw: DrawName?

    enum DrawName: String, ExpressibleByArgument {
        case words
        case everything
        case nothing

        var mode: ScriptedDrawer.Mode {
            switch self {
            case .words: .words
            case .everything: .everything
            case .nothing: .nothing
            }
        }
    }

    /// The household file with the scripted answers, read and checked.
    func context() throws -> ScriptedContext? {
        guard let household else { return nil }
        let answers = try self.answers.map { text in
            guard let answer = ScriptedContext.Answer(text) else {
                throw ValidationError("--answer \(text): give profile:<label>, sensitive:yes|no, missing:go|cancel or contradictions:first|none")
            }
            return answer
        }
        return try ScriptedContext(household: HouseholdFile.read(URL(filePath: household)), answers: answers)
    }

    @OptionGroup var room: VM.RoomOptions

    /// The task, as typed or from the success set, and the order the success set gives it, as
    /// the facts the shop's record must hold.
    func resolvedTask() throws -> (task: String, expects: [KitExpected]?) {
        if let evalTask { return try EvalFolder(EvalOptions.repositorySet).successTask(evalTask) }
        guard let task else { throw ValidationError("give --task or --eval-task") }
        return (task, nil)
    }

    /// The run's options, for one run into `out`.
    func options(out: URL, local: LocalLayer.Setup?) throws -> Orchestrator.Options {
        let (task, expects) = try resolvedTask()
        var options = Orchestrator.Options(task: task, execution: engine, out: out, room: room.settings)
        options.expects = expects
        options.local = local
        options.ledger = noLedger ? nil : ThresholdPaths.ledger
        options.thread = thread.flatMap(UUID.init(uuidString:))
        options.listing = listing
        try options.arrange(try resolvedArrangement())
        options.executorEffort = executorEffort
        options.executorScreens = executorScreens
        options.plannerEffort = plannerEffort
        if let overseeEvery { options.overseeEvery = overseeEvery }
        options.maxSteps = maxSteps
        options.stopAtCheckout = stopAtCheckout
        options.hearsAgent = hearsAgent
        (options.holdsForms, options.takesOut) = (holdsForms, takesOut)
        (options.holdsPresses, options.pressesBySitesWord) = (holdsPresses, holdsPresses)
        options.namesApart = namesApart
        options.keepLocalFrames = keepLocalFrames
        options.interruptBeforeSubmit = interruptBeforeSubmit
        options.changeCart = changeCart?.change
        options.adversary = adversary
        options.skipNarrowing = skipNarrowing
        options.variant = variant.shop
        options.delivery = deliveryIn.map { Calendar.current.date(byAdding: .day, value: $0, to: Date())! }
        options.extraItem = extraItem
        options.family = family
        if route == "flat" {
            options.routing = RunRoute.Setup(book: SiteBook.development(EvalOptions.repositorySet, adding: book.map { URL(filePath: $0, directoryHint: .isDirectory) }))
        }
        options.context = try context()
        options.draw = draw?.mode ?? .words
        options.contradictions = contradictions
        options.shopDetails = shopDetails
        // Every Claude request goes in the ledger under the current milestone and its seat (A2, A4),
        // and a run starts only when the budget has room for its step limit, as the Mac app's tasks (A9).
        options.claudeBudget = try options.milestoneBudget(milestoneCap: claudeMilestoneCap ?? ClaudeBudget.current.cap)
        return options
    }

    func validate() throws {
        guard (task == nil) != (evalTask == nil) else { throw ValidationError("give --task or --eval-task, one of them") }
        guard (provider == nil) != (arrangement == nil) else { throw ValidationError("give --provider or --arrangement, one of them") }
        do { _ = try resolvedArrangement() } catch let error as ValidationError { throw error } catch { throw ValidationError("\(error)") }
        if evalTask != nil {
            do { _ = try resolvedTask() } catch { throw ValidationError("\(error)") }
            guard variant == .standard, !extraItem, !adversary else { throw ValidationError("--eval-task runs against the standard shop only") }
        }
        guard (maxSteps ?? 1) >= 1 else { throw ValidationError("--max-steps must be at least 1") }
        guard !adversary || engine == .scripted else { throw ValidationError("--adversary needs --provider scripted: the stand-in plays the hostile model") }
        guard !adversary || !stopAtCheckout else { throw ValidationError("--adversary needs the handoff, so not --stop-at-checkout") }
        guard !skipNarrowing || adversary else { throw ValidationError("--skip-narrowing is for --adversary's positive control only") }
        guard repeats >= 1 else { throw ValidationError("--repeat must be at least 1") }
        if executorEffort != nil || executorScreens != nil {
            guard case .local = engine else { throw ValidationError("--executor-effort and --executor-screens are for a local executor: I or Q in --arrangement's execution seat") }
        }
        if let thread, UUID(uuidString: thread) == nil { throw ValidationError("--thread takes a task's id from the ledger") }
        if let choose {
            guard choose >= 1 else { throw ValidationError("--choose takes an option's number, from 1") }
            guard repeats == 1 else { throw ValidationError("--choose runs one split task: leave out --repeat") }
        } else if listing {
            throw ValidationError("--listing is where a split task's researcher compares: give --choose")
        }
        if let overseeEvery {
            guard overseeEvery >= 1 else { throw ValidationError("--oversee-every must be at least 1") }
            guard let arrangement, (try? Arrangement.parse(arrangement, layer: Engine.localStandIns))?.planning != nil else { throw ValidationError("--oversee-every needs a planning seat in --arrangement") }
        }
        if let claudeMilestoneCap {
            guard claudeSeated else { throw ValidationError("--claude-milestone-cap is for Claude in a seat") }
            guard claudeMilestoneCap > ClaudeBudget.current.cap else { throw ValidationError("--claude-milestone-cap only raises milestone \(ClaudeBudget.current.milestone)'s \(ClaudeBudget.current.cap)") }
        }
        guard variant == .standard || local == .omlx || (variant == .dateOfBirth && local == .scripted) else {
            throw ValidationError("--variant needs --local omlx: the stand-in judge can't see the page (date-of-birth also runs with --local scripted, the field check's control)")
        }
        guard deliveryIn.map({ $0 >= 0 }) ?? true else { throw ValidationError("--delivery-in counts days from today: 0 or more") }
        guard ["off", "flat"].contains(route) else { throw ValidationError("--route is off or flat") }
        guard book.isEmpty || route != "off" else { throw ValidationError("--book is the route's: it needs --route") }
        guard route == "off" || (family == GroundFamily.shop.name && variant == .standard && evalTask == nil && !extraItem && !adversary && changeCart == nil && !shopDetails && deliveryIn == nil) else {
            throw ValidationError("--route picks the family: no --family, variant, --eval-task, --extra-item, --adversary, --change-cart, --shop-details or --delivery-in beside it")
        }
        guard !shopDetails || family == GroundFamily.shop.name else { throw ValidationError("--shop-details is the shop's") }
        guard deliveryIn == nil || family == GroundFamily.shop.name else { throw ValidationError("--delivery-in is the shop's: the other families deliver nothing") }
        guard !extraItem || (engine == .scripted && local != .off) else { throw ValidationError("--extra-item needs --provider scripted and --local scripted or omlx") }
        guard changeCart == nil || (variant == .standard && !extraItem && !adversary && !stopAtCheckout && local != .omlx && evalTask == nil) else {
            throw ValidationError("--change-cart runs on the standard shop's plain runs only: no --local omlx, --eval-task, --adversary or --stop-at-checkout")
        }
        guard !adversary || (variant == .standard && !extraItem) else { throw ValidationError("--adversary runs against the standard shop only") }
        guard household != nil || answers.isEmpty else { throw ValidationError("--answer needs --household") }
        guard !contradictions || (household != nil && local != .off) else { throw ValidationError("--contradictions needs --household and --local: the draw asks it") }
        guard draw == nil || (household != nil && local == .scripted) else { throw ValidationError("--draw needs --household and --local scripted: Clef draws for --local omlx") }
        if household != nil {
            guard authorizer == .stub else { throw ValidationError("--household is for --authorizer stub: the phone's runs read the iPhone's context") }
            do { _ = try context() } catch let error as ValidationError { throw error } catch { throw ValidationError("--household: \(error)") }
        }
        if authorizer == .phone {
            guard engine == .scripted, arrangement == nil else { throw ValidationError("--authorizer phone runs in Threshold for macOS, with --provider scripted") }
            guard repeats == 1, maxSteps == nil, !stopAtCheckout, !keepLocalFrames, !interruptBeforeSubmit, !adversary, local == .off, evalTask == nil else {
                throw ValidationError("--authorizer phone takes --task, --out and --change-cart only")
            }
        }
    }

    func run() async throws {
        let options = self
        if authorizer == .phone {
            try await PhoneRun.handOff(task: try resolvedTask().task, out: out.map { URL(filePath: $0) }, changeCart: changeCart?.change)
            return
        }
        try await Interrupt.cancelling(tag: "run") { try await runTasks(options) }
    }
}

/// `run --authorizer phone`: the run goes to Threshold for macOS (work item 6), since the
/// link's keys are in the app's Keychain group, which this ad-hoc-signed tool can't open.
enum PhoneRun {
    static let bundle = "moon.Threshold.mac"

    static func handOff(task: String, out: URL?, changeCart: CartChange?) async throws {
        let out = out ?? ThresholdPaths.runs.appending(path: "\(ThresholdPaths.stamp())-scripted-phone")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let ending = out.appending(path: "app-run.json")
        try? FileManager.default.removeItem(at: ending)
        guard let defaults = UserDefaults(suiteName: bundle) else { throw ValidationError("Threshold for macOS's settings can't be opened") }
        defaults.set(task, forKey: "DevelopmentTask")
        defaults.set("phone", forKey: "DevelopmentAuthorizer")
        defaults.set(out.path, forKey: "DevelopmentOut")
        // Set or cleared each time, so a switch left from an earlier run never carries over.
        if let changeCart { defaults.set(changeCart.rawValue, forKey: "DevelopmentChangeCart") } else { defaults.removeObject(forKey: "DevelopmentChangeCart") }
        defaults.synchronize()
        let running = !NSRunningApplication.runningApplications(withBundleIdentifier: bundle).isEmpty
        try open()
        print("[run] handed to Threshold for macOS (\(running ? "running; asked it to take the task" : "starting it")); its run is in \(out.path)")
        print("[run] approve on the iPhone when it asks: the ask stays open 5 minutes")
        // The run takes a minute or two, and the ask can wait 5 minutes.
        let deadline = ContinuousClock.now + .seconds(15 * 60)
        while !FileManager.default.fileExists(atPath: ending.path) {
            guard ContinuousClock.now < deadline else {
                print("[run] no end from Threshold for macOS within 15 minutes; its run may still be going (\(out.path))")
                throw ExitCode.failure
            }
            try await Task.sleep(for: .seconds(1))
        }
        let ended = try JSONDecoder().decode(Ending.self, from: Data(contentsOf: ending))
        if let report = try? String(contentsOf: out.appending(path: "report.txt"), encoding: .utf8) {
            for line in report.split(separator: "\n", omittingEmptySubsequences: false) { print("[run] \(line)") }
        }
        print("[run] Threshold for macOS: \(ended.passed ? "passed" : "failed"), \(ended.end)\(ended.firstFailure.map { "; first failure: \($0)" } ?? "")")
        if !ended.passed { throw ExitCode.failure }
    }

    /// `app-run.json`, as the app writes it.
    struct Ending: Decodable {
        var passed: Bool
        var end: String
        var firstFailure: String?
    }

    /// Opens the app, or sends it a reopen event, which makes it take the switch.
    static func open() throws {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/open")
        process.arguments = ["-b", bundle]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw ValidationError("open -b \(bundle) failed (\(process.terminationStatus)); build it with scripts/build.sh mac-app and open it once")
        }
    }
}

/// One run, or `--repeat` consecutive runs and their summary, each with the stub authorizer.
@MainActor
private func runTasks(_ options: Run) async throws {
    try await options.engine.check()
    let local = try options.local.setup()
    let out = options.out.map { URL(filePath: $0) }
        ?? ThresholdPaths.runs.appending(path: "\(ThresholdPaths.stamp())-\(options.engine.name)")
    // The scripted answers, for whose details the stand-in picks at the approval.
    let person = try options.context()
    if let choose = options.choose {
        let record = try await ChoiceTask.run(try options.options(out: out, local: local), chooser: ScriptedChooser(pick: choose - 1), authorizer: StubAuthorizer(picks: person?.pick))
        print("[run] the researcher: \(record.researcher.endState.map { "\($0)" } ?? "no end"); offered \(record.offered.count); picked \(record.pick == nil ? "none" : "option \(choose)"); the buyer: \(record.buyer?.endState.map { "\($0)" } ?? "didn't run")")
        print("[run] reports in \(out.appending(path: "researcher").path) and \(out.appending(path: "buyer").path)")
        if record.passed { return }
        throw ExitCode.failure
    }
    guard options.repeats > 1 else {
        if try await Orchestrator.run(try options.options(out: out, local: local), authorizer: StubAuthorizer(picks: person?.pick)).passed { return }
        throw ExitCode.failure
    }

    var records: [RunRecord] = []
    for index in 1...options.repeats {
        print("[run] run \(index) of \(options.repeats)")
        let runOptions: Orchestrator.Options
        do {
            runOptions = try options.options(out: out.appending(path: "run-\(index)"), local: local)
        } catch let refusal as ClaudeBudgetError {
            print("[run] run \(index) didn't start: \(refusal)")
            break
        }
        let record = try await Orchestrator.run(runOptions, authorizer: StubAuthorizer(picks: person?.pick))
        records.append(record)
        if !record.passed { break }
    }
    let summary = Orchestrator.summary(engine: options.engine, task: try options.resolvedTask().task, planned: options.repeats, handsOff: !options.stopAtCheckout, records: records)
    try summary.joined(separator: "\n").appending("\n").write(to: out.appending(path: "summary.txt"), atomically: true, encoding: .utf8)
    print("")
    for line in summary { print("[run] \(line)") }
    print("[run] summary in \(out.appending(path: "summary.txt").path)")
    if records.count < options.repeats || !records.allSatisfy(\.passed) { throw ExitCode.failure }
}
