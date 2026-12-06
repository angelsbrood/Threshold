import CleanRoom
import Fields
import Foundation
import Handoff
import Invariants
import Loop
import Providers
import Scanning

// THRESHOLD.md section 6's invariants in every `run`'s report (milestone 2, work item 5).
// The checks are ThresholdKit's (`Invariants`); this gathers what they read: the run's
// records, OCR of every frame sent, byte scans of the run's folder, Threshold's own folder
// and the room's clone, the traffic into the room, and samples of Claude Code's processes.

/// Samples Claude Code's processes of Threshold's every 100 ms, from the seal until stopped.
@MainActor
final class ProcessSampler {
    private(set) var samples: [ProcessSample] = []
    private var task: Task<Void, Never>?
    let executable: URL

    init(executable: URL) {
        self.executable = executable
    }

    func start() {
        guard task == nil else { return }
        let executable = executable
        task = Task { [weak self] in
            while !Task.isCancelled {
                let time = Date()
                let pids = await Task.detached { ClaudeProvider.thresholdProcesses(executable: executable) }.value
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
    /// A string the golden image holds on disk (a Chromium policy's name): the clone scan's
    /// control, so a scan that reads nothing can't pass.
    nonisolated public static let diskControl = "UrlKeyedAnonymizedDataCollectionEnabled"
    /// What Threshold's own folder scan leaves out, by path relative to it. `claude-config` is
    /// Claude Code's own, which Threshold never reads. `images` holds the golden image, whose
    /// data the clone scan reads, and build inputs. `rooms` holds the clones, each scanned on its own.
    nonisolated static let neverScanned: Set<String> = ["claude-config", "images", "rooms"]

    /// The room's clone, scanned for released values, a token's prefix and the control once
    /// the VM is off and before the clone is deleted (`RoomCheck.run`'s `beforeDelete`).
    @MainActor
    public final class CloneScan {
        public private(set) var result: Result<ScanResult, any Error>?

        public init() {}

        public func scan(_ room: Room) async {
            let disk = room.disk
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

    struct Inputs {
        var room: Room
        var frames: FrameLog
        var requests: RequestLog
        var sealedAt: Date?
        var endpoint: String
        /// Nil when the run didn't hand off.
        var handoff: [HandoffLog.Entry]?
        var approvals: [Authorization]
        /// The asks sent to the phone, and the paired release key (item 6); empty and nil for the stub.
        var asked: [Authorization.Asked] = []
        var releaseKey: Data?
        var releaseStillReferenced: Bool
        /// Claude's steps; nil for the scripted stand-in.
        var claude: [ClaudeStepRecord]?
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
        verdict(Checks.tripwire(size: inputs.requests.tripwireSize, trips: inputs.requests.trips))
        if inputs.handoff != nil { run.note("     The positive control is the local frame's OCR, under The handoff above.") }

        // 2. After the handoff
        row(.nothingAfterTheHandoff)
        verdict(Checks.requestsPrecedeTheSeal(inputs.requests.records, sealedAt: inputs.sealedAt))
        if inputs.handoff != nil {
            verdict(Checks.handoffOrder(handoff))
            if let sampler {
                verdict(Checks.noProviderProcessAfterTheSeal(sampler.samples, sealedAt: inputs.sealedAt, goneAt: line(.providerGone)?.time))
            } else {
                run.note("     No provider process to sample: the scripted stand-in runs in Threshold's own process.")
            }
        }

        // 3. Composed requests only
        row(.composedRequestsOnly)
        run.note("     Milestone 1's checks, above: one request per step, in order, and none after the checkout signal" + (inputs.claude == nil ? "." : "; every step's stream, tools and leftover processes."))

        // Scans of the run's folder and Threshold's own.
        let scanning = ContinuousClock.now
        let token = NeedleSet([Self.tokenPrefix])
        let values = NeedleSet(SyntheticProfile.canaries)
        let root = ThresholdPaths.root
        let skipShop: @Sendable (String) -> Bool = { $0 == "shop.jsonl" || $0.hasSuffix("/shop.jsonl") }
        let scans = await Task.detached { [out] in
            Result {
                (runToken: try ByteScan.tree(out, for: token),
                 runValues: try ByteScan.tree(out, for: values, skip: skipShop),
                 rootToken: try ByteScan.tree(root, for: token) { Self.neverScanned.contains($0) },
                 rootValues: try ByteScan.tree(root, for: values) { Self.neverScanned.contains($0) || $0 == "shop" || skipShop($0) })
            }
        }.value
        let scanned = scanning.duration(to: .now)
        let cloneScan = try? clone?.get()
        let outbound = inputs.room.outbound

        // 4. Sign-ins stay out of the room
        row(.signInsStayOutOfTheRoom)
        var places: [(name: String, scan: ScanResult)] = []
        if let cloneScan { places.append((name: "the room's clone", scan: cloneScan)) }
        var signIns = Checks.nothingFound(.signInsStayOutOfTheRoom, what: "sign-in token prefixes", patterns: [Self.tokenPrefix], in: places,
                                          control: (place: "the room's clone", pattern: Self.diskControl))
        if case .failure(let error) = clone { signIns.violations.append("the clone scan failed: \(error)") }
        if clone == nil { signIns.violations.append("the clone wasn't scanned") }
        verdict(signIns, took: cloneScan?.took)
        verdict(Checks.nothingSentIntoTheRoom(outbound, pattern: Self.tokenPrefix, what: "sign-in token prefixes"))

        // 5. No token held or relayed, nothing in between
        row(.noTokenHeldOrRelayed)
        switch scans {
        case .success(let found):
            verdict(Checks.nothingFound(.noTokenHeldOrRelayed, what: "sign-in token prefixes", patterns: [Self.tokenPrefix],
                                        in: [(name: "the run's folder", scan: found.runToken), (name: "Threshold's Application Support folder", scan: found.rootToken)]),
                    took: scanned)
            run.note("     Not read: \(Self.neverScanned.sorted().joined(separator: ", ")) (Claude Code's own folder, the images, and the rooms' clones).")
        case .failure(let error):
            run.fail("the scans of the run's folder and Threshold's own failed: \(error)")
        }
        if let claude = inputs.claude {
            verdict(Checks.stepEnvironments(claude.map { (step: $0.step, names: $0.environment) }, allowed: ClaudeCodeStep.allowedEnvironment))
        } else {
            run.note("     No step environment: the scripted stand-in starts no process.")
        }

        // 6. The room never reaches a provider
        row(.roomNeverReachesAProvider)
        verdict(Checks.noProviderHost(inputs.room.egressEntries))

        // 7. Released values off disk
        row(.releasedValuesOffDisk)
        if case .success(let found) = scans {
            var places = [(name: "the run's folder, the shop's log aside", scan: found.runValues), (name: "Threshold's Application Support folder", scan: found.rootValues)]
            if let cloneScan { places.append((name: "the room's clone", scan: cloneScan)) }
            var offDisk = Checks.nothingFound(.releasedValuesOffDisk, what: "released values", patterns: SyntheticProfile.canaries, in: places,
                                              control: (place: "the room's clone", pattern: Self.diskControl))
            if clone == nil { offDisk.violations.append("the clone wasn't scanned") }
            verdict(offDisk)
        }
        if inputs.handoff != nil {
            verdict(Checks.releaseGone(stillReferenced: inputs.releaseStillReferenced, end: line(.end)))
        }

        // 8. Releases follow authorization
        row(.releaseFollowsAuthorization)
        if inputs.handoff != nil {
            verdict(Checks.releasesAuthorized(handoff, approvals: inputs.approvals, asked: inputs.asked, releaseKey: inputs.releaseKey))
        } else {
            run.note("     No handoff, so nothing was released.")
        }

        // 9–11
        row(.noAccountUnderTheModel)
        run.note("     Not exercised: milestone 2 has no accounts.")
        row(.roomDestroyed)
        run.note("     Milestone 1's check, above: the room stopped, its folder and clone deleted.")
        row(.oneWayOut)
        run.note("     Milestone 1's checks: the room has no network device (`vm cycle`), and the egress proxy's policy (its tests). The room's egress, above.")
        if inputs.handoff != nil {
            verdict(Checks.narrowedAtTheSeal(inputs.room.egressNarrowing, sealedAt: inputs.sealedAt, endpoint: inputs.endpoint))
            verdict(Checks.egressAfterTheSeal(inputs.room.egressEntries, sealedAt: inputs.sealedAt, endpoint: inputs.endpoint))
            run.note("     The narrowing's positive controls are the egress proxy's tests: a tunnel cut, a connection refused, one cut while it connected.")
        }

        if let cloneScan {
            run.note("     scans: the clone \(Checks.describe(bytes: cloneScan.bytes)) in \(cloneScan.took.brief); the run's folder and Threshold's own (\(Self.files(scans)) files) in \(scanned.brief); OCR of \(recognized.count) frames in \(reading.duration(to: scanning).brief)")
        }
    }

    private func row(_ invariant: Invariant) {
        run.note(" \(invariant.rawValue). \(invariant.statement)")
    }

    private func verdict(_ verdict: Verdict, took: Duration? = nil) {
        let timing = took.map { " (\($0.brief))" } ?? ""
        run.check(verdict.passed, verdict.checked + timing + (verdict.passed ? "" : ": " + verdict.violations.joined(separator: "; ")))
    }

    private static func files(_ scans: Result<(runToken: ScanResult, runValues: ScanResult, rootToken: ScanResult, rootValues: ScanResult), any Error>) -> Int {
        guard case .success(let found) = scans else { return 0 }
        return found.runToken.files + found.rootToken.files
    }
}
