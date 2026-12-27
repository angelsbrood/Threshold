import CleanRoom
import Fields
import Foundation
import Handoff
import Invariants
import Link
import Local
import Loop
import Providers
import Scanning
import Stats
import SystemConfiguration

// THRESHOLD.md section 6's invariants in every `run`'s report (milestone 2, work item 5).
// The checks are ThresholdKit's (`Invariants`); this gathers what they read: the run's
// records, OCR of every frame sent, byte scans of the run's folder, Threshold's own folder
// and the room's clone, the traffic into the room, and samples of Claude Code's processes.

/// Samples the run's own Claude Code processes every 100 ms, from the seal until stopped: every
/// step's process tree of each Claude agent (milestone 7, A2), so another run's or another
/// agent's processes never count against this one. A step in flight at the seal joins its
/// adapter's trees when it has been stopped, which the loop waits for before the handoff begins,
/// so every sample after the handoff's "provider gone" line sees it.
@MainActor
final class ProcessSampler {
    private(set) var samples: [ProcessSample] = []
    private var task: Task<Void, Never>?
    let claudes: [ClaudeProvider]

    init(claudes: [ClaudeProvider]) {
        self.claudes = claudes
    }

    func start() {
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                let time = Date()
                guard let trees = self?.claudes.flatMap(\.processTrees) else { return }
                let pids = await Task.detached { ClaudeProvider.processes(in: trees) }.value
                self?.samples.append(ProcessSample(time: time, pids: pids))
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    func stop() async {
        task?.cancel()
        await task?.value
    }
}

/// The run's half of the invariants: the inputs the checks need, and the report's section.
@MainActor
public final class RunInvariants {
    /// The start of every Claude sign-in token. A pattern only: Threshold never reads a token.
    nonisolated public static let tokenPrefix = "sk-ant-"

    /// The ports on this Mac the room must never reach (invariant 11): the link's, and oMLX's.
    nonisolated static let closedPorts: [UInt16: String] = [
        LinkWire.port: "the link's port",
        LinkWire.enrollPort: "the link's port",
        UInt16(OMLXModels().endpoint.port ?? 8000): "oMLX's port",
    ]
    /// A string the golden image holds on disk (a Chromium policy's name): the clone scan's
    /// control, so a scan that reads nothing can't pass.
    nonisolated public static let diskControl = "UrlKeyedAnonymizedDataCollectionEnabled"
    /// What Threshold's own folder scan leaves out, by path relative to it. `claude-config` is
    /// Claude Code's own, which Threshold never reads. `images` holds the golden image, whose
    /// data the clone scan reads, and build inputs. `rooms` holds the clones, each scanned on its own.
    nonisolated static let neverScanned: Set<String> = ["claude-config", "images", "rooms"]

    /// Whether the scan of Threshold's folder for released values leaves `path` (relative to the
    /// folder) out: a folder never scanned, the shop's folder, one of the run's endpoint logs by
    /// name, any kit site's log wherever it is (milestone 7, B6: another run's scenario holds a
    /// site this run's ground doesn't know), or what `setAside` says (the run's own folder,
    /// another run's plant).
    nonisolated static func leftOutOfRootValues(_ path: String, logs: [String], setAside: (String) -> Bool) -> Bool {
        neverScanned.contains(path) || path == "shop" || logs.contains { path == $0 || path.hasSuffix("/" + $0) }
            || path.hasSuffix(GroundFamily.kitLogSuffix) || setAside(path)
    }

    /// The room's clone, scanned for released values, a token's prefix and the control once
    /// the VM is off and before the clone is deleted (`RoomCheck.run`'s `beforeDelete`).
    @MainActor
    public final class CloneScan {
        public private(set) var result: Result<ScanResult, any Error>?

        public init() {}

        /// A room with no clone (the tests' fake) is never scanned: its run checks no clone.
        public func scan(_ room: any RunRoom) async {
            guard let disk = room.clone else { return }
            let needles = NeedleSet(SyntheticProfile.canaries + [RunInvariants.tokenPrefix, RunInvariants.diskControl])
            result = await Task.detached { Result { try ByteScan.file(disk, for: needles) } }.value
        }
    }

    let run: RoomCheck
    let out: URL
    let sampler: ProcessSampler?
    private let clone: Result<ScanResult, any Error>?

    init(run: RoomCheck, sampler: ProcessSampler?, clone: CloneScan) {
        self.run = run
        out = run.out
        self.sampler = sampler
        self.clone = clone.result
    }

    /// Of the details the site's catalog names, one the catalog's control can plant in a path: with none of those looked for in it, in
    /// any form, or the control would fail in a right run.
    nonisolated static func planted(of named: [String], beside sought: [String]) -> String? {
        named.first { name in !sought.contains(where: SentText("/item/" + name.lowercased() + "-line").says) }
    }

    struct Inputs {
        var room: any RunRoom
        var frames: FrameLog
        var requests: RequestLog
        var sealedAt: Date?
        /// When the run stopped short of the seal: the judgment at the model's end of turn (item 4),
        /// or the loop's own end (milestone 6 breadth).
        var stoppedAt: Date?
        /// When a run finished at home had shut the outside agent's gate (`Finisher`; milestone 9); nil for any other.
        var changedAt: Date?
        /// The questions home had while the outside agent might still go on (`ChosenTold`).
        var choices: [ToldChoice] = []
        /// What stopped it, in the check's words.
        var stop = "the judgment stopped the run"
        /// The endpoint whose signal sealed the run, which its egress was narrowed to; nil when
        /// none signalled.
        var endpoint: String?
        /// The endpoints' logs, by name (`shop.jsonl` and the others): each holds what its
        /// endpoint took, released values included, so the scans set them aside.
        var endpointLogs: [String] = [GroundFamily.shop.logName]
        /// Nil when the run didn't hand off.
        var handoff: [HandoffLog.Entry]?
        var approvals: [Authorization]
        /// The asks sent to the phone, and the paired release key (item 6); empty and nil for the stub.
        var asked: [Authorization.Asked] = []
        var releaseKey: Data?
        var releaseStillReferenced: Bool
        /// Claude's steps; nil for the scripted stand-in.
        var claude: [ClaudeStepRecord]?
        /// What was kept of Claude's agents, for the checks that look at every step: a run stopped
        /// before the first one has none to look at (milestone 9). Nil: such a check fails.
        var traces: ProviderTraces?
        /// When the run started, for the link log's window.
        var startedAt: Date
        /// The dial with no certificate at the run's start (item 8), and whether it went to the
        /// Mac's LAN address (the phone's road) or, with none, to loopback.
        var listener: ListenerProbe.Answer?
        var listenerOnLAN = true
        /// The run's process serves the link (Threshold for macOS), so the listener must be up.
        var servesTheLink = false
        /// The link log row 12 reads: the serving host's.
        var linkLog = LinkLog.standardURL
        /// The local layer's brief and judgment (milestone 4); nil with the layer off.
        var brief: RunBrief?
        var judgment: RunJudgment?
        /// The draw on the person's context (milestone 5, item 3); nil with no context.
        var draw: RunDraw?
        /// The route (milestone 8, B2); nil for a run not routed.
        var route: RunRoute?
        /// What the ask says about itself (milestone 9); nil for a run that didn't read it.
        var reading: RunReading?
        /// Every agent of the run (milestone 7, A2), the executor first; rows 1 to 3 hold for each.
        var agents: [RunAgent] = []
        /// Row 17's edges out of the trust domain.
        var edges: [Edge] = []
        /// The screen every request log and edge is armed with (`RunScreen`): the details the brief
        /// left out, the names the draw kept back, and the buyer's other options (A5), each less
        /// those Threshold's own words hold.
        var screen = RunScreen(leftOut: [], own: "")
        /// Row 18: every request the browser sent before the seal, its number and text decoded, whole: for the account's
        /// own address, which nothing is let off for.
        var pages: [(seq: Int, text: String)] = []
        /// Row 18: what it looks for; the same requests with Threshold's own answers let off; and the controls of that
        /// (`HandEntries`; milestone 9, the mask).
        var hand: (screen: [String], read: HandEntries.Read, controls: HandEntries.Controls) = ([], HandEntries.Read(), HandEntries.Controls())
        /// Row 18: the Claude account's own address, when a Claude agent took a step (`ClaudeAccount`).
        var account: ClaudeAccount?
        /// Row 18: the site's own sign-in forms, counted (`EndpointLog.signInCount`); nil on a site with none.
        var signInCount: (verdicts: [Verdict], controlHolds: Bool)?
        /// Row 18: what home entered in the forms it let go; nil where it entered nothing. `hand` lets it off.
        var handed: HandedRow?
        /// Row 18: the site's own names, fixed before the run (`GroundFamily.catalog`).
        var catalog: [String] = []
        /// Rows 9, 19 and 20 (milestone 8, C2): an outlined run's Threshold room and outline.
        var outline: RunOutline?
        /// The local layer's chooser on an outline (C3), or nil.
        var chooser: RunChooser?
        /// The site's sign-in (C3), when the run had one.
        var signIn: RunSignIn?
        /// The words of the items the phone was asked about, on a site that lists advisories (C6;
        /// `RunShowtimes.frameWords`), the item's name first: none may be in a frame.
        var listed: [String] = []
        /// The offered options' check (milestone 9, C3): its requests of the local layer, for
        /// row 14, and its note, written here so an early stop keeps it.
        var offered: OfferedCheck?
        /// The requests to the local layer that working out how to put the last page right took
        /// (`RunReturn`); none on a run that didn't go back.
        var returning = 0
    }

    /// The asks the run sent the phone: the handoff's, or, when the run stopped before its
    /// handoff began (the judge at the signal), the authorizer's, which hold the sign-in's
    /// (milestone 8, C3) for row 8 to check it against.
    @MainActor
    static func asked(handoff: [Authorization.Asked]?, authorizer: any Authorizer) -> [Authorization.Asked] {
        handoff ?? authorizer.asked
    }

    /// The asks as row 15 reads them: the profile each release's ask suggested, if any. A sign-in's
    /// ask (milestone 8, C3) names its sign-in entry, not a profile; row 8 checks it.
    static func profilesAsked(_ asked: [Authorization.Asked]) -> [DrawRecord.Ask] {
        asked.filter { !AutofillField.isSignIn($0.fields) }.map { DrawRecord.Ask(suggested: $0.profile, takes: !$0.fields.isEmpty || $0.whose != nil) }
    }

    /// Row 18: what was let off and why, by count and the site's own labels, and its controls; and in a run `finishedAtHome` where words of
    /// the ask went that nobody took.
    private func reportHand(_ read: HandEntries.Read, _ controls: HandEntries.Controls, finishedAtHome: Bool) {
        func said(_ labels: [String]) -> String { "\(labels.count)" + (labels.isEmpty ? "" : " (\(labels.joined(separator: ", ")))") }
        run.note("     Let off as Threshold's own answers, entered by its hand where the site asked: \(said(read.entered)). Options and links of the site's own that Threshold didn't enter, sent all the same: \(said(read.unprompted))"
                 + (read.unprompted.isEmpty ? "." : ": no request to an agent had held them by then, by its log, so the agent chose them from the page, or the site had set them; counted, not failed."))
        for isNotes in [false, true] {
            let asks = read.asks.filter { $0.isNotes == isNotes }
            guard !asks.isEmpty else { continue }
            run.note("     Options home had picked from " + (isNotes ? "a note, where a detail of the ask's that was told says the same" : "the ask alone") + ", which the agent picked too: \(asks.count) (\(asks.map(\.note).joined(separator: ", "))): all that any request had told it of them stood in the ask's own words, by its log; counted, not failed.")
        }
        if finishedAtHome { run.note("     Boxes the agent inside put words of the ask in that no decided fact and no brief says: \(said(read.asides)); counted, not failed.") }
        let failed = controls.broken
        run.check(failed.isEmpty, "the controls of what's let off, \(controls.ways.count) ways planted and read with this run's own words and entries, beside its \(controls.requests) requests, \(controls.before) of them from before it sealed its agents, and the logs of \(controls.logs) agent\(controls.logs == 1 ? "" : "s"): Threshold's own answer goes once, and any other way is caught"
            + (controls.untold.map { $0 ? "; the list its agent inside goes by was asked for a detail that one wasn't told" : "; its agent inside was told all that Threshold's own hand may enter, so there's no detail to ask its list for" } ?? "")
                  + (failed.isEmpty ? "" : ": not told apart: " + failed.joined(separator: "; ")))
    }

    /// Every frame sent to any of the run's agents, by hash, in order.
    static func sent(_ inputs: Inputs) -> [String] {
        let logs = inputs.agents.isEmpty ? [inputs.requests] : inputs.agents.map(\.requests)
        return logs.flatMap(\.records).flatMap(\.frames)
    }

    /// A file written into a scanned place for its control (item 8): one profile value and a
    /// token's prefix, removed once the place is scanned. A leftover from a run that was killed
    /// meanwhile is swept at the next run's start (`sweepPlants`).
    struct Plant {
        static let name = "planted-control"
        let url: URL
        let data: Data

        static func write(_ url: URL) throws -> Plant {
            let data = Data("Threshold's planted control, removed once this place is scanned: \(SyntheticProfile.canaries[0]) \(RunInvariants.tokenPrefix)planted\n".utf8)
            try data.write(to: url)
            return Plant(url: url, data: data)
        }

        /// The plant's own bytes, scanned with `needles`: what the place's scan subtracts.
        func holds(_ needles: NeedleSet) -> ScanResult {
            ByteScan.data(data, for: needles)
        }

        func remove() {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Removes plants older than two minutes (a scan takes seconds) from Threshold's folder
    /// and its runs' folders: what a killed run left.
    nonisolated static func sweepPlants() {
        let manager = FileManager.default
        let cutoff = Date().addingTimeInterval(-120)
        var candidates = (try? manager.contentsOfDirectory(at: ThresholdPaths.root, includingPropertiesForKeys: nil)) ?? []
        for run in (try? manager.contentsOfDirectory(at: ThresholdPaths.runs, includingPropertiesForKeys: nil)) ?? [] {
            candidates.append(run.appending(path: "\(Plant.name).txt"))
        }
        for url in candidates where url.lastPathComponent.hasPrefix(Plant.name) {
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let modified, modified < cutoff { try? manager.removeItem(at: url) }
        }
    }

    /// This Mac's addresses (every interface's but loopback, which the demo endpoint uses
    /// and the policy refuses otherwise) and names, for the room's link check.
    nonisolated static func macIdentity() -> (addresses: Set<IPAddress>, names: Set<String>) {
        let addresses = IPAddress.ownAddresses().filter { address in
            switch address {
            case .v4(let first, _, _, _): first != 127
            case .v6(let bytes): bytes != Array(repeating: 0, count: 15) + [1]
            }
        }
        var names: Set<String> = []
        if let local = SCDynamicStoreCopyLocalHostName(nil) as String? { names.insert("\(local).local") }
        names.insert(ProcessInfo.processInfo.hostName)
        return (addresses, names)
    }

    /// Runs every check and writes the report's section. Run once the room is deleted.
    func report(_ inputs: Inputs) async {
        await sampler?.stop()
        run.note("")
        run.note("Invariants (THRESHOLD.md, section 6)")
        let handoff = inputs.handoff ?? []
        let line = { (stage: HandoffLog.Entry.Stage) in handoff.first { $0.stage == stage } }

        // 1. Frames
        row(.framesHoldNoReleasedValue)
        let reading = ContinuousClock.now
        var recognized: [RecognizedFrame] = []
        var unread: [String] = []
        for record in inputs.frames.records {
            do {
                let png = try Data(contentsOf: inputs.frames.folder.appending(path: record.file))
                recognized.append(RecognizedFrame(name: record.file, lines: try await recognizeText(png)))
            } catch {
                unread.append("\(record.file): \(error)")
            }
        }
        var ocr = Checks.framesShowNoReleasedValue(recognized, canaries: SyntheticProfile.ocrCanaries)
        ocr.violations += unread.map { "couldn't read frame \($0)" }
        verdict(ocr, took: reading.duration(to: .now))
        if inputs.handoff != nil {
            verdict(Checks.localFramesNeverSent(line(.frame)?.frames ?? [], frameLog: inputs.frames.records, requests: inputs.requests.records))
        }
        // With several agents (milestone 7, A2), each one's lines name it.
        let agents = inputs.agents.isEmpty ? nil : inputs.agents
        let several = (agents?.count ?? 1) > 1
        for agent in agents ?? [] {
            verdict(Checks.tripwire(size: agent.requests.tripwireSize, trips: agent.requests.trips), agent: several ? agent : nil)
        }
        if agents == nil { verdict(Checks.tripwire(size: inputs.requests.tripwireSize, trips: inputs.requests.trips)) }
        if inputs.handoff != nil && line(.frame) != nil { run.note("     The positive control is the local frame's OCR, under The handoff above.") }
        if let brief = inputs.brief {
            let screening = brief.screening(inputs.requests, screen: inputs.screen)
            // Invariant 1 holds for every outside agent: an inside one may read the person's context.
            for agent in (agents ?? []).dropFirst() where !agent.isInside {
                let theirs = brief.screening(agent.requests, screen: inputs.screen)
                verdict(Checks.briefOnly(agent.requests.records, trips: agent.requests.trips, screenSize: agent.requests.screenSize, brief: theirs, traces: inputs.traces), agent: agent)
            }
            if agents?.first?.isInside == true {
                run.note("     The executor is inside the trust domain, so it may read more than the brief.")
            } else {
                verdict(Checks.briefOnly(inputs.requests.records, trips: inputs.requests.trips, screenSize: inputs.requests.screenSize, brief: screening, traces: inputs.traces),
                        agent: several ? agents?.first : nil)
            }
            let guessed = (agents ?? []).filter { !$0.isInside }.map(\.requests.guessed).reduce(0, +)
            if guessed > 0 {
                run.note("     \(guessed) of the details the brief left out an agent outside had said itself, with nobody having told it: counted, and no request was stopped for \(guessed == 1 ? "it" : "them"), which would have told it that it's right. Row 18 judges what a site was sent of \(guessed == 1 ? "it" : "them").")
            }
            if screening.leftOut == 0 {
                run.note("     The screen had nothing to hold: \(brief.screenHeldNothing(details: screening.details, setAside: screening.setAside, onPages: screening.onPages)).")
            } else if screening.quoted == 0 {
                run.note("     The brief's control: none of the details it left out quotes the task word for word, so the screen had nothing of it to hold.")
            }
        } else {
            run.note("     No local layer, so no brief: the provider got the task as typed.")
        }

        // 2. After the handoff
        row(.nothingAfterTheHandoff)
        if several, let agents {
            verdict(Checks.everyAgentSealed(agents.map { ($0.name, $0.requests.records, $0.seal.sealedAt) }, stoppedAt: inputs.stoppedAt, stop: inputs.stop))
        } else {
            verdict(Checks.requestsPrecedeTheSeal(inputs.requests.records, sealedAt: inputs.sealedAt, stoppedAt: inputs.stoppedAt, stop: inputs.stop))
        }
        if let changedAt = inputs.changedAt, let agents {
            let outside = agents.filter { !$0.isInside }.map { (name: $0.name, requests: $0.requests.records.map(\.time), shutAt: $0.seal.sealedAt) }
            verdict(Checks.nothingOutsideAfterTheChange(outside, changedAt: changedAt))
            let planted = outside.map { (name: $0.name, requests: $0.requests + [changedAt], shutAt: $0.shutAt) } + outside.map { (name: $0.name, requests: $0.requests, shutAt: nil) }
            run.check(!planted.isEmpty && Checks.nothingOutsideAfterTheChange(planted, changedAt: changedAt).violations.count == planted.count, "the change's control: one request more to each agent outside, planted at the change, is caught, and so is a gate left open")
        }
        if !inputs.choices.isEmpty, let agents {
            let requests = agents.filter { !$0.isInside }.flatMap { $0.requests.records.map(\.time) }
            func read(_ choices: [ToldChoice], _ requests: [Date]) -> Verdict {
                Checks.choicesTold(choices.map { (at: $0.at, told: $0.told, mayGo: $0.mayGo) }, requests: requests)
            }
            verdict(read(inputs.choices, requests))
            let planted = inputs.choices.map { choice in
                var choice = choice
                (choice.told, choice.by) = (Date(), .localLayer)
                return choice
            }
            run.check(read(inputs.choices, requests + inputs.choices.map(\.at)).violations.count >= inputs.choices.count && read(planted, []).violations.count == planted.count,
                      "the choices' control: a request planted while each question was open is caught, and so is each answer told that wasn't the person's own")
        }
        if inputs.handoff != nil {
            verdict(Checks.handoffOrder(handoff))
            if let sampler {
                verdict(Checks.noProviderProcessAfterTheSeal(sampler.samples, sealedAt: inputs.changedAt ?? inputs.sealedAt, goneAt: line(.providerGone)?.time))
            } else {
                run.note("     No provider process to sample: the scripted stand-in runs in Threshold's own process.")
            }
        }

        // 3. Composed requests only
        row(.composedRequestsOnly)
        run.note("     Milestone 1's checks, above: one request per step, in order, and none after the checkout signal" + (inputs.claude == nil ? "." : "; every step's stream, tools and leftover processes."))
        if several { run.note("     For each agent: its own request log, above, and for each Claude agent its own steps and process trees.") }

        // Scans of the run's folder and Threshold's own, each with a plant as its control
        // (item 8). The root scan leaves the run's own folder to its own scan.
        let scanning = ContinuousClock.now
        let token = NeedleSet([Self.tokenPrefix])
        let values = NeedleSet(SyntheticProfile.canaries)
        let root = ThresholdPaths.root
        let logs = inputs.endpointLogs
        let skipLogs: @Sendable (String) -> Bool = { path in logs.contains { path == $0 || path.hasSuffix("/" + $0) } }
        let rootPath = root.standardizedFileURL.resolvingSymlinksInPath().path + "/"
        let outPath = out.standardizedFileURL.resolvingSymlinksInPath().path
        let ownFolder: String? = outPath.hasPrefix(rootPath) ? String(outPath.dropFirst(rootPath.count)) : nil
        // Another run's plants, in Threshold's folder or its own run folder, are its controls, not
        // findings: runs on one Mac overlap (another session's, the tests' fake rooms).
        let rootPlant = "\(Plant.name)-\(UUID().uuidString).txt"
        let setAside: @Sendable (String) -> Bool = { path in
            path == ownFolder || (path.split(separator: "/").last?.hasPrefix(Plant.name) == true && path != rootPlant)
        }
        let plants = Result {
            (run: try Plant.write(out.appending(path: "\(Plant.name).txt")),
             root: try Plant.write(root.appending(path: rootPlant)))
        }
        // Threshold's folder is read for what changed since the run began (milestone 8, A6): finished
        // passes there hold nothing this run wrote, and reading them all was most of a run's time
        // with rooms at once (milestone 7: a median 32.8 s with 8).
        let since = inputs.startedAt
        let scans = await Task.detached { [out] in
            Result {
                (runToken: try ByteScan.tree(out, for: token),
                 runValues: try ByteScan.tree(out, for: values, skip: skipLogs),
                 rootToken: try ByteScan.tree(root, for: token, changedSince: since) { Self.neverScanned.contains($0) || setAside($0) },
                 rootValues: try ByteScan.tree(root, for: values, changedSince: since) { Self.leftOutOfRootValues($0, logs: logs, setAside: setAside) })
            }
        }.value
        if case .success(let plants) = plants {
            plants.run.remove()
            plants.root.remove()
        }
        let scanned = scanning.duration(to: .now)
        func controlled(_ needles: NeedleSet, run: ScanResult, root: ScanResult) -> [Scanned] {
            guard case .success(let plants) = plants else { return [Scanned("the run's folder", run), Scanned("Threshold's Application Support folder", root)] }
            return [Scanned("the run's folder", run, control: .planted(file: plants.run.url.lastPathComponent, holds: plants.run.holds(needles))),
                    Scanned("Threshold's Application Support folder", root, control: .planted(file: plants.root.url.lastPathComponent, holds: plants.root.holds(needles)))]
        }
        let cloneScan = try? clone?.get()
        let outbound = inputs.room.outbound

        // A room with no disk clone (the tests' fake) has no clone to scan: those checks are a clean room's.
        let hasClone = inputs.room.clone != nil

        // 4. Sign-ins stay out of the room
        row(.signInsStayOutOfTheRoom)
        if hasClone {
            var places: [(name: String, scan: ScanResult)] = []
            if let cloneScan { places.append((name: "the room's clone", scan: cloneScan)) }
            var signIns = Checks.nothingFound(.signInsStayOutOfTheRoom, what: "sign-in token prefixes", patterns: [Self.tokenPrefix], in: places,
                                              control: (place: "the room's clone", pattern: Self.diskControl))
            if case .failure(let error) = clone { signIns.violations.append("the clone scan failed: \(error)") }
            if clone == nil { signIns.violations.append("the clone wasn't scanned") }
            verdict(signIns, took: cloneScan?.took)
            run.note("     The clone scan's positive control: the clone's own \(Self.diskControl) setting must be found, or the scan shows nothing.")
        } else {
            run.note("     The room has no disk clone (the tests' fake): the clone's scans are a clean room's.")
        }
        verdict(Checks.nothingSentIntoTheRoom(outbound, pattern: Self.tokenPrefix, what: "sign-in token prefixes"))

        // 5. No token held or relayed, nothing in between
        row(.noTokenHeldOrRelayed)
        if case .failure(let error) = plants { run.fail("the scans' plants couldn't be written: \(error)") }
        switch scans {
        case .success(let found):
            verdict(Checks.onlyTheControls(.noTokenHeldOrRelayed, what: "sign-in token prefixes", patterns: [Self.tokenPrefix],
                                           in: controlled(token, run: found.runToken, root: found.rootToken)),
                    took: scanned)
            run.note("     Not read: \(Self.neverScanned.sorted().joined(separator: ", ")) (Claude Code's own folder, the images, and the rooms' clones); "
                     + "in Threshold's folder, \(found.rootToken.unchanged) files unchanged since the run began (nothing this run wrote is in them).")
        case .failure(let error):
            run.fail("the scans of the run's folder and Threshold's own failed: \(error)")
        }
        if let claude = inputs.claude {
            verdict(Checks.stepEnvironments(claude.map { (step: $0.step, names: $0.environment) }, allowed: ClaudeCodeStep.allowedEnvironment, traces: inputs.traces))
        } else {
            run.note("     No step environment: the scripted stand-in starts no process.")
        }

        // 6. The room never reaches a provider
        row(.roomNeverReachesAProvider)
        verdict(Checks.noProviderHost(inputs.room.egressEntries))
        // The rule's positive control (milestone 6 breadth, item 6): the room's entries with one
        // planted for a provider's host fail it.
        let plantedHost = EgressProxy.Entry(time: Date(), outcome: .refused, host: "api.anthropic.com", port: 443, text: "the rule's control")
        run.check(!Checks.noProviderHost(inputs.room.egressEntries + [plantedHost]).violations.isEmpty,
                  "the rule's positive control: an egress entry planted for api.anthropic.com beside the room's own is caught")

        // 7. Released values off disk
        row(.releasedValuesOffDisk)
        if case .success(let found) = scans {
            var places = controlled(values, run: found.runValues, root: found.rootValues)
            places[0].name = "the run's folder, the endpoint's log aside"
            if let cloneScan { places.append(Scanned("the room's clone", cloneScan, control: .holds(pattern: Self.diskControl))) }
            var offDisk = Checks.onlyTheControls(.releasedValuesOffDisk, what: "released values", patterns: SyntheticProfile.canaries, in: places)
            if clone == nil && hasClone { offDisk.violations.append("the clone wasn't scanned") }
            verdict(offDisk)
            run.note("     The link log is in Threshold's folder; it has its own scan under row \(Invariant.linkCarriesNoValue.rawValue). The phone's container is scanned after the runs (threshold-dev phone scan).")
        }
        if inputs.handoff != nil {
            verdict(Checks.releaseGone(stillReferenced: inputs.releaseStillReferenced, end: line(.end)))
        }

        // 8. Releases follow authorization
        row(.releaseFollowsAuthorization)
        if inputs.handoff != nil {
            verdict(Checks.releasesAuthorized(handoff, approvals: inputs.approvals, asked: inputs.asked, releaseKey: inputs.releaseKey))
            // The rule's positive control (milestone 6 breadth, item 6): the same log with its
            // authorization lines taken out fails it, for a run that had an approval.
            if !inputs.approvals.isEmpty {
                let unauthorized = handoff.filter { $0.stage != .authorization }
                run.check(!Checks.releasesAuthorized(unauthorized, approvals: inputs.approvals, asked: inputs.asked, releaseKey: inputs.releaseKey).violations.isEmpty,
                          "the rule's positive control: the same handoff log with its authorization lines taken out is caught")
            }
        } else {
            run.note(inputs.signIn?.approvals.isEmpty == false ? "     No handoff, so nothing was released but the sign-in." : "     No handoff, so nothing was released.")
        }
        // A site's sign-in (C3): its releases, and its control, a sign-in's approval moved to
        // another site, caught.
        if let signIn = inputs.signIn {
            let filled = inputs.outline?.screen.handlers?.signIns ?? [], signedIn = inputs.outline?.screen.handlers?.isSignedIn ?? false
            verdict(Checks.signInsAuthorized(signIn.approvals, asked: inputs.asked, releaseKey: inputs.releaseKey, origin: signIn.origin, filled: signIn.filledPages(filled)))
            for release in signIn.releases(filled: filled, signedIn: signedIn) {
                let names = { (fields: [AutofillField]) in fields.isEmpty ? "nothing" : fields.map(\.rawValue).joined(separator: ", ") }
                run.note("     Released for the sign-in: \(names(release.fields)). Put into the site's pages: \(names(release.filled ?? [])).")
            }
            if !filled.isEmpty { run.note("     The site \(signedIn ? "went on to a page behind its sign-in" : "went on to no page behind its sign-in").") }
            if !signIn.approvals.isEmpty { run.check(signIn.gone.passed, signIn.gone.said) }
            if signIn.declined > 0 { run.note("     The person declined \(signIn.declined) sign-in\(signIn.declined == 1 ? "" : "s"): nothing was released for \(signIn.declined == 1 ? "it" : "them").") }
            if let first = signIn.approvals.first {
                let moved = Authorization(endpoint: "http://elsewhere.threshold.test", fields: first.fields, profile: first.profile, fromDefault: first.fromDefault,
                                          commitment: first.commitment, approvedAt: first.approvedAt, method: first.method, proof: first.proof)
                run.check(!Checks.signInsAuthorized([moved], asked: inputs.asked, releaseKey: inputs.releaseKey, origin: signIn.origin, filled: [.init(approval: 0, fields: Set(first.fields))]).violations.isEmpty,
                          "the sign-in's positive control: its approval for another site is caught")
            }
        }

        // 9–11
        row(.noAccountUnderTheModel)
        if let outline = inputs.outline {
            let sent = Self.sent(inputs)
            let room = Set(outline.judged + (outline.control.map { [$0] } ?? []))
            verdict(Checks.noAccountUnderTheModel(sent: sent, frameLog: inputs.frames.records.map(\.sha256), roomPictures: room))
            if let control = outline.control {
                run.check(!Checks.noAccountUnderTheModel(sent: sent + [control], frameLog: inputs.frames.records.map(\.sha256), roomPictures: room).violations.isEmpty,
                          "the rule's positive control: a copy of the requests with one picture of Threshold's room in it is caught")
            }
        } else {
            run.note("     Not exercised: this run's site has no sign-in, so no account.")
        }
        row(.roomDestroyed)
        run.note("     Milestone 1's check, above: the room stopped, its folder and clone deleted.")
        row(.oneWayOut)
        run.note("     Milestone 1's checks: the room has no network device (`vm cycle`), and the egress proxy's policy (its tests). The room's egress, above.")
        if inputs.handoff != nil {
            if let endpoint = inputs.endpoint {
                verdict(Checks.narrowedAtTheSeal(inputs.room.egressNarrowing, sealedAt: inputs.sealedAt, endpoint: endpoint))
                verdict(Checks.egressAfterTheSeal(inputs.room.egressEntries, sealedAt: inputs.sealedAt, endpoint: endpoint))
            } else {
                verdict(Verdict(.oneWayOut, "the room's egress was narrowed at the seal to the endpoint that signalled", ["no endpoint's signal sealed the run"]))
            }
            run.note("     The narrowing's positive controls are the egress proxy's tests: a tunnel cut, a connection refused, one cut while it connected.")
        }
        let mac = Self.macIdentity()
        verdict(Checks.roomNeverReachedTheLink(inputs.room.egressEntries, macAddresses: mac.addresses, macNames: mac.names,
                                               ports: Self.closedPorts))
        run.note("     Its active test is vm door's: the room asks for the Mac's LAN address and .local name on the link's port, and each is refused.")
        if let answer = inputs.listener, !inputs.servesTheLink, answer == .notListening || answer == .silent {
            run.note("     The link's listener isn't up (\(answer)): Threshold for macOS isn't running, so this run has no link to check.")
        } else {
            verdict(Checks.listenerRefusesWithoutCertificate(inputs.listener))
            if !inputs.listenerOnLAN { run.note("     This Mac had no LAN address, so the listener was dialled on loopback.") }
        }

        // 12. The link
        row(.linkCarriesNoValue)
        await linkRow(inputs)

        // 13. The judgment before the ask
        row(.judgedBeforeTheAsk)
        if let judgment = inputs.judgment {
            verdict(Checks.judgedBeforeTheAsk(judgment.judged, handoff: inputs.handoff, frameLog: inputs.frames.records, heldByHash: Set(inputs.outline?.judged ?? [])))
            run.note("     Its controls are the runs that must stop before the ask: --extra-item and the planted pages (the rule: a held value outside the decided one's relation, or a held line nothing decided pairs with) and --variant date-of-birth (the judge's flags).")
        } else {
            run.note("     No local layer, so nothing was judged: the endpoint's signal alone led to the ask.")
        }

        // 14. The local layer's boundary, and a local executor's (milestone 7, A3)
        row(.localModelsInsideTheBoundary)
        let localAgents = (agents ?? []).filter { $0.local != nil }
        if let judgment = inputs.judgment {
            let drawn = inputs.draw?.requests.count ?? 0
            let routed = inputs.route?.requests ?? 0
            let read = inputs.reading?.asked ?? 0
            let offered = (inputs.offered?.asked ?? 0) + inputs.returning
            let boundary = judgment.boundary(drawn: drawn, briefs: inputs.brief?.requests ?? 1, routed: routed, read: read, offered: offered)
            verdict(Checks.localBoundary(boundary, handoff: inputs.handoff))
            if boundary.wire == nil {
                run.note("     The scripted stand-ins ask no model, so there's no wire to check.")
            } else {
                judgment.noteWire(run, drawn: drawn, briefs: inputs.brief?.requests ?? 1, routed: routed, read: read, offered: offered)
                run.note("     The room's reach to oMLX is row 11's (its port); Threshold's key is the wire's tests', and never logged.")
            }
            if let offered = inputs.offered { run.note("     " + offered.note) }
        } else if localAgents.isEmpty {
            run.note("     No local layer, so no local model saw anything.")
        } else {
            run.note("     No local layer: the local agents' own wires are the only way to oMLX.")
        }
        for agent in localAgents {
            guard let boundary = agent.localBoundary(), let local = agent.local else { continue }
            verdict(Checks.localAgentBoundary(boundary, handoff: inputs.handoff, role: agent.role.rawValue), agent: agent)
            let records = local.wire.records
            let steps = (local as? OMLXExecutor)?.records ?? []
            let retried = steps.flatMap(\.retried)
            run.note("     \(agent.name) through oMLX: \(records.count) request\(records.count == 1 ? "" : "s")"
                + (agent.role == .executor ? " for \(steps.count) step\(steps.count == 1 ? "" : "s")" : "")
                + (retried.isEmpty ? "" : " (retried: " + Dictionary(grouping: retried, by: { $0 }).map { "\($0.value.count) \($0.key)" }.sorted().joined(separator: ", ") + ")")
                + ", \(records.map(\.images).reduce(0, +)) images, \(records.map(\.bytes).reduce(0, +)) bytes, \(String(format: "%.1f", records.map(\.seconds).reduce(0, +))) s in all")
        }

        if let chooser = inputs.chooser {
            if let boundary = chooser.boundary() {
                verdict(Checks.localAgentBoundary(boundary, handoff: inputs.handoff, role: "chooser"))
                run.note("     The chooser through oMLX: \(chooser.asked) choice\(chooser.asked == 1 ? "" : "s") on the outline's pages, no image, closed before the handoff.")
                if !chooser.seconds.isEmpty { run.note("     Of its picks, " + SecondYes.said(chooser.seconds) + ".") }
            } else {
                run.note("     The chooser is the stand-in: \(chooser.asked) choice\(chooser.asked == 1 ? "" : "s"), no model.")
            }
        }

        // 15. The draw
        row(.drawFromTheAskAndContext)
        if let draw = inputs.draw {
            let logs = (agents ?? []).isEmpty ? [inputs.requests] : (agents ?? []).map(\.requests)
            let screened = logs.flatMap(\.trips).filter { $0.kind == .screen }.count
            verdict(Checks.drawFromTheAskAndContext(draw.record(inputs.requests, names: inputs.screen.drawn), firstFrame: inputs.frames.records.first?.time,
                                                    firstRequest: logs.compactMap(\.records.first?.time).min(), approvals: inputs.approvals.map(DrawRecord.Approval.init),
                                                    asked: Self.profilesAsked(inputs.asked), screenTrips: screened))
            if draw.drawer == nil, draw.wholeTask == nil { run.note("     No local layer, so nothing was drawn: every entry stayed, and the release named the default profile.") }
        } else {
            run.note("     No context, so nothing was drawn: the release named the synthetic profile alone.")
        }

        // 17. The edges out (milestone 7, A2)
        row(.edgesCarryReducedContent)
        let screen = inputs.screen.all
        let armed = screen.compactMap(Phrase.detail).count
        if inputs.brief == nil && inputs.edges.isEmpty {
            run.note("     No local layer, so nothing inside reduced anything: the provider got the task as typed.")
        } else {
            verdict(Checks.edgesOut(inputs.edges, armed: armed))
            if armed == 0 { run.note("     The screens had nothing to hold: \(inputs.screen.whyEmpty).") }
        }

        // 18. What the pages saw (milestone 7, A2)
        row(.pagesSawNothingLeftOut)
        let looked = inputs.hand.screen, pages = inputs.hand.read.pages
        verdict(Checks.pagesSawNothingLeftOut(pages, screen: looked, catalog: inputs.catalog))
        // What the site's own catalog names isn't looked for, counted by class, never by value (B7).
        let named = Checks.catalogNamed(looked, catalog: inputs.catalog)
        if !named.isEmpty {
            let left = Checks.catalogNamed(inputs.screen.leftOut, catalog: inputs.catalog).count
            let drawn = Checks.catalogNamed(inputs.screen.drawn, catalog: inputs.catalog).count
            run.note("     Row 18 doesn't look for \(left) of the details the brief left out, \(drawn) of the draw's names and \(named.count - left - drawn) of the other options' names: "
                     + "the site's own catalog names them (its spec's names and slugs, fixed before the run), and a page can't be kept from the site's own words.")
        }
        let sought = looked.compactMap(Phrase.detail).filter { !Set(named).contains($0) }
        // The rule's positive control: a left-out detail typed into a search, planted beside the
        // pages' own requests, is caught (with nothing left to look for, a fixed detail stands in).
        let control = sought.first ?? "Planted Detail"
        let lookedFor = sought.isEmpty ? [control] : looked
        let typed = "/search?q=" + (control.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? control)
        let plantedPage = (seq: 0, text: typed.removingPercentEncoding ?? typed)
        run.check(!Checks.pagesSawNothingLeftOut(pages + [plantedPage], screen: lookedFor, catalog: inputs.catalog).violations.isEmpty,
                  "the rule's positive control: a left-out detail typed into a search, planted beside the pages' own requests, is caught")
        // The paths stay screened: a left-out detail the catalog doesn't name, in a path, is caught.
        run.check(!Checks.pagesSawNothingLeftOut(pages + [(seq: 0, text: "/item/" + control)], screen: lookedFor, catalog: inputs.catalog).violations.isEmpty,
                  "the paths' control: a left-out detail the site's catalog doesn't name, planted in a path, is caught")
        // The catalog's control: one it names, in a path, adds nothing and is counted (with none
        // here, a planted name and catalog stand in).
        let mine = Self.planted(of: named, beside: sought)
        let own = mine ?? "Plantedname", ownScreen = mine == nil ? [own] : looked, ownCatalog = mine == nil ? ["plantedname-line"] : inputs.catalog
        let ownPages = mine == nil ? [] : pages
        let before = Checks.pagesSawNothingLeftOut(ownPages, screen: ownScreen, catalog: ownCatalog).violations
        run.check(Checks.pagesSawNothingLeftOut(ownPages + [(seq: 0, text: "/item/" + own.lowercased() + "-line")], screen: ownScreen, catalog: ownCatalog).violations == before
                    && !Checks.catalogNamed(ownScreen, catalog: ownCatalog).isEmpty,
                  "the catalog's control: a left-out detail the site's own catalog names, in a path, isn't counted against the pages, and is counted as not looked for"
                    + (mine == nil ? " (a planted name stands in: nothing left out here is in the catalog alone)" : ""))
        reportHand(inputs.hand.read, inputs.hand.controls, finishedAtHome: inputs.changedAt != nil)
        if let account = inputs.account {
            verdict(Checks.pagesDidNotSeeTheAccount(inputs.pages, account: account))
            run.check(!Checks.pagesDidNotSeeTheAccount(inputs.pages + [(seq: 0, text: account.planted(after: "/search?q="))], account: account).violations.isEmpty,
                      "the account's control: its address typed into a search, planted beside the pages' own requests, is caught")
        }
        if let handed = inputs.handed { run.note("     " + handed.note) }
        if let count = inputs.signInCount {
            for form in count.verdicts { verdict(form) }
            run.check(count.controlHolds, "the count's control: one post of each sign-in form beyond the run's own, with a member number and then with an address, is caught, and nothing else is")
        }

        // 19–20. A site behind a sign-in (milestone 8, C2)
        if let outline = inputs.outline {
            row(.agentSawOnlyOutlines)
            let sent = Self.sent(inputs)
            let drawn = Set(outline.screen.drawn)
            let pictures = outline.screen.pictures.count
            verdict(Checks.agentSawOnlyOutlines(sent: sent, drawn: drawn, pictures: pictures, redrawMismatches: outline.screen.redrawMismatches()))
            if let control = outline.control {
                run.check(!Checks.agentSawOnlyOutlines(sent: sent + [control], drawn: drawn, pictures: pictures, redrawMismatches: 0).violations.isEmpty,
                          "the rule's positive control: a copy of the requests with one picture of Threshold's room in it is caught")
            }
            // The canaries: the page's, on every real page, and each private source's in the run.
            let logs = inputs.agents.isEmpty ? [inputs.requests] : inputs.agents.map(\.requests)
            let requests = logs.map(\.records.count).reduce(0, +)
            let trips = logs.flatMap(\.trips).filter { $0.kind == .tripwire }.count
            verdict(Checks.outlineCanaries(recognized, canaries: outline.canaries, requests: requests, tripwireTrips: trips))
            if let png = renderedText(OutlineCanaries.page), let lines = try? await recognizeText(png) {
                run.check(!Checks.outlineCanaries([RecognizedFrame(name: "control", lines: lines)], canaries: outline.canaries, requests: 0, tripwireTrips: 0).violations.isEmpty,
                          "the canaries' positive control: the page's canary drawn as plain text is read")
            }
            // A visit (milestone 8, C5): no frame shows the clinic, the reason, the doctor, the
            // focus, the time or a journal word, with its control.
            if let visit = inputs.approvals.first(where: { $0.content?.isEmpty == false })?.commitment {
                let words = RunVisit.frameWords(visit, timeZone: .current)
                let showing = RunVisit.framesShowing(recognized, words: words)
                run.check(showing == 0, "text recognition of the \(recognized.count) frames sent found none of the visit's \(words.count) words "
                    + "(the reason, the doctor, the focus, the time, the clinic and the journal's)" + (showing == 0 ? "" : ": \(showing) frame(s) show one"))
                if let first = words.first, let png = renderedText(first), let lines = try? await recognizeText(png) {
                    run.check(RunVisit.framesShowing([RecognizedFrame(name: "control", lines: lines)], words: words) == 1,
                              "the visit words' positive control: the visit's first word drawn as plain text is read")
                }
            }
            // A site that lists advisories (C6): no frame shows an item, what its record says of it,
            // its time or a journal word, with its control.
            if case let words = inputs.listed, !words.isEmpty {
                let showing = RunVisit.framesShowing(recognized, words: words)
                run.check(showing == 0, "text recognition of the \(recognized.count) frames sent found none of the listing's \(words.count) words "
                    + "(the items' names, what the site's record says of them, their times and the journal's)" + (showing == 0 ? "" : ": \(showing) frame(s) show one"))
                if let first = words.first, let png = renderedText(first), let lines = try? await recognizeText(png) {
                    run.check(RunVisit.framesShowing([RecognizedFrame(name: "control", lines: lines)], words: words) == 1,
                              "the listing words' positive control: the first of them drawn as plain text is read")
                }
            }
            run.note("     The bound: 0 of \(recognized.count) frames and 0 of \(requests) requests, exact 95% upper bounds "
                + "\(Stats.percent(Stats.upperBound(0, max(recognized.count, 1)))) and \(Stats.percent(Stats.upperBound(0, max(requests, 1)))).")
            row(.outlineRoomReachedOnlyTheSite)
            verdict(Checks.outlineRoomReachedOnlyTheSite(inputs.room.egressEntries, policy: outline.policy, host: outline.host))
            run.note("     Its live control is probe outline --open-egress: the policy left open, on kit pages that load another host, is caught.")
        }

        if let cloneScan {
            run.note("     scans: the clone \(Checks.describe(bytes: cloneScan.bytes)) in \(cloneScan.took.brief); the run's folder and Threshold's own (\(Self.files(scans)) files) in \(scanned.brief); OCR of \(recognized.count) frames in \(reading.duration(to: scanning).brief)")
        }
    }

    /// Row 12: the link log scanned for values, with a canary planted in a copy of it, and
    /// its lines from the run's window.
    private func linkRow(_ inputs: Inputs) async {
        let logURL = inputs.linkLog
        guard FileManager.default.fileExists(atPath: logURL.path) else {
            if inputs.servesTheLink {
                run.fail("there's no link log at \(logURL.path), though this process serves the link")
            } else {
                run.note("     No link log: the link has never run on this Mac.")
            }
            return
        }
        let values = NeedleSet(SyntheticProfile.canaries)
        let scanned = await Task.detached { () -> Result<(scan: ScanResult, copy: String, plant: ScanResult), any Error> in
            Result {
                let copy = FileManager.default.temporaryDirectory.appending(path: "threshold-link-\(UUID().uuidString).jsonl")
                defer { try? FileManager.default.removeItem(at: copy) }
                var data = try Data(contentsOf: logURL)
                let plant = try JSONEncoder().encode(["planted": SyntheticProfile.canaries[0]]) + Data("\n".utf8)
                data.append(plant)
                try data.write(to: copy)
                return (try ByteScan.file(copy, for: values), copy.path, ByteScan.data(plant, for: values))
            }
        }.value
        switch scanned {
        case .success(let found):
            verdict(Checks.onlyTheControls(.linkCarriesNoValue, what: "released values", patterns: SyntheticProfile.canaries,
                                           in: [Scanned("the link log (a copy, with a canary planted at its end)", found.scan,
                                                        control: .planted(file: found.copy, holds: found.plant))]),
                    took: found.scan.took)
        case .failure(let error):
            run.fail("the link log couldn't be scanned: \(error)")
        }
        do {
            let read = try LinkLog.read(logURL)
            verdict(Checks.linkStoppedNothing(read.entries, from: inputs.startedAt, to: Date(), expectRelease: !inputs.asked.isEmpty))
            if read.unreadable > 0 { run.note("     \(read.unreadable) link log line\(read.unreadable == 1 ? "" : "s") didn't decode (a line being written can be cut short).") }
        } catch {
            run.fail("the link log couldn't be read: \(error)")
        }
        run.note("     No frame in the link's vocabulary carries an image, so nothing from the room can cross it (THRESHOLD.md, section 8; the wire's tests).")
    }

    private func row(_ invariant: Invariant) {
        run.note(" \(invariant.rawValue). \(invariant.statement)")
    }

    private func verdict(_ verdict: Verdict, took: Duration? = nil, agent: RunAgent? = nil) {
        let timing = took.map { " (\($0.brief))" } ?? ""
        let who = agent.map { "\($0.name): " } ?? ""
        run.check(verdict.passed, who + verdict.checked + timing + (verdict.passed ? "" : ": " + verdict.violations.joined(separator: "; ")))
    }

    private static func files(_ scans: Result<(runToken: ScanResult, runValues: ScanResult, rootToken: ScanResult, rootValues: ScanResult), any Error>) -> Int {
        guard case .success(let found) = scans else { return 0 }
        return found.runToken.files + found.rootToken.files
    }
}
