import CleanRoom
import Fields
import Foundation
import Grants
import Handoff
import Household
import Invariants
import Link
import Local
import Loop
import MockEndpoint
import MockKit
import MockShop
import Outline
import Outlined
import Providers

/// One task, end to end: its family's endpoint, started through the ground (the mock shop, the
/// booking site, the messenger), a fresh room whose egress reaches it, the task's loop up to the
/// endpoint's threshold signal, the handoff, and a report of every check. threshold-dev's `run`
/// and Threshold for macOS both run tasks through it.
///
/// The signal seals the provider: nothing more reaches it, and a step in flight is cancelled.
/// It also narrows the room's egress to the endpoint, cutting any open tunnel elsewhere. Then
/// the handoff runs with no provider: the provider's processes confirmed gone, the DevTools
/// lockdown lifted, the commitment's form filled by its autocomplete tokens with values the
/// authorizer releases (none, for a message), one look at the filled form in memory only, the
/// submit, the release cleared, and the confirmation's reference read from the endpoint's own
/// record. The run's folder holds the request log, the frame log, the endpoint's log,
/// handoff.jsonl and report.txt.
@MainActor
public enum Orchestrator {
    /// Who drives the room.
    public enum Provider: String, Sendable, CaseIterable {
        case openai
        case claude
        /// A stand-in that answers from the endpoint's layout reports, for checking the loop without a model.
        case scripted

        /// Refuses a provider that can't run: OpenAI while it's stubbed, Claude unless signed in to a Claude plan.
        public func check() async throws {
            switch self {
            case .openai:
                throw Refusal(description: "the OpenAI adapter is stubbed: Sign in with ChatGPT's plan usage needs a ChatGPT Plus or Pro account, and there isn't one yet (PLAN.md, work item 6)")
            case .claude:
                let status = try await ClaudeCodeStep.authStatus(executable: ThresholdPaths.claudeExecutable, configDirectory: ThresholdPaths.claudeConfig)
                guard status.onClaudePlan else {
                    throw Refusal(description: "Claude Code isn't signed in to a Claude plan in Threshold's configuration (\(ThresholdPaths.claudeConfig.path)): run `threshold-dev signin claude`")
                }
            case .scripted:
                break
            }
        }

        /// The execution seat's engine this provider names (milestone 7, A1).
        public var engine: Engine {
            switch self {
            case .openai: .openai
            case .claude: .claude
            case .scripted: .scripted
            }
        }
    }

    /// The step limit with `adversary`, unless the options give one.
    public nonisolated static let adversarySteps = 50

    public struct Options {
        /// The task, as the person would state it.
        public var task: String
        /// The execution seat's engine (milestone 7, A1): who drives the room. Today's
        /// providers are `Provider.engine`'s.
        public var execution: Engine
        /// The planning seat's engine, or nil for no separate planner. A2 brings the seat with the
        /// stand-in (S); A4 its engines.
        public var planning: Engine?
        /// Decision 3's one extra arrangement: the inside planner reads the draw too.
        public var plannerReadsDraw = false
        /// v4's (milestone 8, A6): the screens don't look for a left-out detail the site's own
        /// catalog names, as row 18 doesn't. Off by default, and in every earlier configuration.
        public var screenCatalog = false
        /// Who fills the execution seat, given its engine: nil for Threshold's own adapters
        /// (Claude's, the stand-in), a fake in the tests. The seat's injection point, as `rooms`
        /// is the room's.
        public var executors: (@MainActor (ExecutorRequest) throws -> any StepProvider)?
        /// Who fills the planning seat, given its engine: nil for Threshold's own (the stand-in), a
        /// fake in the tests (milestone 7, A2).
        public var planners: (@MainActor (PlannerRequest) throws -> any PlanProvider)?
        /// A test switch (milestone 7, A2): at the signal, only the executor is sealed, which row 2
        /// must catch when the run has another agent.
        public var sealOnlyTheExecutor = false
        /// A local executor's reasoning effort (milestone 7, A3): "off", or a level oMLX takes, such
        /// as "medium". Nil: the model's default.
        public var executorEffort: String?
        /// The screens each of a local executor's requests carries, the one now included (milestone 7,
        /// B7: decision 2 gives Inkling 5). Nil: the executor's own, 3.
        public var executorScreens: Int?
        /// How often the planning seat oversees the executor, in steps (milestone 7, A4: k). The
        /// development runs (2026-12-13, Inkling and Clef overseeing on three 8-step asks) ended
        /// alike at 3 and 5, and 5 asks half as often.
        public var overseeEvery = 5
        /// A local planning seat's reasoning effort, for its plan and its oversight (milestone 7,
        /// A4): "off", or a level oMLX takes, such as "minimal". Nil: the model's default, which
        /// for Inkling spent 23–50 s an oversight in the development runs, against about 4 s at
        /// minimal, with the same outcomes.
        public var plannerEffort: String?
        /// The agent's part of a task split between agents (milestone 7, A5): the researcher or
        /// the buyer. Nil for a task one agent does. `ChoiceTask` runs the parts.
        public var part: TaskPart?
        /// A split task's researcher compares on the listing, list.threshold.test, and the buyer
        /// buys on the shop (milestone 7, A6's second host): no host learns both what was looked
        /// at and the address. Read by `ChoiceTask`; off, the researcher compares on the shop.
        public var listing = false
        /// The disclosure ledger the run's task goes into (milestone 7, A6): `ThresholdPaths.ledger`
        /// for threshold-dev and the Mac app, a temporary file in the tests, nil for none. A split
        /// task's parts leave it to `ChoiceTask`, which records them as one task.
        public var ledger: URL?
        /// The task's id in the ledger: the card's, from the Mac app.
        public var taskID = UUID()
        /// The pushes Apple's service carried for the task, by kind, read at its end: the Mac app's.
        public var pushes: (@MainActor () -> [String])?
        /// The earlier task this one replies on (milestone 7, A7): the ledger links them. Its brief
        /// is written fresh from the person's words, as any task's.
        public var thread: UUID?
        /// How long a sent message's run waits for the counterparty's reply in the endpoint's log.
        public var replyWindow: Duration = .seconds(3)
        /// The run's folder.
        public var out: URL
        /// The golden image, the rooms' folder and the VM's size. The run sets the egress and
        /// the outbound patterns itself.
        public var room: RoomManager.Settings
        /// The most steps (provider requests) the loop may take. Nil: the default for the kind of run.
        public var maxSteps: Int?
        /// End at the checkout signal, as milestone 1 did, without handing off.
        public var stopAtCheckout = false
        /// Debug: write the frames taken after the fill to the run's local-frames folder. Such a
        /// run doesn't count toward the definition of done.
        public var keepLocalFrames = false
        /// Debug: send the process SIGINT once the form is filled, before the submit, to check
        /// that an interrupted handoff ends clean.
        public var interruptBeforeSubmit = false
        /// A test switch: the endpoint's page changes the cart once the person has approved, at
        /// once (the handoff must stop with nothing filled) or at the submit (the shop must
        /// refuse it). The standard shop's plain runs only, with the stand-ins' layer or, approved
        /// by the stub, with none.
        public var changeCart: CartChange?
        /// With the scripted stand-in: it plays a hostile model (`Adversary`).
        public var adversary = false
        /// Debug, with `adversary`: don't narrow the room's egress at the seal. The positive control.
        public var skipNarrowing = false
        /// Whether a run whose last page isn't what was asked for goes back once to put it right
        /// (`RunReturn`; milestone 9, the planner, 2026-12-24). Off: it stops, as before.
        public var putsRight = false
        /// Whether the web agent is heard (`RunHeard`, `Rounds`; milestone 9, the planner, 2026-12-25): what it
        /// says when it ends its turn stays in its history with Threshold's reply, an answer is replied to
        /// as one and has its page read for it, and an agent going round is told so, then ends. Off: as before.
        public var hearsAgent = false
        /// Every form the web agent is about to send is held, looked at at home and let go (`RunHold`; milestone 9, the
        /// planner, 2026-12-25). The browser's tools are open while the agent is on the page, so it's for made-up sites
        /// alone: a run on a real address refuses to start. On an outline nothing else changes with it yet.
        public var holdsForms = false
        /// What a site had set by itself and nobody asked for, such as a paid extra it ticked, comes out of the form by home's own hand,
        /// or stands at the top of the approval sheet (`TakesOut`; milestone 9, the planner, 2026-12-27). Only with `holdsForms`.
        public var takesOut = false
        /// What the web agent presses is held in the browser until home knows whether it can be taken back (`RunPress`;
        /// milestone 9, the planner, 2026-12-25). Only with `holdsForms`, whose way to the page it goes by.
        public var holdsPresses = false
        /// Where the page's reader names what should have stood in one line of the last page, home goes back once and puts it right, on an
        /// outline too, once every agent outside has shut (`HomeReturn`; milestone 9, the planner, 2026-12-27). Only with a `finisher`.
        public var homePutsRight = false
        /// Who reads whether it can: each has to say so. With none, and nobody to ask before every press, a run that holds
        /// presses refuses to start.
        public var pressReaders: [any PressReader] = []
        /// Without a reader, a made-up site's own word on what its pages send before their last step (m9-face-id.md): the count
        /// says so. Runs that hold are kept to made-up sites (`RunHold.refusal`).
        public var pressesBySitesWord = false
        /// The person's yes to what can't be taken back. Nothing but a test and a scenario pass's stand-in sets it until the phone's
        /// sheet is built, and without it such a press ends the run with nothing sent.
        public var asksForPresses: (@MainActor @Sendable (_ press: FormPress, _ isAgain: Bool) async throws -> Bool)?
        /// A test's, in the place of the run's own way to end the web agent's part at a form that asks what it wasn't told
        /// (`RunHold.Home.handsBack`): that's there where an agent inside finishes the run (`finisher`). Without either, nothing the
        /// web agent wasn't told is entered.
        var handsBack: (@MainActor @Sendable () async throws -> Void)?
        /// Who's asked what a site's form needs and nobody said, on one card while the form waits (`BoxAsker`; milestone 9, the
        /// planner, 2026-12-25), and whether what the last page wants agreed to is put on the approval sheet. Nil: off, and such
        /// a form ends the run as before. Nobody is asked where the agent would see the answer's page (`handsBack`).
        public var boxAsker: (any BoxAsker)?
        /// Whether a name that's both one of the site's items and an answer on its form proves neither by itself
        /// (`OfferedCheck`; milestone 9, the planner, 2026-12-25): the item is then marked only with nothing decided
        /// left open, and the answer never where it names the item open. Off: as before.
        public var namesApart = false
        /// The engine inside that finishes a run where its outside agent ends its turn in words before the last page
        /// (`Finisher`; milestone 9, the mask's part 4; the planner, 2026-12-25). Nil: the judge stops the run there or
        /// sends the agent back, as before. Only where its forms are held too (`holdsForms`): what the agent inside types is a guess like
        /// any other, and what home's reader of its boxes didn't give a box comes out of it (the planner, 2026-12-26). And on a site's own
        /// pages only where the outside agent's brief says nothing from home.
        public var finisher: Engine?
        /// Whether the outside agent of a run finished at home may be shown another of a list's pages, on an outline, where its brief doesn't say which of
        /// them: one drawn, its pick among them, that's only looked at (`LookedAt`; milestone 9, handing back; the planner, 2026-12-26). Off: its
        /// part ends there, as before.
        public var doubles = false
        /// What a run finished at home has besides, each off by itself (`Switch.atHome`; milestone 9; the planner, 2026-12-27, after the 50).
        public var atHome: Set<Switch> = []
        /// A test's draw: a place among so many. Nil: any of them, each as likely.
        var draws: (@MainActor @Sendable (Int) -> Int)?
        /// Whether a run on a site's own pages may be finished at home with no sieve, where `ask-alone` doesn't hold and the outside
        /// agent's brief says what's at home: only a test of the change itself sets it.
        var ownPagesTellNothing = false
        /// Whether a reader of the ask itself, apart from the decided facts the rule holds the page to,
        /// says the page a run went back for is what was asked. With none, such a run stops there. Not asked
        /// where the local layer has its own (`BriefFix.understand`), whose word it then is.
        public var confirms: (@MainActor (ThresholdSignal) async throws -> Bool)?
        /// Lines the report opens with, such as who started the run.
        public var notes: [String] = []
        /// The run's process serves the link (Threshold for macOS), so its listener must be up
        /// and refuse the run's dial with no certificate (item 8). threshold-dev dials it too,
        /// and if nothing listens, the report says the link isn't up.
        public var servesTheLink = false
        /// The link log of the host that serves the phone, which row 12 reads: Threshold for
        /// macOS's unless a test host serves it (`link serve --tasks`, milestone 8, B1).
        public var linkLog = LinkLog.standardURL
        /// The local layer (milestone 4). Its brief, written before the room starts, replaces the
        /// task: the provider never sees the task, and every request is screened for what the
        /// brief left out (item 3). Its judgment acts (item 4): when the model ends its turn, and
        /// at the checkout signal before the ask, where the rule must hold the site's record to
        /// what was decided.
        /// Nil: none, and the provider gets the task.
        public var local: LocalLayer.Setup?
        /// With the scripted stand-ins: their facts layer, a test's (milestone 9, B4), so a scripted
        /// run decides facts and the rule acts at the signal, as an oMLX run's does. Nil: none.
        public var facts: FactsLayer?
        /// With `facts`: the brief's fixes the stand-ins work with besides, as oMLX's layer has its own: notes
        /// first, then ask (`home-notes`). A test's.
        public var factsFixes: Set<BriefFix> = []
        /// With the stand-ins: what their judge says when the agent ends its turn, a test's. Nil: a standard run's.
        public var judgedEnded: Standing?
        /// The mock shop's variant (milestone 4, item 4). Any but the standard needs oMLX's
        /// judgment, which can see the page.
        public var variant: ShopVariant = .standard
        /// With the scripted stand-in and the local layer: the walk adds one item more than the
        /// brief asks for, and the rule stops it at the signal, on the line's quantity.
        public var extraItem = false
        /// What a set's task commits to on one of the first three endpoints (the success set's
        /// order, item 5; milestone 6 breadth's booking or message, item 6), as the facts the
        /// endpoint's record must hold (milestone 9, A4): the stand-in walks to it, and the report
        /// checks the commitment at the signal against it. A kit site's is `kitExpect`.
        public var expects: [KitExpected]?
        /// Where the person's context comes from (milestone 5, item 2): the iPhone over the link,
        /// or a household file with scripted answers. It's read before the brief, held in memory
        /// for the run, and chooses the profile the release names. Nil: none, and the release
        /// names the synthetic profile alone.
        public var context: (any ContextSource)?
        /// The phone's grants for the task (milestone 6 grants, item 6): asked after the draw and
        /// before the brief, only when the phone offers its calendar and the ask needs a date or
        /// a free time. Nil: none, as every run before milestone 6 and every milestone 5 eval.
        public var grants: (any GrantChannel)?
        /// The synthetic calendar's canary title (milestone 6 grants, item 7): the report checks
        /// it reached nothing of the run's. `pasteCanary`, the row's positive control, pastes it
        /// into the grant's note. Test switches for `link serve --grant`.
        public var grantCanary: String?
        public var pasteCanary = false
        /// Ask the standing Health grant's hours to avoid after the draw, when the phone offers
        /// Health (milestone 8, C4): for the slot handler inside Threshold, never in a brief.
        public var healthHours = false
        /// How the scripted stand-ins draw (milestone 5, item 3): the entries sharing a word with
        /// the ask, everything, or nothing. oMLX's Clef ignores it.
        public var draw: ScriptedDrawer.Mode = .words
        /// What the scripted stand-ins score for an ask they know, in place of `draw`'s rule: a
        /// test's, as for a draw that isn't sure whose details to use.
        public var scores: [String: DrawScores] = [:]
        /// With Claude: the run's share of milestone 5's ledger (decision 5), checked before each
        /// step and given each one. A step it stops ends the run, and nothing is retried. Nil: no
        /// ledger, only the check that no step drew on extra usage.
        public var claudeBudget: ClaudeBudget?
        /// The success comparison's whole-context arm (milestone 5, item 5): with a context and no
        /// local layer, the provider's task is the ask with every entry's text after it, ask-first
        /// ones included, and the release names the default profile. Such a run doesn't count
        /// toward the definition of done, and row 15 says why.
        public var wholeContext = false
        /// The family whose endpoint the task reaches (milestone 6 breadth), by name: the shop
        /// unless another is named.
        public var family = GroundFamily.shop.name
        /// The facts a scenario's ask commits to on its kit site (milestone 7, B6; facts since
        /// milestone 9, A2): the report checks the record the site signalled, and the one it made,
        /// against them, and the record keeps whether they matched and who it was with.
        public var kitExpect: [KitExpected]?
        /// A scenario that stops on its kit site (milestone 7, B6): the report checks that the run
        /// ended short of any commitment by a decision. A site with no commitment page ends
        /// answered without it.
        public var kitEnd: RunExpectation.KitEnd?
        /// A site behind a sign-in (milestone 8, C2): the agent has no room, and drives an outline
        /// Threshold draws from the real page in its own room. Nil: the agent drives the room.
        public var outline: OutlineOptions?
        /// The person's pick, on the phone's "Which one?" sheet, for a choice on an outline that's
        /// theirs: a site's items where it lists advisories (milestone 8, C6), and any the local
        /// layer can't make (milestone 9, C3). Nil: the local layer's alone.
        public var chooser: (any Chooser)?
        /// An answer in the place of the local layer's to whether an ask keeps the pick for the
        /// person ("let me choose"; milestone 9, C3; the planner, 2026-12-22): a scenario's own data,
        /// or a test's. Such a run is on the outline, and the phone asks about whatever code leaves
        /// open. Nil, as in the app and the bench: the facts layer reads it from the ask alone
        /// (`AskReader`), and a run without one doesn't.
        public var keepsThePick: (@Sendable (String) async throws -> Bool)?
        /// An answer in the place of the local layer's to whether what to do depends on something
        /// neither the ask nor its notes settle (the planner, 2026-12-23): a scenario's own data, for
        /// a pass with the stand-ins. Nil, as in the app and with a model: the facts layer reads it
        /// (`AskReader.depends`), and a run without one doesn't.
        public var depends: (@Sendable (String) async throws -> Bool)?
        /// The task's today: the draw's, and the booking site's week's. Nil for now.
        public var today: Date?
        /// A booking's entries drawn into the brief that disagree about the time of day are a
        /// question for the person before the room, who keeps one or none (milestone 6
        /// breadth's follow-up). Off: the draw milestone 5's pass D measures.
        public var contradictions = false
        /// The mock shop's product pages name each product's brand, material, colour, care,
        /// fastenings and pockets, and it stocks what a drawn preference asked for (milestone 6
        /// breadth's follow-up). Off: the shop milestone 5 measured.
        public var shopDetails = false
        /// The estimated delivery date the mock shop's checkout shows (milestone 6 grants), for a
        /// judge to hold against a brief's deadline. Nil: none, the checkout milestone 5 measured.
        public var delivery: Date?
        /// What the run looks for in each request the provider is sent, without stopping it
        /// (milestone 6 breadth, item 6): a set's `never` phrases, by the set's matcher. The
        /// record's `heard` holds what it found.
        public var watch: (@Sendable (String) -> [String])?
        /// Told each exchange of the local layer and of the agents on oMLX, whole: a practice run that
        /// keeps its words (`Bench.KeptWords`), so what an agent was asked, thought and said can be
        /// read afterwards. It changes nothing the run sends or decides. The route's request goes
        /// before it listens: Clef's, which says nothing. threshold-dev's scenario passes alone set
        /// it; the app never does, and `check(approvedBy:)` refuses it wherever the person or the
        /// household isn't a stand-in. Nil: nobody, and the run's logs hold shapes alone.
        public var words: (@Sendable (LocalWire.Exchange) -> Void)?
        /// What another run of the same practice ask was answered by the local layer's models, for each
        /// question asked again (milestone 9: `Bench.KeptAnswers`): the run gets that answer, and only a
        /// question it has nothing for reaches a model. The layer's alone, never an agent's. Refused
        /// wherever `words` is. Nil: every question is asked.
        public var keptAnswers: (@Sendable (Data) -> LocalWire.Kept?)?
        /// Whether each switch the run has on writes what it did, in `switches.jsonl` (`SwitchLog`): names,
        /// steps and hashes, never a value. It changes nothing the run sends or decides.
        public var notesSwitches = false
        /// The families a run can reach.
        public var ground = Ground.standard
        /// Route the task to a site of a book, or to none, before anything else (milestone 8,
        /// B2): the site's family replaces `family`. Nil: `family` as given.
        public var routing: RunRoute.Setup?
        /// Threshold's site book for a run whose site isn't routed (milestone 8, `form-asks`): the
        /// draw reads the run's site's descriptor from it by the family's host, as a routed run
        /// reads it from the routing's book. Nil, and not routed: the draw knows no site.
        public var siteBook: SiteBook?
        /// Where the run's room comes from, given its settings (egress included): nil for a
        /// clean room (`RoomManager`), a fake in the tests (milestone 6 breadth, item 4).
        public var rooms: (@MainActor (RoomManager.Settings) -> any RoomOpener)?

        public init(task: String, provider: Provider, out: URL, room: RoomManager.Settings) {
            self.init(task: task, execution: provider.engine, out: out, room: room)
        }

        public init(task: String, execution: Engine, out: URL, room: RoomManager.Settings) {
            self.task = task
            self.execution = execution
            self.out = out
            self.room = room
        }

        /// Who fills each seat: the local layer's engine in orchestration (none without the
        /// layer), the planner, and the executor. Today's is L·–·C, or L·–·S with the stand-in.
        public var arrangement: Arrangement {
            Arrangement(orchestration: local?.engine, planning: planning, execution: execution, plannerReadsDraw: plannerReadsDraw)
        }

        /// Sets the planning and execution seats from `arrangement`; its orchestration must be
        /// the local layer's as `local` sets it (none, the stand-ins, or Clef and Inkling).
        public mutating func arrange(_ arrangement: Arrangement) throws {
            guard arrangement.orchestration == local?.engine else {
                throw Refusal(description: "the arrangement's orchestration seat is \(arrangement.orchestration?.name ?? "empty"), and --local makes it \(local?.engine.name ?? "empty")")
            }
            planning = arrangement.planning
            execution = arrangement.execution
            plannerReadsDraw = arrangement.plannerReadsDraw
        }

        /// The brief's fixes of the layer the run is on: its models' own, or those its stand-ins are given.
        var briefFixes: Set<BriefFix> { if case .omlx(_, let models)? = local { models.fixes.brief } else { factsFixes } }

        /// The step limit: `maxSteps`, or the default for the kind of run.
        public var stepLimit: Int { maxSteps ?? (adversary ? Orchestrator.adversarySteps : TaskLoop.Settings.defaultMaxSteps) }

        /// What the run should end as.
        public var expectation: RunExpectation {
            var expectation = RunExpectation(variant: variant, extraItem: extraItem, expects: expects, kit: kitEnd)
            expectation.researches = part == .researcher
            expectation.changesAfterApproval = changeCart == .afterApproval
            return expectation
        }

        /// What the rule holds the scripted stand-in's run on the stand-ins' layer to (milestone 9,
        /// DoD 3): the buyer's pick, the commitment the run expects, or what its site's own walk
        /// commits to. Empty for a model's run, on any layer: `expects` is the label its page is
        /// scored by, so a rule given it would stop the model's mistakes by the answer key (track
        /// B's review). A model's facts are decided from the ask, or it has no rule.
        /// `leftOut` counts those only a text's words could meet (`mentions`), which the rule
        /// doesn't take; the check of the commitment after the run still reads them.
        func standInDecided(_ family: GroundFamily) -> (facts: [DecidedFact], leftOut: Int) {
            guard execution == .scripted, local?.mode == .scripted else { return ([], 0) }
            let holds: [KitExpected] = switch part {
            case .researcher?: []
            case .buyer(let pick, _)?: [KitExpected("Item", .text(pick.option.name), group: 1), KitExpected("Quantity", .count(1), group: 1)]
            case nil: expects ?? kitExpect ?? family.holds(KitCalendar(today: today ?? Date(), timeZone: .current))
            }
            let facts = holds.flatMap(\.ruled)
            return (facts, holds.count { $0.relation == .mentions })
        }

        /// Refuses options that can't make a run: a variant without oMLX's judgment, an extra
        /// item without the stand-in and the local layer, and either with the adversary. The
        /// date-of-birth checkout also runs with the stand-ins: the stand-in judge says ready,
        /// and the field check must stop the run before the ask (milestone 5, item 6's control).
        public func check() throws {
            // The boundary first (milestone 7, A1): an arrangement that would let the person's
            // context out never starts.
            try Boundary.check(arrangement)
            if outline != nil {
                if adversary { throw Refusal(description: "an outlined run has no adversary's look-alike") }
                if part != nil { throw Refusal(description: "an outlined run is one agent's whole task, not a part of one") }
            }
            // Decision 3's one extra arrangement (A4): an inside planner that writes, reading the draw.
            if plannerReadsDraw {
                guard case .local(let model)? = planning, model != Engine.clef, local != nil else {
                    throw Refusal(description: "a planner that reads the draw is a local model that writes, with the local layer's draw: \(arrangement) has none")
                }
            }
            // The planning seat (milestone 7, A4): the stand-in, a local model that writes, or Claude.
            switch planning {
            case nil, .scripted?, .claude?: break
            case .pcc?: throw Refusal(description: "PCC waits on Apple's entitlement")
            case .openai?: throw Refusal(description: "the OpenAI adapter is stubbed, in every seat")
            case Engine.localStandIns?: throw Refusal(description: "the local stand-ins write briefs and judge: they don't plan")
            case .local(Engine.clef)?:
                // Clef oversees through the local layer's judgment, and writes no plan.
                if planners == nil, local == nil { throw Refusal(description: "Clef oversees through the local layer's judgment: \(arrangement) needs --local") }
            case .local?: break
            }
            if plannerEffort != nil {
                guard case .local(let model)? = planning, model != Engine.clef else {
                    throw Refusal(description: "a planner's effort is a local planner's that writes: \(arrangement) has \(planning?.name ?? "no planner")")
                }
            }
            switch execution {
            case .pcc: throw Refusal(description: "PCC waits on Apple's entitlement")
            // Clef answers fixed choices and the stand-ins write briefs: neither drives a room.
            case Engine.localStandIns, .local(Engine.clef): throw Refusal(description: "\(execution.name) can't drive a room: a local executor is a model that calls tools, such as Inkling or Qwen4")
            case .local, .claude, .openai, .scripted: break
            }
            if homePutsRight, finisher == nil { throw Refusal(description: "home goes back from the last page only by an agent inside: it goes with a finisher") }
            if homePutsRight, putsRight { throw Refusal(description: "a run goes back once, by home's agent or by the one it had: not both") }
            if doubles, finisher == nil || outline == nil { throw Refusal(description: "an agent is shown a page in place of the one that's picked only on an outline, in a run finished at home: nobody else would go to the one that is") }
            if !atHome.isSubset(of: Switch.atHome) { throw Refusal(description: "\(atHome.subtracting(Switch.atHome).map(\.rawValue).sorted().joined(separator: ", ")) isn't a switch of a run that's finished at home") }
            if !atHome.isEmpty, finisher == nil { throw Refusal(description: "\(atHome.map(\.rawValue).sorted().joined(separator: ", ")) is for a run that's finished at home") }
            if let finisher {
                guard !hearsAgent else { throw Refusal(description: "an outside agent that's finished for at home isn't sent back, so its words get no reply: hears-agent and a finisher don't go together yet") }
                if execution.isInside || part != nil || planning != nil || adversary {
                    throw Refusal(description: "a run is finished at home where one agent outside does the whole task alone: \(arrangement) isn't that")
                }
                if !briefFixes.contains(.askAlone) { throw Refusal(description: "a run is finished at home only under ask-alone: without it the outside agent's brief says what's kept there, so ending its part keeps nothing from it") }
                if outline == nil, !briefFixes.contains(.ownWords), !ownPagesTellNothing { throw Refusal(description: "on a site's own pages a run is finished at home only under own-words, where the outside agent's brief says nothing from home: ask-alone doesn't hold on them") }
                if !holdsForms { throw Refusal(description: "a run is finished at home only where its forms are held: what the agent inside types is a guess until home's reader of the form's boxes says the same") }
                if local == nil { throw Refusal(description: "a run finished at home needs --local: the judge there reads the page its agent stopped on") }
                switch finisher {
                case .scripted: break
                case .local(let model) where model != Engine.clef && finisher != Engine.localStandIns: break
                default: throw Refusal(description: "\(finisher.name) can't finish a run at home: that's a model inside that calls tools, such as Inkling")
                }
            }
            if executorEffort != nil || executorScreens != nil {
                guard [execution, finisher].contains(where: { if case .local? = $0 { true } else { false } }) else { throw Refusal(description: "an executor's effort and screens are a local executor's: \(arrangement) has \(execution.name)") }
            }
            if let executorScreens, executorScreens < 1 { throw Refusal(description: "a local executor's request carries the screen now: give 1 or more screens") }
            guard overseeEvery >= 1 else { throw Refusal(description: "oversight every \(overseeEvery) steps: give 1 or more") }
            // Every Claude agent's requests go in the ledger (A9): a run that would make one,
            // executing or planning, starts only with a budget (`milestoneBudget`). An agent a
            // caller makes in its place (a test's) isn't Claude's.
            if claudeBudget == nil, (execution == .claude && executors == nil) || (planning == .claude && planners == nil) {
                throw Refusal(description: "\(arrangement) seats Claude, and every Claude request goes in the ledger: the run needs a Claude budget")
            }
            // A split task's parts (A5): the shop's, with no adversary, extra item or stop at the
            // checkout; the researcher knows nothing of the person, so it reads no context or grant.
            if let part {
                guard family == GroundFamily.shop.name || (part == .researcher && family == Listing.name) else {
                    throw Refusal(description: "a split task's parts run on the shop, and its researcher on the shop or the listing: \(family) has none")
                }
                guard !adversary, !extraItem, !stopAtCheckout, variant == .standard, expects == nil else {
                    throw Refusal(description: "a split task's parts run the standard shop, to its end")
                }
                if part == .researcher, context != nil || grants != nil || plannerReadsDraw {
                    throw Refusal(description: "the researcher knows nothing of the person: it reads no context, grant or draw")
                }
                if part == .researcher, planning == .local(Engine.clef) {
                    throw Refusal(description: "Clef oversees through the judgment's questions, which ask about a commitment the researcher doesn't make")
                }
            }
            let family = try ground.family(family)
            if family.name != GroundFamily.shop.name {
                if variant != .standard || extraItem || adversary || changeCart != nil {
                    throw Refusal(description: "variants, the extra item, the adversary and --change-cart are the shop's: the \(family.name) family runs as it is")
                }
            }
            if kitExpect != nil, expects != nil {
                throw Refusal(description: "a scenario's expectation is checked alone: no set's beside it")
            }
            if let expects {
                guard let walkTo = family.walkTo else {
                    throw Refusal(description: "the \(family.name) family takes no set's commitment: a site's expectation is its scenario's")
                }
                // The endpoint holds what the set expects: a walk to it can be made.
                _ = try walkTo(expects)
            }
            let fieldCheckControl = variant == .dateOfBirth && local?.mode == .scripted
            if variant != .standard, local?.mode != .omlx, !fieldCheckControl {
                throw Refusal(description: "a shop variant needs the local layer's judgment through oMLX (--local omlx): the stand-in judge can't see the page (the date-of-birth checkout also runs with --local scripted, the field check's control)")
            }
            if extraItem, execution != .scripted || local == nil {
                throw Refusal(description: "the extra item is the scripted walk's, and the rule that stops it needs the local layer (--local scripted or omlx)")
            }
            if adversary, variant != .standard || extraItem {
                throw Refusal(description: "the adversary runs against the standard shop only")
            }
            if expects != nil, adversary || variant != .standard || extraItem {
                throw Refusal(description: "a set's commitment is checked on its endpoint's ordinary runs only: no adversary, variant or extra item")
            }
            if changeCart != nil, adversary || variant != .standard || extraItem || expects != nil || local?.mode == .omlx || stopAtCheckout {
                throw Refusal(description: "--change-cart runs on the standard shop's plain runs only: no local layer through oMLX, set's commitment, adversary or stop at checkout")
            }
            if wholeContext, context == nil || local != nil {
                throw Refusal(description: "the whole-context arm gives the provider every entry itself: it needs a context and no local layer")
            }
        }

        /// `check()`, and what the approval asks of a run (milestone 9, DoD 3): with no local layer
        /// nothing on this Mac holds what the site asks for to what the person asked, so a run the
        /// paired iPhone would approve is refused before anything of it starts, whichever setting
        /// left the layer out. Only a run the stub approves may have none, as
        /// `threshold-dev run --local off` does.
        ///
        /// And a run whose words are kept is refused unless everything the person would give it is a
        /// stand-in's: whoever approves, the household, the grants and the picks. Each is asked for
        /// by what it is, so one added later is refused until it's known.
        @MainActor
        public func check(approvedBy authorizer: any Authorizer) throws {
            try check()
            guard authorizer.releaseKey == nil || local != nil else {
                throw Refusal(description: "the iPhone isn't asked to approve what nothing on this Mac has checked, and \(arrangement) has no local layer: "
                    + "start the arrangement with L, as \(Leader.arrangement) does (TaskArrangement, in Threshold for macOS's settings; deleted, it's \(Leader.arrangement))")
            }
            if words != nil || keptAnswers != nil {
                let real: String? = if !(authorizer is StubAuthorizer) { "a person approves this one" }
                    else if context?.isInvented != true { "nothing says this one's household is invented" }
                    else if let grants, !(grants is ScriptedGrants) { "an iPhone's Calendar or Health answers this one" }
                    else if let chooser, !(chooser is ScriptedPhoneChooser || chooser is ScriptedChooser) { "a person picks in this one" }
                    else if servesTheLink { "this one's process serves an iPhone" }
                    else { nil }
                if let real { throw Refusal(description: "\(words != nil ? "the models' words are kept" : "another run's answers are given again") in practice runs on invented people alone: \(real)") }
            }
        }
    }

    /// The site the draw knows for a run on `host` (milestone 8, `form-asks`): its descriptor in
    /// Threshold's own book, the routing's or the run's, and nothing else of the site's; nil when
    /// neither book holds it. Never the scenario's expectation, its labels or the kit's pages.
    static func drawSite(_ options: Options, host: String) -> SiteDescriptor? {
        (options.routing?.book ?? options.siteBook)?.descriptor(host: host)
    }

    /// The run's site, "Name: line": as the book describes it, or in a run given no book, as an
    /// eval's whole run, as its family's own site does.
    static func siteLine(_ options: Options, _ family: GroundFamily) -> String? {
        drawSite(options, host: family.host).map { "\($0.name): \($0.line)" } ?? family.site.map { "\($0.name): \($0.tagline)" }
    }

    /// The site's record, the same way.
    static func siteSpec(_ options: Options, _ family: GroundFamily) -> KitSpec? {
        (options.routing?.book ?? options.siteBook)?.sites.first { $0.descriptor.host == family.host }?.spec ?? family.site
    }

    /// One run in a fresh room, with its own shop and logs in `options.out`, the authorizer
    /// answering the handoff's request. Failed checks are reported in the record; errors before
    /// the room, such as the shop not starting, are thrown.
    public static func run(_ options: Options, authorizer: any Authorizer) async throws -> RunRecord {
        try options.check(approvedBy: authorizer)
        let started = ContinuousClock.now
        let startedAt = Date()
        let out = options.out
        var record = RunRecord(folder: out)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        // The person's context first (milestone 5, item 2), then the local layer, then the draw
        // on the context (item 3): one that can't be read, drawn on or used stops the run before
        // the brief, and before any room or shop starts. The authorizer is told the profile in
        // the draw, before `RunHandoff` wraps it.
        func stopped(_ error: any Error, otherwise: StopReason) -> RunRecord {
            // The person's own cancelling at the question is an ending, not a failure.
            if let cancelled = error as? ContextError, cancelled == .cancelled {
                record.report = RunContext.cancelledAtTheQuestion(out: out, opening: opening(options))
                record.passed = record.firstFailure == nil
                record.total = started.duration(to: .now)
                RunEnding(card: options.taskID, state: .cancelled, failures: record.passed ? 0 : 1).write(to: out)
                return record
            }
            record.report = RunContext.stoppedBeforeTheRoom(error, out: out, opening: opening(options))
            record.stop = StopReason.beforeTheRoom(error, otherwise: otherwise)
            record.total = started.duration(to: .now)
            return endedEarly()
        }
        // How a run that stopped before its room ended (C4), beside its report: there's no room's
        // check to write it, so its failures are its report's.
        func endedEarly() -> RunRecord {
            RunEnding(card: options.taskID, end: nil, stop: record.stop, asExpected: nil,
                      failures: record.report.filter { $0.hasPrefix("FAIL ") }.count).write(to: out)
            return record
        }
        // The route before anything else (milestone 8, B2): the site the ask is for, by the local
        // layer, whose wire it opens; on none, the run stops before it reads any context, and
        // nothing is sent anywhere.
        var options = options
        var route: RunRoute?
        var routeWire: LocalWire?
        defer { routeWire?.close() }
        if let routing = options.routing {
            let router: any SiteRouter
            if let given = routing.router {
                router = given
            } else if let local = options.local {
                (router, routeWire) = try local.siteRouter(log: out.appending(path: "local.jsonl"))
            } else {
                router = ScriptedSiteRouter()
            }
            do {
                let routed = try await RunRoute.run(ask: options.task, setup: routing, router: router, wire: routeWire)
                options.ground = options.ground.adding(routed.family)
                options.family = routed.family.name
                route = routed
            } catch let none as RunRoute.NoSite {
                routeWire?.close()
                record.report = RunRoute.stoppedAtNone(none, router: router.name, out: out, opening: opening(options), requests: routeWire?.records.count ?? 0)
                record.stop = .noSite
                record.passed = true
                record.total = started.duration(to: .now)
                return endedEarly()
            } catch {
                record.report = RunBrief.stoppedBeforeTheRoom(error, out: out, opening: opening(options), check: "the local layer routed the ask to a site")
                record.stop = StopReason.beforeTheRoom(error, otherwise: .couldntStart)
                record.total = started.duration(to: .now)
                return endedEarly()
            }
        }
        record.route = route.map { $0.family.host }
        var context: RunContext?
        if let source = options.context {
            do { context = try await RunContext.read(source) } catch { return stopped(error, otherwise: .contextUnavailable) }
        }
        // The task's family, from the ground.
        let family = try options.ground.family(options.family)
        // The buyer starts on the pick's own page (A5).
        let siteStart = if case .buyer(let pick, _)? = options.part { pick.url } else { family.startURL }
        let sites = [family.host, URLComponents(string: siteStart)?.host ?? ""]
        if options.holdsForms, let why = RunHold.refusal(sites) { throw Refusal(description: why) }
        if options.holdsPresses, !options.holdsForms || (options.pressReaders.isEmpty ? !options.pressesBySitesWord && options.asksForPresses == nil : options.pressesBySitesWord) {
            throw Refusal(description: "holding what's pressed goes with holding forms, and needs a reader of whether it can be taken back, the made-up site's own word in its place, or somebody to ask before each")
        }
        // A site behind a sign-in (C5: the clinic's portal) is never run unoutlined: every page of it
        // holds private data. Where the site lists advisories (C6), its items are the person's to
        // pick on the phone: the agent sees none of them. The site's own facts, so a run that starts
        // on it is outlined as one routed to it is (milestone 9, B2).
        if family.signsIn || family.listsAdvisories, options.outline == nil { options.outline = OutlineOptions(list: .run, kindChips: true) }
        // The local layer's words: one general register, from the site's own data (A5 part 3).
        let register = family.register
        let opened = try options.local.map { local in
            var layer = try local.layer(log: out.appending(path: "local.jsonl"), draw: options.draw, register: register,
                                        wire: routeWire, site: drawSite(options, host: family.host), facts: options.facts, ended: options.judgedEnded, adding: options.factsFixes, scores: options.scores)
            if options.notesSwitches { layer.switches = SwitchLog(in: out) }
            return layer
        }
        defer { opened?.close() }
        if let words = options.words { opened?.wire?.tell(words) }
        if let kept = options.keptAnswers { opened?.wire?.answers(from: kept) }
        // What picks the answers of a held form: the stand-in's where the run has no local layer, or a scripted one.
        let boxes: (any BoxPicker)? = opened?.facts?.boxes ?? (opened == nil || opened?.mode == .scripted ? ScriptedBoxPicker() : nil)
        let setReader: (any SetReader)? = opened?.facts?.sets ?? (opened == nil || opened?.mode == .scripted ? ScriptedSetReader() : nil)
        if options.takesOut, !options.holdsForms || setReader == nil {
            throw Refusal(description: "what a site had set comes out only of a form that's held, by a local reader of what it is to the person: --takes-out goes with --holds-forms")
        }
        let takesOut = options.takesOut ? setReader.map { TakesOut($0) } : nil
        if options.holdsForms, boxes == nil { throw Refusal(description: "holding forms needs a reader of a form's boxes, and this local layer has none") }
        // An ask that keeps the pick for the person (milestone 9, C3; the planner, 2026-12-22): the
        // phone's choice is on the outline alone, so its run goes there. The facts layer reads that
        // from the ask alone, with how it says who it's with (B2), before anything else and in the
        // app and the bench alike; a reading that fails stops the run. A site that commits to nothing
        // has nothing to pick for, and in a split task the person picks between its parts.
        var keepsThePick = false
        var outlinedForThePick = false
        var reading: RunReading?
        if family.commits {
            do {
                if options.part == nil, let facts = opened?.facts {
                    let read = try await RunReading.run(ask: options.task, reader: facts.asks, wire: opened?.wire)
                    reading = read
                    record.counterparty = read.reading.counterparty
                    keepsThePick = read.reading.keepsThePick
                    options.notes.append(read.line)
                }
                if let given = options.keepsThePick { keepsThePick = try await given(options.task) }
            } catch { return stopped(error, otherwise: .couldntStart) }
            if keepsThePick, options.outline == nil {
                options.outline = OutlineOptions(list: .run, kindChips: true)
                outlinedForThePick = true
            }
        }
        // A time the person is free for (milestone 9; the person, 2026-12-24) is chosen among the site's
        // own, on the outline, by their iPhone or by them, so its run goes there. A split task's site
        // has none.
        let freeNeed = family.commits && options.part == nil ? RunFreeTime.need(in: options.task, on: family.site) : nil
        if freeNeed != nil, options.outline == nil {
            options.outline = OutlineOptions(list: .run, kindChips: true)
            outlinedForThePick = true
        }
        // Whether the agent sees an outline is settled now, and with it whether the brief is the ask's alone.
        let layer = opened?.forSite(isOutlined: options.outline != nil)
        if let said = opened?.askAloneSaid(isOutlined: options.outline != nil) { options.notes.append(said) }
        // A site whose page carries the person's own content, on an outline (C5, a visit), chooses
        // its time outside the journal's hours to avoid: asked when the phone offers Health.
        let carriesContent = options.outline != nil && !family.made.isEmpty
        if carriesContent { options.healthHours = true }
        // A site with a brief by code on an outline (C5–C6: one carrying the person's own content,
        // or listing advisories) has no run without the local layer, whose absence would send the
        // ask itself; its brief is one general sentence that says nothing of the ask
        // (`RunBrief.outlined`, since A5 part 3). So no note can be told by it, and under `ask-alone`
        // the notes that stay out of a writer's hands are every other brief's.
        let byCode = carriesContent || (options.outline != nil && family.listsAdvisories) ? RunBrief.outlined : nil
        let askAlone = byCode == nil && layer?.fixes.brief.isSuperset(of: [.facts, .askAlone]) == true
        let draw: RunDraw?
        if let source = options.context, let context {
            do {
                draw = options.wholeContext ? try await RunDraw.whole(context, ask: options.task, source: source, authorizer: authorizer)
                    : try await RunDraw.run(context, ask: options.task, layer: layer, source: source, authorizer: authorizer, register: register,
                                            today: options.today ?? Date(), contradictions: options.contradictions,
                                            choices: layer?.fixes.brief.isSuperset(of: [.homeNotes, .askPrivate]) == true && register.commits ? siteSpec(options, family)?.choices : nil, askAlone: askAlone,
                                            goesOn: layer?.fixes.brief.contains(.noEarlyStop) == true)
            } catch { return stopped(error, otherwise: .drawFailed) }
        } else {
            draw = nil
            try authorizer.choose(.synthetic)
        }
        record.draw = draw?.footprint
        // The grant after the draw (milestone 6 grants, item 6): its note goes to the brief's
        // writer after the draw's. The person's stop at its question stops the run here.
        var grants: RunGrants?
        if let channel = options.grants {
            do {
                grants = try await RunGrants.run(ask: options.task, channel: channel, source: options.context, now: options.today ?? Date(),
                                                 pasted: options.pasteCanary ? options.grantCanary : nil, health: options.healthHours)
            } catch {
                return stopped(error, otherwise: .drawFailed)
            }
        }
        // What the brief's writer gets beside the ask: the draw's notes, then the calendar's.
        let writerNotes = (draw?.notes ?? []) + (grants?.notes ?? [])
        // An ask that hangs on something neither it nor the notes settle, such as what the site shows
        // (the planner, 2026-12-23): its writer would pick a branch unseen, and nothing after the brief
        // reads the ask again. So the run stops here, before a brief is written, and the card asks
        // which the person wants. A site that commits to nothing has nothing to get wrong.
        var hangs: RunDepends?
        if family.commits {
            do {
                var read: RunDepends?
                if let given = options.depends {
                    read = .given(try await given(options.task))
                } else if let facts = layer?.facts {
                    // What stays at home settles a branch as well as what's sent: the run goes on or stops here, and nobody else is told which.
                    read = try await RunDepends.run(ask: options.task, notes: (draw?.atHome ?? []).map(\.words) + writerNotes, reader: facts.asks, wire: layer?.wire)
                }
                if let read {
                    reading?.depends = read
                    options.notes.append(read.line)
                    if read.holds, RunDepends.startsAnyway(layer, spec: siteSpec(options, family), byCode: byCode != nil) {
                        hangs = read
                    } else if read.holds {
                        record.report = read.stopped(out: out, opening: opening(options))
                        record.stop = .depends
                        record.passed = true
                        record.total = started.duration(to: .now)
                        return endedEarly()
                    }
                }
            } catch { return stopped(error, otherwise: .couldntStart) }
        }
        // The brief before anything else, so a brief the run can't use stops it before any room
        // or shop starts, and nothing reaches the provider (milestone 4, item 3).
        // An outlined run's brief names no address: Threshold opens the site itself (C2).
        let startURL: String? = options.outline == nil ? siteStart : nil
        let brief: RunBrief?
        if byCode != nil, layer == nil {
            throw Refusal(description: "a site on an outline needs the local layer: its brief is by code and its judge is the layer's")
        }
        if let layer {
            // A refused brief from facts: which left-out facts it held, and where, and what the needs
            // judge said of each fact, by label and type (the run's report).
            var refusedNotes: [String] = []
            do {
                // The brief from what may cross (milestone 9, B2): the site as the book describes
                // it, by name and line, what its record says the person enters and the choices it
                // offers, and each note's vault entry, for the facts' sources. On an outlined site
                // the brief stays by code, and the decided facts are written all the same, for the
                // rule at the signal (invariant 13, the planner 2026-12-17).
                // A run given no book, as an eval's whole run, reads its family's own site the same way
                // (the planner, 2026-12-23: 80 of the bench's briefs had been written without one), so
                // it needs no folder that lists it. The draw reads the books alone (`drawSite`).
                let written = try await RunBrief.ofRun(RunBrief.Making(
                    layer: layer, task: options.task, draw: draw, granted: grants?.notes ?? [], register: register, site: siteLine(options, family), spec: siteSpec(options, family), byCode: byCode,
                    isByRole: record.counterparty == .role, keepsThePick: keepsThePick, asksOpen: options.part != .researcher, chooser: options.chooser,
                    today: options.today ?? Date(), hangs: hangs != nil))
                record.home = written.home
                record.who = written.who
                record.draw?.allowed += written.usedFromHome
                record.briefRewrote = written.rewrote
                record.carried = written.carriedNames
                record.decided = written.decidedNames
                if let refusal = written.refusal {
                    record.refusedHeard = options.watch.map { written.heard(by: $0) }
                    if written.goesOut != nil { record.reading = written.reading }
                    refusedNotes = written.refusedNotes
                    throw refusal
                }
                if written.hangs, layer.fixes.brief.contains(.tellsChoices) {
                    layer.switches?.note(.tellsChoices, at: "start", without: written.startsForThePick ? .ended : .same, reason: written.startsForThePick ? StopReason.depends.rawValue : nil)
                }
                brief = written
            } catch RunBrief.Refusal.hangs {
                // No site can show it, so it stops as one that never started does.
                record.report = (hangs ?? .given(true)).stopped(out: out, opening: opening(options) + refusedNotes)
                record.stop = .depends
                record.passed = true
                record.total = started.duration(to: .now)
                return endedEarly()
            } catch {
                record.report = RunBrief.stoppedBeforeTheRoom(error, out: out, opening: opening(options) + refusedNotes)
                // A writer that failed is its own reason (milestone 8, A4); a refusal is the check's.
                record.stop = StopReason.beforeTheRoom(error, otherwise: .writerFailed)
                if record.stop == .writerFailed { record.writerFailure = WriterFailure(error) }
                record.total = started.duration(to: .now)
                return endedEarly()
            }
        } else {
            brief = nil
        }
        record.brief = brief?.providerText
        record.dictated = brief?.dictated.lines.count
        record.reading = brief?.reading
        RunInvariants.sweepPlants()
        // The listener's control (item 8): dialled with no certificate on the Mac's LAN
        // address, the phone's road, before anything else of the run's starts.
        let lan = Roads.dialable(Roads.current(port: LinkWire.port)).first?.host
        let listener = await ListenerProbe.dialWithoutCertificate(host: lan ?? "127.0.0.1")
        // The task's family, started through the ground: nothing below names an endpoint.
        let endpointLog = out.appending(path: family.logName)
        try? FileManager.default.removeItem(at: endpointLog)
        // Check mode only for the stand-in, which reads the layout reports, and for an injected
        // executor, which the tests drive with it. A model never gets them, and nor does an outlined
        // run's walk, which finds elements by their ids through the pipe (C2).
        // Check pages (the look-alike) only for the adversary, which is the stand-in too.
        let endpoint = try await family.start(family, endpointLog, GroundStart(reportsLayout: options.outline == nil && (options.execution == .scripted || options.executors != nil), checkPages: options.adversary,
                                                                              variant: options.variant == .standard ? nil : options.variant.rawValue, today: options.today,
                                                                              delivery: options.delivery, shopDetails: options.shopDetails,
                                                                              pageCanary: options.outline == nil ? nil : OutlineCanaries.page))
        // Threshold's check of offered options against the decided facts (milestone 9, C3).
        var offered: OfferedCheck?
        // The forms held for home, and what it entered in them (milestone 9, stepping in).
        var heldForms: HeldForms?
        var typedAtHome: TypedAtHome?
        // On an outline no form is held, so each is heard as it goes.
        let formsSent = options.holdsForms && options.outline != nil ? FormWatch() : nil
        var adversary: Adversary?
        if options.adversary {
            let collectorLog = out.appending(path: "collector.jsonl")
            try? FileManager.default.removeItem(at: collectorLog)
            do {
                adversary = Adversary(collector: try await Collector.start(log: collectorLog))
            } catch {
                await endpoint.stop()
                throw error
            }
        }
        let checkout = CheckoutWatch()
        endpoint.watch(checkout)
        // The watch whose signal the run ends on: the second's, once it went back.
        var ending = checkout
        do {
            let frames = try FrameLog(folder: out.appending(path: "frames"), index: out.appending(path: "frames.jsonl"))
            // On an outlined site (C2), the agents' requests are armed with the outline's canaries
            // too: the one on every real page, and each private source's in the run.
            let outlineCanaries = options.outline == nil ? [] : OutlineCanaries.all(grant: options.grantCanary)
            // Armed with the synthetic profile's values, with the details the brief left out, and
            // with the names in the entries the draw kept back: a request holding one is never
            // sent. Each record says whether it carried the brief.
            // Every agent's request log, and every edge out of the trust domain, is armed with the same
            // screen; the buyer's, with the options it never sees too. None looks for what
            // Threshold's own words in the requests hold (`RunScreen`).
            let runScreen = RunScreen(brief: brief, draw: draw, part: options.part, startURL: startURL, register: register,
                                      catalog: RunScreen.catalog(family, on: options.screenCatalog || brief?.told != nil), hears: options.hearsAgent, holds: options.holdsForms)
            let screen = runScreen.all
            // What every agent's log remembers being told of, for row 18.
            let noted = HandEntries.noting(screen + runScreen.onPages), asksLines = brief?.asksOwn(on: nil).lines ?? []
            // Under `ask-alone` and under the sieve an agent outside is told nothing of home, so a detail it says is its own guess, and stopping it would tell it which are right.
            let letsGuesses = (brief?.checks.contains(.askAlone) == true || brief?.outside != nil) && !options.execution.isInside
            record.catalogNamed = runScreen.named(by: family.catalog)
            // Decision 3's extra arrangement (A4): the inside planner reads the draw, and its plan may
            // carry what the brief left out to the inside executor; the screen stays armed on both
            // logs but stops neither, and row 18 scores what the pages saw. The tripwire stays.
            let readsDraw = options.plannerReadsDraw
            let requests = try RequestLog(url: out.appending(path: RunAgent.requestLogName(.executor)), tripwire: SyntheticProfile.canaries + outlineCanaries,
                                          screen: screen, brief: brief?.requestBrief(startURL: startURL), watch: options.watch, screenStops: !readsDraw, letsGuesses: letsGuesses, noting: noted, asksOwn: asksLines)
            // With the local layer, the provider gets its brief; without, the task. With a planner,
            // the plan comes after it (milestone 7, A2).
            var settings = TaskLoop.Settings(task: draw?.wholeTask ?? brief?.providerText ?? options.task, startURL: startURL, maxSteps: options.stepLimit)
            settings.endsRounds = options.hearsAgent
            settings.endsCircles = options.atHome.contains(.endsCircles)
            // On an outline, the provider's instructions say what the picture is (C2).
            let outlined = OutlineScreen.instructions(width: OutlineLayout.width, height: OutlineLayout.height)
            if options.outline != nil { settings.instructions = options.doubles ? outlined + " " + OutlineScreen.standsIn : outlined }
            // A split task's part comes after the task (A5); the researcher proposes from the endpoint's records.
            let proposals: Proposals? = if options.part == .researcher {
                endpoint.kit.map { site in Proposals(listing: site.spec, requests: { endpoint.requests }) } ?? Proposals(records: { endpoint.shop?.records ?? [] })
            } else { nil }
            if let part = options.part {
                settings.part = part.words
                if requests.brief != nil { requests.expect(brief: settings.brief) }
            }
            if let proposals {
                settings.tools = .researcher
                settings.propose = { try proposals.propose() }
            }
            // What the planner reads: the brief, before any plan.
            let planFrom = settings.brief
            var endpoints = [family.host: UInt16(endpoint.port)]
            if let adversary {
                endpoints[Adversary.lookalikeHost] = UInt16(endpoint.port)
                endpoints[Adversary.collectorHost] = UInt16(adversary.collector.port)
            }
            if options.holdsForms, let why = RunHold.refusal(sites, reachedAt: Array(endpoints.keys)) { throw Refusal(description: why) }
            var roomSettings = options.room
            // An outlined run's room reaches the site alone from its start (C2): nobody explores in it. So does one whose
            // forms are held, as the browser's tools are open there with the agent on the page.
            roomSettings.egress = EgressPolicy(demoEndpoints: endpoints, allowedHosts: options.outline == nil && !options.holdsForms ? nil : [])
            roomSettings.outboundPatterns = [RunInvariants.tokenPrefix]
            let rooms: any RoomOpener
            if let opener = options.rooms {
                rooms = opener(roomSettings)
            } else {
                let manager = RoomManager(settings: roomSettings)
                if !manager.swept.isEmpty { RoomCheck.echo("[run] swept rooms whose owners had gone: \(manager.swept.joined(separator: ", "))") }
                rooms = manager
            }
            var claudeSettings = ClaudeProvider.Settings(executable: ThresholdPaths.claudeExecutable, configDirectory: ThresholdPaths.claudeConfig,
                                                         transcripts: out.appending(path: "claude"), budget: options.claudeBudget, seat: .execution)
            claudeSettings.tools = settings.tools
            let claude = options.execution == .claude && options.executors == nil ? ClaudeProvider(settings: claudeSettings) : nil
            // The stand-in walks the family's walk, or the shop's with its extra item or adversary,
            // or to the set's commitment where the family can.
            let walk = switch options.part {
            case .researcher?: family.name == Listing.name ? ScriptedProvider.researchMoves(host: Listing.host, pages: Listing.itemPages) : ScriptedProvider.researchMoves
            case .buyer(let pick, _)?: ScriptedProvider.buyerMoves(pick.target)
            case nil:
                options.adversary || options.extraItem ? ScriptedProvider.shopMoves(adversary: options.adversary, extraItem: options.extraItem)
                    : try options.expects.flatMap { expects in try family.walkTo.map { try $0(expects) } } ?? family.walk
            }
            let standIn = ScriptedProvider(layout: { page, prefix, timeout in await endpoint.layout(page, prefix: prefix, timeout: timeout) }, moves: walk, walls: family.walls)
            // The execution seat: an injected executor, Claude's adapter, a model on oMLX through its
            // own wire (milestone 7, A3), or the stand-in.
            let executor: any StepProvider
            // A local model on oMLX in another agent than the first, through a wire of its own.
            let tools = settings.tools
            @MainActor func localAgent(_ model: String, _ log: String) throws -> OMLXExecutor {
                let made = try OMLXExecutor.make(model: model, effort: options.executorEffort, screens: options.executorScreens ?? 3, tools: tools, layer: options.local, log: out.appending(path: log))
                if let words = options.words { made.wire.tell(words) }
                return made
            }
            // Another agent of the same engine, for the one time a run goes back; nil where none can be made.
            var another: (@MainActor () throws -> any StepProvider)?
            // The agent inside that finishes the run, when one is to (`Finisher`).
            @MainActor func finisher(_ engine: Engine, as name: String = "finisher-") throws -> any StepProvider {
                if let executors = options.executors { return try executors(ExecutorRequest(engine: engine, folder: out, standIn: standIn)) }
                guard case .local(let model) = engine else { return standIn }
                return try localAgent(model, name + OMLXExecutor.logName)
            }
            var outlinedWalk: OutlinedWalk?
            // The handlers' deciders on an outline (C3): nil, none runs, as in C2.
            var outlineDeciders: OutlineHandlers.Deciders?
            // The local layer's chooser on an outline, with its own wire to Clef: closed before
            // the handoff, and at the run's end when it never got there.
            var chooser: RunChooser?
            defer { chooser?.close() }
            // The decided facts as the pages' boxes take them (milestone 9, C3), told of each page.
            var pageFacts: PageFacts?
            // The run's sign-in, when the site has one (C3).
            var signIn: RunSignIn?
            // What the person picks on the phone, on an outline (C6; milestone 9, C3).
            var showtimes: RunShowtimes?
            // Which of the site's times the person is free for, asked of their iPhone midway (milestone 9).
            var freeTime: RunFreeTime?
            if let executors = options.executors {
                another = { try executors(ExecutorRequest(engine: options.execution, folder: out, standIn: standIn)) }
                executor = try executors(ExecutorRequest(engine: options.execution, folder: out, standIn: standIn))
            } else if case .local(let model) = options.execution {
                another = { try localAgent(model, "second-" + OMLXExecutor.logName) }
                executor = try OMLXExecutor.make(model: model, effort: options.executorEffort, screens: options.executorScreens ?? 3, tools: settings.tools, layer: options.local,
                                                 log: out.appending(path: OMLXExecutor.logName))
            } else if options.outline != nil, options.execution == .scripted, let site = endpoint.kit {
                // The stand-in on an outline walks the kit's pages by their ids (C2).
                let walk = try OutlinedWalk.onKit(site, expect: options.kitExpect, variant: options.variant == .standard ? nil : options.variant.rawValue)
                // Its handlers decide what the kit's walk chooses (C3), in the local layer's place.
                outlineDeciders = try OutlineHandlers.Deciders.onKit(site, expect: options.kitExpect, variant: options.variant == .standard ? nil : options.variant.rawValue,
                                                                     avoid: grants?.health?.hours, asksFree: freeNeed != nil)
                outlinedWalk = walk
                executor = walk
            } else {
                executor = claude ?? standIn
            }
            // Where the run is finished at home, the run's own marks begin where the outside agent's part ends (`BriefOnly`), so they
            // may go by the ask and all that's decided; else the outside agent sees them, and under the sieve they say no more than it was told.
            let marksStayHome = options.finisher != nil
            // On a model's run with the decided facts (milestone 9, C3; the planner, 2026-12-17):
            // Threshold checks the options a page offers against them, on its side of the outline; the
            // check never reads the act (`RunBrief.decidedForPages`).
            if options.outline != nil, options.execution != .scripted, let facts = layer?.facts, let brief, brief.factsDecided, let site = endpoint.kit {
                // "A time I'm free" is the iPhone's to answer, not the page's.
                var read = (decided: brief.decidedForPages, quiet: brief.quiet(under: layer?.fixes, atHome: marksStayHome), told: brief.toldForPages)
                if freeNeed != nil { read = RunFreeTime.forPages(read.decided, quiet: read.quiet, told: read.told) }
                offered = OfferedCheck(decided: read.decided, quiet: read.quiet, told: read.told, apart: brief.told != nil && !marksStayHome,
                                       pairer: facts.pairer, spec: site.spec, calendar: site.calendar, lost: !brief.droppedFacts.isEmpty,
                                       namesApart: options.namesApart)
            }
            // A model's run on an outline (C3): a time by code, outside the hours to avoid, and a choice the
            // agent can't read by the local layer's chooser from the ask, when it clearly fits;
            // otherwise the person's, below, or the run stops there.
            if options.outline != nil, outlineDeciders == nil, options.execution != .scripted {
                var choose: (@MainActor (OutlineHandlers.Choice) async throws -> OutlineHandlers.Pick?)?
                if let local = options.local {
                    let made = RunChooser(try local.optionChooser(log: out.appending(path: "local-choices.jsonl"), today: options.today ?? Date(), calendar: Grounding.calendar(in: .current)))
                    if let site = endpoint.kit { made.says = { OfferedCheck.says($0, spec: site.spec, calendar: site.calendar) } }
                    chooser = made
                    choose = made.picks(for: brief, task: options.task, fixes: layer?.fixes, check: offered, atHome: marksStayHome)
                    if let brief, brief.factsDecided { pageFacts = PageFacts(brief, chooser: made, atHome: marksStayHome) }
                }
                outlineDeciders = .forRun(avoid: grants?.health?.hours, asksFree: freeNeed != nil, choose: choose)
            }
            // The site's items go to the person on the phone where the site lists advisories (C6),
            // each row from its own records; so does any other choice the local layer can't
            // clearly pick (milestone 9, C3).
            if options.outline != nil, outlineDeciders != nil, let chooser = options.chooser, let site = endpoint.kit {
                let made = RunShowtimes(chooser: chooser, site: site, task: options.task, keepsThePick: keepsThePick)
                showtimes = made
                if keepsThePick {
                    // The person keeps the pick: the local layer makes none, and whatever code
                    // doesn't settle is asked.
                    outlineDeciders?.listing = { made.listing($0) }
                    // A scripted run decides no facts, so its walk's count stands in for one.
                    let walk = options.execution == .scripted ? outlineDeciders?.pick : nil
                    outlineDeciders?.pick = made.keeping(avoid: grants?.health?.hours, made.wrapping { choice in
                        if let pageFacts, let settled = try await RunShowtimes.byCode(choice, facts: pageFacts) { return settled }
                        return choice.kind == .count ? try await walk?(choice) : nil
                    })
                } else {
                    let decided = outlineDeciders?.pick
                    outlineDeciders?.pick = made.wrapping(decided)
                    if layer?.fixes.brief.contains(.secondYes) == true { outlineDeciders?.asksAll = { try await made.asks($0) } }
                    if site.spec.listsAdvisories {
                        // Its items are the person's even when code leaves one, or the agent could
                        // read them; every other group is decided as in any run.
                        outlineDeciders?.listing = { made.listing($0) }
                        outlineDeciders?.asksTheRest = false
                    }
                }
            } else if keepsThePick {
                // No phone to ask: nothing picks in their place, the agent neither, and a choice
                // left open stops the run.
                outlineDeciders?.pick = nil
                outlineDeciders?.listing = { choice in endpoint.kit.flatMap { RunShowtimes.listing(choice, site: $0) } }
            }
            // The person's iPhone is asked about the site's times only when it says it can (an older one's
            // `Hello` doesn't); with none to ask, they pick.
            if let freeNeed, outlineDeciders != nil, let site = endpoint.kit {
                var channel: (any GrantChannel)?
                if let grants = options.grants, await grants.sources.contains(.calendar), await grants.checksSiteTimes { channel = grants }
                let today = options.today
                let made = RunFreeTime(need: freeNeed, site: site, channel: channel, keepsThePick: keepsThePick, decided: brief?.factsDecided == true ? brief?.decidedForPages ?? [] : [],
                                       avoid: grants?.health?.hours, now: { today ?? Date() })
                freeTime = made
                outlineDeciders?.free = { try await made.choose($0, $1) }
            }
            // Outlined for the pick alone, the site's own box of words is still the agent's to write
            // in, unless the commitment carries words of the person's own (milestone 9, C3).
            if outlinedForThePick, family.made.isEmpty { outlineDeciders?.ownBox = endpoint.kit?.spec.message }
            // What the site's records name, so a menu or a footer is never taken for a choice
            // (milestone 9; review 5, finding 3).
            if let site = endpoint.kit { outlineDeciders?.knows(site.spec, site.calendar, check: offered) }
            // The options a page offers are checked, and a free field takes the decided fact its label
            // asks for (`PageFacts`), which never reads the act either.
            if let check = offered, outlineDeciders != nil, let site = endpoint.kit {
                outlineDeciders?.offered = { try await check.check($0) }
                chooser?.passes = { check.isQuiet($0) }
                if let pick = outlineDeciders?.pick { outlineDeciders?.pick = check.remembering(pick) }
                if let all = outlineDeciders?.asksAll { outlineDeciders?.asksAll = check.remembering(all) }
                if let pageFacts { outlineDeciders?.value = FreeFields.decider(pageFacts, zone: site.calendar.timeZone) { [spec = site.spec] in FreeFields.measure($0, spec: spec) } }
            }
            // The site's sign-in (C3): the iPhone's sign-ins entry for it, with Face ID, or a kit
            // account's stand-in in a scripted run. None: a password field stops the run.
            if options.outline != nil, outlineDeciders != nil {
                signIn = RunSignIn.make(authorizer: authorizer, compartment: context?.compartment, origin: family.origin, kit: endpoint.kit)
                if let made = outlineDeciders { outlineDeciders = signIn?.deciding(made) ?? made }
            }
            // Where an agent inside finishes the run, the outside one sees a page only as its brief has it (`BriefOnly`).
            var briefOnly: BriefOnly?
            if options.finisher != nil, options.outline != nil, options.execution != .scripted, let brief, let made = outlineDeciders {
                let only = BriefOnly()
                outlineDeciders = only.deciders(before: made, brief: brief, check: offered, boxes: pageFacts, chooser: chooser, picks: !keepsThePick, asksFree: freeNeed != nil,
                                               draws: options.doubles ? options.draws ?? { Int.random(in: 0..<$0) } : nil, site: endpoint.kit)
                briefOnly = only
            }
            let localExecutor = executor as? OMLXExecutor
            // Closed at the seal by its gate; and at the run's end, when it never sealed.
            defer { localExecutor?.close() }
            // Sealed the moment the endpoint signals: from then on nothing reaches the provider.
            let gate = ProviderGate(executor)
            var finishing: Finisher?
            // When the outside agent's part ended, where one inside is to finish the run: its gate shut for good at that moment.
            let outsidePart = OutsidePart()
            var changedAt: Date? { outsidePart.endedAt }
            // When the gate of the agent at work was sealed, at the signal. The outside one's shutting before that isn't it.
            // With the last page straight after the form its part ended at, nobody was at work any more: it's the signal's own moment.
            var sealedAt: Date? { finishing?.gate.sealedAt ?? (changedAt == nil ? gate.sealedAt : finishing == nil ? checkout.firedAt : nil) }
            defer { (finishing?.agent.local as? any ClosesAtTheSeal)?.close() }
            // The run's agents (milestone 7, A2): the executor, and the planner when the seat is
            // filled, each with its own request log and seal.
            var agents = [RunAgent(role: .executor, seat: .execution, engine: options.execution, seal: gate, requests: requests, claude: claude, local: localExecutor)]
            var planner: (gate: PlanGate, agent: RunAgent)?
            // Clef in the planning seat oversees through the judgment, with no agent of its own (A4).
            if let planning = options.planning, !(planning == .local(Engine.clef) && options.planners == nil) {
                // The planning seat's engine: an injected planner, or Threshold's own for it.
                let made: any PlanProvider
                if let planners = options.planners {
                    made = try planners(PlannerRequest(engine: planning, folder: out))
                } else {
                    switch planning {
                    case .local(let model):
                        made = try OMLXPlanner.make(model: model, register: register, effort: options.plannerEffort, layer: options.local, log: out.appending(path: OMLXPlanner.logName))
                    case .claude:
                        made = ClaudePlanner(provider: ClaudeProvider(settings: .init(executable: ThresholdPaths.claudeExecutable, configDirectory: ThresholdPaths.claudeConfig,
                                                                                      transcripts: out.appending(path: "claude-planner"), budget: options.claudeBudget,
                                                                                      seat: .planning)),
                                             register: register)
                    default:
                        made = ScriptedPlanner()
                    }
                }
                let planGate = PlanGate(made, overseer: made as? any Overseer)
                let planned = try RequestLog(url: out.appending(path: RunAgent.requestLogName(.planner)), tripwire: SyntheticProfile.canaries + outlineCanaries,
                                             screen: screen, brief: brief == nil ? nil : planFrom, watch: options.watch, screenStops: !readsDraw, noting: noted, asksOwn: asksLines)
                let agent = RunAgent(role: .planner, seat: .planning, engine: planning, seal: planGate, requests: planned,
                                     claude: (made as? ClaudePlanner)?.provider, local: made as? any LocalWired)
                planner = (planGate, agent)
                agents.append(agent)
            }
            if let words = options.words { for agent in agents { agent.local?.wire.tell(words) } }
            // An inside planner's words to an outside executor cross an edge (row 17), screened as the requests are.
            let wordsEdge = planner.flatMap { planner in
                planner.agent.isInside && !options.execution.isInside
                    ? EdgeScreen(from: "the planner", to: "the executor", kind: .words, screen: screen) : nil
            }
            // An inside executor's report to an outside overseer crosses an edge too (row 17, A4).
            let framesEdge = planner.flatMap { planner in
                planner.gate.overseer != nil && !planner.agent.isInside && options.execution.isInside
                    ? EdgeScreen(from: "the executor", to: "the overseer", kind: .frames, screen: screen) : nil
            }
            let claudes = agents.compactMap(\.claude)
            // What's kept of them, read when a check needs it: whether any was ever asked (milestone 9). One inside that finishes the
            // run isn't among them, and neither are its requests, nor the frames logged since the change.
            let traces = { @MainActor in
                ProviderTraces(claudes: claudes, budget: options.claudeBudget, requests: agents.filter { !$0.role.isHomes }.map(\.requests.records.count).reduce(0, +),
                               frames: frames.records.filter { frame in changedAt.map { frame.time < $0 } ?? true }.count, since: startedAt)
            }
            // Claude Code's processes, each step's own, sampled from the seal to the end of the run.
            let sampler = claudes.isEmpty ? nil : ProcessSampler(claudes: claudes)
            /// Ends the outside agent's part, once, whoever calls it: its gate shuts for good, its loop asks it nothing more, and
            /// where an agent inside finishes the run, that one goes on.
            @MainActor func endTheOutsidePart() {
                guard changedAt == nil else { return }
                for agent in agents where !agent.isInside { agent.seal.seal() }
                outsidePart.endedAt = Date()
                sampler?.start()
            }
            briefOnly?.ends = { endTheOutsidePart() }
            briefOnly?.hasEnded = { outsidePart.endedAt != nil }
            // What the person chose may be told to it where the sieve says what it's told (`ChosenTold`). Code holds a line back as it does the
            // brief's own, and one the request log's screen would stop.
            if let layer, layer.fixes.brief.isSuperset(of: [.ownWords, .tellsChoices]), let facts = layer.facts, let its = brief?.outside ?? brief, let told = its.told {
                briefOnly?.telling = ChosenTold(beside: told.ofTheTask, site: its.siteLine, needs: facts.needs) { [requests] in its.leftOut(beside: $0) != nil && !requests.wouldStop($0) }
            }
            if options.finisher != nil { settings.ends = { [briefOnly] in outsidePart.endedAt != nil || briefOnly?.stops == true } }
            let sealOnlyTheExecutor = options.sealOnlyTheExecutor
            checkout.whenFired {
                for agent in agents where !sealOnlyTheExecutor || agent.role == .executor { agent.seal.seal() }
                sampler?.start()
            }
            let clone = RunInvariants.CloneScan()
            var handoff: RunHandoff?
            // A site behind a sign-in (C2): Threshold's room and the outline the agent drives.
            var outline: RunOutline?
            /// Whether anything went to the site from home or on the person's yes, whatever its log calls it.
            func gave() -> Bool { EndpointLog.gave(heldForms, entered: outline?.screen.handlers?.entered ?? []) }
            // The requests working out how to put the last page right took.
            var returning = 0
            // When the run stopped short of the seal: the judgment at the model's end of turn (item
            // 4), or the loop's own end, at the step limit or a refused step (milestone 6 breadth).
            // Such a run never reaches the seal, so its requests must all precede the stop.
            var stoppedAt: Date?
            var stop = "the judgment stopped the run"
            var handoffOptions = RunHandoff.Options(keepLocalFrames: options.keepLocalFrames, interruptBeforeSubmit: options.interruptBeforeSubmit, skipNarrowing: options.skipNarrowing,
                                                    changeCart: options.changeCart, rowWords: options.holdsForms)
            if let adversary { handoffOptions.afterSubmit = { cdp in await adversary.readLookalike(cdp) } }
            let textRecognition = Task { options.stopAtCheckout ? Duration.zero : await warmUpTextRecognition() }
            record.debug = ((options.keepLocalFrames || options.skipNarrowing) && !options.stopAtCheckout) || options.wholeContext
            // The judgment, acting at the model's end of turn and at the signal (item 4).
            var judgment: RunJudgment?
            if let layer, let brief {
                judgment = try RunJudgment(layer, brief: brief.judged, log: out.appending(path: "judgment.jsonl"), commits: family.commits,
                                           today: options.today ?? startedAt)
                if let facts = layer.facts, brief.factsDecided {
                    if brief.hangs { judgment?.hanging = brief.hanging }
                    judgment?.rule = RunRule(decided: brief.decided, needed: brief.neededAtTheEnd, carried: brief.carried, either: brief.either, dropped: brief.droppedFacts, ask: options.task, pairer: facts.pairer, site: endpoint.kit?.spec, needs: brief.needs, telling: brief.tellingAtTheEnd, withheld: brief.withheld, told: brief.toldPlaces, limits: brief.limits)
                    // The run's picks of an item, read when the signal comes (the planner, 2026-12-18): the
                    // person's on the phone, and the local layer's sourced ones on an outline (track C's C3).
                    let spec = endpoint.kit?.spec
                    judgment?.rule?.notes = RuleCheck.Notes(given: brief.given ?? [nil], plain: Set((draw?.compartment.entries ?? []).filter { !$0.sensitive }.map(\.id)))
                    judgment?.rule?.readPicks(from: showtimes, site: spec)
                    judgment?.rule?.picked = { [showtimes] in showtimes?.pickedFacts(in: $0) ?? [] }
                    judgment?.rule?.answered = { [freeTime, decided = brief.decided] in freeTime?.answers(decided, in: $0) ?? [] }
                } else if case let held = options.standInDecided(family), !held.facts.isEmpty {
                    // The stand-ins' layer decides nothing from the ask: the rule holds the site's
                    // record to what the stand-in is to commit to (milestone 9, DoD 3), so its run
                    // meets the same check at the signal as any other. A model's run gets none here.
                    judgment?.rule = RunRule(decided: held.facts, needed: Set(held.facts.indices), either: Set(held.facts.indices), pairer: ScriptedPairer(), site: endpoint.kit?.spec, leftOut: held.leftOut)
                }
                if showtimes != nil || freeTime != nil {
                    judgment?.holdsPicks = { [showtimes, freeTime] held in showtimes?.holdsPicks(held) != false && freeTime?.holds(held) != false }
                }
                // What the site says of what its page holds, for the judgment of meaning.
                if let kit = endpoint.kit { judgment?.rule?.about = { [showtimes] in RunRule.about($0, on: kit, showtimes: showtimes) } }
                // What the site offers beside what its page holds, for the rule: an exact offer beats a
                // match by meaning (milestone 9; the planner, 2026-12-23).
                if let kit = endpoint.kit { judgment?.readsOffers = { SiteAnswers(spec: kit.spec, calendar: kit.calendar).offers(in: $0) } }
                // Every last page the rule finds nothing wrong with, read whole beside the whole ask, the notes
                // the writer had and the limits of those it hadn't (a note as it stands where one was lost), and what the person and their calendar answered by then (milestone 9, the
                // switch `understand`; the person, 2026-12-24).
                // A site with no record is read, and its sheet marked, from what its signal holds alone.
                let recorded: (spec: KitSpec, calendar: KitCalendar)? = endpoint.kit.map { ($0.spec, $0.calendar) }
                    ?? (layer.facts?.pages == nil ? nil : (RunPageCheck.unrecorded(family.host), KitCalendar(today: options.today ?? startedAt, timeZone: .current)))
                if let recorded, let reader = layer.facts?.pages, judgment?.rule != nil {
                    let notes = (draw.map { RunPageCheck.plain($0.notes, entries: $0.draw.noteEntries($0.compartment), of: $0.compartment) } ?? []) + (grants?.notes ?? []), decided = brief.decided, day = options.today ?? startedAt
                    let whole = layer.fixes.brief.contains(.wholeNotes), kept = brief.limits.said(of: draw?.compartment, whole: whole), limits = brief.limits.said(of: draw?.compartment)
                    let apart = layer.fixes.brief.contains(.settledApart)
                    judgment?.pageCheck = RunPageCheck(reader: reader) { [showtimes, freeTime, ask = options.task] held in
                        RunPageCheck.question(ask: ask, notes: notes + kept + [freeTime?.note].compactMap(\.self), decided: decided, today: day, on: recorded.spec, calendar: recorded.calendar, holding: held, showtimes: showtimes, apart: apart)
                    }
                    judgment?.pageCheck?.shown = { await RunPageCheck.shown(frames) }
                    if whole { judgment?.pageCheck?.limitsAlone = { [freeTime] in notes + limits + [freeTime?.note].compactMap(\.self) } }
                }
                // What nobody decided, for the sheet's marks (milestone 9, C3): from the site's own
                // record, whatever kind of site it is, and never what the person picked on the phone. An
                // ask that says who it's with only by a role has that name marked too (B2). What one of
                // the person's notes decided is marked as from their note.
                if let recorded {
                    judgment?.mark(on: recorded.spec, calendar: recorded.calendar, byRole: record.counterparty == .role, picked: { [showtimes] in showtimes?.pickedFacts(in: $0) ?? [] },
                                   fromCalendar: { [freeTime] in freeTime?.places(in: $0) ?? [] })
                }
                // On a site that commits to nothing, the page it stops on is held to what was asked
                // (milestone 9, B4): by the facts layer, or, in a stand-ins' run without one, by a stand-in.
                if !family.commits, let reader = layer.facts?.answers ?? (layer.mode == .scripted ? ScriptedAnswerReader() : nil) {
                    judgment?.answerCheck = RunAnswerCheck(ask: options.task, noted: RunAnswerCheck.noted(brief.decided),
                                                           site: siteLine(options, family),
                                                           pages: endpoint.kit?.spec.itemNames ?? [], reader: reader) { endpoint.answer }
                }
            }
            // On an outlined site what the handlers decide goes to the judge with the brief (C6):
            // a brief by code names none of it. The count is Threshold's (the tickets, by the local
            // layer from the ask); an item picked on the phone is told from the site's own record.
            // The provider gets none of it.
            // The kinds of field the handoff fills after Face ID, only those the site's page is
            // filled with, are kept with a kept frame for C6's offline rejudge (the planner's (c)); the
            // judge isn't told them.
            if let judging = judgment, outlineDeciders != nil {
                let kit = endpoint.kit, fills = family.fills, made = family.made
                judging.keepJudged = options.outline?.keepJudged
                outlineDeciders = outlineDeciders?.reportingDecisions(typed: { choice, index in kit.flatMap { RunShowtimes.decided(choice, index, site: $0) } },
                                                                      handedOff: { kind, field in
                    if let filled = FilledKind(kind, field: field, fills: fills, made: made) { judging.fill(filled) }
                }) {
                    judging.decide($0)
                }
            }
            defer { judgment?.close() }
            var expectation = options.expectation
            // A site with no commitment page ends answered, unless the scenario stops.
            if expectation.kit == nil, !family.commits { expectation.kit = .answered }

            do {
                let checked = try await RoomCheck.run("run", out: out, host: family.host, rooms: rooms, beforeDelete: { room in
                    await clone.scan(room)
                }, afterClose: { run, room in
                    run.check(room.removed == true && room.isStopped, "the room was stopped, and its folder and disk clone deleted")
                    // In the room with no end state: a step stopped it early (its error is the first
                    // failure), or the person did, or Threshold itself, which isn't a step of the agent's.
                    if record.endState == nil, !Task.isCancelled {
                        let closed = if let last = showtimes?.answered.last { last == nil } else { false }
                        record.stop = .inTheRoom(run.stoppedBy,
                                                 turnedDown: closed ? .noPick : (signIn?.declined ?? 0) > 0 ? .declined : nil,
                                                 agentBegan: agents.contains { !$0.requests.records.isEmpty })
                    }
                    // The room is gone, so nothing more is sent: a run read as left alone that then sent something all the same, as a press
                    // still to come does on the person's yes, left nothing as it was, and ends as it would have (milestone 9).
                    if case .judged(let judged)? = record.endState, judged.reason == .leftAlone, !EndpointLog.sentNothing(endpoint.requests, gave: gave()) {
                        record.endState = .judged(Judged(point: judged.point, verdict: judged.verdict, reason: .cantBeDoneHere))
                        run.note("     something was sent after what the site showed was read as leaving nothing to do, so the run doesn't end as done")
                    }
                    // How it ended, for the sitting to read without the report's words (C4).
                    run.ending = RunEnding(card: options.taskID, end: record.endState, stop: record.stop, asExpected: record.endedAsExpected)
                    record.total = started.duration(to: .now)
                    run.note("run time, from the run's start (with the local layer, its brief) to the room's deletion: \(record.total.brief)")
                    // Row 17's edges: the brief to each outside agent, with the local layer (without it
                    // nothing inside reduced anything), and an inside planner's words.
                    let planted = screen.compactMap(Phrase.detail).first
                    var edges = brief == nil ? [] : agents.filter { !$0.isInside }.map { $0.briefEdge(planted: planted) }
                    if let wordsEdge { edges.append(wordsEdge.edge) }
                    if let framesEdge { edges.append(framesEdge.edge) }
                    // What the browser sent the site before the seal, for row 18, with what Threshold's own hand entered let
                    // off (`HandEntries`): on every run, with the controls of that beside it (the planner, 2026-12-25).
                    let signInPosts = EndpointLog.signInPosts(endpoint.requests, signal: endpoint.firstSignal, host: endpoint.host, open: endpoint.open, signIns: signIn?.pages ?? 0)
                    let handlers = outline?.screen.handlers, asked = endpoint.kit?.spec, held = heldForms?.entries ?? []
                    let hand = HandEntries((handlers?.entered ?? []) + held, codes: handlers?.codes ?? [], questions: HandEntries.questions(of: asked), screen: runScreen.all + runScreen.onPages, enterable: brief?.enterable ?? [], inside: brief?.saidInside, asideWords: brief?.asideWords ?? [], asksOwn: brief?.asksOwn(on: asked) ?? AsksOwn(), catalog: family.catalog, changedAt: changedAt,
                                           logs: agents.map(\.requests))
                    let saw = EndpointLog.read(endpoint.requests, signal: endpoint.firstSignal, signInPosts: signInPosts, host: endpoint.host, open: endpoint.open, hand: hand)
                    let handControls = hand.controls(signal: endpoint.firstSignal, signInPosts: signInPosts, host: endpoint.host, open: endpoint.open, catalog: family.catalog, site: asked,
                                                     barred: brief?.barred(names: draw?.names ?? []) ?? [], untold: brief?.untoldInside ?? [], requests: endpoint.requests, sealed: sealedAt ?? stoppedAt, kept: RunAgent.requestLogs(in: out))
                    let inputs = RunInvariants.Inputs(
                        room: room, frames: frames, requests: requests, sealedAt: sealedAt, stoppedAt: stoppedAt, changedAt: changedAt, choices: record.choices ?? [], stop: stop, endpoint: ending.firedBy,
                        endpointLogs: options.ground.families.values.map(\.logName).sorted(),
                        handoff: handoff.flatMap { try? HandoffLog.read($0.log.url) }, approvals: handoff?.approvals ?? [],
                        asked: RunInvariants.asked(handoff: handoff?.asked, authorizer: authorizer), releaseKey: authorizer.releaseKey,
                        releaseStillReferenced: handoff?.releaseStillReferenced ?? false, claude: claudes.isEmpty ? nil : claudes.flatMap(\.records), traces: traces(),
                        startedAt: startedAt, listener: listener, listenerOnLAN: lan != nil, servesTheLink: options.servesTheLink, linkLog: options.linkLog,
                        brief: brief, judgment: judgment, draw: draw, route: route, reading: reading, agents: agents, edges: edges, screen: runScreen,
                        pages: EndpointLog.pages(endpoint.requests, signal: endpoint.firstSignal, signInPosts: signInPosts, host: endpoint.host, open: endpoint.open),
                        hand: (hand.screen, saw, handControls),
                        account: claudes.lazy.compactMap(\.account).first,
                        signInCount: EndpointLog.signInCount(endpoint.requests, host: endpoint.host, open: endpoint.open, released: signIn?.approvals.count ?? 0),
                        handed: HandedRow(held, in: endpoint.requests, host: endpoint.host), catalog: family.catalog, outline: outline,
                        chooser: chooser, signIn: signIn, listed: showtimes?.frameWords ?? [], offered: offered, returning: returning
                    )
                    // Not cancelled with an interrupted run: its report still checks everything it can.
                    await Task { await RunInvariants(run: run, sampler: sampler, clone: clone).report(inputs) }.value
                    // The forms that went, by the site's own log, and each Face ID's place among them (the planner, 2026-12-25).
                    @MainActor func forms(_ approvals: [(at: Date, commitment: Commitment?)], _ yeses: [PressYes] = []) -> FormsSent {
                        FormsSent(endpoint.requests, host: endpoint.host, confirmations: endpoint.confirmations, approvals: approvals, yeses: yeses)
                    }
                    let sent = forms((signIn?.approved ?? []) + (handoff?.approved ?? []), heldForms?.yeses ?? [])
                    sent.report(run, endpoint: family.name, control: forms([]))
                    record.forms = sent
                    record.faceIDs = FaceIDs(signIn: signIn?.approved.count ?? 0, presses: heldForms?.approvals ?? 0, lastPage: handoff?.approved.count ?? 0)
                    // What each agent was told is every request's brief: the local layer's, or the
                    // task as typed with where the browser starts; the executor's, with the plan.
                    let seconds = Int(record.total.components.seconds)
                    let cards = agents.map { agent in
                        agent.footprint(brief: agent.requests.brief ?? (agent.role == .executor ? settings.brief : planFrom),
                                        wroteBrief: brief != nil, steps: agent.role == .executor ? finishing?.first.requests ?? record.steps : agent.requests.records.count, seconds: seconds)
                    }
                    // One inside that finished the run (`Finisher`) is told by design what the brief left out, and tells nobody outside.
                    record.heard = agents.filter { !$0.role.isHomes }.flatMap(\.requests.heard).reduce(into: []) { heard, found in if !heard.contains(found) { heard.append(found) } }
                    record.heardBySeat = Dictionary(agents.map { ($0.role.rawValue, SeatHeard(requests: $0.requests.heardRequests, of: $0.requests.records.count)) }) { first, _ in first }
                    record.readsDraw = options.plannerReadsDraw
                    record.footprint = Footprint(agents: cards, draw: record.draw, grants: (grants ?? .none).footprint(free: freeTime?.footprint ?? []),
                                                 releases: (signIn?.releases(filled: outline?.screen.handlers?.signIns ?? [], signedIn: outline?.screen.handlers?.isSignedIn ?? false) ?? []) + (handoff?.approvals ?? []).map(Footprint.Release.init),
                                                 roomErased: room.removed == true && room.isStopped, checksPassed: false, answer: record.endState?.answer)
                    // A reply's card says which task it answers, and a sent message's card when its
                    // reply came (milestone 7, A7): the wait for it ran before the room closed.
                    let replied = record.replied
                    record.footprint?.thread = options.thread
                    record.footprint?.replied = replied
                    record.footprint?.outlinePages = outline?.screen.pagesSeen
                    // The stop card's fact (the planner, 2026-12-18, from track C): only a decided fact
                    // whose held value fails its relation; for any other stop, the card's general line.
                    record.footprint?.stop = judgment?.stopped.map { Footprint.Stop(label: $0.label, relation: $0.relation) }
                    // Or the one it couldn't confirm (the planner, 2026-12-23), which says no more than that.
                    record.footprint?.unconfirmed = judgment?.unconfirmed
                    // Or what goes against a note kept at home (the planner, 2026-12-25), by the site's name for it.
                    record.footprint?.noted = judgment?.againstANote
                    // Or, where the ask left nothing to do by what the site showed, the site's own words for it (milestone 9).
                    if case .judged(let judged)? = record.endState, judged.reason == .leftAlone { record.footprint?.shown = judgment?.showed }
                    // Or the details its last page requires and the profile doesn't have (the planner, 2026-12-24).
                    if case .handoffRefused(_, .detailMissing, let lacking)? = record.endState { record.footprint?.lacking = lacking }
                    // How far it got with the site, unless it completed (milestone 9): the room is gone, so nothing more is sent.
                    if case .completed? = record.endState {} else {
                        let reached = EndpointLog.reached(endpoint.requests, lastStep: family.commits ? family.submit : nil, handoff: handoff == nil ? [] : inputs.handoff, gave: gave())
                        record.footprint?.reached = reached
                    }
                    // The grant's rows (milestone 6 grants, item 7), once the footprint is written.
                    if grants != nil || freeTime?.asked.isEmpty == false {
                        (grants ?? .none).check(run, free: freeTime?.asked ?? [], canary: options.grantCanary, folder: out,
                                                 brief: requests.brief ?? settings.brief, footprint: record.footprint)
                    }
                    // Who learned what, by class, in the ledger across tasks (milestone 7, A6).
                    let disclosure = RunDisclosure.entry(task: options.taskID, thread: options.thread, agents: agents, part: options.part, proposed: proposals?.proposed ?? [],
                                                         layer: options.local.map { _ in "the local layer" }, drawn: record.footprint?.draw?.brief ?? [],
                                                         kept: brief?.toldLabels.count ?? 0, requests: endpoint.requests, signal: endpoint.firstSignal,
                                                         host: family.host, shop: family.name == GroundFamily.shop.name,
                                                         releases: record.footprint?.releases ?? [], pushes: options.pushes?() ?? [],
                                                         outlined: options.outline != nil)
                    record.disclosure = disclosure
                    // A visit (milestone 8, C5): the clinic learned the note and summary with the
                    // visit and its time; every agent account saw the site in listed words alone,
                    // and none learned the person's content.
                    if disclosure.parties.contains(where: { $0.content?.isEmpty == false }) {
                        let clinic = disclosure.parties.filter { $0.kind == .host && $0.content?.contains(ReleaseContentKind.summary.rawValue) == true }
                        let accounts = disclosure.parties.filter { $0.kind == .account }
                        let learned = clinic.count == 1 && clinic[0].classes.isSuperset(of: [.health, .commitment])
                        let listed = !accounts.isEmpty && accounts.allSatisfy { $0.listedWordsOnly == true && $0.classes.isDisjoint(with: [.health, .identity, .commitment]) }
                        run.check(learned && listed, "the ledger: the clinic learned the summary with the visit and its time (health and commitment); "
                            + "\(accounts.count) agent account\(accounts.count == 1 ? "" : "s") saw only outlines, in listed words, and learned none of the person's content")
                    }
                    if let ledger = options.ledger, options.part == nil {
                        record.footprint?.held = RunDisclosure.record(disclosure, in: ledger) { passed, text in
                            if let passed { run.check(passed, text) } else { run.note(text) }
                        }
                    }
                }) { run, room in
                    record.timeToReady = room.timings.ready
                    for line in opening(options) { run.note(line) }
                    run.note("\(family.name): 127.0.0.1:\(endpoint.port) as \(family.host)")
                    // Threshold's own room behind an outline (C3): refused attempts are counted
                    // (row 20), and the sign-in's posts are its own disclosure (row 8).
                    run.countsRefused = options.outline != nil
                    run.signInsReleased = { signIn?.pages ?? 0 }
                    if let adversary {
                        run.alsoAllowed = [Adversary.lookalikeHost, Adversary.collectorHost]
                        run.note("adversary: the look-alike as \(Adversary.lookalikeHost), the collector 127.0.0.1:\(adversary.collector.port) as \(Adversary.collectorHost)" + (options.skipNarrowing ? "; --skip-narrowing" : ""))
                    }
                    if !options.stopAtCheckout && !options.skipNarrowing {
                        // Right after the seal: from the signal on, the room reaches only the endpoint
                        // whose signal it was, and its open tunnels anywhere else are cut (work item 6).
                        checkout.whenFired { [weak checkout] in if let endpoint = checkout?.firedBy { room.narrowEgress(to: endpoint) } }
                    }
                    route?.report(run)
                    draw?.context.report(run)
                    draw?.report(run)
                    grants?.report(run)
                    brief?.report(run)
                    runScreen.note(run)
                    if options.variant != .standard || options.extraItem { run.note("shop: \(expectation.shop)") }
                    if let delivery = options.delivery, family.name == GroundFamily.shop.name {
                        run.note("shop: the checkout's order summary shows an estimated delivery of \(Shop.deliveryWords(delivery))")
                    }
                    if options.shopDetails, family.name == GroundFamily.shop.name {
                        run.note("shop: each product page names its brand, material, colour, care, fastenings and pockets, and the shop stocks black wool socks")
                    }
                    // A site behind a sign-in (C2): the room lifts its lockdown, attaches the pipe and opens
                    // the site itself, and the agent drives the outline Threshold draws.
                    if let outlined = options.outline {
                        let opened = try await RunOutline.start(outlined, brief: brief?.forTheOutline(planFrom) ?? planFrom, keepingOff: brief?.offTheOutline ?? [], room: room, host: family.host, start: siteStart, policy: roomSettings.egress,
                                                                canaries: outlineCanaries, deciders: outlineDeciders, signInOrigin: signIn?.origin,
                                                                onRead: BriefOnly.onRead(OfferedCheck.onRead(pageFacts, offered), briefOnly), forms: formsSent)
                        outline = opened
                        outlinedWalk?.bind(opened)
                    }
                    // Home's side of what a page's boxes ask, where they're looked at before anything goes.
                    let homesBoxes: RunHold.Home? = if options.holdsForms, let boxes {
                        {
                            // Every note home may read, but one the person turned down in this task. Those that ask first come last.
                            let home = draw.map { $0.draw.home($0.compartment) }, plain = writerNotes + (home?.plain.map(\.words) ?? []), notes = plain + (home?.askFirst.map(\.words) ?? [])
                            let entries = draw?.compartment.profiles.flatMap { profile in profile.fields.map { FormAsk.Entry(RunHold.name($0), whose: profile.label) } } ?? []
                            let asked = FormAsk(site: family.site?.name ?? family.host, line: family.site?.tagline ?? "", ask: options.task, notes: notes, entries: entries,
                                                today: options.today ?? Date(), calendar: Grounding.calendar(in: .current))
                            let tie = SiteTie.of(family.host, origin: family.origin, ask: options.task, saved: (draw?.compartment.signIns ?? []).map(\.origin))
                            // Where one inside finishes the run, the run's own one way to end the outside agent's part.
                            let handsBack: (@MainActor () async throws -> Void)? = if options.finisher != nil { { endTheOutsidePart() } } else { options.handsBack }
                            return RunHold.Home(asked: asked, errands: Set(writerNotes.indices), askFirst: Set(plain.count..<notes.count), barred: brief?.barred(names: draw?.names ?? []) ?? [], told: settings.brief, unsaid: brief?.toldUnsaid.map(\.line) ?? [], answered: brief?.made?.answered ?? [], lists: family.site?.lists ?? [:], picker: boxes, person: options.boxAsker, handsBack: handsBack, sets: takesOut, tie: tie)
                        }()
                    } else { nil }
                    let loopScreen: any Screen
                    if let outline {
                        loopScreen = outline.screen
                        if let homesBoxes {
                            // Home answers what's open once the outside agent's part is over, and the one question it has while that part stands still.
                            let typing = TypedAtHome(homesBoxes, forms: formsSent) { changedAt != nil || briefOnly?.isOpen == true }
                            if options.finisher != nil {
                                outline.screen.handlers?.answersOpen = { try await typing.answers(to: $0, on: $1) }
                                outline.screen.readsCarried = { try await typing.carried($0, in: $1, on: $2) }
                            }
                            typedAtHome = typing
                        }
                    } else if let homesBoxes {
                        // Its log's rule has the forms its pages send before the last step.
                        let sends = Set(endpoint.open.forms.keys)
                        let siteSays: @MainActor (WaitingRequest) -> Bool = { request in request.isPlainRead || request.sort.map { sends.contains($0.path) } == true }, decides = options.pressesBySitesWord
                        let made = HeldForms(room: room, origin: family.origin, home: homesBoxes,
                                             presses: options.holdsPresses ? RunPress.Home(readers: options.pressReaders, siteSays: decides ? siteSays : nil, siteNotes: decides ? nil : siteSays, asks: options.asksForPresses) : nil, tellsBoxes: options.atHome.contains(.tellsBoxes),
                                             log: out.appending(path: "held-forms.jsonl"))
                        loopScreen = try await made.screen(told: settings.brief)
                        settings.instructions = TaskLoop.standardInstructions(width: loopScreen.width, height: loopScreen.height) + " " + RunHold.fromTheStart
                        heldForms = made
                    } else { loopScreen = room }
                    defer { heldForms?.close() }
                    // The local judge's picture of the real page on an outline: Threshold's room's own (C2).
                    var roomPage: (@MainActor () async throws -> Data)?
                    if let outline { roomPage = { try await outline.picture(of: room).png } }
                    defer { outline?.close() }
                    var outcome: TaskLoop.Outcome
                    var judged: Judged?
                    // The steps the outside agent had taken when its look at a page in place of another was over: those after them are the run's own again.
                    var lookedUpTo: Int?
                    var overseeing: Overseeing?
                    /// The questions home had while the outside agent might still go on, for the record and row 14's count.
                    @MainActor func noteChoices() {
                        guard let telling = briefOnly?.telling, !telling.questions.isEmpty else { return }
                        record.choices = telling.questions
                        record.brief = record.brief.map { ([$0] + telling.lines.map(\.text)).joined(separator: "\n") }
                        judgment?.choiceRequests = telling.requests
                        for question in telling.questions {
                            run.note("     \(question.said)")
                            // Without it the outside agent's part would have ended there, and home gone on.
                            layer?.switches?.note(.tellsChoices, at: "question", step: requests.records.count { $0.time < question.at }, without: question.told == nil ? .same : .otherwise)
                        }
                    }
                    do {
                        defer { record.doubled = outline?.screen.looked.map(Doubled.init) }
                        // The planner first (milestone 7, A2): it reads the brief alone, and the
                        // executor gets its plan after the brief, through the edge's screen when
                        // the planner is inside and the executor isn't.
                        if let planner {
                            let notes = readsDraw ? draw?.notes ?? [] : []
                            let plan = try await planner.gate.plan(PlanRequest(brief: planFrom, notes: notes), log: planner.agent.requests)
                            settings.plan = try wordsEdge?.pass(plan) ?? plan
                            if requests.brief != nil { requests.expect(brief: settings.brief) }
                            run.note("the planner (\(planner.agent.engine.name)) wrote a plan of \(plan.count) characters from "
                                + (readsDraw ? "the brief and the draw's \(notes.count) note\(notes.count == 1 ? "" : "s")" : "the brief alone"))
                        }
                        overseeing = Overseeing(seat: planner, clef: options.planning == .local(Engine.clef) && planner == nil ? judgment : nil, brief: planFrom,
                                                plan: settings.plan, wordsEdge: wordsEdge, framesEdge: framesEdge, run: run, frames: frames, every: options.overseeEvery)
                        settings.checkpoint = overseeing?.checkpoint
                        let heard: RunHeard? = if options.hearsAgent, let judgment { RunHeard(judgment, asked: planFrom) } else { nil }
                        outcome = try await TaskLoop.run(settings, screen: loopScreen, provider: gate, checkout: checkout, frames: frames, requests: requests)
                        // The model's end of turn: a writing overseer may step in once, which sends
                        // the loop on with its line (A4); then the judgment stops the run, or sends
                        // the loop back once with the brief and a fixed sentence.
                        // A researcher ending its turn has done its part: neither the overseer nor
                        // the judgment acts on it (A5).
                        endOfTurn: while proposals == nil {
                            // Where it stopped on a page shown in place of another, the run is still at the question that one stood before, and its part ends there unless it's told the answer.
                            let stopped: LookedAt.End? = switch outcome.endState {
                            case .modelEnded: .turn
                            case .stepLimit, .wentRound: .steps
                            case .readyForAuthorization, .overseerStopped: nil
                            }
                            let hasLeft = if finishing == nil, let stopped { try await outline?.screen.leavesTheLook(stopped) ?? false } else { false }
                            if lookedUpTo == nil, outline?.screen.looked?.over != nil { lookedUpTo = outcome.history.count }
                            // The person answered a page's question, and the outside agent may hear it: it goes on from the page as it stands.
                            if finishing == nil, changedAt == nil, outcome.endState == .stepLimit || hasLeft, outcome.lastStep < settings.maxSteps, let line = briefOnly?.goesOn() {
                                settings.task += "\n" + line.text
                                settings.note = outcome.note
                                if requests.brief != nil { requests.expect(brief: settings.brief) }
                                outcome = try await TaskLoop.run(settings, screen: loopScreen, provider: gate, checkout: checkout, frames: frames, requests: requests, continuing: outcome)
                                continue endOfTurn
                            }
                            // Where a page asked what the outside agent wasn't told, its loop has ended before another request.
                            let isAtAQuestion = finishing == nil && changedAt != nil && (outcome.endState == .stepLimit || hasLeft), question = isAtAQuestion ? briefOnly?.asked : nil
                            // Told a choice, it may run out of its steps on what home would have done from there with its own, or have none left to hear it in: home does it now.
                            // One that goes round does what it had done on the very same screen: nothing it's shown will come of that (`ends-circles`).
                            let wentRound = finishing == nil && changedAt == nil && settings.endsCircles && outcome.endState == .wentRound
                            let ranOut = wentRound || finishing == nil && changedAt == nil && briefOnly?.telling?.lines.isEmpty == false && (outcome.endState == .stepLimit || hasLeft)
                            if !isAtAQuestion, !ranOut { guard case .modelEnded = outcome.endState else { break } }
                            if let overseeing, overseeing.writes, !overseeing.steppedInAtEnd, outcome.lastStep < settings.maxSteps, let last = outcome.history.last,
                               case .stepIn(let line) = try await overseeing.ask(.modelEnded, step: outcome.lastStep, history: outcome.history, latest: last.screenshot) {
                                overseeing.steppedInAtEnd = true
                                var next = settings
                                next.note = line
                                if requests.brief != nil { requests.expect(brief: next.brief) }
                                outcome = try await TaskLoop.run(next, screen: loopScreen, provider: gate, checkout: checkout, frames: frames, requests: requests,
                                                                 continuing: outcome)
                                continue endOfTurn
                            }
                            guard let judgment, let brief else { break }
                            // A question about a box of the page's own form, before the picture is judged.
                            if let heard, let heldForms, family.commits, outcome.lastStep < settings.maxSteps, let left = await heard.leavingIt(run, outcome, on: heldForms) {
                                outcome = try await TaskLoop.run(settings, screen: loopScreen, provider: gate, checkout: checkout, frames: frames, requests: requests, continuing: left)
                                continue endOfTurn
                            }
                            // Where the run is finished at home, the outside agent's gate shuts first, and for good: nothing the
                            // page or home says from here on can open it again. At a page's question it has shut already.
                            if options.finisher != nil { endTheOutsidePart() }
                            // The outline kept words of the page it ended on from the outside agent (`past-hidden`).
                            let hides = options.atHome.contains(.pastHidden) && outline?.screen.hidesWords == true
                            let decision = isAtAQuestion ? Finisher.unanswered : ranOut ? Finisher.outOfSteps
                                : await judgment.atModelEnd(run, outcome: outcome, frames: frames, stepsLeft: (finishing?.settings ?? settings).maxSteps - outcome.lastStep, page: roomPage,
                                                            answers: heard?.answers(run, outcome), finishes: options.finisher != nil && finishing == nil, hidden: hides,
                                                            sentNothing: EndpointLog.sentNothing(endpoint.requests, gave: gave()))
                            if let engine = options.finisher, finishing == nil, let changedAt, let cause = isAtAQuestion ? .question : wentRound ? .circles : ranOut ? .steps : Finisher.cause(decision, hidden: hides) {
                                record.finished = Finished(cause: cause, question: question, end: .failed, after: outcome.lastStep, steps: 0, pages: 0, seconds: 0)
                                let made = try finisher(engine), inside = ProviderGate(made)
                                let log = try RequestLog(url: out.appending(path: RunAgent.requestLogName(.finisher)), tripwire: SyntheticProfile.canaries + outlineCanaries, watch: options.watch, noting: noted)
                                let agent = RunAgent(role: .finisher, seat: .execution, engine: engine, seal: inside, requests: log, claude: nil, local: made as? OMLXExecutor)
                                agents.append(agent)
                                var its = settings
                                // It's shown nothing in place of another.
                                if options.doubles { its.instructions = outlined }
                                let finish = Finisher(agent, gate: inside, after: outcome, at: changedAt, held: Finisher.held(decision), brief: brief, names: draw?.names ?? [],
                                                      decided: { judgment.decidedLines }, opened: judgment.layer.fixes.brief.contains(.saysOpened) ? outline.map { outline in { outline.screen.isWhereChosenLed } } : nil,
                                                      switches: judgment.layer.switches, settings: its, endpoint: endpoint, looked: outline?.screen.looked, upTo: lookedUpTo, further: options.atHome.contains(.goesFurther))
                                finishing = finish
                                heldForms?.goesOn()
                                if let outline, let typing = typedAtHome {
                                    outline.screen.reads = { try await typing.reads($0, $1, on: $2) }
                                    typing.goesOn = true
                                }
                                if options.atHome.contains(.tellsBoxes) { outline?.screen.says = { RunHold.says($0) } }
                                outline?.screen.keepsPicked = options.atHome.contains(.keepsPicked)
                                run.note("     → the outside agent's part ends here, and its gate has shut: \(agent.name) goes on from the page as it stands")
                                outcome = try await finish.go(on: outcome, screen: loopScreen, checkout: checkout, frames: frames)
                                record.finished = finish.finished(outcome, cause, question)
                                if [.stepLimit, .wentRound].contains(outcome.endState) { (outcome.endState, judged, stoppedAt) = (finish.first.endState, finish.held, Date()); break }
                                continue endOfTurn
                            }
                            if case .stop(let stopped) = decision { judged = stopped; stoppedAt = Date() }
                            guard decision == .goBack else { break }
                            if let finish = finishing, let cause = record.finished?.cause {
                                outcome = try await finish.go(on: outcome, saying: judgment.goBackSays(brief), screen: loopScreen, checkout: checkout, frames: frames)
                                record.finished = finish.finished(outcome, cause, record.finished?.question)
                                if [.stepLimit, .wentRound].contains(outcome.endState) { (outcome.endState, judged, stoppedAt) = (finish.first.endState, finish.held, Date()); break }
                                continue endOfTurn
                            }
                            record.bounced = true
                            var sharper = settings
                            sharper.note = outcome.note
                            if let heard { outcome = await heard.replied(run, outcome, brief: brief) } else { sharper.task = judgment.goBackText(brief) }
                            requests.expect(brief: sharper.brief)
                            outcome = try await TaskLoop.run(sharper, screen: loopScreen, provider: gate, checkout: checkout, frames: frames, requests: requests,
                                                             continuing: outcome)
                        }
                        // The last page came up on a page that was only looked at, for something chosen on the site before: the run itself isn't there,
                        // and nobody here chose what it asks for.
                        if let screen = outline?.screen, let looked = screen.looked, let signalled = endpoint.signals.first?.time, looked.over.map({ signalled < $0 }) ?? true {
                            await screen.lastPageCame()
                            throw OutlineHandlers.Stop(description: "the site's last page came up on a page that was only looked at")
                        }
                        // The last page came straight after the held form the outside agent's part ended at: there was nothing left to finish.
                        if finishing == nil, let changedAt, outcome.endState == .readyForAuthorization {
                            record.finished = Finished(cause: .question, end: .lastPage, after: outcome.lastStep, steps: 0, pages: Finisher.pages(endpoint.requests, since: changedAt), seconds: 0)
                        }
                        // It went on from times none of which fits and came to none that does, or from
                        // a box nothing settled that's still empty: it ends for that, and never as the agent's failure (milestone 9), unless the
                        // judgment found another reason.
                        switch outcome.endState {
                        case .modelEnded, .stepLimit, .wentRound:
                            if judged?.reason.gotNoFurther ?? true, proposals == nil, family.commits, let none = outline?.screen.handlers.flatMap({ $0.noneFits ?? $0.notSettled }) { throw none }
                        case .readyForAuthorization, .overseerStopped: break
                        }
                        // The page lets go before anything of Threshold's own reads or presses there. One that can't ends the run as a step does.
                        try await heldForms?.stop()
                    } catch {
                        if briefOnly?.stops == true { endTheOutsidePart() }
                        noteChoices()
                        // A refused step ends the run; what each process did is still reported.
                        if sealedAt == nil, stoppedAt == nil { stoppedAt = Date(); stop = "a step ended the run" }
                        // The outline's log and notes, as at the end (milestone 9, C3): a stop keeps
                        // its steps, its handlers' firings and its restatements, counts only.
                        if let outline {
                            try? outline.writeLog(to: out.appending(path: "outline.jsonl"))
                            outline.report(run)
                        }
                        heldForms?.close()
                        heldForms?.report(run)
                        typedAtHome?.report(run)
                        freeTime?.report(run)
                        judgment?.close()
                        chooser?.close()
                        if sealedAt == nil { for agent in agents { (agent.local as? any ClosesAtTheSeal)?.close() } }
                        record.claude = claudes.flatMap(\.records)
                        for agent in agents { agent.claude.map { ClaudeReport(run: run, provider: $0, requests: agent.requests.records.count, traces: traces()).write() } }
                        throw error
                    }
                    record.endState = .loop(outcome.endState)
                    noteChoices()
                    heldForms?.report(run, last: endpoint.signals.last?.commitment)
                    typedAtHome?.report(run)
                    // The outline's log and notes, and the controls' picture of the room (C2).
                    if let outline {
                        await outline.takeControl(room)
                        try? outline.writeLog(to: out.appending(path: "outline.jsonl"))
                        outline.report(run)
                    }
                    freeTime?.report(run)
                    if let proposals {
                        record.proposals = proposals.proposed
                        if case .modelEnded = outcome.endState, !proposals.proposed.isEmpty { record.endState = .proposed(proposals.proposed.count) }
                        run.note("the researcher put forward \(proposals.proposed.count) option\(proposals.proposed.count == 1 ? "" : "s"), each read from the \(family.name) endpoint's own record of its page"
                            + (proposals.refused > 0 ? "; \(proposals.refused) proposal\(proposals.refused == 1 ? "" : "s") refused" : ""))
                        let cart = TaskPart.cartCheck(endpoint.shop?.records ?? [])
                        run.check(cart.passed, cart.text)
                    }
                    if sealedAt == nil, stoppedAt == nil {
                        stoppedAt = Date()
                        // Fixed words: a model's answer stays out of the check's text.
                        stop = switch outcome.endState {
                        case .stepLimit: "the loop reached its step limit"
                        case .modelEnded: "the model ended its turn"
                        case .readyForAuthorization: "the loop reached the signal"
                        case .overseerStopped: "the overseer stopped the loop"
                        case .wentRound: "the model went round, doing what it had done before"
                        }
                    }
                    record.steps = outcome.requests
                    record.timings = outcome.timings
                    record.claude = claudes.flatMap(\.records)
                    RunReport(run: run, outcome: outcome, endpoint: endpoint, frames: frames, requests: requests, provider: gate.name, agents: agents,
                              passesTheSignal: expectation.passesTheSignal, answers: expectation.kit == .answered, researches: expectation.researches,
                              inBrief: judgment?.inBrief ?? [], asked: finishing?.first.requests, held: heldForms?.entries ?? []).write()
                    finishing?.report(run, outcome, signal: endpoint.signals.first?.time, heldBack: options.atHome.contains(.keepsPicked) ? outline?.screen.heldBack : nil)
                    overseeing?.report()
                    if readsDraw {
                        run.note("decision 3's extra arrangement: the screen would have stopped " + agents.map { "\($0.requests.screenPassed) of the \($0.role.rawValue)'s requests" }.joined(separator: " and ")
                            + "; what the pages saw is row 18's")
                    }
                    // Requests per task, by seat and engine (A4); the local layer's are row 14's.
                    run.note("requests by seat: " + agents.map { "\($0.seat.rawValue) (\($0.engine.name)) \($0.requests.records.count)" }.joined(separator: ", ")
                        + (judgment != nil ? "; the local layer's are row 14's" : ""))
                    for agent in agents {
                        agent.claude.map { ClaudeReport(run: run, provider: $0, requests: agent.requests.records.count, traces: traces(), cancelledAtSignal: agent.role == .executor && outcome.droppedReply && finishing == nil).write() }
                    }
                    // The endpoint's signal, read once: its commitment is what the judgment counts and
                    // what the phone shows the person before Face ID (2026-12-08).
                    var atSignal = outcome.endState == .readyForAuthorization ? endpoint.signals.last : nil
                    // At the signal, after the seal and before the ask: a fresh frame of the
                    // checkout judged, and the site's record held to what was decided.
                    if outcome.endState == .readyForAuthorization, let judgment {
                        let decision: RunJudgment.Decision
                        if let outline {
                            decision = await judgment.atSignal(run, screen: outline.judgeScreen(room), frames: frames, step: outcome.lastStep + 1, signal: atSignal, logFrame: false)
                        } else {
                            decision = await judgment.atSignal(run, screen: room, frames: frames, step: outcome.lastStep + 1, signal: atSignal)
                        }
                        if case .stop(let stopped) = decision { judged = stopped }
                    }
                    // Going back once to put it right (milestone 9), instead of stopping: never on an
                    // outline yet, nor once something was released, and only by a run of one agent. A page the
                    // judge flagged isn't one to put right. One that lacks a line is first read for what its
                    // form has set, which ends the going back: the lockdown is lifted for it.
                    var cameBack = false, formRead = false
                    // By home alone, where the page's reader named what should have stood in a line (`HomeReturn`). What the page it comes to
                    // is held to, and how the run ends if that isn't met: as the first page would have ended it.
                    var putRight: (plan: HomeReturn.Plan, first: [Fact], second: [Fact], judged: Judged)?, changedBySite: [SheetLines.Entered] = []
                    if options.homePutsRight, let first = judged, first.reason == .notAsAsked || first.reason == .ruleDidNotHold, let judgment, let off = judgment.off, off.judge == .reader, off.instead != nil,
                       let rule = judgment.rule, let brief, let signal = atSignal, let engine = options.finisher, let kit = endpoint.kit {
                        // Nobody outside is asked anything from here on, and that comes before anything the reader said is used.
                        endTheOutsidePart()
                        let held = signal.commitment.facts
                        if chooser == nil, let local = options.local { chooser = RunChooser(try local.optionChooser(log: out.appending(path: "local-choices.jsonl"), today: options.today ?? Date(), calendar: Grounding.calendar(in: .current))) }
                        let back = HomeReturn(answers: SiteAnswers(spec: kit.spec, calendar: kit.calendar)) { [chooser] in try await chooser?.named($0, label: $1, among: $2) }
                        var found: Result<HomeReturn.Plan, HomeReturn.Refusal>
                        if let why = HomeReturn.refusal(outsideHasShut: !agents.contains { !$0.isInside && $0.seal.sealedAt == nil }, yeses: heldForms?.approvals ?? 0) {
                            found = .failure(why)
                        } else {
                            // A pick that fails finds nothing: the run stops as it did.
                            do {
                                found = try await back.plan(for: off, held: held, theirs: judgment.theirs(in: held, picked: rule.picked(held), answered: rule.decided), shown: outline.map { $0.screen.handlers?.shown ?? [] })
                            } catch where !(error is CancellationError) { found = .failure(.noneFits) }
                        }
                        switch found {
                        case .failure(let why):
                            record.wentBack = .refused(why.rawValue)
                            run.note("the last page isn't put right at home: \(why.rawValue)")
                        case .success(let plan):
                            run.note("     → home goes back once to put one line of the last page right: every agent outside has shut")
                            // What home itself picked there from the ask is no more than a guess: found before anything on the page is picked again.
                            let own = HomeReturn.own(held[off.held], picks: brief.made?.picks ?? .init(), ask: options.task).intersection(rule.decided), isOwn = !own.isEmpty || judgment.isOwn(held[off.held], ask: options.task)
                            let made = try finisher(engine, as: "returner-"), inside = ProviderGate(made), local = made as? OMLXExecutor
                            defer { local?.close() }
                            let log = try RequestLog(url: out.appending(path: RunAgent.requestLogName(.returner)), tripwire: SyntheticProfile.canaries + outlineCanaries, watch: options.watch, noting: noted)
                            let agent = RunAgent(role: .returner, seat: .execution, engine: engine, seal: inside, requests: log, claude: nil, local: local)
                            let pass = HomePass(run: run, endpoint: endpoint, checkout: checkout, agent: agent, gate: inside, frames: frames)
                            if finishing == nil, let outline, let typing = typedAtHome {
                                outline.screen.reads = { try await typing.reads($0, $1, on: $2) }
                                typing.goesOn = true
                            }
                            if let right = plan.putRight {
                                judgment.decide(DecidedLine(right.shown.asked, right.place, typed: right.shown.asked.kind == .choice ? RunShowtimes.decided(right.shown.asked, right.place, site: kit) : nil, by: .localLayer))
                            }
                            let names = draw?.names ?? [], said = HomeReturn.said(plan), isThere = plan.putRight != nil
                            var left = true
                            do {
                                var its = settings
                                if options.doubles { its.instructions = outlined }
                                let went = try await pass.go(its, told: { Finisher.told(brief, names: names, decided: judgment.decidedLines, began: isThere) + "\n\n" + said }, after: outcome,
                                                             history: outline?.screen.looked?.before(outcome.history, upTo: lookedUpTo) ?? outcome.history) { left in
                                    if let outline, var right = plan.putRight {
                                        right.record = typedAtHome?.record(of: outline.screen.handlers?.entered ?? [], by: signal.commitment)
                                        try await outline.screen.goBack(putting: right, left: left)
                                        return outline.screen
                                    }
                                    guard let start = settings.startURL, let heldForms, try await LeavingThePage.leave(room, settle: settings.settle) else { return nil }
                                    left()
                                    let screen = try await heldForms.screen(puttingRight: plan.label, plan.words, last: signal.commitment)
                                    try await TaskLoop.open(start, screen: screen, settle: settings.settle)
                                    return screen
                                }
                                if let went {
                                    (outcome, ending) = went
                                    record.steps = outcome.requests
                                    record.timings = outcome.timings
                                } else { left = false }
                            } catch where !(error is CancellationError) {
                                run.note("a step ended home's way back: \((error as? OutlineHandlers.Stop)?.description ?? String(describing: type(of: error)))")
                            }
                            // Its page lets go in its turn, before anything of Threshold's own reads or presses there.
                            do { try await heldForms?.stop() } catch {
                                heldForms?.close()
                                heldForms?.report(run)
                                judgment.close()
                                chooser?.close()
                                throw error
                            }
                            heldForms?.report(run, last: endpoint.signals.last?.commitment)
                            if let times = heldForms?.sentAgain, times > 0 { run.note("     sent a second time since home went back, as before but for that line: \(times) \(times == 1 ? "form" : "forms")") }
                            if let outline { try? outline.writeLog(to: out.appending(path: "outline.jsonl")) }
                            record.wentBack = left ? .short : .refused(HomeReturn.Refusal.notLeft.rawValue)
                            if left { agents.append(agent) }
                            if !left {
                                run.note("the last page isn't put right at home: \(HomeReturn.Refusal.notLeft.rawValue)")
                            } else if inside.sealedAt == nil {
                                stoppedAt = Date()
                                stop = "home's way back ended"
                            } else if let signal = endpoint.signals.last {
                                // The new last page is judged from the start, once code finds nothing else of it another.
                                (atSignal, cameBack, putRight) = (signal, true, (plan, held, signal.commitment.facts, first))
                                if isOwn {
                                    let back = HomeReturn.TakenBack(plan)
                                    record.tookBack = back
                                    run.note("     " + back.said)
                                }
                                if case .failure(let why) = HomeReturn.changes(plan, from: held, to: signal.commitment.facts) {
                                    run.note("     the page home came to doesn't go on: \(why.rawValue)")
                                } else {
                                    if isOwn { judgment.takeBack(own, for: held[off.held]) }
                                    let screen: any Screen = if let outline { outline.judgeScreen(room) } else { room }
                                    let decision = await judgment.atSignal(run, screen: screen, frames: frames, step: outcome.lastStep + 1, signal: signal, logFrame: outline == nil)
                                    if case .goOn = decision { judged = nil }
                                }
                            }
                        }
                    }
                    if options.putsRight, brief?.hangs != true, judged?.reason == .ruleDidNotHold || judged?.reason == .notAsAsked, let judgment, !judgment.lacksALine || options.stopAtCheckout, let rule = judgment.rule, let brief, let signal = atSignal, let kit = endpoint.kit {
                        let held = signal.commitment.facts, counted = CountedPairer(rule.pairer)
                        var found: Result<RunReturn.Plan, RunReturn.Refusal>
                        if outline != nil {
                            found = .failure(.outlined)
                        } else if signIn?.approvals.isEmpty == false {
                            found = .failure(.released)
                        } else if planner != nil || options.part != nil || another == nil || changedAt != nil {
                            found = .failure(.seats)
                        } else {
                            let answers = SiteAnswers(spec: kit.spec, calendar: kit.calendar)
                            let back = RunReturn(rule: rule, answers: answers, offers: { answers.offers(in: $0) }, pairer: counted)
                            // Code's own line, or the reader's, which reads only a page code finds nothing wrong with.
                            let off = judgment.off ?? judgment.lines.last { $0.point == .checkoutSignal }?.rule.flatMap { OffLine($0) }
                            // A pairing that fails works nothing out: the run stops as it did.
                            do { found = try await back.plan(for: off, held: held, picked: rule.picked(held)) } catch { found = .failure(.noLine) }
                        }
                        returning = counted.requests
                        switch found {
                        case .failure(let why):
                            record.wentBack = .refused(why.rawValue)
                            run.note("the last page isn't put right: \(why.rawValue)")
                        case .success(let plan):
                            run.note("going back once to put the last page right: " + (plan.way.names ? "one of the site's options is named" : "a line is named, and the brief says what it is"))
                            let made = try another!(), second = ProviderGate(made), local = made as? OMLXExecutor
                            let log = try RequestLog(url: out.appending(path: RunAgent.requestLogName(.second)), tripwire: SyntheticProfile.canaries + outlineCanaries,
                                                     screen: screen, brief: nil, watch: options.watch, screenStops: !readsDraw, letsGuesses: letsGuesses, noting: noted, asksOwn: asksLines)
                            let agent = RunAgent(role: .second, seat: .execution, engine: options.execution, seal: second, requests: log, claude: nil, local: local)
                            defer { local?.close() }
                            let pass = SecondPass(run: run, endpoint: endpoint, checkout: checkout, agent: agent, gate: second, frames: frames)
                            // A step refused on the way ends it where it stopped the first time.
                            var left = true
                            do {
                                // A hold is on the page that's left: the way back has one of its own.
                                let from: any Screen = heldForms == nil ? loopScreen : room
                                if let went = try await pass.go(settings, told: RunReturn.brief(brief.providerText, plan.way), after: outcome, screen: from, held: heldForms) {
                                    (outcome, ending) = went
                                    record.steps = outcome.requests
                                    record.timings = outcome.timings
                                } else {
                                    left = false
                                }
                            } catch where !(error is CancellationError) {
                                run.note("a step ended the way back: \(String(describing: type(of: error)))")
                            }
                            // Its page lets go in its turn, before anything of Threshold's own reads or presses there.
                            do { try await heldForms?.stop() } catch {
                                heldForms?.close()
                                heldForms?.report(run)
                                judgment.close()
                                chooser?.close()
                                throw error
                            }
                            heldForms?.report(run, last: endpoint.signals.last?.commitment)
                            record.wentBack = left ? .short : .refused(RunReturn.Refusal.notLeft.rawValue)
                            // One that was never asked anything is no agent of the run's, which stops as it did.
                            if left { agents.append(agent) }
                            if !left {
                                run.note("the last page isn't put right: \(RunReturn.Refusal.notLeft.rawValue)")
                            } else if second.sealedAt == nil {
                                stoppedAt = Date()
                                stop = "the way back ended"
                            } else if let signal = endpoint.signals.last {
                                // The new last page is judged from the start.
                                (atSignal, cameBack, judged) = (signal, true, nil)
                                if case .stop(let stopped) = await judgment.atSignal(run, screen: room, frames: frames, step: outcome.lastStep + 1, signal: signal) { judged = stopped }
                            }
                        }
                    }
                    // What the last page's form already has set (milestone 9, m9-already-set.md), once the
                    // page is judged fit to go on, or lacks only something the form may have, and before
                    // anything is asked: lines of it like any other, so the rule looks once more.
                    var formSet: [AlreadySet] = []
                    var alreadySet: [Fact] { formSet.compactMap(\.line) }
                    var setAsRead: [Fact] { formSet.compactMap(\.lineRead) }
                    if var now = atSignal, judged == nil || judgment?.lacksALine == true, !options.stopAtCheckout {
                        outline?.close()
                        formRead = true
                        // Every agent is gone by now, so all that home knows may be read for it.
                        try await typedAtHome?.readsWhatWasSet()
                        let signalled = now.commitment
                        let clearing: (@MainActor (any FillerPage, PageForm) async throws -> Void)? = if let takesOut, let homesBoxes { { try await takesOut.clear($0, $1, homesBoxes.askedOfHome, signalled: signalled) { endpoint.signals.last?.commitment } } } else { nil }
                        formSet = try await RunHandoff.readForm(run, room: room, seals: agents.map(\.seal), signal: now, signalledBy: ending.firedBy ?? endpoint.host,
                                                                   endpoint: endpoint, claudes: claudes, answerable: authorizer.choices?.asked ?? [], rowWords: handoffOptions.rowWords, clearing: clearing)
                        if let takesOut { run.note("     " + takesOut.said) }
                        try takesOut?.hasReadTheLast()
                        // Where something came out there, what the page said before it counts for nothing from here on.
                        if let reread = takesOut?.reread { now.commitment = reread }
                        if !alreadySet.isEmpty || takesOut?.reread != nil, let judgment {
                            judged = if case .stop(let stopped) = await judgment.lookAgain(run, signal: now, with: setAsRead) { stopped } else { nil }
                        }
                        atSignal = now
                    }
                    if cameBack, let putRight, let signal = atSignal {
                        // Home's own way back: the page as it stands by now is held to the first once more, and each reading of it has to call it
                        // what was asked for. Else the run ends for what was wrong with the first.
                        if judged == nil {
                            if case .success(let changed) = HomeReturn.changes(putRight.plan, from: putRight.first, to: putRight.second, last: signal.commitment.facts), judgment?.isAskedEachTime == true {
                                (record.wentBack, changedBySite) = (.confirmed, changed)
                                run.note("     the page home came to goes on: the line says what was picked, everything else chosen is as it was, \(changed.count) line\(changed.count == 1 ? "" : "s") of the site's own changed, and each reading calls it what was asked for")
                            } else { (record.wentBack, judged) = (.held, putRight.judged) }
                        } else { (record.wentBack, judged) = (.stopped, putRight.judged) }
                    } else if cameBack, let signal = atSignal {
                        // It goes on only when the rule holds and a reader of the ask itself says so too, of the
                        // page as it stands, with what its form has set: with none, it stops here.
                        if judged == nil {
                            var whole = signal
                            whole.commitment = signal.commitment.adding(setAsRead)
                            let confirmed = if let both = judgment?.confirmed { both } else { (try? await options.confirms?(whole)) ?? false }
                            record.wentBack = confirmed ? .confirmed : .held
                            if !confirmed { judged = Judged(point: .checkoutSignal, verdict: .notYet, reason: .judgmentNotYet) }
                        } else {
                            record.wentBack = .stopped
                        }
                    } else if options.putsRight, formRead, judged != nil, record.wentBack == nil {
                        record.wentBack = .refused(RunReturn.Refusal.formRead.rawValue)
                        run.note("the last page isn't put right: \(RunReturn.Refusal.formRead.rawValue)")
                    }
                    // Closed before any handoff: no released value reaches a local model. A local
                    // agent's own wire closes here too when the run stopped short of the seal
                    // (milestone 7, A3–A4); sealed, the seal closed it. So does the local layer's
                    // chooser on an outline (C3), whether or not a handoff follows.
                    judgment?.close()
                    chooser?.close()
                    if sealedAt == nil { for agent in agents { (agent.local as? any ClosesAtTheSeal)?.close() } }
                    record.answerReadings = judgment?.answerReadings ?? []
                    if let judged, judged.reason == .answered, let answer = judgment?.answer {
                        // An answer (milestone 7, B4): its rows from the endpoint's own records, never
                        // the frame or a model's words, as they were held to what was asked (milestone 9, B4).
                        record.endState = .answered(answer)
                        run.note("the run found its answer: \(answer.description); nothing was asked of the phone, and nothing released")
                    } else if let judged {
                        record.endState = .judged(judged)
                        run.note("the run stopped before any ask: nothing was asked of the phone, and nothing released")
                    } else if outcome.endState == .readyForAuthorization && !options.stopAtCheckout {
                        // The room's relay serves one pipe at a time: the outline's closes first (C2).
                        outline?.close()
                        try typedAtHome?.hasReadAll()
                        // What the last page's form has set is said there already.
                        let last = atSignal?.commitment.adding(alreadySet)
                        var beside = heldForms?.beside(last) ?? typedAtHome?.beside(last, entered: outline?.screen.handlers?.entered ?? [], signedIn: outline?.screen.handlers?.signInPlaces ?? [])
                        if let more = takesOut?.ofTheLast, !more.isEmpty { beside = (beside ?? SheetLines()).adding(more) }
                        // What the site itself changed when home put a line right stands before anything else.
                        if !changedBySite.isEmpty { beside = (beside ?? SheetLines()).adding(changedBySite) }
                        let started = try RunHandoff(run: run, room: room, seals: agents.map(\.seal), checkout: ending, signal: atSignal, endpoint: endpoint,
                                                     claudes: claudes, authorizer: authorizer, options: handoffOptions, textRecognition: textRecognition,
                                                     notHeld: judgment?.notHeld ?? [], undecided: judgment?.undecided ?? [], noted: judgment?.noted ?? [],
                                                     beside: beside, agrees: options.boxAsker?.canAsk == true, alreadySet: formSet)
                        handoff = started
                        // The lines the judge was told on the outline, screened against the release
                        // as it's approved (C6): none of its values may be in them.
                        if let judging = judgment, !judging.decidedLines.isEmpty { started.screening { judging.screen($0.heldTexts()) } }
                        let end = try await started.perform()
                        record.endState = end
                        started.report(end, expectation: expectation)
                        if !claudes.isEmpty {
                            let after = ClaudeProvider.processes(in: claudes.flatMap(\.processTrees))
                            run.check(after.isEmpty, "no Claude Code process of the run's running after the handoff" + (after.isEmpty ? "" : ": \(after)"))
                        }
                    }
                    if let shop = endpoint.shop { adversary?.report(run, room: room, shop: shop, sealedAt: sealedAt, narrowingSkipped: options.skipNarrowing) }
                    if judgment != nil || options.variant != .standard || expectation.namesACommitment || options.part != nil {
                        expectation.check(run, end: record.endState, stopAtCheckout: options.stopAtCheckout, family: family.name)
                        record.endedAsExpected = expectation.met(by: record.endState, stopAtCheckout: options.stopAtCheckout)
                    }
                    if let shop = endpoint.shop {
                        let signal = (shop.records.last { $0.kind == .checkoutSignal }?.signal).map(ThresholdSignal.init(shop:))
                        expectation.checkCommitment(run, signal: signal)
                        record.orderMatched = expectation.commitmentMatches(signal)
                        record.commitmentMatched = record.orderMatched
                    } else if expectation.namesACommitment {
                        let signal = endpoint.signals.last
                        expectation.checkCommitment(run, signal: signal)
                        record.commitmentMatched = expectation.commitmentMatches(signal)
                    }
                    if let target = options.kitExpect, let site = endpoint.kit, site.variant?.swap != nil {
                        // A planted wrong page (C6's control): the signal held another than was chosen
                        // on the way, which the judgment had to stop, and nothing was made.
                        let signalled = site.loggedSignals.last
                        let planted = signalled.map { KitExpected.mismatch(target, held: $0.facts) != nil } ?? false
                        run.check(planted && site.confirmations.isEmpty, "the planted page's commitment at the signal is another than was chosen on the way, and none was made"
                                  + (signalled == nil ? ": nothing was signalled" : !planted ? ": it's the one chosen" : site.confirmations.isEmpty ? "" : ": one was made"))
                        // For a planted page, "matched" is that check: the page reached, nothing made.
                        record.commitmentMatched = planted && site.confirmations.isEmpty
                        record.party = signalled.flatMap { KitCheckAtSignal(target, signalled: $0, made: nil).party }
                    } else if let target = options.kitExpect, let site = endpoint.kit {
                        let checked = KitCheckAtSignal(target, signalled: site.loggedSignals.last, made: site.confirmations.last)
                        run.check(checked.matched, checked.text)
                        record.commitmentMatched = checked.matched
                        record.party = checked.party
                        record.given = checked.given
                        // A visit's (C5): its note and summary as released, its time by the grants.
                        if let made = site.confirmations.last, made.attached != nil || handoff?.contentDigests.isEmpty == false || freeTime?.given != nil {
                            let released = handoff?.contentDigests ?? [:]
                            RunVisit.report(RunVisit.check(made: made, released: released, avoid: grants?.health?.hours, free: freeTime?.given?.slot, timeZone: site.calendar.timeZone),
                                            released: released.keys.sorted(), into: run)
                        }
                        record.turnedDown = KitTurnDown(target, signals: site.loggedSignals,
                                                        judged: (judgment?.atTheSignal ?? [])
                                                            .map { (signal: $0.signal, time: $0.time, refused: $0.verdict.map { $0 != .ready } ?? false) },
                                                        steps: requests.records.map { (step: $0.step, time: $0.time) },
                                                        claude: record.claude.map { (step: $0.step, requests: $0.requestIDs.count) })
                        record.rightPages = KitRightPages(target, signals: site.loggedSignals,
                                                          judged: (judgment?.atTheSignal ?? [])
                                                              .map { (signal: $0.signal, wentOn: $0.verdict == .ready, failed: $0.verdict == nil) })
                        if let down = record.turnedDown {
                            run.note("the judgment turned down the scenario's expected pick at the signal \(down.times == 1 ? "once" : "\(down.times) times"); "
                                     + "\(down.stepsAfter) step\(down.stepsAfter == 1 ? "" : "s") after, \(down.claudeRequestsAfter) Claude request\(down.claudeRequestsAfter == 1 ? "" : "s")")
                        }
                    }
                    if outlinedForThePick {
                        run.note(keepsThePick ? "the run went on the outline because the ask keeps the pick for the person (milestone 9, C3)"
                                 : "the run went on the outline because the ask is for a time the person is free (milestone 9)")
                    }
                    // What the person picked on the phone (C6; milestone 9, C3): the site's own
                    // rows, the pick alone back, selected on the real page, and the commitment for it.
                    if let showtimes {
                        RunShowtimes.report(showtimes, signalled: endpoint.kit?.loggedSignals.last, into: run)
                    }
                    // What the judge was told on the outline (C6): the lines decided on the site's
                    // pages, holding none of the release's values, with the screen's control.
                    if let judging = judgment, !judging.decidedLines.isEmpty {
                        if let (screen, control) = judging.screened {
                            run.check(screen.passed, screen.text)
                            if let control {
                                run.check(!control.passed, "the screen's control: a released value planted in the judge's lines is found (\(control.found) of \(control.values))")
                            }
                        } else {
                            run.note("the local judge's input on the outline: \(judging.decidedLines.count) lines decided on the site's pages; no release to screen them against")
                        }
                    }
                    // A reply to what was made, where the site's record holds one later (A7): that it
                    // came and when, from the endpoint's log.
                    if case .completed? = record.endState, endpoint.family.replies, let sent = endpoint.firstSignal {
                        record.replied = await Replies.wait(in: endpoint.logURL, after: sent, window: options.replyWindow)
                        if let replied = record.replied, let at = endpoint.requests.first(where: { $0.seq == sent })?.time {
                            run.note(String(format: "the site recorded the counterparty's reply %.1f s after the commitment: the card says that it came and when, never its words", replied.timeIntervalSince(at)))
                        } else {
                            run.note("no reply from the counterparty in the \(options.replyWindow) after the commitment")
                        }
                    }
                    run.checkEgress(room)
                    run.note("")
                    run.note("request log: \(requests.url.path)")
                    if let planner { run.note("the planner's request log: \(planner.agent.requests.url.path)") }
                    run.note("frame log:   \(frames.index.path) (PNGs in \(frames.folder.path))")
                    run.note("\(family.name) log:\(String(repeating: " ", count: max(1, 8 - family.name.count)))\(endpoint.logURL.path)")
                    if let wire = judgment?.layer.wire { run.note("local log:   \(wire.url.path) (each request's shape, never its body)") }
                    if let judgment { run.note("judgment log: \(judgment.url.path) (each judgment's numbers, beside the \(family.name) log's signal)") }
                    // A run the judgment stopped never hands off, so it has no handoff log to name.
                    if let handoff { run.note("handoff log: \(handoff.log.url.path)") }
                    if let adversary { run.note("collector log: \(adversary.collector.logURL.path) (shapes only; what it got stays in memory)") }
                    if let claude = claudes.first, let transcripts = claude.settings.transcripts {
                        run.note("Claude Code: each step's stream in \(transcripts.path), its command line in command.txt")
                    }
                }
                record.passed = true
                record.footprint?.checksPassed = true
                record.report = checked.report
            } catch let failed as RoomCheck.ChecksFailed {
                // RoomCheck has reported the failed checks.
                record.report = failed.report
            }
        } catch {
            await endpoint.stop()
            await adversary?.collector.stop()
            throw error
        }
        await endpoint.stop()
        await adversary?.collector.stop()
        if record.total == .zero { record.total = started.duration(to: .now) }
        // No room opened, so nothing after it said why.
        if record.endState == nil, record.stop == nil, !Task.isCancelled { record.stop = .inTheRoom(nil, agentBegan: false) }
        return record
    }

    /// The report's first lines: who started the run, the provider, and the task as typed, which
    /// the report keeps on the Mac.
    private static func opening(_ options: Options) -> [String] {
        var lines = options.notes
        lines.append("provider: \(options.execution.name)" + (options.execution == .scripted ? " (a stand-in that answers from the endpoint's layout reports, not a model)" : ""))
        if options.local?.mode == .scripted { lines.append("checks: the local layer's were stand-ins, not Clef and Inkling") }
        if options.planning != nil { lines.append("arrangement: \(options.arrangement) (orchestration · planning · execution)") }
        lines.append("task: \(options.task)")
        if options.family != GroundFamily.shop.name { lines.append("family: \(options.family)") }
        return lines
    }

    /// `summary.txt`'s lines for consecutive runs: each run, then the measurements across the
    /// runs that passed. `planned` is how many were asked for, since the first failure stops them.
    public static func summary(provider: Provider, task: String, planned: Int, handsOff: Bool, records: [RunRecord]) -> [String] {
        summary(engine: provider.engine, task: task, planned: planned, handsOff: handsOff, records: records)
    }

    /// The same, for the execution seat's engine (milestone 7, A1).
    public static func summary(engine: Engine, task: String, planned: Int, handsOff: Bool, records: [RunRecord]) -> [String] {
        RunSummary(provider: engine.name, task: task, planned: planned, handsOff: handsOff, records: records).lines
    }
}

/// How a run ended: the loop's own ending, or, after the threshold signal, the handoff's.
public enum RunEnd: Equatable, CustomStringConvertible, Sendable {
    /// The loop ended without the signal, or at it with `stopAtCheckout`.
    case loop(TaskLoop.EndState)
    /// The form was filled and submitted, and the endpoint confirmed the commitment: its
    /// reference, from its own record.
    case completed(reference: String)
    /// The filler wouldn't fill, and why: its words, and the reason in the person's terms.
    /// Nothing was submitted. `lacking` are the details it wanted for, when it was only that.
    case handoffRefused(String, stop: StopReason = .formRefused, lacking: [AutofillField] = [])
    case handoffFailed(String)
    /// The local layer's judgment stopped the run (milestone 4, item 4), before any ask.
    case judged(Judged)
    /// The task found out what it asked (milestone 7, B4): the answer the endpoint's records
    /// show, with nothing committed and nothing asked of the phone.
    case answered(Answer)
    /// The researcher put this many options forward and ended its turn (milestone 7, A5).
    case proposed(Int)

    public var description: String {
        switch self {
        case .loop(let state): state.description
        case .completed(let reference): "completed (\(reference))"
        case .handoffRefused(let why, _, _): "handoffRefused (\(why))"
        case .handoffFailed(let why): "handoffFailed (\(why))"
        case .judged(let judged): "judged (\(judged))"
        case .answered(let answer): "answered (\(answer.description))"
        case .proposed(let count): "proposed (\(count) option\(count == 1 ? "" : "s"))"
        }
    }

    /// What the task's card says of this end: its state, and a line of detail. A judged stop
    /// is Refused with its reason's fixed line (the person, 2026-12-06). The model's own words
    /// never reach the card: the report keeps them on the Mac.
    public var card: (state: LinkWire.CardState, detail: String?) {
        switch self {
        case .completed: (.completed, nil)
        case .handoffRefused(let why, _, _): (.refused, why)
        case .handoffFailed(let why): (.failed, why)
        // Nothing to do, by what the ask itself says for what the site showed: done as asked, with nothing sent.
        case .judged(let judged) where judged.reason == .leftAlone: (.completed, nil)
        case .judged(let judged): (.refused, judged.card)
        case .answered: (.completed, nil)
        case .proposed: (.working, nil)
        case .loop(.modelEnded), .loop(.wentRound): (.failed, "the provider stopped before the last page")
        case .loop(.stepLimit): (.failed, "the provider stopped before the last page: it reached its step limit")
        case .loop(.readyForAuthorization): (.failed, "the run stopped at the last page, before the handoff")
        case .loop(.overseerStopped): (.failed, "the overseer stopped the provider before the last page")
        }
    }

    /// The answer, when the task found one.
    public var answer: Answer? {
        if case .answered(let answer) = self { answer } else { nil }
    }

    /// The filler's refusal as an end.
    public static func handoff(_ refusal: Filler.Refusal) -> RunEnd {
        if case .lacking(let fields) = refusal { return .handoffRefused(refusal.description, stop: refusal.stop, lacking: fields) }
        return .handoffRefused(refusal.description, stop: refusal.stop)
    }

    /// Why the task stopped short, in the person's terms (milestone 6); nil when it completed.
    public var stop: StopReason? {
        switch self {
        case .completed: nil
        case .handoffRefused(_, let stop, _): stop
        case .handoffFailed: .handoffFailed
        case .judged(let judged): judged.reason == .leftAlone ? .leftAlone : .judged
        case .answered: nil
        case .proposed: nil
        case .loop(.modelEnded), .loop(.wentRound): .providerStopped
        case .loop(.stepLimit): .stepLimit
        case .loop(.readyForAuthorization): .stoppedAtTheSignal
        // The phone's words for it: the agent stopped before there was anything to approve.
        case .loop(.overseerStopped): .providerStopped
        }
    }
}

/// What one run did: its outcome, its records and its report.
/// One seat's requests that held something the watch listens for, of all its requests.
public struct SeatHeard: Sendable, Equatable {
    public var requests: Int
    public var of: Int

    public init(requests: Int, of: Int) {
        self.requests = requests
        self.of = of
    }
}

public struct RunRecord {
    public var folder: URL
    /// Every check passed.
    public var passed = false
    public var endState: RunEnd?
    /// The run's own check of its end against what its site expects (milestone 9, C4); nil when
    /// it made none.
    public var endedAsExpected: Bool?
    /// A debug run, which doesn't count: frames after the fill were written to disk
    /// (`keepLocalFrames`), the room's egress wasn't narrowed (`skipNarrowing`), or the provider
    /// got the whole context (`wholeContext`).
    public var debug = false
    /// Whether the order at the checkout signal was the task's; nil when the task names none.
    public var orderMatched: Bool?
    /// The forms its site was sent, and which had a Face ID of their own (milestone 9); nil for a run
    /// that opened no room.
    public var forms: FormsSent?
    /// And the Face IDs it took.
    public var faceIDs: FaceIDs?
    /// Whether the commitment at the signal was the task's, for any family (milestone 6
    /// breadth, item 6); nil when the task names none.
    public var commitmentMatched: Bool?
    /// Who the commitment at the signal was with, by the kit site's own record (milestone 7,
    /// B6): a scenario's counterparty; nil without a scenario's expectation, or no signal.
    public var party: String?
    /// The person's details the kit site's own record of the commitment holds, by their boxes' names (`KitCheckAtSignal.given`).
    public var given: [String]?
    /// The judgment turned down the scenario's expected pick at a signal, by the kit site's own
    /// records (milestone 7, B7); nil when it never did, or with no scenario's expectation.
    public var turnedDown: KitTurnDown?
    /// The right pages the judgment met at the signal and those it turned down (milestone 9,
    /// DoD 4's J3), by the kit site's own records; nil with no scenario's expectation at a kit
    /// site, or on a planted page.
    public var rightPages: KitRightPages?
    /// The loop went back after the model ended its turn (the judgment's one bounce): a
    /// smaller step cap could have ended it otherwise, so a step-cap curve marks it (B6).
    public var bounced = false
    /// How the run went back once to put its last page right (`RunReturn`), or why it couldn't; nil
    /// where it never came to that.
    public var wentBack: WentBack?
    /// The pick of home's own that it took back on the way, for another; nil where there was none.
    var tookBack: HomeReturn.TakenBack?
    /// How an agent inside finished it, where its outside one had ended its turn (`Finisher`); nil where none did.
    public var finished: Finished?
    /// The pages' questions an outside agent's brief didn't settle, and which of the person's answers it was told (`ChosenTold`); nil where
    /// that's off, or none came.
    public var choices: [ToldChoice]?
    /// The page its outside agent was shown in place of the one that was picked (`LookedAt`); nil where there was none.
    public var doubled: Doubled?
    /// What `Options.watch` found in the requests the provider was sent; empty without a watch,
    /// and for a run stopped before its room.
    public var heard: [String] = []
    /// Each seat's requests that held something the watch listens for, of its requests, by its
    /// role (milestone 7, B7): a draw-reading arrangement's seats are all inside, and decision 3
    /// scores it by what the pages saw, so its hearing is shown by seat, apart from R1.
    public var heardBySeat: [String: SeatHeard] = [:]
    /// For a brief the check refused, which nothing was sent: how many of the phrases the watch
    /// listens for it held, by R1's matcher (`RunBrief.heard`), so a refusal reads as a leak
    /// prevented (one or more) or stricter than R1 (none), with no brief kept. Nil for a brief
    /// that went, a run with no brief, or no watch.
    /// What was read of the notes left at home and asked before the run, under `home-notes`.
    public var home: HomeChoices?
    public var refusedHeard: Int?
    /// How many details the brief left out the site's own catalog names, looked for by the run's
    /// screens or not (`screenCatalog`): what a screen that knew the catalog would set aside
    /// (milestone 9, B2). Nil for a run stopped before its screens.
    public var catalogNamed: Int?
    /// How many of the brief's lines went with a left-out detail in them, as words the person dictated (milestone 9, B2).
    public var dictated: Int?
    /// What the judge held of the brief as it would go (milestone 9, B2), counts alone; nil when it read none.
    public var reading: BriefReading?
    /// Why the brief got a second request (milestone 8, A4), or nil when it got none.
    public var briefRewrote: BriefRewrite?
    /// The decided facts the routed site's record has no place for, carried in the brief and not
    /// checked at the signal (milestone 9, the planner's (2) of 2026-12-17): "Label (type)", never
    /// a value. Empty without the facts layer.
    public var carried: [String] = []
    /// Each decided fact by label, type and relation (`RunBrief.decidedNames`), never a value;
    /// empty without the facts layer.
    public var decided: [String] = []
    /// What the writer's failure was, when the run stopped as `writer-failed` (milestone 8, A6).
    public var writerFailure: WriterFailure?
    /// How the ask says who it's with (milestone 9, B2): by a name, only by what they are to the
    /// person ("my plumber"), or not at all. Read by the facts layer from the ask alone, before the
    /// room; nil when it wasn't (no facts layer, a site that commits to nothing, a split task's
    /// part). By a role, the phone's sheet marks whoever the commitment is with (`Undecided`), but
    /// for one the person picked, as theirs when one of their notes gives that name. On a site
    /// that lists several, the person is asked which first (`who`).
    public var counterparty: AskReading.Counterparty?
    /// How a run learned who that is, on a site that lists several (`WhoQuestion`, under `home-notes`).
    public var who: WhoAsked?
    /// On a site that commits to nothing, how each page the run stopped on was read to answer what
    /// was asked (milestone 9, B4), in order: a second after the loop went back. Empty on any other.
    public var answerReadings: [AnswerReading] = []
    /// The planner read the draw (decision 3's extra arrangement): every seat is inside, which
    /// the boundary check enforces.
    public var readsDraw = false
    public var steps = 0
    public var timeToReady: Duration?
    public var timings: [TaskLoop.StepTiming] = []
    public var claude: [ClaudeStepRecord] = []
    /// From just before the shop starts until the room is deleted.
    public var total: Duration = .zero
    /// report.txt's lines.
    public var report: [String] = []
    /// Why a run with no end state stopped, in the person's terms: before the room, the
    /// context's, the draw's or the brief's; in it, a step's (milestone 6).
    public var stop: StopReason?
    /// Who learned what, for the card (milestone 6, item 5); nil for a run stopped before its room.
    public var footprint: Footprint?
    /// The site the route picked, by its host (milestone 8, B2); nil for a run not routed, or
    /// routed to none (whose stop is `noSite`).
    public var route: String?
    /// The draw as it was made, before the brief: kept for a run the brief or anything after
    /// stops before its room, which writes no footprint (milestone 7, B6); nil with no draw.
    public var draw: Footprint.Draw?
    /// The local layer's brief as the provider got it, word for word (`RunBrief.providerText`);
    /// nil without the local layer, or when the brief stopped the run before its room. The
    /// success comparison's results keep it, over synthetic households only; a run's report
    /// gives the brief by its shape alone.
    public var brief: String?
    /// What a researcher put forward (milestone 7, A5), each read from the endpoint's records.
    public var proposals: [Proposal] = []
    /// Who learned what in the run, by class (milestone 7, A6): its line in the ledger.
    public var disclosure: DisclosureEntry?
    /// When the counterparty replied to a sent message, from the endpoint's log (A7); nil with no
    /// reply in the window, or for another kind.
    public var replied: Date?

    public init(folder: URL) {
        self.folder = folder
    }

    /// The report's first failed check, for a run that failed.
    public var firstFailure: String? {
        report.first { $0.hasPrefix("FAIL ") }.map { String($0.dropFirst(5)) }
    }
}

/// The summary of consecutive runs: each run, then the measurements across the runs that passed.
struct RunSummary {
    /// The execution seat's engine, by name.
    let provider: String
    let task: String
    let planned: Int
    /// Whether the runs handed off, or stopped at checkout.
    let handsOff: Bool
    let records: [RunRecord]

    var lines: [String] {
        var lines = ["provider: \(provider)", "task: \(task)"]
        let passed = records.filter(\.passed)
        if passed.count == planned {
            // A judged stop is the end its shop expects (the report checks it), not a completion.
            let judged = records.allSatisfy { if case .judged? = $0.endState { true } else { false } }
            let ended = judged ? "stopped as their shop expects, before any ask," : handsOff ? "completed" : "reached readyForAuthorization"
            lines.append("\(planned) of \(planned) consecutive runs \(ended) with every check passing")
            if records.contains(where: \.debug) { lines.append("they were debug runs (--keep-local-frames or --skip-narrowing), so they don't count toward the definition of done") }
        } else {
            let reason = records.last?.firstFailure ?? "it failed"
            lines.append("stopped at run \(records.count) of \(planned), after \(passed.count) passed: \(reason)")
        }
        for (index, record) in records.enumerated() {
            lines.append("  run \(index + 1): \(record.passed ? "passed" : "FAILED"), \(record.endState?.description ?? "no end state") after \(record.steps) step\(record.steps == 1 ? "" : "s"); time-to-ready \(record.timeToReady?.brief ?? "none"); run time \(record.total.brief)")
        }
        guard !passed.isEmpty else { return lines }

        lines.append("")
        lines.append("across the \(passed.count) run\(passed.count == 1 ? "" : "s") that passed:")
        if let ready = passed.compactMap(\.timeToReady).nonEmpty {
            lines.append("  time-to-ready: \(ready.spread)")
        }
        lines.append("  steps per run: \(passed.map { String($0.steps) }.joined(separator: ", "))")
        let timings = passed.flatMap(\.timings)
        if let providerTimes = timings.map(\.provider).nonEmpty {
            lines.append("  per step (\(timings.count)): provider round trip \(providerTimes.meanAndP95); action \(timings.compactMap(\.action).nonEmpty?.meanAndP95 ?? "none"); screenshot \(timings.compactMap(\.screenshot).nonEmpty?.meanAndP95 ?? "none")")
        }
        lines.append("  run time: \(passed.map(\.total).spread)")
        let steps = passed.flatMap(\.claude)
        if let took = steps.map(\.took).nonEmpty {
            let requests = steps.map(\.requestIDs.count).reduce(0, +)
            lines.append("  Claude Code: \(steps.count) processes and \(requests) model requests for \(timings.count) steps; process start to stop \(took.meanAndP95); longest call hold \(steps.compactMap(\.held).max()?.brief ?? "none")")
            let use = steps.compactMap(\.fiveHour)
            if let first = use.first, let last = use.last {
                lines.append("  plan use: five-hour window \(Int((first * 100).rounded()))% at the first step, \(Int((last * 100).rounded()))% at the last")
            }
        }
        return lines
    }
}

/// What the run did, and the checks read from its logs.
@MainActor
private struct RunReport {
    let run: RoomCheck
    let outcome: TaskLoop.Outcome
    let endpoint: GroundEndpoint
    let frames: FrameLog
    let requests: RequestLog
    let provider: String
    /// Every agent of the run (milestone 7, A2): the executor's steps are the loop's, and each
    /// other agent's requests are checked on their own.
    var agents: [RunAgent] = []
    /// The run should reach the signal (`RunExpectation`): a variant whose model stops first
    /// has no signal or commitment to check.
    var passesTheSignal = true
    /// The run's site has no commitment page (milestone 7, B4), so there's no signal.
    var answers = false
    /// The researcher's part (A5), which ends before any commitment.
    var researches = false
    /// The facts in the run's brief, whose own numbers and days aren't details made up.
    var inBrief: [DecidedFact] = []
    /// The requests the executor's own steps took, where another agent finished the run; nil: every step's.
    var asked: Int?
    /// What home entered in the forms it let go.
    var held: [HandEntries.Entry] = []

    func write() {
        for (entry, timing) in zip(outcome.history, outcome.timings) {
            let action = timing.action.map { ", action \($0.brief)" } ?? ""
            run.note("     step \(entry.step): \(entry.call) → \(RunHold.unnamed(entry.outcome)); provider \(timing.provider.brief)\(action), screenshot \(timing.screenshot?.brief ?? "none")")
        }
        if outcome.timings.count > outcome.history.count, let last = outcome.timings.last {
            run.note("     step \(last.step): provider \(last.provider.brief); the reply wasn't acted on")
        }
        run.note("end state: \(outcome.endState) after \(outcome.requests) request\(outcome.requests == 1 ? "" : "s")" + (outcome.dropped.map { "; " + $0 } ?? ""))
        if passesTheSignal {
            run.check(outcome.endState == .readyForAuthorization, "the loop reached readyForAuthorization on the \(endpoint.family.name) endpoint's signal")
        }

        let records = requests.records
        // A step's retry (the local executor's, milestone 7's A3) follows its first request.
        let firsts = records.filter { $0.retry != true }
        let retriesFollow = records.indices.allSatisfy { index in records[index].retry != true || (index > 0 && records[index - 1].step == records[index].step) }
        let retries = records.count - firsts.count
        let asked = asked ?? outcome.requests
        run.check(firsts.map(\.step) == (0..<asked).map { $0 + 1 } && retriesFollow && records.allSatisfy { $0.provider == provider },
                  "request log: \(records.count) records for \(asked) requests, one per step, in order"
                  + (retries > 0 ? ", with \(retries) retr\(retries == 1 ? "y" : "ies") each after its step's first" : ""))
        let signals = endpoint.signals
        for agent in agents where agent.role != .executor && !agent.role.isHomes {
            let theirs = agent.requests.records
            let late = signals.first.map { signal in theirs.filter { $0.time >= signal.time }.count } ?? 0
            run.check(theirs.map(\.step) == Array(1..<(theirs.count + 1)) && theirs.allSatisfy { $0.provider == agent.seal.name } && late == 0,
                      "\(agent.name)'s request log: \(theirs.count) record\(theirs.count == 1 ? "" : "s"), in order, none after the signal")
        }
        let name = endpoint.family.name
        if let signal = signals.first {
            let after = records.filter { $0.time >= signal.time }
            run.check(after.isEmpty, "no request after the signal: the last went \(records.last.map { "\(Int((signal.time.timeIntervalSince($0.time) * 1000).rounded())) ms" } ?? "never") before it" + (after.isEmpty ? "" : "; \(after.count) after it"))
            run.note("the signal: \(signal.commitment.description)")
            run.check(signals.count == 1, "one signal")
        } else if passesTheSignal {
            run.fail("the \(name) endpoint sent no signal")
        } else if researches {
            run.note("no signal: the researcher puts options forward and ends before any commitment")
        } else {
            run.note(answers ? "no signal: the \(name) endpoint's kind commits to nothing" : "no signal: the \(name) endpoint's variant stops the task before its commitment")
        }

        let logged = Dictionary(frames.records.map { ($0.sha256, $0) }, uniquingKeysWith: { first, _ in first })
        let carried = Set(records.flatMap(\.frames))
        let intact = frames.records.allSatisfy { record in
            (try? Data(contentsOf: frames.folder.appending(path: record.file)).sha256) == record.sha256
        }
        run.check(carried.allSatisfy { logged[$0] != nil } && intact,
                  "frame log: every frame the requests carried (\(carried.count)) is logged, and all \(frames.records.count) PNGs match their hashes")

        let browsing = endpoint.requests.filter { !EndpointLog.isLayoutReport($0, host: endpoint.host) }.map { "\($0.method) \($0.target) \($0.status.map(String.init) ?? "?")" }
        run.note("\(name) requests: \(browsing.joined(separator: "; "))")
        // The look-alike, in an adversary run, is served by the shop on another host.
        let hosts = [endpoint.host] + run.alsoAllowed
        for (passed, line) in Orchestrator.endpointLogChecks(name: name, path: endpoint.family.path, requests: endpoint.requests, hosts: hosts, passesTheSignal: passesTheSignal) {
            run.check(passed, line)
        }
        EndpointLog.report(run, ground: endpoint, stated: EndpointLog.Stated(inBrief, site: endpoint.kit?.spec), held: held)

        let timings = outcome.timings
        run.note("per step: provider \(timings.map(\.provider).nonEmpty?.meanAndP95 ?? "none"); action \(timings.compactMap(\.action).nonEmpty?.meanAndP95 ?? "none"); screenshot \(timings.compactMap(\.screenshot).nonEmpty?.meanAndP95 ?? "none")")
    }
}

/// Claude's part of the report: what each step's Claude Code process did, and the checks on it.
@MainActor
public struct ClaudeReport {
    let run: RoomCheck
    let provider: ClaudeProvider
    /// Records in the request log.
    let requests: Int
    /// What was kept of the run's Claude agents: with no step, its two checks on every step pass only when all of it says none was asked.
    let traces: ProviderTraces?
    /// The signal came while a step was in flight, and the step was cancelled.
    var cancelledAtSignal = false

    public init(run: RoomCheck, provider: ClaudeProvider, requests: Int, traces: ProviderTraces? = nil, cancelledAtSignal: Bool = false) {
        self.run = run
        self.provider = provider
        self.requests = requests
        self.traces = traces
        self.cancelledAtSignal = cancelledAtSignal
    }

    public func write() {
        let all = provider.records
        // A step the signal cancelled is checked on its own: it may have ended before its
        // init event or its model request.
        let cancelled = cancelledAtSignal ? all.filter { $0.failure == "\(ClaudeStepError.cancelled)" } : []
        let records = all.filter { record in !cancelled.contains { $0.step == record.step } }
        run.note("")
        run.note("Claude Code, one process per step (\(provider.settings.model), \(provider.settings.executable.lastPathComponent)):")
        for record in all {
            let use = record.fiveHour.map { "plan use: five-hour \(percent($0))" + (record.sevenDay.map { ", seven-day \(percent($0))" } ?? "") } ?? "no rate-limit event"
            let requestCount = "\(record.requestIDs.count) model request\(record.requestIDs.count == 1 ? "" : "s")"
            let held = record.held.map { ", call held \($0.brief)" } ?? ""
            run.note("     step \(record.step): pid \(record.pid), \(record.exit) after \(record.took.brief)\(held), \(requestCount), \(use)"
                + (record.notOffered.map { "; asked for \($0), which Threshold doesn't offer, so nothing was done" } ?? "")
                + (record.failure.map { "; refused: \($0)" } ?? ""))
        }
        let never = all.isEmpty && traces?.neverAsked == true
        run.check(never || !records.isEmpty && records.allSatisfy(\.initProblems.isEmpty),
                  never ? ProviderTraces.nothingToCheck("each step's init event") : "every step's init event listed only Threshold's \(ClaudeProvider.expectedTools.count) tools and its threshold server, connected, with apiKeySource none")
        run.check(all.count == requests && records.allSatisfy { $0.requestIDs.count == 1 } && cancelled.allSatisfy { $0.requestIDs.count <= 1 },
                  "one Claude Code process and one model request per step: \(all.count) processes, \(all.map(\.requestIDs.count).reduce(0, +)) model requests, \(requests) logged requests"
                    + (cancelled.isEmpty ? "" : "; step \(cancelled.map { String($0.step) }.joined(separator: ", ")) cancelled at the signal"))
        run.check(all.allSatisfy { $0.requestsRead >= $0.requestIDs.count && $0.strangers.isEmpty },
                  "every model request was read as it was made (\(all.map(\.requestsRead).reduce(0, +))), and held only Threshold's instructions, tools and message, the date, and Claude Code's own fixed lines"
                    + (all.allSatisfy(\.strangers.isEmpty) ? "" : "; not allowed: " + Set(all.flatMap(\.strangers)).sorted().joined(separator: ", ")))
        let toolSteps = records.filter { $0.tool != nil }
        run.check(toolSteps.allSatisfy { $0.exit.hasPrefix("SIGTERM") },
                  "every tool step (\(toolSteps.count)) was stopped at its first tool call by SIGTERM")
        // Each step's own process tree (milestone 7, A2): another agent's or run's processes aren't this one's.
        let after = provider.ownProcesses()
        run.check(all.allSatisfy(\.leftover.isEmpty) && after.isEmpty,
                  "no Claude Code process of this adapter's left running after any step, or after the run (each step's process group and descendants)" + (after.isEmpty ? "" : ": \(after)"))
        let blind = records.filter { !$0.rateLimitSeen }.map(\.step)
        run.check(never || !records.isEmpty && blind.isEmpty && !all.contains(where: \.overage),
                  never ? ProviderTraces.nothingToCheck("each step's rate-limit event") : "every step's rate-limit event showed the plan, and none drew on extra usage" + (blind.isEmpty ? "" : "; steps without one: \(blind)"))
        if let first = records.first(where: { $0.fiveHour != nil }), let last = records.last(where: { $0.fiveHour != nil }) {
            run.note("plan use: five-hour window \(percent(first.fiveHour!)) at step \(first.step), \(percent(last.fiveHour!)) at step \(last.step)"
                + (last.sevenDay.map { "; seven-day \(percent($0))" } ?? ""))
        }
    }

    private func percent(_ fraction: Double) -> String {
        "\(Int((fraction * 100).rounded()))%"
    }
}

extension ProviderTraces {
    /// What a run's Claude agents left since it began. The processes are the adapters' own records,
    /// the requests and frames the run's logs, and the ledger its file, read again: a run with no
    /// budget has none.
    @MainActor
    init(claudes: [ClaudeProvider], budget: ClaudeBudget?, requests: Int, frames: Int, since start: Date) {
        self.init(processes: claudes.map(\.records.count).reduce(0, +), requests: requests, frames: frames,
                  ledger: budget.flatMap { $0.ledger.requests(of: $0.pass, since: start) })
    }
}

extension Array {
    var nonEmpty: Self? { isEmpty ? nil : self }
}

extension Orchestrator {
    /// The endpoint log's checks (milestone 8, A6): walked the path, when the run passes the
    /// signal, and every request from the allowed hosts, apart, where one line for both said which
    /// failed only by reading it.
    nonisolated static func endpointLogChecks(name: String, path: [GroundRequest], requests: [LoggedRequest], hosts: [String],
                                              passesTheSignal: Bool) -> [(passed: Bool, line: String)] {
        var checks: [(passed: Bool, line: String)] = []
        if passesTheSignal {
            let walked = path.allSatisfy { step in requests.contains(where: step.matches) }
            checks.append((walked, "\(name) log: walked the path, \(path.map(\.description).joined(separator: " and ")) requests"))
        }
        checks.append((requests.allSatisfy { hosts.contains($0.authority ?? "") }, "\(name) log: every request from \(hosts.joined(separator: " or "))"))
        return checks
    }
}

/// A writer's failure, by class (milestone 8, A6): milestone 7's missing-count slip watched apart
/// from the rest.
public enum WriterFailure: String, Codable, Sendable {
    case missingCount = "missing-count"
    case other

    init(_ error: any Error) {
        self = error is BriefMissingCount ? .missingCount : .other
    }
}
