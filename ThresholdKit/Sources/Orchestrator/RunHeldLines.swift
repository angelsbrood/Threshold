import Facts
import Foundation
import Local

extension RunBrief.Decided {
    /// Has the judge read a brief the check would let go, in the person's or a note's words, beside what
    /// was left out (milestone 9, B2; the second review, 2026-12-23): the task line, and each line's label,
    /// which the writer made up and nothing else reads, and its detail. It only takes from the brief. A
    /// task line that tells of someone gives way to the fixed sentence, and what it was to carry gets a
    /// line; a label that does, to the type's name, for the brief alone; a detail that does is left out, and
    /// looked for as the others are, so it can still stop the brief. The words of a text the person dictated
    /// are theirs to say, so only its label can be held. The rule keeps the act and the labels as they were.
    mutating func hold(on site: NeedsSite, dictated: inout DictatedLines, judge: any FactNeeds) async throws {
        let theirs = facts.indices.filter { switch facts[$0].source { case .ask, .entry: true; default: false } }
        let carried = action == nil ? [] : theirs.filter { needs[$0].answer == .taskLine }
        let read = (theirs.filter { needs[$0].answer == .line || needs[$0].answer == .tells } + carried).sorted()
        var site = site
        site.task = action.flatMap { FactBrief.taskLine($0) }
        guard !read.isEmpty || site.task != nil else { return }
        let found = try await judge.reads(read.map { facts[$0] }, left: brief(site: nil, ending: "").dropped, site: site)
        lineRequests = 1
        taskGoes = found.task
        if taskHeld { action = nil }
        for (index, line) in zip(read, found.lines) {
            if carried.contains(index) {
                guard taskHeld else { continue }
                needs[index] = Need(line: 1)
            }
            needs[index].read = dictated.facts.contains(index) ? line.ofItsLabel : line
        }
        dictated.lines = dictated.facts.sorted().map { FactBrief.named(facts[$0], needs[$0]) }.map { BookLine(label: "\($0.label):", text: FactLines.said($0)) }
    }

    /// The likelier of the judge's two answers goes; a tie doesn't.
    var taskHeld: Bool { taskGoes.map { $0 <= 0.5 } ?? false }
}

extension RunBrief {
    /// What the judge made of the brief it read, in counts, for a pass's report; nil for one it didn't read.
    var reading: BriefReading? {
        guard lineRequests > 0 || goesOut != nil else { return nil }
        let read = needs.compactMap(\.read)
        return BriefReading(taskHeld: taskGoes.map { _ in taskHeld }, lines: read.count, renamed: read.count { $0.answer == .label }, leftOut: read.count { $0.answer == .words }, question: goesOut)
    }

    /// How sure the judge was of the question a brief asks: a run kept no number, so why one went out couldn't be
    /// read afterwards. A score and a count, never a word of it.
    var questionSaid: String? {
        guard let goesOut else { return nil }
        return "the judge of what the brief asks, beside the ask" + (besideQuestion == 0 ? "" : " and the brief's \(besideQuestion) other line\(besideQuestion == 1 ? "" : "s")")
            + String(format: ": the question %@ (%.2f)", goesOut > 0.5 ? "goes" : "is held", goesOut)
    }

    /// The same by label and score, never a line's words or the task line's.
    var readSaid: String? {
        guard let reading, lineRequests > 0 else { return nil }
        func named(_ answer: LineRead.Answer, _ score: (LineRead) -> Double) -> String {
            let some = zip(decided, needs).filter { $0.1.read?.answer == answer }
            return some.isEmpty ? "none" : some.map { "\($0.label)" + String(format: " (%.2f)", score($1.read!)) }.joined(separator: ", ")
        }
        return "the judge read the brief as it would go: "
            + (taskGoes.map { "the task line " + (taskHeld ? "held for what it tells of someone, Threshold's sentence in its place" : "goes") + String(format: " (%.2f); ", $0) } ?? "")
            + "of \(reading.lines) line\(reading.lines == 1 ? "" : "s") in the person's words, called by their type instead of a label that tells of someone: \(named(.label, \.label)); left out for what they say of someone: \(named(.words, \.words))"
    }
}
