import Foundation
import Mask

/// A mask whose details stay home. Claude never sees a value: it names one in brackets, "[postcode]", writes that wherever a site asks for it,
/// and reads it wherever the real one stands. `real` puts the real one in, and `madeUp` finds a name that was left over.
public protocol Filling: Masking {
    /// What Claude has been told as it is so far, each with its need.
    func tellings() -> [Telling]
    /// Whether everything it hides has a label, "[name 1]", and not only the details: then nothing is made up or covered.
    var isLabelling: Bool { get }
}

extension Filling {
    public var isLabelling: Bool { false }
}

/// A mask that hides nothing, to measure what the hiding costs. Never for a person who's real: an errand on any site but a demo one, whose names
/// nobody can have on the web, stops before anything is read.
public protocol HidingNothing: Masking {}

struct OnlyOnDemoSites: Error, CustomStringConvertible { var description: String { "nothing is hidden, and this isn't a demo site: nothing was asked" } }

/// Something of the person's that Claude was told as it is, because a need couldn't be met without it.
public struct Telling: Sendable, Codable, Equatable {
    public var what: String
    /// The words Claude got.
    public var form: String
    /// The box, the choice or the page that couldn't be got past.
    public var need: String

    public init(what: String, form: String, need: String) { (self.what, self.form, self.need) = (what, form, need) }
}

/// A detail by its name: "[postcode]", or with a sample of the form it shall have, "[birthday as 31/12/1999]".
enum Named {
    static func isOne(_ words: String?) -> Bool { words?.wholeMatch(of: /\s*\[[^\[\]\n]{2,60}\]\s*/) != nil }
    /// Those in `words`, without their samples.
    static func all(in words: String) -> Set<String> { Set(words.matches(of: /\[([^\[\]\n]{2,60})\]/).map { String($0.1).components(separatedBy: " as ")[0] }) }
    /// Whether `name` was left over in `text`. "user[email]=" is how a site calls a box of its own.
    static func isLeft(_ name: String, in text: String) -> Bool {
        ["[\(name)]", "[\(name) as "].contains { its in text.ranges(of: its).contains { place in text[..<place.lowerBound].last.map { !($0.isLetter || $0.isNumber || $0 == "_" || $0 == "]") } ?? true } }
    }
}

extension Page {
    /// The answers that belong together with `line`.
    func list(of line: Line) -> [Line] { lines.filter { $0.kind == .choice && $0.question == line.question && $0.group == line.group } }
}

extension [Line] {
    /// A list by what it asks and offers: the same one on a page that has changed around it.
    var asList: [String] { [first?.question ?? ""] + map(\.words) }
}
