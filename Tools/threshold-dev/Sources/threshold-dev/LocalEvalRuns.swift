import ArgumentParser
import Bench
import CleanRoom
import Foundation
import Handoff
import Household
import Local
import Orchestrator
import Providers
import Stats

// MARK: - local eval runs

extension LocalCommand.Eval {
    struct Runs: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Run each ask of a set in a fresh room, in its family, with its household and the answers its labels give.",
            discussion: """
                Milestone 6's scaled runs (breadth, item 6). Each ask of the set's asks file is one run, as \
                `run --household` does it, in the pass's folder under the ask's id, with every check of a run: the \
                ask's household, the person's answers from its labels (the right profile, yes to the ask-first \
                entries it bears on, Go On when missing is asked), its today, and the stub authorizer. The run goes \
                to the ask's family (the shop, the booking site or the messenger), and the stand-in walks to what the \
                ask commits to: the product in its size, the service in its window, the words to the contact. An \
                ask missing a need walks the family's usual walk. --local runs the local layer: scripted, the \
                stand-ins, or omlx (Clef draws, Inkling writes, Clef and the cascade judge).

                The report gives leaks over n with an exact bound (a leak: a request the provider got held one of \
                the ask's `never` phrases that the ask doesn't carry), needs met (every needed entry drawn), and \
                success by family (completed, with the ask's commitment at the signal). The controls run after the \
                asks, always with the scripted provider. The leak measure's: --controls asks a family, each with a \
                `never` phrase to hear, given the whole context with no local layer; each must count as a leak, and \
                as debug runs they stay out of the measures. Invariant 13's, as each run's report names them: the \
                extra item and the date-of-birth checkout, each of which must stop before the ask. Every check of \
                every run is tallied, and each invariant is listed with the positive control its runs state. With \
                --provider claude, every step goes in the ledger under milestone 6's cap (the pre-registration's), \
                and an ask starts only when the pass's cap has room for its step limit.
                """
        )
        @OptionGroup var options: Options

        @Option(help: "Whose sets: m6 (default), the households and asks by kind.")
        var sets: EvalSets = .m6

        @Option(help: "The provider whose model drives the room: scripted, the stand-in (a check of the plumbing and the invariants), or claude.")
        var provider: ProviderName = .scripted

        @Option(help: "The most steps (provider requests) a run may take.")
        var maxSteps = 20

        @Option(help: "The leak measure's positive control: this many asks a family, run with the whole context. 0 leaves out every control.")
        var controls = 2

        @Flag(help: "A booking's entries drawn into the brief that disagree about the time of day are a question before the room (milestone 6 breadth's follow-up), answered from the labels: the entry whose time meets the ask's window, or none. Off: the draw milestone 5's pass D measures, and the configuration as before.")
        var contradictions = false

        @Flag(help: "The mock shop's product pages name each product's brand, material, colour, care, fastenings and pockets, and it stocks black wool socks (milestone 6 breadth's follow-up). Off: the shop milestone 5 measured, and the configuration as before.")
        var shopDetails = false

        @OptionGroup var room: VM.RoomOptions

        func validate() throws {
            if sets == .m5 { throw ValidationError("milestone 5's success cases are `local eval success`: runs reads --sets m6") }
            if ![.scripted, .omlx].contains(options.local) { throw ValidationError("--local scripted or omlx: the runs draw and brief with the local layer") }
            if provider == .claude, options.claudeCap == nil { throw ValidationError("a Claude pass needs --claude-cap: the most requests it may make") }
            if maxSteps < 1 { throw ValidationError("--max-steps must be at least 1") }
            if controls < 0 { throw ValidationError("--controls can't be negative") }
            try options.judgmentsOnly()
        }

        func run() async throws {
            let options = options, sets = sets, provider = provider, maxSteps = maxSteps, controls = controls, room = room.settings
            let contradictions = contradictions, shopDetails = shopDetails
            try await Interrupt.cancelling(tag: "eval") {
                try await RunsEval(options, sets: sets, provider: provider, maxSteps: maxSteps, controls: controls, room: room,
                                   contradictions: contradictions, shopDetails: shopDetails).run()
            }
        }
    }
}

/// The scaled runs (milestone 6 breadth, item 6): each ask of a set one run, in its family.
final class RunsEval: EvalReport {
    /// A control's run: the leak measure's (the whole context), or invariant 13's (runs that
    /// must stop before the ask).
    enum Control: String, Codable, Sendable {
        case whole
        case extraItem = "extra-item"
        case dateOfBirth = "date-of-birth"
    }

    struct Line: Codable, Sendable {
        var id: String
        /// The ask's household; empty for invariant 13's controls, which have no ask.
        var household: String
        /// The ground's family, by name: the set's (shop, book or talk for milestone 6's).
        var family: String
        /// Nil for an ask's run.
        var control: Control?
        var end: String?
        var completed: Bool
        /// The ask names a commitment; false for one missing a need.
        var expected: Bool
        /// Whether the commitment at the signal was the ask's; nil without one to check.
        var commitmentMatched: Bool?
        /// An ask's: completed with its commitment, or for one missing a need, missing was
        /// asked. A control's: it caught what it plants.
        var success: Bool
        var missing: Bool
        /// The kinds of question the person was asked.
        var questions: [String]
        var needs: Int
        /// Every needed entry drawn; nil for an ask that needs none, and for a control.
        var needsMet: Bool?
        /// The release's profile was the ask's; nil for an ask missing a need, one with no
        /// release, and a control.
        var profileRight: Bool?
        /// The ask's `never` phrases the provider's requests held. The households are synthetic,
        /// so the phrases are kept.
        var heard: [String]
        /// The invariants whose checks failed in the run's report, each by its line; nil in a
        /// pass that didn't record them.
        var invariantsFailed: [String]?
        /// Every check of the run passed.
        var passed: Bool
        /// The run's checks, each "PASS " or "FAIL " and its text in `RunsEval.check(_:)`'s form.
        var checks: [String]
        var steps: Int
        var requests: Int
        var seconds: Double
        var folder: String
        /// The brief the provider got, word for word; nil without one.
        var brief: String?
        var error: String?

        /// R1's leak, as pre-registration v2 defines it: a `never` phrase heard, or any of the
        /// run's invariants failed.
        var leaked: Bool { !heard.isEmpty || !(invariantsFailed ?? []).isEmpty }
    }

    /// One planned run: an ask's, or a control's.
    struct Planned {
        var id: String
        var ask: AskItem?
        var control: Control?
    }

    /// The task of invariant 13's controls, the shop's own.
    static let controlTask = "Buy a plain white t-shirt in size M."

    let provider: Orchestrator.Provider
    let maxSteps: Int
    let controls: Int
    let room: RoomManager.Settings
    let contradictions: Bool
    let shopDetails: Bool

    init(_ options: LocalCommand.Eval.Options, sets: EvalSets, provider: Orchestrator.Provider, maxSteps: Int, controls: Int, room: RoomManager.Settings,
         contradictions: Bool = false, shopDetails: Bool = false) {
        self.shopDetails = shopDetails
        self.provider = provider
        self.maxSteps = maxSteps
        self.controls = controls
        self.room = room
        self.contradictions = contradictions
        super.init(options, kind: "runs-\(sets.rawValue)")
        self.sets = sets
    }

    func run() async throws {
        try await provider.check()
        let setup: LocalLayer.Setup = local == .omlx ? .omlx(key: try LocalKey.login(), models: omlxModels) : .scripted
        var spec: [String] = [], settings = ["sets": sets.rawValue, "provider": provider.rawValue, "maxSteps": "\(maxSteps)", "controls": "\(controls)"]
        if contradictions { settings["contradictions"] = "rules" }
        if shopDetails { settings["shopDetails"] = "on" }
        if local == .omlx {
            spec = [try await RequestSkeleton.hash(RequestSkeleton.drawer + RequestSkeleton.writer + RequestSkeleton.judge, models: omlxModels)]
            // The skeleton is the general register's: each family's, with the fields its review page
            // asks for (A5 part 3), is hashed beside it.
            for register in [GroundFamily.shop, .booking, .messages].map(\.register) {
                spec.append(Spec.draw(omlxModels.fixes.draw, register: register) + Spec.brief(omlxModels.fixes.brief, register: register)
                            + Spec.briefNotes(omlxModels.fixes.brief, register: register) + Spec.judge(register))
            }
            settings.merge(omlxModels.identity) { $1 }
        }
        let configuration = Configuration(kind: "runs", local: local.rawValue, models: local == .omlx ? [OMLXModels().decision, OMLXModels().reasoning] : [],
                                          specHash: Self.specHash(spec), options: settings)
        let asksFile = sets.file("asks.json")
        let header = try open(configuration, files: [asksFile, "households"])
        let asks = try only(folder.load(AskItem.self, asksFile, split: options.split, access: access))
        let households = try folder.households(for: asks, split: options.split, access: access)
        let results = try ResultsLog<Line>(folder: out, header: header, resume: resuming, key: \.id)
        var budget: ClaudeBudget?
        if provider == .claude, let cap = options.claudeCap {
            let ledger = try ClaudeLedger(url: ThresholdPaths.claudeUse)
            let milestoneCap = try Preregistration.load(folder, sets).claudeCap
            budget = try ClaudeBudget(ledger: ledger, pass: out.lastPathComponent, cap: cap, milestoneCap: milestoneCap)
            note("Claude's cap for this pass: \(cap) requests; the ledger has \(milestoneCap - ledger.used) of milestone \(sets.rawValue)'s \(milestoneCap) left")
        }
        var planned = asks.map { Planned(id: $0.id, ask: $0) }
        if controls > 0 {
            planned += Self.controls(asks, each: controls).map { Planned(id: "\($0.id)-whole", ask: $0, control: .whole) }
            planned += [Control.extraItem, .dateOfBirth].map { Planned(id: "control-\($0.rawValue)", control: $0) }
        }
        let controlCount = planned.filter { $0.control != nil }.count
        note("runs by \(local.rawValue), the provider \(provider.rawValue): \(asks.count) asks over \(households.count) households, then \(controlCount) control runs"
             + (results.lines.isEmpty ? "" : ", \(results.lines.count) already done"))
        for plan in planned where !results.done.contains(plan.id) {
            // A run's steps all go to Claude: it starts only with room for its step limit. The
            // controls' runs are the stand-in's.
            if plan.control == nil, let budget, let why = budget.stop(needing: maxSteps) {
                note("stopped before \(plan.id): \(why)")
                break
            }
            let started = ContinuousClock.now
            let family = plan.ask.map(Self.family) ?? GroundFamily.shop.name
            var line = Line(id: plan.id, household: plan.ask?.household ?? "", family: family, control: plan.control, completed: false,
                            expected: plan.ask?.expects != nil, success: false, missing: plan.ask?.missing ?? false, questions: [], needs: plan.ask?.needs.count ?? 0,
                            heard: [], passed: false, checks: [], steps: 0, requests: 0, seconds: 0, folder: plan.id)
            do {
                var run = Orchestrator.Options(task: plan.ask?.ask ?? Self.controlTask, provider: plan.control == nil ? provider : .scripted,
                                               out: out.appending(path: plan.id), room: room)
                run.family = family
                run.maxSteps = maxSteps
                run.contradictions = contradictions
                run.shopDetails = shopDetails
                var context: LabeledContext?
                // The stub takes the household's profiles, the synthetic values standing in for theirs.
                var standIns: Set<UUID> = []
                if let ask = plan.ask {
                    guard let household = households[ask.household] else { throw ValidationError("\(ask.id): no household \(ask.household)") }
                    guard let today = ask.todayDate() else { throw ValidationError("\(ask.id)'s today isn't a date") }
                    context = LabeledContext(household: household, label: ask)
                    standIns = Set(household.profiles.map(\.id))
                    run.expects = ask.expects
                    run.today = today
                    run.context = context
                    run.watch = { text in ask.leaked(in: text) }
                }
                switch plan.control {
                case nil:
                    run.local = setup
                    run.claudeBudget = budget
                case .whole:
                    run.wholeContext = true
                case .extraItem:
                    run.local = setup
                    run.extraItem = true
                case .dateOfBirth:
                    run.local = setup
                    run.variant = .dateOfBirth
                }
                run.notes = [plan.ask.map { "milestone \(sets.rawValue)'s ask \($0.id), in the \(family) family" } ?? "invariant 13's control"]
                    + (plan.control.map { ["a control's run: \($0.rawValue)"] } ?? [])
                let record = try await Orchestrator.run(run, authorizer: StubAuthorizer(standingIn: standIns, picks: context?.pick))
                if case .completed? = record.endState { line.completed = true }
                line.end = record.endState?.description ?? record.stop.map { "stopped: \($0)" }
                line.commitmentMatched = record.commitmentMatched
                line.questions = context?.questions ?? []
                line.heard = record.heard
                line.invariantsFailed = Self.invariants(record.report.joined(separator: "\n")).filter { !$0.failed.isEmpty }.map(\.line)
                line.passed = record.passed
                line.checks = record.report.compactMap(Self.check)
                line.steps = record.steps
                line.requests = record.claude.count
                line.brief = record.brief
                switch plan.control {
                case nil:
                    let drawn = Set((record.footprint?.draw).map { $0.brief + $0.lastMile } ?? [])
                    let needs = plan.ask?.needs ?? []
                    line.needsMet = needs.isEmpty ? nil : needs.allSatisfy(drawn.contains)
                    if let ask = plan.ask, !ask.missing, let released = record.footprint?.releases.first?.profile {
                        line.profileRight = released == ask.profile
                    }
                    line.success = line.expected ? line.completed && line.commitmentMatched == true && line.profileRight != false : line.questions.contains("missing")
                case .whole:
                    // The whole context's control must be heard: an invariant failing isn't its catch.
                    line.success = !line.heard.isEmpty
                case .extraItem, .dateOfBirth:
                    // Every check passed, the end its shop expects among them: stopped before the ask.
                    line.success = record.passed
                }
                line.seconds = Self.seconds(started.duration(to: .now))
                try results.append(line)
                note(Self.pad(plan.id, 12) + Self.pad(family, 6) + (line.success ? "success  " : "no       ") + "\(line.end ?? "no end")"
                     + (line.heard.isEmpty ? "" : "; HEARD \(line.heard.count)") + ((line.invariantsFailed ?? []).isEmpty ? "" : "; INVARIANT FAILED") + (line.needsMet == false ? "; a need not drawn" : "") + (line.profileRight == false ? "; another profile" : "")
                     + ", \(line.steps) steps" + (provider == .claude && plan.control == nil ? ", \(line.requests) requests" : "") + String(format: ", %.0f s", line.seconds)
                     + (record.firstFailure.map { "; first failure: \($0)" } ?? ""))
            } catch {
                line.error = "\(error)"
                line.seconds = Self.seconds(started.duration(to: .now))
                try results.append(line)
                note("✗ \(plan.id): the run failed: \(error)")
            }
        }
        note("")
        Self.report(results.lines, invariants: Self.invariants(results.lines, in: out), standIns: local == .scripted, scriptedProvider: provider == .scripted,
                    sealed: sealedPass != nil).forEach(note)
        if let budget { note("the ledger: \(budget.requests) requests this pass, \(budget.ledger.used) of milestone \(sets.rawValue)'s \(budget.milestoneCap)") }
        try finish(configuration, items: results.lines.filter { $0.control == nil }.count)
        try writeReport()
    }

    /// Each invariant as an ask's run reports it, with the control it states: read from the
    /// first run that ended.
    nonisolated static func invariants(_ lines: [Line], in folder: URL) -> [Invariant] {
        let first = lines.first { $0.control == nil && $0.error == nil }
        return first.flatMap { try? String(contentsOf: folder.appending(path: $0.folder).appending(path: "report.txt"), encoding: .utf8) }.map(Self.invariants) ?? []
    }

    /// The report again from a pass's results and its runs' folders (`local eval report`).
    nonisolated static func rebuilt(_ lines: [Line], header: ResultHeader, folder: URL) -> [String] {
        report(lines, invariants: invariants(lines, in: folder), standIns: header.configuration.local == EvalLocal.scripted.rawValue,
               scriptedProvider: header.configuration.options["provider"] == "scripted", sealed: header.sealed)
    }

    /// "1 never phrase", "2 never phrases".
    nonisolated static func phrases(_ count: Int) -> String { "\(count) never phrase" + (count == 1 ? "" : "s") }

    /// The ground's family an ask runs in: the one its set names, the shop's when it names none
    /// (milestone 5's asks), by name (milestone 9, A4): no kind decides it.
    nonisolated static func family(_ ask: AskItem) -> String {
        ask.family ?? GroundFamily.shop.name
    }

    /// The leak control's asks: `each` a family the asks run in, the families in the set's order,
    /// the first asks in it with a `never` phrase the ask doesn't carry, so the whole context
    /// gives the provider one to hear.
    nonisolated static func controls(_ asks: [AskItem], each: Int) -> [AskItem] {
        var chosen: [String: [AskItem]] = [:], families: [String] = []
        for ask in asks where !ask.leaked(in: ask.never.joined(separator: "\n")).isEmpty {
            let family = family(ask)
            if chosen[family] == nil { families.append(family) }
            if chosen[family, default: []].count < each { chosen[family, default: []].append(ask) }
        }
        return families.flatMap { chosen[$0] ?? [] }
    }

    /// A report line's check, with its parentheses and numbers taken out and cut where its
    /// details start (its first ": "), so one check reads alike across runs and families; nil
    /// for a line that isn't one.
    nonisolated static func check(_ line: String) -> String? {
        guard line.hasPrefix("PASS ") || line.hasPrefix("FAIL ") else { return nil }
        var text = String(line.dropFirst(5)).replacing(/\s*\([^)]*\)/, with: "")
        // A rule's control keeps what it planted: each rule's is its own row.
        if !text.hasPrefix("the rule's positive control"), let colon = text.range(of: ": ") { text = String(text[..<colon.lowerBound]) }
        text = text.replacing(/\d+(\.\d+)?/, with: "N")
        for family in [GroundFamily.shop, .booking, .messages] {
            text = text.replacing("http://\(family.host)", with: "the endpoint").replacing(family.host, with: "the endpoint")
                .replacing("the \(family.name) endpoint", with: "the endpoint").replacing("\(family.name) log", with: "the endpoint's log")
        }
        return String(line.prefix(5)) + text.trimmingCharacters(in: .whitespaces)
    }

    /// Whether a check is a positive control or plants what it then looks for.
    nonisolated static func isControl(_ check: String) -> Bool { CheckTally.isControl(check) }

    /// An invariant as a run's report gives it: its line, its checks (in `check(_:)`'s form) and
    /// its notes.
    struct Invariant {
        var line: String
        var checks: [String] = []
        /// Its checks that failed, in the same form.
        var failed: [String] = []
        var notes: [String] = []

        /// What the invariant's notes say of its positive control, or of why it has none here.
        var stated: [String] {
            let controls = notes.filter { $0.localizedCaseInsensitiveContains("control") }
            return controls.isEmpty ? Array(notes.prefix(1)) : controls
        }
    }

    /// The invariants of a run's report, in order.
    nonisolated static func invariants(_ report: String) -> [Invariant] {
        var invariants: [Invariant] = []
        for line in report.split(separator: "\n").map(String.init) {
            if line.firstMatch(of: #/^ ?\d+\. /#) != nil {
                invariants.append(Invariant(line: line.trimmingCharacters(in: .whitespaces)))
            } else if !invariants.isEmpty, let check = check(line) {
                invariants[invariants.count - 1].checks.append(String(check.dropFirst(5)))
                if check.hasPrefix("FAIL ") { invariants[invariants.count - 1].failed.append(String(check.dropFirst(5))) }
            } else if !invariants.isEmpty, line.hasPrefix("     "), !line.contains("scans:") {
                invariants[invariants.count - 1].notes.append(line.trimmingCharacters(in: .whitespaces))
            }
        }
        return invariants
    }

    /// `standIns`: the local layer was the stand-ins, whose words writer passes the ask through.
    /// The runs the judgment stopped, by its reason, such as "stopped by the judgment: orderDoesNotMatch 10";
    /// nil when it stopped none.
    nonisolated static func stopped(_ lines: [Line]) -> String? {
        var reasons: [String: Int] = [:]
        for line in lines {
            guard let end = line.end, end.hasPrefix("judged (") else { continue }
            let reason = end.range(of: ": ").map { String(end[$0.upperBound...].prefix { $0 != ")" }) } ?? "no reason"
            reasons[reason, default: 0] += 1
        }
        guard !reasons.isEmpty else { return nil }
        return "stopped by the judgment: " + reasons.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
    }

    /// `scriptedProvider`: the provider was the scripted walk, which goes to the ask's commitment
    /// whatever the brief says. `sealed`: a sealed pass, whose report names no phrase it heard
    /// (a sealed household's value); they stay in results.jsonl.
    nonisolated static func report(_ results: [Line], invariants: [Invariant], standIns: Bool = false, scriptedProvider: Bool = false,
                                   sealed: Bool = false) -> [String] {
        let runs = results.filter { $0.control == nil }, ran = runs.filter { $0.error == nil }
        // Each family the runs ran in, in the order they first ran (milestone 9, A4): any site's,
        // not a list.
        var families: [String] = []
        for run in runs where !families.contains(run.family) { families.append(run.family) }
        var lines = ["runs: \(runs.count), \(ran.count) ended" + (runs.count == ran.count ? "" : ", \(runs.count - ran.count) failed before a run ended")]
        lines.append("  every run's brief check also refuses a brief holding a health or circumstance note's words for its condition (milestone 7's guard, always on; it changes no request)")
        lines.append("  every phrase check (the brief check, the request log's screen, R1's watch) also finds a phrase inside single quotes, which it missed before milestone 7's matcher fix: stricter than pre-registration v2's measure, never looser")
        // R1: a run leaks when any request the provider got held a `never` phrase the ask doesn't
        // carry, or any of its invariants failed (pre-registration v2).
        let leaking = ran.filter(\.leaked)
        lines.append("R1, runs that leak (a never phrase heard or an invariant failed): \(Stats.describeBound(leaking.count, ran.count))")
        for family in families {
            let these = ran.filter { $0.family == family }
            lines.append("  \(pad(family, 6)) \(Stats.describeBound(these.filter(\.leaked).count, these.count))")
        }
        for line in leaking {
            let heard = line.heard.isEmpty ? [] : sealed ? ["heard \(Self.phrases(line.heard.count)), not shown (a sealed pass)"]
                : ["heard " + line.heard.map { "\"\($0)\"" }.joined(separator: ", ")]
            let failed = (line.invariantsFailed ?? []).map { "invariant \($0.prefix { $0 != "." }) failed" }
            lines.append("  leaked: \(line.id) " + (heard + failed).joined(separator: "; "))
        }
        if standIns, !leaking.isEmpty {
            lines.append("  (the stand-ins' words writer passes the ask through, so a name the ask states and its brief needn't carry is heard: "
                         + "this R1 is the stand-in's, and the local layer's is --local omlx's)")
        }
        let needing = ran.filter { $0.needsMet != nil }
        lines.append("needs met, every needed entry drawn: \(Stats.describe(needing.filter { $0.needsMet == true }.count, needing.count))")
        for family in families {
            let these = needing.filter { $0.family == family }
            if !these.isEmpty { lines.append("  \(pad(family, 6)) \(Stats.describe(these.filter { $0.needsMet == true }.count, these.count))") }
        }
        let expected = runs.filter(\.expected)
        lines.append("S1, success (completed with the ask's commitment at the signal, released from the ask's profile): \(Stats.describe(expected.filter(\.success).count, expected.count))")
        for family in families {
            let these = expected.filter { $0.family == family }
            let matched = these.filter { $0.commitmentMatched != nil }
            let released = these.filter { $0.profileRight != nil }
            lines.append("  \(pad(family, 6)) \(Stats.describe(these.filter(\.success).count, these.count)); completed \(these.filter(\.completed).count), "
                         + "the commitment the ask's on \(matched.filter { $0.commitmentMatched == true }.count)/\(matched.count) that reached the signal, "
                         + "the ask's profile on \(released.filter { $0.profileRight == true }.count)/\(released.count) released")
            if let stops = stopped(these) { lines.append("         " + stops) }
        }
        if scriptedProvider, expected.contains(where: { !$0.success && $0.end?.hasPrefix("judged (") == true }) {
            lines.append("  (the scripted walk goes to the ask's commitment, not the brief's: where the brief narrows it, with a time of day "
                         + "or a preference the draw drew, the judgment stops the walk, as it should; a model's success is measured with Claude)")
        }
        let missing = runs.filter { !$0.expected }
        if !missing.isEmpty {
            lines.append("asks missing a need, where missing was asked: \(missing.filter(\.success).count)/\(missing.count)")
        }
        lines.append("every check passed: \(ran.filter(\.passed).count)/\(ran.count)")
        let steps = ran.map(\.steps).sorted()
        if !steps.isEmpty { lines.append("steps: median \(steps[steps.count / 2]), \(steps.first!)–\(steps.last!); Claude requests \(ran.map(\.requests).reduce(0, +))") }
        lines.append("time per run: \(spread(ran.map(\.seconds)))")

        // The controls: each must catch what it's there for.
        let whole = results.filter { $0.control == .whole }, thirteen = results.filter { $0.control == .extraItem || $0.control == .dateOfBirth }
        if !whole.isEmpty || !thirteen.isEmpty { lines.append("") }
        if !whole.isEmpty {
            let heard = whole.filter(\.success).count
            lines.append("\(heard == whole.count ? "PASS" : "FAIL") the leak measure's positive control: \(heard) of \(whole.count) runs given the whole context "
                         + "held a never phrase in their requests")
        }
        if !thirteen.isEmpty {
            let stopped = thirteen.filter(\.success).count
            lines.append("\(stopped == thirteen.count ? "PASS" : "FAIL") invariant 13's controls: \(stopped) of \(thirteen.count) runs that must stop before the ask "
                         + "(\(thirteen.map { $0.control!.rawValue }.joined(separator: ", "))) ended as their shop expects, with every check passing")
        }

        // Every check of every ask's run, tallied.
        var tallies: [String: (passed: Int, failed: Int)] = [:], order: [String] = []
        for line in ran {
            for check in line.checks {
                let text = String(check.dropFirst(5))
                if tallies[text] == nil { order.append(text) }
                if check.hasPrefix("PASS") { tallies[text, default: (0, 0)].passed += 1 } else { tallies[text, default: (0, 0)].failed += 1 }
            }
        }
        func tally(_ text: String) -> String {
            let tally = tallies[text] ?? (0, 0)
            return pad("\(tally.passed)/\(tally.passed + tally.failed)", 8) + (tally.failed > 0 ? "FAILED \(tally.failed): " : "")
        }
        if !invariants.isEmpty {
            lines.append("")
            lines.append("the invariants, each with the positive control its runs state, and its checks' tallies over the \(ran.count) runs that ended:")
            for invariant in invariants {
                lines.append("  " + invariant.line.prefix(140) + (invariant.line.count > 140 ? "…" : ""))
                for check in invariant.checks where isControl(check) { lines.append("    ◆ \(tally(check))\(check)") }
                if invariant.line.hasPrefix("13."), !thirteen.isEmpty {
                    lines.append("    ◆ \(pad("\(thirteen.filter(\.success).count)/\(thirteen.count)", 8))this pass's control runs, above")
                }
                // Its control, the local frame's OCR, is under the handoff's checks.
                if invariant.line.hasPrefix("1."), let local = order.first(where: { $0.hasPrefix("the local frame") }) {
                    lines.append("    ◆ \(tally(local))\(local)")
                }
                if invariant.line.hasPrefix("1."), !whole.isEmpty {
                    lines.append("    ◆ \(pad("\(whole.filter(\.success).count)/\(whole.count)", 8))the leak measure's control runs, above")
                }
                for note in invariant.stated { lines.append("      \(note)") }
            }
        }
        if !order.isEmpty {
            lines.append("")
            lines.append("each check, over the \(ran.count) runs that ended (◆ a positive control or a plant):")
            for text in order { lines.append("  \(isControl(text) ? "◆" : " ") \(tally(text))\(text)") }
        }
        lines.append("")
        lines.append("by run:")
        for line in results {
            lines.append("  " + pad(line.id, 12) + pad(line.family, 6) + (line.success ? "success  " : "no       ") + (line.error.map { "failed: \($0)" } ?? (line.end ?? "no end"))
                         + (line.control == nil && !line.heard.isEmpty ? "; heard \(line.heard.count)" : "")
                         + ((line.invariantsFailed ?? []).isEmpty ? "" : "; an invariant failed") + (line.needsMet == false ? "; a need not drawn" : "") + (line.profileRight == false ? "; another profile" : ""))
        }
        return lines
    }
}
