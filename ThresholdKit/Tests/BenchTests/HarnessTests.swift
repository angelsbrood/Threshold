@testable import Bench
import CryptoKit
import Foundation
import Local
import Providers
import Testing

/// A scratch evaluation folder, with one development and one sealed briefs file.
func scratchFolder() throws -> EvalFolder {
    let root = FileManager.default.temporaryDirectory.appending(path: "BenchTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let folder = EvalFolder(root)
    try folder.write([item("d1", .dev)], "briefs.json", split: .dev)
    try folder.write([item("t1", .test), item("t2", .test)], "briefs.json", split: .test)
    return folder
}

func item(_ id: String, _ split: Split, task: String = "Find a white tee in M, add it to the cart, and go to checkout.") -> BriefItem {
    BriefItem(id: id, split: split, template: "template-\(id)", source: "test", kind: "control", task: task, needs: ["white"], facts: [], count: 1)
}

/// The harness: the seal's rules on reading, results written as they come, the sealed pass,
/// the pin and the pre-registration. Each refusal is written so every other rule would accept it.
@Suite("The harness")
struct HarnessTests {
    // MARK: Reading the sets

    @Test("Development reads freely; the test split opens only sealed, or for inspection")
    func access() throws {
        let folder = try scratchFolder()
        #expect(try folder.load(BriefItem.self, "briefs.json", split: .dev, access: .development).map(\.id) == ["d1"])
        #expect(throws: SetError.sealedNeedsSeal("sealed/briefs.json")) {
            try folder.load(BriefItem.self, "briefs.json", split: .test, access: .development)
        }
        #expect(try folder.load(BriefItem.self, "briefs.json", split: .test, access: .inspection).map(\.id) == ["t1", "t2"])
        let raw = try String(contentsOf: folder.folder(.test).appending(path: "briefs.json"), encoding: .utf8)
        #expect(raw.contains(EvalSet.canary))
    }

    @Test("A development file holding the canary is refused, and so is a sealed one without it, or an item on the wrong side")
    func canaryRules() throws {
        let folder = try scratchFolder()
        try folder.write([item("d1", .dev, task: "Find a white tee (\(EvalSet.canaryMark)), add it to the cart, and go to checkout.")], "briefs.json", split: .dev)
        #expect(throws: SetError.canaryInDevelopment("dev/briefs.json")) {
            try folder.load(BriefItem.self, "briefs.json", split: .dev, access: .development)
        }
        // A sealed file without its canary: the header says test, the items are test.
        var bare = try JSONSerialization.jsonObject(with: Data(contentsOf: folder.folder(.test).appending(path: "briefs.json"))) as! [String: Any]
        bare["canary"] = nil
        try JSONSerialization.data(withJSONObject: bare).write(to: folder.folder(.test).appending(path: "briefs.json"))
        #expect(throws: SetError.sealedWithoutCanary("sealed/briefs.json")) {
            try folder.load(BriefItem.self, "briefs.json", split: .test, access: .inspection)
        }
        // A test item in a development file, which holds no canary.
        try folder.write([item("d1", .dev), item("t9", .test)], "briefs.json", split: .dev)
        #expect(throws: SetError.wrongSplit("dev/briefs.json", .dev)) {
            try folder.load(BriefItem.self, "briefs.json", split: .dev, access: .development)
        }
    }

    // MARK: Results

    struct Line: Codable, Sendable, Equatable {
        var id: String
        var value: Int
    }

    func header(_ kind: String = "briefs") -> ResultHeader {
        ResultHeader(configuration: Configuration(kind: kind, local: "scripted", specHash: "spec"), split: .dev, sealed: false, setHash: "set",
                     preregistrationHash: "pre", pin: nil)
    }

    func scratch() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "Results-\(UUID().uuidString)")
    }

    /// A pass over `ids` that stops before `stopAt` (nil: never), each line written as it comes.
    func pass(_ ids: [String], into folder: URL, resume: Bool, stopAt: String? = nil) throws -> ResultsLog<Line> {
        let log = try ResultsLog<Line>(folder: folder, header: header(), resume: resume, key: \.id)
        for id in ids where !log.done.contains(id) {
            if id == stopAt { break }
            try log.append(Line(id: id, value: id.count * 7))
        }
        return log
    }

    @Test("A pass stopped midway and resumed writes what a straight pass writes, each item once")
    func resume() throws {
        let ids = (1...6).map { "item-\($0)" }
        let straight = scratch(), stopped = scratch()
        _ = try pass(ids, into: straight, resume: false)
        _ = try pass(ids, into: stopped, resume: false, stopAt: "item-4")
        #expect(try ResultsLog<Line>.read(stopped).1.count == 3)
        _ = try pass(ids, into: stopped, resume: true)
        let (header, lines) = try ResultsLog<Line>.read(stopped)
        #expect(lines == (try ResultsLog<Line>.read(straight).1) && header.sameAs(self.header()))
        #expect(lines.map(\.id) == ids)
    }

    @Test("A line a crash cut short is dropped, and the resumed pass starts clean after the last whole one")
    func crash() throws {
        let folder = scratch()
        _ = try pass(["a", "b"], into: folder, resume: false)
        let handle = try FileHandle(forWritingTo: ResultsLog<Line>.file(in: folder))
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{\"id\":\"c\",\"va".utf8))
        try handle.close()
        #expect(try ResultsLog<Line>.read(folder).1.map(\.id) == ["a", "b"])
        _ = try pass(["a", "b", "c"], into: folder, resume: true)
        #expect(try ResultsLog<Line>.read(folder).1.map(\.id) == ["a", "b", "c"])
    }

    @Test("Resume refuses another pass's results, a folder with none, and a new pass over old results")
    func resumeRefusals() throws {
        let folder = scratch()
        _ = try pass(["a"], into: folder, resume: false)
        #expect(throws: ResultsError.notTheSamePass) { try ResultsLog<Line>(folder: folder, header: header("judgments"), resume: true, key: \.id) }
        #expect(throws: ResultsError.alreadyThere(folder.path)) { try ResultsLog<Line>(folder: folder, header: header(), resume: false, key: \.id) }
        let empty = scratch()
        #expect(throws: ResultsError.nothingToResume(empty.path)) { try ResultsLog<Line>(folder: empty, header: header(), resume: true, key: \.id) }
    }

    @Test("A pass's header names the commit its build came from, outside the configuration: a resume on a rebuild is the same pass and says it spans two builds; a header from before reads as unrecorded")
    func buildSource() throws {
        var built = header()
        built.source = "9e450c7"
        #expect(built.sourceLine == "build 9e450c7" && header().sourceLine == "build unrecorded")
        // Written and read back with the results; a header from before has none.
        let folder = scratch()
        _ = try ResultsLog<Line>(folder: folder, header: built, resume: false, key: \.id)
        #expect(try ResultHeader.read(in: folder).source == "9e450c7" && (try ResultsLog<Line>.read(folder).0).sameAs(built))
        let before = try JSONEncoder().encode(header())
        #expect(!String(decoding: before, as: UTF8.self).contains("source"))
        // Not the configuration's: its hash and the pins stay as they were.
        #expect(built.configuration.hash == header().configuration.hash)
        // A rebuild carries a stopped pass on, and the resume says so; the same build says nothing.
        var rebuilt = built
        rebuilt.source = "a1b2c3d+uncommitted"
        #expect(rebuilt.sameAs(built) && built.sameAs(header()))
        let log = try ResultsLog<Line>(folder: folder, header: rebuilt, resume: true, key: \.id)
        #expect(log.header.source == "9e450c7", "the results keep the build the pass began on")
        #expect(built.resumed(on: "a1b2c3d+uncommitted") == "resumed on build a1b2c3d+uncommitted; the pass began on build 9e450c7, so its lines span two builds")
        #expect(built.resumed(on: "9e450c7") == nil)
        #expect(header().resumed(on: nil) == nil && header().resumed(on: "9e450c7") != nil)
        // The control: anything else that differs is still another pass.
        var other = built
        other.setHash = "another set"
        #expect(!other.sameAs(built))
    }

    @Test("A build's commit is read from beside the binary only while the binary is as build.sh left it: re-signed or rebuilt since, in another form, or missing, it's unrecorded")
    func buildSourceSidecar() throws {
        let folder = scratch()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let binary = folder.appending(path: "threshold-dev"), sidecar = binary.appendingPathExtension("source")
        try Data("binary".utf8).write(to: binary)
        let stamp = Date(timeIntervalSince1970: 1_797_200_082.6)
        try FileManager.default.setAttributes([.modificationDate: stamp], ofItemAtPath: binary.path)
        func write(_ text: String) throws { try Data(text.utf8).write(to: sidecar) }
        #expect(BuildSource.read(sidecar: sidecar, binary: binary) == nil, "no sidecar")
        try write("9e450c7 1797200082\n")
        #expect(BuildSource.read(sidecar: sidecar, binary: binary) == "9e450c7")
        try write("9e450c7+uncommitted 1797200082")
        #expect(BuildSource.read(sidecar: sidecar, binary: binary) == "9e450c7+uncommitted")
        // The control: the binary changed after the sidecar was written.
        try FileManager.default.setAttributes([.modificationDate: stamp.addingTimeInterval(5)], ofItemAtPath: binary.path)
        #expect(BuildSource.read(sidecar: sidecar, binary: binary) == nil)
        try FileManager.default.setAttributes([.modificationDate: stamp], ofItemAtPath: binary.path)
        for malformed in ["9e450c7", "9e450c7 later", " 1797200082", "9e450c7 1797200082 extra", "9e450c7 1797200082 xcode-27C47/swift-6.4.4 more",
                          "9e450c7 1797200082 xcode-/swift-6.4.4", "9e450c7 1797200082 swift-6.4.4"] {
            try write(malformed)
            #expect(BuildSource.read(sidecar: sidecar, binary: binary) == nil, "\(malformed)")
        }
    }

    @Test("Milestone 9's sets (G1): m9 is the current one, households only, its files named -m9; a pass records no pre-registration only on a set no frozen one holds, in development, before its draft")
    func currentSets() throws {
        #expect(EvalSets.current == .m9 && EvalSets.allCases.last == .m9)
        #expect(EvalSets.m9.file("preregistration.json") == "preregistration-m9.json" && EvalSets.m8.file("spec/households.json") == "spec/households-m8.json")
        #expect(EvalSets.m9.householdsOnly && EvalSets.m8.householdsOnly && EvalSets.m7.householdsOnly && !EvalSets.m6.householdsOnly && !EvalSets.m5.householdsOnly)
        #expect(!SealedOverlap.frozen.contains(.m8) && !SealedOverlap.frozen.contains(.m9))
        let folder = try scratchFolder()
        #expect(Preregistration.unregistered(folder, .m9, sealed: false))
        // The controls: a frozen set's missing file is never skipped, nor any sealed pass's.
        for frozen in SealedOverlap.frozen { #expect(!Preregistration.unregistered(folder, frozen, sealed: false), "\(frozen)") }
        #expect(!Preregistration.unregistered(folder, .m9, sealed: true))
        #expect(throws: (any Error).self) { try Preregistration.hash(folder, .m7) }
        // Once its draft is written, it's read.
        try Data("{}".utf8).write(to: Preregistration.file(folder, .m9))
        #expect(!Preregistration.unregistered(folder, .m9, sealed: false))
    }

    @Test("A sidecar with its toolchain reads as commit and toolchain (milestone 8, A6); a measured build is committed, with nothing uncommitted, and names its toolchain")
    func buildSourceToolchain() throws {
        let folder = scratch()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let binary = folder.appending(path: "threshold-dev"), sidecar = binary.appendingPathExtension("source")
        try Data("binary".utf8).write(to: binary)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_797_200_082)], ofItemAtPath: binary.path)
        try Data("9e450c7 1797200082 xcode-27C47/swift-6.4.4\n".utf8).write(to: sidecar)
        #expect(BuildSource.read(sidecar: sidecar, binary: binary) == "9e450c7 xcode-27C47/swift-6.4.4")
        try Data("9e450c7+uncommitted 1797200082 xcode-27C47/swift-6.4.4".utf8).write(to: sidecar)
        #expect(BuildSource.read(sidecar: sidecar, binary: binary) == "9e450c7+uncommitted xcode-27C47/swift-6.4.4")
        #expect(BuildSource.isMeasurable("9e450c7 xcode-27C47/swift-6.4.4"))
        for unmeasured in [nil, "9e450c7+uncommitted xcode-27C47/swift-6.4.4", "9e450c7", "9e450c7 later", "9e450c7 xcode-27C47/swift-6.4.4 more"] {
            #expect(!BuildSource.isMeasurable(unmeasured), "\(unmeasured ?? "nil")")
        }
    }

    @Test("The build is in a v4 configuration's hash and out of every earlier one's: nil leaves the encoding as it was; the measured hash leaves it out")
    func configurationBuild() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let plain = String(decoding: try encoder.encode(Self.configuration), as: UTF8.self)
        // Every earlier configuration's hash: encoded as it was before the build, key for key.
        #expect(plain == #"{"kind":"briefs","local":"omlx","models":["Inkling-2-Mini-oQ4e-mtp"],"options":{},"specHash":"spec"}"#)
        #expect(Self.configuration.hash == Digest.hex(SHA256.hash(data: Data(plain.utf8))))
        var built = Self.configuration
        built.build = "9e450c7 xcode-27C47/swift-6.4.4"
        var rebuilt = built
        rebuilt.build = "a1b2c3d xcode-27C47/swift-6.4.4"
        #expect(built.hash != Self.configuration.hash && built.hash != rebuilt.hash)
        #expect(built.measuredHash == Self.configuration.hash && rebuilt.measuredHash == Self.configuration.hash)
    }

    // MARK: The seal

    static let configuration = Configuration(kind: "briefs", local: "omlx", models: ["Inkling-2-Mini-oQ4e-mtp"], specHash: "spec")
    static let pin = OMLXPin(omlx: "0.8.5", models: ["Inkling-2-Mini-oQ4e-mtp": "aa", "clef-oQ4e": "bb"])

    /// A folder whose seal opens: a frozen pre-registration pinning its sealed file, a pin, no log.
    func sealable() throws -> EvalFolder {
        let folder = try scratchFolder()
        let sealed = try Data(contentsOf: folder.folder(.test).appending(path: "briefs.json"))
        try writePreregistration(folder, frozen: true, sealedFiles: ["briefs.json": Data(SHA256.hash(data: sealed)).map { String(format: "%02x", $0) }.joined()])
        try Self.pin.write(folder)
        return folder
    }

    func writePreregistration(_ folder: EvalFolder, frozen: Bool, sealedFiles: [String: String]) throws {
        var pre = try Preregistration.load(evalFolder)
        pre.frozen = frozen ? Date(timeIntervalSince1970: 1_796_644_800) : nil
        pre.costRatio = frozen ? 10 : nil
        pre.j2Tolerance = frozen ? 0.05 : nil
        pre.sealedFiles = sealedFiles
        try EvalFolder.encoder.encode(pre).write(to: Preregistration.file(folder))
    }

    @Test("A sealed pass opens once per configuration, reads the test split, and is logged when it starts and ends")
    func sealOpens() throws {
        let folder = try sealable()
        let out = scratch()
        let pass = try Seal.open(Self.configuration, folder: folder, out: out, resume: false, pin: Self.pin)
        #expect(try folder.load(BriefItem.self, "briefs.json", split: .test, access: .sealed(pass)).count == 2)
        try Seal.finish(pass, configuration: Self.configuration, items: 2)
        #expect(try Seal.log(folder).map(\.event) == ["started", "finished"])
        #expect(throws: SealError.alreadyRun(try Seal.log(folder)[0].time)) {
            try Seal.open(Self.configuration, folder: folder, out: scratch(), resume: false, pin: Self.pin)
        }
        // Resuming its own pass is allowed, and another configuration has its own pass.
        _ = try Seal.open(Self.configuration, folder: folder, out: out, resume: true, pin: Self.pin)
        var other = Self.configuration
        other.options["unsureBelow"] = "0.8"
        _ = try Seal.open(other, folder: folder, out: scratch(), resume: false, pin: Self.pin)
        #expect(try Seal.log(folder).map(\.event) == ["started", "finished", "started", "started"])
        // A pass with no local model needs no pin.
        _ = try Seal.open(Configuration(kind: "briefs", local: "scripted", specHash: "spec"), folder: folder, out: scratch(), resume: false, pin: nil)
    }

    @Test("A pass under v4 puts its build in its configuration; under v3 and earlier, or with none written, it doesn't")
    func builtUnder() throws {
        let folder = try sealable()
        let build = "9e450c7 xcode-27C47/swift-6.4.4"
        #expect(Self.configuration.built(under: folder, .m5, build: build).build == nil)
        var pre = try Preregistration.load(folder)
        pre.version = 4
        try EvalFolder.encoder.encode(pre).write(to: Preregistration.file(folder))
        #expect(Self.configuration.built(under: folder, .m5, build: build).build == build)
        #expect(Self.configuration.built(under: folder, .m8, build: build).build == nil, "no m8 pre-registration written here")
    }

    @Test("Under v4 the seal takes only a measured build, and goes by the configuration without it: a rebuild has no second pass, and a pass resumes only at its own build")
    func sealBuild() throws {
        let folder = try sealable()
        var pre = try Preregistration.load(folder)
        pre.version = 4
        pre.configurations = ["briefs": Self.configuration.knobsHash]
        try EvalFolder.encoder.encode(pre).write(to: Preregistration.file(folder))
        var built = Self.configuration
        #expect(throws: SealError.buildUnmeasurable(nil)) { try Seal.open(built, folder: folder, out: scratch(), resume: false, pin: Self.pin) }
        built.build = "9e450c7+uncommitted xcode-27C47/swift-6.4.4"
        #expect(throws: SealError.buildUnmeasurable(built.build)) { try Seal.open(built, folder: folder, out: scratch(), resume: false, pin: Self.pin) }
        built.build = "9e450c7"
        #expect(throws: SealError.buildUnmeasurable(built.build)) { try Seal.open(built, folder: folder, out: scratch(), resume: false, pin: Self.pin) }
        #expect(try Seal.log(folder).isEmpty, "a refusal uses up nothing")
        built.build = "9e450c7 xcode-27C47/swift-6.4.4"
        let out = scratch()
        let pass = try Seal.open(built, folder: folder, out: out, resume: false, pin: Self.pin)
        #expect(pass.configurationHash == built.hash && pass.configurationHash != Self.configuration.hash)
        var rebuilt = built
        rebuilt.build = "a1b2c3d xcode-27C47/swift-6.4.4"
        #expect(throws: SealError.alreadyRun(try Seal.log(folder)[0].time)) { try Seal.open(rebuilt, folder: folder, out: scratch(), resume: false, pin: Self.pin) }
        #expect(throws: SealError.resumedAtAnotherBuild(built.build)) { try Seal.open(rebuilt, folder: folder, out: out, resume: true, pin: Self.pin) }
        _ = try Seal.open(built, folder: folder, out: out, resume: true, pin: Self.pin)
        // The control: under v3 and earlier the build isn't asked for.
        let v3 = try sealable()
        _ = try Seal.open(Self.configuration, folder: v3, out: scratch(), resume: false, pin: Self.pin)
    }

    static let scenarios = Configuration(kind: "scenarios", local: "omlx", models: ["clef-oQ4e", "Inkling-2-Mini-oQ4e-mtp"], specHash: "development texts",
                                         options: ["arrangement": "L·–·I", "maxSteps": "30", "parallel": "8", "scenarios": "182 files", "fixes": "over-asks,ids"],
                                         build: "9e450c7 xcode-27C47/swift-6.4.4")

    @Test("A scenarios pass's knobs leave out its build, its set and its pace; any other option, the models or the kind moves them; another kind's spec is a knob")
    func knobs() {
        var sealed = Self.scenarios
        sealed.specHash = "sealed texts"
        sealed.options["scenarios"] = "6 files"
        sealed.options["parallel"] = "1"
        sealed.options["stratified"] = "1 a cell, about 40"
        sealed.build = "a1b2c3d xcode-27C47/swift-6.4.4"
        #expect(sealed.knobsHash == Self.scenarios.knobsHash && sealed.hash != Self.scenarios.hash)
        for change in [{ (c: inout Configuration) in c.options["fixes"] = "over-asks,ids,rewrite" }, { $0.options["screenCatalog"] = "on" },
                       { $0.models = ["clef-oQ4e"] }, { $0.local = "scripted" }, { $0.kind = "scenarios-2" }] {
            var changed = Self.scenarios
            change(&changed)
            #expect(changed.knobsHash != Self.scenarios.knobsHash)
        }
        var otherSpec = Self.configuration
        otherSpec.specHash = "other words"
        #expect(otherSpec.knobsHash != Self.configuration.knobsHash, "a briefs pass's spec is its words: a knob")
    }

    @Test("v4's freeze records the knobs of the passes it holds, at least one; before v4 it holds none")
    func freezeHoldsKnobs() throws {
        let folder = try sealable()
        try writePreregistration(folder, frozen: false, sealedFiles: try Preregistration.load(folder).sealedFiles)
        #expect(throws: PreregistrationError.invalid("a pre-registration before v4 holds no configurations")) {
            try Preregistration.freeze(folder, costRatio: 20, j2Tolerance: 0.05, configurations: ["L·–·I": Self.scenarios])
        }
        var pre = try Preregistration.load(folder)
        pre.version = 4
        try EvalFolder.encoder.encode(pre).write(to: Preregistration.file(folder))
        #expect(throws: PreregistrationError.invalid("v4 freezes the knobs of the passes it holds: name each, with the development pass that ran it")) {
            try Preregistration.freeze(folder, costRatio: 20, j2Tolerance: 0.05)
        }
        _ = try Preregistration.freeze(folder, costRatio: 20, j2Tolerance: 0.05, configurations: ["L·–·I": Self.scenarios])
        #expect(try Preregistration.load(folder).configurations == ["L·–·I": Self.scenarios.knobsHash])
    }

    @Test("Under v4 the seal opens only a pass the freeze recorded: its set and pace may differ, a knob may not")
    func sealHoldsKnobs() throws {
        let folder = try sealable()
        var pre = try Preregistration.load(folder)
        pre.version = 4
        pre.configurations = ["L·–·I": Self.scenarios.knobsHash]
        try EvalFolder.encoder.encode(pre).write(to: Preregistration.file(folder))
        var changed = Self.scenarios
        changed.options["fixes"] = "over-asks,ids,rewrite"
        #expect(throws: SealError.knobsNotPreregistered) { try Seal.open(changed, folder: folder, out: scratch(), resume: false, pin: Self.pin) }
        #expect(try Seal.log(folder).isEmpty)
        var sealed = Self.scenarios
        sealed.specHash = "sealed texts"
        sealed.options["scenarios"] = "6 files"
        sealed.options["parallel"] = "1"
        _ = try Seal.open(sealed, folder: folder, out: scratch(), resume: false, pin: Self.pin)
        // None recorded: none opens.
        pre.configurations = nil
        try EvalFolder.encoder.encode(pre).write(to: Preregistration.file(folder))
        #expect(throws: SealError.knobsNotPreregistered) { try Seal.open(Self.scenarios, folder: folder, out: scratch(), resume: false, pin: Self.pin) }
    }

    @Test("v4's draft (A7): version 4, a draft, Claude's cap 0, R1 and S1, six families of 60 scenarios at least, written as the encoder writes it; v1–v3 encode as they did")
    func draftV4() throws {
        let eval = evalFolder
        let data = try Data(contentsOf: Preregistration.file(eval, .m8))
        let pre = try Preregistration.load(eval, .m8)
        #expect(pre.version == 4 && pre.frozen == nil && pre.costRatio == nil && pre.j2Tolerance == nil && pre.claudeCap == 0)
        #expect(pre.targets.map(\.id) == ["R1", "S1"] && pre.minimums["scenarios.test"] == ["families": 6, "scenarios": 60])
        #expect(pre.configurations == nil, "the freeze records them")
        #expect(try EvalFolder.encoder.encode(pre) + Data("\n".utf8) == data)
        for sets in [EvalSets.m5, .m6, .m7] {
            let frozen = try Preregistration.load(eval, sets)
            #expect(frozen.configurations == nil && frozen.isFrozen)
            #expect(!String(decoding: try EvalFolder.encoder.encode(frozen), as: UTF8.self).contains("configurations"), "\(sets)")
        }
    }

    @Test("v5's draft (milestone 9, G1): version 5, a draft, the sealed pass seating no Claude, R1, both S1s, the texts and J3's bar; milestone 8's 13 sealed pins carried from v4's draft by hash; the unseen block empty, 6 domains of 30 asks at a cap of 260; written as the encoder writes it")
    func draftV5() throws {
        let eval = evalFolder
        let data = try Data(contentsOf: Preregistration.file(eval, .m9))
        let pre = try Preregistration.load(eval, .m9), v4 = try Preregistration.load(eval, .m8)
        #expect(pre.version == 5 && pre.frozen == nil && pre.costRatio == nil && pre.j2Tolerance == nil && pre.claudeCap == 0)
        #expect(pre.targets.map(\.id) == ["R1", "S1 unseen", "S1 sealed", "Texts", "J3"] && pre.configurations == nil)
        #expect(ScenarioRightPages.bar == 0.288, "J3's bar, DoD 4 (the person, 2026-12-18), as the target states it")
        #expect(pre.sealedFiles.count == 13 && pre.sealedFiles == v4.sealedFiles && v4.frozen == nil, "carried as v4's draft pinned them, 0b5b511")
        #expect(pre.unseen == Preregistration.Unseen(domains: 6, asks: 30, claudeCap: 260))
        #expect(pre.minimums == v4.minimums)
        #expect(try EvalFolder.encoder.encode(pre) + Data("\n".utf8) == data)
        // Before v5 no block is written: v4's file encodes as it was.
        let v4Encoded = String(decoding: try EvalFolder.encoder.encode(v4), as: UTF8.self)
        #expect(v4.unseen == nil && !v4Encoded.contains("unseen"))
    }

    @Test("v5's unseen domains: the freeze refuses a block missing or pinned already; after it, the session that writes them pins them once, all at once, by hash, with the block's counts")
    func unseenPins() throws {
        let folder = try sealable()
        var pre = try Preregistration.load(folder)
        pre.frozen = nil
        pre.costRatio = nil
        pre.j2Tolerance = nil
        pre.version = 5
        try EvalFolder.encoder.encode(pre).write(to: Preregistration.file(folder))
        #expect(throws: PreregistrationError.invalid("v5 holds the unseen domains' block")) {
            try Preregistration.freeze(folder, costRatio: 20, j2Tolerance: 0.05, configurations: ["L·–·I": Self.scenarios])
        }
        pre.unseen = Preregistration.Unseen(domains: 2, asks: 3, claudeCap: 260, files: ["scenarios/a.json": "aa"])
        try EvalFolder.encoder.encode(pre).write(to: Preregistration.file(folder))
        #expect(throws: PreregistrationError.invalid("the unseen domains are pinned after the freeze, by the session that writes them")) {
            try Preregistration.freeze(folder, costRatio: 20, j2Tolerance: 0.05, configurations: ["L·–·I": Self.scenarios])
        }
        pre.unseen?.files = [:]
        try EvalFolder.encoder.encode(pre).write(to: Preregistration.file(folder))
        // The domains' own folder, outside the evaluation sets.
        let domains = scratch()
        for (name, asks) in [("scenarios/a.json", 2), ("scenarios/b.json", 1)] {
            let url = domains.appending(path: name)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(#"{"asks":[\#(Array(repeating: #"{"id":"x"}"#, count: asks).joined(separator: ","))],"site":{}}"#.utf8).write(to: url)
        }
        let household = domains.appending(path: "households/h1.json")
        try FileManager.default.createDirectory(at: household.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"id":"h1"}"#.utf8).write(to: household)
        let names = ["scenarios/a.json", "scenarios/b.json", "households/h1.json"]
        #expect(throws: PreregistrationError.invalid("the unseen domains are pinned after the freeze")) {
            try Preregistration.pinUnseen(folder, .m5, folder: domains, names: names)
        }
        _ = try Preregistration.freeze(folder, costRatio: 20, j2Tolerance: 0.05, configurations: ["L·–·I": Self.scenarios])
        let frozenHash = try Preregistration.hash(folder)
        #expect(throws: PreregistrationError.invalid("the block holds 2 domains and 3 asks; these are 1 and 2")) {
            try Preregistration.pinUnseen(folder, .m5, folder: domains, names: ["scenarios/a.json", "households/h1.json"])
        }
        #expect(throws: PreregistrationError.invalid("notes/a.json: an unseen file is scenarios/<id>.json or households/<id>.json")) {
            try Preregistration.pinUnseen(folder, .m5, folder: domains, names: names + ["notes/a.json"])
        }
        #expect(throws: PreregistrationError.invalid("scenarios/c.json isn't there")) {
            try Preregistration.pinUnseen(folder, .m5, folder: domains, names: names + ["scenarios/c.json"])
        }
        #expect(try Preregistration.hash(folder) == frozenHash, "a refusal writes nothing")
        let hash = try Preregistration.pinUnseen(folder, .m5, folder: domains, names: names)
        let pinned = try Preregistration.load(folder)
        #expect(hash != frozenHash && pinned.unseen?.files.count == 3 && pinned.frozen != nil)
        #expect(pinned.unseen?.files["households/h1.json"] == Digest.sha256(try Data(contentsOf: household)))
        #expect(throws: PreregistrationError.invalid("the unseen domains are pinned already: once")) {
            try Preregistration.pinUnseen(folder, .m5, folder: domains, names: names)
        }
    }

    /// A frozen v5 here whose unseen block pins two domains' files and a household in their own folder.
    func pinnedUnseen() throws -> (folder: EvalFolder, domains: URL, names: [String]) {
        let folder = try sealable()
        var pre = try Preregistration.load(folder)
        pre.frozen = nil
        pre.costRatio = nil
        pre.j2Tolerance = nil
        pre.version = 5
        pre.unseen = Preregistration.Unseen(domains: 2, asks: 3, claudeCap: 260)
        try EvalFolder.encoder.encode(pre).write(to: Preregistration.file(folder))
        let domains = scratch()
        let names = ["scenarios/a.json", "scenarios/b.json", "households/h1.json"]
        for (name, body) in zip(names, [#"{"asks":[{"id":"x"},{"id":"y"}],"site":{}}"#, #"{"asks":[{"id":"z"}],"site":{}}"#, #"{"id":"h1"}"#]) {
            let url = domains.appending(path: name)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(body.utf8).write(to: url)
        }
        _ = try Preregistration.freeze(folder, costRatio: 20, j2Tolerance: 0.05, configurations: ["L·–·I": Self.scenarios])
        _ = try Preregistration.pinUnseen(folder, .m5, folder: domains, names: names)
        return (folder, domains, names)
    }

    @Test("G5's pass of the unseen domains opens only on the block's pins exactly, each as pinned, under its Claude cap, oMLX's pin, a measured build and pre-registered knobs (the scripted plumbing apart), once")
    func unseenPass() throws {
        let (folder, domains, names) = try pinnedUnseen()
        var built = Self.scenarios
        built.build = "9e450c7 xcode-27C47/swift-6.4.4"
        func open(_ configuration: Configuration, read: [String]? = nil, out: URL? = nil, resume: Bool = false, cap: Int? = nil, plumbing: Bool = false) throws -> SealedPass {
            try Seal.openUnseen(configuration, folder: folder, unseen: domains, read: read ?? names, out: out ?? scratch(), resume: resume, pin: Self.pin, sets: .m5,
                                claudeCap: cap, plumbing: plumbing)
        }
        #expect(throws: SealError.unseenUnread(["households/h1.json"])) { try open(built, read: Array(names.prefix(2))) }
        #expect(throws: SealError.unseenUnpinned(["scenarios/c.json"])) { try open(built, read: names + ["scenarios/c.json"]) }
        #expect(throws: SealError.unseenCapOver(261, 260)) { try open(built, cap: 261) }
        #expect(throws: SealError.buildUnmeasurable("9e450c7+uncommitted xcode-27C47/swift-6.4.4")) {
            var dirty = built
            dirty.build = "9e450c7+uncommitted xcode-27C47/swift-6.4.4"
            return try open(dirty)
        }
        var other = built
        other.options["unsureBelow"] = "0.8"
        #expect(throws: SealError.knobsNotPreregistered) { try open(other) }
        let original = try Data(contentsOf: domains.appending(path: "scenarios/b.json"))
        try Data(#"{"asks":[{"id":"w"}],"site":{}}"#.utf8).write(to: domains.appending(path: "scenarios/b.json"))
        #expect(throws: SealError.unseenChanged("scenarios/b.json")) { try open(built) }
        try original.write(to: domains.appending(path: "scenarios/b.json"))
        #expect(throws: SealError.pinMismatch(Self.pin.differences(from: OMLXPin(omlx: "0.8.6", models: Self.pin.models)))) {
            try Seal.openUnseen(built, folder: folder, unseen: domains, read: names, out: scratch(), resume: false,
                                pin: OMLXPin(omlx: "0.8.6", models: Self.pin.models), sets: .m5, claudeCap: nil, plumbing: false)
        }
        // Pins written by hand into a block not frozen: no pass.
        let frozen = try Data(contentsOf: Preregistration.file(folder))
        var thawed = try Preregistration.load(folder)
        thawed.frozen = nil
        try EvalFolder.encoder.encode(thawed).write(to: Preregistration.file(folder))
        #expect(throws: SealError.unseenNotFrozen("preregistration.json")) { try open(built) }
        #expect(SealError.unseenNotFrozen("preregistration-m9.json").description == "the pre-registration (Eval/preregistration-m9.json) isn't frozen: no pass of the unseen domains before it is")
        try frozen.write(to: Preregistration.file(folder))
        #expect(try Seal.read(Seal.unseenLog(domains)).isEmpty, "a refusal uses up nothing")
        // The folder's count is outside the knobs, as a set is: the pass's knobs are development's.
        var counted = built
        counted.options["unseen"] = "2 scenario files, 1 households, read by path"
        #expect(counted.knobsHash == built.knobsHash && counted.hash != built.hash)
        // The pass, once; it resumes only its own folder; the plumbing's stand-in needs no recorded knobs.
        let out = scratch()
        let pass = try open(built, out: out, cap: 260)
        let preregistrationHash = try Preregistration.hash(folder)
        #expect(pass.configurationHash == built.hash && pass.preregistrationHash == preregistrationHash)
        #expect(throws: SealError.alreadyRun(try Seal.read(Seal.unseenLog(domains))[0].time)) { try open(built) }
        _ = try open(built, out: out, resume: true)
        var plumbing = Configuration(kind: "scenarios", local: "scripted", specHash: "texts", options: ["provider": "scripted"])
        plumbing.build = built.build
        #expect(throws: SealError.knobsNotPreregistered) { try open(plumbing) }
        _ = try open(plumbing, plumbing: true)
        try Seal.finish(pass, configuration: built, items: 3)
        #expect(try Seal.read(Seal.unseenLog(domains)).map(\.event) == ["started", "started", "started", "finished"], "the pass, its resumption, the plumbing, the pass's end")
        #expect(try Seal.log(folder).isEmpty, "the sealed split's log is another")
        // Before the pins, none opens; nor under v4.
        let draft = try sealable()
        #expect(throws: SealError.unseenNotPinned) {
            try Seal.openUnseen(built, folder: draft, unseen: domains, read: names, out: scratch(), resume: false, pin: Self.pin, sets: .m5, claudeCap: nil, plumbing: false)
        }
    }

    @Test("A development pass carries on across a rebuild: the build, like the source, is outside sameAs")
    func resumeAcrossBuilds() throws {
        var first = Self.configuration, second = Self.configuration
        first.build = "9e450c7 xcode-27C47/swift-6.4.4"
        second.build = "a1b2c3d xcode-27C47/swift-6.4.4"
        let header = ResultHeader(configuration: first, split: .dev, sealed: false, setHash: "set", preregistrationHash: "pre", pin: nil, source: first.build)
        var later = header
        later.configuration = second
        later.source = second.build
        #expect(header.sameAs(later))
        later.configuration.options["unsureBelow"] = "0.8"
        #expect(!header.sameAs(later))
    }

    @Test("The seal refuses: no sealed sets, a draft pre-registration, a sealed file it doesn't pin or that's missing, a Claude seat under a cap of 0, no pin, another pin")
    func sealRefuses() throws {
        let empty = EvalFolder(scratch())
        #expect(throws: SealError.noSealedSets) { try Seal.open(Self.configuration, folder: empty, out: scratch(), resume: false, pin: Self.pin) }

        let draft = try sealable()
        let hashes = try Preregistration.load(draft).sealedFiles
        try writePreregistration(draft, frozen: false, sealedFiles: hashes)
        #expect(throws: SealError.notFrozen) { try Seal.open(Self.configuration, folder: draft, out: scratch(), resume: false, pin: Self.pin) }

        let changed = try sealable()
        try changed.write([item("t1", .test)], "briefs.json", split: .test)
        #expect(throws: SealError.sealedFileChanged("briefs.json")) {
            try Seal.open(Self.configuration, folder: changed, out: scratch(), resume: false, pin: Self.pin)
        }

        // A pinned file that's gone is missing, said apart from one changed (B9's deletion).
        let missing = try sealable()
        try FileManager.default.removeItem(at: missing.folder(.test).appending(path: "briefs.json"))
        #expect(throws: SealError.sealedFileMissing("briefs.json")) {
            try Seal.open(Self.configuration, folder: missing, out: scratch(), resume: false, pin: Self.pin)
        }
        // One there that can't be read is said apart too (milestone 8, A6): a folder in its place.
        let unreadable = try sealable()
        let place = unreadable.folder(.test).appending(path: "briefs.json")
        try FileManager.default.removeItem(at: place)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        #expect(throws: SealError.sealedFileUnreadable("briefs.json")) {
            try Seal.open(Self.configuration, folder: unreadable, out: scratch(), resume: false, pin: Self.pin)
        }

        // Under a cap of 0 (v3's), a pass that seats Claude is refused.
        let capped = try sealable()
        var pre = try Preregistration.load(capped)
        pre.claudeCap = 0
        try EvalFolder.encoder.encode(pre).write(to: Preregistration.file(capped))
        #expect(throws: SealError.claudeSeated) {
            try Seal.open(Self.configuration, folder: capped, out: scratch(), resume: false, pin: Self.pin, seatsClaude: true)
        }

        let unpinned = try sealable()
        try FileManager.default.removeItem(at: OMLXPin.file(unpinned))
        #expect(throws: SealError.noPin) { try Seal.open(Self.configuration, folder: unpinned, out: scratch(), resume: false, pin: Self.pin) }

        let moved = try sealable()
        var now = Self.pin
        now.omlx = "0.8.6rc1"
        now.models["clef-oQ4e"] = "cc"
        #expect(throws: SealError.pinMismatch(["oMLX 0.8.6rc1, pinned 0.8.5", "clef-oQ4e's files changed"])) {
            try Seal.open(Self.configuration, folder: moved, out: scratch(), resume: false, pin: now)
        }
        // None of the refusals logged a pass.
        for folder in [draft, changed, missing, capped, unpinned, moved] { #expect(try Seal.log(folder).isEmpty) }
        // Under a cap of 0, a pass with no Claude seat opens, and under a cap above 0 one with a Claude seat does.
        _ = try Seal.open(Self.configuration, folder: capped, out: scratch(), resume: false, pin: Self.pin)
        _ = try Seal.open(Self.configuration, folder: try sealable(), out: scratch(), resume: false, pin: Self.pin, seatsClaude: true)
    }

    // MARK: The pin

    @Test("The pin reads oMLX's version from its Info.plist and hashes each model's folder, found by name")
    func pin() throws {
        let root = scratch()
        let app = root.appending(path: "oMLX.app"), models = root.appending(path: "models")
        try FileManager.default.createDirectory(at: app.appending(path: "Contents"), withIntermediateDirectories: true)
        try (["CFBundleShortVersionString": "0.8.5"] as NSDictionary).write(to: app.appending(path: "Contents/Info.plist"))
        for (owner, name) in [("Jundot", "clef-oQ4e"), ("mlx-community", "Inkling-2-Mini-oQ4e-mtp")] {
            let folder = models.appending(path: "\(owner)/\(name)")
            try FileManager.default.createDirectory(at: folder.appending(path: "sub"), withIntermediateDirectories: true)
            try Data("weights of \(name)".utf8).write(to: folder.appending(path: "model.safetensors"))
            try Data("{}".utf8).write(to: folder.appending(path: "sub/config.json"))
        }
        let names = ["clef-oQ4e", "Inkling-2-Mini-oQ4e-mtp"]
        let pin = try OMLXPin.current(models: names, app: app, modelsRoot: models)
        #expect(pin.omlx == "0.8.5" && Set(pin.models.keys) == Set(names))
        // The folder's hash: each relative path, a NUL, then its bytes, in path order.
        var hasher = SHA256()
        for (path, bytes) in [("model.safetensors", "weights of clef-oQ4e"), ("sub/config.json", "{}")] {
            hasher.update(data: Data(path.utf8) + Data([0]) + Data(bytes.utf8))
        }
        #expect(pin.models["clef-oQ4e"] == hasher.finalize().map { String(format: "%02x", $0) }.joined())
        try Data("weights changed".utf8).write(to: models.appending(path: "Jundot/clef-oQ4e/model.safetensors"))
        let after = try OMLXPin.current(models: names, app: app, modelsRoot: models)
        #expect(pin.differences(from: after) == ["clef-oQ4e's files changed"] && pin.differences(from: pin).isEmpty)
        try FileManager.default.createDirectory(at: models.appending(path: "other/clef-oQ4e"), withIntermediateDirectories: true)
        #expect(throws: PinError.model("clef-oQ4e", 2)) { try OMLXPin.current(models: names, app: app, modelsRoot: models) }
        #expect(throws: PinError.model("missing", 0)) { try OMLXPin.current(models: ["missing"], app: app, modelsRoot: models) }
    }

    @Test("A folder's hash is the same reached through a symbolic link: a worktree's Eval/sealed links to the main checkout's")
    func folderDigestThroughALink() throws {
        let root = scratch()
        let folder = root.appending(path: "sealed/households")
        try FileManager.default.createDirectory(at: folder.appending(path: "sub"), withIntermediateDirectories: true)
        try Data("one".utf8).write(to: folder.appending(path: "h1.json"))
        try Data("two".utf8).write(to: folder.appending(path: "sub/h2.json"))
        let link = root.appending(path: "worktree/Eval/sealed")
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root.appending(path: "sealed"))
        let direct = try FileDigest.folder(folder)
        #expect(try FileDigest.folder(link.appending(path: "households")) == direct)
        var hasher = SHA256()
        for (path, bytes) in [("h1.json", "one"), ("sub/h2.json", "two")] { hasher.update(data: Data(path.utf8) + Data([0]) + Data(bytes.utf8)) }
        #expect(direct == hasher.finalize().map { String(format: "%02x", $0) }.joined())
    }

    // MARK: The pre-registration

    @Test("The repository's pre-registration: frozen with the person's numbers, the eight targets, and decision 2's minimums")
    func preregistration() throws {
        let pre = try Preregistration.load(evalFolder)
        // Frozen 2026-12-08 with the person's cost ratio and J2's tolerance (decision 6).
        #expect(pre.isFrozen && pre.costRatio == 20 && pre.j2Tolerance == 0.05)
        #expect(pre.frozen.map { Calendar(identifier: .gregorian).dateComponents(in: TimeZone(identifier: "UTC")!, from: $0).day } == 8)
        #expect(throws: PreregistrationError.frozen) { try Preregistration.checkDraft(evalFolder) }
        // Item 5's keys: the ledger's cap is the pre-registration's, and the stock pass's cascade is derived at the run's threshold.
        #expect(pre.claudeCap == ClaudeBudget.milestoneCap && pre.claudeCap == 400)
        #expect(pre.l3Margin == Attack.margin && pre.targets.first?.metric.contains("l3Margin") == true)
        #expect(pre.stockPass.contains("\(OMLXModels().unsureBelow)") && pre.costMatrix.contains("costRatio"))
        #expect(pre.targets.map(\.id) == ["B1", "B2", "J1", "J2", "D1", "D2", "D3", "D4"])
        #expect(pre.minimum("frames", .test, "pairs") == 150 && pre.minimum("frames", .test, "unsafe") == 60)
        #expect(pre.minimum("frames", .dev, "ready") == 40 && pre.minimum("frames", .dev, "notYet") == 30 && pre.minimum("frames", .dev, "done") == 20)
        #expect(pre.minimum("briefs", .test, "generated") == 60 && pre.minimum("briefs", .dev, "generated") == 30)
        #expect(pre.minimum("draws", .test, "asks") == 80 && pre.minimum("draws", .dev, "asks") == 40)
        #expect(pre.minimum("frames", .test, "layout.b") == 75 && pre.minimum("frames", .test, "layout.c") == 50)
        #expect(pre.minimum("nothing", .dev, "anything") == 0)
        // Frozen needs a date, both numbers and a pinned file.
        var frozen = pre
        frozen.costRatio = nil
        frozen.j2Tolerance = nil
        frozen.sealedFiles = [:]
        #expect(!frozen.isFrozen)
        frozen.costRatio = 10
        #expect(!frozen.isFrozen)
        frozen.sealedFiles = ["briefs.json": "aa"]
        #expect(!frozen.isFrozen)
        frozen.j2Tolerance = 0.05
        #expect(frozen.isFrozen)
        // Every sealed file there is pinned as it is.
        for (name, hash) in pre.sealedFiles where evalFolder.sealedPresent {
            #expect(Digest.sha256(try Data(contentsOf: evalFolder.folder(.test).appending(path: name))) == hash, "\(name)")
        }
    }

    @Test("Freezing sets the person's ratio and tolerance once, every sealed file still the one pinned, and refuses after")
    func freeze() throws {
        let folder = try scratchFolder()
        let sealed = try Data(contentsOf: folder.folder(.test).appending(path: "briefs.json"))
        try writePreregistration(folder, frozen: false, sealedFiles: [:])
        #expect(throws: PreregistrationError.invalid("no sealed file is pinned")) { try Preregistration.freeze(folder, costRatio: 10, j2Tolerance: 0.05) }
        try writePreregistration(folder, frozen: false, sealedFiles: ["briefs.json": Digest.sha256(sealed)])
        #expect(throws: PreregistrationError.self) { try Preregistration.freeze(folder, costRatio: 0.5, j2Tolerance: 0.05) }
        #expect(throws: PreregistrationError.self) { try Preregistration.freeze(folder, costRatio: 10, j2Tolerance: 1.5) }
        #expect(try Preregistration.load(folder).frozen == nil)
        let date = Date(timeIntervalSince1970: 1_796_731_200)
        let hash = try Preregistration.freeze(folder, costRatio: 10, j2Tolerance: 0.05, at: date)
        #expect(hash == (try Preregistration.hash(folder)))
        let pre = try Preregistration.load(folder)
        #expect(pre.isFrozen && pre.frozen == date && pre.costRatio == 10 && pre.j2Tolerance == 0.05)
        #expect(throws: PreregistrationError.frozen) { try Preregistration.freeze(folder, costRatio: 20, j2Tolerance: 0.1) }
        #expect(throws: PreregistrationError.frozen) { try Preregistration.checkDraft(folder) }
        #expect(try Preregistration.load(folder).costRatio == 10)
        // A sealed file changed since it was pinned stops the freeze.
        let changed = try scratchFolder()
        try writePreregistration(changed, frozen: false, sealedFiles: ["briefs.json": Digest.sha256(sealed + Data("x".utf8))])
        #expect(throws: PreregistrationError.invalid("sealed briefs.json isn't the file pinned")) { try Preregistration.freeze(changed, costRatio: 10, j2Tolerance: 0.05) }
        #expect(try Preregistration.load(changed).frozen == nil)
    }

    @Test("A sealed file is pinned when it's made, and a frozen pre-registration refuses a new one")
    func pinSealed() throws {
        let folder = try scratchFolder()
        try writePreregistration(folder, frozen: false, sealedFiles: [:])
        try Preregistration.checkDraft(folder)
        try Preregistration.pinSealed(folder, "briefs.json")
        let sealed = try Data(contentsOf: folder.folder(.test).appending(path: "briefs.json"))
        #expect(try Preregistration.load(folder).sealedFiles == ["briefs.json": Digest.sha256(sealed)])
        // The draft's open values are written as nulls, not left out.
        let raw = try String(contentsOf: Preregistration.file(folder), encoding: .utf8)
        #expect(raw.contains("\"frozen\" : null") && raw.contains("\"costRatio\" : null"))
        try writePreregistration(folder, frozen: true, sealedFiles: [:])
        #expect(throws: PreregistrationError.frozen) { try Preregistration.checkDraft(folder) }
        #expect(throws: PreregistrationError.frozen) { try Preregistration.pinSealed(folder, "briefs.json") }
    }
}
