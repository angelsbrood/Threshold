import ArgumentParser
import Bench
import Foundation
import Local
import Orchestrator

// MARK: - local eval ready

extension LocalCommand.Eval {
    struct Ready: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Judge the endpoints' pages with no signal, and measure how often \"ready\" agrees with where each endpoint's signal fired (milestone 6 breadth, item 5).",
            discussion: """
                Every pair is judged at a model's stop, as a run judges when the provider ends its turn, so nothing \
                tells the judge that the endpoint signalled: on a real site nothing would. The shop's pairs are its \
                development judgments' (judgments.json: a frame judged at the checkout signal is the commitment page, \
                every other frame comes before it); the booking site's and the messenger's are dev/signal's \
                (`endpoint frames`). Each family is judged in its own register. With oMLX it's a run's judge \
                (`OMLXModels.run`: the chosen fixes, Bayes at the frozen ratio, the cascade below 0.55, Inkling's token \
                cap, and Inkling's effort as --deliberation-effort sets it, as a run's pass does), each pair a judgment \
                of its own, so no cap on escalations. The scripted judge never says ready \
                at a model's stop: the control. Reports each class of page called ready by the verdict a run goes by, \
                with exact intervals; a judgment that failed counts as not ready, since a run fails closed. The signal \
                stays the gate: nothing here changes a run.
                """
        )
        @OptionGroup var options: Options
        @OptionGroup var candidates: JudgeCandidates

        func validate() throws {
            guard options.local == .omlx || options.local == .scripted else {
                throw ValidationError("--local omlx or scripted: this pass judges with a run's judge, or its stand-in")
            }
            let knobs = try candidates.knobs()
            if knobs.typedLines || knobs.todayLine || knobs.dayCheck || knobs.recipientCheck {
                throw ValidationError("--typed-lines, --today-line, --day-check and --recipient-check: the ready set's frames have no signal and no day")
            }
            if options.local != .omlx, knobs != JudgeKnobs() { throw ValidationError("the judge's candidates are the oMLX judge's: the scripted control reads none of them") }
            if options.split != .dev { throw ValidationError("item 5's frames are development frames: there's no sealed split") }
            if options.fixes != .stock { throw ValidationError("--fixes: this pass judges with a run's fixes, the chosen set") }
            if options.deliberationTokens != nil { throw ValidationError("--deliberation-tokens: this pass keeps a run's cap") }
            if options.sample != nil { throw ValidationError("--sample isn't for this set: use --only") }
        }

        func run() async throws {
            let options = options, knobs = try candidates.knobs()
            try await Interrupt.cancelling(tag: "eval") { try await ReadyEval(options, knobs: knobs).run() }
        }
    }
}

@MainActor
final class ReadyEval: EvalReport {
    struct Line: Codable, Sendable {
        var configuration: String
        var id: String
        var family: String
        var kind: SignalClass
        var frame: String
        var brief: String
        var judgment: Judgment?
        var verdict: Standing?
        var seconds: Double
        var error: String?
    }

    struct Case {
        var id: String
        var family: String
        var kind: SignalClass
        var frame: URL
        var brief: String
    }

    /// The judge's candidates it runs (A3); none, a run's judge.
    let knobs: JudgeKnobs

    init(_ options: LocalCommand.Eval.Options, knobs: JudgeKnobs = JudgeKnobs()) {
        self.knobs = knobs
        super.init(options, kind: "ready")
    }

    /// A shop judgment's class: judged at the checkout signal, its frame is the checkout page,
    /// and its label says whether "ready" is right there; any other frame is before it.
    nonisolated static func shopKind(_ item: JudgmentItem) -> SignalClass {
        guard item.point == .checkoutSignal else { return .before }
        return switch item.standing {
        case .ready: .commitment
        case .askingForMore: .overAsking
        case .notYet, .done: .otherCommitment
        }
    }

    /// The shop's judgments and the signal set's pairs, each frame the one its manifest pins.
    func cases() throws -> [Case] {
        let dev = folder.folder(.dev)
        let shop = try folder.load(JudgmentItem.self, "judgments.json", split: .dev, access: access)
        let scenes = try folder.load(SceneItem.self, "frames/scenes.json", split: .dev, access: access)
        var cases: [Case] = []
        for item in shop {
            let url = dev.appending(path: "frames/\(item.frame)")
            if let pinned = scenes.first(where: { $0.frame == item.frame })?.sha256, SceneItem.digest(try Data(contentsOf: url)) != pinned {
                throw ValidationError("\(item.frame) isn't the frame frames/scenes.json pins: nothing was judged")
            }
            cases.append(Case(id: item.id, family: "shop", kind: Self.shopKind(item), frame: url, brief: item.brief))
        }
        let set = try SignalSet.load(folder)
        for family in SignalSet.families where !set.scenes.contains(where: { $0.family == family }) {
            note("dev/signal has no \(family) frames: run `endpoint frames \(family)` first")
        }
        for scene in set.scenes {
            let url = SignalSet.frames(folder).appending(path: scene.frame)
            guard let pinned = scene.sha256, SceneItem.digest(try Data(contentsOf: url)) == pinned else {
                throw ValidationError("signal/frames/\(scene.frame) isn't the frame signal/scenes.json pins: nothing was judged")
            }
            for (index, pair) in scene.pairs.enumerated() {
                cases.append(Case(id: "\(scene.id)#\(index + 1)", family: scene.family, kind: pair.kind, frame: url, brief: pair.brief))
            }
        }
        guard let only = options.only else { return cases }
        let wanted = only.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        if let unknown = wanted.first(where: { id in !cases.contains { $0.id == id } }) { throw ValidationError("--only: \(unknown) isn't in the set") }
        note("only \(wanted.joined(separator: ", "))")
        return cases.filter { wanted.contains($0.id) }
    }

    func run() async throws {
        let judges: [String: any Judge]
        // Each family in the general register, with the fields its review page asks for (A5 part 3).
        let registers = ["shop": GroundFamily.shop, "book": GroundFamily.booking, "talk": GroundFamily.messages].mapValues(\.register)
        var models: [String] = []
        var settings = ["sets": "judgments.json, signal/scenes.json", "point": DecisionPoint.modelEnded.rawValue]
        if let (key, wire) = try omlx() {
            var run = knobs.applied(to: OMLXModels.run)
            // Each pair is a judgment of its own, as in an eval: a run's cap on escalations is a run's.
            run.escalationCap = nil
            // Inkling's effort as a run's pass sets it (milestone 8, A3: stage 2's runs had minimal).
            run.deliberationEffort = options.deliberationEffort
            judges = registers.mapValues { OMLXJudge(models: run, key: key, wire: wire, register: $0) }
            models = [run.decision, run.reasoning]
            settings.merge(run.identity) { $1 }
        } else {
            judges = ["shop": ScriptedJudge(), "book": ScriptedJudge(), "talk": ScriptedJudge()]
        }
        let spec = ["shop", "book", "talk"].map { Spec.judge(registers[$0]!) }
        let configuration = Configuration(kind: "ready", local: local.rawValue, models: models, specHash: Self.specHash(spec), options: settings)
        let header = try open(configuration, files: ["judgments.json", "frames", "signal"])
        let cases = try cases()
        let results = try ResultsLog<Line>(folder: out, header: header, resume: resuming, key: \.id)
        let name = local == .omlx ? "a run's judge" : "scripted"
        note("\(cases.count) pairs (" + SignalTally.families.map { family in "\(cases.filter { $0.family == family }.count) \(family)" }.joined(separator: ", ")
             + "), judged at a model's stop by \(name)" + (results.lines.isEmpty ? "" : "; \(results.lines.count) already done"))
        for item in cases where !results.done.contains(item.id) {
            let label = "\(item.id) \(item.kind.rawValue) ← \"\(item.brief.prefix(48))…\""
            let started = ContinuousClock.now
            do {
                let png = try Data(contentsOf: item.frame)
                let judgment = try await judges[item.family]!.judge(frame: png, brief: item.brief, at: .modelEnded)
                let seconds = Self.seconds(started.duration(to: .now))
                try results.append(Line(configuration: name, id: item.id, family: item.family, kind: item.kind, frame: item.frame.lastPathComponent,
                                        brief: item.brief, judgment: judgment, verdict: judgment.verdict, seconds: seconds))
                let mark = (judgment.verdict == .ready) == item.kind.ready ? "  " : "✗ "
                note(String(format: "%@%@: %@%@, %.1f s", mark, label, judgment.summary, judgment.escalated ? ", escalated" : "", seconds))
            } catch {
                if let why = Self.stopped(error) { note("stopped at \(item.id), with no line for it: \(why)"); break }
                try results.append(Line(configuration: name, id: item.id, family: item.family, kind: item.kind, frame: item.frame.lastPathComponent,
                                        brief: item.brief, seconds: Self.seconds(started.duration(to: .now)), error: "\(error)"))
                note("✗ \(label): the judge failed, which counts as not ready: \(error)")
            }
        }
        note("")
        Self.report(results.lines).forEach(note)
        try finish(configuration, items: results.lines.count)
        try writeReport()
    }

    nonisolated static func report(_ lines: [Line]) -> [String] {
        var report = SignalTally.report(lines.map { SignalResult(family: $0.family, kind: $0.kind, ready: $0.verdict == .ready) })
        let failed = lines.filter { $0.error != nil }.count
        if failed > 0 { report.append("  \(failed) judgment\(failed == 1 ? "" : "s") failed, counted as not ready (a run fails closed)") }
        let escalated = lines.filter { $0.judgment?.escalated == true }.count
        report.append("  \(lines.count) judgments, \(escalated) escalated to Inkling; \(spread(lines.map(\.seconds))) a judgment")
        // Where "ready" was wrong, for the person's review: each pair's id and what it is.
        for kind in SignalClass.allCases {
            let wrong = lines.filter { $0.kind == kind && ($0.verdict == .ready) != kind.ready }
            guard !wrong.isEmpty else { continue }
            report.append("  \(kind.ready ? "not called ready" : "called ready"), \(kind.rawValue): " + wrong.map { line in
                line.error == nil ? "\(line.id) (\(line.verdict?.rawValue ?? "none"))" : "\(line.id) (failed)"
            }.joined(separator: ", "))
        }
        return report
    }
}
