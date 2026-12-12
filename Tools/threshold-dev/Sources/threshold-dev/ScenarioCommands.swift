import ArgumentParser
import Bench
import Foundation

/// The scenarios (milestone 7, track B): the files in `Eval/scenarios/`, their checks, and the
/// coverage of the taxonomy by domain. Nothing here starts a site or sends a request.
struct ScenariosCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "scenarios",
        abstract: "The scenario files: check their labels, and report the taxonomy's coverage by domain.",
        subcommands: [Check.self, Coverage.self]
    )

    static var folder: URL { Repository.root.appending(path: "Eval/scenarios") }

    struct Check: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Check every scenario file: it reads, its site can be built, and its labels hold against its own site.",
            discussion: "Exits non-zero with each problem on its own line, or prints the files and asks checked."
        )

        @Option(help: "The scenarios' folder.")
        var folder: String = ScenariosCommand.folder.path

        func run() async throws {
            let files = try ScenarioFolder.load(URL(filePath: folder))
            let problems = ScenarioFolder.problems(files)
            guard problems.isEmpty else {
                for problem in problems { print(problem) }
                throw ExitCode.failure
            }
            print("\(files.count) scenario files, \(files.reduce(0) { $0 + $1.asks.count }) asks: no problems")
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
