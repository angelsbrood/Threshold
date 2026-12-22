import Bench
import Fields
import Foundation
import Household
import Local
import MockKit
import Testing

/// Milestone 9, A4: the bench takes any domain. A domain is the file's own label, the
/// counterparty and the words a brief carries are read from the expected facts through the
/// site's own record, and a household comes by path. The probe's bid is the domain no list
/// names: `Eval/examples/`, with its household's spec and file in `households/`.
@Suite("The bench takes any domain")
struct AnyDomainTests {
    static let examples = evalRoot.appending(path: "examples")
    static let spec = examples.appending(path: "households/households-p1.json")
    static let file = examples.appending(path: "households/p1.json")
    static let scenarios = try! ScenarioFolder.load(evalRoot.appending(path: "scenarios")).flatMap(\.scenarios)
    static func scenario(_ id: String) -> Scenario { scenarios.first { $0.id == id }! }
    static func bid() throws -> ScenarioFile { try #require(try ScenarioFolder.load(examples).first) }

    @Test("The probe's bid reads with its own domain, auctions, which no list names; a domain that isn't a slug is a problem; coverage counts it under its label")
    func freeLabel() throws {
        let bid = try Self.bid()
        #expect(bid.domain == "auctions" && bid.problems.isEmpty, "\(bid.problems)")
        var odd = bid
        odd.domain = "Online Auctions"
        #expect(odd.problems.contains { $0.contains("the domain Online Auctions isn't a slug") })
        let coverage = Coverage(bid.scenarios)
        #expect(coverage.domains == ["auctions"] && coverage.report.contains("aucti"))
    }

    @Test("The counterparty is read from the site's data by the facts' types: the party its record holds for the expected facts, else the reference's holder, else the site's own party; none where the site keeps no record")
    func counterparty() throws {
        #expect(try Self.bid().scenarios.first?.counterparty == "Quillmoor Auctions")
        #expect(Self.scenario("ardvane-coast-rail-a1").counterparty == "Ardvane Coast Rail")
        #expect(Self.scenario("bloomer-and-batch-a1").counterparty == "Bloomer & Batch")
        #expect(Self.scenario("chatter-a1").counterparty == "Juno Marsh")
        // A basket's record names no party: the site's own. A change's: the booking its reference is.
        #expect(Self.scenario("aqua-water-a1").counterparty == "Aqua Water")
        #expect(Self.scenario("civic-desk-a1").counterparty == "Housing advice")
        // An answer's site keeps no record.
        #expect(Self.scenario("hall-access-a1").counterparty == nil)
    }

    @Test("A brief carries what the agent can't find by itself, read from the expected facts: a party the person chooses by first name, the person's own words, a reference")
    func carries() throws {
        #expect(Self.scenario("chatter-a1").carries == ["Juno", "I'm running ten minutes late."])
        #expect(Self.scenario("civic-desk-a1").carries == ["CD-2093"])
        // The site's own party, an item's name, a service, a change's action and a form's answers are the agent's to find.
        for id in ["bloomer-and-batch-a1", "ardvane-coast-rail-a1", "aqua-water-a1"] { #expect(Self.scenario(id).carries.isEmpty, "\(id)") }
        let bid = try #require(try Self.bid().scenarios.first)
        #expect(bid.carries == (bid.ask.carries ?? []))
    }

    @Test("A household by path: a spec the generator makes it from, with the words it names, or a file written by hand; the bid's p1 is the probe's either way")
    func householdsByPath() throws {
        let made = try #require(try ScenarioHouseholds.byPath([Self.spec], ids: ["p1"])["p1"])
        let written = try #require(try ScenarioHouseholds.byPath([Self.file], ids: ["p1"])["p1"])
        #expect(made.file == written.file)
        #expect(!made.never.isEmpty && written.never.isEmpty)
        #expect(Set(made.domains.values).count == HouseholdSpec.milestone7Domains.count && written.domains.isEmpty)
        // Beside the set's: the set's own households still come from the set.
        #expect(Set(try ScenarioHouseholds.load(evalFolder, split: .dev, ids: ["p1", "h11"], adding: [Self.spec]).keys) == ["p1", "h11"])
        // The set has no p1; two paths giving it are refused; a path gives only the ids asked for.
        #expect(throws: (any Error).self) { try ScenarioHouseholds.load(evalFolder, split: .dev, ids: ["p1"]) }
        #expect(throws: ScenarioRunError.self) { try ScenarioHouseholds.byPath([Self.spec, Self.file], ids: ["p1"]) }
        #expect(try ScenarioHouseholds.byPath([Self.spec, Self.file], ids: ["h11"]).isEmpty)
        #expect(try ScenarioHouseholds.ids([Self.spec, Self.file]) == ["p1"])
        // The original sites' h1 is a file no spec makes: refused from the set as before, read by its path, and
        // the set's own household is the same with the path as without it.
        let h1 = evalFolder.root.appending(path: "dev/households/h1.json")
        #expect(throws: ScenarioRunError.self) { try ScenarioHouseholds.load(evalFolder, split: .dev, ids: ["h1"]) }
        let without = try ScenarioHouseholds.load(evalFolder, split: .dev, ids: ["h11"])
        #expect(throws: ScenarioRunError.self, "no path given is the load as it was") { try ScenarioHouseholds.load(evalFolder, split: .dev, ids: ["h1", "h11"], adding: []) }
        let with = try ScenarioHouseholds.load(evalFolder, split: .dev, ids: ["h1", "h11"], adding: [h1])
        #expect(Set(with.keys) == ["h1", "h11"] && with["h11"]?.file == without["h11"]?.file && with["h11"]?.never == without["h11"]?.never)
        // A file with the sealed split's mark is refused unread.
        let folder = FileManager.default.temporaryDirectory.appending(path: "threshold-any-domain-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let marked = folder.appending(path: "p1.json")
        try (try Data(contentsOf: Self.file) + Data(EvalSet.canaryMark.utf8)).write(to: marked)
        #expect(throws: SetError.self) { try ScenarioHouseholds.byPath([marked], ids: ["p1"]) }
        // The bid's households: none missing with its spec by path, and p1 missing without it.
        let bid = [try Self.bid()]
        #expect(ScenarioFolder.householdProblems(bid, folder: evalFolder, split: .dev, adding: [Self.spec]).isEmpty)
        #expect(ScenarioFolder.householdProblems(bid, folder: evalFolder, split: .dev).count == 1)
    }

    @Test("A spec names its own domains, in the order its households draw them; one that names none draws milestone 7's twelve and refuses a wording bearing on another")
    func specDomains() throws {
        var spec = try HouseholdSpec.load(evalFolder, .dev, .m8)
        let wording = try JSONDecoder().decode(HouseholdSpec.EntryFiller.self, from: Data(#"""
            {"bears": ["auctions"], "kind": "note", "text": "I never bid on a lot without reading its condition report.", "who": "mine"}
            """#.utf8))
        spec.domainEntries = (spec.domainEntries ?? []) + [wording]
        var generator = HouseholdGenerator(spec)
        #expect(throws: HouseholdGeneratorError.self) { try generator.generate() }
        spec.domains = HouseholdSpec.milestone7Domains + ["auctions"]
        generator = HouseholdGenerator(spec)
        let (households, _) = try generator.generate()
        #expect(!households.isEmpty)
        for (name, file) in households {
            let domains = try #require(generator.domains[name])
            let entry = try #require(domains.first { $0.value == "auctions" }, "\(name)")
            #expect(file.entries.first { $0.id == entry.key }?.text == wording.text, "\(name)")
            #expect(HouseholdGenerator.entryCount(spec).contains(file.entries.count), "\(name)")
        }
    }
}
