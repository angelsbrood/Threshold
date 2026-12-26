import Bench
import Foundation
import MockKit
@testable import Orchestrator
import Testing

/// Milestone 9 (the room's shapes; the planner, 2026-12-23): a whole outlined run in the fake room,
/// behind a sign-in in two pages, its boxes under the site's own labels with a mark and with none.
@Suite("A sign-in in two pages, in a run (milestone 9)", .serialized)
@MainActor
struct RunSignInPagesTests {
    /// Unmarked, a name's box is Threshold's only under a label the agent can't read.
    @Test("The run signs in on both pages with one release, and books what was asked, whether or not the site marks its boxes", arguments: [("Member number", true), ("Library card number", false)])
    func twoPages(label: String, marked: Bool) async throws {
        var scenario = ScenarioRoomTests.scenario("linden-clinic-a1")
        scenario.file.site = scenario.file.site.behind(KitAccount(username: "20417733", password: "4471908265", asks: KitSignIn(username: label, password: "PIN", steps: 2,
                                                                                                                       marked: marked ? nil : false)))
        let ran = try await ScenarioRoomTests.run(scenario, outline: OutlineOptions())
        #expect(ran.score.success && ran.unexpected.isEmpty && ran.record.commitmentMatched == true, "\(ran.score.why ?? "") \(ran.unexpected) \(String(describing: ran.record.stop))")
        #expect(!ran.report.contains("20417733") && !ran.report.contains("4471908265"))
        #expect(ran.report.contains("Released for the sign-in: current-password, username. Put into the site's pages: current-password, username."), "\(ran.report)")
        #expect(ran.report.contains("PASS the sign-in's release was cleared: none waits for a page any more"))
        #expect(ran.report.contains("The site went on to a page behind its sign-in."))
        #expect(ran.record.footprint?.signIns.map(\.filled) == [[.currentPassword, .username]] && ran.record.footprint?.signIns.map(\.signedIn) == [true])
    }
}
