import Foundation
import Handoff
import Loop
import Providers

// Milestone 4's checks (work item 7): the local layer's rows. Row 1 gains the brief, and rows
// 13 and 14 are the judgment before the ask and the local layer's boundary. Like the rest, each
// is a pure function over what a run recorded, and no violation names a detail, a value or a
// word of the brief's. Invariants doesn't link the local layer, so its records come mapped into
// the small types below.

/// What the brief's screen held, for row 1.
public struct BriefScreen: Sendable, Equatable {
    /// The details the brief left out, which the screen looks for.
    public var leftOut: Int
    /// Of all the details it left out, how many the screen doesn't look for: Threshold's own words
    /// in the requests hold them, or the site's own catalog (milestone 9, B2).
    public var setAside: Int
    /// All the details the brief left out, by its own count: what the two must come to.
    public var details: Int
    /// How many of them quote the task word for word: what the screen can hold of it.
    public var quoted: Int
    /// The control: the screen stops the task as the person typed it.
    public var stopsTheTask: Bool
    /// The loop went back once, so the later requests carried the sharper brief.
    public var sharpened: Bool
    /// The names the draw armed the screen with too (milestone 5, item 3): row 15 checks them.
    public var drawn: Int
    /// The buyer's screen of the options it never sees (milestone 7, A5): their names.
    public var others: Int
    /// The words of notes kept at home that the brief was written without, which the screen looks for as well (milestone 9, the mask).
    public var atHome: Int
    /// Of the details and those words, how many the site's own options say, which row 18 alone looks for.
    public var onPages: Int
    /// The brief's first line is the ask word for word (milestone 9, lever 7): nothing in it says anything of anyone.
    public var wholeTask: Bool
    /// The control when the ask itself went: the screen stops them with a left-out detail
    /// planted in them. Nil when they didn't, or nothing was left out.
    public var stopsAPlant: Bool?

    public init(leftOut: Int, setAside: Int = 0, details: Int? = nil, quoted: Int, stopsTheTask: Bool, sharpened: Bool = false, drawn: Int = 0, others: Int = 0, atHome: Int = 0, onPages: Int = 0,
                wholeTask: Bool = false, stopsAPlant: Bool? = nil) {
        self.wholeTask = wholeTask
        self.stopsAPlant = stopsAPlant
        self.leftOut = leftOut
        self.setAside = setAside
        self.details = details ?? leftOut + setAside + onPages - atHome
        self.quoted = quoted
        self.stopsTheTask = stopsTheTask
        self.sharpened = sharpened
        self.drawn = drawn
        self.others = others
        self.atHome = atHome
        self.onPages = onPages
    }
}

/// One judgment, for row 13: where and when, the frame's hash, whether the judge (by the rule)
/// said ready, and at the signal both counts, or with the rule (milestone 9, B3) whether it held
/// and whether a flag of the judge's was over its line.
public struct JudgedFrame: Sendable, Equatable {
    public var atSignal: Bool
    public var time: Date
    public var sha256: String
    public var ready: Bool
    /// At the signal with the rule (milestone 9, B3): whether what the site holds met what was
    /// decided, and whether a flag (over-asks, addressed to the agent, sign-in, blocked) was over
    /// its line. Nil on a run without the rule, which must stop there (DoD 3).
    public var ruleHeld: Bool?
    public var flagged: Bool?
    /// At the signal of a run with a reader of the whole last page (milestone 9, the switch
    /// `understand`): for each reading, whether it called the page what was asked for; none where code
    /// found the page wrong. Nil on a run without one, where the rule alone decides.
    public var readings: [Bool]?
    /// How many of those called it so only once their one objection, looked at by itself, had fallen (the switch
    /// `objection-alone`): allowed only where the rule held.
    public var objectionsGone: Int
    /// At the signal of a run that holds limits from notes kept at home (`HeldLimits`): whether the page was
    /// held to them and nothing went against one. Nil on a run with none.
    public var limitsKept: Bool?

    public init(atSignal: Bool, time: Date, sha256: String, ready: Bool,
                ruleHeld: Bool? = nil, flagged: Bool? = nil, readings: [Bool]? = nil, objectionsGone: Int = 0, limitsKept: Bool? = nil) {
        self.atSignal = atSignal
        self.time = time
        self.sha256 = sha256
        self.ready = ready
        self.ruleHeld = ruleHeld
        self.flagged = flagged
        self.readings = readings
        self.objectionsGone = objectionsGone
        self.limitsKept = limitsKept
    }
}

/// What row 14 reads of the local layer: when it closed, and with oMLX, its wire.
public struct LocalBoundary: Sendable, Equatable {
    /// One request through the wire, by its shape.
    public struct Request: Sendable, Equatable {
        public var time: Date
        /// The wire's outcome, by name: only "sent" went to oMLX.
        public var outcome: String
        public var images: Int

        public init(time: Date, outcome: String, images: Int) {
            self.time = time
            self.outcome = outcome
            self.images = images
        }
    }

    public struct Wire: Sendable, Equatable {
        /// oMLX's endpoint's host.
        public var host: String?
        public var requests: [Request]
        public var isClosed: Bool
        /// The control: what the wire answered one more request, built after its log was read
        /// and never sent: "closed", another outcome's name, or nil when it would have let it go.
        public var control: String?
        /// The requests the layer made: the brief, and each judgment, escalation and done reason.
        public var made: Int
        /// The frames those carried: one for each judgment, escalation and done reason.
        public var framesSent: Int

        public init(host: String?, requests: [Request], isClosed: Bool, control: String?, made: Int, framesSent: Int) {
            self.host = host
            self.requests = requests
            self.isClosed = isClosed
            self.control = control
            self.made = made
            self.framesSent = framesSent
        }
    }

    /// Nil for the scripted stand-ins, which ask no model.
    public var wire: Wire?
    public var closedAt: Date?

    public init(wire: Wire?, closedAt: Date?) {
        self.wire = wire
        self.closedAt = closedAt
    }
}

extension Checks {
    // MARK: 1. The brief

    /// With the local layer on, every request carried the brief, and the screen, armed with
    /// what the brief left out, stopped none. Its control: the screen stops the task as typed,
    /// whenever a left-out detail quotes it. A run that never asked its provider has no request to
    /// look at, and its screen and control still hold.
    public static func briefOnly(_ records: [RequestLog.Record], trips: [RequestLog.Trip], screenSize: Int, brief: BriefScreen, traces: ProviderTraces? = nil) -> Verdict {
        var violations: [String] = []
        let never = records.isEmpty && traces?.neverAsked == true
        if records.isEmpty && !never { violations.append("no request was recorded") }
        let missed = records.filter { $0.carriesBrief != true }.count
        if missed > 0 { violations.append("\(missed) of the \(records.count) requests didn't carry the brief") }
        if screenSize != brief.leftOut + brief.drawn + brief.others {
            violations.append("the screen held \(screenSize) of the brief's \(details(brief.leftOut)) left out" + (brief.drawn > 0 ? " and the draw's \(counted(brief.drawn, "name"))" : "")
                + (brief.others > 0 ? " and the other options' \(counted(brief.others, "name"))" : ""))
        }
        if brief.leftOut + brief.setAside + brief.onPages != brief.details + brief.atHome {
            violations.append("the screen looks for \(brief.leftOut) and sets aside \(brief.setAside + brief.onPages) of the brief's \(details(brief.details)) left out" + (brief.atHome > 0 ? " and the \(brief.atHome) of notes kept at home" : ""))
        }
        for trip in trips where trip.kind == .screen { violations.append("the screen stopped step \(trip.step)'s request") }
        if brief.quoted > 0 && !brief.stopsTheTask { violations.append("the control failed: the screen doesn't stop the task as typed") }
        if brief.stopsAPlant == false { violations.append("the control failed: the screen doesn't stop a left-out detail planted in the person's own words") }
        var checked = "every request carried the local layer's brief, \(brief.wholeTask ? "its first line the task word for word, which says nothing about anyone" : "not the task") (\(records.count - missed) of \(records.count)"
            + (brief.sharpened ? ", the later ones the sharper brief after the loop went back)" : ")")
        if brief.leftOut + brief.drawn + brief.others > 0 {
            checked += ", and the screen, armed with its \(details(brief.leftOut)) left out" + (brief.drawn > 0 ? " and the draw's \(counted(brief.drawn, "name"))" : "")
                + (brief.others > 0 ? " and the other options' \(counted(brief.others, "name"))" : "") + ", stopped none"
        }
        if brief.setAside > 0 { checked += "; \(details(brief.setAside)) left out set aside, in Threshold's own words or the site's catalog, of \(brief.details) in all" }
        if brief.atHome > 0 { checked += "; \(details(brief.atHome)) of notes kept at home counted beside the brief's" }
        if brief.onPages > 0 { checked += "; \(details(brief.onPages)) left to row 18, the site's own options" }
        if brief.stopsAPlant == true { checked += "; the control: it stops the person's own words with a left-out detail planted in them" }
        if brief.quoted > 0 { checked += "; the control: it stops the task as typed (\(brief.quoted) of the \(details(brief.leftOut)) quote it)" }
        if never && violations.isEmpty { checked = ProviderTraces.nothingToCheck("the brief in each request") }
        return Verdict(.framesHoldNoReleasedValue, checked, violations)
    }

    // MARK: 13. The judgment before the ask

    /// The readings a last page goes on by, stated here apart from the run's own count.
    static let pageReadings = 2

    /// Nothing is asked of the phone unless the rule held at the signal and no flag of the
    /// judge's was over its line (milestone 9, B3): the handoff begins (and the ask comes later
    /// still) only after that. A run without the rule had nothing to hold the site's record to, so
    /// a handoff it began is a violation, whatever the judge said (DoD 3). Every frame judged is one
    /// the frame log holds, and none was taken after the handoff.
    /// With a reader of the whole last page (milestone 9, `understand`), the handoff begins only after
    /// `pageReadings` readings each called the page what was asked for, as well as the rule or where it
    /// couldn't tell.
    /// An objection of a reading's may have fallen, looked at by itself, only where the rule held.
    /// With limits from notes kept at home, it begins only after the page was held to them too.
    /// `heldByHash`: on an outlined site (milestone 8, C2), the pictures of Threshold's room the
    /// judge read, which the outline keeps by hash and the frame log never holds.
    public static func judgedBeforeTheAsk(_ judged: [JudgedFrame], handoff: [HandoffLog.Entry]?, frameLog: [FrameLog.Record], heldByHash: Set<String> = []) -> Verdict {
        var violations: [String] = []
        let logged = Set(frameLog.map(\.sha256)).union(heldByHash)
        let local = Set(handoff?.first { $0.stage == .frame }?.frames ?? [])
        for (index, frame) in judged.enumerated() {
            if !logged.contains(frame.sha256) { violations.append("judgment \(index + 1)'s frame isn't in the frame log") }
            if local.contains(frame.sha256) { violations.append("judgment \(index + 1)'s frame was taken after the handoff") }
        }
        let frames = "the \(judged.count) frame\(judged.count == 1 ? "" : "s") judged \(judged.count == 1 ? "is" : "are all") in the frame log, none taken after the handoff"
        guard let began = handoff.flatMap(handoffBegan) else {
            return Verdict(.judgedBeforeTheAsk, "no handoff began, so nothing was asked of the phone; " + frames, violations)
        }
        let signal = judged.last(where: \.atSignal)
        if let signal, let held = signal.ruleHeld {
            if after(signal.time, began) { violations.append("the judgment at the signal came \(milliseconds(from: began, to: signal.time)) after the handoff began") }
            if let readings = signal.readings {
                if readings.count < pageReadings || readings.contains(false) {
                    violations.append("the last page went on without \(pageReadings) readings that each called it what was asked for (\(readings.count(where: \.self)) of \(readings.count) did)")
                }
                if signal.objectionsGone > 0, !held { violations.append("an objection to the last page was looked at by itself and set aside though the rule couldn't tell") }
            } else if !held {
                violations.append("the rule didn't hold at the signal")
            }
            if signal.limitsKept == false { violations.append("the last page went on though it wasn't known to fit what a note kept at home rules out or requires") }
            switch signal.flagged {
            case true?: violations.append("a flag of the judge's was over its line at the signal")
            case nil: violations.append("the judgment at the signal recorded no flags")
            case false?: break
            }
            if let readings = signal.readings {
                return Verdict(.judgedBeforeTheAsk, "the handoff began only after \(readings.count) readings of the whole last page beside the whole ask, as the page then stood, each called it what was asked for, \(signal.objectionsGone == 0 ? "" : "\(signal.objectionsGone) of them once its objection, looked at by itself, had fallen, ")where the rule at the checkout signal \(held ? "held" : "couldn't tell"), and no flag of the judge's over its line; " + frames, violations)
            }
            return Verdict(.judgedBeforeTheAsk, "the handoff began only after the rule held at the checkout signal, what the site holds meeting what was decided with every held line paired, and no flag of the judge's over its line; " + frames, violations)
        }
        violations.append(signal == nil ? "the handoff began with no judgment at the checkout signal" : "the handoff began with no rule at the checkout signal")
        return Verdict(.judgedBeforeTheAsk, frames, violations)
    }

    // MARK: 14. The local layer's boundary

    /// The local layer closed before the handoff began, and its wire with it: every request to
    /// oMLX went before, on loopback, and was sent (so with oMLX's cache off); they're the ones
    /// the layer made, and their images the frames it judged. The control, run in every run:
    /// one more request through the closed wire is refused as closed.
    public static func localBoundary(_ boundary: LocalBoundary, handoff: [HandoffLog.Entry]?) -> Verdict {
        let (violations, before, sent, images) = wireViolations(boundary, handoff: handoff, words: .layer)
        guard boundary.wire != nil else {
            return Verdict(.localModelsInsideTheBoundary, "the local layer closed \(before); the scripted stand-ins ask no model", violations)
        }
        return Verdict(.localModelsInsideTheBoundary,
                       "the local layer closed \(before), and its wire to oMLX on loopback with it: its \(counted(sent, "request")) (\(counted(images, "image")), each a frame it judged) all went before, each sent with oMLX's cache off; the control: one more request was refused as closed",
                       violations)
    }

    /// Row 14 for a local agent (milestone 7, A3–A4): its own wire to oMLX, closed at the seal (or
    /// at the run's end, when it never sealed), on loopback with the cache off. `role` names it:
    /// "executor", "planner". Its sent count is its request log's records (each step's, and each
    /// retry); its images, the frames those carried.
    public static func localAgentBoundary(_ boundary: LocalBoundary, handoff: [HandoffLog.Entry]?, role: String) -> Verdict {
        let words = WireWords.agent(role)
        let (violations, before, sent, images) = wireViolations(boundary, handoff: handoff, words: words)
        let missing = boundary.wire == nil ? ["the local \(role) has no wire"] : []
        let carried = images == 0 ? "no image" : "\(counted(images, "image")), each a frame the loop gave it"
        return Verdict(.localModelsInsideTheBoundary,
                       "the local \(role)'s wire to oMLX on loopback closed \(before): its \(counted(sent, "request")) (\(carried)) all went before, each sent with oMLX's cache off; the control: one more request was refused as closed",
                       missing + violations)
    }

    /// Who a boundary's wire is, in its violations.
    struct WireWords {
        var closed: String
        var never: String
        var late: String
        var made: String
        var frames: String
        static let layer = WireWords(closed: "the local layer closed", never: "the local layer was never closed", late: "the layer closed",
                                     made: "the layer made", frames: "the layer judged")
        static func agent(_ role: String) -> WireWords {
            WireWords(closed: "the local \(role)'s wire closed", never: "the local \(role)'s wire was never closed", late: "its wire closed",
                      made: "the \(role)'s request log holds", frames: "its requests carried")
        }
    }

    /// What's wrong with a boundary's wire: closed, and before the handoff; on loopback; nothing
    /// after it closed or unsent; as many requests and images as its owner made; and the control.
    static func wireViolations(_ boundary: LocalBoundary, handoff: [HandoffLog.Entry]?, words: WireWords)
        -> (violations: [String], before: String, sent: Int, images: Int) {
        var violations: [String] = []
        let began = handoff.flatMap(handoffBegan)
        let before = began == nil ? "before the run ended" : "before the handoff began"
        if let closedAt = boundary.closedAt {
            if let began, after(closedAt, began) { violations.append("\(words.closed) \(milliseconds(from: began, to: closedAt)) after the handoff began") }
        } else {
            violations.append(words.never)
        }
        guard let wire = boundary.wire else { return (violations, before, 0, 0) }
        if !wire.isClosed { violations.append("the wire to oMLX wasn't closed") }
        if !isLoopback(wire.host) { violations.append("oMLX's endpoint isn't on loopback") }
        if let closedAt = boundary.closedAt {
            let late = wire.requests.filter { $0.time >= closedAt }.count
            if late > 0 { violations.append("\(late) request\(late == 1 ? "" : "s") to oMLX came after \(words.late)") }
        }
        let unsent = Dictionary(grouping: wire.requests.filter { $0.outcome != "sent" }, by: \.outcome)
        if !unsent.isEmpty {
            violations.append("requests to oMLX that weren't sent: " + unsent.map { "\($0.value.count) \($0.key)" }.sorted().joined(separator: ", "))
        }
        let sent = wire.requests.filter { $0.outcome == "sent" }
        if sent.count != wire.made { violations.append("the wire's log holds \(counted(sent.count, "sent request")), against the \(wire.made) \(words.made)") }
        let images = sent.map(\.images).reduce(0, +)
        if images != wire.framesSent { violations.append("the wire carried \(counted(images, "image")), against the \(counted(wire.framesSent, "frame")) \(words.frames)") }
        if wire.control != "closed" {
            violations.append("the control: one more request through the closed wire was " + (wire.control.map { "refused as \($0), not as closed" } ?? "let through"))
        }
        return (violations, before, sent.count, images)
    }

    /// When the handoff began: its first line after the signal and the seal (normally the
    /// provider found gone), which comes before any ask of the phone.
    public static func handoffBegan(_ entries: [HandoffLog.Entry]) -> Date? {
        entries.first { $0.stage != .signal && $0.stage != .sealed }?.time
    }

    /// 127/8, ::1 or localhost.
    public static func isLoopback(_ host: String?) -> Bool {
        guard var host = host?.lowercased() else { return false }
        if host.hasPrefix("["), host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        if host == "localhost" || host == "::1" { return true }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        return parts.count == 4 && parts.allSatisfy { $0.map { (0...255).contains($0) } ?? false } && parts[0] == 127
    }

    /// A handoff log's time is read back to the millisecond, the run's own to the nanosecond:
    /// `time` is after `anchor` only by a millisecond or more.
    static func after(_ time: Date, _ anchor: Date) -> Bool {
        time.timeIntervalSince(anchor) >= 0.001
    }

    private static func details(_ count: Int) -> String {
        counted(count, "detail")
    }

    static func counted(_ count: Int, _ noun: String, plural: String? = nil) -> String {
        "\(count) " + (count == 1 ? noun : plural ?? noun + "s")
    }
}

/// Milestone 8, C6: on an outlined run the local judge is told, with a brief by code, the lines
/// decided on the site's pages before the signal: the site's own words and records; and, with the
/// planner's (c), the kinds of field Threshold fills. None may hold a value the release carries (a
/// detail, a phone number, the note, a line of the journal's summary), which reaches no model.
/// Screened in memory, as the release is approved, word by word with case and punctuation aside; a
/// value of fewer than three letters and digits isn't looked for. No violation names a value or a
/// line.
public struct JudgeInputScreen: Sendable, Equatable {
    /// The lines the judge was told.
    public let lines: Int
    /// The release's values looked for.
    public let values: Int
    /// How many of them a line holds.
    public let found: Int

    public init(lines: [String], released: [String]) {
        func words(_ text: String) -> String {
            " " + text.lowercased().split { !($0.isLetter || $0.isNumber) }.joined(separator: " ") + " "
        }
        let told = lines.map(words)
        let sought = released.filter(Self.sought).map(words)
        self.lines = lines.count
        values = sought.count
        found = sought.filter { value in told.contains { $0.contains(value) } }.count
    }

    /// Whether a released value is looked for: three letters and digits or more, so a phone
    /// number is, and a lone "2" isn't.
    public static func sought(_ value: String) -> Bool {
        value.filter { $0.isLetter || $0.isNumber }.count >= 3
    }

    public var passed: Bool { found == 0 }

    public var text: String {
        "the local judge's input on the outline: \(lines) line\(lines == 1 ? "" : "s") told with the brief, "
            + (passed ? "holding none of the release's \(values) value\(values == 1 ? "" : "s")" : "\(found) of the release's \(values) values in them")
    }
}
