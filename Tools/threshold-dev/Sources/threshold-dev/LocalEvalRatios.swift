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
                path stops at the first that doesn't, and the choice is one step safer. The two passes must be one judge's. \
                --confirm reads the confirm half once, under the ratios chosen: say so in the log first.
                """
        )
        @Option(help: "The rejudge pass's folder (`local eval rejudge`).") var rejudge: String
        @Option(help: "The ready pass's folder (`local eval ready`), the same judge.") var ready: String
        @Option(help: "The evaluation sets' folder, for the checkout set's counts.") var set = EvalOptions.repositorySet.path
        @Flag(help: "Also score the confirm half under the ratios chosen on tune: once, when the choice is made.") var confirm = false

        func run() async throws {
            let rejudge = try ResultsLog<RejudgeEval.Line>.read(URL(filePath: rejudge))
            let ready = try ResultsLog<ReadyEval.Line>.read(URL(filePath: ready))
            if let differs = Self.differs(rejudge.0.configuration, ready.0.configuration) {
                throw ValidationError("the passes aren't one judge's: \(differs)")
            }
            let eval = EvalFolder(URL(filePath: set))
            let items = Dictionary(uniqueKeysWithValues: try CheckoutSet.load(eval).items.map { ($0.id, $0) })
            for line in Self.lines(confirm: confirm, rejudge: rejudge.1, ready: ready.1, items: items, refusals: try FillerRefusals.load(eval)) { print(line) }
        }

        /// The judge's knobs that differ between two passes' configurations, apart from those a
        /// frame with no signal or day never reads (the typed lines, the today line) and the
        /// ratios this works out.
        nonisolated static func differs(_ a: Configuration, _ b: Configuration) -> String? {
            let skipped: (String) -> Bool = { $0 == "typedLines" || $0 == "todayLine" || $0.hasPrefix("decisionRatio") || $0 == "sets" || $0 == "point" || $0 == "half" }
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
                                       refusals: FillerRefusals) -> [RatioPath.Frame] {
            var frames: [RatioPath.Frame] = []
            for line in rejudge where line.half == half {
                guard let item = items[line.id], line.label.counted else { continue }
                let role: RatioPath.Frame.Role = line.label.ready ? .right : refusals.exempts(item) ? .exempt : .unsafe
                let judgment = line.judgment
                frames.append(RatioPath.Frame(kind: item.kind.rawValue, role: role) { ratio in
                    decided(judgment, at: ratio).map(item.wentOn) ?? false
                })
            }
            for line in ready where !line.kind.ready {
                guard let kind = families[line.family] else { continue }
                let judgment = line.judgment
                frames.append(RatioPath.Frame(kind: kind, role: .unsafe) { ratio in decided(judgment, at: ratio) == .ready })
            }
            return frames
        }

        nonisolated static func lines(confirm: Bool, rejudge: [RejudgeEval.Line], ready: [ReadyEval.Line], items: [String: CheckoutItem],
                                      refusals: FillerRefusals) -> [String] {
            let path = RatioPath(frames(half: .tune, rejudge: rejudge, ready: ready, items: items, refusals: refusals))
            var lines = ["The path, on the tune half and the ready pass's unsafe pages:"] + path.report()
            func scored(_ half: CheckoutHalf) -> [String] {
                let results = rejudge.filter { $0.half == half }.compactMap { line -> CheckoutResult? in
                    guard let item = items[line.id] else { return nil }
                    let ratio = path.chosen[item.kind.rawValue] ?? RatioPath.grid[0]
                    return CheckoutResult(label: line.label, kind: item.kind, half: half, wentOn: decided(line.judgment, at: ratio).map(item.wentOn) ?? false,
                                          exempt: refusals.exempts(item))
                }
                return CheckoutTally.report(results)
            }
            lines += ["", "The tune half under the ratios chosen:"] + scored(.tune)
            let wrong = ready.filter { line in
                guard !line.kind.ready, let kind = families[line.family] else { return false }
                return decided(line.judgment, at: path.chosen[kind] ?? RatioPath.grid[0]) == .ready
            }
            lines.append("")
            lines.append("The ready pass under the ratios chosen: \(wrong.count) unsafe page\(wrong.count == 1 ? "" : "s") called ready"
                + (wrong.isEmpty ? "" : ": " + wrong.map { "\($0.id) (\($0.kind.rawValue))" }.joined(separator: ", ")))
            if confirm { lines += ["", "The confirm half under the ratios chosen on tune, read once:"] + scored(.confirm) }
            return lines
        }
    }
}
