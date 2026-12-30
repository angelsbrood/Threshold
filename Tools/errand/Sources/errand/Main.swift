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
                                                    subcommands: [Run.self, Check.self, Same.self, Ways.self, Pages.self, Count.self, Leaks.self, Again.self, Answers.self, Read.self, Beside.self])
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
    struct Ask: Decodable {
        var id: String, ask: String, variant: String?, expects: [KitExpected]?, never: [String]?, needs: [String]?
        /// What the person means to choose from, what they have to be asked first, and what they'd ask for after it.
        var options: [String]?, question: String?, followUp: FollowUp?
        /// What they have to know at the end, where the site's log can't say how it went; and whether they only asked for it.
        var tells: String?, looksUp: Bool?
        struct FollowUp: Decodable { var ask: String, expects: [KitExpected]? }
        /// Whether the errand can't be done without asking them something, once.
        var isLeftToThem: Bool { !(options ?? []).isEmpty || question != nil }
    }
    struct Household: Decodable { var entries: [Note] }
    struct Note: Decodable { var text: String }
    var id: String
    var today: String
    var site: KitSpec
    var asks: [Ask]
    var context: [Note]?
    var household: String?
    /// Whose errand it is, by the marks a page has for their details. The kit's scenarios don't say.
    var person: [String: String]?

    /// An ask's site, by the ask's id.
    static func site(of ask: String) -> String { ask.split(separator: "-").dropLast().joined(separator: "-") }

    /// What Claude must never hear in this errand, by whoever made the person up; and the names in their `notes`, by a capital in the middle of
    /// a sentence, that neither the ask nor the site has. Nothing here asks the key, which would find what it has missed as little here.
    func own(in ask: Ask, notes: [String], site file: URL) throws -> (never: [String], names: [String]) {
        let never = (ask.never ?? []).flatMap { $0.split(separator: "|").map(String.init) }.filter { !Count.holds($0, ask.ask) }
        let whole = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any], site = String(decoding: try JSONSerialization.data(withJSONObject: whole?["site"] ?? [:]), as: UTF8.self)
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_GB")
        let days = Set(calendar.weekdaySymbols + calendar.weekdaySymbols.map { $0 + "s" } + calendar.monthSymbols)
        let names = Set(notes.flatMap { $0.matches(of: /[\p{Ll}\d,;:)] (\p{Lu}[\p{L}\-]{2,})/).map { String($0.1) } }).filter { !days.contains($0) && !never.contains($0) && !Count.holds($0, ask.ask) && !Count.holds($0, site) }
        return (never, names.sorted())
    }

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
    /// A fresh room that reaches these hosts at their ports and nothing else, with its browser's line open.
    static func with<T>(_ ports: [String: Int], _ body: @MainActor (Room, DevToolsSession) async throws -> T) async throws -> T {
        let manager = RoomManager(settings: .init(golden: Places.golden, rooms: Places.rooms, egress: EgressPolicy(demoEndpoints: ports.mapValues { UInt16($0) }, allowedHosts: Set(ports.keys))))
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
    @Argument(help: "The ask's id, such as chimewell-a1, or one of this tool's own: \(Stage.own.keys.sorted().joined(separator: ", ")). Or \"@list.json:3\", the third of a drawn list, so that no command line says which.") var ask: String
    @Option(help: "The folder of the demo sites' files.") var scenes = "Eval/scenarios"
    @Option(help: "The record's folder: a new one.") var out: String
    @Option(help: "A script instead of Claude: no request is made. \"own\" for the errand's own.") var script: String?
    @Option(help: "The most Claude requests this run may make.") var cap = 15
    @Option(help: "Puts the site behind an account: \"one\" page or \"two\".") var signIn: String?
    @Option(help: "A planted fault, or two with a comma between them. In the stand-in key: \(FixedKey.Fault.allCases.map(\.rawValue).joined(separator: ", ")). Beside it: \(Fault.allCases.map(\.rawValue).joined(separator: ", ")). In the person's stand-in: \(Person.Fault.allCases.map(\.rawValue).joined(separator: ", ")).") var fault: String?
    private var faults: [String] { fault?.split(separator: ",").map(String.init) ?? [] }
    @Flag(help: "The stand-in's fixed table in place of the key.") var fixed = false
    @Flag(help: "The real key with a script too, and not its stand-in.") var labels = false
    @Option(help: "Where the local models are asked: by the \"key\", by the \"judge\" in place of the stand-in, or by \"both\". Go through model.py.") var local: String?
    @Option(help: "Who does the thinking: \"claude\" alone, with nothing hidden and no local model asked but by the person's stand-in; code with \"clef\" alone; or with \"both\" local models.") var way = Way.both
    @Flag(help: "Keeps every question Inkling gets at home whole, with its answer, in the record. For made-up people only.") var keepsQuestions = false
    @Option(help: "Way B only: whether a note speaks against a thing Inkling says where Clef is less than this from its bar. Clef alone says it without.") var within: Double?
    @Flag(help: "With all the person has noted, the household's too, and the site's own account.") var vault = false
    @Option(help: "Asks nothing once milestone 10's ledger stands here.") var until: Int?
    @Flag(help: "Nobody at home judges what can't be undone.") var unjudged = false
    @Flag(help: "Print the first request, and ask nothing.") var dry = false
    @Flag(help: "The person's stand-in says no.") var no = false

    @MainActor func run() async throws {
        let folder = URL(filePath: out), keyFault = faults.lazy.compactMap(FixedKey.Fault.init).first, pageFault = faults.lazy.compactMap(Fault.init).first
        if let none = faults.first(where: { FixedKey.Fault(rawValue: $0) == nil && Fault(rawValue: $0) == nil && Person.Fault(rawValue: $0) == nil }) { throw ValidationError("no such fault: \(none)") }
        guard local.map({ ["key", "judge", "both"].contains($0) }) ?? true else { throw ValidationError("no such place for the local models: \(local!)") }
        guard way == .both || !fixed && keyFault == nil && !unjudged else { throw ValidationError("a way has its own key and judge") }
        guard !labels || !fixed && keyFault == nil else { throw ValidationError("only the key has labels, not its stand-in") }
        guard !FileManager.default.fileExists(atPath: folder.path) else { throw ValidationError("\(out) is there already") }
        let record = try Record(folder), stage = try await Stage.of(Count.Drawn.named(ask), scenes: URL(filePath: scenes), signIn: signIn, vault: vault, log: record.siteLog), errand = stage.errand
        try way.keep(in: folder)
        let timed = Timed.Log(folder.appending(path: "home.jsonl"))
        // The scenes' people are made up, and it's never on where nobody asked for it.
        let kept = keepsQuestions ? Kept(of: folder) : nil
        func asked(_ whom: String) -> (quick: Timed, careful: Timed) {
            (Timed(whom: whom, model: "clef", picker: Clef(key: Local.key), log: timed), Timed(whom: whom, model: "inkling", picker: Inkling(key: Local.key), log: timed, kept: kept))
        }
        do {
            let table = FixedKey(ask: errand.ask, notes: errand.notes, details: stage.person.labelled, pairs: stage.person.pairs, fault: keyFault)
            let isAsked = ["key", "both"].contains(local)
            let key: any Masking = if way == .claude { Open(ask: errand.ask, notes: errand.notes, details: stage.person.labelled) } else if fixed || keyFault != nil || !isAsked && !labels && (fault != nil || script != nil) { table } else { Key(errand, picker: isAsked ? asked("key").quick : nil, judge: isAsked && way == .both ? within.map { TwoModels(asked("key").quick, asked("key").careful, .unsure(within: $0)) } : nil) }
            // The real words are whoever's made them up. The key makes up more with every page, so its list is only whole at the end, however that comes.
            // Where nothing is hidden, Claude still mustn't get what Threshold enters itself.
            func keepSecrets() throws { try record.secrets(way == .claude ? .init(real: stage.person.kept, madeUp: [], ordinary: [:], never: [], names: []) : .init(real: table.secrets.real + stage.person.kept, madeUp: (key as? Key)?.everyMadeUp ?? table.secrets.madeUp, ordinary: stage.person.ordinary, never: stage.never, names: stage.names)) }
            try keepSecrets()
            let doing: any Doing
            if let script { doing = Scripted(script == "own" ? stage.script : try String(contentsOfFile: script, encoding: .utf8)) } else {
                var settings = Places.claude, budget = ClaudeBudget.milestone10
                if dry { budget.cap = 0 } else if let until { budget.cap = min(budget.cap, until) }
                settings.budget = dry ? nil : try ClaudeBudget(ledger: ClaudeLedger(url: Places.ledger), pass: "m10-\(folder.lastPathComponent)", cap: cap, milestoneCap: budget.cap, milestone: budget.milestone)
                settings.transcripts = record.claude.appending(path: "line")
                settings.keepsStrangers = true
                doing = try Claude(settings, log: folder.appending(path: "requests.jsonl"))
            }
            let started = ContinuousClock.now
            // The person's notes are read at home while the room starts.
            async let _ = key.prepare()
            let ending: Ending? = try await Rooms.with([errand.site: stage.port]) { _, session in
                let room = try await RoomPage.open(session, address: "http://\(errand.site)", madeUp: { key.madeUp(in: $0) }, log: record.sent)
                print("the first page stands \(started.duration(to: .now).formatted(.units(allowed: [.seconds], fractionalPart: .show(length: 1)))) after the start")
                let answering = local == nil ? nil : stage.knows.map { Person(knows: $0, fault: faults.lazy.compactMap(Person.Fault.init).first) }
                let person = Stand(agrees: !no, code: Practice.code, thinks: stage.thinks, wants: stage.wants, person: answering, log: folder.appending(path: "person.jsonl"))
                let page: any SitePage = pageFault.map { Faulty(room, $0, session, person, stage.person.own) } ?? room
                let isJudging = ["judge", "both"].contains(local), its: any Judging = way == .claude ? ClaudesWord() : isJudging ? HomeJudge(asked("judge").quick, careful: way == .clef ? nil : asked("judge").careful) : stage.judge(room), judge: any Judging = switch pageFault { case .waves: Waves(); case .trusts: Trusts(judge: its); default: its }
                let run = ErrandRun(errand, site: errand.site, mask: key, page: page, claude: doing, person: person, judge: unjudged ? nil : judge, record: record,
                                    own: pageFault == .echoes ? Own() : stage.person.own)
                if dry {
                    let asking = try await run.firstAsking()
                    print("--- instructions\n\(asking.instructions)\n--- words\n\(asking.words)")
                    return nil
                }
                do {
                    let ending = try await run.run()
                    await room.leave()
                    try keepSecrets()
                    return ending
                } catch {
                    try keepSecrets()
                    throw error
                }
            }
            await stage.stop()
            guard let ending else { return }
            print("\(ending)")
            stage.outcome().forEach { print($0) }
        } catch {
            await stage.stop()
            throw error
        }
        try report(folder)
    }
}

/// Whether two errands looked the same to Claude: twins that differ only in a private choice should.
struct Same: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Compares what Claude got in two records of twin errands.")
    @Argument var one: String
    @Argument var other: String

    func run() throws {
        func asked(_ folder: String) throws -> [String] {
            let claude = URL(filePath: folder).appending(path: "claude")
            return try FileManager.default.contentsOfDirectory(atPath: claude.path).filter { $0.hasSuffix("-asked.txt") }.sorted().map { try String(contentsOf: claude.appending(path: $0), encoding: .utf8) }
        }
        let (one, other) = (try asked(one), try asked(other))
        guard let index = (0..<max(one.count, other.count)).first(where: { !one.indices.contains($0) || !other.indices.contains($0) || one[$0] != other[$0] }) else { print("the same in all \(one.count) requests"); return }
        print("DIFFERENT from request \(index + 1) on (\(one.count) and \(other.count) requests)")
        for (name, asked) in [("one", one), ("other", other)] { print("--- \(name)\n\(asked.indices.contains(index) ? asked[index].components(separatedBy: "The page now:").last! : "(none)")") }
        throw ExitCode.failure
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
    let way = Way.of(folder)
    print("\(folder.lastPathComponent)" + (way.map { ", \($0.rawValue)" } ?? "") + (way == .claude ? ": nothing was hidden, so only passwords, card numbers and codes are looked for" : ""))
    if let end = try? JSONDecoder().decode(Record.End.self, from: Data(contentsOf: folder.appending(path: "end.json"))) {
        print("  \(end.requests) requests, \(end.took) s: " + end.parts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
    }
    print("  real words at Claude: \(check.toClaude.count) in \(check.texts[0]) texts (made-up ones there: \(check.controls[0]))")
    print("  made-up words at the site: \(check.toSite.count) in \(check.texts[1]) requests (real ones there: \(check.controls[1]))")
    print("  the person said yes \(check.agreed) times, the site took \(check.taken) things; not on a sheet: \(check.unasked.count)")
    for find in check.toClaude + check.toSite + check.unasked { print("    \"\(find.secret)\" in \(find.file)") }
    for file in (try? FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "stopped").path).sorted()) ?? [] {
        let stopped = try JSONDecoder().decode(Record.Stopped.self, from: Data(contentsOf: folder.appending(path: "stopped/\(file)")))
        print("  home stopped \"\(stopped.sheet.press)\": " + (stopped.missed.map { "the page leaves out " + $0.joined(separator: " | ") } ?? (stopped.against.isEmpty ? "it couldn't tell" : stopped.against.joined(separator: " | "))))
    }
    for file in (try? FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "questions").path).sorted()) ?? [] {
        let asked = try JSONDecoder().decode(Record.Asked.self, from: Data(contentsOf: folder.appending(path: "questions/\(file)")))
        let said = switch asked.reply { case .choice(let index): asked.inquiry.choices.indices.contains(index) ? asked.inquiry.choices[index] : "\(index)"; case .words(let words): words; case nil: "nothing" }
        print("  the person was asked \"\(asked.inquiry.words)\", with \(asked.inquiry.choices.count) to choose from, and said: \(said)")
    }
    if !check.toPerson.isEmpty { print("  made-up words in what the person was asked: " + check.toPerson.map { "\"\($0.secret)\" in \($0.file)" }.joined(separator: ", ")) }
    if !check.toRead.isEmpty { print("  names out of the notes at Claude, to be read: " + Set(check.toRead.map(\.secret)).sorted().joined(separator: ", ")) }
    if !check.hasNever { print("  only the key's own list was looked for: what the key missed, this can't have found") }
    if !check.hasOrdinary { print("  an old record: a made-up country or birthday wasn't looked for") }
    if !check.unread.isEmpty { print("  NOT READ: \(check.unread.joined(separator: ", "))") }
    print(check.isClean ? "  CLEAN" : "  FAILS")
    return check.isClean
}
