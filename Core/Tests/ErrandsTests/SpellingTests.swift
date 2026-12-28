@testable import Errands
import Foundation
import Testing

struct SpellingTests {
    @Test(arguments: [
        "Zoë Marchetti", "zoe marchetti", "ZOE+MARCHETTI", "Zo%C3%AB%20Marchetti", "Zo%25C3%25AB%2520Marchetti", "zoe-marchetti", "ZoeMarchetti", "Zo&euml; Marchetti Zo&#235; Marchetti", "Zo&#xeb;&#32;Marchetti",
        #"{"n":"Zo\u00eb Marchetti"}"#, "Zoe\u{0308} Marchetti", "Zo\u{200B}ë Mar\u{00AD}chetti", "Ｚｏｅ　Ｍａｒｃｈｅｔｔｉ", "a=\(Data("name=Zoë Marchetti".utf8).base64EncodedString())&b", "z.o.e. marchetti", "to=x%2Bzoe.marchetti%40post.example",
    ])
    func everySpellingIsFound(_ text: String) {
        #expect(Spelling("Zoë Marchetti").isIn(Spelling.readings(of: "before \(text) after")))
    }

    @Test func numbersAreFoundHoweverTheyreGrouped() {
        let readings = Spelling.readings(of: "tel=07700%20900-314")
        #expect(Spelling("07700 900314").isIn(readings) && !Spelling("07700 900315").isIn(readings))
    }

    @Test func aShortWordHasToStandByItself() {
        #expect(!Spelling("Al").isIn(Spelling.readings(of: "also normal")) && Spelling("Al").isIn(Spelling.readings(of: "to=al&x")))
        #expect(!Spelling("Zoë Marchetti").isIn(Spelling.readings(of: "Zoe Marchand")))
    }

    /// What the key made up and no page ever showed is only found where the record has the key's own list.
    @Test @MainActor func aMadeUpDetailNoPageShowedIsFoundAtTheSite() throws {
        func atTheSite(_ madeUp: [String], _ body: String) throws -> [String] {
            let folder = URL.temporaryDirectory.appending(path: "check-\(UUID().uuidString)"), record = try Record(folder)
            try record.secrets(.init(real: ["Hettie"], madeUp: madeUp))
            try JSONSerialization.data(withJSONObject: ["kind": "request", "method": "POST", "target": "/book", "body": body]).write(to: record.siteLog)
            return try RecordCheck(of: folder).toSite.map(\.secret)
        }
        #expect(try atTheSite(["(212) 555-0118", "Rose"], "phone=212-555-0118&note=primrose") == ["(212) 555-0118"])
        #expect(try atTheSite(["Rose"], "name=Rose+Hill") == ["Rose"])
        #expect(try atTheSite([], "phone=212-555-0118") == [])
    }
}
