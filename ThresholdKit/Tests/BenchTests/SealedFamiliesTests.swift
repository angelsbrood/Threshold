@testable import Bench
import Foundation
import Local
import Testing

/// Milestone 7's sealed families (PLAN-M7 B9): written apart into the sealed split, with the
/// canary, each naming a sealed household its spec makes. These tests make their own from
/// development's files in a scratch folder; nothing here reads the repository's sealed split.
@Suite("Milestone 7's sealed families: the split, the canary and the households")
struct SealedFamiliesTests {
    /// The repository's development scenarios.
    static var scenarios: URL { evalRoot.appending(path: "scenarios") }

    /// A scratch evaluation folder holding one sealed family: a development family naming h21,
    /// moved to the test split with the canary and naming h41, beside a sealed household spec
    /// made from development's milestone 7 spec with its households renumbered from h41.
    func sealedFolder() throws -> (folder: EvalFolder, family: ScenarioFile) {
        let folder = EvalFolder(FileManager.default.temporaryDirectory.appending(path: "SealedFamilies-\(UUID().uuidString)"))
        var spec = try HouseholdSpec.load(evalFolder, .dev, .m7)
        spec.split = .test
        spec.canary = EvalSet.canary
        for index in spec.households.indices { spec.households[index].id = "h\(41 + index)" }
        try writeSpec(spec, in: folder)
        var generator = HouseholdGenerator(spec)
        for (name, household) in try generator.generate().0 { try folder.writeHousehold(household, name, split: .test) }
        var family = try #require(try ScenarioFolder.load(Self.scenarios).first { $0.household == "h21" })
        family.split = .test
        family.household = "h41"
        try write(family, in: folder)
        return (folder, family)
    }

    func writeSpec(_ spec: HouseholdSpec, in folder: EvalFolder) throws {
        let url = HouseholdSpec.file(folder, .test, .m7)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try EvalFolder.encoder.encode(spec).write(to: url)
    }

    func scenarios(_ folder: EvalFolder) -> URL { folder.folder(.test).appending(path: "scenarios") }

    /// Writes `family` into the sealed split's scenarios/, with the canary at its top unless told not to.
    func write(_ family: ScenarioFile, in folder: EvalFolder, canary: Bool = true) throws {
        var object = try JSONSerialization.jsonObject(with: EvalFolder.encoder.encode(family)) as! [String: Any]
        if canary { object["canary"] = EvalSet.canary }
        let url = scenarios(folder).appending(path: "\(family.id).json")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]).write(to: url)
    }

    @Test("A sealed family reads from the test split only with its canary, and never as development")
    func canary() throws {
        let (folder, family) = try sealedFolder()
        #expect(try ScenarioFolder.load(scenarios(folder), split: .test).map(\.id) == [family.id])
        #expect(throws: SetError.canaryInDevelopment("scenarios/\(family.id).json")) { try ScenarioFolder.load(scenarios(folder)) }
        try write(family, in: folder, canary: false)
        #expect(throws: SetError.sealedWithoutCanary("scenarios/\(family.id).json")) { try ScenarioFolder.load(scenarios(folder), split: .test) }
    }

    @Test("Each household a family names must be in its split, as its spec makes it: missing, unmade or changed since, it's a problem naming the family")
    func households() throws {
        let (folder, family) = try sealedFolder()
        let files = try ScenarioFolder.load(scenarios(folder), split: .test)
        #expect(ScenarioFolder.householdProblems(files, folder: folder, split: .test).isEmpty)

        // A household no spec makes and no file holds.
        var stranger = family
        stranger.household = "h99"
        let strange = ScenarioFolder.householdProblems([stranger], folder: folder, split: .test)
        #expect(strange.count == 1 && strange[0].hasPrefix("\(family.id): ") && strange[0].contains("households/h99.json"))

        // The household's file deleted.
        try FileManager.default.removeItem(at: folder.folder(.test).appending(path: EvalFolder.householdPath("h41")))
        #expect(ScenarioFolder.householdProblems(files, folder: folder, split: .test) == ["\(family.id): \(SetError.missing("sealed/households/h41.json"))"])

        // The spec changed since it made the file.
        let (changed, _) = try sealedFolder()
        var spec = try HouseholdSpec.load(changed, .test, .m7)
        spec.seed += 1
        try writeSpec(spec, in: changed)
        #expect(ScenarioFolder.householdProblems(files, folder: changed, split: .test)
                == ["\(family.id): \(ScenarioRunError.household("h41", "its spec no longer makes its file: regenerate it"))"])
    }

    @Test("A sealed pass reads the sealed split's scenarios/, there or through a link, and only families its pre-registration pins")
    func families() throws {
        let (folder, family) = try sealedFolder()
        // The repository's v3, as a draft: it's frozen (d14a541), and a frozen one pins nothing more.
        var draft = try Preregistration.load(evalFolder, .m7)
        draft.frozen = nil
        try (EvalFolder.encoder.encode(draft) + Data("\n".utf8)).write(to: Preregistration.file(folder, .m7))
        try Preregistration.pinSealed(folder, "scenarios/\(family.id).json", .m7)
        let name = "\(family.id).json"
        try Seal.checkFamilies([name], in: scenarios(folder), folder: folder, sets: .m7)

        // Through a link, as a worktree's Eval/sealed links to the main checkout's.
        let link = FileManager.default.temporaryDirectory.appending(path: "SealedLink-\(UUID().uuidString)")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder.folder(.test))
        try Seal.checkFamilies([name], in: link.appending(path: "scenarios"), folder: folder, sets: .m7)

        // A family written after the pins, and a folder elsewhere.
        #expect(throws: SealError.familiesUnpinned(["scenarios/sealed-late.json"])) {
            try Seal.checkFamilies([name, "sealed-late.json"], in: scenarios(folder), folder: folder, sets: .m7)
        }
        #expect(throws: SealError.familiesElsewhere(Self.scenarios.path)) {
            try Seal.checkFamilies([name], in: Self.scenarios, folder: folder, sets: .m7)
        }
        // A household's pin isn't a family's.
        try Preregistration.pinSealed(folder, EvalFolder.householdPath("h41"), .m7)
        #expect(throws: SealError.familiesUnpinned(["scenarios/h41.json"])) {
            try Seal.checkFamilies([name, "h41.json"], in: scenarios(folder), folder: folder, sets: .m7)
        }
    }

    @Test("Every household development's scenarios name is there, as its spec makes it")
    func developmentHouseholds() throws {
        #expect(ScenarioFolder.householdProblems(try ScenarioFolder.load(Self.scenarios), folder: evalFolder, split: .dev).isEmpty)
    }

    @Test("The repository's v3: version 3, no Claude, both arms' bars against their stage 2 figures, the configuration at 7909471, and decision 6's minimums")
    func preregistration() throws {
        let v3 = try Preregistration.load(evalFolder, .m7)
        #expect(v3.version == 3)
        #expect(v3.claudeCap == 0)
        #expect(v3.targets.map(\.id) == ["R1", "S1"])
        let s1 = try #require(v3.targets.first { $0.id == "S1" }).claim
        #expect(s1.contains("151/301") && s1.contains("140/301") && s1.contains("40.17%") && s1.contains("36.51%"))
        #expect(v3.stockPass.contains("7909471") && v3.stockPass.contains("L·–·I, the primary arm") && v3.stockPass.contains("then L·K·I"))
        #expect(v3.minimums == ["scenarios.test": ["families": 6, "scenarios": 60]])
        // v1 and v2 pin nothing v3 may pin, and v3's pins are its own.
        for other in [EvalSets.m5, .m6] {
            #expect(Set(try Preregistration.load(evalFolder, other).sealedFiles.keys).isDisjoint(with: v3.sealedFiles.keys))
        }
    }
}
