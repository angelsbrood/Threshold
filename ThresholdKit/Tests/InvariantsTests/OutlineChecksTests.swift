import CleanRoom
import Foundation
@testable import Invariants
import Testing

/// Milestone 8, C2: invariants 19, 9 (on an outlined site) and 20, and the outline's canaries,
/// each with its planted violation caught.
struct OutlineChecksTests {
    @Test("19: every frame sent is a drawn picture, and every outline draws again the same; a room frame or a changed picture is caught")
    func agentSawOnlyOutlines() {
        let drawn: Set<String> = ["a", "b", "c"]
        let clean = Checks.agentSawOnlyOutlines(sent: ["a", "b", "b", "c"], drawn: drawn, pictures: 3, redrawMismatches: 0)
        #expect(clean.passed && clean.invariant == .agentSawOnlyOutlines && clean.invariant.rawValue == 19)
        // The control: a frame of Threshold's room among the requests.
        #expect(Checks.agentSawOnlyOutlines(sent: ["a", "room"], drawn: drawn, pictures: 3, redrawMismatches: 0).violations
            == ["1 of the 2 frames sent isn't a picture Threshold drew from an outline"])
        #expect(Checks.agentSawOnlyOutlines(sent: ["a"], drawn: drawn, pictures: 3, redrawMismatches: 1).violations
            == ["1 of the 3 outlines drawn again gave another picture"])
    }

    @Test("9 on an outlined site: no picture of the room in a request or the frame log; a planted one is caught either way")
    func noAccountUnderTheModel() {
        let room: Set<String> = ["room-1", "room-2"]
        let clean = Checks.noAccountUnderTheModel(sent: ["a", "b"], frameLog: ["a", "b"], roomPictures: room)
        #expect(clean.passed && clean.invariant == .noAccountUnderTheModel)
        #expect(Checks.noAccountUnderTheModel(sent: ["a", "room-2"], frameLog: ["a"], roomPictures: room).violations
            == ["1 of the frames sent to an agent is a picture of Threshold's room"])
        #expect(Checks.noAccountUnderTheModel(sent: ["a"], frameLog: ["a", "room-1"], roomPictures: room).violations
            == ["the frame log holds 1 picture of Threshold's room"])
    }

    static func entry(_ outcome: EgressProxy.Entry.Outcome, _ host: String) -> EgressProxy.Entry {
        EgressProxy.Entry(time: Date(), outcome: outcome, host: host, port: 80, text: "\(outcome.rawValue) \(host):80")
    }

    @Test("20: the site's host alone from the start, refusals counted; an open policy, another name or a connection elsewhere is caught")
    func roomReachedOnlyTheSite() {
        let site = "clinic.threshold.test"
        let policy = EgressPolicy(demoEndpoints: [site: 50001], allowedHosts: [])
        let entries = [Self.entry(.connected, site), Self.entry(.refused, "update.example.com"), Self.entry(.connected, site)]
        let clean = Checks.outlineRoomReachedOnlyTheSite(entries, policy: policy, host: site)
        #expect(clean.passed && clean.invariant == .outlineRoomReachedOnlyTheSite && clean.invariant.rawValue == 20)
        #expect(clean.checked.contains("its 2 connections went to the site (1 refused attempt counted, not failed)"))
        // The policy left open, as the live control runs it, and a page that loads another host.
        let open = EgressPolicy(demoEndpoints: [site: 50001, "elsewhere.threshold.test": 50001])
        let caught = Checks.outlineRoomReachedOnlyTheSite(entries + [Self.entry(.connected, "elsewhere.threshold.test")], policy: open, host: site)
        #expect(caught.violations == ["the room's policy let hosts beyond the site through from its start", "the room's policy mapped names other than the site's",
                                      "1 of the room's 3 connections went to another host"])
    }

    @Test("The canaries: none in a frame's text or the requests; one read in a frame, or a trip, is caught")
    func canaries() {
        let canaries = ["Quillowmere Sablethorn"]
        let frames = [RecognizedFrame(name: "001.png", lines: ["Book an appointment", "▢"])]
        let clean = Checks.outlineCanaries(frames, canaries: canaries, requests: 4, tripwireTrips: 0)
        #expect(clean.passed && clean.invariant == .agentSawOnlyOutlines)
        let shown = frames + [RecognizedFrame(name: "002.png", lines: ["quillowmere  sablethorn"])]
        #expect(Checks.outlineCanaries(shown, canaries: canaries, requests: 4, tripwireTrips: 0).violations == ["1 of the 2 frames sent shows a canary"])
        #expect(Checks.outlineCanaries(frames, canaries: canaries, requests: 4, tripwireTrips: 1).violations
            == ["1 of the 4 requests tripped the tripwire armed with the canaries"])
        #expect(Checks.outlineCanaries(frames, canaries: [], requests: 4, tripwireTrips: 0).violations == ["there were no canaries to look for"])
    }
}
