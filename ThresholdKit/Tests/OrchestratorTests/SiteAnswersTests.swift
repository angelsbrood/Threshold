import Facts
import Fields
import Foundation
@testable import MockKit
import Testing
@testable import Orchestrator

/// Milestone 9, C3 (the planner, 2026-12-23): what a site's record offers in the place of each held
/// fact, which the rule's exact offer reads (`RuleCheck.offersExactly`), from the committed sites'
/// own records.
@Suite("What a site offers where a page holds an answer (milestone 9, C3)")
@MainActor
struct SiteAnswersTests {
    /// What `site` offers in the place of the fact labelled `label` in line `group`, in words.
    static func offers(_ label: String, group: Int? = nil, in held: [Fact], _ site: KitSite) throws -> [String] {
        let place = try #require(held.firstIndex { $0.label == label && (group == nil || $0.group == group) })
        let offers = SiteAnswers(spec: site.spec, calendar: site.calendar).offers(in: held)
        #expect(offers.count == held.count)
        return offers[place].compactMap(\.words)
    }

    /// A garage of two items: the first has the services named `first`, the second those named
    /// `second`; its record names the item only when `naming`.
    static func garage(_ first: [String], _ second: [String], naming: Bool) throws -> KitSite {
        var spec = GroundKitTests.garage
        if !naming { spec.commitment.removeAll { $0.sources.contains("item.name") } }
        let service = try #require(spec.items[0].services?.first)
        func services(_ names: [String]) -> [KitService] {
            names.enumerated().map { index, name in
                var one = service
                (one.id, one.name) = ("s\(index)", name)
                return one
            }
        }
        spec.items[0].services = services(first)
        var other = spec.items[0]
        (other.id, other.name, other.services) = ("other", "The other bay", services(second))
        spec.items.append(other)
        return try PickedFactsTests.site(spec).site
    }

    static func booked(_ site: KitSite, item: Int, service: Int) -> [Fact] {
        var chosen = KitRecordFacts.Chosen()
        (chosen.item, chosen.service) = (site.spec.items[item], site.spec.items[item].services?[service])
        return KitRecordFacts(spec: site.spec, calendar: site.calendar).facts(chosen)
    }

    @Test("A service's place has every service of its item, and a time's none")
    func services() throws {
        let (held, site, _) = try UndecidedTests.appointment("skerrin-ferries", at: "10:00")
        #expect(try Self.offers("Service", in: held, site) == site.spec.items[0].services!.map(\.name))
        let when = try #require(held.firstIndex { $0.label == "When" })
        #expect(SiteAnswers(spec: site.spec, calendar: site.calendar).offers(in: held)[when].isEmpty)
    }

    @Test("Another item's service is never one the page could have held, whether the record names the item or not")
    func anotherItems() throws {
        for naming in [true, false] {
            let site = try Self.garage(["General check-up", "Tyre change"], ["Check-up", "Wash"], naming: naming)
            #expect(try Self.offers("Service", in: Self.booked(site, item: 0, service: 0), site) == ["General check-up", "Tyre change"])
            #expect(try Self.offers("Service", in: Self.booked(site, item: 1, service: 0), site) == ["Check-up", "Wash"])
            // One both have: the page may be either's, unless its record names the item.
            let shared = try Self.garage(["Check-up", "Tyre change"], ["Check-up", "Wash"], naming: naming)
            #expect(try Set(Self.offers("Service", in: Self.booked(shared, item: 0, service: 0), shared)) == (naming ? ["Check-up", "Tyre change"] : ["Check-up", "Tyre change", "Wash"]))
        }
    }

    @Test("In a basket each line has its own item's options; words typed in a field have none")
    func options() throws {
        let (held, site, label, values) = try UndecidedTests.basket("gannetstep", [(0, 0, 1), (1, 1, 1)])
        let groups = held.compactMap(\.group)
        #expect(try Self.offers(label, group: try #require(groups.min()), in: held, site) == values)
        let others = try #require(site.spec.items[1].option?.values)
        #expect(try Self.offers(label, group: try #require(groups.max()), in: held, site) == others && others != values)
        let typed = [Fact("Message", .text("anything at all"), origin: .entered)]
        #expect(SiteAnswers(spec: site.spec, calendar: site.calendar).offers(in: typed) == [[]])
    }

    @Test("A form question's place has its choices, and a value that is none of them has nothing offered beside it")
    func answers() throws {
        let site = try #require(try UndecidedTests.files.lazy.compactMap { file -> KitSite? in
            file.site.questions.contains { ($0.choices?.count ?? 0) > 1 } ? try PickedFactsTests.site(file.site).site : nil
        }.first), question = try #require(site.spec.questions.first { ($0.choices?.count ?? 0) > 1 }), choices = try #require(question.choices)
        let facts = site.spec.offered(.answer(question, choices[0]), calendar: site.calendar), fact = try #require(facts.first)
        let all = choices.flatMap { site.spec.offered(.answer(question, $0), calendar: site.calendar) }.filter { $0.label == fact.label }.map(\.value)
        #expect(SiteAnswers(spec: site.spec, calendar: site.calendar).offers(in: [fact]).map(Set.init) == [Set(all)] && all.count == choices.count)
        #expect(SiteAnswers(spec: site.spec, calendar: site.calendar).offers(in: [Fact(fact.label, .text("none of the choices"), origin: .entered)]) == [[]])
    }
}
