import ArgumentParser
import Bench
import Foundation

/// The standing regression (milestone 7, B10): the kit's self-check, then a fixed sample of the
/// development scenarios run with the leading arrangement, reported in one format. Every later
/// milestone ends by running it and recording the numbers.
struct SuiteCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "suite",
        abstract: "The standing regression: the kit's self-check, then a fixed sample of the scenarios with the leading arrangement, in one format.",
        subcommands: [Run.self, Sample.self],
        defaultSubcommand: Run.self
    )

    static var sampleFile: URL { Repository.root.appending(path: "Eval/suite.json") }
    static var recordFile: URL { Repository.root.appending(path: "Eval/suite-record.jsonl") }

    /// The leading arrangement and its settings: stage 2's L·–·I (B8, the person's pick), as the
    /// sealed families ran it (B9). A later milestone that changes its leader changes these, and
    /// its first run reads as not comparable with the record's last.
    enum Leader {
        static let arrangement = "L·–·I"
        static let fixes = "over-asks,ids,wishes,deadline,unshown,effort-medium,owner,needs"
        static let deliberationEffort = "minimal"
        static let executorEffort = "minimal"
        static let executorScreens = 5
        static let maxSteps = 30
    }

    struct Run: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Run the suite: the kit's self-check, then the sample with the leading arrangement, one room at a time.",
            discussion: """
                The kit's self-check comes first, in process, with no room: every scenario file reads and its labels hold, its \
                household is there as its spec makes it, the generated files are as the skins make them, and every ask is \
                walked on its own site. Any problem stops the suite before a room starts.

                Then the sample in Eval/suite.json, stage 1's (B7), runs as one scenarios pass with the leading arrangement: \
                L·–·I with oMLX, the fixes and efforts of stage 2 and the sealed families, one room, no Claude. The pass's \
                report is the scenarios pass's, controls collected from every run. The suite's own lines follow, the same lines \
                in the same order every time, each beside the last recorded run's when its sample and arrangement are the same.

                --record N appends the run to Eval/suite-record.jsonl as milestone N's, for the milestone's record and its commit. \
                Only a complete run on a clean build is recorded. --stand-ins runs the scripted layer and provider instead, a \
                check of the plumbing with no oMLX, never recorded.
                """
        )

        @Flag(help: "The stand-ins in every seat (the scripted layer and provider): a check of the plumbing, no oMLX. Never recorded.")
        var standIns = false
        @Option(help: "Record the run as this milestone's in Eval/suite-record.jsonl.")
        var record: Int?
        @Option(help: "The folder for the pass. Default: a new folder in Application Support/Threshold/runs.")
        var out: String?
        @Option(help: "Carry on a stopped suite in this folder: what's done is skipped.")
        var resume: String?
        @Option(help: "The sample file.")
        var sample: String = SuiteCommand.sampleFile.path
        @Option(help: "How many sites the self-check walks at once.")
        var walkParallel = 8
        @OptionGroup var room: VM.RoomOptions

        func validate() throws {
            if standIns, record != nil { throw ValidationError("--record is for the leading arrangement's run: the stand-ins' is a plumbing check") }
            if let record, record < 1 { throw ValidationError("--record takes a milestone's number") }
            if out != nil, resume != nil { throw ValidationError("--out or --resume, not both") }
            if !(1...16).contains(walkParallel) { throw ValidationError("--walk-parallel takes 1 to 16") }
        }

        func run() async throws {
            let kit: SuiteKit
            switch try await SuiteCommand.selfCheck(width: walkParallel) {
            case .success(let checked): kit = checked
            case .failure(let problems):
                for problem in problems.lines { print("[suite] \(problem)") }
                print("[suite] the kit's self-check found \(problems.lines.count) problem\(problems.lines.count == 1 ? "" : "s"): no room started")
                throw ExitCode.failure
            }
            let sample = try SuiteSample.load(URL(filePath: self.sample))
            var arguments = ["--local", standIns ? "scripted" : "omlx"]
            if !standIns { arguments += ["--fixes", Leader.fixes, "--deliberation-effort", Leader.deliberationEffort] }
            if let out { arguments += ["--out", out] }
            if let resume { arguments += ["--resume", resume] }
            let options = try LocalCommand.Eval.Options.parse(arguments)
            let arrangement = standIns ? nil : try LocalCommand.Eval.Scenarios.arrangement(Leader.arrangement, local: .omlx)
            let named = standIns ? "the stand-ins (the scripted layer and provider)"
                : "\(Leader.arrangement), the executor at \(Leader.executorEffort), \(Leader.executorScreens) screens a request"
            let standIns = standIns, record = record, room = room.settings
            try await Interrupt.cancelling(tag: "suite") {
                let pass = ScenariosEval(options, provider: .scripted, arrangement: arrangement, executorEffort: standIns ? nil : Leader.executorEffort,
                                         executorScreens: standIns ? nil : Leader.executorScreens, maxSteps: Leader.maxSteps, parallel: 1, room: room,
                                         scenarios: ScenariosCommand.folder, withholdNeeds: false, suite: sample)
                try await pass.run()
                try SuiteCommand.report(pass, kit: kit, sample: sample, arrangement: named, record: record)
            }
        }
    }

    struct Sample: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Show the suite's sample against today's draw, or draw it again with stage 1's sampler (--write).",
            discussion: """
                The sample stays fixed as the kit grows, so one milestone's numbers read against another's. Draw it again only \
                on purpose: a new sample starts a new line of comparison, and the suite says so beside the last recorded run.
                """
        )

        @Flag(help: "Write today's draw to the sample file.")
        var write = false
        @Option(help: "Every axis value and domain this many times or more.")
        var least = 3
        @Option(help: "About how many scenarios.")
        var count = 40
        @Option(help: "The sample file.")
        var sample: String = SuiteCommand.sampleFile.path

        func run() async throws {
            let all = try ScenarioFolder.load(ScenariosCommand.folder).flatMap(\.scenarios)
            let drawn = ScenarioSample.stratified(all, least: least, count: count)
            let name = least == 3 && count == 40 ? "stage 1's sample" : "a stratified sample, \(least) a cell, about \(count)"
            let today = SuiteSample(name: name, drawn: "ScenarioSample.stratified: every axis value and domain \(least) times or more, about \(count), seeded, "
                                        + "from \(all.count) scenarios at \(BuildSource.current ?? "an unrecorded build")", ids: drawn.map(\.id))
            let url = URL(filePath: sample)
            if write {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
                try (encoder.encode(today) + Data("\n".utf8)).write(to: url, options: .atomic)
                print("wrote \(today.ids.count) scenarios to \(url.path) (\(today.hash.prefix(12))): a new line of comparison")
                return
            }
            guard let kept = try? SuiteSample.load(url) else {
                print("no sample at \(url.path); today's draw would be \(today.ids.count) scenarios (\(today.hash.prefix(12))): suite sample --write keeps it")
                throw ExitCode.failure
            }
            print("the sample: \(kept.name), \(kept.ids.count) scenarios (\(kept.hash.prefix(12))); drawn by \(kept.drawn)")
            let missing = kept.ids.filter { id in !all.contains { $0.id == id } }
            if !missing.isEmpty { print("the kit no longer has: \(missing.joined(separator: ", "))") }
            if kept.ids == today.ids {
                print("today's draw from \(all.count) scenarios is the same")
            } else {
                let added = today.ids.filter { !kept.ids.contains($0) }, dropped = kept.ids.filter { !today.ids.contains($0) }
                print("today's draw from \(all.count) scenarios differs: \(added.count) in it that the sample hasn't, \(dropped.count) in the sample it hasn't"
                      + (added.isEmpty && dropped.isEmpty ? " (the same scenarios in another order)" : "") + "; the suite runs the sample")
            }
        }
    }

    /// The kit's problems, each a line.
    struct Problems: Error {
        var lines: [String]
    }

    /// The kit's self-check (B10): the files read and their labels hold, their households are
    /// there, the generated files are as the skins make them, and every ask is walked on its own
    /// site in process, with no room.
    static func selfCheck(width: Int) async throws -> Result<SuiteKit, Problems> {
        let set = EvalFolder(EvalOptions.repositorySet)
        let files = try ScenarioFolder.load(ScenariosCommand.folder, split: .dev)
        var problems = ScenarioFolder.problems(files) + ScenarioFolder.householdProblems(files, folder: set, split: .dev)
        do {
            let made = try ScenariosCommand.Generate.generated(from: files, skins: ScenariosCommand.skins)
            let differ = made.filter { file in
                (try? Data(contentsOf: ScenariosCommand.folder.appending(path: "\(file.id).json"))) != (try? EvalFolder.encoder.encode(file) + Data("\n".utf8))
            }.map(\.id) + files.filter { $0.source == "generated" && !made.map(\.id).contains($0.id) }.map(\.id)
            if !differ.isEmpty { problems.append("differ from the skins (scenarios generate): \(differ.joined(separator: ", "))") }
        } catch let error as GeneratorError {
            problems.append("the skins: \(error)")
        }
        guard problems.isEmpty else { return .failure(Problems(lines: problems)) }
        let logs = FileManager.default.temporaryDirectory.appending(path: "threshold-suite-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: logs) }
        let started = ContinuousClock.now
        let outcomes = try await ScenarioCheck.run(files.flatMap(\.scenarios), folder: logs, width: width)
        let seconds = started.duration(to: .now) / .seconds(1)
        problems = outcomes.flatMap { outcome in outcome.problems.map { "\(outcome.scenario): \($0)" } }
        guard problems.isEmpty else { return .failure(Problems(lines: problems)) }
        return .success(SuiteKit(files: files.count, asks: files.reduce(0) { $0 + $1.asks.count }, households: Set(files.map(\.household)).count,
                                 walked: outcomes.count, seconds: seconds))
    }

    /// The suite's lines after its pass: printed, kept in the pass's folder as suite.txt, and with
    /// `record`, appended to the record as that milestone's when the run is complete and its build
    /// clean.
    @MainActor
    static func report(_ pass: ScenariosEval, kit: SuiteKit, sample: SuiteSample, arrangement: String, record: Int?) throws {
        let lines = pass.lines.filter { !$0.withheld }
        let build = BuildSource.current ?? "unrecorded"
        let date = Date.now.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
        let made = SuiteRecord(milestone: record, date: date, build: build, configuration: pass.configuration?.hash ?? "none",
                               arrangement: arrangement, sample: sample, kit: kit, lines: lines)
        let last = try SuiteRecord.load(recordFile).last
        var out = [""] + made.lines(against: last)
        let complete = lines.count == sample.ids.count
        if !complete {
            out.append("INCOMPLETE: \(lines.count) of \(sample.ids.count) runs recorded; --resume \(pass.out.path) runs the rest, and nothing is recorded until then")
        }
        if let record {
            if !complete {
                out.append("not recorded: the run is incomplete")
            } else if build.contains("+") || build == "unrecorded" {
                out.append("not recorded: the build (\(build)) isn't a clean commit")
            } else {
                try made.append(to: recordFile)
                out.append("recorded as milestone \(record)'s in \(recordFile.path): commit it with the milestone's record")
            }
        }
        for line in out { print("[suite] \(line)") }
        try (out.joined(separator: "\n") + "\n").write(to: pass.out.appending(path: "suite.txt"), atomically: true, encoding: .utf8)
    }
}
