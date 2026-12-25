import AppKit
import ArgumentParser
import Fields
import Grants
import Foundation
import Handoff
import Household
import Link
import LinkCA
import Local
import MockKit
import Network
import Orchestrator
import Providers
@preconcurrency import Security

// MARK: - link

struct LinkCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "link",
        abstract: "The link between the Mac and the iPhone: QUIC with mutual TLS pinned to Threshold's CA.",
        discussion: """
            Threshold for macOS serves the link at every launch, on udp/\(LinkWire.port), advertised as \
            \(LinkWire.bonjourType). Its CA's key is in the Secure Enclave and only the app can use it, so these \
            commands serve with a software test CA, and check a listener's refusals from outside.
            """,
        subcommands: [Serve.self, Check.self, Away.self]
    )

    struct Away: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Have Threshold for macOS stop its listener for a while, as if the iPhone had left the home network.",
            discussion: """
                Sets the app's development switch (DevelopmentLinkAway) and sends it a reopen event. The listener \
                and its Bonjour advertisement stop and every session ends, so the phone can't reach the Mac; the \
                desk and its open asks stay. After --seconds the listener starts again. The app must be running.
                """
        )

        @Option(help: "How long the Mac stays out of reach, 1 to 900 seconds.") var seconds: Int = 60

        func run() async throws {
            guard (1...900).contains(seconds) else { throw ValidationError("--seconds must be 1 to 900") }
            guard !NSRunningApplication.runningApplications(withBundleIdentifier: PhoneRun.bundle).isEmpty else {
                throw ValidationError("Threshold for macOS isn't running")
            }
            guard let defaults = UserDefaults(suiteName: PhoneRun.bundle) else { throw ValidationError("Threshold for macOS's settings can't be opened") }
            defaults.set(seconds, forKey: "DevelopmentLinkAway")
            defaults.synchronize()
            try PhoneRun.open()
            print("[link] asked Threshold for macOS to stop its listener for \(seconds) s")
        }
    }

    struct Serve: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Serve the link with a software test CA until Ctrl-C, for the Simulator check.",
            discussion: """
                Advertises "Threshold test …" with the test CA's hash, on a port the system picks. Writes to --out \
                the CA's DER (ca.der), a client's PKCS#12 (client.p12), another CA's client (foreign.p12), the \
                passphrase (\(TestCA.passphrase)), the port (port.txt) and the link log (link.jsonl). \
                The listener admits only client.p12's leaf. scripts/build.sh link-sim runs it.

                With --enroll it also runs the pairing ceremony, advertised as \(LinkWire.enrollBonjourType), and \
                prints a pairing code's payload as the only line on stdout (its other lines go to stderr). The \
                payload holds a live token, so it's never written to a file. After each pairing it admits only \
                the new phone's leaf, as the app does, and prints a fresh payload for the next. \
                scripts/build.sh pair-sim runs it.

                With --ask (and --enroll) it serves a desk too. Once a phone pairs and says hello, the desk \
                runs one task whose checkout asks the phone for the mock shop's ten fields, with the phone's \
                release key as the check, and prints how the ask ended on stderr, as one "ASK" line. \
                scripts/build.sh auth-sim runs it.

                With --grant (and --enroll), the desk instead runs the calendar task once for each phone that pairs \
                and says hello offering its calendar: run --provider scripted's run, with the phone's context, its \
                grant asked over the link, the local layer's stand-ins, and the synthetic calendar's canary for \
                the report's grant rows, ending at the checkout signal. It prints a "GRANT" line with how the run \
                ended, and the report's grant rows. --grant-control paste-canary or misreport runs a row's positive \
                control. --grant-provider claude and --grant-local omlx run the agent and the brief's writer for real, \
                every Claude request in the ledger (--claude-milestone-cap raises the milestone's requests in all, for \
                milestone 6 work). scripts/build.sh grant-sim runs it (milestone 6 grants, item 7).

                With --tasks (and --enroll), the desk runs the paired phone's own tasks as Threshold for macOS runs them \
                (the kit's PhoneTask, milestone 8, B1): one at a time, each card saying when it waits its turn, on \
                --task-arrangement's seats (the leader's L·–·I by default; --task-local scripted makes L the stand-ins), \
                with the phone's context, its Face ID and its grants, and the disclosure ledger in --out. It prints a \
                "TASK" line with how each run ended and its folder. scripts/build.sh task-sim runs it.
                """
        )
        @Flag(help: "Required: this serves a test CA, never the app's.") var test = false
        @Option(help: "Folder for the material and the link log.") var out: String
        @Option(help: "The UDP port; 0 lets the system pick.") var port: UInt16 = 0
        @Flag(help: "Also run the pairing ceremony, and print its payload on stdout.") var enroll = false
        @Flag(help: "With --enroll: ask the paired phone for a release once, and print how it ended.") var ask = false
        @Option(help: "With --ask: the sample each phone that pairs is asked for, in turn, comma-separated: order (the default without --ask-sites), unsure (the order, with nobody's details suggested), booking, message, form, change, signIn or visit; the last again once they run out.")
        var askSamples: String?
        @Flag(help: "With --ask: once the samples have run out, ask the next phone that pairs for each development site's commitment in turn, as the kit walks the site's first ask to its signal, then the probe's bid (milestone 9, C2).")
        var askSites = false
        @Flag(help: "With --enroll: run the calendar task for each phone that pairs, and print how it ended.") var grant = false
        @Flag(help: "With --enroll: send each phone that pairs tonight's showtimes at the kit's cinema as a choice once (milestone 8, C6), and print how it came back.")
        var showtimes = false
        @Option(help: "With --grant: none, paste-canary (the note carries the calendar's canary) or misreport (the card is told another outcome).")
        var grantControl: String = "none"
        @Option(help: "With --grant: the source, calendar (the default) or health (the standing grant's hours, milestone 8).") var grantSource: String = "calendar"
        @Option(help: "With --grant: the provider, scripted (the default) or claude.") var grantProvider: ProviderName = .scripted
        @Option(help: "With --grant: the local layer, scripted (the default) or omlx.") var grantLocal: Run.LocalName = .scripted
        @Option(help: "With --grant-provider claude: the milestone's Claude requests in all, above milestone 5's \(ClaudeBudget.milestoneCap).")
        var claudeMilestoneCap: Int?
        @Flag(help: "With --enroll: run the paired phone's own tasks as Threshold for macOS runs them, and print how each ended.") var tasks = false
        @Option(help: "With --tasks: the seats, as run --arrangement writes them. Default: the leader's, \(Leader.arrangement).")
        var taskArrangement: String = Leader.arrangement
        @Option(help: "With --tasks: what L stands for, omlx (the default) or scripted (the stand-ins).") var taskLocal: String = LocalLayer.Mode.omlx.rawValue
        @Option(help: "With --tasks: route each task to a site of the development book (Eval/scenarios and Eval/originals), or none (milestone 8, B2): off (the shop, the default) or flat, Clef's one choice over each site's own description on oMLX.")
        var taskRoute: String = "off"
        @Option(help: "With --task-route: a folder of site files (scenario JSON) the book also takes, after the development book's own (milestone 9, A3). Repeat for more; a file the book can't take is refused by name in the run's report.")
        var taskBook: [String] = []

        func run() async throws {
            guard test else { throw ValidationError("only --test is served here; Threshold for macOS serves the real link") }
            guard !ask || enroll else { throw ValidationError("--ask needs --enroll: it asks the phone that pairs") }
            guard !grant || (enroll && !ask) else { throw ValidationError("--grant needs --enroll, and not --ask: it runs the phone's calendar task") }
            guard let control = GrantOnce.Control(rawValue: grantControl) else { throw ValidationError("--grant-control is none, paste-canary or misreport") }
            guard let source = GrantSource(rawValue: grantSource) else { throw ValidationError("--grant-source is calendar or health") }
            guard grantProvider == .scripted || grantProvider == .claude else { throw ValidationError("--grant-provider is scripted or claude") }
            guard grantLocal != .off else { throw ValidationError("--grant-local is scripted or omlx: the grant's note goes to the brief's writer") }
            guard claudeMilestoneCap == nil || grantProvider == .claude else { throw ValidationError("--claude-milestone-cap is for --grant-provider claude") }
            guard (claudeMilestoneCap ?? .max) > ClaudeBudget.milestoneCap else { throw ValidationError("--claude-milestone-cap only raises milestone 5's \(ClaudeBudget.milestoneCap)") }
            guard !tasks || (enroll && !ask && !grant) else { throw ValidationError("--tasks needs --enroll, and neither --ask nor --grant: it runs the phone's own tasks") }
            guard !showtimes || (enroll && !ask && !grant && !tasks) else { throw ValidationError("--showtimes needs --enroll, and none of --ask, --grant or --tasks") }
            let showtimes = showtimes
            let arrangement: TaskArrangement?
            do {
                arrangement = tasks ? try TaskArrangement.switches(arrangement: taskArrangement, provider: nil, local: taskLocal) : nil
            } catch {
                throw ValidationError("--task-arrangement \(taskArrangement) with --task-local \(taskLocal): \(error)")
            }
            guard taskRoute == "off" || (tasks && taskRoute == "flat") else {
                throw ValidationError("--task-route is off, or flat with --tasks")
            }
            guard taskBook.isEmpty || taskRoute != "off" else { throw ValidationError("--task-book is the route's: it needs --task-route") }
            let routing = taskRoute == "flat"
                ? RunRoute.Setup(book: SiteBook.development(EvalOptions.repositorySet, adding: taskBook.map { URL(filePath: $0, directoryHint: .isDirectory) }))
                : nil
            let grant = grant ? GrantOnce.Setup(control: control, provider: grantProvider, local: grantLocal, claudeMilestoneCap: claudeMilestoneCap, source: source) : nil
            let out = URL(filePath: out, directoryHint: .isDirectory)
            let port = port
            let enroll = enroll
            let ask = ask
            let names = (askSamples ?? (askSites ? "" : "order")).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            let samples = names.compactMap(AskOnce.sample)
            guard samples.count == names.count, !samples.isEmpty || askSites else {
                throw ValidationError("--ask-samples takes \(AskOnce.samples.map(\.name).joined(separator: ", "))")
            }
            let asks = AskOnce.Asks(samples, sitesAfter: askSites)
            guard !askSites || ask else { throw ValidationError("--ask-sites is --ask's") }
            // The walk runs while the first rounds pair; the every-site round waits for it.
            let sites: Task<[AskOnce.Named], any Error>? = askSites ? Task { try await AskOnce.sites() } : nil
            try await Interrupt.cancelling(tag: "link") { try await serve(out: out, port: port, enroll: enroll, ask: ask, asks: asks, sites: sites, grant: grant, tasks: arrangement,
                                                                             routing: routing, showtimes: showtimes) }
        }
    }

    struct Check: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Check that a listener refuses a client with no certificate and one from another CA.",
            discussion: """
                By default it dials Threshold for macOS's listener on this Mac. Without --material the check's \
                client accepts any listener, since only the app holds its CA; it tests the listener's refusals, \
                not the listener. With --material (link serve --test's folder) it pins that CA, and first opens \
                a session with its client as the control. Exits non-zero if any check fails.
                """
        )
        @Option(help: "The listener's host.") var host = "127.0.0.1"
        @Option(help: "The listener's port.") var port: UInt16 = LinkWire.port
        @Option(help: "link serve --test's folder: pin its CA and run the control.") var material: String?

        func run() async throws {
            let failures = try await check(host: host, port: port, material: material.map { URL(filePath: $0, directoryHint: .isDirectory) })
            if failures > 0 { throw ExitCode.failure }
        }
    }
}

// MARK: - pair

struct PairCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "pair",
        abstract: "Open Threshold for macOS's pairing window.",
        discussion: """
            Opens the app, and opens it again once it runs, so the pairing window opens whether or not an \
            iPhone is paired already (pairing again replaces it). The QR is only in the window.
            """
    )

    func run() async throws {
        let bundle = "moon.Threshold.mac"
        try open(bundle)
        for _ in 0..<40 where NSRunningApplication.runningApplications(withBundleIdentifier: bundle).isEmpty {
            try await Task.sleep(for: .milliseconds(250))
        }
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: bundle).isEmpty else {
            throw ValidationError("Threshold for macOS didn't start; build it with scripts/build.sh mac-app and open it once")
        }
        // A second open is a reopen event, which opens the window on a running app.
        try open(bundle)
        print("[pair] asked Threshold for macOS to open its pairing window")
    }

    private func open(_ bundle: String) throws {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/open")
        process.arguments = ["-b", bundle]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw ValidationError("open -b \(bundle) failed (\(process.terminationStatus))") }
    }
}

private func say(_ line: String) {
    print("[link] \(line)")
}

/// With --enroll, stdout holds only payloads, so the rest goes to stderr.
private func sayOnStderr(_ line: String) {
    FileHandle.standardError.write(Data("[link] \(line)\n".utf8))
}

@MainActor
private func serve(out: URL, port: UInt16, enroll: Bool, ask: Bool, asks: AskOnce.Asks = AskOnce.Asks([AskOnce.order]), sites: Task<[AskOnce.Named], any Error>? = nil, grant: GrantOnce.Setup? = nil,
                   tasks: TaskArrangement? = nil, routing: RunRoute.Setup? = nil, showtimes: Bool = false) async throws {
    let tell: @Sendable (String) -> Void = { line in if enroll { sayOnStderr(line) } else { say(line) } }
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let test = try TestCA()
    let hash = try test.ca.hash
    let client = try test.pkcs12(.client(device: UUID()))
    try test.ca.der.write(to: out.appending(path: "ca.der"))
    try client.write(to: out.appending(path: "client.p12"))
    try TestCA().pkcs12(.client(device: UUID())).write(to: out.appending(path: "foreign.p12"))
    guard let clientLeaf = LinkIdentity.leafDER(of: try LinkIdentity.identity(pkcs12: client, passphrase: TestCA.passphrase)) else {
        throw ValidationError("the test client has no leaf")
    }
    let log = LinkLog(url: out.appending(path: "link.jsonl"))
    let server = try test.identity(.server)
    // With --ask, --grant or --showtimes, a desk: each hello's fields go to `greeted`, and the phone's own tasks are refused.
    // With --tasks, the phone's own tasks run as the Mac app runs them, with the phone paired last.
    let greeted = AsyncStream<[AutofillField]>.makeStream()
    let pairedLast = TaskSim.Paired()
    let desk: LinkDesk?
    if let tasks {
        try await TaskSim.prepare(out: out, routing: routing, tell: tell)
        desk = LinkDesk(notify: { _ in }, runner: { run in
            await TaskSim.run(run, arrangement: tasks, releaseKey: pairedLast.releaseKey, out: out, tell: tell)
        })
    } else {
        desk = ask || grant != nil || showtimes ? LinkDesk(notify: { notice in
            if case .greeted(let fields, _) = notice { greeted.continuation.yield(fields) }
        }, runner: { run in
            await run.update(.refused, detail: "the test host runs only its own task")
        }) : nil
    }
    let host = LinkHost(identity: server, clientAnchors: [try test.ca.secCertificate()], caHash: hash,
                        admitted: [LinkWire.fingerprint(clientLeaf)], log: log, desk: desk)
    let name = LinkWire.serviceName(caHash: hash, prefix: "Threshold test")
    let bound = try await host.start(port: port, prohibitTunnels: true, advertise: .init(name: name))
    defer { host.stop() }

    var ceremony: LinkPairingHost?
    var enrollPort: UInt16 = 0
    let tokens = PairingTokens()
    let paired = AsyncStream<PairedDevice>.makeStream()
    if enroll {
        let ca = test.ca
        let pairing = LinkPairingHost(
            identity: server, ca: try ca.secCertificate(), tokens: tokens, log: log,
            issue: { try ca.grant(device: $0.id, publicKeyX963: $0.devicePub) },
            commit: { device in
                host.admit(only: [device.leaf])
                paired.continuation.yield(device)
            },
            events: { _ in })
        enrollPort = try await pairing.start(port: 0, advertise: name)
        ceremony = pairing
        tell("the ceremony on udp/\(enrollPort), advertised as \(LinkWire.enrollBonjourType)")
    }
    defer { ceremony?.stop() }
    // Written last: a script waiting for it knows the rest is there.
    try "\(bound)\n".write(to: out.appending(path: "port.txt"), atomically: true, encoding: .utf8)
    tell("serving on udp/\(bound) as \"\(name)\"; material and link.jsonl in \(out.path)")

    /// A fresh token's payload, as the only line on stdout.
    func printPayload() {
        guard ceremony != nil else { return }
        let (token, _) = tokens.mint()
        let addresses = Roads.current(port: enrollPort).map(\.host)
        let payload = PairingPayload(name: name, addrs: addresses, port: enrollPort, sport: bound, ca: hash, token: token)
        print(String(decoding: payload.encoded(), as: UTF8.self))
        fflush(stdout)
        tell("a pairing code is live for \(Int(PairingTokens.lifetime / 60)) minutes, with \(addresses.count) address(es)")
    }
    printPayload()
    // With --ask, each phone that pairs is asked once, after its first hello with fields.
    let asking = AskOnce.Pending()
    let watching = Task {
        for await device in paired.stream {
            tell("paired \"\(device.name)\"; from now on the listener admits only its leaf")
            printPayload()
            asking.device = device
            pairedLast.keep(device)
        }
    }
    defer { watching.cancel() }
    let greeting = Task {
        guard let desk else { return }
        for await fields in greeted.stream where !fields.isEmpty {
            // The hello can come just before the pairing's commit is seen here.
            for _ in 0..<20 where asking.device == nil {
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard let device = asking.device else { continue }
            asking.device = nil
            if showtimes {
                tell("the phone's vault answers \(fields.count) field(s); sending tonight's showtimes once")
                Task { await desk.perform(ShowtimesOnce.task) { run in await ShowtimesOnce.run(run, tell: tell) } }
                continue
            }
            if let grant {
                tell("the phone's vault answers \(fields.count) field(s); running the calendar task once")
                Task {
                    await desk.perform(GrantOnce.task) { run in
                        await GrantOnce.run(run, releaseKey: device.releasePub, setup: grant, out: out, tell: tell)
                    }
                }
                continue
            }
            let next = asks.next()
            if next == nil, let sites {
                // Every development site's commitment on one phone, in turn (milestone 9, C2).
                tell("the phone's vault answers \(fields.count) field(s); asking it for every site's commitment in turn")
                Task {
                    let walked: [AskOnce.Named]
                    do {
                        walked = try await sites.value
                    } catch {
                        tell("SITES not asked: the walk failed: \(error)")
                        return
                    }
                    tell("SITES \(walked.count) commitment(s) to ask for: each development site's first that reaches its signal, then the probe's bid")
                    for (index, site) in walked.enumerated() {
                        tell("asking for \(site.name) (\(index + 1) of \(walked.count))")
                        await desk.perform(AskOnce.siteTask) { run in
                            await AskOnce.ask(run, releaseKey: device.releasePub, sample: site.sample, name: site.name, tell: tell)
                        }
                    }
                    tell("SITES done: asked for \(walked.count)")
                }
                continue
            }
            let asked = next ?? AskOnce.order
            tell("the phone's vault answers \(fields.count) field(s); asking it once")
            Task {
                tell("asking for the \(asked.name)")
                await desk.perform(AskOnce.task) { run in
                    await AskOnce.ask(run, releaseKey: device.releasePub, sample: asked.sample, name: asked.name, tell: tell)
                }
            }
        }
    }
    defer { greeting.cancel() }

    var seen = 0
    while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(250))
        let entries = log.entries
        for entry in entries.dropFirst(seen) where entry.event != .frame {
            tell("session \(entry.session): \(entry.event.rawValue)\(entry.code.map { " (\($0))" } ?? "")")
        }
        seen = entries.count
    }
    tell("stopped")
}

/// `link serve --test --enroll --showtimes`'s one task (milestone 8, C6): tonight's showings at
/// the kit's cinema go to the phone as a choice (frames 72–73), each row from the cinema's own
/// records, and the pick comes back alone. Its lines name counts and the row's place, never a
/// film, a time or a mark: the phone's marks never reach the Mac.
@MainActor
enum ShowtimesOnce {
    /// The cinema's ask from the phone, as the card shows it.
    static let task = "My wife and I want to see a movie tonight."

    static func run(_ run: LinkDesk.Run, tell: @escaping @Sendable (String) -> Void) async {
        await run.update(.working, provider: "test host")
        do {
            struct File: Decodable { var site: KitSpec }
            let file = EvalOptions.repositorySet.appending(path: "outlined/ostlemere-cinemas.json")
            let spec = try JSONDecoder().decode(File.self, from: Data(contentsOf: file)).site
            let rows = SiteRows.rows(spec, calendar: KitCalendar(today: Date(), timeZone: .current))
            tell("sending \(rows.count) showtimes across \(Set(spec.items.compactMap(\.group)).count) sites, \(rows.filter { !$0.advisories.isEmpty }.count) with the cinema's typed advisories")
            let reply = try await run.choose(rows)
            guard let pick = reply.pick, let index = reply.ask.options.firstIndex(where: { $0.id == pick }) else {
                tell("CHOICE no pick (\(reply.dropped) dropped on the phone)")
                await run.update(.refused, detail: "no showing picked")
                return
            }
            tell("CHOICE picked: row \(index + 1) of \(reply.ask.options.count), \(reply.dropped) dropped; the answer decoded as the pick alone (its frame admits request, pick and dropped only)")
            await run.update(.completed, result: "a showing picked")
        } catch {
            tell("CHOICE failed: \(error)")
            await run.update(.failed, detail: "\(error)")
        }
    }
}

/// `link serve --test --enroll --ask`'s one task, as a run with the iPhone goes (milestone 5,
/// item 2): it reads the context, asks a question (which profile, and the first entry marked
/// to ask first), puts the draw on the card, and its checkout asks for the mock shop's ten
/// fields from the profile answered, the default filling the rest. The release must pass
/// `PhoneAuthorizer`'s check against the paired release key. Each line it tells names counts
/// and fields, never a value, an entry or a label.
@MainActor
enum AskOnce {
    /// The phone paired last, until it's asked.
    final class Pending {
        var device: PairedDevice?
    }

    /// Its words name no item, size or total, so `auth-sim`'s read of the sheet finds the order
    /// only where the sheet shows it.
    static let task = "Buy three t-shirts, one white in M and two black in L"
    nonisolated static let endpoint = "http://shop.threshold.test"
    nonisolated static let fields: [AutofillField] = [.ccCSC, .ccExp, .ccName, .ccNumber, .country, .email, .name, .postalCode, .streetAddress, .tel]
    /// One ask (milestone 8, B3): where it goes, the fields its site asks for, and what it commits
    /// to, as its site's signal would name it.
    struct Sample: Sendable {
        var endpoint: String
        var fields: [AutofillField]
        /// What it commits to; a visit's also has the phone make the note and summary
        /// (milestone 8, C5; `Commitment.made` since milestone 9, A1).
        var commitment: Commitment
        /// The places in it marked as chosen for the person (milestone 9, C3).
        var undecided: [Int] = []
        /// The places marked as from a note of the person's (B2 and C3).
        var noted: [Int] = []
        /// Whether the ask suggests the default profile's details, or leaves whose to the person
        /// (milestone 9).
        var suggests = true
    }

    /// A commitment asked for by name: one of `samples`, a development ask's id, or the probe's bid.
    struct Named: Sendable {
        var name: String
        var sample: Sample
    }

    /// The every-site round's task (milestone 9, C2): its words name no site or kind.
    static let siteTask = "Ask for the site's commitment"
    /// The probe's bid as a phone's task (task-sim's every-site run, C2): the test host asks for
    /// it, word for word these.
    static let bidTask = "Place a bid on the walnut writing desk at Quillmoor Auctions"

    /// Each development site's first ask that reaches its signal, its commitment as the kit path
    /// makes it and the fields its form asks for, then the probe's bid: nothing on the phone knows
    /// any of them (milestone 9, C2). Each is asked as if nothing had been decided, so its sheet
    /// marks whatever its record left to choose (C3).
    static func sites() async throws -> [Named] {
        let sites = try await DevelopmentCommitments.all(firstPerSite: true).map { item in
            Named(name: item.name, sample: Sample(endpoint: "http://\(item.site.host)", fields: item.site.fields.compactMap(AutofillField.init(rawValue:)),
                                                  commitment: item.commitment, undecided: item.undecided))
        }
        return sites + [Named(name: "the probe's bid", sample: bid)]
    }

    /// The probe's bid (milestone 9, P2): a commitment of facts alone, from an auction no code on
    /// the phone or the Mac names.
    nonisolated static var bid: Sample {
        let closes = Calendar.current.date(byAdding: .day, value: 2, to: Calendar.current.startOfDay(for: Date()))!.addingTimeInterval(18 * 3600)
        return Sample(endpoint: "http://quillmoor-auctions.threshold.test", fields: [.email, .name],
                      commitment: Commitment(site: "Quillmoor Auctions", action: "Place bid", facts: [
                          Fact("Lot", .text("Walnut writing desk"), origin: .chosen),
                          Fact("Lot number", .reference("14"), origin: .site),
                          Fact("Maximum bid", .money(Money(minorUnits: 6000, currency: "USD")), origin: .entered),
                          Fact("Bidding closes", .time(closes, zone: TimeZone.current.identifier), origin: .site),
                      ]))
    }

    /// The samples `--ask-samples` names (milestone 8, B3; facts since milestone 9, A5): each is
    /// what one site's signal would hold, for a phone's sheet to show and sign.
    nonisolated static var samples: [Named] {
        [order, unsure, booking, message, form, change, signIn, visit]
    }

    nonisolated static func sample(_ name: String) -> Named? {
        samples.first { $0.name == name }
    }

    /// Tomorrow at `hour`:`minute`, for `minutes`, in UTC's words, as a part's time had it.
    private nonisolated static func tomorrow(_ hour: Int, _ minute: Int, minutes: Int) -> Fact.Value {
        let start = Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date().addingTimeInterval(86_400))!
        return .window(from: start, to: start.addingTimeInterval(Double(minutes) * 60), zone: "UTC")
    }

    /// Milestone 6's order, as the shop's signal would name it: two lines of the catalog's, each
    /// size under the shop's label for it (milestone 8, B4), so the sheet shows more than one, and
    /// the checkout's total. The first line's size is one a note of the person's decided.
    nonisolated static var order: Named {
        let price = Fact.Value.money(Money(minorUnits: 1800, currency: "USD"))
        return Named(name: "order", sample: Sample(endpoint: endpoint, fields: fields, commitment: Commitment(facts: [
            Fact("Item", .text("Plain white t-shirt"), origin: .chosen, group: 1),
            Fact(DemoShop.sizeLabel, .option("M"), origin: .chosen, group: 1),
            Fact("Quantity", .count(1), origin: .chosen, group: 1),
            Fact("Price each", price, origin: .site, group: 1),
            Fact("Item", .text("Plain black t-shirt"), origin: .chosen, group: 2),
            Fact(DemoShop.sizeLabel, .option("L"), origin: .chosen, group: 2),
            Fact("Quantity", .count(2), origin: .chosen, group: 2),
            Fact("Price each", price, origin: .site, group: 2),
            Fact("Total", .money(Money(minorUnits: 5400, currency: "USD")), origin: .site),
        ]), noted: [1]))
    }

    /// The order's ask as where the draw isn't sure whose details to use: none is chosen, and the
    /// person picks.
    nonisolated static var unsure: Named {
        var named = order
        named.name = "unsure"
        named.sample.suggests = false
        return named
    }

    nonisolated static var booking: Named {
        Named(name: "booking", sample: Sample(endpoint: "http://book.threshold.test", fields: [.email, .name, .tel], commitment: Commitment(facts: [
            Fact("Service", .text("Gentle back massage"), origin: .chosen, group: 1),
            Fact("When", tomorrow(17, 30, minutes: 60), origin: .chosen),
            Fact("Where", .party("Linden Clinic"), origin: .site),
        ]), undecided: [1], noted: [2]))
    }

    nonisolated static var message: Named {
        Named(name: "message", sample: Sample(endpoint: "http://talk.threshold.test", fields: [], commitment: Commitment(facts: [
            Fact("To", .party("Nell"), origin: .chosen),
            Fact("Text", .text("Your parcel is on our doorstep."), origin: .entered),
        ])))
    }

    nonisolated static var form: Named {
        Named(name: "form", sample: Sample(endpoint: "http://marrowby-bus-pass.threshold.test", fields: [.email, .name, .postalCode, .streetAddress, .tel],
                                           commitment: Commitment(facts: [
            Fact("Form", .text("Bus pass application"), origin: .site),
            Fact("Pass type", .text("Monthly"), origin: .entered),
        ])))
    }

    nonisolated static var change: Named {
        Named(name: "change", sample: Sample(endpoint: "http://coastline-rail-changes.threshold.test", fields: [.email, .name], commitment: Commitment(facts: [
            Fact("Booking", .text("Train booking"), origin: .site),
            Fact("Reference", .reference("FR-7310"), origin: .site),
            Fact("Change", .text("Cancel"), origin: .chosen),
        ])))
    }

    /// The clinic's sign-in (milestone 8, C3): the sign-ins compartment's entry for the site, its
    /// two fields, and what Threshold chooses there, as DESIGN-Outline 8.1 says.
    nonisolated static var signIn: Named {
        Named(name: "signIn", sample: Sample(endpoint: "http://ferrowyn.threshold.test", fields: [.currentPassword, .username], commitment: Commitment(facts: [
            Fact("Site", .party("Ferrowyn Clinic"), origin: .site),
            Fact("On this task", .text("a reason, a doctor and a time"), origin: .site),
        ])))
    }

    /// The clinic's visit (milestone 8, C5; DESIGN-Outline 8.2): its reason, the doctor with their
    /// focus, the time and the clinic, filled with a phone number, and the note and headache
    /// summary the phone makes from its journal.
    nonisolated static var visit: Named {
        Named(name: "visit", sample: Sample(endpoint: "http://ferrowyn.threshold.test", fields: [.tel], commitment: Commitment(facts: [
            Fact("Reason", .text("New concern or symptom"), origin: .chosen, group: 1),
            Fact("Detail", .text("30 minutes"), origin: .chosen, group: 1),
            Fact("With", .text("Dr. Ada Quillfeather"), origin: .site),
            Fact("Focus", .text("Headaches and migraine"), origin: .site),
            Fact("When", tomorrow(10, 0, minutes: 30), origin: .chosen),
            Fact("Where", .party("Ferrowyn Clinic"), origin: .site),
        ], made: [.init("Note", .note), .init("Summary", .summary)])))
    }

    /// What `--ask-samples` names, in order: each phone that pairs is asked the next one, the last
    /// again once they run out, or with `sitesAfter`, every site's (nil).
    final class Asks: @unchecked Sendable {
        private let lock = NSLock()
        private var left: [Named]
        private var last: Named
        private let sitesAfter: Bool

        init(_ samples: [Named], sitesAfter: Bool = false) {
            left = samples
            last = samples.last ?? AskOnce.order
            self.sitesAfter = sitesAfter
        }

        func next() -> Named? {
            lock.withLock {
                guard !left.isEmpty else { return sitesAfter ? nil : last }
                last = left.removeFirst()
                return last
            }
        }
    }

    /// Asks for `sample`'s release: the context and its question first, then the ask, and
    /// prints how it ended, `name` for what it asked about. A release's card keeps what was
    /// approved (its footprint), for the phone's words on it (milestone 9, C2). Whether it was
    /// released and checked.
    @discardableResult
    static func ask(_ run: LinkDesk.Run, releaseKey: Data, sample: Sample, name: String, tell: @Sendable (String) -> Void) async -> Bool {
        await run.update(.working, provider: "test host")
        let context = PhoneContext(run: run)
        let choices: ReleaseChoices
        var signIns: [SignInEntry] = []
        do {
            let compartment = try await context.compartment()
            signIns = compartment.signIns ?? []
            let sensitive = compartment.entries.filter(\.sensitive)
            tell("CONTEXT granted: \(compartment.entries.count) entries (\(sensitive.count) ask first), \(compartment.profiles.count) profile(s), \(compartment.heldBack) held back")
            let question = DrawQuestion(sensitive: sensitive.prefix(1).map(\.id))
            var answer = DrawAnswer()
            if !question.sensitive.isEmpty {
                answer = try await context.ask(question)
                tell("QUESTION answered: \(answer.allowed.count) of \(question.sensitive.count) ask-first entr\(question.sensitive.count == 1 ? "y" : "ies") allowed")
            }
            guard let offered = compartment.choices(suggesting: sample.suggests ? compartment.defaultProfile : nil) else { throw ContextError.malformed("it has no default profile") }
            choices = offered
            await context.show(DrawLine(drawn: answer.allowed, profile: choices.suggested?.profile, stayed: compartment.entries.count - answer.allowed.count,
                                        heldBack: compartment.heldBack))
        } catch {
            await run.update(.failed, detail: "\(error)")
            tell("CONTEXT failed: \(error)")
            tell("ASK not asked: the context came first")
            return false
        }
        let authorizer = PhoneAuthorizer(run: run, releaseKey: releaseKey)
        // As the filler asks: a site filled with nothing (a message's) is asked for the approval alone.
        let isSignIn = AutofillField.isSignIn(sample.fields)
        let whose = isSignIn ? [] : choices.rows(requiring: sample.fields)
        let fields = whose.isEmpty ? sample.fields : whose.first { $0.profile == choices.suggested?.profile }?.fields ?? whose.flatMap(\.fields)
        let request = AuthorizationRequest(endpoint: sample.endpoint, fields: fields, commitment: sample.commitment, approvalOnly: sample.fields.isEmpty, undecided: sample.undecided,
                                           noted: sample.noted, whose: whose)
        if isSignIn {
            // From the granted compartment's sign-ins entry for the site, checked as any release.
            guard let entry = signIns.first(where: { $0.origin == sample.endpoint }) else {
                await run.update(.failed, detail: "the phone's grant names no sign-in for the site")
                tell("ASK not asked: the grant names no sign-in for \(sample.endpoint)")
                return false
            }
            do {
                try authorizer.choose(choices)
                let release = try await authorizer.authorizeSignIn(request, entry: entry.id, site: entry.site, holds: Set(entry.fields))
                defer { release.clear() }
                let authorization = release.authorization
                let read = request.fields.filter { release.signInText($0) != nil }.count
                let proof = authorization.proof.map { _ in "with its proof" } ?? "WITHOUT a proof"
                let signed = authorization.commitment != sample.commitment ? "for ANOTHER \(name)" : "for the \(name) it asked about (\(sample.commitment.facts.count) facts)"
                await run.update(.completed, result: "released and checked")
                tell("ASK released: \(authorization.method), \(authorization.fields.count) field(s), \(authorization.fromDefault.count) from the default, \(proof), verified against the paired release key, \(signed); \(read) readable as a sign-in's, from the entry \(authorization.profile == entry.id ? "named" : "NOT named")")
                return true
            } catch {
                await run.update(.refused, detail: "\(error)")
                tell("ASK no release: \(error)")
            }
            return false
        }
        do {
            try authorizer.choose(choices)
            let (line, released) = try await authorizer.withRelease(request) { release in
                let authorization = release.authorization
                let proof = authorization.proof.map { _ in "with its proof" } ?? "WITHOUT a proof"
                // PhoneAuthorizer took it only if its values are exactly these fields, from the
                // profile the ask suggested or one it offered, with that one's split.
                let whose = authorization.pick == nil ? "from whom the ask suggested" : "from whom the person picked"
                let commitment = sample.commitment
                let signed = authorization.commitment != commitment ? "for ANOTHER \(name)"
                    : "for the \(name) it asked about (\(commitment.facts.count) facts, \(authorization.undecided?.count ?? 0) of them marked as chosen and \(authorization.noted?.count ?? 0) as from a note)"
                // The person's own content (C5), by its name, never its words: the proof covers the names.
                let pieces = request.content.filter { release.content($0).map { !$0.text.isEmpty } ?? false }
                let content = request.content.isEmpty ? "" : "; \(pieces.count) of \(request.content.count) piece(s) of the person's own (\(pieces.map(\.rawValue).joined(separator: ", "))), the signature over what the commitment makes"
                return ("ASK released: \(authorization.method), \(authorization.fields.count) field(s), \(authorization.fromDefault.count) from the default, \(whose), \(proof), verified against the paired release key, \(signed)\(content)",
                        Footprint.Release(authorization))
            }
            await run.update(footprint: Footprint(agents: [], releases: [released], roomErased: true, checksPassed: true))
            await run.update(.completed, result: "released and checked")
            tell(line)
            return true
        } catch {
            await run.update(.refused, detail: "\(error)")
            tell("ASK no release: \(error)")
            return false
        }
    }
}

/// Runs the checks, prints each, and returns how many failed.
private func check(host: String, port: UInt16, material: URL?) async throws -> Int {
    let endpoint = NWEndpoint.hostPort(host: .init(host), port: .init(rawValue: port)!)
    var failures = 0
    func record(_ passed: Bool, _ line: String) {
        if !passed { failures += 1 }
        print("[link] \(passed ? "PASS" : "FAIL") \(line)")
    }

    let pinned: SecCertificate?
    if let material {
        pinned = try LinkIdentity.certificate(der: Data(contentsOf: material.appending(path: "ca.der")))
        let client = try LinkIdentity.identity(pkcs12: Data(contentsOf: material.appending(path: "client.p12")), passphrase: TestCA.passphrase)
        do {
            let session = try await LinkSession.open(endpoint, parameters: parameters(client, pinned: pinned), client: "threshold-dev link check")
            try await session.ping()
            session.close()
            record(true, "the control: the material's client opens a session and gets a Pong (\(session.ack.roads.count) road(s))")
        } catch {
            record(false, "the control: the material's client didn't open a session: \(error)")
        }
    } else {
        pinned = nil
        print("[link] no --material: the check's client accepts any listener, and tests only the listener's refusals")
    }

    let foreign = try TestCA().identity(.client(device: UUID()))
    for (identity, what) in [(nil, "with no certificate"), (foreign, "with another CA's certificate")] as [(SecIdentity?, String)] {
        do {
            let session = try await LinkSession.open(endpoint, parameters: parameters(identity, pinned: pinned), client: "threshold-dev link check", timeout: 5)
            session.close()
            record(false, "a client \(what) was answered with HelloAck")
        } catch let error as LinkSessionError {
            record(false, "a client \(what) got past TLS and was refused in the session: \(error)")
        } catch {
            record(true, "a client \(what) is refused at TLS (\(error))")
        }
    }
    print("[link] \(failures == 0 ? "all checks passed" : "\(failures) checks failed")")
    return failures
}

/// The check's client: pinned to `pinned`, or, with no pin, accepting any listener.
private func parameters(_ identity: SecIdentity?, pinned: SecCertificate?) -> NWParameters {
    if let pinned {
        return LinkTLS.parameters(LinkTLS.clientOptions(identity: identity, serverAnchors: [pinned]))
    }
    let options = NWProtocolQUIC.Options(alpn: [LinkWire.alpn])
    let sec = options.securityProtocolOptions
    if let identity {
        sec_protocol_options_set_challenge_block(sec, { _, complete in complete(sec_identity_create(identity)) }, .global())
    }
    sec_protocol_options_set_verify_block(sec, { _, _, complete in complete(true) }, .global())
    options.idleTimeout = 30_000
    return NWParameters(quic: options)
}
