import Foundation

// How a line shown on the phone's screen is found in what OCR read there (milestone 9, C2): the
// Simulator harness's check that a sheet shows its words. Lower case, letters and digits only:
// Vision without language correction can read a sentence's last full stop as a comma, and that is
// still the line shown. Where OCR reads a glyph as its look-alike, the line still counts, and the
// check says which class it needed: auth-sim's misses broke at exactly these glyphs, a capital I
// ("I've", "Illness") and the digit 0 ("GMT+0"), with no line cut short. Each class is folded the
// same way on both sides; no edit distance, and no word is skipped.

/// A shown line, looked for in what OCR read of the screen.
public enum ScreenRead {
    /// A class of glyphs OCR reads as each other.
    public enum Fold: String, Sendable, CaseIterable, Comparable {
        /// A capital I, a small l, the digit 1 and a bar.
        case iAndL = "I, l, 1 and |"
        /// The digit 0 and the letter O.
        case zeroAndO = "0 and O"

        public static func < (a: Fold, b: Fold) -> Bool { a.rawValue < b.rawValue }

        /// The class's one glyph for `character`, lower case, or nil when it isn't in the class.
        func folded(_ character: Character) -> Character? {
            switch self {
            case .iAndL: "il1|".contains(character) ? "i" : nil
            case .zeroAndO: "0o".contains(character) ? "o" : nil
            }
        }
    }

    public enum Match: Sendable, Equatable {
        /// Read as shown.
        case exact
        /// Read as shown but for glyphs of these classes, the fewest that do.
        case alike(Set<Fold>)
        /// Not read.
        case missing
    }

    /// Whether `line` is in `screen`: as shown, or but for the fewest look-alike classes.
    public static func match(_ line: String, in screen: String) -> Match {
        if read(line, in: screen, folding: []) { return .exact }
        let sets: [Set<Fold>] = Fold.allCases.map { [$0] } + [Set(Fold.allCases)]
        return sets.first { read(line, in: screen, folding: $0) }.map(Match.alike) ?? .missing
    }

    static func read(_ line: String, in screen: String, folding: Set<Fold>) -> Bool {
        let shown = letters(line, folding: folding)
        return !shown.isEmpty && letters(screen, folding: folding).contains(shown)
    }

    /// Lower case, each folded class as its one glyph, then letters and digits only.
    static func letters(_ text: String, folding: Set<Fold>) -> String {
        String(text.lowercased().compactMap { character -> Character? in
            for fold in folding.sorted() { if let one = fold.folded(character) { return one } }
            return character.isLetter || character.isNumber ? character : nil
        })
    }
}
