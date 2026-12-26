import Fields
import Foundation
import Testing

/// What the approval sheet shows beside the commitment (milestone 9, stepping in): shown whole or said to be a part, and signed
/// by a digest that every bit of it changes.
struct SheetLinesTests {
    static let said = SheetLines.Entered("How many people", "4", .said)
    static let agreed = SheetLines.Agreement("I agree to the hall's terms.")

    @Test("The digest changes with every part of the lines and with the ask's own salt, and nothing kept can be tried against without it")
    func digests() throws {
        let base = SheetLines(entered: [Self.said], agreements: [Self.agreed])
        var changed: [(String, SheetLines)] = []
        func change(_ what: String, _ edit: (inout SheetLines) -> Void) {
            var copy = base
            edit(&copy)
            changed.append((what, copy))
        }
        change("a question") { $0.entered[0].question = "How many persons" }
        change("an answer") { $0.entered[0].answer = "5" }
        change("whose words") { $0.entered[0].source = .note }
        change("a line more") { $0.entered.append(Self.said) }
        change("a line fewer") { $0.entered = [] }
        change("a sentence") { $0.agreements[0].words = "I agree to the hall's term." }
        change("how long it is") { $0.agreements[0].length += 1 }
        change("a sentence fewer") { $0.agreements = [] }
        change("sent before") { $0.isAgain = true }
        change("where a question ends") { ($0.entered[0].question, $0.entered[0].answer) = ("How many people4", "") }
        #expect(Set(([base] + changed.map(\.1)).map(\.digest)).count == changed.count + 1, "\(changed.filter { $0.1.digest == base.digest }.map(\.0))")
        #expect(SheetLines(entered: [Self.said], agreements: [Self.agreed]).digest != base.digest, "another ask's salt")
        let read = try JSONDecoder().decode(SheetLines.self, from: JSONEncoder().encode(base))
        #expect(read == base && read.digest == base.digest, "the iPhone makes the same from what it's sent")
    }

    @Test("A sentence longer than the sheet shows says how long it is, and never looks whole")
    func agreements() {
        let exact = SheetLines.Agreement(String(repeating: "a", count: SheetLines.Agreement.most)), long = SheetLines.Agreement(String(repeating: "a", count: SheetLines.Agreement.most + 1))
        #expect(exact.isWhole && !long.isWhole && long.words.count == SheetLines.Agreement.most && long.length == SheetLines.Agreement.most + 1)
        #expect(SheetLines.Agreement("  I agree\n to  this ").words == "I agree to this")
        #expect(SheetLines(agreements: [exact]).isShowable && SheetLines(agreements: [long]).isShowable)
    }

    @Test("Nothing that can't be shown whole, or that says less than it is, is asked for")
    func showable() {
        #expect(SheetLines(entered: [Self.said], agreements: [Self.agreed], isAgain: true).isShowable && SheetLines(isAgain: true).isShowable)
        #expect(!SheetLines().isShowable && SheetLines().isEmpty)
        var short = Self.agreed
        short.words = "I agree"
        var reordered = Self.said
        reordered.answer = "4\u{202E}0"
        var bad: [SheetLines] = [SheetLines(agreements: [short]), SheetLines(entered: [reordered]), SheetLines(entered: [.init("", "4", .said)]), SheetLines(entered: [.init("How many", " ", .said)]),
                                 SheetLines(entered: [.init("How many", String(repeating: "4", count: SheetLines.longest + 1), .said)]), SheetLines(agreements: [.init(" ")])]
        bad.append(SheetLines(entered: Array(repeating: Self.said, count: SheetLines.mostEntered + 1)))
        bad.append(SheetLines(agreements: Array(repeating: Self.agreed, count: SheetLines.mostAgreements + 1)))
        for (index, lines) in bad.enumerated() { #expect(!lines.isShowable, "\(index)") }
    }
}
