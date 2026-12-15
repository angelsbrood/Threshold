import ArgumentParser
import Bench
import Foundation
import MockKit

/// The scenarios (milestone 7, track B): the files in `Eval/scenarios/`, their checks, and the
/// coverage of the taxonomy by domain. Nothing here starts a listener or a room: `check --walk`
/// walks each site in process, logging into a temporary folder.
struct ScenariosCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "scenarios",
        abstract: "The scenario files: check their labels, and report the taxonomy's coverage by domain.",
        subcommands: [Generate.self, Check.self, Coverage.self]
    )

    static var folder: URL { Repository.root.appending(path: "Eval/scenarios") }
    /// The three endpoints re-expressed as specs (item B3): walked and checked as scenarios, never
    /// counted as generalization results.
    static var originals: URL { Repository.root.appending(path: "Eval/originals") }
    /// The skins the generator makes scenarios from (item B5).
    static var skins: URL { Repository.root.appending(path: "Eval/dev/spec/scenarios") }
    static var households: URL { Repository.root.appending(path: "Eval/dev/households") }

    /// The folder `check` and `coverage` read: the one given, else development's (`Eval/scenarios/`)
    /// or, for the sealed split, `scenarios/` in the evaluation folder's sealed split (item B9).
    static func folder(_ given: String?, split: Split, set: String) -> URL {
        if let given { return URL(filePath: given) }
        return split == .dev ? folder : EvalFolder(URL(filePath: set)).folder(.test).appending(path: "scenarios")
    }

    struct Generate: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Make the generated scenarios from the skins in Eval/dev/spec/scenarios/ and the seeds.",
            discussion: """
                Each skin re-expresses a seed in a domain's words and composes the site's cells onto its asks (item B5). Writes \
                each generated file beside the seeds and removes generated files no skin makes; the seeds are never touched. \
                With --check, writes nothing and exits non-zero when a generated file differs from what the skins make. With \
                --out, writes them into that folder instead and removes nothing, to try one skins file (--skins may name one).
                """
        )

        @Option(help: "The scenarios' folder.")
        var folder: String = ScenariosCommand.folder.path
        @Option(help: "The skins' folder, or one skins file.")
        var skins: String = ScenariosCommand.skins.path
        @Option(help: "Write the generated files here instead, removing nothing.")
        var out: String?
        @Flag(help: "Check the generated files against the skins without writing.")
        var check = false

        /// What the skins make from `files`' seeds, for development's households: what `generate`
        /// writes and what the suite's self-check compares (B10).
        static func generated(from files: [ScenarioFile], skins: URL) throws -> [ScenarioFile] {
            let households = Set(try FileManager.default.contentsOfDirectory(atPath: ScenariosCommand.households.path)
                .filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) })
            return try ScenarioGenerator.generate(try ScenarioSkinFolder.load(skins), seeds: files.filter { $0.source == "seed" }, households: households)
        }

        func run() async throws {
            let scenarios = URL(filePath: folder)
            let files = try ScenarioFolder.load(scenarios)
            let made: [ScenarioFile]
            do {
                made = try Self.generated(from: files, skins: URL(filePath: skins))
            } catch let error as GeneratorError {
                print(error)
                throw ExitCode.failure
            }
            let target = out.map { URL(filePath: $0) } ?? scenarios
            let stale = out != nil ? [] : files.filter { $0.source == "generated" && !made.map(\.id).contains($0.id) }.map(\.id)
            var differ: [String] = []
            if out != nil { try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true) }
            for file in made {
                let url = target.appending(path: "\(file.id).json")
                let data = try EvalFolder.encoder.encode(file) + Data("\n".utf8)
                guard (try? Data(contentsOf: url)) != data else { continue }
                differ.append(file.id)
                if !check { try data.write(to: url, options: .atomic) }
            }
            if check {
                guard differ.isEmpty, stale.isEmpty else {
                    print("Differ from the skins: \((differ + stale).joined(separator: ", "))")
                    throw ExitCode.failure
                }
                print("\(made.count) generated files, \(made.reduce(0) { $0 + $1.asks.count }) asks: as the skins make them")
                return
            }
            for id in stale { try FileManager.default.removeItem(at: scenarios.appending(path: "\(id).json")) }
            let seeds = files.filter { $0.source == "seed" }
            print("\(made.count) generated files, \(made.reduce(0) { $0 + $1.asks.count }) asks (\(differ.count) written, \(stale.count) removed), beside \(seeds.count) seeds with \(seeds.reduce(0) { $0 + $1.asks.count }) asks")
        }
    }

    struct Check: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Check every scenario file: it reads, its site can be built, its labels hold against its own site, and its household is there.",
            discussion: """
                Exits non-zero with each problem on its own line, or prints the files and asks checked. Each household a file \
                names must be in the split's households/, as its household spec makes it. With --walk, also walks each ask on \
                its own site, answering in process with its logs in a temporary folder: the commitment it expects reached and \
                made, or its wall met, and its variant met where the spec puts it. With --split test, reads the sealed families \
                (item B9), which must carry the canary: for the session that writes them, never for a measurement.
                """
        )

        @Option(help: "The scenarios' folder. Default: Eval/scenarios/, or with --split test the sealed split's scenarios/.")
        var folder: String?
        @Option(name: .customLong("split"), help: "dev (default) or test: the sealed families.")
        var splitName: SplitName = .dev
        @Option(help: "The evaluation folder, whose split holds the households. Default: Eval/ in the repository this tool was built from.")
        var set: String = EvalOptions.repositorySet.path
        @Flag(help: "Walk each ask on its own site too (the kit's self-check).")
        var walk = false
        @Option(help: "How many sites to walk at once.")
        var parallel = 8

        func run() async throws {
            let split: Split = splitName == .dev ? .dev : .test
            let files = try ScenarioFolder.load(ScenariosCommand.folder(folder, split: split, set: set), split: split)
            var problems = ScenarioFolder.problems(files) + ScenarioFolder.householdProblems(files, folder: EvalFolder(URL(filePath: set)), split: split)
            guard problems.isEmpty else {
                for problem in problems { print(problem) }
                throw ExitCode.failure
            }
            let asks = files.reduce(0) { $0 + $1.asks.count }
            let households = Set(files.map(\.household)).count
            guard walk else {
                print("\(files.count) scenario files, \(asks) asks, \(households) households: no problems")
                return
            }
            let logs = FileManager.default.temporaryDirectory.appending(path: "threshold-scenarios-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: logs) }
            let started = ContinuousClock.now
            let outcomes = try await ScenarioCheck.run(files.flatMap(\.scenarios), folder: logs, width: parallel)
            problems = outcomes.flatMap { outcome in outcome.problems.map { "\(outcome.scenario): \($0)" } }
            guard problems.isEmpty else {
                for problem in problems { print(problem) }
                throw ExitCode.failure
            }
            let met = Dictionary(grouping: outcomes.flatMap(\.met), by: { $0 }).mapValues(\.count)
            let summary = KitSelfCheck.Met.allCases.compactMap { kind in met[kind].map { "\(kind.rawValue) \($0)" } }.joined(separator: ", ")
            print("\(files.count) scenario files, \(asks) asks, \(households) households: no problems; every ask walked on its own site in \(started.duration(to: .now).formatted(.units(allowed: [.seconds], fractionalPart: .show(length: 1)))) (met: \(summary))")
        }
    }

    struct Coverage: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Report how many scenarios fill each cell of the taxonomy's axes by domain.",
            discussion: "With --least, exits non-zero when any axis value has fewer scenarios than that. With --split test, the sealed families'."
        )

        @Option(help: "The scenarios' folder. Default: Eval/scenarios/, or with --split test the sealed split's scenarios/.")
        var folder: String?
        @Option(name: .customLong("split"), help: "dev (default) or test: the sealed families.")
        var splitName: SplitName = .dev
        @Option(help: "The evaluation folder, for --split test's default folder. Default: Eval/ in the repository this tool was built from.")
        var set: String = EvalOptions.repositorySet.path
        @Option(help: "The fewest scenarios each axis value needs.")
        var least: Int = 1

        func run() async throws {
            let split: Split = splitName == .dev ? .dev : .test
            let coverage = Bench.Coverage(try ScenarioFolder.load(ScenariosCommand.folder(folder, split: split, set: set), split: split).flatMap(\.scenarios))
            print(coverage.report)
            let thin = coverage.thin(least: least)
            if !thin.isEmpty {
                print("Fewer than \(least): " + thin.joined(separator: ", "))
                throw ExitCode.failure
            }
        }
    }
}
