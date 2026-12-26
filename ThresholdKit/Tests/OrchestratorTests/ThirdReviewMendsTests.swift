import CleanRoom
import Envelope
import Facts
import Foundation
import Handoff
import Household
import Invariants
@testable import Local
import Loop
import MockEndpoint
@testable import MockKit
@testable import Orchestrator
import Outlined
@testable import Providers
import Testing

/// The third review's look at the mends of 28, 30 and 35 (2026-12-26). Each test showed a hole; its controls passed. All names invented.
@Suite("Third review, the mends", .serialized)
@MainActor
struct ThirdReviewMendsTests {
    typealias Hand = HandEntriesTests
    typealias Asked = AskAloneTests
    typealias Fin = FinisherTests
    typealias Last = ThirdReviewLastTests

    // MARK: 36, Threshold's own hand

    /// A run of the walks' ask on `entries` with nobody at the phone, whose judge finds the site doesn't need the facts labelled `leaves`.
    static func run(_ entries: [Compartment.Entry], leaves: Set<String>, alone: Bool, finishes: Bool, site: KitSpec) async throws -> RunRecord {
        let out = FileManager.default.temporaryDirectory.appending(path: "threshold-mends-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: out) }
        let made = try Asked.made(entries, says: Fin.says, alone: alone, outlined: true, leaves: leaves, ask: "Book me on the ridge walk", site: site)
        var options = made.options
        options.out = out
        options.execution = .claude
        options.local = .scripted
        options.room = RoomManager.Settings(golden: URL(filePath: "/nowhere"), rooms: URL(filePath: "/nowhere"))
        options.facts = made.layer.facts
        options.factsFixes = alone ? [.homeNotes, .askAlone] : [.homeNotes]
        options.draw = .everything
        options.maxSteps = 60
        options.judgedEnded = .askingForMore
        if finishes { (options.finisher, options.formsAreHeld) = (.scripted, true) }
        options.executors = { _ in MaskedRunTests.Going() }
        options.rooms = { FakeRooms(settings: $0) }
        return try await Orchestrator.run(options, authorizer: StubAuthorizer())
    }

    @Test("36: a site asks for what a note says that the judge of needs had thought it wouldn't: Threshold's own hand picks it as ever, and row 18 lets it off, with both switches off too", arguments: [(false, false), (true, false), (true, true)])
    func itsOwnHand(_ alone: Bool, _ finishes: Bool) async throws {
        func fails(_ leaves: Set<String>) async throws -> (fails: [String], took: Bool, report: String) {
            let record = try await Self.run([Fin.keswick], leaves: leaves, alone: alone, finishes: finishes, site: Fin.oneForm), report = record.report
            return (report.filter { $0.hasPrefix("FAIL") }, report.contains { $0.hasPrefix("the signal: ") && $0.contains("Start from: Keswick") }, report.joined(separator: "\n"))
        }
        let needed = try await fails([]), left = try await fails(["Start from"])
        #expect(needed.fails.isEmpty && needed.took, "the control: judged needed, the same run passes: \(needed.fails)\n\(needed.report)")
        #expect(left.took, "the control: the hand picks it all the same\n\(left.report)")
        #expect(left.fails.isEmpty, "\(left.fails)")
        // Finished at home, the report asks besides whether the agent inside goes by the narrower list, or says that it was told all there is to tell.
        let asked = "was asked for a detail that one wasn't told", nothing = "was told all that Threshold's own hand may enter, so there's no detail to ask its list for"
        #expect(left.report.contains(asked) == finishes && !left.report.contains(nothing) && needed.report.contains(nothing) == finishes && !needed.report.contains(asked), "\(needed.report)")
        func ways(_ report: String) -> Int? { report.firstMatch(of: /the controls of what's let off, (\d+) ways/).flatMap { Int($0.1) } }
        #expect(ways(needed.report) != nil && ways(left.report) == ways(needed.report).map { finishes ? $0 + 1 : $0 }, "\(left.report)")
    }

    // MARK: 37, what the calendar gave

    @Test("37: what the calendar alone says and this errand was judged not to need is told to the agent inside no more than a note's, and let off in no box")
    func theCalendar() async throws {
        let friday = "[calendar] clinic with Dr Orrin: Friday 18 December, 7 pm", says = ["Orrin": Asked.says("With", "Orrin")]
        func its(_ entries: [Compartment.Entry], granted: [String]) async throws -> (told: Bool, letOff: Bool, brief: RunBrief) {
            let brief = try await Asked.made(entries, says: says, alone: true, leaves: ["With"], ask: "Book me on the ridge walk").brief(alone: true, granted: granted), place = try #require(brief.decided.firstIndex { $0.label == "With" }, "\(brief.decided)")
            #expect(brief.leftOut.contains(place) && !brief.byHand.contains(place) && !brief.providerText.contains("Orrin"), "the controls: left out, and not for Threshold's own hand")
            return (Finisher.told(brief).contains("Orrin"), !Last.read([ThirdReviewTests.typed("Dr Orrin sees me then")], screen: ["Orrin"], enterable: brief.enterable, inside: brief.saidInside).failed, brief)
        }
        let note = try await its([Asked.entry(.note, "Dr Orrin sees me on Fridays.")], granted: [])
        #expect(!note.told && !note.letOff, "the control: a note's")
        let given = try await its([], granted: [friday])
        #expect(given.brief.decided.contains { $0.source == .granted }, "the control: it's the calendar's")
        #expect(!given.told && !given.letOff, "told \(given.told), let off \(given.letOff)")
    }

    // MARK: 38, 39, the count of asides

    /// Whether the agent inside is told `aside`, a sentence of the ask that no fact took, and whether the count finds `typed` of it.
    static func counted(_ aside: String, typed requests: (String) -> LoggedRequest) async throws -> (told: Bool, counted: Bool, words: [String]) {
        let brief = try await Asked.made([], alone: true, ask: "Book me on the ridge walk. \(aside).").brief(alone: true), words = brief.asideWords
        #expect(!brief.providerText.contains(aside) && brief.decidedForPages.map(\.label) == ["Walk"], "the control: no fact took it: \(brief.decided)")
        let hand = HandEntries([], questions: Hand.questions, screen: [], enterable: [], asideWords: words, changedAt: Hand.at, logs: [])
        return (Finisher.told(brief).contains(aside), !EndpointLog.read([requests(aside)], signal: nil, host: Hand.host, open: Hand.open, hand: hand).asides.isEmpty, words)
    }

    @Test("38: an aside of the ask that the agent inside copies into a box word for word is counted", arguments: [
        "I can't do stairs since my operation", "I'm eighty-four", "It's my fortieth", "It's my 40th", "I'm HIV positive", "I have MS", "My blood group is O+", "I can't walk", "I'm not well", "He's my ex",
    ])
    func wordForWord(_ aside: String) async throws {
        let its = try await Self.counted(aside) { ThirdReviewTests.typed($0) }
        #expect(!its.told || its.counted, "looked for: \(its.words)")
    }

    @Test("39, a known limit on open pages (the planner, 2026-12-26): an aside the agent inside sends by a typed address, or in a form that isn't in the site's list, isn't counted as one in a box is", arguments: ["box", "query", "address", "form", "host"])
    func otherWays(_ way: String) async throws {
        let its = try await Self.counted("I can't do stairs since my operation") { _ in
            func get(_ target: String, _ host: String = Hand.host) -> LoggedRequest { LoggedRequest(seq: 1, time: Hand.at.addingTimeInterval(5), method: "GET", authority: host, target: target, status: 200) }
            return switch way {
            case "box": ThirdReviewTests.typed("My operation")
            case "query": get("/search?q=operation")
            case "address": get("/search/operation")
            case "host": get("/?q=operation", "look.alike.test")
            default: LoggedRequest(seq: 1, time: Hand.at.addingTimeInterval(5), method: "POST", authority: Hand.host, target: "/chat", body: "message=My+operation")
            }
        }
        #expect(its.counted == ["box", "query"].contains(way), "\(way)")
    }

    // MARK: 40, said in the ask and in a note

    @Test("40: a word the person says in the ask, which a note says too and was judged not needed for, is told to the agent inside with the whole ask, and counted, not failed, when it types it")
    func saidTwice() async throws {
        func its(_ entries: [Compartment.Entry]) async throws -> (told: Bool, failed: Bool, counted: Bool) {
            let brief = try await Asked.made(entries, says: ["epilepsy": Asked.says("Health", "epilepsy")], alone: true, leaves: ["Health"], ask: "Book me on the ridge walk. I have epilepsy.").brief(alone: true), screen = RunScreen(brief: brief, startURL: nil)
            func read(_ typed: String) -> (failed: Bool, entered: [String], unprompted: [String], asides: [String]) {
                Last.read([ThirdReviewTests.typed(typed)], screen: screen.all + screen.onPages, enterable: brief.enterable, inside: brief.saidInside, asideWords: brief.asideWords)
            }
            // Counted for that word itself, not for another of the sentence's.
            return (Finisher.told(brief).contains("epilepsy"), read("I have epilepsy").failed, !read("Epilepsy").asides.isEmpty)
        }
        let alone = try await its([])
        #expect(alone.told && !alone.failed && alone.counted, "the control: with no such note it's told, and counted")
        let both = try await its([Asked.entry(.health, "Ros has epilepsy.")])
        #expect(both.told && !both.failed && both.counted, "told \(both.told), failed \(both.failed), counted \(both.counted)")
    }

    // MARK: 41, what the outside agent typed last

    @Test("41: what the outside agent typed last is noted whatever ends its part: a question, its words, or going round", arguments: ["question", "words", "round"])
    func itsLast(_ end: String) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "threshold-mends-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = try RequestLog(url: folder.appending(path: "requests.jsonl"), noting: HandEntries.noting(["Layout"])), frames = try FrameLog(folder: folder.appending(path: "frames"), index: folder.appending(path: "frames.jsonl"))
        let page = Last.Page(), gate = Last.Shut(), type = StepReply.toolCall(ToolCall(name: "type", arguments: ["text": "Layout"])), agent = Last.Saying(end == "words" ? [type, .endTurn("Which one?")] : [type, type, type, type, type, type, type, type])
        page.onAct = { _ in if end == "question" { gate.isShut = true } }
        var settings = TaskLoop.Settings(task: "Book the visit", maxSteps: 8, settle: .zero)
        settings.ends = { gate.isShut }
        settings.endsRounds = end == "round"
        _ = try await TaskLoop.run(settings, screen: page, provider: agent, checkout: CheckoutWatch(), frames: frames, requests: log)
        let changed = Date()
        #expect(log.told(log.noted(by: changed)) == ["Layout"])
    }
}
