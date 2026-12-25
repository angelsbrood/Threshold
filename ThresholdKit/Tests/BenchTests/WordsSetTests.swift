@testable import Bench
import Foundation
import Local
import Testing

struct WordsSetTests {
    @Test("Bench: what an agent says at the end of its turn, the development cases: each label many times, ids and cases once, and words said of two asks labelled for each")
    func development() throws {
        let cases = try WordsCase.set(Data(contentsOf: AskSetTests.development.appending(path: "dev/agents-words.json")))
        for words in AgentsWords.allCases { #expect(cases.count { $0.reading == words } >= 10) }
        let twice = Dictionary(grouping: cases, by: \.words).values.filter { $0.count > 1 }
        #expect(twice.allSatisfy { Set($0.map(\.reading)).count == $0.count })
        #expect(throws: AnswerCase.Unusable.self) { try WordsCase.set(JSONEncoder().encode(["cases": cases + cases.prefix(1)])) }
    }

    @Test("Bench: the words' counts: right only over the line, a wrong one and one that failed named by its id, and what was taken for an answer counted")
    func counts() {
        func line(_ id: String, _ label: AgentsWords, _ scores: (Double, Double, Double, Double)?) -> WordsLine {
            WordsLine(WordsCase(id: id, asked: "secret ask", words: "secret words", reading: label),
                      reading: scores.map { WordsReading(answer: $0.0, question: $0.1, cannot: $0.2, finished: $0.3) })
        }
        let lines = WordsReport.lines([line("a", .answer, (0.9, 0, 0.1, 0)), line("b", .cannot, (0.6, 0, 0.4, 0)), line("c", .question, (0.25, 0.5, 0.25, 0)), line("d", .finished, nil)])
        #expect(lines.contains("read as what they are: 1 of 4") && lines.contains("read as an answer though they're something else: 1 of 3"))
        #expect(lines.contains("Every case read otherwise, and every one that failed: 3"))
        #expect(!lines.joined().contains("secret"))
    }
}
