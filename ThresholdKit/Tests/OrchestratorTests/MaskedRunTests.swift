import AppKit
import CleanRoom
import Fields
import Foundation
@testable import Local
import Household
import Link
import Loop
import MockKit
@testable import Orchestrator
import Outline
@testable import Outlined
import Providers
import Testing

/// Milestone 9, the mask (the planner, 2026-12-25): the swap over a whole run on an outlined site. The same ask is run with
/// a note, with another in its place, with none and with the person's tap, and its brief is held to be the same.
@Suite("What a run's brief says is the same whatever the notes say", .serialized)
@MainActor
struct MaskedRunTests {
    typealias Asked = AskAloneTests
    typealias Kit = RunHomeNotesTests

    /// An agent that goes on by what a picture shows and nothing else: it finds the rows as they're drawn, presses the page's
    /// last button, or the link Threshold marked, its last when none is, and stops when it's shown the same picture twice.
    final class Going: StepProvider {
        let name = "going"
        var seen: [String] = []
        func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
            try log.record(provider: name, request: request, body: try ScriptedProvider.body(request))
            if let folder = ProcessInfo.processInfo.environment["MASK_PICTURES"] { try request.screenshot.png.write(to: URL(filePath: folder).appending(path: "\(ObjectIdentifier(self).hashValue % 9973)-\(request.step).png")) }
            let image = try #require(NSBitmapImageRep(data: request.screenshot.png)), place = seen.filter { $0 == request.screenshot.sha256 }.count
            seen.append(request.screenshot.sha256)
            let rows = Self.controls(image)
            let link = rows.links.last(where: \.isMarked) ?? rows.links.last
            guard place < 2, let row = rows.buttons.last ?? link.map({ ($0.x, $0.y) }) else { return .endTurn("I've stopped here.") }
            return .toolCall(ToolCall(name: "click", arguments: ["x": .int(row.x), "y": .int(row.y)]))
        }

        /// The buttons (their frame's left edge runs down the row, longer than a "▢"'s) and the links (a line under the words, with
        /// Threshold's grey words after it when it's marked) of a drawn outline.
        static func controls(_ image: NSBitmapImageRep) -> (buttons: [(x: Int, y: Int)], links: [(x: Int, y: Int, isMarked: Bool)]) {
            func isDark(_ x: Int, _ y: Int) -> Bool { (image.colorAt(x: x, y: y)?.brightnessComponent ?? 1) < 0.3 }
            var buttons: [(Int, Int)] = [], links: [(Int, Int, Bool)] = []
            for row in 0..<((image.pixelsHigh - OutlineLayout.header) / OutlineLayout.rowHeight) {
                let top = OutlineLayout.header + row * OutlineLayout.rowHeight, middle = top + OutlineLayout.rowHeight / 2
                if (30...33).contains(where: { x in (middle - 11...middle + 11).allSatisfy { isDark(x, $0) } }) { buttons.append((50, middle)) }
                else if let line = (middle + 8..<top + OutlineLayout.rowHeight).first(where: { y in (33...46).allSatisfy { isDark($0, y) } }) {
                    let end = (46..<image.pixelsWide).first { !isDark($0, line) } ?? image.pixelsWide
                    links.append((40, middle, (end + 8..<min(end + 60, image.pixelsWide)).contains { x in (middle - 8...middle + 8).contains { (image.colorAt(x: x, y: $0)?.brightnessComponent ?? 1) < 0.6 } }))
                }
            }
            return (buttons, links)
        }
    }

    struct Ran {
        var record: RunRecord
        /// Each request as it was sent, by its bytes' hash.
        var sent: [String]
        /// The pictures alone, by theirs.
        var pictures: [String]
        /// What the phone was asked before the room, which is a wait the agent never sees.
        var asked: [String]
        var isLast: Bool
        /// Whether the site's own record at the signal holds `fact`, which the agent never sees.
        func took(_ fact: String) -> Bool { record.report.contains { $0.hasPrefix("the signal: ") && $0.contains(fact) } }
    }

    /// A run of `ask` with `entries` in the vault, each picked by the draw, and `tap` for whatever the phone is asked.
    static func run(_ entries: [Compartment.Entry], says: [String: WrittenFact] = [:], asks: [WrittenFact]? = nil, ask: String = "Book me on the ridge walk", tap: [String: String] = [:], alone: Bool = true, outlined: Bool = true, site: KitSpec = Asked.site) async throws -> Ran {
        let out = FileManager.default.temporaryDirectory.appending(path: "threshold-masked-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: out) }
        let phone = Kit.Phone(tap), made = try Asked.made(entries, says: says, alone: alone, outlined: outlined, phone: phone, ask: ask, asks: asks, site: site)
        var options = made.options
        options.out = out
        options.execution = .claude
        options.local = .scripted
        options.room = RoomManager.Settings(golden: URL(filePath: "/nowhere"), rooms: URL(filePath: "/nowhere"))
        options.facts = made.layer.facts
        options.factsFixes = alone ? [.homeNotes, .askAlone] : [.homeNotes]
        options.draw = .everything
        options.maxSteps = 60
        options.executors = { _ in Going() }
        options.rooms = { FakeRooms(settings: $0) }
        let record = try await Orchestrator.run(options, authorizer: Choosing())
        let sent = ((try? RequestLog.read(out.appending(path: "requests.jsonl"))) ?? [])
        return Ran(record: record, sent: sent.map(\.sha256), pictures: sent.flatMap(\.frames), asked: phone.asked.map(\.question), isLast: record.report.contains { $0.hasPrefix("PASS the loop reached") })
    }

    static let slow = Asked.entry(.note, "Slow, always, on the fells."), steady = Asked.entry(.note, "Steady, always, on the fells.")
    static let says = ["Slow": Asked.says("Group", "Slow"), "Steady": Asked.says("Group", "Steady")]

    @Test("Orchestrator: a question only a note answers goes to the person with the note marked, and is settled by Threshold's own hand: whichever the note says and whichever they tap, the brief is the same; without the switch it says each")
    func orchestratorSwapsNotes() async throws {
        func run(_ entries: [Compartment.Entry], tapped: String, alone: Bool = true) async throws -> Ran {
            try await Self.run(entries, says: Self.says, tap: ["Start from": "Grange", "Group": tapped], alone: alone)
        }
        let one = try await run([Self.slow], tapped: "Slow")
        #expect(one.isLast && one.sent.count > 2 && one.asked == ["Group", "Start from"] && one.took("Group: Slow"), "\(one.record.report.joined(separator: "\n"))")
        for (entries, tapped) in [([Self.steady], "Steady"), ([Self.slow], "Steady"), ([], "Slow"), ([], "Steady")] {
            let other = try await run(entries, tapped: tapped)
            #expect(other.record.brief == one.record.brief && other.asked == one.asked && other.took("Group: \(tapped)"), "\(entries.map(\.text)), tapped \(tapped)")
        }
        let before = try await run([Self.slow], tapped: "Slow", alone: false), after = try await run([Self.steady], tapped: "Steady", alone: false)
        #expect(before.record.brief != after.record.brief, "the control")
    }

    /// The second review's N1 (2026-12-25): the words an outline draws in clear are the brief's, less those that only the site's own line
    /// brings and a note at home names; and which those are told of the note.
    @Test("Orchestrator: a note that only names a place the site's own line names, too, changes no picture: a run with it is the same to the byte as one without it")
    func orchestratorDrawsAlikeWhateverANoteNames() async throws {
        var site = Asked.site
        site.tagline = "Guided walks from Keswick"
        func run(_ entries: [Compartment.Entry]) async throws -> Ran { try await Self.run(entries, tap: ["Start from": "Grange", "Group": "Slow"], site: site) }
        let none = try await run([]), other = try await run([Asked.entry(.place, "My mother lives in Portree.")]), named = try await run([Asked.entry(.place, "My mother lives in Keswick.")])
        #expect(none.isLast && none.sent.count > 2 && none.record.brief?.contains("Keswick") == true, "\(none.record.report.joined(separator: "\n"))")
        #expect(other.sent == none.sent, "a place the site doesn't name")
        #expect(named.record.brief == none.record.brief && named.sent == none.sent, "pictures that differ: \(zip(named.pictures, none.pictures).enumerated().filter { $0.element.0 != $0.element.1 }.map(\.offset)) of \(none.pictures.count)")
    }

    @Test("Orchestrator: on a site's own pages a run under ask-alone sends what one without it does, the note's word among it, and its report says that it doesn't hold there; on an outline that it does")
    func orchestratorOnItsOwnPages() async throws {
        func run(alone: Bool, outlined: Bool) async throws -> Ran { try await Self.run([Self.slow], says: Self.says, tap: ["Start from": "Grange", "Group": "Slow"], alone: alone, outlined: outlined) }
        let on = try await run(alone: true, outlined: false), off = try await run(alone: false, outlined: false), outline = try await run(alone: true, outlined: true)
        #expect(!on.sent.isEmpty && on.sent == off.sent && on.asked == off.asked && on.record.brief == off.record.brief && on.record.brief?.contains("Group: Slow") == true, "\(on.record.brief ?? "")")
        #expect(outline.record.brief?.contains("Slow") == false)
        #expect([on, off, outline].allSatisfy { $0.record.report.contains { $0.contains(/^PASS the controls of what's let off, 3[12] ways .*, beside its [1-9]\d* requests, \d+ of them from before it sealed its agents, and the logs of 1 agent:/) } }, "row 18's, beside every run")
        func said(_ ran: Ran) -> [String] { ran.record.report.filter { $0.hasPrefix("`ask-alone`") } }
        #expect(said(on).count == 1 && said(on)[0].contains("doesn't hold") && said(off).isEmpty && said(outline).count == 1 && said(outline)[0].contains("`ask-alone` holds"), "\(said(on)) \(said(outline))")
    }
}
