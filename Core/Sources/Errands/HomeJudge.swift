import Foundation
import Mask

/// Who says at home, on the real page, what can't be undone. Claude has no say in it.
public protocol Judging: Sendable {
    /// The places of those `lines` of `page` whose press can't be undone, or may not be. Throws where it can't say, and then the person is
    /// asked before anything is sent.
    func final(_ lines: [Line], on page: Page) async throws -> Set<Int>
    /// Which of the person's own words, their ask first and then their notes, the press of `line` may go against, by what the real page says.
    /// Claude knew them only exchanged, and a page may only hint at what matters, so this is read at home. Throws where it can't say, and then
    /// nothing is sent.
    func against(_ words: [String], pressing line: Line, on page: Page) async throws -> Set<Int>
    /// Whether `box`, the only one on `page` and not marked for what it's for, asks who is signing in. Where it can't say, Claude sees the page.
    func signsIn(_ box: Line, on page: Page) async throws -> Bool
}

/// The judge as the local models, which only pick by number: a quick one for every page, and one that reasons for the last look.
public struct HomeJudge: Judging {
    private let picker: any Picking, careful: any Picking
    public init(_ picker: any Picking, careful: any Picking) { (self.picker, self.careful) = (picker, careful) }

    public func final(_ lines: [Line], on page: Page) async throws -> Set<Int> {
        guard !lines.isEmpty else { return [] }
        // A button without words can't be judged by them.
        let named = lines.filter { !$0.words.isEmpty }, picks = named.isEmpty ? [] : try await picker.picks(Self.question(on: page), from: named.map { "\($0.kind.rawValue): \($0.words)" })
        return Set(picks.filter(named.indices.contains).map { named[$0].place } + lines.filter { $0.words.isEmpty && $0.kind != .link }.map(\.place))
    }

    public func against(_ words: [String], pressing line: Line, on page: Page) async throws -> Set<Int> { try await careful.picks(Self.against(words[0], pressing: line, on: page), from: words) }

    public func signsIn(_ box: Line, on page: Page) async throws -> Bool { try await !picker.picks(Self.signsIn(on: page), from: [box.words]).isEmpty }

    static func signsIn(on page: Page) -> Question {
        Question(kind: .signsIn, context: "Somebody has an account at this website, and comes to this page of it:\n\(Talk.words(of: page))", each: "Is this box the first step of signing in to an account they already have?", least: 0.5)
    }

    static func against(_ ask: String, pressing line: Line, on page: Page) -> Question {
        Question(kind: .isAgainst, context: """
            Somebody asked their assistant: \(ask)

            The assistant is about to press "\(line.words)" on this web page for them, and it can't be taken back afterwards:
            \(Talk.words(of: page))

            The person said these things:
            """, each: """
                Does this make it the wrong thing to order, book or send? It does if, by what the thing is, what usually goes into it or what the page says, it would harm somebody it's for, \
                be no use to them or be impossible for them. It doesn't if such a thing is usually fine for them, or if this has nothing to do with it.
                """, least: 0.3)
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
