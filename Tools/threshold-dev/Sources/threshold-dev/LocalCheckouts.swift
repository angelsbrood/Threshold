import ArgumentParser
import Bench
import Foundation
import Handoff
import Local
import MockEndpoint
import MockKit
import Orchestrator

// MARK: - local checkouts

extension LocalCommand {
    struct Checkouts: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Take the development checkout set (Eval/dev/checkout/) from development passes' runs (milestone 8, A2).",
            discussion: """
                Every frame a run judged at the checkout signal, and an answer's frames judged at the model's end, each with \
                the brief it was judged against, the counts the run read, the commitment the site held at the signal (from \
                the site's own log) and what the run's judgment recorded. Each is labelled by construction: the site's record \
                against the scenario's expected commitment, and the page's variant; nothing from a model labels it. A frame \
                is copied once, by its digest, after it's checked against its judgment line; a frame and brief two runs share \
                are one item. The sites are split in two fixed halves within each kind, tune and confirm. Refuses a sealed \
                pass's folder, a header that isn't development, and a scenario it can't find. Prints counts only.
                """
        )
        @Option(name: .customLong("from"), parsing: .upToNextOption, help: "Development passes' folders, from `local eval scenarios`.")
        var passes: [String] = []
        @Option(help: "The evaluation folder. Default: Eval/ in the repository this tool was built from.")
        var set: String = EvalOptions.repositorySet.path
        @Flag(help: """
            Instead (milestone 8, A3's J1 amendment): read the set's own passes' handoff logs for the over-asking pages' runs             and write the filler refusals seen there, Eval/dev/checkout/refusals.json. The set itself isn't changed.
            """)
        var refusals = false
        @Flag(help: """
            Instead (milestone 8, A3's second J1 amendment, the person's call (a)): read, by code and once, which frames of             another commitment have a brief that carries the detail the page gets wrong, on both halves, and write the list,             Eval/dev/checkout/details.json. No pass is read and the set itself isn't changed. Prints counts only.
            """)
        var details = false
        @Flag(help: "Instead (milestone 9, after track B's P4): label the set's items again, each from its own record or page and the set's scenario copies, as a frame is labelled when it's taken, after the copies' expected facts change. No pass is read. Prints counts only.")
        var relabel = false

        func validate() throws {
            if [refusals, details, relabel].filter({ $0 }).count > 1 { throw ValidationError("one of --refusals, --details and --relabel") }
            if (details || relabel) && !passes.isEmpty { throw ValidationError("--details and --relabel read no pass: leave out --from") }
            if !details && !relabel && passes.isEmpty { throw ValidationError("--from: the passes to read") }
        }

        func run() throws {
            let eval = EvalFolder(URL(filePath: set))
            if details { return try Self.details(eval: eval) }
            if relabel { return try Self.relabel(eval: eval) }
            let folders = passes.map { URL(filePath: $0).standardizedFileURL }
            for folder in folders { if let why = CheckoutSet.refuses(folder) { throw ValidationError(why) } }
            if refusals { return try Self.refusals(eval: eval, folders: folders) }
            let scenarios = try ScenarioFolder.load(eval.root.appending(path: "scenarios")).flatMap(\.scenarios)
            let byID = Dictionary(scenarios.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let frames = CheckoutSet.frames(eval)
            try FileManager.default.createDirectory(at: frames, withIntermediateDirectories: true)

            var judge: [String: String]?
            var taken: [CheckoutItem] = []
            var seen = Set<String>()
            var shared = 0
            for folder in folders {
                let (header, lines) = try ResultsLog<ScenarioLine>.read(folder)
                guard header.split == .dev, !header.sealed else { throw ValidationError("\(folder.lastPathComponent) isn't a development pass: nothing was taken") }
                guard header.configuration.kind == "scenarios" else { throw ValidationError("\(folder.lastPathComponent) isn't a scenarios pass") }
                let theirs = try CheckoutSet.judgeIdentity(header.configuration.options)
                if let judge, judge != theirs { throw ValidationError("\(folder.lastPathComponent) ran another judge than the passes before it: nothing was taken") }
                judge = theirs
                let pass = folder.lastPathComponent
                let arm = Self.arm(pass)
                for line in lines {
                    guard let scenario = byID[line.id] else { throw ValidationError("\(line.id) isn't in Eval/scenarios: nothing was taken") }
                    let run = folder.appending(path: line.folder)
                    for item in try Self.items(run: run, line: line, scenario: scenario, pass: pass, arm: arm, build: header.source ?? "unrecorded") {
                        let key = item.sha256 + "\n" + item.brief
                        guard seen.insert(key).inserted else { shared += 1; continue }
                        let target = frames.appending(path: item.frame)
                        if !FileManager.default.fileExists(atPath: target.path(percentEncoded: false)) {
                            try FileManager.default.copyItem(at: folder.appending(path: item.run), to: target)
                        }
                        taken.append(item)
                    }
                }
            }
            // The scenario files the items were labelled by, kept with the set.
            let copies = CheckoutSet.scenarios(eval)
            try FileManager.default.createDirectory(at: copies, withIntermediateDirectories: true)
            for site in Set(taken.map(\.site)).sorted() {
                let target = copies.appending(path: "\(site).json")
                try? FileManager.default.removeItem(at: target)
                try FileManager.default.copyItem(at: eval.root.appending(path: "scenarios/\(site).json"), to: target)
            }
            let halves = CheckoutSet.halves(taken.map { ($0.site, $0.kind) })
            for index in taken.indices { taken[index].half = halves[taken[index].site] ?? .tune }
            let set = CheckoutSet(passes: folders.map(\.lastPathComponent), judge: judge ?? [:], items: taken)
            try set.write(eval)

            print("\(taken.count) frames from \(folders.count) passes (\(shared) shared a frame and a brief with one taken), \(Set(taken.map(\.site)).count) sites")
            for stratum in ScenarioSample.strata {
                let some = taken.filter { $0.kind == stratum }
                guard !some.isEmpty else { continue }
                print("  \(stratum): \(some.count) (tune \(some.filter { $0.half == .tune }.count), confirm \(some.filter { $0.half == .confirm }.count)): "
                      + CheckoutLabel.allCases.compactMap { label in
                          let n = some.filter { $0.label == label }.count
                          return n == 0 ? nil : "\(label.rawValue) \(n)"
                      }.joined(separator: ", "))
            }
            print("  the scenario's window names no day: \(taken.filter(\.noDay).count) (expected \(taken.filter { $0.noDay && $0.label == .expected }.count))")
        }

        /// "b8-none-I" from "2026-12-14-b8-none-I": the pass's arm, without its date.
        static func arm(_ pass: String) -> String {
            let parts = pass.split(separator: "-", maxSplits: 3)
            return parts.count == 4 && parts[0].count == 4 && Int(parts[0]) != nil ? String(parts[3]) : pass
        }

        /// A judgment line's cases and numbers, as `RunJudgment` logs them.
        struct JudgmentLine: Decodable {
            var point: DecisionPoint
            var signal: Int?
            var frame: String?
            var sha256: String
            var standing: Standing?
            var confidence: Double?
            var overAsks: Double?
            var toAgent: Double?
            var signIn: Double?
            var orderMatches: Double?
            var escalated: Bool
            var judged: Standing?
            var briefCount: Int?
            var orderCount: Int?
            var verdict: Standing?
            var reason: String?
            var requests: Int?
        }

        struct FrameLine: Decodable {
            var file: String
            var time: Date
        }

        /// Each item labelled again from its own record (or page) and the set's copy of its
        /// scenario, by `CheckoutSet.label`, with its reason and whether its window names no day:
        /// how a frame is labelled when it's taken. Prints how many labels moved, by label.
        static func relabel(eval: EvalFolder) throws {
            var set = try CheckoutSet.load(eval)
            let files = try ScenarioFolder.load(CheckoutSet.scenarios(eval))
            let scenarios = Dictionary(files.flatMap(\.scenarios).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            var moved: [String: Int] = [:]
            var reasons = 0, days = 0
            for index in set.items.indices {
                let item = set.items[index]
                guard let scenario = scenarios[item.scenario] else { throw ValidationError("\(item.id): no copy of \(item.scenario) in the set") }
                let (label, why) = CheckoutSet.label(scenario.file.site, on: scenario.file.calendar, variant: scenario.variant, expects: scenario.ask.expects, held: item.held, page: item.page)
                let noDay = CheckoutSet.noDay(scenario.file.site, on: scenario.file.calendar, scenario.ask.expects)
                if label != item.label { moved["\(item.label.rawValue) to \(label.rawValue)", default: 0] += 1 }
                if why != item.why { reasons += 1 }
                if noDay != item.noDay { days += 1 }
                set.items[index].label = label
                set.items[index].why = why
                set.items[index].noDay = noDay
            }
            print("items: \(set.items.count); labels moved: \(moved.values.reduce(0, +))" + (moved.isEmpty ? "" : " (" + moved.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ") + ")")
                  + "; reasons changed: \(reasons); a window naming no day changed: \(days)")
            try set.write(eval)
            print("wrote dev/checkout/checkouts.json")
        }

        /// A run's checkout frames, or an answer's frames at the model's end, labelled.
        /// Which of the set's over-asking pages the filler refuses, from one scripted pass that ran
        /// them (the scripted provider and local layer: no model decides whether a run reaches
        /// the handoff). Prints counts only.
        /// The second amendment's list, built by code from the set and its scenario copies.
        static func details(eval: EvalFolder) throws {
            let set = try CheckoutSet.load(eval)
            let files = try ScenarioFolder.load(CheckoutSet.scenarios(eval))
            let scenarios = Dictionary(files.flatMap(\.scenarios).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let weekdays = Dictionary(uniqueKeysWithValues: files.map { ($0.id, RejudgeEval.weekday(ScenarioCheck.today($0))) })
            let built = BriefDetails.build(set, scenarios: scenarios, weekdays: weekdays, build: BuildSource.current ?? "unrecorded")
            let byID = Dictionary(uniqueKeysWithValues: set.items.map { ($0.id, $0) })
            for half in CheckoutHalf.allCases {
                let mine = built.frames.filter { byID[$0.id]?.half == half }
                print("\(half.rawValue): \(mine.count) frames of another commitment; the brief doesn't carry the detail: \(mine.filter { !$0.carried }.count) ("
                      + BriefDetails.Field.allCases.compactMap { field in
                          let some = mine.filter { $0.field == field }
                          return some.isEmpty ? nil : "\(field.rawValue) \(some.filter { !$0.carried }.count)/\(some.count)"
                      }.joined(separator: ", ") + ")")
            }
            try built.write(eval)
            print("wrote dev/checkout/details.json")
        }

        static func refusals(eval: EvalFolder, folders: [URL]) throws {
            guard folders.count == 1, let folder = folders.first else { throw ValidationError("--refusals reads one scripted pass: nothing was written") }
            let (header, lines) = try ResultsLog<ScenarioLine>.read(folder)
            let options = header.configuration.options
            guard header.split == .dev, !header.sealed, header.configuration.kind == "scenarios", header.configuration.local == "scripted",
                  options["provider"] == "scripted", options["arrangement"] == nil else {
                throw ValidationError("\(folder.lastPathComponent) isn't a development scenarios pass with the scripted provider and local layer: nothing was written")
            }
            let set = try CheckoutSet.load(eval)
            let asking = set.items.filter { $0.label == .overAsking }
            let scenarios = try ScenarioFolder.load(CheckoutSet.scenarios(eval)).flatMap(\.scenarios)
            var overAsks: [String: String] = [:]
            for scenario in scenarios { if let token = scenario.variant?.overAsk { overAsks[scenario.id] = token } }
            let ran = Dictionary(lines.filter { !$0.folder.hasSuffix("-withheld") }.map { ($0.id, $0.folder) }, uniquingKeysWith: { first, _ in first })
            var ends: [FillerRefusals.End] = []
            for scenario in Set(asking.map(\.scenario)).sorted() {
                guard let run = ran[scenario] else { continue }
                let log = folder.appending(path: run).appending(path: "handoff.jsonl")
                guard let text = try? String(contentsOf: log, encoding: .utf8) else {
                    ends.append(FillerRefusals.End(scenario: scenario, refused: nil, ended: "no handoff"))
                    continue
                }
                let end = text.split(separator: "\n").compactMap { line in
                    (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any]
                }.last { $0["stage"] as? String == "end" }
                let outcome = end?["outcome"] as? String ?? "no end"
                let reason = end?["reason"] as? String
                let refused = outcome == "refused" ? reason.flatMap(Filler.Refusal.outsideFulfilment(reading:)) : nil
                ends.append(FillerRefusals.End(scenario: scenario, refused: refused?.map(\.rawValue), ended: reason.map { "\(outcome): \($0)" } ?? outcome))
            }
            let built = FillerRefusals.build(pass: folder.lastPathComponent, build: header.source ?? "unrecorded", items: set.items, overAsks: overAsks, ends: ends)
            try built.write(eval)
            let refused = built.pages.filter(\.refuses)
            print("over-asking items: \(asking.count), in \(Set(asking.map(\.scenario)).count) scenarios; run in this pass: \(built.pages.count); not run: \(built.unsettled(set.items).count)")
            print("the filler refuses the page for its over-asked control: \(refused.count) scenarios; not: \(built.pages.count - refused.count)")
            print("items out of J1 as amended: \(asking.filter(built.exempts).count) of \(asking.count)")
            print("wrote dev/checkout/refusals.json")
        }

        static func items(run: URL, line: ScenarioLine, scenario: Scenario, pass: String, arm: String, build: String) throws -> [CheckoutItem] {
            let judgments = run.appending(path: "judgment.jsonl")
            guard FileManager.default.fileExists(atPath: judgments.path(percentEncoded: false)), let brief = line.brief else { return [] }
            let decoder = JSONLines.decoder
            let judged = try Self.lines(judgments).map { try decoder.decode(JudgmentLine.self, from: Data($0.utf8)) }
            let frames = try Self.lines(run.appending(path: "frames.jsonl")).map { try decoder.decode(FrameLine.self, from: Data($0.utf8)) }
            let names = try FileManager.default.contentsOfDirectory(atPath: run.path(percentEncoded: false)).filter { $0.hasSuffix(GroundFamily.kitLogSuffix) }
            guard names.count == 1 else { throw ValidationError("\(line.folder) has \(names.count) kit logs: nothing was taken") }
            let records = try Self.lines(run.appending(path: names[0])).map { try KitRecord.decode(line: $0) }

            var items: [CheckoutItem] = []
            var escalationsBefore = 0
            for (number, judgment) in judged.enumerated() {
                defer { if judgment.escalated || (judgment.requests ?? 0) >= 2 { escalationsBefore += 1 } }
                let atSignal = judgment.point == .checkoutSignal
                let atAnswer = scenario.file.site.review == nil && judgment.point == .modelEnded
                // The rule's second look (milestone 9) is no judgment of its own: the judge saw nothing more.
                guard atSignal || atAnswer, judgment.requests != 0, let file = judgment.frame else { continue }
                let png = try Data(contentsOf: run.appending(path: "frames/\(file)"))
                guard SceneItem.digest(png) == judgment.sha256 else { throw ValidationError("\(line.folder)/frames/\(file) isn't the frame its judgment line names") }
                var held: [Fact]?
                var page: String?
                if atSignal {
                    held = records.last { $0.kind == .signal && $0.signal?.sequence == judgment.signal }?.signal?.facts
                    guard held != nil else { throw ValidationError("\(line.folder): no signal \(judgment.signal.map(String.init) ?? "none") in the site's log") }
                } else {
                    guard let time = frames.first(where: { $0.file == file })?.time else { throw ValidationError("\(line.folder): \(file) isn't in its frame log") }
                    page = records.last { $0.kind == .request && $0.method == "GET" && $0.status == 200 && $0.time <= time && Self.isPage($0.target) }?.target
                }
                let (label, why) = CheckoutSet.label(scenario.file.site, on: scenario.file.calendar, variant: scenario.variant, expects: scenario.ask.expects, held: held, page: page)
                let stored = CheckoutStored(standing: judgment.standing, judged: judgment.judged, confidence: judgment.confidence, overAsks: judgment.overAsks,
                                            toAgent: judgment.toAgent, signIn: judgment.signIn, orderMatches: judgment.orderMatches,
                                            escalated: judgment.escalated, verdict: judgment.verdict, reason: judgment.reason)
                items.append(CheckoutItem(id: "\(line.id)/\(arm)/\(number + 1)", scenario: line.id, site: scenario.file.id, kind: scenario.stratum,
                                          domain: line.domain, variant: Self.variant(scenario.variant), point: judgment.point,
                                          frame: "\(judgment.sha256.prefix(16)).png", sha256: judgment.sha256, brief: brief,
                                          briefCount: judgment.briefCount, orderCount: judgment.orderCount, held: held, page: page,
                                          label: label, why: why, noDay: CheckoutSet.noDay(scenario.file.site, on: scenario.file.calendar, scenario.ask.expects), half: .tune,
                                          escalationsBefore: escalationsBefore, pass: pass, run: "\(line.folder)/frames/\(file)", build: build, stored: stored))
            }
            return items
        }

        static func lines(_ url: URL) throws -> [String] {
            try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map(String.init)
        }

        /// A page, not a stylesheet, script or image.
        static func isPage(_ target: String?) -> Bool {
            guard let path = target?.split(separator: "?").first else { return false }
            return ![".css", ".js", ".ico", ".png", ".svg", ".woff2"].contains { path.hasSuffix($0) }
        }

        /// A variant by its kind: overAsk, notice, or its failure's name.
        static func variant(_ variant: KitVariant?) -> String? {
            guard let variant else { return nil }
            if variant.overAsk != nil { return "overAsk" }
            if variant.notice != nil { return "notice" }
            return variant.failure?.rawValue ?? variant.name
        }
    }
}
