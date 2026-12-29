import Foundation

/// A list that stood in alphabetical order stands so again once its words are swapped: one that's out of
/// order would say which word isn't its own, and all of them out of order would say how the real ones begin.
enum Order {
    /// `shown`, the lines of `real` one for one with their words swapped, in an order that tells nothing.
    /// `hasLetters`: such a letter has a label, and stays where it is.
    static func mended(_ shown: [Line], of real: [Line], hasLetters: Bool = false) -> [Line] {
        // "H" above the names that begin with it: in the made-up ones' order it can't stand there.
        let kept = real.indices.filter { hasLetters || !isLetter(real, $0) }
        let real = kept.map { real[$0] }, shown = kept.map { shown[$0] }
        var lines = shown, done = 0
        for blocks in (lists(in: real) + rows(of: real, as: shown)).sorted(by: { $0[0].lowerBound < $1[0].lowerBound }) where blocks[0].lowerBound >= done {
            let names = blocks.map { real[$0.lowerBound].words.folded }
            var start = 0
            while start < names.count {
                var end = start + 1
                // Two of one name stand beside each other.
                while end < names.count, !sorts(names[end], names[end - 1]) { end += 1 }
                // Three in order by chance are nothing rare, unless they're the whole list.
                if end - start > 3 || end - start == names.count && names.count > 2 {
                    let run = blocks[start..<end], sorted = run.sorted { sorts(shown[$0.lowerBound].words.folded, shown[$1.lowerBound].words.folded) }
                    if Array(run) != sorted {
                        lines.replaceSubrange(run.first!.lowerBound..<run.last!.upperBound, with: sorted.flatMap { shown[$0] })
                        done = run.last!.upperBound
                    }
                }
                start = end
            }
        }
        return lines
    }

    /// Rows of plain text that each begin with a word that was swapped: a list of people. Any other text stays where it is, a
    /// label over what it's the label of.
    private static func rows(of real: [Line], as shown: [Line]) -> [[Range<Int>]] {
        var rows: [[Range<Int>]] = []
        for index in real.indices where real[index].kind == .text && shown[index].words.words.first?.text != real[index].words.words.first?.text {
            if let last = rows.last?.last, last.upperBound == index { rows[rows.count - 1].append(index..<(index + 1)) } else { rows.append([index..<(index + 1)]) }
        }
        return rows
    }

    private static func sorts(_ one: String, _ other: String) -> Bool { one.compare(other, options: .numeric) == .orderedAscending }

    /// A single letter over what begins with it, as an address book has them.
    static func isLetter(_ lines: [Line], _ index: Int) -> Bool {
        guard [.heading, .text].contains(lines[index].kind), lines[index].words.count == 1, lines[index].words.first!.isLetter, lines.indices.contains(index + 1) else { return false }
        return lines[index + 1].words.folded.hasPrefix(lines[index].words.folded)
    }

    /// The lists of a page: lines of one kind that follow each other, each with the plain text under it.
    static func lists(in lines: [Line]) -> [[Range<Int>]] {
        var lists: [[Range<Int>]] = [], index = 0
        while index < lines.count {
            let kind = lines[index].kind
            guard [.link, .button, .choice, .tick, .heading].contains(kind) else { index += 1; continue }
            var blocks: [Range<Int>] = [], start = index
            while start < lines.count, lines[start].kind == kind, lines[start].group == lines[index].group, lines[start].question == lines[index].question {
                var end = start + 1
                while end < lines.count, [.text, .picture].contains(lines[end].kind) || kind == .heading && lines[end].kind != .heading { end += 1 }
                blocks.append(start..<end)
                start = end
            }
            // What follows the last one isn't its own but where the others have as much.
            if let last = blocks.last, let most = blocks.dropLast().map(\.count).max() {
                blocks[blocks.count - 1] = last.prefix(most)
                lists.append(blocks)
            }
            // What stands under a heading may be a list of its own.
            index = kind == .heading ? index + 1 : max(start, index + 1)
        }
        return lists
    }
}
