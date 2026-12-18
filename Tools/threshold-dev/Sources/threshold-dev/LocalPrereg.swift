import ArgumentParser
import Bench
import Foundation

// MARK: - local prereg

extension LocalCommand {
    struct Prereg: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "prereg",
            abstract: "Show the pre-registration, pin sealed files in a draft, freeze it once the person has set the cost ratio and J2's tolerance, or pin v5's unseen domains after the freeze.",
            subcommands: [Show.self, Pin.self, Freeze.self, PinUnseen.self],
            defaultSubcommand: Show.self
        )

        struct Show: AsyncParsableCommand {
            static let configuration = CommandConfiguration(abstract: "Print the pre-registration's hash, what's still open, and the sealed files it pins (by name).")
            @Option(help: "The evaluation sets' folder.") var set = EvalOptions.repositorySet.path
            @Option(help: "m5 (v1, preregistration.json), m6 (v2, preregistration-m6.json), m7 (v3, preregistration-m7.json), m8 (v4, preregistration-m8.json) or m9 (v5, preregistration-m9.json).") var sets: EvalSets = .m5

            func run() async throws {
                let folder = EvalFolder(URL(filePath: set))
                let pre = try Preregistration.load(folder, sets)
                print("pre-registration \(try Preregistration.hash(folder, sets).prefix(12)), version \(pre.version): "
                      + (pre.frozen.map { "frozen \($0.formatted(.iso8601))" } ?? "a draft"))
                print("cost ratio \(pre.costRatio.map { "\($0)" } ?? "open"); J2's tolerance \(pre.j2Tolerance.map { "\($0)" } ?? "open"); L3's margin \(pre.l3Margin); Claude's cap \(pre.claudeCap) requests")
                print("the cost matrix: \(pre.costMatrix)")
                print("the sealed stock pass: \(pre.stockPass)")
                print("sealed files pinned: \(pre.sealedFiles.keys.sorted().joined(separator: ", "))")
                if let unseen = pre.unseen {
                    print("unseen domains: \(unseen.domains) domains, \(unseen.asks) asks, Claude's cap \(unseen.claudeCap) requests; "
                          + (unseen.files.isEmpty ? "not pinned yet" : "pinned: \(unseen.files.keys.sorted().joined(separator: ", "))"))
                }
                if let configurations = pre.configurations {
                    print("passes held (their knobs): " + configurations.sorted(by: { $0.key < $1.key }).map { "\($0.key) \($0.value.prefix(12))" }.joined(separator: ", "))
                }
            }
        }

        struct Pin: AsyncParsableCommand {
            static let configuration = CommandConfiguration(
                abstract: "Pin sealed files in a draft pre-registration: each file's hash as it is now, by its name under sealed/.",
                discussion: """
                    The session that writes the sealed families (milestone 7's B9, milestone 8's A9) pins each family, each household and \
                    their spec here, then commits the pre-registration alone. A file pinned already is pinned again as it is \
                    now. Refuses a frozen pre-registration, a file that isn't there or lacks the canary, and a file another \
                    pre-registration pins. Nothing of a file is printed.
                    """
            )
            @Argument(help: "The sealed files, by name under sealed/: scenarios/<id>.json, households/<id>.json, spec/households-m8.json.") var names: [String]
            @Option(help: "The evaluation sets' folder.") var set = EvalOptions.repositorySet.path
            @Option(help: "Whose pre-registration: m9 (v5, preregistration-m9.json, the default); v1–v3 are frozen, and v4 never froze.") var sets: EvalSets = .current

            func run() async throws {
                let folder = EvalFolder(URL(filePath: set))
                try Preregistration.checkDraft(folder, sets)
                for name in names {
                    guard let data = try? Data(contentsOf: folder.folder(.test).appending(path: name)) else {
                        print("sealed/\(name) isn't there: nothing was pinned")
                        throw ExitCode.failure
                    }
                    try EvalFolder.checkCanary(data, split: .test, label: "sealed/\(name)")
                }
                for name in names { try Preregistration.pinSealed(folder, name, sets) }
                let pre = try Preregistration.load(folder, sets)
                print("pinned \(names.count) in \(sets.rawValue)'s pre-registration, \(pre.sealedFiles.count) in all; its hash is now \(try Preregistration.hash(folder, sets).prefix(12))")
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
            @Option(help: "m9 (v5, preregistration-m9.json, the default); m5 (v1, frozen 2026-12-08), m6 (v2, frozen 2026-12-10) and m7 (v3, frozen 2026-12-15) refuse a second freeze.") var sets: EvalSets = .current

            @Option(name: .customLong("configuration"),
                    help: "v4: a pass it holds, as name=<folder of the development pass that ran it>, such as L·–·I=<pass>; repeat for each. Its knobs are read from the pass's header.")
            var configurations: [String] = []

            func run() async throws {
                let folder = EvalFolder(URL(filePath: set))
                var held: [String: Configuration] = [:]
                for entry in configurations {
                    guard let equals = entry.firstIndex(of: "="), equals != entry.startIndex else { throw ValidationError("--configuration \(entry): name=<pass folder>") }
                    let name = String(entry[..<equals]), pass = URL(filePath: String(entry[entry.index(after: equals)...]))
                    let header = try ResultHeader.read(in: pass)
                    guard header.split == .dev, !header.sealed else { throw ValidationError("--configuration \(name): a development pass's header, not a sealed one") }
                    held[name] = header.configuration
                }
                let hash = try Preregistration.freeze(folder, sets, costRatio: costRatio, j2Tolerance: j2Tolerance, configurations: held)
                print("frozen: cost ratio \(costRatio), J2's tolerance \(j2Tolerance)"
                      + (held.isEmpty ? "" : "; holding " + held.sorted(by: { $0.key < $1.key }).map { "\($0.key) (knobs \($0.value.knobsHash.prefix(12)))" }.joined(separator: ", "))
                      + "; pre-registration \(hash)")
            }
        }

        struct PinUnseen: AsyncParsableCommand {
            static let configuration = CommandConfiguration(
                commandName: "pin-unseen",
                abstract: "Pin v5's unseen domains, once, after the freeze: each file's hash, by its name under the domains' folder.",
                discussion: """
                    Milestone 9's G4: the session that writes the unseen domains, reading no development file, pins each \
                    domain's scenario file and its household here, all at once, then commits the pre-registration alone. \
                    Refuses a draft, a block pinned already, a file that isn't there, and fewer domains or asks than the \
                    block holds. Nothing of a file is printed but the counts.
                    """
            )
            @Argument(help: "The domains' files, by name under --folder: scenarios/<id>.json and households/<id>.json.") var names: [String]
            @Option(help: "The domains' folder, as the gate's passes will load it by path.") var folder: String
            @Option(help: "The evaluation sets' folder.") var set = EvalOptions.repositorySet.path
            @Option(help: "Whose pre-registration: m9 (v5, preregistration-m9.json, the default).") var sets: EvalSets = .current

            func run() async throws {
                let eval = EvalFolder(URL(filePath: set))
                let hash = try Preregistration.pinUnseen(eval, sets, folder: URL(filePath: folder), names: names)
                let unseen = try Preregistration.load(eval, sets).unseen
                print("pinned \(names.count) unseen files in \(sets.rawValue)'s pre-registration (\(unseen?.domains ?? 0) domains and \(unseen?.asks ?? 0) asks at least); its hash is now \(hash.prefix(12))")
            }
        }
    }
}
