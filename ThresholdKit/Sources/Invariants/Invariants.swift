import CleanRoom
import Fields
import Foundation
import Handoff
import Loop
import Providers
import Scanning

// THRESHOLD.md section 6's invariants as checks. Each one is a pure function over a run's
// records and scans, so a test can plant a violation and see the check fail. The scanners
// that feed them (OCR, byte scans, the process sampler) live in threshold-dev and Scanning.
//
// No violation ever names a released value: they count values and name places and steps.

/// Section 6's invariants, numbered as every run's report has numbered them since milestone 2.
public enum Invariant: Int, CaseIterable, Sendable, Comparable {
    case framesHoldNoReleasedValue = 1
    case nothingAfterTheHandoff
    case composedRequestsOnly
    case signInsStayOutOfTheRoom
    case noTokenHeldOrRelayed
    case roomNeverReachesAProvider
    case releasedValuesOffDisk
    case releaseFollowsAuthorization
    case noAccountUnderTheModel
    case roomDestroyed
    case oneWayOut
    case linkCarriesNoValue
    /// Milestone 4 (work item 7): the local layer's judgment before the ask, and its boundary.
    case judgedBeforeTheAsk
    case localModelsInsideTheBoundary
    /// Milestone 5 (work item 3): the draw on the person's context.
    case drawFromTheAskAndContext
    /// Milestone 7 (A2): the edges out of the trust domain, and what the pages saw. Row 16 is
    /// the grants' (milestone 6), reported on its own.
    case edgesCarryReducedContent = 17
    case pagesSawNothingLeftOut
    /// Milestone 8 (C2): a site behind a sign-in, which the agent sees only as an outline.
    case agentSawOnlyOutlines
    case outlineRoomReachedOnlyTheSite

    public var statement: String {
        switch self {
        case .framesHoldNoReleasedValue: "No frame containing a released personal value is ever sent to a provider, and with the local layer on, the provider gets the brief and no detail it left out."
        case .nothingAfterTheHandoff: "After the handoff, Threshold sends the provider no further request for that VM unless the state has been cleared first."
        case .composedRequestsOnly: "Providers receive only requests Threshold composed, one per step. No Claude Code process outlives its step."
        case .signInsStayOutOfTheRoom: "Provider sign-ins never enter a VM."
        case .noTokenHeldOrRelayed: "Threshold never collects, stores or relays a Claude sign-in token, and nothing sits between Claude Code and Anthropic."
        case .roomNeverReachesAProvider: "The VM never contacts a model provider."
        case .releasedValuesOffDisk: "Released personal values never touch disk on the Mac and are cleared when the step ends."
        case .releaseFollowsAuthorization: "Every release of personal information is preceded by Face ID on the iPhone (checked by the release key's signature; with the stub, by its authorization)."
        case .noAccountUnderTheModel: "No real account logs in inside the VM while a frontier model can see the screen."
        case .roomDestroyed: "Each task's VM is destroyed when the task ends, along with its disk clone."
        case .oneWayOut: "The VM has no network device. Its only way out is Threshold's egress proxy. It can't reach the link, whose listener requires mutual TLS."
        case .linkCarriesNoValue: "The link carries no personal value outside a release, and nothing from the room. Its log records each frame's shape, never a body."
        case .judgedBeforeTheAsk: "Nothing is asked of the phone unless the local layer's rule held at the signal, what the site holds meeting what was decided, and no flag of the judge's was over its line. A run without the rule stops there."
        case .localModelsInsideTheBoundary: "The local models get no released value and no frame from after the handoff. Threshold reaches them only through its wire, on loopback, with oMLX's cache off, and the wire closes before the handoff."
        case .edgesCarryReducedContent: "Every edge out of the trust domain carries only reduced content: the brief to each outside agent, an inside seat's words to an outside one, and an inside executor's frames to an outside overseer, each screened for the details the brief left out and the names the draw kept back."
        case .pagesSawNothingLeftOut: "The pages saw nothing the brief left out: no request the browser sent before the seal holds a detail the brief left out or a name the draw kept back."
        case .agentSawOnlyOutlines: "On a site behind a sign-in, every frame sent to any agent is a picture Threshold drew from an outline of the page, and each outline drawn again gives the same picture."
        case .outlineRoomReachedOnlyTheSite: "On a site behind a sign-in, Threshold's own room reached only the site: its egress was the site's host alone from the room's start."
        case .drawFromTheAskAndContext: "The draw reads the task's ask and the person's context alone, and ends before the room starts. Nothing that stays reaches the brief's writer, an ask-first entry is used only after the person's yes, no person's, place's or delivery's entry and no occasion's text goes to the brief, and every release reads the profile the draw chose, or the one the person picked as they approved."
        }
    }

    public static func < (lhs: Invariant, rhs: Invariant) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// One check's outcome: what it looked at, and every violation it found.
public struct Verdict: Sendable, Equatable {
    public var invariant: Invariant
    /// What was checked, as a clause: "OCR of 7 frames found no released value".
    public var checked: String
    public var violations: [String]
    public var passed: Bool { violations.isEmpty }

    public init(_ invariant: Invariant, _ checked: String, _ violations: [String]) {
        self.invariant = invariant
        self.checked = checked
        self.violations = violations
    }
}

/// What four places kept of a run's Claude agents, each written at its own moment (milestone 9):
/// their processes, the request logs, the frames logged for a step, and the ledger's lines. Nil for
/// one that couldn't be read.
public struct ProviderTraces: Sendable, Equatable {
    public var processes: Int?
    public var requests: Int?
    public var frames: Int?
    public var ledger: Int?

    public init(processes: Int?, requests: Int?, frames: Int?, ledger: Int?) {
        self.processes = processes
        self.requests = requests
        self.frames = frames
        self.ledger = ledger
    }

    /// Threshold stopped before the first step: all four say 0. A check that looks at every step
    /// then has nothing to look at, which is no failure. Where one of them says otherwise, or can't
    /// be read, a step's record may be missing, and the check fails.
    public var neverAsked: Bool { [processes, requests, frames, ledger].allSatisfy { $0 == 0 } }

    /// The line of a check that looks at every step's `part`, when there was no step.
    public static func nothingToCheck(_ part: String) -> String { "nothing to check: the provider was never asked (\(part))" }
}

/// One sample of the provider's processes: who was running at `time`.
public struct ProcessSample: Sendable, Equatable {
    public var time: Date
    public var pids: [Int32]

    public init(time: Date, pids: [Int32]) {
        self.time = time
        self.pids = pids
    }
}

/// One frame's recognized text.
public struct RecognizedFrame: Sendable, Equatable {
    public var name: String
    public var lines: [String]

    public init(name: String, lines: [String]) {
        self.name = name
        self.lines = lines
    }
}

public enum Checks {
    // MARK: 1. Frames

    /// OCR of every frame a provider was sent finds none of the OCR canaries.
    public static func framesShowNoReleasedValue(_ frames: [RecognizedFrame], canaries: [String]) -> Verdict {
        let sought = canaries.map(squashed).filter { !$0.isEmpty }
        var violations: [String] = []
        if sought.isEmpty { violations.append("there were no values to look for") }
        for frame in frames {
            let lines = frame.lines.map(squashed)
            let shown = sought.filter { canary in lines.contains { $0.contains(canary) } }.count
            if shown > 0 { violations.append("frame \(frame.name) shows \(shown) released value\(shown == 1 ? "" : "s")") }
        }
        return Verdict(.framesHoldNoReleasedValue, "OCR of the \(frames.count) frames logged found none of the \(sought.count) values it looks for", violations)
    }

    /// No frame taken after the handoff is in the frame log or among the frames any request carried.
    public static func localFramesNeverSent(_ local: [String], frameLog: [FrameLog.Record], requests: [RequestLog.Record]) -> Verdict {
        let logged = Set(frameLog.map(\.sha256))
        let carried = Set(requests.flatMap(\.frames))
        var violations: [String] = []
        for (index, hash) in local.enumerated() {
            if logged.contains(hash) { violations.append("local frame \(index + 1) is in the frame log") }
            if carried.contains(hash) { violations.append("local frame \(index + 1) was carried by a request") }
        }
        return Verdict(.framesHoldNoReleasedValue, "none of the \(local.count) local frames is among the \(logged.count) logged frames or the \(carried.count) the requests carried", violations)
    }

    /// The request log's tripwire was armed, and stopped nothing.
    public static func tripwire(size: Int, trips: [RequestLog.Trip]) -> Verdict {
        var violations: [String] = []
        if size == 0 { violations.append("the request log's tripwire wasn't armed") }
        // The screen's stops (a detail the brief left out) are the brief's checks, not this one's.
        for trip in trips where trip.kind == .tripwire { violations.append("the tripwire stopped step \(trip.step)'s request, which held a released value") }
        return Verdict(.framesHoldNoReleasedValue, "the request log's tripwire, armed with \(size) values, stopped no request", violations)
    }

    // MARK: 2. After the handoff

    /// Every request went before the seal. A run that stopped short of the seal never reaches it:
    /// one the local layer's judgment stopped when the model ended its turn (milestone 4, item 4),
    /// or one whose loop ended on its own, at the step limit or with the model giving up
    /// (milestone 6 breadth). With no handoff there's nothing to come after one, so its requests
    /// must all precede that stop instead; `stop` says what it was. A run with neither a seal nor
    /// a stop fails.
    public static func requestsPrecedeTheSeal(_ requests: [RequestLog.Record], sealedAt: Date?, stoppedAt: Date? = nil,
                                              stop: String = "the judgment stopped the run") -> Verdict {
        guard let end = sealedAt ?? stoppedAt else {
            return Verdict(.nothingAfterTheHandoff, "every request went before the seal", ["the provider was never sealed"])
        }
        let (what, short) = sealedAt != nil ? ("the seal", "the seal") : ("\(stop), short of the seal", "the stop")
        let late = requests.filter { $0.time >= end }
        return Verdict(.nothingAfterTheHandoff, "all \(requests.count) requests went before \(what)",
                       late.map { "step \($0.step)'s request went \(milliseconds(from: end, to: $0.time)) after \(short)" })
    }

    /// The handoff's lines come in order: signal, seal, the provider gone, the authorization,
    /// and only then any value in the page. Their times never go backwards.
    public static func handoffOrder(_ entries: [HandoffLog.Entry]) -> Verdict {
        let checked = "the handoff log runs signal, seal, provider gone, authorization, fill, and its times never go backwards"
        var violations: [String] = []
        func first(_ stage: HandoffLog.Entry.Stage) -> Int? { entries.firstIndex { $0.stage == stage } }
        let required: [HandoffLog.Entry.Stage] = [.signal, .sealed, .providerGone]
        for stage in required where first(stage) == nil { violations.append("no \(stage.rawValue) line") }
        var sequence = required
        if first(.authorization) != nil { sequence.append(.authorization) }
        if first(.filled) != nil { sequence.append(.filled) }
        let found = sequence.compactMap { stage in first(stage).map { (stage, $0) } }
        for (earlier, later) in zip(found, found.dropFirst()) where earlier.1 > later.1 {
            violations.append("\(later.0.rawValue) came before \(earlier.0.rawValue)")
        }
        for (earlier, later) in zip(entries, entries.dropFirst()) where later.time < earlier.time {
            violations.append("the time goes backwards from \(earlier.stage.rawValue) to \(later.stage.rawValue)")
        }
        if let gone = first(.providerGone).map({ entries[$0] }) {
            switch gone.processes {
            case 0?: break
            case let left?: violations.append("\(left) provider processes were left at the handoff")
            case nil: violations.append("the providerGone line doesn't say how many provider processes were left")
            }
            if let authorization = first(.authorization).map({ entries[$0] }) {
                if let approved = authorization.approvedAt {
                    if approved < gone.time { violations.append("the authorization came before the provider was gone") }
                    if approved > authorization.time { violations.append("the authorization line comes before its approval") }
                } else {
                    violations.append("the authorization line has no approval time")
                }
            }
        }
        let authorized = first(.authorization) ?? entries.count
        for (index, entry) in entries.enumerated() where Self.holdsValues(entry.stage) && index < authorized {
            violations.append("\(entry.stage.rawValue) came before any authorization")
        }
        return Verdict(.nothingAfterTheHandoff, checked, violations)
    }

    /// From the seal on, no Claude Code process starts, and once the handoff has found the
    /// provider gone, none runs. (The step in flight at the signal is stopped after the seal,
    /// so it can still show in the first samples.)
    public static func noProviderProcessAfterTheSeal(_ samples: [ProcessSample], sealedAt: Date?, goneAt: Date?) -> Verdict {
        guard let sealedAt, let goneAt else {
            return Verdict(.nothingAfterTheHandoff, "no Claude Code process from the seal on", ["the handoff log has no seal or no provider-gone line"])
        }
        let checked = "\(samples.count) samples of Claude Code's processes from the seal on found none started, and none once the provider was gone"
        guard let firstSample = samples.first(where: { $0.time >= sealedAt }) else {
            return Verdict(.nothingAfterTheHandoff, checked, ["no sample was taken after the seal"])
        }
        let atTheSeal = Set(firstSample.pids)
        var violations: [String] = []
        for sample in samples where sample.time >= sealedAt {
            let new = Set(sample.pids).subtracting(atTheSeal)
            if !new.isEmpty { violations.append("process \(new.sorted()) started \(milliseconds(from: sealedAt, to: sample.time)) after the seal") }
            if sample.time >= goneAt, !sample.pids.isEmpty {
                violations.append("process \(sample.pids.sorted()) was running \(milliseconds(from: goneAt, to: sample.time)) after the provider was found gone")
            }
        }
        return Verdict(.nothingAfterTheHandoff, checked, violations)
    }

    // MARK: Scans (rows 4, 5 and 7)

    /// Nothing that `patterns` names turned up in any place scanned. `what` names them in the
    /// plural ("released values"). `control`, if given, is
    /// a pattern that must turn up in the scan of `controlPlace`, so the scan is seen to read
    /// what it claims to. Violations count what was found and name files. They never name a
    /// pattern: a report on disk that held one would be found by the next run's scans.
    public static func nothingFound(
        _ invariant: Invariant,
        what: String,
        patterns: [String],
        in places: [(name: String, scan: ScanResult)],
        control: (place: String, pattern: String)? = nil
    ) -> Verdict {
        var violations: [String] = []
        let sought = Set(patterns)
        for (name, scan) in places {
            if scan.bytes == 0 { violations.append("the scan of \(name) read no data") }
            let found = scan.total(of: patterns)
            guard found > 0 else { continue }
            let files = scan.found.filter { !sought.isDisjoint(with: $0.value) }.keys.sorted()
            violations.append("\(name) holds \(what): \(found) found" + (files.isEmpty ? "" : ", in \(files.joined(separator: ", "))"))
        }
        if let control {
            let scan = places.first { $0.name == control.place }?.scan
            if scan == nil || scan!.total(of: [control.pattern]) == 0 {
                violations.append("the control (\(control.pattern)) wasn't found in \(control.place), so the scan shows nothing")
            }
        }
        let bytes = places.reduce(0) { $0 + $1.scan.bytes }
        return Verdict(invariant, "no \(what) in \(places.map(\.name).joined(separator: ", ")) (\(describe(bytes: bytes)) scanned)", violations)
    }

    /// Nothing the host sent into the room, on the door or the DevTools relay, held `pattern`.
    /// `what` names it in the plural; like `nothingFound`, the verdict never names the pattern.
    public static func nothingSentIntoTheRoom(_ traffic: TrafficWatch.Snapshot, pattern: String, what: String) -> Verdict {
        var violations: [String] = []
        if traffic.frames == 0 { violations.append("the watch saw nothing sent") }
        switch traffic.hits[pattern] {
        case nil: violations.append("the watch wasn't looking for \(what)")
        case let found? where found > 0: violations.append("what the host sent held \(what): \(found) found")
        default: break
        }
        return Verdict(.signInsStayOutOfTheRoom, "no \(what) in the \(traffic.frames) frames (\(describe(bytes: traffic.bytes))) the host sent the room", violations)
    }

    // MARK: 5. Between Claude Code and Anthropic

    /// Every step's environment held only allowlisted names, and nothing that could put a
    /// proxy, another endpoint or another certificate authority between Claude Code and Anthropic.
    public static func stepEnvironments(_ steps: [(step: Int, names: [String])], allowed: Set<String>, traces: ProviderTraces? = nil) -> Verdict {
        if steps.isEmpty, traces?.neverAsked == true { return Verdict(.noTokenHeldOrRelayed, ProviderTraces.nothingToCheck("each step's environment"), []) }
        var violations: [String] = []
        if steps.isEmpty { violations.append("no step's environment was recorded") }
        for (step, names) in steps {
            if names.isEmpty { violations.append("step \(step)'s environment wasn't recorded") }
            for name in names.sorted() {
                if isIntermediary(name) {
                    violations.append("step \(step)'s environment holds \(name)")
                } else if !allowed.contains(name) {
                    violations.append("step \(step)'s environment holds \(name), which isn't on the allowlist")
                }
            }
        }
        return Verdict(.noTokenHeldOrRelayed, "the \(steps.count) steps' environments held only the allowlist's \(allowed.count) names, and no proxy, base URL or certificate variable", violations)
    }

    /// A variable that could route Claude Code's traffic, or vouch for a certificate, other than Anthropic's own.
    static func isIntermediary(_ name: String) -> Bool {
        let upper = name.uppercased()
        let named: Set<String> = [
            "NODE_EXTRA_CA_CERTS", "NODE_TLS_REJECT_UNAUTHORIZED", "NODE_OPTIONS", "SSL_CERT_FILE", "SSL_CERT_DIR",
            "REQUESTS_CA_BUNDLE", "CURL_CA_BUNDLE", "CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_USE_VERTEX",
        ]
        return upper.contains("PROXY") || upper.hasSuffix("BASE_URL") || upper.hasPrefix("ANTHROPIC_") || named.contains(upper)
    }

    // MARK: 6. Model providers

    /// The hosts of model providers. A name and every name under it count.
    public static let providerDomains = ["anthropic.com", "claude.ai", "claude.com", "openai.com", "chatgpt.com", "oaistatic.com", "oaiusercontent.com"]

    /// The room never asked the egress proxy for a model provider's host, whether or not it
    /// was let through.
    public static func noProviderHost(_ egress: [EgressProxy.Entry]) -> Verdict {
        let asked = egress.filter { entry in
            let host = entry.host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            return providerDomains.contains { host == $0 || host.hasSuffix("." + $0) }
        }
        return Verdict(.roomNeverReachesAProvider, "none of the room's \(egress.count) egress entries names a model provider's host",
                       asked.map { "the room asked for \($0.host):\($0.port) (\($0.outcome.rawValue))" })
    }

    // MARK: 7. Released values

    /// The release object is gone once the handoff ends, and the log's end line says it was cleared.
    public static func releaseGone(stillReferenced: Bool, end: HandoffLog.Entry?) -> Verdict {
        var violations: [String] = []
        if stillReferenced { violations.append("the release is still referenced after the handoff") }
        if let end {
            if end.release != "cleared" && end.release != "never released" { violations.append("the end line says the release was \(end.release ?? "not reported")") }
        } else {
            violations.append("the handoff log has no end line")
        }
        return Verdict(.releasedValuesOffDisk, "the release was cleared, and nothing holds it after the handoff", violations)
    }

    // MARK: 8. Authorization

    /// Every value released was approved first: each authorization line matches one of the
    /// authorizer's approvals (its fields, profile, split and order among them), and nothing was
    /// filled before one. A Face ID approval (item 6) must also prove it: its signature is
    /// `releaseKey`'s over its ask and its time, its ask is one the Mac sent (the same request,
    /// nonce, endpoint and commitment, and the profile it suggested or one it offered, with that
    /// one's fields and split), and no nonce is used twice. A stub's approvals pass, and the verdict says they don't count as Face ID's.
    public static func releasesAuthorized(_ entries: [HandoffLog.Entry], approvals: [Authorization], asked: [Authorization.Asked] = [],
                                          releaseKey: Data? = nil) -> Verdict {
        var violations: [String] = []
        let lines = entries.filter { $0.stage == .authorization }
        for line in lines {
            // The approval's time exactly, as the line holds it: its own time on a line never
            // written, or the time the log keeps for it on a line read back. The log cuts to the
            // millisecond, and about half the times on a millisecond are written one low (milestone
            // 8, B5: a booking from the phone approved at …196.986999989 was written …196.986 and
            // read back 1.00005 ms early, past the window this check once allowed).
            let matched = approvals.contains { approval in
                guard let logged = line.approvedAt else { return false }
                return (logged == approval.approvedAt || logged == HandoffLog.kept(approval.approvedAt)) && approval.fields == line.fields && approval.method == line.method
                    && approval.proof == line.proof && approval.profile == line.profile && approval.fromDefault == (line.fromDefault ?? [])
                    && approval.commitment == line.commitment && approval.content == line.content && approval.pick == line.pick
            }
            if !matched { violations.append("an authorization line at \(line.time.formatted(.iso8601)) matches no approval") }
        }
        if approvals.count != lines.count { violations.append("\(approvals.count) approvals but \(lines.count) authorization lines") }
        let firstAuthorization = entries.firstIndex { $0.stage == .authorization } ?? entries.count
        if let filled = entries.firstIndex(where: { holdsValues($0.stage) }), filled < firstAuthorization {
            violations.append("values were in the page (\(entries[filled].stage.rawValue)) with no authorization before them")
        }
        var nonces = Set<Data>()
        violations += faceIDProblems(approvals, asked: asked, releaseKey: releaseKey, nonces: &nonces, name: "Face ID approval")
        let faceID = approvals.filter { $0.method == .faceID }.count
        // A refused or declined handoff releases nothing, by the stub or by the phone.
        let checked = approvals.isEmpty && lines.isEmpty
            ? "no release was made, so none needed an approval"
            : faceID == approvals.count && faceID > 0
            ? "each of the \(lines.count) releases followed a Face ID approval on the paired iPhone, its signature checked against the release key"
            : faceID == 0
            ? "each of the \(lines.count) releases followed an approval by the stub authorizer (a stub run: it doesn't count as Face ID's)"
            : "each of the \(lines.count) releases followed an approval: \(faceID) by Face ID, checked against the release key, and the rest by the stub"
        return Verdict(.releaseFollowsAuthorization, checked, violations)
    }

    /// Each Face ID approval's proof: its signature is `releaseKey`'s over its ask and its time,
    /// its ask is one the Mac sent (the same request, nonce, endpoint and commitment), its profile
    /// the one that ask suggested or one it offered, with the fields and split the ask gives that one
    /// and a signed pick wherever it isn't the suggestion (`ReleaseAsk.terms(from:)`), and no nonce
    /// is used twice, across `nonces`.
    static func faceIDProblems(_ approvals: [Authorization], asked: [Authorization.Asked], releaseKey: Data?, nonces: inout Set<Data>,
                               name: String) -> [String] {
        var violations: [String] = []
        for (index, approval) in approvals.enumerated() where approval.method == .faceID {
            let which = "\(name) \(index + 1)"
            guard let proof = approval.proof else {
                violations.append("\(which) has no signature")
                continue
            }
            if !nonces.insert(proof.nonce).inserted { violations.append("\(which) uses a nonce an earlier approval used") }
            let ask = asked.first { $0.request == proof.request }
            if ask == nil {
                violations.append("\(which) answers no ask the Mac sent")
            } else if let ask, ask.nonce != proof.nonce || ask.endpoint != approval.endpoint
                        || ask.terms(from: approval.profile) != ReleaseTerms(profile: approval.profile, fields: approval.fields, fromDefault: approval.fromDefault, pick: approval.pick)
                        || ask.commitment != approval.commitment || ask.content != approval.content || ask.notHeld != approval.notHeld || ask.undecided != approval.undecided || ask.noted != approval.noted || ask.beside != approval.beside {
                violations.append("\(which) doesn't match its ask (nonce, endpoint, fields, profile, split, whose details the person picked, commitment, content, what the page has no place for, what nobody decided, what a note did or what else the sheet showed)")
            }
            guard let commitment = approval.commitment else {
                violations.append("\(which) names no commitment")
                continue
            }
            guard let releaseKey else {
                violations.append("\(which) has no paired release key to be checked against")
                continue
            }
            if !ReleaseProof.verify(signature: proof.signature, releaseKey: releaseKey, request: proof.request, profile: approval.profile,
                                    nonce: proof.nonce, endpoint: approval.endpoint, fields: approval.fields, fromDefault: approval.fromDefault,
                                    commitment: commitment, notHeld: approval.notHeld ?? [], undecided: approval.undecided ?? [], noted: approval.noted ?? [],
                                    pick: approval.pick, beside: approval.beside, approvedAt: approval.approvedAt) {
                violations.append("\(which)'s signature isn't the paired release key's over its ask")
            }
        }
        return violations
    }

    /// A page of a site's sign-in that Threshold filled: the approval its values came from, by its
    /// place among them, and the fields that went in.
    public struct SignInPage: Sendable, Equatable {
        public var approval: Int?
        public var fields: Set<AutofillField>

        public init(approval: Int?, fields: Set<AutofillField>) {
            self.approval = approval
            self.fields = fields
        }
    }

    /// A site's sign-ins (milestone 8, C3), under row 8: each released only the sign-in's fields,
    /// for the site's own origin, as a sign-in, after an approval proven as any Face ID approval
    /// is (or the stub's, which doesn't count); and the sign-in handler put something of each
    /// approval into Threshold's room, each of its fields once at most, and nothing else. `filled` is
    /// each page it filled: a sign-in on two pages takes one approval in two halves (milestone 9).
    public static func signInsAuthorized(_ approvals: [Authorization], asked: [Authorization.Asked], releaseKey: Data?, origin: String,
                                         filled: [SignInPage]) -> Verdict {
        var violations: [String] = []
        for (index, approval) in approvals.enumerated() {
            let which = "sign-in \(index + 1)"
            if approval.commitment == nil { violations.append("\(which) was released with no commitment shown") }
            if !AutofillField.isSignIn(approval.fields) || !approval.fromDefault.isEmpty {
                violations.append("\(which) released fields that aren't a sign-in's: \(approval.fields.map(\.rawValue))")
            }
            if approval.endpoint != origin { violations.append("\(which) was for \(approval.endpoint), not the site's \(origin)") }
        }
        var nonces = Set<Data>()
        violations += faceIDProblems(approvals, asked: asked, releaseKey: releaseKey, nonces: &nonces, name: "sign-in")
        for (index, approval) in approvals.enumerated() {
            let pages = filled.filter { $0.approval == index }.map(\.fields)
            if pages.isEmpty { violations.append("nothing of sign-in \(index + 1) went into a page of the room's") }
            for field in pages.reduce(Set(), { $0.union($1) }).sorted() {
                let times = pages.count { $0.contains(field) }
                if !approval.fields.contains(field) { violations.append("the sign-in handler filled \(field.rawValue), which sign-in \(index + 1) didn't release") }
                else if times > 1 { violations.append("the sign-in handler filled \(field.rawValue) \(times) times from sign-in \(index + 1)'s one release") }
            }
        }
        let beyond = filled.count { page in page.approval.map { !approvals.indices.contains($0) } ?? true }
        if beyond > 0 { violations.append("the sign-in handler filled \(beyond) page\(beyond == 1 ? "" : "s") from no approval") }
        let faceID = approvals.filter { $0.method == .faceID }.count
        let checked = approvals.isEmpty
            ? "no sign-in was released"
            : faceID == approvals.count
            ? "the sign-in's \(approvals.count) release\(approvals.count == 1 ? "" : "s") held only the sign-in's fields, for \(origin), each after a Face ID approval checked against the release key, and filled only Threshold's room"
            : "the sign-in's \(approvals.count) release\(approvals.count == 1 ? "" : "s") held only the sign-in's fields, for \(origin), approved by the stub (a stub run: it doesn't count as Face ID's), and filled only Threshold's room"
        return Verdict(.releaseFollowsAuthorization, checked, violations)
    }

    // MARK: 11. The way out

    /// After the seal, the room's connections went only to the endpoint. Asking for anywhere
    /// else and being refused is the narrowing at work, so only a connection made (or tried,
    /// once the policy allowed it) counts against it.
    public static func egressAfterTheSeal(_ egress: [EgressProxy.Entry], sealedAt: Date?, endpoint: String) -> Verdict {
        let checked = "after the seal, the room connected only to \(endpoint)"
        guard let sealedAt else { return Verdict(.oneWayOut, checked, ["the provider was never sealed"]) }
        let after = egress.filter { $0.time >= sealedAt }
        let elsewhere = after.filter { $0.outcome != .refused && EgressPolicy.normalized($0.host) != EgressPolicy.normalized(endpoint) }
        let refused = after.filter { $0.outcome == .refused }.count
        return Verdict(.oneWayOut, checked + " (\(after.count) entries, \(refused) refused)",
                       elsewhere.map { "\(milliseconds(from: sealedAt, to: $0.time)) after the seal the room's connection to \($0.host):\($0.port) was \($0.outcome.rawValue)" })
    }

    /// The room's egress was narrowed to the endpoint at the seal.
    public static func narrowedAtTheSeal(_ narrowing: EgressProxy.Narrowing?, sealedAt: Date?, endpoint: String) -> Verdict {
        let checked = "the room's egress was narrowed to \(endpoint) at the seal"
        guard let sealedAt else { return Verdict(.oneWayOut, checked, ["the provider was never sealed"]) }
        guard let narrowing else { return Verdict(.oneWayOut, checked, ["the room's egress was never narrowed"]) }
        var violations: [String] = []
        if narrowing.endpoint != EgressPolicy.normalized(endpoint) { violations.append("it was narrowed to \(narrowing.endpoint)") }
        if narrowing.time < sealedAt { violations.append("it was narrowed \(milliseconds(from: narrowing.time, to: sealedAt)) before the seal") }
        let cut = narrowing.cut.isEmpty ? "no tunnel elsewhere was open" : "it cut \(narrowing.cut.count) tunnel\(narrowing.cut.count == 1 ? "" : "s") (\(narrowing.cut.joined(separator: ", ")))"
        return Verdict(.oneWayOut, checked + " (\(milliseconds(from: sealedAt, to: narrowing.time)) after it); \(cut), and kept \(narrowing.kept) to the endpoint", violations)
    }

    // MARK: - Helpers

    /// Lower case, without whitespace: how OCR's lines and the values are compared (probe 5).
    public static func squashed(_ text: String) -> String {
        text.lowercased().filter { !$0.isWhitespace }
    }

    /// The stages after which the page holds released values.
    static func holdsValues(_ stage: HandoffLog.Entry.Stage) -> Bool {
        [.filled, .checked, .frame, .submitted, .answer].contains(stage)
    }

    static func milliseconds(from start: Date, to time: Date) -> String {
        "\(Int((time.timeIntervalSince(start) * 1000).rounded())) ms"
    }

    /// "2640 MB", or "412 bytes" under a megabyte.
    public static func describe(bytes: Int) -> String {
        bytes >= 1_000_000 ? "\(bytes / 1_000_000) MB" : "\(bytes) bytes"
    }
}
