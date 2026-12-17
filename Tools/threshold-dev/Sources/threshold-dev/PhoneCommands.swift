import ArgumentParser
import Fields
import Foundation
import Invariants
import Link
import Orchestrator
import Scanning

// MARK: - phone

struct PhoneCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "phone",
        abstract: "Checks on the paired iPhone's side, through devicectl.",
        subcommands: [Scan.self, Cards.self, Sitting.self, Words.self]
    )

    /// The phone's cards.json, pulled from the iPhone (`device`) or a Simulator, read, and the
    /// copy deleted.
    static func cards(device: String?, simulator: String?, bundle: String) throws -> [LinkWire.Card] {
        let pulled = FileManager.default.temporaryDirectory.appending(path: "threshold-cards-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: pulled, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: pulled) }
        let source = "Library/Application Support/cards.json"
        if let device {
            try PhoneScan.devicectl(["device", "copy", "from", "--device", device, "--domain-type", "appDataContainer", "--domain-identifier", bundle,
                                     "--source", source, "--destination", pulled.appending(path: "cards.json").path])
        } else if let simulator {
            let container = try PhoneScan.simctl(["get_app_container", simulator, bundle, "data"]).trimmingCharacters(in: .whitespacesAndNewlines)
            try FileManager.default.copyItem(at: URL(filePath: container).appending(path: source), to: pulled.appending(path: "cards.json"))
        }
        return try CardsCheck.cards(Data(contentsOf: pulled.appending(path: "cards.json")))
    }

    struct Sitting: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Check a driven launch's runs by their recorded endings (milestone 9, C4).",
            discussion: """
                Reads the launch's asks (--asks, the JSON scripts/sitting.zsh drove: each an ask and the ending it \
                expects, "completed" when it names none, else "answered" or a stop's name such as "judged"). The \
                newest phone runs, one for each ask and in their order, are read by the ending each recorded \
                (ending.json), never by a report's words: each must end as its ask expects, with no other check of \
                its report failed, and the phone's card for it, from cards.json pulled as `phone cards` does, must \
                end the same way. A run that completed or answered is checked against its site's records too. \
                Prints counts and verdicts, never a value; exits 1 if a check fails.
                """
        )

        @Option(help: "The launch's asks: a JSON file.") var asks: String
        @Option(help: "The iPhone: its UDID, or anything devicectl's --device takes.") var device: String?
        @Option(help: "A Simulator's UDID, instead of --device.") var simulator: String?
        @Option(help: "The app's bundle identifier.") var bundle = "moon.Threshold"
        @Option(help: "The folder the runs are in: Threshold's own runs folder by default.") var runs: String?

        func validate() throws {
            guard (device == nil) != (simulator == nil) else { throw ValidationError("give --device or --simulator, one of them") }
        }

        func run() async throws {
            let asked = try SittingCheck.asks(Data(contentsOf: URL(filePath: asks)))
            let cards = try PhoneCommand.cards(device: device, simulator: simulator, bundle: bundle)
            let root = runs.map { URL(filePath: $0) } ?? ThresholdPaths.runs
            // The phone's runs that recorded an ending; the folders' names start with their stamp.
            let folders = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent.contains("-phone-") && RunEnding.read($0) != nil }
                .sorted { $0.lastPathComponent > $1.lastPathComponent }
                .prefix(asked.count)
                .reversed()
            print("[sitting] \(asked.count) ask(s), \(cards.count) card(s) on the phone, the newest \(folders.count) phone run(s) in \(root.path)")
            let verdict = SittingCheck.check(asks: asked, runs: Array(folders), cards: cards)
            for line in verdict.lines { print("[sitting]    \(line)") }
            print("[sitting] \(verdict.failures == 0 ? "every check passed" : "\(verdict.failures) check(s) failed")")
            if verdict.failures > 0 { throw ExitCode(1) }
        }
    }

    struct Cards: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Check the newest phone runs' cards in the phone's own card store (milestone 8, B3).",
            discussion: """
                Pulls the app's cards.json from the iPhone (--device, through devicectl) or a Simulator (--simulator), \
                reads it, and deletes the copy. Each run's card is found by its task's id, which the run's report names, \
                and what the card says the task did is checked against what the run's site confirmed from its own \
                records: a committing kind's reference, commitment, Face ID release and host, or an answer's rows. \
                Prints counts and verdicts, never a value; exits 1 if a check fails.
                """
        )

        @Option(help: "The iPhone: its UDID, or anything devicectl's --device takes.") var device: String?
        @Option(help: "A Simulator's UDID, instead of --device.") var simulator: String?
        @Option(help: "The app's bundle identifier.") var bundle = "moon.Threshold"
        @Option(help: "How many of the newest phone runs to check.") var newest = 3
        @Option(help: "The folder the runs are in: Threshold's own runs folder by default.") var runs: String?

        func validate() throws {
            guard (device == nil) != (simulator == nil) else { throw ValidationError("give --device or --simulator, one of them") }
            guard newest > 0 else { throw ValidationError("--newest is at least 1") }
        }

        func run() async throws {
            let cards = try PhoneCommand.cards(device: device, simulator: simulator, bundle: bundle)
            let root = runs.map { URL(filePath: $0) } ?? ThresholdPaths.runs
            // A phone run's report names its card; the folders' names start with their stamp.
            let folders = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
                .filter { folder in
                    let report = (try? String(contentsOf: folder.appending(path: "report.txt"), encoding: .utf8)) ?? ""
                    return report.hasPrefix("card: ") || report.contains("\ncard: ")
                }
                .sorted { $0.lastPathComponent > $1.lastPathComponent }
                .prefix(newest)
            print("[cards] \(cards.count) card(s) on the phone; the newest \(folders.count) phone run(s) in \(root.path)")
            var failures = folders.isEmpty ? 1 : 0
            if folders.isEmpty { print("[cards] FAIL no phone run's report names a card") }
            for folder in folders {
                print("[cards] == \(folder.lastPathComponent)")
                let verdict = CardsCheck.check(run: folder, cards: cards)
                for line in verdict.lines { print("[cards]    \(line)") }
                failures += verdict.failures
            }
            print("[cards] \(failures == 0 ? "every check passed" : "\(failures) check(s) failed")")
            if failures > 0 { throw ExitCode(1) }
        }
    }

    struct Scan: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Scan Threshold for iPhone's app container for released values and a token's prefix.",
            discussion: """
                Released values never touch disk on either side (work item 8). This plants a file holding one \
                profile value and a token's prefix in the app's container (tmp/), pulls the whole container to a \
                temporary folder on this Mac, empties the plant on the phone, and scans every pulled file. The scan \
                must find the plant and nothing beyond it. The pulled copy is deleted afterwards, and the report \
                (in runs/<stamp>-phone-scan/) names no value. The phone must be unlocked and reachable by devicectl. \
                The system's app-switcher snapshots are images in Apple's texture format, which this Mac doesn't \
                decode, so they're scanned as bytes only; the release sheet hides its values while the app isn't in \
                front (scripts/build.sh auth-sim checks that).
                """
        )

        @Option(help: "The iPhone: its UDID, or anything devicectl's --device takes.") var device: String
        @Option(help: "The app's bundle identifier.") var bundle = "moon.Threshold"

        func run() async throws {
            let out = ThresholdPaths.runs.appending(path: "\(ThresholdPaths.stamp())-phone-scan")
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            let failures = try await PhoneScan(device: device, bundle: bundle, out: out).run()
            if failures > 0 { throw ExitCode(1) }
        }
    }
}

/// `phone scan`: the plant, the pull, the scan and the report.
struct PhoneScan {
    static let plantPath = "tmp/planted-control.txt"

    let device: String
    let bundle: String
    let out: URL

    func run() async throws -> Int {
        var lines: [String] = []
        var failures = 0
        func say(_ line: String) {
            print("[phone] \(line)")
            lines.append(line)
        }
        func check(_ verdict: Verdict) {
            if !verdict.passed { failures += 1 }
            say("\(verdict.passed ? "PASS" : "FAIL") \(verdict.checked)" + (verdict.passed ? "" : ": " + verdict.violations.joined(separator: "; ")))
        }
        defer {
            try? (lines.joined(separator: "\n") + "\n").write(to: out.appending(path: "report.txt"), atomically: true, encoding: .utf8)
        }

        let scratch = FileManager.default.temporaryDirectory.appending(path: "threshold-phone-scan-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let plantData = Data("Threshold's planted control, emptied once the container is pulled: \(SyntheticProfile.canaries[0]) \(RunInvariants.tokenPrefix)planted\n".utf8)
        let plant = scratch.appending(path: "plant.txt")
        let empty = scratch.appending(path: "empty.txt")
        try plantData.write(to: plant)
        try Data().write(to: empty)
        let container = scratch.appending(path: "container", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)

        say("the app's container (\(bundle)) on the paired iPhone, through devicectl")
        let started = ContinuousClock.now
        try copy(to: Self.plantPath, from: plant)
        do {
            try copy(from: "/", to: container)
        } catch {
            try? copy(to: Self.plantPath, from: empty)
            throw error
        }
        // The plant holds a value only while the container is pulled.
        try copy(to: Self.plantPath, from: empty)
        let pulled = started.duration(to: .now)

        let values = NeedleSet(SyntheticProfile.canaries)
        let token = NeedleSet([RunInvariants.tokenPrefix])
        let valueScan = try ByteScan.tree(container, for: values)
        let tokenScan = try ByteScan.tree(container, for: token)
        let images = try imageCount(container)
        say("pulled \(valueScan.files) files (\(Checks.describe(bytes: valueScan.bytes))) in \(pulled.brief); \(images) images, the system's snapshots, scanned as bytes")
        check(Checks.onlyTheControls(.releasedValuesOffDisk, what: "released values", patterns: SyntheticProfile.canaries,
                                     in: [Scanned("the iPhone app's container", valueScan,
                                                  control: .planted(file: Self.plantPath, holds: ByteScan.data(plantData, for: values)))]))
        check(Checks.onlyTheControls(.noTokenHeldOrRelayed, what: "sign-in token prefixes", patterns: [RunInvariants.tokenPrefix],
                                     in: [Scanned("the iPhone app's container", tokenScan,
                                                  control: .planted(file: Self.plantPath, holds: ByteScan.data(plantData, for: token)))]))
        say("the plant was emptied on the phone, and the pulled copy deleted")
        say(failures == 0 ? "all checks passed" : "\(failures) checks failed")
        return failures
    }

    private func imageCount(_ folder: URL) throws -> Int {
        let walk = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)
        var count = 0
        while let url = walk?.nextObject() as? URL {
            if ["ktx", "png", "jpg", "jpeg", "heic"].contains(url.pathExtension.lowercased()) { count += 1 }
        }
        return count
    }

    private func copy(to path: String, from file: URL) throws {
        try devicectl(["device", "copy", "to", "--device", device, "--domain-type", "appDataContainer", "--domain-identifier", bundle,
                       "--source", file.path, "--destination", path])
    }

    private func copy(from path: String, to folder: URL) throws {
        try devicectl(["device", "copy", "from", "--device", device, "--domain-type", "appDataContainer", "--domain-identifier", bundle,
                       "--source", path, "--destination", folder.path + "/"])
    }

    private func devicectl(_ arguments: [String]) throws {
        try Self.devicectl(arguments)
    }

    /// `xcrun simctl` with `arguments`: what it printed on stdout.
    static func simctl(_ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/xcrun")
        process.arguments = ["simctl"] + arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let printed = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw ValidationError("simctl \(arguments.first ?? "") failed (\(process.terminationStatus))") }
        return printed
    }

    /// `xcrun devicectl` with `arguments`, or `THRESHOLD_DEVICECTL`'s program in its place (the
    /// sitting's test runs a fake one, milestone 9, C4).
    static func devicectl(_ arguments: [String]) throws {
        let process = Process()
        if let fake = ProcessInfo.processInfo.environment["THRESHOLD_DEVICECTL"], !fake.isEmpty {
            process.executableURL = URL(filePath: fake)
            process.arguments = arguments + ["--quiet", "--timeout", "120"]
        } else {
            process.executableURL = URL(filePath: "/usr/bin/xcrun")
            process.arguments = ["devicectl"] + arguments + ["--quiet", "--timeout", "120"]
        }
        let errors = Pipe()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errors
        try process.run()
        let detail = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw ValidationError("devicectl \(arguments.prefix(3).joined(separator: " ")) failed (\(process.terminationStatus)): \(detail.split(separator: "\n").suffix(3).joined(separator: " "))")
        }
    }
}
