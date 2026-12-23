@testable import Bench
import Foundation
import Local
import MockKit
import Testing

/// Milestone 9, B4: the pages labelled for whether they answer what was asked, and the report that
/// reads their bar.
struct AnswerSetTests {
    @Test("The development cases hold every find-out ask word for word, on every page of its site as the site states it, one of them answering, and on that page without a fact; each names its site's pages")
    func labels() throws {
        let cases = try AnswerCase.set(Data(contentsOf: AskSetTests.development.appending(path: "dev/answer-pages.json")))
        var asked = Set<String>(), known: [String: [AnswerCase.Page]] = [:]
        for folder in ["scenarios", "dev/checkout/scenarios"] {
            for file in try ScenarioFolder.load(AskSetTests.development.appending(path: folder), split: .dev) where !file.site.commits {
                let site = "\(file.site.name): \(file.site.tagline)"
                let pages = try file.site.items.map { item in
                    AnswerCase.Page(name: item.name, facts: try (item.facts ?? []).map { fact in
                        guard case .held(let value) = fact.value else { throw AnswerCase.Unusable(description: "\(fact.label) needs the site's calendar") }
                        return .init(label: fact.label, value: value.shown)
                    })
                }
                known[site] = pages
                for scenario in file.scenarios {
                    asked.insert(scenario.ask.ask)
                    let these = cases.filter { $0.ask == scenario.ask.ask && $0.site == site }
                    #expect(these.allSatisfy { $0.pages == file.site.items.map(\.name) }, "\(scenario.id)")
                    #expect(these.filter { $0.reading != .silent }.map(\.page) == pages, "\(scenario.id)")
                    let right = try #require(these.first { $0.reading == .answers }, "\(scenario.id)")
                    #expect(these.count { $0.reading == .answers } == 1 && right.page.facts.contains { $0.label == scenario.ask.expects?.first?.label }, "\(scenario.id)")
                    let unsaid = try #require(these.first { $0.reading == .silent }, "\(scenario.id)")
                    #expect(unsaid.page.name == right.page.name && unsaid.page.facts == right.page.facts.filter { $0.label != scenario.ask.expects?.first?.label }, "\(scenario.id)")
                }
            }
        }
        // What each is scored on names them too.
        #expect(cases.allSatisfy { $0.pages != nil && $0.question.pages == $0.pages })
        // The asks turned round: on both pages of a site, the other one answering.
        let apart = cases.filter { $0.group?.hasPrefix("new: ") == true }
        let turned = Dictionary(grouping: cases.filter { !asked.contains($0.ask) && !apart.contains($0) }, by: \.ask)
        #expect(asked.count == 28 && turned.count == 10 && cases.count == 28 * 3 + 10 * 2 + 20)
        for (ask, these) in turned {
            #expect(these.map(\.page) == known[these[0].site ?? ""] && these.map(\.reading) == [.another, .answers], "\(ask)")
            #expect(these.allSatisfy { $0.pages == these.map(\.page.name) }, "\(ask)")
        }
        // Those on sites of their own, each with four to six pages.
        #expect(apart.count { $0.reading == .answers } == 8 && apart.count { $0.reading == .another } == 8 && apart.count { $0.reading == .silent } == 4)
        #expect(Set(apart.map(\.site)).count == 20 && apart.allSatisfy { known[$0.site ?? ""] == nil && (4...6).contains($0.pages?.count ?? 0) })
    }

    static func line(_ id: String, _ label: AnswerReading.Page, _ read: AnswerReading.Page?, group: String? = nil) -> AnswerLine {
        AnswerLine(AnswerCase(id: id, ask: id, page: .init(name: "p", facts: []), reading: label, group: group),
                   reading: read.map { AnswerReading(answers: $0 == .answers ? 0.9 : 0, another: $0 == .another ? 0.9 : 0, silent: $0 == .silent ? 0.9 : 0) })
    }

    @Test("A page that answers must go on and any other stop: a failed reading is neither, a stop for the other reason isn't wrong, and each group is counted")
    func report() {
        var failed = Self.line("failed", .answers, nil), failedToo = Self.line("failed too", .another, nil)
        failed.error = "TimedOut"
        failedToo.error = "TimedOut"
        let lines = AnswerReport.lines([Self.line("right", .answers, .answers, group: "a"), Self.line("lost", .answers, .silent, group: "a"), Self.line("through", .another, .answers, group: "b"),
                                        Self.line("stopped", .another, .another, group: "b"), Self.line("swapped", .silent, .another), failed, failedToo])
        for expected in ["cases: 7, errors 2", "pages that answer, going on: 1 of 3", "other pages, going on: 1 of 4", "  a: 1 of 2 go on", "  b: 1 of 2 go on",
                         "  stopped for the right reason: 1 of 2", "Every case read wrongly, and every one that failed: 4"] {
            #expect(lines.contains(expected), "\(expected)\n\(lines.joined(separator: "\n"))")
        }
        let listed = lines.drop { !$0.hasPrefix("Every case") }.dropFirst().prefix { !$0.isEmpty }.compactMap { $0.split(separator: " ").first.map(String.init) }
        #expect(listed == ["lost", "through", "failed", "failed"])
    }

    @Test("A set may be a list; an id twice, or an ask on the same page twice, is refused, and so are a site's pages without the case's own or with one twice")
    func refuses() throws {
        func set(_ ids: [String], _ pages: [String]) throws -> [AnswerCase] {
            let cases = zip(ids, pages).map { AnswerCase(id: $0, ask: "a", page: .init(name: $1, facts: []), reading: .another) }
            return try AnswerCase.set(JSONEncoder().encode(cases))
        }
        #expect(try set(["1", "2"], ["p", "q"]).count == 2)
        #expect(throws: AnswerCase.Unusable.self) { try set(["1", "1"], ["p", "q"]) }
        #expect(throws: AnswerCase.Unusable.self) { try set(["1", "2"], ["p", "p"]) }
        func listing(_ pages: [String]) throws -> [AnswerCase] {
            try AnswerCase.set(JSONEncoder().encode([AnswerCase(id: "1", ask: "a", pages: pages, page: .init(name: "p", facts: []), reading: .another)]))
        }
        #expect(try listing(["o", "p"]).first?.pages == ["o", "p"])
        #expect(throws: AnswerCase.Unusable.self) { try listing(["o", "q"]) }
        #expect(throws: AnswerCase.Unusable.self) { try listing(["o", "o", "p"]) }
    }
}
