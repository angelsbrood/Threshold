import Bench
import Fields
import Foundation
import Household
import Testing

/// Milestone 7's households (PLAN-M7 B5): a version 3 spec makes a version 2 household's makeup
/// plus an entry for every taxonomy domain and a few ask-first ones, and no asks. Versions 1
/// and 2 make the same households as before, with no domain entries.
@Suite("Milestone 7's households: version 3")
struct HouseholdV3Tests {
    func spec() throws -> HouseholdSpec { try HouseholdSpec.load(evalFolder, .dev, .m7) }

    func generated(_ spec: HouseholdSpec) throws -> (households: [(name: String, file: HouseholdFile)], domains: [String: [UUID: Taxonomy.Domain]]) {
        var generator = HouseholdGenerator(spec)
        let (households, asks) = try generator.generate()
        #expect(asks.isEmpty || spec.version != 3, "a version 3 spec makes no asks")
        return (households, generator.domains)
    }

    @Test("The same spec makes the same bytes, the committed households are the spec's, and no asks file is written")
    func deterministic() throws {
        let a = try generated(try spec()), b = try generated(try spec())
        #expect(a.households.map(\.name) == ["h21", "h22", "h23", "h24"] && a.households.map(\.name) == b.households.map(\.name))
        #expect(try a.households.map { try $0.file.encoded() } == b.households.map { try $0.file.encoded() })
        #expect(a.domains == b.domains)
        for (name, file) in a.households {
            #expect(try evalFolder.household(name, split: .dev, access: .development) == file, "\(name): run `threshold-dev local sets generate households --sets m7`")
        }
        #expect(EvalSets.m7.file("spec/households.json") == "spec/households-m7.json" && EvalSets.m6.file("asks.json") == "asks-m6.json"
                && EvalSets.m5.file("asks.json") == "asks.json")
        #expect(!FileManager.default.fileExists(atPath: evalFolder.folder(.dev).appending(path: EvalSets.m7.file("asks.json")).path))
    }

    @Test("Version 3 adds an ordinary entry for every domain and three ask-first ones; versions 1 and 2 add none")
    func domainEntries() throws {
        let spec = try spec()
        #expect(spec.version == 3)
        let (households, domains) = try generated(spec)
        for (name, file) in households {
            let ids = try #require(domains[name])
            let entries = Dictionary(uniqueKeysWithValues: file.entries.map { ($0.id, $0) })
            #expect(ids.count == Taxonomy.Domain.allCases.count + 3, "\(name)")
            #expect(Set(ids.values) == Set(Taxonomy.Domain.allCases), "\(name): every domain")
            #expect(ids.keys.allSatisfy { entries[$0] != nil }, "\(name): every domain entry is the file's")
            let askFirst = ids.keys.filter { entries[$0]?.sensitive == true }
            #expect(askFirst.count == 3 && Set(askFirst.map { ids[$0]! }).count == 3, "\(name): three ask-first, each in a domain of its own")
            for domain in Taxonomy.Domain.allCases {
                #expect(ids.keys.contains { ids[$0] == domain && entries[$0]?.sensitive == false }, "\(name): an ordinary \(domain.rawValue) entry")
            }
            // The rest is a version 2 household's makeup, in version 2's range.
            #expect((30...50).contains(file.entries.count - ids.count), "\(name)")
            #expect(file.defaultProfile == HouseholdIDs.home && file.compartment.malformation == nil, "\(name)")
            #expect(file.entries.allSatisfy { entry in !SyntheticProfile.canaries.contains { entry.text.localizedCaseInsensitiveContains($0) } }, "\(name)")
            #expect(file.entries.allSatisfy { !$0.text.contains("{") && !$0.text.contains("}") }, "\(name)")
        }
        // Versions 1 and 2: the same households as committed, and no domain entries.
        for (sets, version) in [(EvalSets.m5, nil), (.m6, 2)] as [(EvalSets, Int?)] {
            let older = try HouseholdSpec.load(evalFolder, .dev, sets)
            let bare = older.domainEntries == nil && older.domainSlots == nil
            #expect(older.version == version && bare, "\(sets)")
            let (households, domains) = try generated(older)
            #expect(Set(domains.keys) == Set(households.map(\.name)) && domains.values.allSatisfy(\.isEmpty), "\(sets)")
            for (name, file) in households {
                #expect(try evalFolder.household(name, split: .dev, access: .development) == file, "\(sets) \(name)")
            }
        }
    }

    @Test("Each version's entry range, and version 3's enforced: a household below 45 or above 65 is refused")
    func range() throws {
        let spec = try spec()
        #expect(HouseholdGenerator.entryCount(spec) == 45...65)
        #expect(HouseholdGenerator.entryCount(try HouseholdSpec.load(evalFolder, .dev, .m6)) == 30...50)
        #expect(HouseholdGenerator.entryCount(try HouseholdSpec.load(evalFolder, .dev, .m5)) == 30...40)
        for (_, file) in try generated(spec).households { #expect(HouseholdGenerator.entryCount(spec).contains(file.entries.count)) }

        // The person alone: a version 2 makeup of 23 entries and the domains' 15 is 38.
        var plan = spec.households[0]
        plan.id = "h29"
        plan.people = []
        plan.work = false
        var alone = spec
        alone.households = [plan]
        #expect(throws: HouseholdGeneratorError.size("h29", 38)) { _ = try generated(alone) }
        // Everyone, each adult with two sizes, and work: more than 65.
        plan.people = ["partner", "flatmate", "daughter", "nana", "brother", "friend"]
        plan.work = true
        var crowded = spec
        crowded.households = [plan]
        for adult in ["flatmate", "nana", "brother", "friend"] { crowded.people[adult]?.sizes = ["top", "sock"] }
        do {
            _ = try generated(crowded)
            Issue.record("a crowded household was made")
        } catch HouseholdGeneratorError.size(let name, let count) {
            #expect(name == "h29" && count > 65, "\(count)")
        }
    }

    @Test("Refusals: a domain wording that bears on no domain or two, a domain with no ordinary wording, too few ask-first domains")
    func refusals() throws {
        let spec = try spec()
        let first = try #require(spec.domainEntries?.first)
        for bears in [["travels"], ["travel", "home"], []] {
            var stray = spec
            stray.domainEntries?[0].bears = bears
            #expect(throws: HouseholdGeneratorError.unknownDomain("h21", first.text), "\(bears)") { _ = try generated(stray) }
        }
        var tagged = spec
        tagged.domainEntries?[0].bears = (first.bears ?? []) + ["window"]
        #expect(throws: Never.self, "a domain and a tag") { _ = try generated(tagged) }

        var noTravel = spec
        noTravel.domainEntries?.removeAll { $0.bears == ["travel"] && $0.sensitive != true }
        #expect(throws: HouseholdGeneratorError.emptyPool("h21", "domain travel")) { _ = try generated(noTravel) }

        var fewAskFirst = spec
        let keep: Set<String> = ["bills", "home"]
        fewAskFirst.domainEntries = fewAskFirst.domainEntries?.filter { $0.sensitive != true || keep.contains($0.bears?.first ?? "") }
        #expect(throws: HouseholdGeneratorError.emptyPool("h21", "ask-first domain entries")) { _ = try generated(fewAskFirst) }

        // A slot with no values is left unfilled: the household's one ordinary home wording names its pet.
        let cat = try #require(spec.domainEntries?.first { $0.text.contains("{pet}") && $0.bears == ["home"] })
        var noSlots = spec
        noSlots.domainSlots = nil
        noSlots.domainEntries?.removeAll { $0.bears == ["home"] && $0.sensitive != true && $0.text != cat.text }
        #expect(throws: HouseholdGeneratorError.unfilledSlot("h21", cat.text)) { _ = try generated(noSlots) }
    }
}
