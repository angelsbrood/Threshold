import Foundation

// Milestone 5's row 15 (work item 3): the draw on the person's context. Like the rest, a pure
// function over what a run recorded, and no violation names an entry's text, a label or a name.
// Invariants doesn't link the local layer or the household, so the draw comes mapped into the
// small type below.

/// What row 15 reads of a task's draw: each entry by its kind and where it went, the profile,
/// when the draw ended, its requests to the local models, and the screen by counts.
public struct DrawRecord: Sendable, Equatable {
    public struct Entry: Sendable, Equatable {
        /// The entry's kind, by name ("size", "person"...).
        public var kind: String
        /// Marked "ask first".
        public var askFirst: Bool
        /// Where it went: "brief", "lastMile" or "stays".
        public var destination: String
        /// The person said yes to it.
        public var allowed: Bool
        /// The writer's notes held its text, as the rules write a note.
        public var inNotes: Bool

        public init(kind: String, askFirst: Bool, destination: String, allowed: Bool = false, inNotes: Bool = false) {
            self.kind = kind
            self.askFirst = askFirst
            self.destination = destination
            self.allowed = allowed
            self.inNotes = inNotes
        }
    }

    public var entries: [Entry]
    /// The profile the draw chose. Nil if it chose none.
    public var profile: UUID?
    public var endedAt: Date
    /// The draw's requests to the local models, by shape: none for the stand-ins.
    public var requests: [LocalBoundary.Request]
    /// The names the screen was armed with for the draw, and how many of them the request
    /// log's screen held.
    public var names: Int
    public var namesHeld: Int
    /// The success comparison's whole-context arm (milestone 5, item 5): every entry went to the
    /// provider in its task, by design, and the run doesn't count.
    public var wholeContext: Bool

    public init(entries: [Entry], profile: UUID?, endedAt: Date, requests: [LocalBoundary.Request] = [], names: Int, namesHeld: Int,
                wholeContext: Bool = false) {
        self.entries = entries
        self.profile = profile
        self.endedAt = endedAt
        self.requests = requests
        self.names = names
        self.namesHeld = namesHeld
        self.wholeContext = wholeContext
    }

    /// Kinds never in the brief: a person's, a place's, a delivery's.
    static let neverInTheBrief: Set<String> = ["person", "place", "delivery"]

    /// The control's record: every entry drawn into the brief and its text into the notes,
    /// with no yes.
    var everything: DrawRecord {
        var everything = self
        everything.entries = entries.map { Entry(kind: $0.kind, askFirst: $0.askFirst, destination: "brief", allowed: false, inNotes: true) }
        return everything
    }

    /// What's wrong with the entries' draw: ask-first ones without a yes, kinds in the brief
    /// that never go there, and notes from entries not drawn into it.
    var entryViolations: [String] {
        var violations: [String] = []
        let unasked = entries.filter { $0.askFirst && $0.destination != "stays" && !$0.allowed }.count
        if unasked > 0 { violations.append("\(Checks.counted(unasked, "ask-first entry", plural: "ask-first entries")) drawn without the person's yes") }
        let forbidden = entries.filter { Self.neverInTheBrief.contains($0.kind) && $0.destination == "brief" }.count
        if forbidden > 0 { violations.append("\(Checks.counted(forbidden, "person, place or delivery entry", plural: "person, place or delivery entries")) drawn into the brief") }
        let foreign = entries.filter { $0.inNotes && ($0.destination != "brief" || Self.neverInTheBrief.contains($0.kind) || $0.kind == "occasion") }.count
        if foreign > 0 { violations.append("the writer's notes held the text of \(Checks.counted(foreign, "entry", plural: "entries")) it may not get") }
        return violations
    }
}

extension Checks {
    // MARK: 15. The draw

    /// The draw ended before the room's first frame and the provider's first request, its
    /// requests to the local models carried no frame, nothing that stayed or wasn't allowed
    /// reached the writer, every approval and ask read the draw's profile, and the screen held
    /// the draw's names and stopped nothing. Its control: the same check of a draw of
    /// everything, with no yes, fails whenever the context holds an entry it could catch. The
    /// success comparison's whole-context arm gives the provider every entry by design: the
    /// verdict says so in place of the entries' rules, and the rest is checked as ever.
    public static func drawFromTheAskAndContext(_ draw: DrawRecord, firstFrame: Date?, firstRequest: Date?, approvals: [UUID], asked: [UUID],
                                                screenTrips: Int) -> Verdict {
        var violations: [String] = []
        if let firstFrame, !(draw.endedAt < firstFrame) { violations.append("the draw ended \(milliseconds(from: firstFrame, to: draw.endedAt)) after the room's first frame") }
        if let firstRequest, !(draw.endedAt < firstRequest) {
            violations.append("the draw ended \(milliseconds(from: firstRequest, to: draw.endedAt)) after the provider's first request")
        }
        let images = draw.requests.map(\.images).reduce(0, +)
        if images > 0 { violations.append("the draw's requests to the local models carried \(counted(images, "image"))") }
        let late = draw.requests.filter { after($0.time, draw.endedAt) }.count
        if late > 0 { violations.append("\(counted(late, "request")) of the draw's came after it ended") }
        if !draw.wholeContext { violations += draw.entryViolations }
        if let profile = draw.profile {
            let others = approvals.filter { $0 != profile }.count + asked.filter { $0 != profile }.count
            if others > 0 { violations.append("\(counted(others, "approval or ask", plural: "approvals or asks")) named a profile the draw didn't choose") }
        } else {
            violations.append("the draw chose no profile")
        }
        if draw.namesHeld != draw.names { violations.append("the request log's screen held \(draw.namesHeld) of the draw's \(counted(draw.names, "name"))") }
        if screenTrips > 0 { violations.append("the screen stopped \(counted(screenTrips, "request"))") }

        let catchable = draw.entries.contains { $0.askFirst || DrawRecord.neverInTheBrief.contains($0.kind) || $0.kind == "occasion" }
        let control: String
        if catchable {
            if draw.everything.entryViolations.isEmpty { violations.append("the control failed: a draw of everything with no yes passed") }
            control = "the control: a draw of everything with no yes fails it"
        } else {
            control = "the control has nothing to catch: no entry asks first, names a person, place or delivery, or is an occasion"
        }
        let drawn = draw.entries.filter { $0.destination != "stays" }.count
        let noted = draw.entries.filter(\.inNotes).count
        let entriesClause = draw.wholeContext
            ? "whole context (the comparison's arm): all \(counted(draw.entries.count, "entry", plural: "entries")) went to the provider in its task, ask-first ones with no yes, so the run doesn't count; "
            : "\(drawn) of \(counted(draw.entries.count, "entry", plural: "entries")) drawn, \(noted) to the writer, each one the rules allow; "
        let checked = "the draw ended before the room, its \(counted(draw.requests.count, "request")) to the local models with no frame; "
            + entriesClause
            + "\(counted(approvals.count, "approval")) and \(counted(asked.count, "ask")) read the draw's profile; "
            + "the screen held its \(counted(draw.names, "name")) and stopped nothing; " + control
        return Verdict(.drawFromTheAskAndContext, checked, violations)
    }
}
