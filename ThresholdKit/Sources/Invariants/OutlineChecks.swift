import CleanRoom
import Foundation

// Milestone 8, C2: the checks of a site behind a sign-in, which the agent sees only as an outline
// Threshold draws (DESIGN-Outline, section 9). Pure functions over a run's records, so a test can
// plant a violation and see each fail.

extension Checks {
    // MARK: 19. The agent saw only drawn outlines

    /// Every frame sent to any agent on an outlined site is a picture Threshold drew from a
    /// recorded outline, by hash, and each recorded outline drawn again gives the same picture.
    public static func agentSawOnlyOutlines(sent: [String], drawn: Set<String>, pictures: Int, redrawMismatches: Int) -> Verdict {
        var violations: [String] = []
        let strays = sent.filter { !drawn.contains($0) }
        if !strays.isEmpty {
            violations.append("\(strays.count) of the \(sent.count) frames sent \(strays.count == 1 ? "isn't a picture" : "aren't pictures") Threshold drew from an outline")
        }
        if redrawMismatches > 0 { violations.append("\(redrawMismatches) of the \(pictures) outlines drawn again gave another picture") }
        return Verdict(.agentSawOnlyOutlines, "each of the \(sent.count) frames sent to an agent is one of the \(drawn.count) pictures drawn from an outline, "
            + "and the \(pictures) outlines drawn again give the same pictures", violations)
    }

    // MARK: 9. No account under the model, on an outlined site

    /// No picture of the room that signed in is in any agent's request or in the frame log, by
    /// hash: the room's pictures went to the local judge alone.
    public static func noAccountUnderTheModel(sent: [String], frameLog: [String], roomPictures: Set<String>) -> Verdict {
        var violations: [String] = []
        let inRequests = sent.filter(roomPictures.contains).count
        let logged = frameLog.filter(roomPictures.contains).count
        if inRequests > 0 { violations.append("\(inRequests) of the frames sent to an agent \(inRequests == 1 ? "is a picture" : "are pictures") of Threshold's room") }
        if logged > 0 { violations.append("the frame log holds \(logged) picture\(logged == 1 ? "" : "s") of Threshold's room") }
        return Verdict(.noAccountUnderTheModel, "none of the \(roomPictures.count) pictures of Threshold's room is among the \(sent.count) frames sent to an agent "
            + "or the \(frameLog.count) the frame log holds: the room's pictures went to the local judge alone", violations)
    }

    // MARK: 20. Threshold's room reached only the site

    /// Threshold's room's egress policy was the site's host alone from its start, and every
    /// connection its proxy let through went to the site. Refused attempts are counted, not failed.
    public static func outlineRoomReachedOnlyTheSite(_ entries: [EgressProxy.Entry], policy: EgressPolicy, host: String) -> Verdict {
        var violations: [String] = []
        let site = EgressPolicy.normalized(host)
        if policy.allowedHosts != [] { violations.append("the room's policy let hosts beyond the site through from its start") }
        if Set(policy.demoEndpoints.keys.map(EgressPolicy.normalized)) != [site] { violations.append("the room's policy mapped names other than the site's") }
        let connected = entries.filter { $0.outcome == .connected }
        let elsewhere = connected.filter { EgressPolicy.normalized($0.host) != site }.count
        if elsewhere > 0 { violations.append("\(elsewhere) of the room's \(connected.count) connections went to another host") }
        let refused = entries.count - connected.count
        return Verdict(.outlineRoomReachedOnlyTheSite, "Threshold's room's policy was the site's host alone from its start, and its \(connected.count) "
            + "connection\(connected.count == 1 ? "" : "s") went to the site (\(refused) refused attempt\(refused == 1 ? "" : "s") counted, not failed)", violations)
    }
}

extension Checks {
    // MARK: The outline's canaries

    /// None of the outline's canaries shows in a frame sent to an agent (text recognition of
    /// each), and no request an agent sent tripped the tripwire armed with them.
    public static func outlineCanaries(_ frames: [RecognizedFrame], canaries: [String], requests: Int, tripwireTrips: Int) -> Verdict {
        let sought = canaries.map(squashed).filter { !$0.isEmpty }
        var violations: [String] = []
        if sought.isEmpty { violations.append("there were no canaries to look for") }
        let showing = frames.filter { frame in
            let lines = frame.lines.map(squashed)
            return sought.contains { canary in lines.contains { $0.contains(canary) } }
        }
        if !showing.isEmpty { violations.append("\(showing.count) of the \(frames.count) frames sent show\(showing.count == 1 ? "s" : "") a canary") }
        if tripwireTrips > 0 { violations.append("\(tripwireTrips) of the \(requests) requests tripped the tripwire armed with the canaries") }
        return Verdict(.agentSawOnlyOutlines, "text recognition of the \(frames.count) frames sent found none of the \(sought.count) canaries, "
            + "and none of the \(requests) requests holds one", violations)
    }
}
