import Fields
import Foundation
import Invariants
import Testing

/// Section 6's row 15 (milestone 5, item 3): the draw, as a pure check. Each violation is
/// planted alone, and the control is read.
@Suite("Section 6's row 15: the draw")
struct DrawChecksTests {
    static let home = UUID(uuidString: "5EED0000-0000-4000-8000-000000000001")!
    static let studio = UUID(uuidString: "5EED0000-0000-4000-8000-000000000002")!
    static let ended = Date(timeIntervalSince1970: 1_796_644_800)
    static let later = ended.addingTimeInterval(5)

    /// A draw as the rules make one: a size and a note to the writer, the delivery to the last
    /// mile, the occasion as its window, the rest staying, and the ask-first one with a yes.
    static let entries: [DrawRecord.Entry] = [
        .init(kind: "size", askFirst: false, destination: "brief", inNotes: true),
        .init(kind: "occasion", askFirst: false, destination: "brief"),
        .init(kind: "person", askFirst: false, destination: "stays"),
        .init(kind: "delivery", askFirst: false, destination: "lastMile"),
        .init(kind: "health", askFirst: true, destination: "brief", allowed: true, inNotes: true),
        .init(kind: "note", askFirst: false, destination: "brief", inNotes: true),
    ]
    static let record = DrawRecord(entries: entries, profile: home, endedAt: ended,
                                   requests: [.init(time: ended.addingTimeInterval(-2), outcome: "sent", images: 0)], names: 3, namesHeld: 3)

    func check(_ record: DrawRecord = record, firstFrame: Date? = later, firstRequest: Date? = later, approvals: [UUID] = [home],
               asked: [UUID?] = [home], picks: [DrawRecord.Approval] = [], trips: Int = 0) -> Verdict {
        Checks.drawFromTheAskAndContext(record, firstFrame: firstFrame, firstRequest: firstRequest, approvals: approvals.map { .init(profile: $0) } + picks,
                                        asked: asked.map { .init(suggested: $0) }, screenTrips: trips)
    }

    func with(_ change: (inout DrawRecord) -> Void) -> DrawRecord {
        var record = Self.record
        change(&record)
        return record
    }

    @Test("The whole-context arm passes as itself, saying so, and the same record fails without the label; the rest is checked as ever")
    func wholeContext() {
        let whole = DrawRecord(entries: Self.entries.map { .init(kind: $0.kind, askFirst: $0.askFirst, destination: "provider") }, profile: Self.home,
                               endedAt: Self.ended, names: 0, namesHeld: 0, wholeContext: true)
        let verdict = check(whole)
        #expect(verdict.passed, "\(verdict.violations)")
        #expect(verdict.checked.contains("whole context (the comparison's arm): all 6 entries went to the provider in its task, ask-first ones with no yes, so the run doesn't count"))
        #expect(verdict.checked.hasSuffix("the control: a draw of everything with no yes fails it"))
        var unlabeled = whole
        unlabeled.wholeContext = false
        let failed = check(unlabeled)
        #expect(failed.violations.contains("1 ask-first entry drawn without the person's yes"))
        #expect(failed.violations.contains("2 person, place or delivery entries drawn into the brief") == false)
        #expect(!check(whole, trips: 1).passed && !check(whole, approvals: [Self.studio]).passed)
    }

    @Test("A draw as the rules make one passes, with its control")
    func passes() {
        let verdict = check()
        #expect(verdict.passed, "\(verdict.violations)")
        #expect(verdict.invariant == .drawFromTheAskAndContext && verdict.invariant.rawValue == 15)
        #expect(verdict.checked == "the draw ended before the room, its 1 request to the local models with no frame; 5 of 6 entries drawn, 3 to the writer, each one the rules allow; 1 approval and 1 ask read the draw's profile; the screen held its 3 names and stopped nothing; the control: a draw of everything with no yes fails it")
        #expect(check(firstFrame: nil, firstRequest: nil, approvals: [], asked: []).passed, "a run that never reached the room")
    }

    @Test("Each violation alone fails it, naming no text, label or name", arguments: [
        ("ended late", "the draw ended 5000 ms after the room's first frame"),
        ("after a request", "the draw ended 5000 ms after the provider's first request"),
        ("an image", "the draw's requests to the local models carried 1 image"),
        ("a late request", "1 request of the draw's came after it ended"),
        ("no yes", "1 ask-first entry drawn without the person's yes"),
        ("a person in the brief", "1 person, place or delivery entry drawn into the brief"),
        ("a stayed note", "the writer's notes held the text of 1 entry it may not get"),
        ("an occasion's text", "the writer's notes held the text of 1 entry it may not get"),
        ("another profile", "1 approval or ask named a profile that neither the draw nor the person chose"),
        ("another approval", "1 approval or ask named a profile that neither the draw nor the person chose"),
        ("nobody suggested", "1 approval or ask named a profile that neither the draw nor the person chose"),
        ("the screen unarmed", "the request log's screen held 2 of the draw's 3 names"),
        ("a trip", "the screen stopped 1 request"),
    ])
    func violations(planted: String, expected: String) {
        let verdict: Verdict
        switch planted {
        case "ended late": verdict = check(firstFrame: Self.ended.addingTimeInterval(-5), firstRequest: nil)
        case "after a request": verdict = check(firstFrame: nil, firstRequest: Self.ended.addingTimeInterval(-5))
        case "an image": verdict = check(with { $0.requests[0].images = 1 })
        case "a late request": verdict = check(with { $0.requests[0].time = Self.ended.addingTimeInterval(1) })
        case "no yes": verdict = check(with { $0.entries[4].allowed = false })
        case "a person in the brief": verdict = check(with { $0.entries[2].destination = "brief" })
        case "a stayed note": verdict = check(with { $0.entries[3].inNotes = true })
        case "an occasion's text": verdict = check(with { $0.entries[1].inNotes = true })
        case "another profile": verdict = check(asked: [Self.studio])
        case "another approval": verdict = check(approvals: [Self.studio])
        case "nobody suggested": verdict = check(asked: [nil])
        case "the screen unarmed": verdict = check(with { $0.namesHeld = 2 })
        default: verdict = check(trips: 1)
        }
        #expect(verdict.violations == [expected])
    }

    @Test("Whose details, on the approval (milestone 9): one the person picked from what the draw suggested passes, or from nobody where it wasn't sure; a pick the ask didn't make so, or an approval nobody picked, fails")
    func whose() {
        func pick(_ profile: UUID, from suggested: UUID?) -> [DrawRecord.Approval] { [.init(profile: profile, pick: Authorization.Pick(suggested: suggested))] }
        let changed = check(approvals: [], picks: pick(Self.studio, from: Self.home))
        #expect(changed.passed && changed.checked.contains("1 approval and 1 ask read the draw's profile, 1 changed by the person;"), "\(changed.violations)")
        let unsure = with { $0.profile = nil }
        let left = check(unsure, approvals: [], asked: [nil], picks: pick(Self.studio, from: nil))
        #expect(left.passed && left.checked.contains("read whom the person chose, the draw suggesting nobody;"), "\(left.violations)")
        #expect(check(unsure, approvals: [], asked: []).passed, "a run that ended before the approval")
        let stray = ["1 approval or ask named a profile that neither the draw nor the person chose"]
        #expect(check(approvals: [], picks: pick(Self.studio, from: nil)).violations == stray, "the draw had suggested one")
        #expect(check(approvals: [], picks: pick(Self.home, from: Self.home)).violations == stray, "no change is no pick")
        #expect(check(unsure, approvals: [], asked: [nil], picks: pick(Self.studio, from: Self.home)).violations == stray, "it had suggested nobody")
        #expect(check(unsure, approvals: [Self.home], asked: [nil]).violations == stray, "nobody picked it")
        #expect(check(unsure, approvals: [], asked: [Self.home]).violations == stray, "the ask said which was likeliest")
        // An approval of the act alone takes nothing of anybody's, so it names the default.
        let nothing = Checks.drawFromTheAskAndContext(unsure, firstFrame: Self.later, firstRequest: Self.later, approvals: [.init(profile: Self.home, takes: false)],
                                                      asked: [.init(suggested: Self.home, takes: false)], screenTrips: 0)
        #expect(nothing.passed, "\(nothing.violations)")
    }

    @Test("The control: with nothing it could catch, the row says so; it catches whenever an entry asks first, names a person, place or delivery, or is an occasion")
    func control() {
        let plain = DrawRecord(entries: [.init(kind: "size", askFirst: false, destination: "brief", inNotes: true)], profile: Self.home, endedAt: Self.ended,
                               names: 0, namesHeld: 0)
        let verdict = check(plain)
        #expect(verdict.passed && verdict.checked.hasSuffix("the control has nothing to catch: no entry asks first, names a person, place or delivery, or is an occasion"))
        for kind in ["person", "place", "delivery", "occasion"] {
            let one = DrawRecord(entries: [.init(kind: kind, askFirst: false, destination: "stays")], profile: Self.home, endedAt: Self.ended, names: 0, namesHeld: 0)
            #expect(check(one).checked.hasSuffix("the control: a draw of everything with no yes fails it"), "\(kind)")
        }
        let askFirst = DrawRecord(entries: [.init(kind: "size", askFirst: true, destination: "stays")], profile: Self.home, endedAt: Self.ended, names: 0, namesHeld: 0)
        #expect(check(askFirst).passed && check(askFirst).checked.hasSuffix("the control: a draw of everything with no yes fails it"))
    }
}
