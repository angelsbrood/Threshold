import Foundation

/// A list that stood in alphabetical order stands in the order of its labels instead: as it stood it would say how the real words begin.
enum Order {
    /// `shown`, the lines of `real` one for one with their labels, in an order that tells nothing.
    static func mended(_ shown: [Line], of real: [Line]) -> [Line] {
        // "H" above the names that begin with it: in the labels' order it can't stand there.
        let kept = real.indices.filter { !isLetter(real, $0) }
        let real = kept.map { real[$0] }, shown = kept.map { shown[$0] }
        var lines = shown, done = 0
        for blocks in (lists(in: real) + rows(of: real, as: shown)).sorted(by: { $0[0].lowerBound < $1[0].lowerBound }) where blocks[0].lowerBound >= done {
            for run in runs(of: blocks, in: real) {
                let sorted = run.sorted { sorts(shown[$0.lowerBound].words.folded, shown[$1.lowerBound].words.folded) }
                guard run != sorted else { continue }
                lines.replaceSubrange(run.first!.lowerBound..<run.last!.upperBound, with: sorted.flatMap { shown[$0] })
                done = run.last!.upperBound
            }
        }
        return lines
    }

    /// Which lines of a page stand in alphabetical order, list by list.
    static func sorted(in lines: [Line]) -> [[Int]] {
        let kept = lines.indices.filter { !isLetter(lines, $0) }, real = kept.map { lines[$0] }
        return (lists(in: real) + rows(of: real)).flatMap { runs(of: $0, in: real) }.map { $0.map { kept[$0.lowerBound] } }
    }

    private static func runs(of blocks: [Range<Int>], in real: [Line]) -> [[Range<Int>]] {
        let names = blocks.map { real[$0.lowerBound].words.folded }
        var runs: [[Range<Int>]] = [], start = 0
        while start < names.count {
            var end = start + 1
            // Two of one name stand beside each other, and what home picked, a sign here, is in no order.
            while end < names.count, !names[start...end].contains(where: { $0.hasPrefix("\u{E000}") }), !sorts(names[end], names[end - 1]) { end += 1 }
            // Three in order by chance are nothing rare, unless they're the whole list.
            if end - start > 3 || end - start == names.count && names.count > 2 { runs.append(Array(blocks[start..<end])) }
            start = end
        }
        return runs
    }

    /// Rows that each begin with a label: a list of people, or a box for each of them. Any other line stays where it is, what's
    /// written over a value too, and a thing's name with what's said of it is no list.
    private static func rows(of real: [Line], as shown: [Line]? = nil) -> [[Range<Int>]] {
        var rows: [[Range<Int>]] = []
        for index in real.indices where shown.map({ $0[index].words.words.first?.text != real[index].words.words.first?.text }) ?? true {
            if let last = rows.last?.last, last.upperBound == index, real[last.lowerBound].kind == real[index].kind { rows[rows.count - 1].append(index..<(index + 1)) } else { rows.append([index..<(index + 1)]) }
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
