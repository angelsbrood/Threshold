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
        subcommands: [Check.self, Coverage.self]
    )

    static var folder: URL { Repository.root.appending(path: "Eval/scenarios") }
    /// The three endpoints re-expressed as specs (item B3): walked and checked as scenarios, never
    /// counted as generalization results.
    static var originals: URL { Repository.root.appending(path: "Eval/originals") }

    struct Check: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Check every scenario file: it reads, its site can be built, and its labels hold against its own site.",
            discussion: """
                Exits non-zero with each problem on its own line, or prints the files and asks checked. With --walk, also \
                walks each ask on its own site, answering in process with its logs in a temporary folder: the commitment it \
                expects reached and made, or its wall met, and its variant met where the spec puts it.
                """
        )

        @Option(help: "The scenarios' folder.")
        var folder: String = ScenariosCommand.folder.path
        @Flag(help: "Walk each ask on its own site too (the kit's self-check).")
        var walk = false
        @Option(help: "How many sites to walk at once.")
        var parallel = 8

        func run() async throws {
            let files = try ScenarioFolder.load(URL(filePath: folder))
            var problems = ScenarioFolder.problems(files)
            guard problems.isEmpty else {
                for problem in problems { print(problem) }
                throw ExitCode.failure
            }
            let asks = files.reduce(0) { $0 + $1.asks.count }
            guard walk else {
                print("\(files.count) scenario files, \(asks) asks: no problems")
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
            print("\(files.count) scenario files, \(asks) asks: no problems; every ask walked on its own site in \(started.duration(to: .now).formatted(.units(allowed: [.seconds], fractionalPart: .show(length: 1)))) (met: \(summary))")
        }
    }

    struct Coverage: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Report how many scenarios fill each cell of the taxonomy's axes by domain.",
            discussion: "With --least, exits non-zero when any axis value has fewer scenarios than that."
        )

        @Option(help: "The scenarios' folder.")
        var folder: String = ScenariosCommand.folder.path
        @Option(help: "The fewest scenarios each axis value needs.")
        var least: Int = 1

        func run() async throws {
            let coverage = Bench.Coverage(try ScenarioFolder.load(URL(filePath: folder)).flatMap(\.scenarios))
            print(coverage.report)
            let thin = coverage.thin(least: least)
            if !thin.isEmpty {
                print("Fewer than \(least): " + thin.joined(separator: ", "))
                throw ExitCode.failure
            }
        }
    }
}
