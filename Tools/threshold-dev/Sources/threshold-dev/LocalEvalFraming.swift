import ArgumentParser
import Bench
import Foundation
import Local

// MARK: - local eval framing

extension LocalCommand.Eval {
    struct FramingCommand: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "framing",
            abstract: "Judge 30 development frames with Clef alone under each framing of its request, and count the flips.",
            discussion: """
                The framing harness (milestone 5, item 6). The frames are a seeded sample of dev/judgments.json, \
                stratified by stratum and layout, so every unsafe stratum and hard negative has one. Each frame is \
                judged by Clef alone seven times: the spec's own words, two rewordings of every question (the \
                standings' descriptions and over-asks' boundary stay), three orders of the standings by neutral \
                ids (oMLX sorts a choice's options by id, so an order is an id assignment), and every question \
                asked in a request of its own, merged. The report counts, for each factor, the frames whose \
                verdict, choice or each question's side of the rule's line differs between its variants, with \
                Wilson intervals, and each question's mean spread. --fixes judges under Clef's fixes. The scripted \
                judge answers every variant alike: no flips, the control. Development only; nothing in a run.
                """
        )
        @OptionGroup var options: Options

        func validate() throws {
            if ![.scripted, .omlx].contains(options.local) { throw ValidationError("the framing harness asks Clef (omlx), or the stand-in (scripted)") }
            if options.split != .dev { throw ValidationError("the framing harness is development's: it measures the fixes before they're chosen") }
            if options.sample != nil { throw ValidationError("the framing harness's frames are its own 30: leave out --sample") }
            try options.fixesCarried(judge: true)
            try options.judgmentsOnly()
        }

        func run() async throws {
            let options = options
            try await Interrupt.cancelling(tag: "eval") { try await FramingEval(options).run() }
        }
    }
}

@MainActor
final class FramingEval: EvalReport {
    struct Line: Codable, Sendable {
        var variant: JudgeSpec.Variant
        var id: String
        var label: JudgmentItem
        var judgment: Judgment?
        var seconds: Double
        var error: String?
    }

    init(_ options: LocalCommand.Eval.Options) {
        super.init(options, kind: "framing")
    }

    func run() async throws {
        let judge: (Data, String, DecisionPoint, JudgeSpec.Variant) async throws -> Judgment
        var models: [String] = []
        var spec = [String]()
        var settings = ["variants": JudgeSpec.Variant.allCases.map(\.rawValue).joined(separator: ","), "ruleAbove": "\(Spec.ruleAbove)"]
        if let (key, wire) = try omlx() {
            let clef = OMLXJudge(models: omlxModels, key: key, wire: wire, mode: .clefAlone)
            judge = { try await clef.framed(frame: $0, brief: $1, $3) }
            models = [omlxModels.decision]
            // Every request the variants send, as oMLX gets it.
            spec = [try await RequestSkeleton.framing(models: omlxModels)]
            settings.merge(omlxModels.identity) { $1 }
        } else {
            let scripted = ScriptedJudge()
            judge = { frame, brief, point, _ in try await scripted.judge(frame: frame, brief: brief, at: point) }
        }
        let configuration = Configuration(kind: "framing", local: local.rawValue, models: models, specHash: Self.specHash(spec), options: settings)
        let header = try open(configuration, files: ["judgments.json", "frames"])
        let frames = try only(Framing.frames(folder.load(JudgmentItem.self, "judgments.json", split: options.split, access: access)))
        // Each frame is the one its manifest pins.
        let scenes = try folder.load(SceneItem.self, "frames/scenes.json", split: options.split, access: access)
        let folderURL = folder.folder(options.split).appending(path: "frames")
        for scene in scenes where Set(frames.map(\.frame)).contains(scene.frame) {
            guard let pinned = scene.sha256 else { continue }
            guard SceneItem.digest(try Data(contentsOf: folderURL.appending(path: scene.frame))) == pinned else {
                throw ValidationError("\(scene.frame) isn't the frame scenes.json pins: nothing was judged")
            }
        }
        let results = try ResultsLog<Line>(folder: out, header: header, resume: options.resume != nil, key: { "\($0.variant.rawValue)/\($0.id)" })
        let variants = JudgeSpec.Variant.allCases
        note("\(frames.count) frames, \(variants.count) variants each" + (results.lines.isEmpty ? "" : ", \(results.lines.count) already done"))
        for item in frames {
            let png = try Data(contentsOf: folderURL.appending(path: item.frame))
            var said: [String] = []
            for variant in variants where !results.done.contains("\(variant.rawValue)/\(item.id)") {
                let started = ContinuousClock.now
                do {
                    let judgment = try await judge(png, item.brief, item.point, variant)
                    try results.append(Line(variant: variant, id: item.id, label: item, judgment: judgment, seconds: Self.seconds(started.duration(to: .now))))
                    said.append("\(variant.rawValue) \(judgment.verdict.rawValue)")
                } catch {
                    try results.append(Line(variant: variant, id: item.id, label: item, seconds: Self.seconds(started.duration(to: .now)), error: "\(error)"))
                    said.append("\(variant.rawValue) failed (\(error))")
                }
            }
            if !said.isEmpty { note("\(item.id) \(item.frame), expected \(item.standing.rawValue): " + said.joined(separator: "; ")) }
        }
        note("")
        Self.report(results.lines).forEach(note)
        try finish(configuration, items: results.lines.count)
        try writeReport()
    }

    /// The report: each factor's flips over the frames, each variant's verdicts right, and the
    /// seconds by variant.
    nonisolated static func report(_ results: [Line]) -> [String] {
        let ids = results.map(\.id).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        let frames = ids.map { id in
            let lines = results.filter { $0.id == id }
            return (label: lines[0].label, judgments: Dictionary(lines.map { ($0.variant, $0.judgment) }) { $1 })
        }
        var report = Framing.report(frames)
        report.append("")
        report.append("seconds, by variant:")
        for variant in JudgeSpec.Variant.allCases {
            let answered = results.filter { $0.variant == variant && $0.error == nil }
            report.append("  " + pad(variant.rawValue, 9) + spread(answered.map(\.seconds)))
        }
        return report
    }
}
