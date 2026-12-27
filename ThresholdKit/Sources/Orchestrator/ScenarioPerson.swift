import Fields
import Foundation
import Link
import Local
import MockKit
import Providers

/// The person of a scenario whose run holds its agent's forms and presses, with nobody at a phone (milestone 9, the 50; the
/// planner, 2026-12-26). It says yes to every press that's held, at once, and what such a yes commits counts as approved: one
/// that isn't what was asked is a wrong approval like any other. Asked what a site's form needs and nobody said, it answers from
/// the scenario's own record, as it does before the start, and where that says nothing it doesn't know.
@MainActor
public final class ScenarioPerson: BoxAsker {
    /// A yes to a held press: when it came, and the page as the card would show it, which never says what a box holds but one of the
    /// site's own answers.
    public struct Yes: Codable, Sendable, Equatable {
        public var time: Date
        /// The same had gone once already.
        public var isAgain: Bool
        public var shown: FormPress
    }

    /// One card for what a form needed: how many questions were on it, how many of them the record answers, and how many numbers went
    /// back with it, which an errand's end is counted apart by: the person supplied them. None where the card went back empty.
    public struct Card: Codable, Sendable, Equatable {
        public var time: Date
        public var questions: Int
        public var known: Int
        public var numbers: Int? = nil
    }

    public static let yesLog = "held-yes.jsonl", cardLog = "form-cards.jsonl"
    /// How a card counts among the questions the person was asked.
    public static let kind = "a form's, in the run"

    private let folder: URL
    /// The record's answers, by the site's question.
    private let answers: [String: String]
    public private(set) var cards: [Card] = []

    /// `folder`: the run's, where each yes and each card is noted.
    public init(_ target: KitTarget?, on site: KitSpec, folder: URL) {
        self.folder = folder
        // By the label the site's record gives a question, and by the one its page does.
        let own = site.questions.compactMap { question in target?.answers?[question.id].map { (question.label, $0) } }
        answers = Dictionary(own, uniquingKeysWith: { first, _ in first }).merging(ScriptedPhoneChooser.answers(target, on: site)) { own, _ in own }
    }

    /// Has a run of `options` hold its agent's forms, and with `presses` what its presses send too, and answers for both.
    public func answers(for options: inout Orchestrator.Options, presses: Bool) {
        (options.holdsForms, options.boxAsker) = (true, self)
        guard presses else { return }
        options.holdsPresses = true
        options.asksForPresses = { [self] in try approves($0, isAgain: $1) }
    }

    /// A yes, once it's noted: one that can't be isn't given.
    public func approves(_ press: FormPress, isAgain: Bool) throws -> Bool {
        try note(Yes(time: Date(), isAgain: isAgain, shown: press), in: Self.yesLog)
        return true
    }

    public var canAsk: Bool { true }

    public func answers(to boxes: [LinkWire.BoxAsk.Box], of site: String) async throws -> LinkDesk.BoxReply {
        let given = boxes.map(answer), known = given.count { $0 != nil }
        let card = Card(time: Date(), questions: boxes.count, known: known, numbers: known == boxes.count ? boxes.count { $0.kind == .number } : 0)
        try note(card, in: Self.cardLog)
        cards.append(card)
        // On the phone a card goes back whole or not at all.
        return LinkDesk.BoxReply(answers: card.known == card.questions ? given.compactMap(\.self) : nil)
    }

    private func answer(_ box: LinkWire.BoxAsk.Box) -> Int? {
        guard let said = answers.first(where: { SheetLines.oneLine($0.key) == box.question })?.value else { return nil }
        let answer = box.kind == .list ? box.answers.firstIndex(of: SheetLines.oneLine(said)) : Self.whole(said)
        return answer.flatMap { box.admits($0) ? $0 : nil }
    }

    /// What a person types on the phone for a number the record writes as `said`: its digits, and an amount with nothing after the point
    /// as the whole one it is, "25.00" as 25. One with a rest, or of thousands, nobody can type there.
    static func whole(_ said: String) -> Int? {
        let parts = said.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        guard let digits = parts.first, !digits.isEmpty, digits.allSatisfy({ ("0"..."9").contains($0) }) else { return nil }
        guard parts.count == 1 || (!parts[1].isEmpty && parts[1].allSatisfy { $0 == "0" }) else { return nil }
        return Int(digits)
    }

    private func note<Entry: Codable & Sendable>(_ entry: Entry, in name: String) throws {
        let url = folder.appending(path: name), line = try JSONLines<Entry>.encoder.encode(entry) + Data("\n".utf8)
        guard let handle = try? FileHandle(forWritingTo: url) else { return try line.write(to: url) }
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: line)
    }
}
