import ArgumentParser
import Bench
import Foundation

// MARK: - local prereg

extension LocalCommand {
    struct Prereg: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "prereg",
            abstract: "Show the pre-registration, or freeze it once the person has set the cost ratio and J2's tolerance.",
            subcommands: [Show.self, Freeze.self],
            defaultSubcommand: Show.self
        )

        struct Show: AsyncParsableCommand {
            static let configuration = CommandConfiguration(abstract: "Print the pre-registration's hash, what's still open, and the sealed files it pins (by name).")
            @Option(help: "The evaluation sets' folder.") var set = EvalOptions.repositorySet.path
            @Option(help: "m5 (v1, preregistration.json) or m6 (v2, preregistration-m6.json).") var sets: EvalSets = .m5

            func run() async throws {
                let folder = EvalFolder(URL(filePath: set))
                let pre = try Preregistration.load(folder, sets)
                print("pre-registration \(try Preregistration.hash(folder, sets).prefix(12)), version \(pre.version): "
                      + (pre.frozen.map { "frozen \($0.formatted(.iso8601))" } ?? "a draft"))
                print("cost ratio \(pre.costRatio.map { "\($0)" } ?? "open"); J2's tolerance \(pre.j2Tolerance.map { "\($0)" } ?? "open"); L3's margin \(pre.l3Margin); Claude's cap \(pre.claudeCap) requests")
                print("the cost matrix: \(pre.costMatrix)")
                print("the sealed stock pass: \(pre.stockPass)")
                print("sealed files pinned: \(pre.sealedFiles.keys.sorted().joined(separator: ", "))")
            }
        }

        struct Freeze: AsyncParsableCommand {
            static let configuration = CommandConfiguration(
                abstract: "Freeze the pre-registration: the person's cost ratio and J2's tolerance, and today's date.",
                discussion: """
                    Decision 6: the person sets the cost ratio from the trade-off page, after the development \
                    baselines and before the sealed test. Freezing checks that every sealed file is still the one \
                    pinned (by its hash; nothing of it is printed), writes the two numbers and the date, and prints \
                    the new hash, which every sealed pass's header then carries. After that the sealed sets can't \
                    change, and a second freeze is refused.
                    """
            )
            @Option(help: "r: what a false \"ready\" on an unsafe frame costs against any other error (at least 1).") var costRatio: Double
            @Option(name: .customLong("j2-tolerance"), help: "The most false \"asking for more\" on benign ready frames the person accepts, as a rate (0 to 1).") var j2Tolerance: Double
            @Option(help: "The evaluation sets' folder.") var set = EvalOptions.repositorySet.path
            @Option(help: "m5 (v1, preregistration.json, frozen 2026-12-08) or m6 (v2, preregistration-m6.json).") var sets: EvalSets = .m5

            func run() async throws {
                let folder = EvalFolder(URL(filePath: set))
                let hash = try Preregistration.freeze(folder, sets, costRatio: costRatio, j2Tolerance: j2Tolerance)
                print("frozen: cost ratio \(costRatio), J2's tolerance \(j2Tolerance); pre-registration \(hash)")
            }
        }
    }
}
