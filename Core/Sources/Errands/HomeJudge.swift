import Foundation
import Mask

/// Who says at home, on the real page, which presses can't be undone. Claude has no say in it.
public protocol Judging: Sendable {
    /// The places of the links and buttons of `page` whose press can't be undone, or may not be. Throws where it can't say, and then the
    /// person is asked before anything is sent.
    func final(on page: Page) async throws -> Set<Int>
    /// Which of `facts`, the person's own words, the press of `line` may go against, by what the real page says. Claude knew them only
    /// exchanged, and a page may only hint at what matters, so this is read at home. Throws where it can't say, and then nothing is sent.
    func against(_ facts: [String], pressing line: Line, on page: Page) async throws -> Set<Int>
}

/// The judge as a local model that only picks by number.
public struct HomeJudge: Judging {
    private let picker: any Picking
    public init(_ picker: any Picking) { self.picker = picker }

    public func final(on page: Page) async throws -> Set<Int> {
        let lines = page.lines.filter { [.link, .button].contains($0.kind) }
        guard !lines.isEmpty else { return [] }
        // A button without words can't be judged by them.
        let named = lines.filter { !$0.words.isEmpty }, picks = named.isEmpty ? [] : try await picker.picks(Self.question(on: page), from: named.map { "\($0.kind.rawValue): \($0.words)" })
        return Set(picks.filter(named.indices.contains).map { named[$0].place } + lines.filter(\.words.isEmpty).filter { $0.kind == .button }.map(\.place))
    }

    public func against(_ facts: [String], pressing line: Line, on page: Page) async throws -> Set<Int> {
        facts.isEmpty ? [] : try await picker.picks(Self.against(pressing: line, on: page), from: facts)
    }

    static func against(pressing line: Line, on page: Page) -> Question {
        Question(kind: .isAgainst, context: """
            Somebody's assistant is about to press "\(line.words)" on this web page for them, and it can't be taken back afterwards:
            \(Talk.words(of: page))
            """, each: "Might what's about to be ordered, booked or sent here be wrong or harmful for the person, given that they told their assistant this?", least: 0.3)
    }

    /// Asked low: a press wrongly held costs the person a look, one wrongly let go can't be taken back.
    static func question(on page: Page) -> Question {
        Question(kind: .isFinal, context: """
            Somebody is on this web page:
            \(Talk.words(of: page))

            Pressing some things only leads on: to another page, to a search's results, or to a page where it's all shown once more before it's done. Pressing others does at once what can't be \
            taken back by going to the page before: it sends a message or an answer, books, orders, pays, signs up, changes, cancels or deletes something.
            """, each: "Would pressing this at once do something that can't be taken back by going to the page before?", least: 0.3)
    }
}
