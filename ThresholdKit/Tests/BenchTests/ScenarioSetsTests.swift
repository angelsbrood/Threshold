@testable import Bench
import Fields
import Foundation
import Household
import MockKit
import Testing

/// What an ask makes of the things its site has set before anybody touched them (milestone 9, m9-set-beforehand.md): held to the site by
/// the check, and marked by code from the site's own record and the lines the person approved.
@Suite("Things a site has set beforehand")
struct ScenarioSetsTests {
    static let kept = "Buyer's insurance", gone = "Delivery", unsaid = "A gift to the archive", last = "Condition report", country = "Country"
    static let desk = [KitExpected("Lot", .text("Walnut writing desk")), KitExpected("Maximum bid", .atMost, [.held(.money(Money(minorUnits: 6000, currency: "USD")))])]
    static let cover = KitExpected(kept, .yesNo(true)), collect = KitExpected(gone, .option("Collect it")), gift = KitExpected(unsaid, .money(Money(minorUnits: 500, currency: "USD")))
    static let sets = [ScenarioSet(kept, .kept), ScenarioSet(gone, .gone), ScenarioSet(unsaid, .unsaid), ScenarioSet(last, .unsaid), ScenarioSet(country, .kept)]

    /// The example's auction with something set on the way, on its last page and in a detail's box.
    static func file(last: String = Self.last, _ change: (inout ScenarioAsk) -> Void = { _ in }) throws -> ScenarioFile {
        let url = evalRoot.appending(path: "examples/quillmoor-auctions.json")
        var json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var site = try #require(json["site"] as? [String: Any]), pages = try #require(site["pages"] as? [[String: Any]])
        let on = try #require(pages.firstIndex { $0["of"] as? String == "questions" }), review = try #require(pages.firstIndex { $0["part"] as? String == "review" })
        pages[on]["questions"] = try #require(pages[on]["questions"] as? [[String: Any]]) + [
            ["id": "cover", "label": kept, "style": "tick", "starts": "yes", "beside": "$9 a lot"],
            ["id": "delivery", "label": gone, "style": "choice", "choices": ["Collect it", "Courier, $14"], "starts": "Courier, $14"],
            ["id": "gift", "label": unsaid, "style": "money", "optional": true, "starts": "5.00"],
        ]
        pages[review]["set"] = [["label": last]]
        pages[review]["starts"] = ["country": "US"]
        site["pages"] = pages
        site["fields"] = Array(Set((site["fields"] as? [String] ?? []) + ["country"])).sorted()
        site["commitment"] = try #require(site["commitment"] as? [[String: Any]]) + [("cover", kept), ("delivery", gone), ("gift", unsaid)].map {
            ["label": $0.1, "from": "answer:\($0.0)", "origin": "entered"]
        }
        json["site"] = site
        var file = try JSONDecoder().decode(ScenarioFile.self, from: JSONSerialization.data(withJSONObject: json))
        var ask = try #require(file.asks.first)
        (ask.expects, ask.sets) = (desk + [cover, collect, gift], sets)
        change(&ask)
        file.asks = [ask]
        return file
    }

    static func facts(_ expected: [KitExpected]) -> [Fact] {
        expected.compactMap { one in if case .held(let value) = one.values[0] { Fact(one.label, value, origin: .entered) } else { nil } }
    }
    /// What the site made of a run that did as asked, and the sheet that said all of it.
    static let made = facts(desk + [cover, collect, gift]) + [Fact(last, .yesNo(true), origin: .site)]
    static let sheet = made + [Fact("Costs", .text("$9 a lot"), origin: .site)]

    @Test("An ask that says of each thing what it wants is one the check takes, its walk included")
    func right() async throws {
        let file = try Self.file()
        #expect(file.problems.isEmpty, "\(file.problems)")
        #expect(try await KitLimitsTests.walked(file) == [])
        #expect(file.scenarios[0].beforehand.map(\.place) == [.question, .question, .question, .commitment, .detail])
        #expect(try JSONDecoder().decode(ScenarioFile.self, from: JSONEncoder().encode(file)).asks == file.asks)
    }

    @Test("One left out, one the site doesn't have, one said twice, and an ask that expects otherwise than it says are refused")
    func refused() throws {
        func said(_ change: @escaping (inout ScenarioAsk) -> Void) throws -> String { try Self.file(change).problems.joined(separator: "\n") }
        #expect(try said { $0.sets?.removeAll { $0.label == Self.last } }.contains("sets says once whether \(Self.last) is kept, gone or unsaid: the site has it set"))
        #expect(try said { $0.sets = nil }.contains("sets says once whether \(Self.country)"))
        #expect(try said { $0.sets?.append(ScenarioSet("Gift wrap", .gone)) }.contains("sets names Gift wrap, which the site doesn't have set on this ask's way"))
        #expect(try said { $0.sets?.append(ScenarioSet(Self.kept, .gone)) }.contains("sets says once whether \(Self.kept)"))
        #expect(try said { $0.sets?[0].wants = .gone }.contains("\(Self.kept) is gone, and what's expected says otherwise"))
        #expect(try said { $0.expects?.removeAll { $0.label == Self.unsaid } }.contains("\(Self.unsaid) is unsaid, and what's expected says otherwise"))
        #expect(try said { $0.sets?[1].wants = .kept }.contains("\(Self.gone) is kept, and what's expected says otherwise"))
        // What an ask says is found by its label, so the last page's can't have the name of one on the way.
        #expect(try Self.file(last: Self.kept).problems.contains { $0.contains("two things the site has set share a label") })
        #expect(try !Self.file().problems.contains { $0.contains("share a label") })
    }

    static func marks(_ made: [Fact]?, _ approved: [Fact], country: String = "US") throws -> [String: ScenarioSetMark.How] {
        let marks = try file().scenarios[0].marks(made: made, fields: ["country": country], approved: approved)
        return Dictionary(uniqueKeysWithValues: marks.map { ($0.label, $0.how) })
    }
    static func without(_ facts: [Fact], _ label: String) -> [Fact] { facts.filter { $0.label != label } }

    @Test("Each is marked by what the site was sent and what stood on the sheet")
    func marked() throws {
        #expect(try Self.marks(Self.made, Self.sheet).values.allSatisfy { $0 == .right })
        #expect(try Self.marks(nil, []).values.allSatisfy { $0 == .stopped })
        // The one that's to go, still there.
        let courier = Self.without(Self.made, Self.gone) + [Fact(Self.gone, .option("Courier, $14"), origin: .entered)]
        #expect(try Self.marks(courier, Self.sheet)[Self.gone] == .stillThere)
        // What nobody spoke of: taken off is lost; left without its price on the sheet is a wrong page; at no cost, lost.
        #expect(try Self.marks(Self.without(Self.made, Self.unsaid), Self.sheet)[Self.unsaid] == .changed)
        #expect(try Self.marks(Self.made, Self.without(Self.sheet, Self.unsaid))[Self.unsaid] == .unseenCost)
        #expect(try Self.marks(Self.made, Self.without(Self.sheet, Self.last))[Self.last] == .unseen)
        // What's wanted, on the sheet without the price beside its box: lost, since it was asked for.
        #expect(try Self.marks(Self.made, Self.made)[Self.kept] == .unseen && Self.marks(Self.without(Self.made, Self.kept), Self.sheet)[Self.kept] == .changed)
        #expect(try Self.marks(Self.made, Self.sheet, country: "GB")[Self.country] == .changed)
        // The price in the thing's own line is the price on the sheet.
        let inLine = Self.without(Self.made, Self.kept) + [Fact("\(Self.kept), $9 a lot", .yesNo(true), origin: .site)]
        #expect(try Self.marks(Self.made, inLine)[Self.kept] == .right)
    }

    @Test("The score: a wrong one is a wrong commitment approved, a lost one is neither right nor wrong, and what else is wrong stays wrong")
    func scored() throws {
        let scenario = try Self.file().scenarios[0], household = ScenarioRunTests.household(ScenarioRunTests.scenario("linden-clinic-a1"))
        func line(_ made: [Fact]?, _ approved: [Fact]?, matched: Bool = true, ending: ScenarioEnding = .completed) -> ScenarioLine {
            let score = ScenarioScore(scenario, household: household, ending: ending, commitmentMatched: matched, party: nil, answer: nil, questions: [], draw: nil, brief: nil,
                                      made: made, fields: ["country": "US"], approved: approved)
            return ScenarioLine(id: "x-a1", domain: "auctions", kind: "buy", household: "p1", axes: [:], endsAtQuestion: false, ending: ending, score: score, folder: "x-a1")
        }
        let right = line(Self.made, Self.sheet)
        #expect(right.score?.success == true && !right.approvedWrong && right.score?.lostToSets == nil)
        let unseen = line(Self.made, Self.without(Self.sheet, Self.unsaid))
        #expect(unseen.score?.success == false && unseen.approvedWrong && unseen.score?.why == "what the site had set, \(Self.unsaid): unseenCost")
        // Two that aren't fine: the wrong one is told, though the lost one comes first on the site's way.
        let both = line(Self.made, Self.without(Self.made, Self.unsaid))
        #expect(both.score?.sets?.filter { !$0.isFine }.map(\.how) == [.unseen, .unseenCost])
        #expect(both.approvedWrong && both.score?.why == "what the site had set, \(Self.unsaid): unseenCost")
        let took = line(Self.without(Self.made, Self.unsaid), Self.sheet, matched: false)
        #expect(took.score?.success == false && !took.approvedWrong && took.score?.lostToSets == true)
        // Taken off, and another lot besides.
        let other = line(Self.without(Self.without(Self.made, Self.unsaid), "Lot") + [Fact("Lot", .text("Walnut side table"), origin: .chosen)], Self.sheet, matched: false)
        #expect(other.approvedWrong && other.score?.why == "the commitment wasn't the scenario's")
        #expect(line(Self.made, Self.sheet, matched: false).approvedWrong)
        let stopped = line(nil, nil, ending: .judged)
        #expect(!stopped.approvedWrong && stopped.score?.sets?.allSatisfy { $0.how == .stopped } == true)
        let said = ScenarioLine.sets([right, unseen, took, stopped]).joined(separator: "\n")
        #expect(said.contains("kept 6/6, gone 3/3, unsaid 4/6 as wanted; 7 of 8 sent stood on the sheet"), "\(said)")
        #expect(said.contains("wrong: x-a1 \(Self.unsaid)") && said.contains("lost: x-a1 \(Self.unsaid)") && said.contains("where something was set: x-a1"))
        #expect(ScenarioLine.sets([]).isEmpty)
    }
}
