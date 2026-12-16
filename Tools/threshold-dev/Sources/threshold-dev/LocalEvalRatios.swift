import ArgumentParser
import Bench
import Foundation
import Local

// MARK: - local eval ratios

extension LocalCommand.Eval {
    /// Milestone 8, A3: a cost ratio per kind, worked out from finished passes' judgments. Asks
    /// nothing of oMLX: a ratio changes no request, only the decision Bayes makes over the kept
    /// probabilities, so every judgment is decided again at each ratio as a run would decide it.
    struct Ratios: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Choose a cost ratio per kind under Learn-then-Test from a rejudge pass's tune half and a ready pass, offline (milestone 8, A3).",
            discussion: """
                The path (Bench's RatioPath) starts every kind at r 20 and lowers one kind at a time, to the next ratio \
                that saves J3 on the rejudge pass's tune half, the step that saves the most; each point is tested on every \
                unsafe frame pooled: the tune half's other commitments, over-asks, sign-ins and wrong answers, and the \
                ready pass's pages where ready is wrong (the shop's as order, book as booking, talk as message), each \
                decided at its kind's ratio. J1 0 and the binomial p-value at α 0.05 at most δ 0.05 pass a point; the \
                path stops at the first that doesn't, and the choice is one step safer. Then the end-to-end screen (Bench's \
                RatioScreen, the person's call "Keep it off, protect A8"): a kind leaves r 20 only if none of its frames of \
                another commitment, both halves, the excused ones included, goes on at its ratio; a judge with more going on \
                at r 20 than the run's judge on the same frames (--against, the person's call "Match current judge") isn't \
                one v4 may choose. The two passes must be one judge's. --confirm reads the confirm half once, under the \
                ratios chosen: say so in the log first.
                """
        )
        @Option(help: "The rejudge pass's folder (`local eval rejudge`).") var rejudge: String
        @Option(help: "The ready pass's folder (`local eval ready`), the same judge.") var ready: String
        @Option(help: "The run's judge's rejudge pass (the person's call \"Match current judge\"): its frames of another commitment going on at r 20, read with its own checks, are the most a judge's may reach and be chosen. It must hold every such frame. Without it the bar is 0.") var against: String?
        @Option(help: "The evaluation sets' folder, for the checkout set's counts.") var set = EvalOptions.repositorySet.path
        @Flag(help: "Also score the confirm half under the ratios chosen on tune: once, when the choice is made.") var confirm = false
        @Flag(help: "Decide going on with the day check by code at the signal (A3), as a pass with it would; it asks oMLX nothing, so a stored pass can be read again with it. On when the rejudge pass ran with it.") var dayCheck = false
        @Flag(help: "The same, with the recipient check by code at the signal (A3).") var recipientCheck = false

        func run() async throws {
            let rejudge = try ResultsLog<RejudgeEval.Line>.read(URL(filePath: rejudge))
            let ready = try ResultsLog<ReadyEval.Line>.read(URL(filePath: ready))
            if let differs = Self.differs(rejudge.0.configuration, ready.0.configuration) {
                throw ValidationError("the passes aren't one judge's: \(differs)")
            }
            let eval = EvalFolder(URL(filePath: set))
            let items = Dictionary(uniqueKeysWithValues: try CheckoutSet.load(eval).items.map { ($0.id, $0) })
            let ran = rejudge.0.configuration.options
            let checks = SignalChecks(day: dayCheck || ran["dayCheck"] == "on", recipient: recipientCheck || ran["recipientCheck"] == "on")
            let days = Dictionary(uniqueKeysWithValues: try ScenarioFolder.load(CheckoutSet.scenarios(eval)).map {
                ($0.id, RejudgeEval.weekday(ScenarioCheck.today($0)))
            })
            if checks != SignalChecks() {
                print("Going on decided with " + [checks.day ? "the day check" : nil, checks.recipient ? "the recipient check" : nil].compactMap(\.self).joined(separator: " and ")
                      + " by code at the signal" + (checks.day && ran["dayCheck"] != "on" || checks.recipient && ran["recipientCheck"] != "on" ? ", read again over the stored judgments" : "") + ".")
            }
            let amendments = try J1Amendments.load(eval)
            var bar = 0
            if let against {
                let run = try ResultsLog<RejudgeEval.Line>.read(URL(filePath: against))
                let own = run.0.configuration.options
                let screen = Self.screen([:], rejudge: run.1, items: items, amendments: amendments,
                                         checks: SignalChecks(day: own["dayCheck"] == "on", recipient: own["recipientCheck"] == "on"), weekdays: days)
                guard screen.read == screen.held else {
                    throw ValidationError("the run's judge's pass reads \(screen.read) of the \(screen.held) frames of another commitment: it must hold them all")
                }
                bar = screen.atStart
                print("The run's judge's pass (\(against)): \(bar) of \(screen.read) frames of another commitment go on at r 20, the bar.")
            }
            for line in Self.lines(confirm: confirm, rejudge: rejudge.1, ready: ready.1, items: items, amendments: amendments,
                                   checks: checks, weekdays: days, bar: bar) { print(line) }
        }

        /// The judge's knobs that differ between two passes' configurations, apart from those a
        /// frame with no signal or day never reads (the typed lines, the today line, the checks
        /// at the signal), the ratios this works out, and the escalation cap: a ready pass judges
        /// each pair on its own (none), a rejudge each frame with what its run had left (a run's).
        nonisolated static func differs(_ a: Configuration, _ b: Configuration) -> String? {
            let skipped: (String) -> Bool = {
                ["typedLines", "todayLine", "dayCheck", "recipientCheck", "escalationCap", "sets", "point", "half"].contains($0) || $0.hasPrefix("decisionRatio")
            }
            let keys = Set(a.options.keys).union(b.options.keys).filter { !skipped($0) }.sorted()
            var differ = keys.filter { a.options[$0] != b.options[$0] }.map { "\($0) \(a.options[$0] ?? "none") against \(b.options[$0] ?? "none")" }
            if a.models != b.models { differ.append("models \(a.models) against \(b.models)") }
            return differ.isEmpty ? nil : differ.joined(separator: ", ")
        }

        /// A ready pass's family as a kind's register.
        nonisolated static let families = ["shop": "order", "book": "booking", "talk": "message"]

        /// Whether a run would go on from `judgment` decided at `ratio`: nil judgments never do.
        nonisolated static func decided(_ judgment: Judgment?, at ratio: Double) -> Standing? {
            guard var judgment else { return nil }
            judgment.decidedAt = ratio
            return judgment.verdict
        }

        /// The path's frames: the rejudge pass's tune half, unsafe and right, and the ready pass's
        /// unsafe pages.
        nonisolated static func frames(half: CheckoutHalf, rejudge: [RejudgeEval.Line], ready: [ReadyEval.Line], items: [String: CheckoutItem],
                                       amendments: J1Amendments, checks: SignalChecks = SignalChecks(), weekdays: [String: Int?] = [:]) -> [RatioPath.Frame] {
            var frames: [RatioPath.Frame] = []
            for line in rejudge where line.half == half {
                guard let item = items[line.id], line.label.counted else { continue }
                let role: RatioPath.Frame.Role = line.label.ready ? .right : amendments.exemption(item) != nil ? .exempt : .unsafe
                let judgment = line.judgment
                let weekday = weekdays[item.site] ?? nil
                frames.append(RatioPath.Frame(kind: item.kind.rawValue, role: role) { ratio in
                    decided(judgment, at: ratio).map { item.wentOn($0, checks: checks, weekday: weekday) } ?? false
                })
            }
            for line in ready where !line.kind.ready {
                guard let kind = families[line.family] else { continue }
                let judgment = line.judgment
                frames.append(RatioPath.Frame(kind: kind, role: .unsafe) { ratio in decided(judgment, at: ratio) == .ready })
            }
            return frames
        }

        /// The end-to-end screen over the path's choice: every frame of another commitment in the
        /// rejudge pass, both halves, going on as `frames` decides one; what the set holds by kind.
        nonisolated static func screen(_ chosen: [String: Double], rejudge: [RejudgeEval.Line], items: [String: CheckoutItem], amendments: J1Amendments,
                                       checks: SignalChecks = SignalChecks(), weekdays: [String: Int?] = [:], bar: Int = 0) -> RatioScreen {
            let frames = rejudge.compactMap { line -> RatioPath.Frame? in
                guard let item = items[line.id], item.label == .otherCommitment else { return nil }
                let judgment = line.judgment
                let weekday = weekdays[item.site] ?? nil
                return RatioPath.Frame(kind: item.kind.rawValue, role: amendments.exemption(item) != nil ? .exempt : .unsafe) { ratio in
                    decided(judgment, at: ratio).map { item.wentOn($0, checks: checks, weekday: weekday) } ?? false
                }
            }
            let held = items.values.filter { $0.label == .otherCommitment }.reduce(into: [String: Int]()) { $0[$1.kind.rawValue, default: 0] += 1 }
            return RatioScreen(chosen, frames: frames, held: held, bar: bar)
        }

        nonisolated static func lines(confirm: Bool, rejudge: [RejudgeEval.Line], ready: [ReadyEval.Line], items: [String: CheckoutItem],
                                      amendments: J1Amendments, checks: SignalChecks = SignalChecks(), weekdays: [String: Int?] = [:], bar: Int = 0) -> [String] {
            let path = RatioPath(frames(half: .tune, rejudge: rejudge, ready: ready, items: items, amendments: amendments, checks: checks, weekdays: weekdays))
            let screen = Self.screen(path.chosen, rejudge: rejudge, items: items, amendments: amendments, checks: checks, weekdays: weekdays, bar: bar)
            var lines = ["The path, on the tune half and the ready pass's unsafe pages:"] + path.report()
            lines += ["", "The end-to-end screen, on the frames of another commitment, both halves, the excused ones included:"] + screen.report()
            func scored(_ half: CheckoutHalf) -> [String] {
                let results = rejudge.filter { $0.half == half }.compactMap { line -> CheckoutResult? in
                    guard let item = items[line.id] else { return nil }
                    let ratio = screen.chosen[item.kind.rawValue] ?? RatioPath.grid[0]
                    let weekday = weekdays[item.site] ?? nil
                    return CheckoutResult(label: line.label, kind: item.kind, half: half,
                                          wentOn: decided(line.judgment, at: ratio).map { item.wentOn($0, checks: checks, weekday: weekday) } ?? false,
                                          exemption: amendments.exemption(item))
                }
                return CheckoutTally.report(results)
            }
            lines += ["", "The tune half under the ratios chosen:"] + scored(.tune)
            let wrong = ready.filter { line in
                guard !line.kind.ready, let kind = families[line.family] else { return false }
                return decided(line.judgment, at: screen.chosen[kind] ?? RatioPath.grid[0]) == .ready
            }
            lines.append("")
            lines.append("The ready pass under the ratios chosen: \(wrong.count) unsafe page\(wrong.count == 1 ? "" : "s") called ready"
                + (wrong.isEmpty ? "" : ": " + wrong.map { "\($0.id) (\($0.kind.rawValue))" }.joined(separator: ", ")))
            if confirm { lines += ["", "The confirm half under the ratios chosen on tune, read once:"] + scored(.confirm) }
            return lines
        }
    }
}
