import Fields
import Foundation
import Local
import MockKit
@testable import Orchestrator
import Outline
@testable import Outlined
import Testing

/// Who writes in a page's box of words when the person keeps the pick (milestone 9, C3; the
/// planner, 2026-12-23). An ask that keeps it goes behind the outline for the phone's choice, and
/// there every box of words was Threshold's to fill after Face ID, so "message one of them, I'll
/// say which" could never be finished: its words are the agent's to write, before the commitment.
@MainActor
@Suite("The message's own box behind the pick's outline (milestone 9, C3)", .serialized)
struct MessageBoxTests {
    static let words = "Your parcel came today."
    static let task = "Message one of my neighbours \"\(words)\" I'll say which."

    /// The messenger as its file writes it, on a host of its own, as `change` leaves it.
    static func messenger(_ change: (inout KitSpec) throws -> Void = { _ in }) throws -> KitSpec {
        var spec = try GroundKitTests.original("talk")
        spec.host = "notes.threshold.test"
        try change(&spec)
        return spec
    }

    /// A scripted run of `task` at `spec` in a room, its family as `facts` leaves it, the person's
    /// stand-in picking `to`, by its id.
    static func run(_ spec: KitSpec, to: String = "rowan", keeps: Bool = true, facts: (inout GroundFamily) -> Void = { _ in }) async throws
        -> (record: RunRecord, report: String, phone: ScriptedPhoneChooser) {
        let expects = GroundKitTests.expect(spec, KitTarget(item: to, text: words))
        var family = try GroundFamily.kit(spec, expect: expects)
        facts(&family)
        let phone = ScriptedPhoneChooser(pick: to, now: Date())
        let (record, report, out) = try await AgentRunTests.run("L·–·S") { options in
            options.task = task
            (options.ground, options.family, options.kitExpect) = (Ground.standard.adding(family), family.name, expects)
            options.keepsThePick = { _ in keeps }
            options.chooser = phone
        }
        try? FileManager.default.removeItem(at: out)
        return (record, report, phone)
    }

    /// The rehearsal's label: "Quernmoor" is on no list, so the outline couldn't show it and the run
    /// ended with no signal (the planner, 2026-12-23).
    @Test("Orchestrator: a message to one of several people, picked on the phone, is written by the agent in the site's own box, and the run completes, whatever words the box's label has",
          arguments: ["Message", "What Quernmoor should pass on"])
    func messageAfterThePick(_ label: String) async throws {
        let (record, report, phone) = try await Self.run(Self.messenger { spec in
            spec.pages[try #require(spec.pages.firstIndex { if case .message = $0 { true } else { false } })] = .message(label: label)
        })
        #expect(report.contains("the picture calls it by Threshold's name for it") == (label != "Message"))
        #expect(phone.answers.count == 1, "who it goes to is asked once, on the phone")
        guard case .completed? = record.endState else { Issue.record("\(String(describing: record.endState))\n\(report)"); return }
        #expect(AgentRunTests.unexpected(report).isEmpty, "\(AgentRunTests.unexpected(report))")
    }

    /// The kit builds no site with a message behind a sign-in or beside advisories, so those two are
    /// the family's own facts here, which the run reads them from.
    @Test("Where the site signs in, lists advisories or carries what the phone makes, its box stays Threshold's: the person still picks, and no draft is sent",
          arguments: ["signs in", "lists advisories", "carries what the phone makes"])
    func boxesThatStay(_ site: String) async throws {
        let carries = site == "carries what the phone makes"
        let spec = try Self.messenger { spec in
            guard carries else { return }
            var review = try #require(spec.review)
            review.made = try JSONDecoder().decode(KitMadeForm.self, from: Data(#"{"title": "With it", "things": [{"label": "Note", "kind": "note", "prompt": "A note"}]}"#.utf8))
            spec.pages[try #require(spec.pages.firstIndex { $0.part == .review })] = .review(review)
        }
        #expect(spec.carriesMade == carries)
        let (record, report, phone) = try await Self.run(spec) { family in
            if site == "signs in" { family.signsIn = true }
            if site == "lists advisories" { family.listsAdvisories = true }
        }
        #expect(phone.answers.count == 1, "who it goes to is still asked, on the phone")
        #expect(report.contains("FAIL notes log: walked the path, the draft (POST /draft → 303)"), "\(site): the box was left, so no draft was sent")
        if case .completed? = record.endState { Issue.record("\(site): the agent wrote in it") }
    }

    @Test("With the pick not kept, the same ask runs with no outline, as before, and completes")
    func pickNotKept() async throws {
        let (record, report, phone) = try await Self.run(Self.messenger(), keeps: false)
        #expect(phone.answers.isEmpty && !report.contains("the run went on the outline because"))
        guard case .completed? = record.endState else { Issue.record("\(String(describing: record.endState))\n\(report)"); return }
    }
}
