import Bench
import Foundation
import Local
import Testing

/// Milestone 9: how many pages read as what a key says they should, in counts alone.
struct PageReadingsTests {
    static let keys = [PageReadings.Key(id: "tern", answer: .different, kind: "time"), PageReadings.Key(id: "wren", answer: .different), PageReadings.Key(id: "kite", answer: .asked, kind: "time"),
                       PageReadings.Key(id: "crow", answer: .asked, kind: "price"), PageReadings.Key(id: "rook", answer: .person, kind: "price")]

    @Test("The pages of each answer in the key say how many got which, one with no answer among them, and no page is named")
    func counts() {
        let answers = [PageReadings.Answer(id: "tern", answer: .asked, seconds: 1), PageReadings.Answer(id: "wren", answer: .different, seconds: 1),
                       PageReadings.Answer(id: "kite", answer: .asked, seconds: 1), PageReadings.Answer(id: "crow", answer: nil, seconds: 61)]
        let said = PageReadings.counts(answers, by: Self.keys)
        #expect(said == ["should be asked, 2 pages: 1 called asked, 0 called different, 0 left to the person, 1 with no answer",
                         "should be different, 2 pages: 1 called asked, 1 called different, 0 left to the person, 0 with no answer",
                         "should be person, 1 pages: 0 called asked, 0 called different, 0 left to the person, 1 with no answer",
                         "  price, should be asked, 1 pages: 0 called asked, 0 called different, 0 left to the person, 1 with no answer",
                         "  price, should be person, 1 pages: 0 called asked, 0 called different, 0 left to the person, 1 with no answer",
                         "  time, should be asked, 1 pages: 1 called asked, 0 called different, 0 left to the person, 0 with no answer",
                         "  time, should be different, 1 pages: 1 called asked, 0 called different, 0 left to the person, 0 with no answer"])
        #expect(!Self.keys.contains { key in said.contains { $0.contains(key.id) } })
    }

    @Test("A key fits its pages only with one line for each, and says no id when it doesn't")
    func fits() throws {
        let data = Data("{\"id\":\"tern\",\"answer\":\"different\",\"kind\":\"time\"}\n{\"id\":\"wren\",\"answer\":\"asked\"}\n".utf8)
        #expect(try PageReadings.Key.read(data, for: ["wren", "tern"]) == [PageReadings.Key(id: "tern", answer: .different, kind: "time"), PageReadings.Key(id: "wren", answer: .asked)])
        for ids in [["wren"], ["wren", "tern", "kite"], ["wren", "kite"], ["wren", "wren"]] {
            let unfit = #expect(throws: PageReadings.Key.Unfit.self) { try PageReadings.Key.read(data, for: ids) }
            #expect(unfit.map { said in !["wren", "tern", "kite"].contains { said.description.contains($0) } } == true)
        }
    }
}
