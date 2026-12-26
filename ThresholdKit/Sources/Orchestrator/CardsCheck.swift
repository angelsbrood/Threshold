import Fields
import Foundation
import Link

/// The sitting's read of the phone's cards (milestone 8, B3): each phone run's card, found in the
/// phone's own card store by its task's id (the report's `card:` note, which `PhoneTask` writes),
/// and what the card says the task did, checked against what the run's site confirmed from its own
/// records: a commitment and its reference, and an answer's rows. Its lines quote
/// only the report's words, which name no value, and the card's state and counts.
public enum CardsCheck {
    /// One card as the phone keeps it in `cards.json` (the app's `CardStore.Kept`): the rest of
    /// each entry isn't read.
    private struct Kept: Decodable {
        var card: LinkWire.Card
    }

    /// The cards in the phone's `cards.json`, read as its app reads them (`KeptCards`), a card kept
    /// by an earlier version included.
    public static func cards(_ data: Data) throws -> [LinkWire.Card] {
        try KeptCards.read(Kept.self, from: data).kept.map(\.card)
    }

    /// One run's checks: each line passed or not, and the notes that are neither.
    public struct Verdict: Sendable {
        public var lines: [String] = []
        public var failures = 0

        mutating func check(_ passed: Bool, _ text: String) {
            lines.append("\(passed ? "PASS" : "FAIL") \(text)")
            if !passed { failures += 1 }
        }

        mutating func note(_ text: String) {
            lines.append(text)
        }

        /// Another verdict's lines and failures, after these.
        mutating func add(_ other: Verdict) {
            lines += other.lines
            failures += other.failures
        }
    }

    /// The run in `folder`, from its `report.txt`.
    public static func check(run folder: URL, cards: [LinkWire.Card]) -> Verdict {
        guard let report = try? String(contentsOf: folder.appending(path: "report.txt"), encoding: .utf8) else {
            var verdict = Verdict()
            verdict.check(false, "the run has no report")
            return verdict
        }
        return check(report: report, cards: cards)
    }

    /// The run whose report is `report`.
    public static func check(report: String, cards: [LinkWire.Card]) -> Verdict {
        var verdict = Verdict()
        let lines = report.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        func after(_ prefix: String) -> String? {
            lines.first { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
        }
        guard let id = after("card: ").flatMap({ UUID(uuidString: $0.trimmingCharacters(in: .whitespaces)) }) else {
            verdict.check(false, "the report names no card: a run from before milestone 8, or not the iPhone's")
            return verdict
        }
        let matching = cards.filter { $0.id == id }
        verdict.check(matching.count == 1, "the phone keeps \(matching.count) card\(matching.count == 1 ? "" : "s") with the task's id (one expected)")
        guard matching.count == 1, let card = matching.first else { return verdict }
        let fails = lines.filter { $0.hasPrefix("FAIL ") }.count
        if lines.contains(where: { $0.hasPrefix("PASS the local layer routed the ask before anything was sent: ") }) {
            // None of the site book's sites fit (milestone 8, B2): nothing was sent, and the card
            // says Threshold can't do this yet.
            verdict.check(fails == 0 && card.state == .refused && card.reason == .noSite && card.footprint == nil,
                          "the card is \(card.state.rawValue), \(card.reason?.rawValue ?? "with no reason"), \(card.footprint == nil ? "without" : "with") a footprint, as the run routed to no site (its report has \(fails) FAIL)")
            return verdict
        }
        if lines.contains(where: { $0.hasPrefix("PASS " + RunDepends.check) }) {
            // What to do depended on something open: nothing was sent, and the card asks which.
            verdict.check(fails == 0 && card.state == .refused && card.reason == .depends && card.footprint == nil,
                          "the card is \(card.state.rawValue), \(card.reason?.rawValue ?? "with no reason"), \(card.footprint == nil ? "without" : "with") a footprint, as the ask depended on something open (its report has \(fails) FAIL)")
            return verdict
        }
        let footprint = card.footprint
        verdict.check(fails == 0 && footprint?.checksPassed == true,
                      "the run's report has \(fails) FAIL, and the card says its checks \(footprint?.checksPassed == true ? "passed" : "didn't pass")")
        let agents = footprint?.agents ?? []
        verdict.check(!agents.isEmpty && agents.allSatisfy(\.sawNoValue),
                      "the card names \(agents.count) agent\(agents.count == 1 ? "" : "s"), \(agents.filter(\.sawNoValue).count) of them saw no value")
        // The site the run opened, as the report names it: "<family>: 127.0.0.1:<port> as <host>".
        let host = lines.lazy.compactMap { line -> String? in
            guard line.hasPrefix(" ") == false, let range = line.range(of: " as "), line[..<range.lowerBound].contains(": 127.0.0.1:") else { return nil }
            return String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces)
        }.first
        let releases = footprint?.releases ?? []
        if let answered = after("the run found its answer: ") {
            // An answer: its rows from the site's own records, and nothing released.
            let answer = answered.components(separatedBy: "; nothing was asked").first ?? answered
            verdict.check(card.state == .completed, "the card is \(card.state.rawValue), as the run answered")
            verdict.check(footprint?.answer?.description == answer && releases.isEmpty,
                          "the card's answer is the one the site's records hold (\(answer)), with \(releases.count) release\(releases.count == 1 ? "" : "s")")
            return verdict
        }
        if lines.contains(where: { $0.hasSuffix("the card says \"\(Judged.Reason.leftAlone.card)\"") }) {
            // Nothing to do, by what the site showed: nothing released, and the site's own words for it on the card.
            verdict.check(card.state == .completed && card.reason == .leftAlone && releases.isEmpty,
                          "the card is \(card.state.rawValue), \(card.reason?.rawValue ?? "with no reason"), with \(releases.count) release\(releases.count == 1 ? "" : "s"), as the run left it alone")
            verdict.check(footprint?.shown?.isEmpty == false, "the card holds \(footprint?.shown?.count ?? 0) of the site's own lines that say so")
            return verdict
        }
        guard let confirmed = lines.lazy.compactMap({ line -> (family: String, commitment: String)? in
            guard line.hasPrefix("PASS the "), let range = line.range(of: " endpoint's confirmation is the commitment approved: ") else { return nil }
            return (String(line[line.index(line.startIndex, offsetBy: 9)..<range.lowerBound]), String(line[range.upperBound...]))
        }).first, let recorded = lines.lazy.compactMap({ line -> String? in
            guard line.hasPrefix("PASS one confirmation in the "), let range = line.range(of: " endpoint's record, "),
                  let end = line.range(of: ", read from the record", range: range.upperBound..<line.endIndex) else { return nil }
            return String(line[range.upperBound..<end.lowerBound])
        }).first else {
            verdict.check(false, "the report holds no confirmation from the site's records: the run didn't commit to anything (the card is \(card.state.rawValue))")
            return verdict
        }
        // A commitment: the reference, and the one release whose commitment the site's records
        // confirmed. A task may release more than once, such as a sign-in before its commitment
        // (milestone 8, C7): each release with Face ID, and exactly one of them the commitment
        // confirmed, whatever the others are.
        let confirming = releases.filter { $0.commitment?.description == confirmed.commitment }
        let release = confirming.count == 1 ? confirming.first : releases.last
        verdict.check(card.state == .completed && card.result == recorded,
                      "the card is \(card.state.rawValue), with the reference the \(confirmed.family) site's record holds")
        let withFaceID = releases.filter(\.faceID).count
        verdict.check(!releases.isEmpty && withFaceID == releases.count,
                      "the card holds \(releases.count) release\(releases.count == 1 ? "" : "s"), \(withFaceID) with Face ID")
        verdict.check(confirming.count == 1,
                      "the card's commitment is the one the site's records confirmed\(confirming.count > 1 ? ", in \(confirming.count) releases" : ""): \(confirmed.commitment)")
        let sentTo = release.flatMap { URL(string: $0.endpoint)?.host() }
        verdict.check(sentTo != nil && sentTo == host, "the card's release went to \(sentTo ?? "no host"), the site the run opened (\(host ?? "none named"))")
        return verdict
    }
}
