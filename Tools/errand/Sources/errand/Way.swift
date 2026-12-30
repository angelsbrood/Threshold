import ArgumentParser
import Errands
import Foundation
import Mask

/// Who does the thinking in an errand, to be compared on the same errands. The record says which it was.
enum Way: String, ExpressibleByArgument, CaseIterable, Codable {
    /// Nothing is hidden, and no local model is asked anything: Claude reads, chooses and says what can't be undone.
    case claude
    /// The key, and Clef wherever home judges.
    case clef
    /// As it is: Clef, and Inkling where it's about what can't be taken back.
    case both

    /// By its name, or by its letter in the comparison.
    init?(argument: String) { guard let its = ["a": .claude, "b": .both, "c": .clef][argument] ?? Way(rawValue: argument) else { return nil }; self = its }

    private static func file(_ folder: URL) -> URL { folder.appending(path: "way.txt") }
    func keep(in folder: URL) throws { try Data(rawValue.utf8).write(to: Self.file(folder)) }
    /// Nil for a record from before there were three.
    static func of(_ folder: URL) -> Way? { (try? String(contentsOf: file(folder), encoding: .utf8)).flatMap { Way(rawValue: $0) } }
}

/// The key switched off: Claude gets the ask, every note, the person's details and the pages as they are. The people are made up and the sites
/// are demo ones, and an errand with it stops anywhere else.
struct Open: HidingNothing {
    var ask: String
    var notes: [String]
    var details: [(label: String, value: String)]

    func told() async throws -> String {
        var parts = [ask]
        if !notes.isEmpty { parts.append("What the person has noted:\n" + notes.map { "- \($0)" }.joined(separator: "\n")) }
        if !details.isEmpty { parts.append("The person's details, for a box that asks:\n" + details.map { "\($0.label): \($0.value)" }.joined(separator: "\n")) }
        return parts.joined(separator: "\n\n")
    }

    func told(_ words: String) async throws -> String { words }

    func shown(_ page: Page) async throws -> Page {
        var page = page, number = 0
        for index in page.lines.indices where [.link, .button, .box, .tick, .choice].contains(page.lines[index].kind) {
            number += 1
            page.lines[index].number = number
        }
        return page
    }

    func real(_ words: String, for line: Line?) async throws -> String { words }
    func madeUp(in sent: String) -> [String] { [] }
}

/// Nobody at home judges: what Claude says of a press is all there is.
struct ClaudesWord: Judging {
    func final(_ lines: [Line], on page: Page) async throws -> Set<Int> { [] }
    func against(_ words: [String], pressing line: Line, on page: Page) async throws -> Set<Int> { [] }
    func signsIn(_ box: Line, on page: Page) async throws -> Bool { false }
}
