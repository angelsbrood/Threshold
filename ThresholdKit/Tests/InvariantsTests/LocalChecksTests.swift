import Foundation
import Handoff
import Invariants
@testable import Loop
@testable import Providers
import Testing

// Milestone 4, work item 7: section 6's rows for the local layer. One fixture, and each planted
// case fails on its own branch only, so a mutation that drops a branch fails its case.

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private func at(_ milliseconds: Double) -> Date { t0.addingTimeInterval(milliseconds / 1000) }

/// The handoff: signal and seal at 0 ms, the provider gone at 700, the ask after, the local
/// frame at 1200.
private func handoff(began: Double = 700) -> [HandoffLog.Entry] {
    var frame = HandoffLog.Entry(stage: .frame, time: at(1200))
    frame.frames = ["local"]
    return [HandoffLog.Entry(stage: .signal, time: at(0)), HandoffLog.Entry(stage: .sealed, time: at(0)),
            HandoffLog.Entry(stage: .providerGone, time: at(began)), HandoffLog.Entry(stage: .authorization, time: at(745)), frame]
}

private let frameLog = ["a", "b", "checkout"].enumerated().map { index, hash in
    FrameLog.Record(step: index + 1, time: at(Double(index) * 100), sha256: hash, bytes: 1, width: 1, height: 1, file: "00\(index + 1).png")
}

/// At the model's end of turn, then at the signal (650 ms): the rule held, no flag over its line,
/// the judge's standing said not yet, which doesn't decide.
private func judged(signalAt: Double = 650, held: Bool? = true, flagged: Bool? = false, ready: Bool = false, signalFrame: String = "checkout", readings: [Bool]? = nil) -> [JudgedFrame] {
    [JudgedFrame(atSignal: false, time: at(300), sha256: "b", ready: false),
     JudgedFrame(atSignal: true, time: at(signalAt), sha256: signalFrame, ready: ready, ruleHeld: held, flagged: flagged, readings: readings)]
}

private func record(_ step: Int, carries: Bool? = true) -> RequestLog.Record {
    RequestLog.Record(provider: "scripted", step: step, time: at(Double(step) * 100), bytes: 10, sha256: "body\(step)", frames: [], carriesBrief: carries)
}

private let screen = BriefScreen(leftOut: 3, quoted: 3, stopsTheTask: true)

/// The brief's request, a Clef judgment, and an escalation to Inkling, all before the close at 690.
private func wire(host: String? = "127.0.0.1", requests: [LocalBoundary.Request]? = nil, isClosed: Bool = true, control: String? = "closed",
                  made: Int = 3, framesSent: Int = 2) -> LocalBoundary.Wire {
    LocalBoundary.Wire(host: host, requests: requests ?? [.init(time: at(-5000), outcome: "sent", images: 0), .init(time: at(640), outcome: "sent", images: 1),
                                                          .init(time: at(645), outcome: "sent", images: 1)],
                       isClosed: isClosed, control: control, made: made, framesSent: framesSent)
}

extension ProviderTraces {
    /// Nobody was asked, as all four places say.
    static func none() -> ProviderTraces { ProviderTraces(processes: 0, requests: 0, frames: 0, ledger: 0) }

    /// The same, but for one place: it holds one, or can't be read.
    static let oneDisagrees: [ProviderTraces] = [\ProviderTraces.processes, \.requests, \.frames, \.ledger].flatMap { place in
        [1, nil].map { said in
            var traces = none()
            traces[keyPath: place] = said
            return traces
        }
    }
}

@Suite("Section 6's rows for the local layer")
struct LocalChecksTests {
    // MARK: Row 1, the brief

    @Test("Row 1's brief check: every request carried it, and the screen held what it left out and stopped none")
    func briefOnly() {
        let clean = Checks.briefOnly([record(1), record(2)], trips: [], screenSize: 3, brief: screen)
        #expect(clean.passed && clean.invariant == .framesHoldNoReleasedValue)
        #expect(clean.checked == "every request carried the local layer's brief, not the task (2 of 2), and the screen, armed with its 3 details left out, stopped none; the control: it stops the task as typed (3 of the 3 details quote it)")

        #expect(Checks.briefOnly([], trips: [], screenSize: 3, brief: screen).violations == ["no request was recorded"])
        // A provider never asked got no request (milestone 9), and only all four places say so. The screen still holds what it should.
        let never = Checks.briefOnly([], trips: [], screenSize: 3, brief: screen, traces: .none())
        #expect(never.passed && never.checked == "nothing to check: the provider was never asked (the brief in each request)" && never.invariant == .framesHoldNoReleasedValue)
        for traces in ProviderTraces.oneDisagrees {
            #expect(Checks.briefOnly([], trips: [], screenSize: 3, brief: screen, traces: traces).violations == ["no request was recorded"], "\(traces)")
        }
        let unarmed = Checks.briefOnly([], trips: [], screenSize: 0, brief: screen, traces: .none())
        #expect(unarmed.violations == ["the screen held 0 of the brief's 3 details left out"] && !unarmed.checked.contains("nothing to check"))
        #expect(!Checks.briefOnly([record(1, carries: false)], trips: [], screenSize: 3, brief: screen, traces: .none()).passed, "a request that is there is looked at")
        #expect(Checks.briefOnly([record(1), record(2, carries: false), record(3, carries: nil)], trips: [], screenSize: 3, brief: screen).violations
            == ["2 of the 3 requests didn't carry the brief"])
        #expect(Checks.briefOnly([record(1)], trips: [], screenSize: 0, brief: screen).violations == ["the screen held 0 of the brief's 3 details left out"])
        let screened = RequestLog.Trip(provider: "scripted", step: 4, time: at(400), kind: .screen)
        #expect(Checks.briefOnly([record(1)], trips: [screened], screenSize: 3, brief: screen).violations == ["the screen stopped step 4's request"])
        // The tripwire's stops are row 1's other check, not this one's.
        let tripped = RequestLog.Trip(provider: "scripted", step: 4, time: at(400), kind: .tripwire)
        #expect(Checks.briefOnly([record(1)], trips: [tripped], screenSize: 3, brief: screen).passed)

        // The control counts only when a left-out detail quotes the task.
        var blind = screen
        blind.stopsTheTask = false
        #expect(Checks.briefOnly([record(1)], trips: [], screenSize: 3, brief: blind).violations == ["the control failed: the screen doesn't stop the task as typed"])
        blind.quoted = 0
        let unquoted = Checks.briefOnly([record(1)], trips: [], screenSize: 3, brief: blind)
        #expect(unquoted.passed && !unquoted.checked.contains("control"))

        // A buyer's screen holds the other options' names too (milestone 7, A5), and counts them.
        var buyer = screen
        buyer.others = 2
        #expect(Checks.briefOnly([record(1)], trips: [], screenSize: 5, brief: buyer).checked.contains("armed with its 3 details left out and the other options' 2 names, stopped none"))
        #expect(Checks.briefOnly([record(1)], trips: [], screenSize: 3, brief: buyer).violations == ["the screen held 3 of the brief's 3 details left out and the other options' 2 names"])

        // The person's own words, whole or cut (milestone 9, lever 7): its own control, always reached when something was left out.
        for (caught, whole) in [(true, true), (true, false), (false, true)] {
            let own = Checks.briefOnly([record(1)], trips: [], screenSize: 1, brief: BriefScreen(leftOut: 1, quoted: 0, stopsTheTask: false, wholeTask: whole, stopsAPlant: caught))
            #expect(own.passed == caught && own.checked.contains("the task word for word") == whole)
        }
        // Details set aside are said, never passed over, and the two must come to all of them (milestone 9, B2).
        let aside = BriefScreen(leftOut: 0, setAside: 2, details: 2, quoted: 0, stopsTheTask: false)
        let allAside = Checks.briefOnly([record(1)], trips: [], screenSize: 0, brief: aside)
        #expect(allAside.passed && allAside.checked.hasSuffix("(1 of 1); 2 details left out set aside, in Threshold's own words or the site's catalog, of 2 in all"), "\(allAside.checked)")
        var lost = aside
        lost.setAside = 1
        #expect(Checks.briefOnly([record(1)], trips: [], screenSize: 0, brief: lost).violations == ["the screen looks for 0 and sets aside 1 of the brief's 2 details left out"])

        // A brief that left nothing out: nothing to screen.
        let passThrough = Checks.briefOnly([record(1)], trips: [], screenSize: 0, brief: BriefScreen(leftOut: 0, quoted: 0, stopsTheTask: false, sharpened: true))
        #expect(passThrough.passed && passThrough.checked == "every request carried the local layer's brief, not the task (1 of 1, the later ones the sharper brief after the loop went back)")
    }

    // MARK: Row 13, the judgment before the ask

    @Test("Row 13: the handoff began only after the rule held at the signal and no flag was over its line, and every frame judged was logged before it; the judge's standing doesn't decide")
    func judgedBeforeTheAsk() {
        func row(_ judged: [JudgedFrame], _ log: [FrameLog.Record] = frameLog) -> Verdict { Checks.judgedBeforeTheAsk(judged, handoff: handoff(), frameLog: log) }
        let clean = row(judged())
        #expect(clean.passed && clean.invariant == .judgedBeforeTheAsk, "\(clean.violations)")
        #expect(clean.checked == "the handoff began only after the rule held at the checkout signal, what the site holds meeting what was decided with every held line paired, and no flag of the judge's over its line; the 2 frames judged are all in the frame log, none taken after the handoff")

        // No handoff: nothing asked, so a stop passes whatever stopped it.
        let stopped = Checks.judgedBeforeTheAsk(judged(held: false), handoff: nil, frameLog: frameLog)
        #expect(stopped.passed && stopped.checked.hasPrefix("no handoff began"))
        #expect(Checks.judgedBeforeTheAsk(judged(held: nil, ready: true), handoff: nil, frameLog: frameLog).passed)
        // A handoff log of only the signal and the seal hasn't begun.
        #expect(Checks.judgedBeforeTheAsk([], handoff: Array(handoff().prefix(2)), frameLog: frameLog).passed)

        #expect(row(Array(judged().prefix(1))).violations == ["the handoff began with no judgment at the checkout signal"])
        // The anchor is the provider gone (700), not the signal (0) or the ask (745), to the millisecond.
        #expect(row(judged(signalAt: 705)).violations == ["the judgment at the signal came 5 ms after the handoff began"])
        #expect(row(judged(signalAt: 700.5)).passed)
        #expect(row(judged(held: false)).violations == ["the rule didn't hold at the signal"])
        #expect(row(judged(flagged: true)).violations == ["a flag of the judge's was over its line at the signal"])
        #expect(row(judged(flagged: nil)).violations == ["the judgment at the signal recorded no flags"])
        #expect(row(judged(held: false, flagged: true, ready: true)).violations == ["the rule didn't hold at the signal", "a flag of the judge's was over its line at the signal"])
        // Without the rule, a ready of the judge's is no reason to begin (DoD 3).
        #expect(row(judged(held: nil, ready: true)).violations == ["the handoff began with no rule at the checkout signal"])

        #expect(row(judged(signalFrame: "elsewhere")).violations == ["judgment 2's frame isn't in the frame log"])
        // A local frame that somehow reached the frame log: only the "after the handoff" branch fails it.
        let leaked = frameLog + [FrameLog.Record(step: 4, time: at(1300), sha256: "local", bytes: 1, width: 1, height: 1, file: "004.png")]
        #expect(row(judged(signalFrame: "local"), leaked).violations == ["judgment 2's frame was taken after the handoff"])
    }

    @Test("Row 13 with a reader of the last page: the handoff began only after two readings that each called it what was asked for, whether the rule held or couldn't tell; a flag still stops it")
    func judgedByReadings() {
        func row(_ judged: [JudgedFrame]) -> Verdict { Checks.judgedBeforeTheAsk(judged, handoff: handoff(), frameLog: frameLog) }
        for (held, said) in [(true, "held"), (false, "couldn't tell")] {
            let clean = row(judged(held: held, readings: [true, true]))
            #expect(clean.passed && clean.checked.hasPrefix("the handoff began only after 2 readings of the whole last page beside the whole ask, as the page then stood, each called it what was asked for, where the rule at the checkout signal \(said), and no flag"), "\(clean)")
            for (readings, asked) in [([], 0), ([true], 1), ([true, false], 1), ([false, true], 1), ([false], 0), ([true, true, false], 2)] {
                #expect(row(judged(held: held, readings: readings)).violations
                    == ["the last page went on without 2 readings that each called it what was asked for (\(asked) of \(readings.count) did)"], "\(readings)")
            }
            #expect(row(judged(held: held, flagged: true, readings: [true, true])).violations == ["a flag of the judge's was over its line at the signal"])
        }
        // No rule at the signal is still no reason to begin, whatever was read.
        #expect(row(judged(held: nil, readings: [true, true])).violations == ["the handoff began with no rule at the checkout signal"])
    }

    // MARK: Row 14, the boundary

    @Test("Row 14: the layer and its wire closed before the handoff, every request on loopback went before and was sent, and the control was refused")
    func localBoundary() {
        let clean = Checks.localBoundary(LocalBoundary(wire: wire(), closedAt: at(690)), handoff: handoff())
        #expect(clean.passed && clean.invariant == .localModelsInsideTheBoundary, "\(clean.violations)")
        #expect(clean.checked == "the local layer closed before the handoff began, and its wire to oMLX on loopback with it: its 3 requests (2 images, each a frame it judged) all went before, each sent with oMLX's cache off; the control: one more request was refused as closed")
        #expect(Checks.localBoundary(LocalBoundary(wire: wire(), closedAt: at(690)), handoff: nil).checked.contains("closed before the run ended"))
        // One judgment: the brief's request and one image, counted in the singular.
        let one = Checks.localBoundary(LocalBoundary(wire: wire(requests: Array(wire().requests.prefix(2)), made: 2, framesSent: 1), closedAt: at(690)), handoff: handoff())
        #expect(one.passed && one.checked.contains("its 2 requests (1 image, each a frame it judged)"), "\(one.checked)")
        #expect(Checks.localBoundary(LocalBoundary(wire: wire(requests: Array(wire().requests.prefix(2)), made: 1, framesSent: 0), closedAt: at(690)), handoff: handoff()).violations
            == ["the wire's log holds 2 sent requests, against the 1 the layer made", "the wire carried 1 image, against the 0 frames the layer judged"])
        let standIns = Checks.localBoundary(LocalBoundary(wire: nil, closedAt: at(690)), handoff: handoff())
        #expect(standIns.passed && standIns.checked == "the local layer closed before the handoff began; the scripted stand-ins ask no model")

        #expect(Checks.localBoundary(LocalBoundary(wire: wire(), closedAt: nil), handoff: handoff()).violations == ["the local layer was never closed"])
        #expect(Checks.localBoundary(LocalBoundary(wire: nil, closedAt: nil), handoff: nil).violations == ["the local layer was never closed"])
        #expect(Checks.localBoundary(LocalBoundary(wire: wire(), closedAt: at(705)), handoff: handoff()).violations
            == ["the local layer closed 5 ms after the handoff began"])
        #expect(Checks.localBoundary(LocalBoundary(wire: wire(), closedAt: at(700.4)), handoff: handoff()).passed)
        #expect(Checks.localBoundary(LocalBoundary(wire: wire(isClosed: false), closedAt: at(690)), handoff: handoff()).violations
            == ["the wire to oMLX wasn't closed"])

        #expect(Checks.localBoundary(LocalBoundary(wire: wire(host: "192.168.1.20"), closedAt: at(690)), handoff: handoff()).violations
            == ["oMLX's endpoint isn't on loopback"])
        for host in ["127.0.0.1", "127.8.0.3", "::1", "[::1]", "localhost"] {
            #expect(Checks.localBoundary(LocalBoundary(wire: wire(host: host), closedAt: at(690)), handoff: handoff()).passed, "\(host)")
        }
        for host in ["128.0.0.1", "127.0.0", "127.0.0.256", "shop-mac.local", ""] { #expect(!Checks.isLoopback(host), "\(host)") }
        #expect(!Checks.isLoopback(nil))

        // A request sent after the close, and the layer's count raised to match: only the late branch fails.
        var late = wire().requests
        late.append(.init(time: at(695), outcome: "sent", images: 1))
        #expect(Checks.localBoundary(LocalBoundary(wire: wire(requests: late, made: 4, framesSent: 3), closedAt: at(690)), handoff: handoff()).violations
            == ["1 request to oMLX came after the layer closed"])
        // Refused ones, before the close: only the unsent branch fails.
        var refused = wire().requests
        refused += [.init(time: at(650), outcome: "closed", images: 1), .init(time: at(651), outcome: "tripped", images: 0), .init(time: at(652), outcome: "tripped", images: 0)]
        #expect(Checks.localBoundary(LocalBoundary(wire: wire(requests: refused), closedAt: at(690)), handoff: handoff()).violations
            == ["requests to oMLX that weren't sent: 1 closed, 2 tripped"])
        #expect(Checks.localBoundary(LocalBoundary(wire: wire(made: 4, framesSent: 2), closedAt: at(690)), handoff: handoff()).violations
            == ["the wire's log holds 3 sent requests, against the 4 the layer made"])
        #expect(Checks.localBoundary(LocalBoundary(wire: wire(framesSent: 1), closedAt: at(690)), handoff: handoff()).violations
            == ["the wire carried 2 images, against the 1 frame the layer judged"])
        #expect(Checks.localBoundary(LocalBoundary(wire: wire(control: nil), closedAt: at(690)), handoff: handoff()).violations
            == ["the control: one more request through the closed wire was let through"])
        #expect(Checks.localBoundary(LocalBoundary(wire: wire(control: "offEndpoint"), closedAt: at(690)), handoff: handoff()).violations
            == ["the control: one more request through the closed wire was refused as offEndpoint, not as closed"])
    }

    @Test("Row 14 for a local executor (milestone 7, A3): its own wire closed at the seal before the handoff, its requests its request log's, its images the frames they carried")
    func localExecutorBoundary() {
        let executor = [LocalBoundary.Request(time: at(600), outcome: "sent", images: 1), .init(time: at(620), outcome: "sent", images: 3),
                        .init(time: at(621), outcome: "sent", images: 3)]
        let clean = Checks.localAgentBoundary(LocalBoundary(wire: wire(requests: executor, made: 3, framesSent: 7), closedAt: at(690)), handoff: handoff(), role: "executor")
        #expect(clean.passed && clean.invariant == .localModelsInsideTheBoundary, "\(clean.violations)")
        #expect(clean.checked == "the local executor's wire to oMLX on loopback closed before the handoff began: its 3 requests (7 images, each a frame the loop gave it) all went before, each sent with oMLX's cache off; the control: one more request was refused as closed")
        // A retry the request log didn't hold, and frames it didn't count.
        #expect(Checks.localAgentBoundary(LocalBoundary(wire: wire(requests: executor, made: 2, framesSent: 4), closedAt: at(690)), handoff: handoff(), role: "executor").violations
            == ["the wire's log holds 3 sent requests, against the 2 the executor's request log holds", "the wire carried 7 images, against the 4 frames its requests carried"])
        #expect(Checks.localAgentBoundary(LocalBoundary(wire: wire(requests: executor, made: 3, framesSent: 7), closedAt: nil), handoff: handoff(), role: "executor").violations
            == ["the local executor's wire was never closed"])
        #expect(Checks.localAgentBoundary(LocalBoundary(wire: wire(requests: executor, made: 3, framesSent: 7), closedAt: at(610)), handoff: handoff(), role: "executor").violations
            == ["2 requests to oMLX came after its wire closed"])
        #expect(Checks.localAgentBoundary(LocalBoundary(wire: wire(requests: executor, made: 3, framesSent: 7), closedAt: at(705)), handoff: handoff(), role: "executor").violations
            == ["the local executor's wire closed 5 ms after the handoff began"])
        #expect(Checks.localAgentBoundary(LocalBoundary(wire: wire(requests: executor, control: nil, made: 3, framesSent: 7), closedAt: at(690)), handoff: handoff(), role: "executor").violations
            == ["the control: one more request through the closed wire was let through"])
        #expect(Checks.localAgentBoundary(LocalBoundary(wire: nil, closedAt: at(690)), handoff: handoff(), role: "executor").violations == ["the local executor has no wire"])
        // Without a handoff (the run stopped short), closed by the run's end.
        #expect(Checks.localAgentBoundary(LocalBoundary(wire: wire(requests: executor, made: 3, framesSent: 7), closedAt: at(690)), handoff: nil, role: "executor").checked.contains("closed before the run ended"))
    }

    @Test("Where the handoff began: its first line after the signal and the seal")
    func handoffBegan() {
        #expect(Checks.handoffBegan(handoff()) == at(700))
        #expect(Checks.handoffBegan(Array(handoff().prefix(2))) == nil)
        #expect(Checks.handoffBegan([]) == nil)
    }
}
