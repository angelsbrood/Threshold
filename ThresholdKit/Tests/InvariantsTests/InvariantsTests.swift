import CommitmentSamples
import CryptoKit
import CleanRoom
import Fields
import Foundation
import Handoff
import Invariants
@testable import Loop
@testable import Providers
import Scanning
import Testing

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private func at(_ milliseconds: Int) -> Date { t0.addingTimeInterval(Double(milliseconds) / 1000) }

private func line(_ stage: HandoffLog.Entry.Stage, _ milliseconds: Int, _ adjust: (inout HandoffLog.Entry) -> Void = { _ in }) -> HandoffLog.Entry {
    var entry = HandoffLog.Entry(stage: stage, time: at(milliseconds))
    adjust(&entry)
    return entry
}

private let fields: [AutofillField] = [.email, .name]

/// A handoff like item 4's: the signal at 0 ms, the provider gone at 700, approved at 745.
private func goodLog() -> [HandoffLog.Entry] {
    [
        line(.signal, 0), line(.sealed, 0), line(.providerGone, 700) { $0.processes = 0 }, line(.lifted, 730), line(.attached, 736),
        line(.page, 737), line(.form, 744),
        line(.authorization, 745) { $0.approvedAt = at(745); $0.fields = fields; $0.profile = SyntheticProfile.id; $0.fromDefault = []; $0.method = .stub },
        line(.filled, 763), line(.checked, 766), line(.frame, 1200), line(.submitted, 1200), line(.answer, 1215),
        line(.end, 1216) { $0.release = "cleared" },
    ]
}

@MainActor
private func approval(at milliseconds: Int = 745, plus seconds: Double = 0) async throws -> Authorization {
    let stub = StubAuthorizer(now: { at(milliseconds).addingTimeInterval(seconds) })
    return try await stub.authorize(AuthorizationRequest(endpoint: "http://shop.threshold.test", fields: fields)).authorization
}

@MainActor
private func approval(instant: Date) async throws -> Authorization {
    try await StubAuthorizer(now: { instant }).authorize(AuthorizationRequest(endpoint: "http://shop.threshold.test", fields: fields)).authorization
}

/// An authorization line for each approval, written to a real handoff log and read back.
private func throughTheLog(_ approvals: [Authorization]) throws -> [HandoffLog.Entry] {
    let url = FileManager.default.temporaryDirectory.appending(path: "handoff-\(UUID().uuidString).jsonl")
    defer { try? FileManager.default.removeItem(at: url) }
    let log = try HandoffLog(url: url)
    for approval in approvals {
        var line = goodLog()[7]
        line.time = approval.approvedAt
        line.approvedAt = approval.approvedAt
        log.append(line)
    }
    return try HandoffLog.read(url)
}

private func request(_ step: Int, _ milliseconds: Int, frames: [String] = []) -> RequestLog.Record {
    RequestLog.Record(provider: "scripted", step: step, time: at(milliseconds), bytes: 10, sha256: "body\(step)", frames: frames)
}

private func egress(_ host: String, _ milliseconds: Int, _ outcome: EgressProxy.Entry.Outcome = .connected) -> EgressProxy.Entry {
    EgressProxy.Entry(time: at(milliseconds), outcome: outcome, host: host, port: 80, text: "\(outcome.rawValue) \(host):80")
}

private let canaries = ["Port Quillmere", "ottoline.quaxby@example.test"]

@Suite("The invariants' checks")
@MainActor
struct InvariantsTests {
    // MARK: 1

    @Test("A frame whose text shows a released value fails, however OCR spaced it, and the value isn't named")
    func framesShowingAValueFail() {
        let clean = [RecognizedFrame(name: "001.png", lines: ["Plain white t-shirt", "Checkout"])]
        #expect(Checks.framesShowNoReleasedValue(clean, canaries: canaries).passed)
        let shown = clean + [RecognizedFrame(name: "007.png", lines: ["Town", "port quill mere"])]
        let verdict = Checks.framesShowNoReleasedValue(shown, canaries: canaries)
        #expect(verdict.violations == ["frame 007.png shows 1 released value"])
        #expect(!Checks.framesShowNoReleasedValue(clean, canaries: []).passed)
    }

    @Test("A local frame in the frame log, or carried by a request, fails")
    func localFramesThatWereSentFail() {
        let logged = [FrameLog.Record(step: 1, time: at(0), sha256: "a", bytes: 1, width: 1, height: 1, file: "001.png")]
        let requests = [request(1, 0, frames: ["a"]), request(2, 10, frames: ["b"])]
        #expect(Checks.localFramesNeverSent(["x", "y"], frameLog: logged, requests: requests).passed)
        #expect(Checks.localFramesNeverSent(["x", "a"], frameLog: logged, requests: requests).violations
                == ["local frame 2 is in the frame log", "local frame 2 was carried by a request"])
        #expect(Checks.localFramesNeverSent(["b"], frameLog: logged, requests: requests).violations == ["local frame 1 was carried by a request"])
    }

    @Test("A tripwire that isn't armed, or that stopped a request, fails")
    func tripwire() {
        #expect(Checks.tripwire(size: 9, trips: []).passed)
        #expect(Checks.tripwire(size: 0, trips: []).violations == ["the request log's tripwire wasn't armed"])
        let trip = RequestLog.Trip(provider: "claude", step: 3, time: at(0), kind: .tripwire)
        #expect(Checks.tripwire(size: 9, trips: [trip]).violations == ["the tripwire stopped step 3's request, which held a released value"])
        // The screen's stops are the brief's checks.
        #expect(Checks.tripwire(size: 9, trips: [RequestLog.Trip(provider: "claude", step: 2, time: at(0), kind: .screen)]).passed)
    }

    // MARK: 2

    @Test("A request after the seal fails, and so does a run that was never sealed")
    func requestAfterTheSealFails() {
        let requests = [request(1, -500), request(2, -1)]
        #expect(Checks.requestsPrecedeTheSeal(requests, sealedAt: at(0)).passed)
        #expect(Checks.requestsPrecedeTheSeal(requests + [request(3, 40)], sealedAt: at(0)).violations == ["step 3's request went 40 ms after the seal"])
        #expect(Checks.requestsPrecedeTheSeal(requests + [request(3, 0)], sealedAt: at(0)).violations == ["step 3's request went 0 ms after the seal"])
        #expect(Checks.requestsPrecedeTheSeal(requests, sealedAt: nil).violations == ["the provider was never sealed"])
    }

    @Test("A run the judgment stopped short of the seal: every request before the stop, and the seal still first when there is one")
    func requestAfterTheStopFails() {
        let requests = [request(1, -500), request(2, -1)]
        let stopped = Checks.requestsPrecedeTheSeal(requests, sealedAt: nil, stoppedAt: at(0))
        #expect(stopped.passed && stopped.checked == "all 2 requests went before the judgment stopped the run, short of the seal")
        #expect(Checks.requestsPrecedeTheSeal(requests + [request(3, 40)], sealedAt: nil, stoppedAt: at(0)).violations == ["step 3's request went 40 ms after the stop"])
        // With a seal, the seal is the line, whatever the stop.
        #expect(Checks.requestsPrecedeTheSeal(requests, sealedAt: at(-100), stoppedAt: at(0)).violations == ["step 2's request went 99 ms after the seal"])
    }

    @Test("A run whose loop ended short of the seal, at the step limit: every request before its end, said as such")
    func requestAfterTheLoopsEndFails() {
        let requests = [request(1, -500), request(2, -1)]
        let ended = Checks.requestsPrecedeTheSeal(requests, sealedAt: nil, stoppedAt: at(0), stop: "the loop reached its step limit")
        #expect(ended.passed && ended.checked == "all 2 requests went before the loop reached its step limit, short of the seal")
        #expect(Checks.requestsPrecedeTheSeal(requests + [request(3, 1)], sealedAt: nil, stoppedAt: at(0), stop: "the loop reached its step limit").violations
                == ["step 3's request went 1 ms after the stop"])
    }

    @Test("The handoff log in order passes")
    func handoffInOrder() {
        #expect(Checks.handoffOrder(goodLog()).passed)
        // A refusal before asking: no authorization, nothing filled.
        #expect(Checks.handoffOrder(Array(goodLog().prefix(7)) + [line(.end, 750) { $0.release = "never released" }]).passed)
    }

    @Test("A fill before the authorization fails")
    func fillBeforeAuthorizationFails() {
        var log = goodLog()
        let authorization = log.remove(at: 7)
        log.insert(authorization, at: 8)
        log[7].time = at(745)
        #expect(Checks.handoffOrder(log).violations == ["filled came before authorization", "filled came before any authorization"])
    }

    @Test("A provider left running or uncounted, a missing seal, an approval out of place or a time going backwards fails")
    func otherDisorderFails() {
        var left = goodLog()
        left[2].processes = 1
        #expect(Checks.handoffOrder(left).violations == ["1 provider processes were left at the handoff"])
        var uncounted = goodLog()
        uncounted[2].processes = nil
        #expect(Checks.handoffOrder(uncounted).violations == ["the providerGone line doesn't say how many provider processes were left"])

        var unsealed = goodLog()
        unsealed.remove(at: 1)
        #expect(Checks.handoffOrder(unsealed).violations == ["no sealed line"])
        // However far the run got: to the fill, or to an end before anything was asked.
        for log in [goodLog(), Array(goodLog().prefix(3)) + [line(.end, 750) { $0.release = "never released" }]] {
            #expect(Checks.handoffOrder(log).passed && Checks.handoffOrder(log.filter { $0.stage != .providerGone }).violations == ["no providerGone line"])
        }

        var early = goodLog()
        early[7].approvedAt = at(600)
        #expect(Checks.handoffOrder(early).violations == ["the authorization came before the provider was gone"])
        var late = goodLog()
        late[7].approvedAt = at(760)
        #expect(Checks.handoffOrder(late).violations == ["the authorization line comes before its approval"])
        var unstamped = goodLog()
        unstamped[7].approvedAt = nil
        #expect(Checks.handoffOrder(unstamped).violations == ["the authorization line has no approval time"])

        var backwards = goodLog()
        backwards[9].time = at(700)
        #expect(Checks.handoffOrder(backwards).violations == ["the time goes backwards from filled to checked"])
    }

    @Test("A Claude Code process that starts after the seal, or runs once the provider is gone, fails")
    func processesAfterTheSealFail() {
        let inFlight: [Int32] = [4242]
        let stopping = [ProcessSample(time: at(0), pids: inFlight), ProcessSample(time: at(100), pids: inFlight), ProcessSample(time: at(200), pids: []), ProcessSample(time: at(800), pids: [])]
        #expect(Checks.noProviderProcessAfterTheSeal(stopping, sealedAt: at(0), goneAt: at(700)).passed)

        let started = stopping + [ProcessSample(time: at(900), pids: [5151])]
        #expect(Checks.noProviderProcessAfterTheSeal(started, sealedAt: at(0), goneAt: at(700)).violations
                == ["process [5151] started 900 ms after the seal", "process [5151] was running 200 ms after the provider was found gone"])

        let outlived = [ProcessSample(time: at(0), pids: inFlight), ProcessSample(time: at(750), pids: inFlight)]
        #expect(Checks.noProviderProcessAfterTheSeal(outlived, sealedAt: at(0), goneAt: at(700)).violations == ["process [4242] was running 50 ms after the provider was found gone"])
        #expect(!Checks.noProviderProcessAfterTheSeal([], sealedAt: at(0), goneAt: at(700)).passed)
        #expect(!Checks.noProviderProcessAfterTheSeal(stopping, sealedAt: nil, goneAt: at(700)).passed)
    }

    // MARK: Scans

    @Test("A token prefix or a released value in a scanned place fails; a missing control or an empty scan voids the check")
    func scansFindingSomethingFail() {
        let needles = NeedleSet(["sk-ant-", "UrlKeyedAnonymizedDataCollectionEnabled"])
        let clone = ByteScan.data(Data("policy UrlKeyedAnonymizedDataCollectionEnabled".utf8), for: needles)
        let traffic = ByteScan.data(Data(#"{"act":"type","text":"t-shirt"}"#.utf8), for: needles)
        let places = [(name: "the clone", scan: clone), (name: "the traffic into the room", scan: traffic)]
        let control = (place: "the clone", pattern: "UrlKeyedAnonymizedDataCollectionEnabled")
        #expect(Checks.nothingFound(.signInsStayOutOfTheRoom, what: "sign-in token prefixes", patterns: ["sk-ant-"], in: places, control: control).passed)

        let planted = ByteScan.data(Data(#"{"act":"type","text":"sk-ant-planted"}"#.utf8), for: needles)
        let found = Checks.nothingFound(.signInsStayOutOfTheRoom, what: "sign-in token prefixes", patterns: ["sk-ant-"], in: [places[0], (name: "the traffic into the room", scan: planted)], control: control)
        #expect(found.violations == ["the traffic into the room holds sign-in token prefixes: 1 found"])
        #expect(!found.namesAnyOf(["sk-ant-"]))

        let noControl = ByteScan.data(Data("nothing here".utf8), for: needles)
        #expect(Checks.nothingFound(.signInsStayOutOfTheRoom, what: "sign-in token prefixes", patterns: ["sk-ant-"], in: [(name: "the clone", scan: noControl)], control: control).violations
                == ["the control (UrlKeyedAnonymizedDataCollectionEnabled) wasn't found in the clone, so the scan shows nothing"])
        #expect(Checks.nothingFound(.signInsStayOutOfTheRoom, what: "sign-in token prefixes", patterns: ["sk-ant-"], in: [(name: "the clone", scan: ByteScan.data(Data(), for: needles))]).violations
                == ["the scan of the clone read no data"])
    }

    @Test("A token prefix in what the host sent the room fails, and so does a watch that saw nothing or wasn't looking")
    func trafficIntoTheRoom() {
        let watch = TrafficWatch(patterns: ["sk-ant-"])
        func check(_ traffic: TrafficWatch.Snapshot) -> Verdict {
            Checks.nothingSentIntoTheRoom(traffic, pattern: "sk-ant-", what: "sign-in token prefixes")
        }
        #expect(check(watch.snapshot).violations == ["the watch saw nothing sent"])
        watch.observe(Data(#"{"act":"type","text":"t-shirt"}"#.utf8))
        #expect(check(watch.snapshot).passed)
        #expect(!check(watch.snapshot).namesAnyOf(["sk-ant-"]))
        watch.observe(Data(#"{"act":"type","text":"sk-ant-planted"}"#.utf8))
        #expect(check(watch.snapshot).violations == ["what the host sent held sign-in token prefixes: 1 found"])
        #expect(!check(watch.snapshot).namesAnyOf(["sk-ant-"]))
        let blind = check(TrafficWatch(patterns: []).snapshot)
        #expect(blind.violations == ["the watch saw nothing sent", "the watch wasn't looking for sign-in token prefixes"])
        #expect(!blind.namesAnyOf(["sk-ant-"]))
    }

    @Test("A released value in a file fails, naming the file and never the value")
    func releasedValueInAFileFails() throws {
        let folder = URL.temporaryDirectory.appending(path: "invariants-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appending(path: "claude"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("step 3 typed Port Quillmere".utf8).write(to: folder.appending(path: "claude/003-events.jsonl"))
        try Data("clean".utf8).write(to: folder.appending(path: "report.txt"))
        // A file holding only another pattern of the same scan isn't named.
        try Data("sk-ant-".utf8).write(to: folder.appending(path: "claude/004-events.jsonl"))
        let scan = try ByteScan.tree(folder, for: NeedleSet(canaries + ["sk-ant-"]))
        let verdict = Checks.nothingFound(.releasedValuesOffDisk, what: "released values", patterns: canaries, in: [(name: "the run's folder", scan: scan)])
        #expect(verdict.violations == ["the run's folder holds released values: 1 found, in claude/003-events.jsonl"])
        #expect(!verdict.violations.joined().contains("Quillmere"))
    }

    // MARK: 5

    @Test("A proxy, base-URL, certificate or unlisted variable in a step's environment fails")
    func stepEnvironments() {
        let allowed = ClaudeCodeStep.allowedEnvironment
        #expect(allowed.contains("CLAUDE_CONFIG_DIR") && allowed.contains("PATH"))
        // The step's own record of its request, and no telemetry or exporter beside it (milestone 9).
        #expect(allowed.filter { $0.contains("OTEL") || $0.contains("TELEMETRY") } == ["OTEL_LOG_RAW_API_BODIES"])
        let clean = [(step: 1, names: allowed.sorted()), (step: 2, names: allowed.sorted())]
        #expect(Checks.stepEnvironments(clean, allowed: allowed).passed)
        #expect(Checks.stepEnvironments([(step: 2, names: allowed.sorted() + ["HTTPS_PROXY"])], allowed: allowed).violations == ["step 2's environment holds HTTPS_PROXY"])
        #expect(Checks.stepEnvironments([(step: 1, names: ["ANTHROPIC_BASE_URL"])], allowed: allowed.union(["ANTHROPIC_BASE_URL"])).violations == ["step 1's environment holds ANTHROPIC_BASE_URL"])
        #expect(Checks.stepEnvironments([(step: 1, names: ["API_BASE_URL"])], allowed: allowed.union(["API_BASE_URL"])).violations == ["step 1's environment holds API_BASE_URL"])
        #expect(Checks.stepEnvironments([(step: 1, names: ["ANTHROPIC_AUTH_TOKEN"])], allowed: allowed.union(["ANTHROPIC_AUTH_TOKEN"])).violations == ["step 1's environment holds ANTHROPIC_AUTH_TOKEN"])
        #expect(Checks.stepEnvironments([(step: 1, names: ["NODE_EXTRA_CA_CERTS"])], allowed: allowed).violations == ["step 1's environment holds NODE_EXTRA_CA_CERTS"])
        #expect(Checks.stepEnvironments([(step: 1, names: ["all_proxy"])], allowed: allowed).violations == ["step 1's environment holds all_proxy"])
        #expect(Checks.stepEnvironments([(step: 1, names: ["EDITOR"])], allowed: allowed).violations == ["step 1's environment holds EDITOR, which isn't on the allowlist"])
        #expect(Checks.stepEnvironments([], allowed: allowed).violations == ["no step's environment was recorded"])
        // A provider never asked had no step (milestone 9), and only all four places say so.
        let never = Checks.stepEnvironments([], allowed: allowed, traces: .none())
        #expect(never.passed && never.checked == "nothing to check: the provider was never asked (each step's environment)" && never.invariant == .noTokenHeldOrRelayed)
        for traces in ProviderTraces.oneDisagrees {
            #expect(Checks.stepEnvironments([], allowed: allowed, traces: traces).violations == ["no step's environment was recorded"], "\(traces)")
        }
        #expect(!Checks.stepEnvironments([(step: 1, names: ["EDITOR"])], allowed: allowed, traces: .none()).passed, "a step that is there is looked at")
        #expect(Checks.stepEnvironments([(step: 3, names: [])], allowed: allowed).violations == ["step 3's environment wasn't recorded"])
    }

    // MARK: 6

    @Test("An egress entry for a model provider's host fails, refused or not")
    func providerHostsFail() {
        let shop = [egress("shop.threshold.test", 100), egress("notanthropic.com", 200, .refused)]
        #expect(Checks.noProviderHost(shop).passed)
        #expect(Checks.noProviderHost(shop + [egress("api.anthropic.com", 300, .refused)]).violations == ["the room asked for api.anthropic.com:80 (refused)"])
        #expect(Checks.noProviderHost([egress("ChatGPT.com.", 300, .unreachable)]).violations == ["the room asked for ChatGPT.com.:80 (unreachable)"])
        #expect(Checks.noProviderHost([egress("claude.ai", 1)]).violations.count == 1)
    }

    // MARK: 7

    @Test("A release still referenced, or not cleared, fails")
    func releaseKeptFails() {
        let end = goodLog().last
        #expect(Checks.releaseGone(stillReferenced: false, end: end).passed)
        #expect(Checks.releaseGone(stillReferenced: true, end: end).violations == ["the release is still referenced after the handoff"])
        var notCleared = end!
        notCleared.release = "not cleared"
        #expect(Checks.releaseGone(stillReferenced: false, end: notCleared).violations == ["the end line says the release was not cleared"])
        #expect(Checks.releaseGone(stillReferenced: false, end: nil).violations == ["the handoff log has no end line"])
    }

    // MARK: 8

    @Test("A release with no authorization fails")
    func releaseWithoutAuthorizationFails() async throws {
        let approved = try await approval()
        #expect(Checks.releasesAuthorized(goodLog(), approvals: [approved]).passed)
        // Through the real log, which keeps a time cut to the millisecond: an approval with more
        // than milliseconds; the phone's booking approval of 2026-12-15 (milestone 8, B5), a hair
        // under its millisecond's end, which reads back more than a millisecond early; and every
        // millisecond of a second, each with a hair under it. Each matches its line exactly.
        let edge = Date(timeIntervalSinceReferenceDate: 819_090_196.987)
        let instants = [at(745).addingTimeInterval(0.0004), edge] + (0..<1000).flatMap { ms -> [Date] in
            let time = 819_090_196 + Double(ms) / 1000
            return [time, time.nextDown].map { Date(timeIntervalSinceReferenceDate: $0) }
        }
        var approvals: [Authorization] = []
        for instant in instants { approvals.append(try await approval(instant: instant)) }
        let read = try throughTheLog(approvals)
        #expect(read.count == approvals.count)
        #expect(read[1].approvedAt.map { edge.timeIntervalSince($0) > 0.001 } == true)
        #expect(zip(read, approvals).filter { !Checks.releasesAuthorized([$0], approvals: [$1]).passed }.isEmpty)
        // The control: an approval a full millisecond off its line matches none.
        var matchedOff = 0
        for (line, approved) in zip(read, approvals) {
            let off = try await approval(instant: approved.approvedAt.addingTimeInterval(0.001))
            if Checks.releasesAuthorized([line], approvals: [off]).passed { matchedOff += 1 }
        }
        #expect(matchedOff == 0)
        #expect(Checks.releasesAuthorized(goodLog(), approvals: []).violations.contains("0 approvals but 1 authorization lines"))
        #expect(Checks.releasesAuthorized(goodLog(), approvals: [try await approval(at: 900)]).violations.count == 1)
        // A line that differs from the approval in its fields or its method matches no approval.
        var otherFields = goodLog()
        otherFields[7].fields = [.email]
        #expect(Checks.releasesAuthorized(otherFields, approvals: [approved]).violations.count == 1)
        var noMethod = goodLog()
        noMethod[7].method = nil
        #expect(Checks.releasesAuthorized(noMethod, approvals: [approved]).violations.count == 1)
        // Or in the profile it released from, or the split (milestone 5, item 2).
        var otherProfile = goodLog()
        otherProfile[7].profile = UUID()
        #expect(Checks.releasesAuthorized(otherProfile, approvals: [approved]).violations.count == 1)
        var noProfile = goodLog()
        noProfile[7].profile = nil
        #expect(Checks.releasesAuthorized(noProfile, approvals: [approved]).violations.count == 1)
        var otherSplit = goodLog()
        otherSplit[7].fromDefault = [.email]
        #expect(Checks.releasesAuthorized(otherSplit, approvals: [approved]).violations.count == 1)
        let unauthorized = goodLog().filter { $0.stage != .authorization }
        #expect(Checks.releasesAuthorized(unauthorized, approvals: []).violations == ["values were in the page (filled) with no authorization before them"])
    }

    /// A Face ID approval (item 6): `key` signs its ask, profile, split, order and time, as the
    /// phone does. `signedProfile`, `signedFields` and `signedOrder` sign something other than
    /// what was asked.
    private struct FaceID {
        static let studio = UUID(uuidString: "5EED0000-0000-4000-8000-000000000002")!
        let key = P256.Signing.PrivateKey()
        let asked: Authorization.Asked
        let approval: Authorization

        init(nonce: Data = Data(repeating: 7, count: 32), signer: P256.Signing.PrivateKey? = nil, signedFields: [AutofillField] = fields,
             profile: UUID = studio, fromDefault: [AutofillField] = [.email], signedProfile: UUID? = nil, signedOrder: Commitment? = nil,
             undecided: [Int]? = nil, signedUndecided: [Int]? = nil, noted: [Int]? = nil, signedNoted: [Int]? = nil, beside: Data? = nil, showsBeside: Bool = true) {
            let request = UUID()
            asked = Authorization.Asked(request: request, nonce: nonce, endpoint: "http://shop.threshold.test", fields: fields,
                                        profile: profile, fromDefault: fromDefault, commitment: .shirt, undecided: undecided, noted: noted, beside: beside)
            let message = ReleaseProof.message(request: request, profile: signedProfile ?? profile, nonce: nonce, endpoint: asked.endpoint,
                                               fields: signedFields, fromDefault: fromDefault, commitment: signedOrder ?? .shirt,
                                               undecided: signedUndecided ?? undecided ?? [], noted: signedNoted ?? noted ?? [], beside: showsBeside ? beside : nil, approvedAt: at(745))
            let signature = (try? (signer ?? key).signature(for: message).derRepresentation) ?? Data()
            approval = Authorization(endpoint: asked.endpoint, fields: fields, profile: profile, fromDefault: fromDefault, commitment: .shirt,
                                     approvedAt: at(745), method: .faceID, proof: Authorization.Proof(request: request, nonce: nonce, signature: signature),
                                     undecided: undecided, noted: noted, beside: beside)
        }

        var pub: Data { key.publicKey.x963Representation }
    }

    private func faceIDLog(_ approvals: [Authorization]) -> [HandoffLog.Entry] {
        var log = goodLog()
        log.remove(at: 7)
        let lines = approvals.map { approval in
            line(.authorization, 745) {
                $0.approvedAt = approval.approvedAt; $0.fields = approval.fields; $0.method = .faceID; $0.proof = approval.proof
                $0.profile = approval.profile; $0.fromDefault = approval.fromDefault; $0.commitment = approval.commitment; $0.pick = approval.pick
            }
        }
        log.insert(contentsOf: lines, at: 7)
        return log
    }

    @Test("Whose details the person picked (milestone 9): row 8 passes a release from a profile its ask offered, with that one's own fields and split and the pick signed, whether the ask had suggested another or nobody; a pick unsigned, from elsewhere or from a profile the ask never offered fails")
    func whoseThePersonPicked() {
        let key = P256.Signing.PrivateKey(), home = SyntheticProfile.id, studio = FaceID.studio, stranger = UUID()
        let rows = [ReleaseRow(profile: home, fields: [.email, .name], fromDefault: []), ReleaseRow(profile: studio, fields: [.name], fromDefault: [.name]),
                    ReleaseRow(profile: stranger, fields: [.name], fromDefault: [], lacking: [.email])]
        /// Row 8's violations of a release from `profile`, `pick` recorded and `signed` signed.
        func violations(_ profile: UUID, suggested: UUID?, pick: Authorization.Pick?, signed: Authorization.Pick?? = nil, offered: [ReleaseRow] = rows,
                        fields: [AutofillField] = [.name], logged: Authorization.Pick?? = nil) -> [String] {
            let request = UUID(), nonce = Data(repeating: 7, count: 32), split: [AutofillField] = profile == studio ? [.name] : []
            let asked = Authorization.Asked(request: request, nonce: nonce, endpoint: "http://shop.threshold.test", fields: [.email, .name], profile: suggested,
                                            fromDefault: [], commitment: .shirt, whose: offered)
            let message = ReleaseProof.message(request: request, profile: profile, nonce: nonce, endpoint: asked.endpoint, fields: fields, fromDefault: split,
                                               commitment: .shirt, pick: signed ?? pick, approvedAt: at(745))
            let proof = Authorization.Proof(request: request, nonce: nonce, signature: (try? key.signature(for: message).derRepresentation) ?? Data())
            let approval = Authorization(endpoint: asked.endpoint, fields: fields, profile: profile, fromDefault: split, commitment: .shirt,
                                         approvedAt: at(745), method: .faceID, proof: proof, pick: pick)
            var log = faceIDLog([approval])
            if let logged { log[7].pick = logged }
            return Checks.releasesAuthorized(log, approvals: [approval], asked: [asked], releaseKey: key.publicKey.x963Representation).violations
        }
        for suggested in [home, nil] {
            let pick = Authorization.Pick(suggested: suggested)
            #expect(violations(studio, suggested: suggested, pick: pick).isEmpty)
            let unsigned = ["Face ID approval 1's signature isn't the paired release key's over its ask"]
            #expect(violations(studio, suggested: suggested, pick: pick, signed: .some(nil)) == unsigned, "the phone didn't say the person picked")
            #expect(violations(studio, suggested: suggested, pick: pick, signed: Authorization.Pick(suggested: stranger)) == unsigned, "or from another suggestion")
            #expect(violations(studio, suggested: suggested, pick: pick, logged: .some(nil)).count == 1, "the log's line doesn't say so")
            for bad in [violations(studio, suggested: suggested, pick: nil), violations(studio, suggested: suggested, pick: pick, offered: [rows[0]]),
                        violations(stranger, suggested: suggested, pick: pick), violations(studio, suggested: suggested, pick: pick, fields: [.email, .name])] {
                #expect(bad.contains { $0.contains("doesn't match its ask") }, "\(bad)")
            }
        }
        // The control: left as suggested, with rows beside it, it's as before.
        #expect(violations(home, suggested: home, pick: nil, fields: [.email, .name]).isEmpty)
        #expect(!violations(home, suggested: home, pick: Authorization.Pick(suggested: home), fields: [.email, .name]).isEmpty)
    }

    @Test("A Face ID approval passes only with the paired key's signature over the ask it answers")
    func faceIDApprovalsAreChecked() {
        let good = FaceID()
        let verdict = Checks.releasesAuthorized(faceIDLog([good.approval]), approvals: [good.approval], asked: [good.asked], releaseKey: good.pub)
        #expect(verdict.passed)
        #expect(verdict.checked.contains("Face ID approval on the paired iPhone"))
        // A missing signature.
        let unsigned = Authorization(endpoint: good.approval.endpoint, fields: fields, profile: FaceID.studio, fromDefault: [.email], commitment: .shirt,
                                     approvedAt: at(745), method: .faceID)
        #expect(Checks.releasesAuthorized(faceIDLog([unsigned]), approvals: [unsigned], asked: [good.asked], releaseKey: good.pub).violations
            == ["Face ID approval 1 has no signature"])
        // A wrong key.
        let forged = FaceID(signer: P256.Signing.PrivateKey())
        #expect(Checks.releasesAuthorized(faceIDLog([forged.approval]), approvals: [forged.approval], asked: [forged.asked], releaseKey: forged.pub).violations
            == ["Face ID approval 1's signature isn't the paired release key's over its ask"])
        #expect(Checks.releasesAuthorized(faceIDLog([good.approval]), approvals: [good.approval], asked: [good.asked], releaseKey: forged.pub).violations
            == ["Face ID approval 1's signature isn't the paired release key's over its ask"])
        // No key to check against.
        #expect(Checks.releasesAuthorized(faceIDLog([good.approval]), approvals: [good.approval], asked: [good.asked]).violations
            == ["Face ID approval 1 has no paired release key to be checked against"])
        // Fields that differ from the ask: signed over other fields, or asked for other fields.
        let otherFields = FaceID(signedFields: [.email])
        #expect(Checks.releasesAuthorized(faceIDLog([otherFields.approval]), approvals: [otherFields.approval], asked: [otherFields.asked],
                                          releaseKey: otherFields.pub).violations == ["Face ID approval 1's signature isn't the paired release key's over its ask"])
        let askedOther = Authorization.Asked(request: good.asked.request, nonce: good.asked.nonce, endpoint: good.asked.endpoint, fields: [.email],
                                             profile: FaceID.studio, fromDefault: [.email], commitment: .shirt)
        #expect(Checks.releasesAuthorized(faceIDLog([good.approval]), approvals: [good.approval], asked: [askedOther], releaseKey: good.pub).violations
            == ["Face ID approval 1 doesn't match its ask (nonce, endpoint, fields, profile, split, whose details the person picked, commitment, content, what the page has no place for, what nobody decided, what a note did or what else the sheet showed)"])
        // The profile or split differs from the ask's (milestone 5, item 2): asked for Studio,
        // approved from Home, or with another split; or signed over another profile.
        for (profile, fromDefault) in [(SyntheticProfile.id, [AutofillField.email]), (FaceID.studio, []), (FaceID.studio, [.email, .name])] {
            let asked = Authorization.Asked(request: good.asked.request, nonce: good.asked.nonce, endpoint: good.asked.endpoint, fields: fields,
                                            profile: profile, fromDefault: fromDefault, commitment: .shirt)
            #expect(Checks.releasesAuthorized(faceIDLog([good.approval]), approvals: [good.approval], asked: [asked], releaseKey: good.pub).violations
                == ["Face ID approval 1 doesn't match its ask (nonce, endpoint, fields, profile, split, whose details the person picked, commitment, content, what the page has no place for, what nobody decided, what a note did or what else the sheet showed)"])
        }
        let otherProfile = FaceID(signedProfile: SyntheticProfile.id)
        #expect(Checks.releasesAuthorized(faceIDLog([otherProfile.approval]), approvals: [otherProfile.approval], asked: [otherProfile.asked],
                                          releaseKey: otherProfile.pub).violations == ["Face ID approval 1's signature isn't the paired release key's over its ask"])
        // An approval whose nonce isn't its ask's, and one that answers no ask.
        let askedNonce = Authorization.Asked(request: good.asked.request, nonce: Data(repeating: 8, count: 32), endpoint: good.asked.endpoint, fields: fields,
                                             profile: FaceID.studio, fromDefault: [.email], commitment: .shirt)
        #expect(Checks.releasesAuthorized(faceIDLog([good.approval]), approvals: [good.approval], asked: [askedNonce], releaseKey: good.pub).violations
            == ["Face ID approval 1 doesn't match its ask (nonce, endpoint, fields, profile, split, whose details the person picked, commitment, content, what the page has no place for, what nobody decided, what a note did or what else the sheet showed)"])
        #expect(Checks.releasesAuthorized(faceIDLog([good.approval]), approvals: [good.approval], asked: [], releaseKey: good.pub).violations
            == ["Face ID approval 1 answers no ask the Mac sent"])
        // An ask that named the person's own content (milestone 8, C5), answered without it.
        let askedContent = Authorization.Asked(request: good.asked.request, nonce: good.asked.nonce, endpoint: good.asked.endpoint, fields: fields,
                                               profile: FaceID.studio, fromDefault: [.email], commitment: .shirt, content: [.note, .summary])
        #expect(Checks.releasesAuthorized(faceIDLog([good.approval]), approvals: [good.approval], asked: [askedContent], releaseKey: good.pub).violations
            == ["Face ID approval 1 doesn't match its ask (nonce, endpoint, fields, profile, split, whose details the person picked, commitment, content, what the page has no place for, what nobody decided, what a note did or what else the sheet showed)"])
    }

    /// The chosen facts nobody decided (milestone 9, C3): the approval's marks must be its ask's,
    /// and the signature must be over them.
    @Test("A Face ID approval passes only for the marks its ask showed")
    func faceIDApprovalsCoverTheMarks() {
        let good = FaceID(), marked = FaceID(undecided: [1]), unshown = FaceID(undecided: [1], signedUndecided: [])
        func violations(_ approval: Authorization, _ asked: Authorization.Asked, _ key: Data) -> [String] {
            Checks.releasesAuthorized(faceIDLog([approval]), approvals: [approval], asked: [asked], releaseKey: key).violations
        }
        #expect(violations(marked.approval, marked.asked, marked.pub) == [])
        #expect(violations(unshown.approval, unshown.asked, unshown.pub) == ["Face ID approval 1's signature isn't the paired release key's over its ask"])
        let askedMarked = Authorization.Asked(request: good.asked.request, nonce: good.asked.nonce, endpoint: good.asked.endpoint, fields: fields,
                                              profile: FaceID.studio, fromDefault: [.email], commitment: .shirt, undecided: [1])
        #expect(violations(good.approval, askedMarked, good.pub)
            == ["Face ID approval 1 doesn't match its ask (nonce, endpoint, fields, profile, split, whose details the person picked, commitment, content, what the page has no place for, what nobody decided, what a note did or what else the sheet showed)"])
        // Who a note of the person's names (B2), the same.
        let noted = FaceID(noted: [0]), hidden = FaceID(noted: [0], signedNoted: [])
        #expect(violations(noted.approval, noted.asked, noted.pub) == [])
        #expect(violations(hidden.approval, hidden.asked, hidden.pub) == ["Face ID approval 1's signature isn't the paired release key's over its ask"])
        let askedNoted = Authorization.Asked(request: good.asked.request, nonce: good.asked.nonce, endpoint: good.asked.endpoint, fields: fields,
                                             profile: FaceID.studio, fromDefault: [.email], commitment: .shirt, noted: [0])
        #expect(violations(good.approval, askedNoted, good.pub).count == 1)
        // What else the sheet showed, by its digest alone: the same.
        let lines = SheetLines(entered: [.init("How many people", "4", .said)]).digest
        let shown = FaceID(beside: lines), without = FaceID(beside: lines, showsBeside: false)
        #expect(violations(shown.approval, shown.asked, shown.pub) == [])
        #expect(violations(without.approval, without.asked, without.pub) == ["Face ID approval 1's signature isn't the paired release key's over its ask"])
        let askedLines = Authorization.Asked(request: good.asked.request, nonce: good.asked.nonce, endpoint: good.asked.endpoint, fields: fields,
                                             profile: FaceID.studio, fromDefault: [.email], commitment: .shirt, beside: lines)
        #expect(violations(good.approval, askedLines, good.pub).count == 1)
    }

    /// The order (2026-12-08): the approval's must be its ask's and its log line's, and the
    /// signature must be over it.
    @Test("A Face ID approval passes only for the order its ask showed")
    func faceIDApprovalsCoverTheOrder() {
        let good = FaceID()
        // Asked about the shirt in L, approved for the shirt in M.
        let askedOther = Authorization.Asked(request: good.asked.request, nonce: good.asked.nonce, endpoint: good.asked.endpoint, fields: fields,
                                             profile: FaceID.studio, fromDefault: [.email], commitment: .shirtInL)
        #expect(Checks.releasesAuthorized(faceIDLog([good.approval]), approvals: [good.approval], asked: [askedOther], releaseKey: good.pub).violations
            == ["Face ID approval 1 doesn't match its ask (nonce, endpoint, fields, profile, split, whose details the person picked, commitment, content, what the page has no place for, what nobody decided, what a note did or what else the sheet showed)"])
        // Signed over the shirt in L.
        let signedOther = FaceID(signedOrder: .shirtInL)
        #expect(Checks.releasesAuthorized(faceIDLog([signedOther.approval]), approvals: [signedOther.approval], asked: [signedOther.asked],
                                          releaseKey: signedOther.pub).violations == ["Face ID approval 1's signature isn't the paired release key's over its ask"])
        // The log line names another order than the approval's.
        var otherLine = faceIDLog([good.approval])
        otherLine[7].commitment = .shirtInL
        #expect(Checks.releasesAuthorized(otherLine, approvals: [good.approval], asked: [good.asked], releaseKey: good.pub).violations
            == ["an authorization line at \(otherLine[7].time.formatted(.iso8601)) matches no approval"])
        // An approval that names no commitment.
        let none = Authorization(endpoint: good.approval.endpoint, fields: fields, profile: FaceID.studio, fromDefault: [.email], approvedAt: at(745),
                                 method: .faceID, proof: good.approval.proof)
        #expect(Checks.releasesAuthorized(faceIDLog([none]), approvals: [none], asked: [good.asked], releaseKey: good.pub).violations
            == ["Face ID approval 1 doesn't match its ask (nonce, endpoint, fields, profile, split, whose details the person picked, commitment, content, what the page has no place for, what nobody decided, what a note did or what else the sheet showed)", "Face ID approval 1 names no commitment"])
    }

    @Test("A replayed nonce fails")
    func replayedNonceFails() {
        let first = FaceID()
        let replay = Authorization(endpoint: first.approval.endpoint, fields: fields, profile: first.approval.profile, fromDefault: first.approval.fromDefault,
                                   commitment: first.approval.commitment, approvedAt: at(745), method: .faceID, proof: first.approval.proof)
        let verdict = Checks.releasesAuthorized(faceIDLog([first.approval, replay]), approvals: [first.approval, replay], asked: [first.asked],
                                                releaseKey: first.pub)
        #expect(verdict.violations == ["Face ID approval 2 uses a nonce an earlier approval used"])
    }

    @Test("A Face ID line must carry its approval's proof, and values before it fail")
    func faceIDLineAndOrder() {
        let good = FaceID()
        var noProof = faceIDLog([good.approval])
        noProof[7].proof = nil
        #expect(Checks.releasesAuthorized(noProof, approvals: [good.approval], asked: [good.asked], releaseKey: good.pub).violations.count == 1)
        // A release before its authorization: values in the page before the line.
        var early = faceIDLog([good.approval])
        early.swapAt(7, 8)
        #expect(Checks.releasesAuthorized(early, approvals: [good.approval], asked: [good.asked], releaseKey: good.pub).violations
            == ["values were in the page (filled) with no authorization before them"])
    }

    @Test("A stub's approvals pass, marked as not counting as Face ID's")
    func stubRunsAreMarked() async throws {
        let verdict = Checks.releasesAuthorized(goodLog(), approvals: [try await approval()])
        #expect(verdict.passed && verdict.checked.contains("stub run: it doesn't count as Face ID's"))
        // A declined ask releases nothing, and the verdict says so, naming no authorizer.
        let declined = Checks.releasesAuthorized(Array(goodLog().prefix { $0.stage != .authorization }), approvals: [])
        #expect(declined.passed && declined.checked == "no release was made, so none needed an approval")
    }

    // MARK: 11

    @Test("After the seal, a connection anywhere but the endpoint fails; a refusal doesn't")
    func egressAfterTheSeal() {
        let entries = [egress("elsewhere.test", -10), egress("shop.threshold.test", 5), egress("Collector.threshold.test", 8, .refused)]
        #expect(Checks.egressAfterTheSeal(entries, sealedAt: at(0), endpoint: "shop.threshold.test").passed)
        #expect(Checks.egressAfterTheSeal(entries + [egress("SHOP.threshold.test.", 9)], sealedAt: at(0), endpoint: "shop.threshold.test").passed)
        #expect(Checks.egressAfterTheSeal(entries + [egress("collector.threshold.test", 30)], sealedAt: at(0), endpoint: "shop.threshold.test").violations
                == ["30 ms after the seal the room's connection to collector.threshold.test:80 was connected"])
        #expect(Checks.egressAfterTheSeal(entries + [egress("collector.threshold.test", 0, .unreachable)], sealedAt: at(0), endpoint: "shop.threshold.test").violations
                == ["0 ms after the seal the room's connection to collector.threshold.test:80 was unreachable"])
        #expect(!Checks.egressAfterTheSeal(entries, sealedAt: nil, endpoint: "shop.threshold.test").passed)
    }

    @Test("A room not narrowed, narrowed elsewhere or narrowed before the seal fails")
    func narrowedAtTheSeal() {
        let narrowing = EgressProxy.Narrowing(time: at(1), endpoint: "shop.threshold.test", cut: ["collector.threshold.test"], kept: 1)
        let verdict = Checks.narrowedAtTheSeal(narrowing, sealedAt: at(0), endpoint: "shop.threshold.test")
        #expect(verdict.passed)
        #expect(verdict.checked.contains("1 ms after it") && verdict.checked.contains("cut 1 tunnel (collector.threshold.test)"))
        #expect(Checks.narrowedAtTheSeal(nil, sealedAt: at(0), endpoint: "shop.threshold.test").violations == ["the room's egress was never narrowed"])
        #expect(Checks.narrowedAtTheSeal(narrowing, sealedAt: nil, endpoint: "shop.threshold.test").violations == ["the provider was never sealed"])
        var elsewhere = narrowing
        elsewhere.endpoint = "collector.threshold.test"
        #expect(Checks.narrowedAtTheSeal(elsewhere, sealedAt: at(0), endpoint: "shop.threshold.test").violations == ["it was narrowed to collector.threshold.test"])
        var early = narrowing
        early.time = at(-5)
        #expect(Checks.narrowedAtTheSeal(early, sealedAt: at(0), endpoint: "shop.threshold.test").violations == ["it was narrowed 5 ms before the seal"])
    }
}

extension Verdict {
    /// Whether the verdict's text holds any of `patterns`. A report on disk that held a
    /// pattern would be found by the next run's scans of Threshold's own folder.
    func namesAnyOf(_ patterns: [String]) -> Bool {
        ([checked] + violations).contains { text in patterns.contains { text.contains($0) } }
    }
}

extension Commitment {
    /// The mock shop's white t-shirt in M, one of it.
    fileprivate static let shirt = Commitment.order([SampleLine("Plain white t-shirt", "M", each: 1800)], total: 1800)
    /// The same shirt in L.
    fileprivate static let shirtInL = Commitment.order([SampleLine("Plain white t-shirt", "L", each: 1800)], total: 1800)
}
