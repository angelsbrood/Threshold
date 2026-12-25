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
        subcommands: [Generate.self, Check.self, Coverage.self, Target.self, Convert.self]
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
        @Option(name: .customLong("households"), help: "A household by path a skin may name, beside development's (milestone 9, A4): a household spec, or a household file written by hand, its id its file's name. Repeatable.")
        var householdPaths: [String] = []

        /// What the skins make from `files`' seeds, for development's households and those
        /// `adding`'s paths give: what `generate` writes and what the suite's self-check compares (B10).
        static func generated(from files: [ScenarioFile], skins: URL, adding paths: [URL] = []) throws -> [ScenarioFile] {
            let households = Set(try FileManager.default.contentsOfDirectory(atPath: ScenariosCommand.households.path)
                .filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) }).union(try ScenarioHouseholds.ids(paths))
            return try ScenarioGenerator.generate(try ScenarioSkinFolder.load(skins), seeds: files.filter { $0.source == "seed" }, households: households)
        }

        func run() async throws {
            let scenarios = URL(filePath: folder)
            let files = try ScenarioFolder.load(scenarios)
            let made: [ScenarioFile]
            do {
                made = try Self.generated(from: files, skins: URL(filePath: skins), adding: householdPaths.map { URL(filePath: $0) })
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
        @Option(name: .customLong("households"), help: "A household by path, beside the set's (milestone 9, A4): a household spec, or a household file written by hand, its id its file's name. Repeatable.")
        var householdPaths: [String] = []
        @Flag(help: "Walk each ask on its own site too (the kit's self-check).")
        var walk = false
        @Option(help: "How many sites to walk at once.")
        var parallel = 8
        @Option(help: "Check them as a pass with --move-weeks serves them: their whole world this many weeks later (milestone 9). Development's alone.")
        var moveWeeks: Int?

        func validate() throws {
            if let moveWeeks, moveWeeks < 1 { throw ValidationError("--move-weeks takes 1 or more") }
            if moveWeeks != nil, splitName != .dev { throw ValidationError("--move-weeks is development's: no --split test") }
        }

        func run() async throws {
            let split: Split = splitName == .dev ? .dev : .test
            let files = try ScenarioFolder.load(ScenariosCommand.folder(folder, split: split, set: set), split: split).map { try $0.moved(weeks: moveWeeks ?? 0) }
            var problems = ScenarioFolder.problems(files) + ScenarioFolder.householdProblems(files, folder: EvalFolder(URL(filePath: set)), split: split,
                                                                                             adding: householdPaths.map { URL(filePath: $0) })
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

    struct Target: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Print what a walk to an ask's expected facts chooses on its own site, as JSON.",
            discussion: """
                The facts are read through the site's own record, as a run's walk reads them: the item, the lines, the service, \
                the time's window, the words, the answers, the reference and the action. For a script that needs an id an \
                ask's facts choose (build.sh's showtimes round: the showing picked). Nothing is walked or served.
                """
        )

        @Argument(help: "The scenario file.")
        var file: String
        @Option(help: "The ask, by its id or by its place in the file from 0.")
        var ask = "0"

        func run() throws {
            let scenario = try ScenarioFile.read(Data(contentsOf: URL(filePath: file)))
            guard let chosen = scenario.asks.first(where: { $0.id == ask }) ?? Int(ask).flatMap({ scenario.asks.indices.contains($0) ? scenario.asks[$0] : nil }) else {
                throw ValidationError("\(file) has no ask \(ask)")
            }
            guard let expects = chosen.expects else { throw ValidationError("\(chosen.id) expects no facts") }
            // On the scenario's own day, for a fact expected by its date or its time of day.
            let target = try scenario.site.target(expects, on: scenario.calendar)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            print(String(decoding: try encoder.encode(target), as: UTF8.self))
        }
    }

    struct Convert: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Rewrite scenario files from the kit's first format to its second (milestone 9, A2), or the checkout set's records.",
            discussion: """
                Each file at version 1 is rewritten at version 2, as `ScenarioVersion1` converts it (the converter every load \
                runs on a version 1 file in memory); a file at version 2 is left alone. Prints counts and refusals by key, never \
                a value. With --checkouts, rewrites Eval/dev/checkout/checkouts.json instead: each stored record as the facts its \
                converted site's record holds, its window checked against the day and time version 1 stored beside it, in --zone.
                """
        )

        @Argument(help: "The scenario files.")
        var files: [String] = []
        @Flag(help: "Convert the checkout set's records, from its own scenario copies (converted first).")
        var checkouts = false
        @Option(help: "With --checkouts: the zone the passes' sites ran in, by its identifier.")
        var zone: String?

        func run() throws {
            if checkouts {
                guard let zone else { throw ValidationError("--checkouts needs --zone") }
                let eval = EvalFolder(Repository.root.appending(path: "Eval"))
                let sites = Dictionary(uniqueKeysWithValues: try ScenarioFolder.load(CheckoutSet.scenarios(eval)).map { ($0.id, $0) })
                let set = try ScenarioVersion1.checkouts(Data(contentsOf: CheckoutSet.file(eval)), sites: sites, zone: zone)
                try set.write(eval)
                print("the checkout set at version \(set.version): \(set.items.count) items, \(set.items.filter { $0.held != nil }.count) records as facts")
                return
            }
            var converted = 0, kept = 0, refused: [String] = []
            for path in files {
                let url = URL(filePath: path)
                let data = try Data(contentsOf: url)
                guard (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["version"] as? Int == 1 else {
                    kept += 1
                    continue
                }
                do {
                    let file = try ScenarioFile.read(data)
                    try (EvalFolder.encoder.encode(file) + Data("\n".utf8)).write(to: url, options: .atomic)
                    converted += 1
                } catch {
                    refused.append("\(url.lastPathComponent): \(Strict.why(error))")
                }
            }
            print("converted \(converted), already at version 2 \(kept), refused \(refused.count)")
            for line in refused { print("  \(line)") }
            if !refused.isEmpty { throw ExitCode.failure }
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
