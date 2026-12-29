import Foundation
import Mask

/// What the person chose of a page when they were asked. It's theirs, so it stands on the sheet beside what's about to be sent; and code looks
/// whether a thing they chose is still the one the last page is about, which a model at home hardly sees.
struct Picked {
    /// What they were asked and what they chose, both in the page's real words, with what stood beside it.
    var asked: String, said: String
    /// The same as Claude was shown it; nil where home picked, since Claude isn't told which.
    var shown: String?
    /// What sets it apart from the rest they were offered. Nil for an answer in a form, which a later page needn't repeat.
    private var name: String?
    private var offered: Set<String>
    /// Whether a press has been held up for it. That's done once, since a site may call a thing something else at the end: then the sheet decides.
    var isHeld = false

    init(_ index: Int, of real: [Line], shown: Line?, said: String, asked: String) {
        (self.asked, self.said, self.shown) = (asked, said, shown?.words.components(separatedBy: "\n")[0])
        offered = Set(real.map(\.words))
        name = [.link, .button].contains(real[index].kind) ? Self.name(real[index].words, among: real.indices.filter { $0 != index }.map { real[$0].words }) : nil
    }

    /// Whether this was a choice between some of the same things, so that the newer one of both holds.
    func isAbout(theSameAs other: Picked) -> Bool { !offered.isDisjoint(with: other.offered) }

    func isNamed(on sheet: Sheet) -> Bool { name.map { " \(Spelling.folded(([sheet.title] + sheet.lines).joined(separator: "\n"))) ".contains(" \($0) ") } ?? true }

    /// Its first words, up to one that none of the others has there. A first word alone says little, so the next goes with it, unless a mark
    /// stands between them: "Ada · 31".
    static func name(_ words: String, among others: [String]) -> String? {
        func first(_ words: String) -> [Substring] { Spelling.folded(words.components(separatedBy: "\n")[0]).split(separator: " ") }
        let its = first(words), alike = others.map { zip(its, first($0)).prefix { $0 == $1 }.count }.max() ?? 0
        guard !its.isEmpty else { return nil }
        return its.prefix(max(alike + 1, words.prefixMatch(of: /\W*\w+[\s'’\-]\w/) == nil ? 1 : 2)).joined(separator: " ")
    }
}
