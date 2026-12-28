import ArgumentParser
import CleanRoom
import Errands
import Foundation
import Mask
import MockKit
import Providers

@main
struct ErrandTool: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "errand", abstract: "Milestone 10's core on the demo sites: runs an errand, checks its record, keeps pages.",
                                                    subcommands: [Run.self, Check.self, Pages.self])
}

/// Where Threshold keeps its things on this Mac.
enum Places {
    static let root = URL.applicationSupportDirectory.appending(path: "Threshold")
    static let golden = root.appending(path: "images/golden.raw")
    static let rooms = root.appending(path: "rooms")
    static let ledger = root.appending(path: "claude-use.jsonl")
    static var claude: ClaudeProvider.Settings {
        ClaudeProvider.Settings(executable: URL(filePath: NSHomeDirectory()).appending(path: ".local/bin/claude").resolvingSymlinksInPath(), configDirectory: root.appending(path: "claude-config"))
    }
}

/// A demo site's file, as far as this tool reads it.
struct SceneFile: Decodable {
    struct Ask: Decodable { var id: String; var ask: String; var variant: String? }
    struct Note: Decodable { var text: String }
    var id: String
    var today: String
    var site: KitSpec
    var asks: [Ask]
    var context: [Note]?

    static func all(in folder: URL) throws -> [SceneFile] {
        try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "json" }.sorted { $0.path < $1.path }.map(read)
    }
    static func read(_ url: URL) throws -> SceneFile { try JSONDecoder().decode(SceneFile.self, from: Data(contentsOf: url)) }

    /// Noon of its day, which is that day nearly everywhere.
    var day: Date { (try? Date("\(today)T12:00:00Z", strategy: .iso8601)) ?? Date() }
    var address: String { "http://\(site.host)" }
}

@MainActor
enum Rooms {
    /// A fresh room that reaches `sites` and nothing else, with its browser's line open.
    static func with<T>(_ sites: [KitSite], _ body: @MainActor (Room, DevToolsSession) async throws -> T) async throws -> T {
        let ports = Dictionary(uniqueKeysWithValues: sites.map { ($0.host, UInt16($0.port)) })
        let manager = RoomManager(settings: .init(golden: Places.golden, rooms: Places.rooms, egress: EgressPolicy(demoEndpoints: ports, allowedHosts: Set(ports.keys))))
        return try await manager.withRoom { room in
            let session = try await room.openDevTools()
            defer { session.close() }
            _ = try await room.liftLockdown()
            return try await body(room, session)
        }
    }
}

struct Run: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Runs one errand in a fresh room and keeps its record.")
    @Argument(help: "The ask's id, such as chimewell-a1.") var ask: String
    @Option(help: "The folder of the demo sites' files.") var scenes = "Eval/scenarios"
    @Option(help: "The record's folder: a new one.") var out: String
    @Option(help: "A script instead of Claude: no request is made.") var script: String?
    @Option(help: "The most Claude requests this run may make.") var cap = 15
    @Option(help: "A fault planted in the stand-in key: \(FixedKey.Fault.allCases.map(\.rawValue).joined(separator: ", ")).") var fault: String?
    @Flag(help: "The stand-in's fixed table in place of the key.") var fixed = false
    @Flag(help: "Print the first request, and ask nothing.") var dry = false
    @Flag(help: "The person's stand-in says no.") var no = false

    @MainActor func run() async throws {
        let scene = try SceneFile.read(URL(filePath: scenes).appending(path: ask.split(separator: "-").dropLast().joined(separator: "-") + ".json"))
        guard let its = scene.asks.first(where: { $0.id == ask }) else { throw ValidationError("\(scene.id) has no ask \(ask)") }
        guard let person = People.of[ask] else { throw ValidationError("nobody was made up for \(ask) yet") }
        let folder = URL(filePath: out)
        guard !FileManager.default.fileExists(atPath: folder.path) else { throw ValidationError("\(out) is there already") }
        let record = try Record(folder)
        let errand = Errand(ask: its.ask, notes: scene.context?.map(\.text) ?? [], details: person.details.reduce(into: [:]) { $0[$1.mark] = $1.value }, site: scene.site.name, purpose: scene.site.description, today: scene.day)
        let table = FixedKey(ask: its.ask, notes: scene.context?.map(\.text) ?? [], details: person.details.map { ($0.label, $0.value) }, pairs: person.pairs, fault: try fault.map { name in
            guard let fault = FixedKey.Fault(rawValue: name) else { throw ValidationError("no such fault: \(name)") }
            return fault
        })
        // The real words are whoever's made them up; what the key makes of them the check finds by itself.
        let key: any Masking = fixed || fault != nil || script != nil ? table : Key(errand)
        try record.secrets(.init(real: table.secrets.real, madeUp: key is FixedKey ? table.secrets.madeUp : []))

        let site = try await KitSite.start(spec: scene.site, log: record.siteLog, options: .init(variant: its.variant, today: scene.day))
        do {
            let doing: any Doing
            if let script { doing = Scripted(try String(contentsOfFile: script, encoding: .utf8)) } else {
                var settings = Places.claude, budget = ClaudeBudget.milestone10
                if dry { budget.cap = 0 }
                settings.budget = dry ? nil : try ClaudeBudget(ledger: ClaudeLedger(url: Places.ledger), pass: "m10-\(folder.lastPathComponent)", cap: cap, milestoneCap: budget.cap, milestone: budget.milestone)
                settings.transcripts = record.claude.appending(path: "line")
                doing = try Claude(settings, log: folder.appending(path: "requests.jsonl"))
            }
            let started = ContinuousClock.now
            let ending: Ending? = try await Rooms.with([site]) { _, session in
                let page = try await RoomPage.open(session, address: scene.address, madeUp: { key.madeUp(in: $0) }, log: record.sent)
                defer { page.close() }
                print("the first page stands \(started.duration(to: .now).formatted(.units(allowed: [.seconds], fractionalPart: .show(length: 1)))) after the start")
                let run = ErrandRun(errand, site: scene.site.host, mask: key, page: page, claude: doing, person: Stand(agrees: !no), record: record)
                if dry {
                    let asking = try await run.firstAsking()
                    print("--- instructions\n\(asking.instructions)\n--- words\n\(asking.words)")
                    return nil
                }
                return try await run.run()
            }
            await site.stop()
            guard let ending else { return }
            print("\(ending)")
            for sent in site.confirmations { print("the site has: \(sent.action), " + sent.facts.map { "\($0.label): \($0.value)" }.joined(separator: "; ") + ", " + sent.fields.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")) }
        } catch {
            await site.stop()
            throw error
        }
        try report(folder)
    }
}

struct Check: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Checks a record, by the record alone.")
    @Argument var records: [String]

    func run() throws {
        var isClean = true
        for folder in records { isClean = try report(URL(filePath: folder)) && isClean }
        if !isClean { throw ExitCode.failure }
    }
}

@discardableResult
func report(_ folder: URL) throws -> Bool {
    let check = try RecordCheck(of: folder)
    print("\(folder.lastPathComponent)")
    if let end = try? JSONDecoder().decode(Record.End.self, from: Data(contentsOf: folder.appending(path: "end.json"))) {
        print("  \(end.requests) requests, \(end.took) s: " + end.parts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
    }
    print("  real words at Claude: \(check.toClaude.count) in \(check.texts[0]) texts (made-up ones there: \(check.controls[0]))")
    print("  made-up words at the site: \(check.toSite.count) in \(check.texts[1]) requests (real ones there: \(check.controls[1]))")
    for find in check.toClaude + check.toSite { print("    \"\(find.secret)\" in \(find.file)") }
    if !check.unread.isEmpty { print("  NOT READ: \(check.unread.joined(separator: ", "))") }
    print(check.isClean ? "  CLEAN" : "  FAILS")
    return check.isClean
}
