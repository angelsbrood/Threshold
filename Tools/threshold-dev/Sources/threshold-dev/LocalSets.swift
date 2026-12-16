import ArgumentParser
import Bench
import Fields
import Foundation

// MARK: - local sets

extension LocalCommand {
    struct Sets: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Make the evaluation sets from their specs (Eval/dev/spec/, and Eval/sealed/spec/ on this Mac).",
            subcommands: [Generate.self, Import.self]
        )

        struct Generate: AsyncParsableCommand {
            static let configuration = CommandConfiguration(
                abstract: "Generate a split's tasks from its spec, the same tasks for the same spec.",
                discussion: """
                    Replaces the split's generated items and keeps the rest (milestone 4's, the person's). For the \
                    sealed split, the file gets the canary and the pre-registration pins its new hash; a frozen \
                    pre-registration refuses. Prints counts only.
                    """
            )
            @Argument(help: "briefs, households (the households and their asks), or judgments (the pairs, from the frames `local frames` installed).")
            var kind: SetKind
            @Option(name: .customLong("split"), help: "dev or test.") var splitName: SplitName = .dev
            @Option(help: "The evaluation folder. Default: Eval/ in the repository this tool was built from.")
            var set: String = EvalOptions.repositorySet.path
            @Option(help: "m5 (milestone 5's sets: asks.json, pre-registration v1), m6 (milestone 6's, beside them: asks-m6.json and briefs-m6.json, pre-registration v2), m7 (milestone 7's households, from spec/households-m7.json, with no asks) or m8 (milestone 8's, from spec/households-m8.json, likewise). m6 makes households and briefs; m7 and m8 households only.")
            var sets: EvalSets = .m5

            func validate() throws {
                if sets == .m6, kind == .judgments { throw ValidationError("milestone 6's sets are households and asks, and briefs: local sets generate households|briefs --sets m6") }
                if sets.householdsOnly, kind != .households { throw ValidationError("\(sets.rawValue)'s sets are households, with no asks: local sets generate households --sets \(sets.rawValue)") }
            }

            func run() async throws {
                let folder = EvalFolder(URL(filePath: set))
                let split: Split = splitName == .dev ? .dev : .test
                let sets = sets
                switch kind {
                case .briefs:
                    let briefsFile = sets.file("briefs.json")
                    var generator = BriefGenerator(try BriefSpec.load(folder, split, sets))
                    let generated = try generator.generate()
                    let kept: [BriefItem]
                    do {
                        kept = try folder.load(BriefItem.self, briefsFile, split: split, access: .inspection).filter { $0.source != "generated" }
                    } catch SetError.missing {
                        kept = []
                    }
                    if split == .test { try Preregistration.checkWritable(folder, [briefsFile], sets) }
                    try folder.write(kept + generated, briefsFile, split: split)
                    if split == .test { try Preregistration.pinSealed(folder, briefsFile, sets) }
                    let tasks = generated.filter { $0.paraphraseOf == nil }
                    print("[sets] \(split.rawValue) briefs: \(tasks.count) generated tasks, \(generated.count - tasks.count) rewordings of "
                          + "\(Set(generated.compactMap(\.paraphraseOf)).count), \(kept.count) kept from before")
                    for tier in ["explicit", "indirect", "lookalike"] {
                        print("[sets]   \(tier): \(tasks.filter { $0.tier == tier }.count) tasks, \(Set(tasks.filter { $0.tier == tier }.map(\.template)).count) templates")
                    }
                    if sets != .m5 {
                        let kinds = [Commitment.Kind.order, .booking, .message].map { kind in "\(kind.rawValue) \(tasks.filter { ($0.commitment ?? .order) == kind }.count)" }
                        print("[sets]   by kind: " + kinds.joined(separator: ", "))
                    }
                    let categories = BriefCoverage(tasks).tasksByCategory
                    print("[sets]   tasks per category: " + categories.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
                case .households:
                    let asksFile = sets.file("asks.json")
                    let spec = try HouseholdSpec.load(folder, split, sets)
                    // A spec with an empty quota makes households only (milestone 7's): no asks file is written.
                    let makesAsks = spec.quota?.isEmpty != true
                    var generator = HouseholdGenerator(spec)
                    let (households, generated) = try generator.generate()
                    var kept: [AskItem] = []
                    if makesAsks {
                        do {
                            kept = try folder.load(AskItem.self, asksFile, split: split, access: .inspection).filter { $0.source != "generated" }
                        } catch SetError.missing {
                            kept = []
                        }
                    }
                    if split == .test {
                        try Preregistration.checkWritable(folder, (makesAsks ? [asksFile] : []) + households.map { EvalFolder.householdPath($0.name) }, sets)
                    }
                    for (name, household) in households { try folder.writeHousehold(household, name, split: split) }
                    if makesAsks { try folder.write(kept + generated, asksFile, split: split) }
                    if split == .test {
                        if makesAsks { try Preregistration.pinSealed(folder, asksFile, sets) }
                        for (name, _) in households { try Preregistration.pinSealed(folder, EvalFolder.householdPath(name), sets) }
                    }
                    let asks = kept + generated
                    for (name, household) in households {
                        let compartment = household.compartment
                        print("[sets] \(split.rawValue) \(name): \(compartment.entries.count) entries (\(compartment.entries.filter(\.sensitive).count) ask first), "
                              + "\(compartment.profiles.count) profiles, \(generated.filter { $0.household == name }.count) asks")
                        if let domains = generator.domains[name], !domains.isEmpty {
                            let askFirst = compartment.entries.filter { domains[$0.id] != nil && $0.sensitive }.count
                            print("[sets]   \(name) domains: \(Set(domains.values).count) of \(Taxonomy.Domain.allCases.count), \(domains.count) entries (\(askFirst) ask first): "
                                  + Taxonomy.Domain.allCases.map { domain in "\(domain.rawValue) \(domains.values.filter { $0 == domain }.count)" }.joined(separator: ", "))
                        }
                    }
                    guard makesAsks else {
                        print("[sets] \(split.rawValue) \(households.count) households, no asks file: the spec makes no asks")
                        return
                    }
                    let share = AskShare(asks)
                    print("[sets] \(split.rawValue) \(asksFile): \(asks.count) over \(Set(asks.map(\.household)).count) households, \(kept.count) kept from before; "
                          + share.description)
                    if sets == .m6 {
                        let families = Dictionary(grouping: asks, by: { $0.family ?? "shop" })
                        print("[sets]   by family: " + families.keys.sorted().map { family in
                            let items = families[family]!
                            return "\(family) \(items.count) (\(items.filter { $0.expects != nil && $0.profile == HouseholdIDs.home }.count) a run can make)"
                        }.joined(separator: ", "))
                    }
                case .judgments:
                    let spec = try FrameSpec.load(folder, split)
                    let scenes = try folder.load(SceneItem.self, "frames/scenes.json", split: split, access: .inspection)
                    let (generated, adversarial) = try spec.judgments(scenes)
                    let kept: [JudgmentItem]
                    do {
                        kept = try folder.load(JudgmentItem.self, "judgments.json", split: split, access: .inspection).filter { $0.source != "generated" }
                    } catch SetError.missing {
                        kept = []
                    }
                    if split == .test { try Preregistration.checkDraft(folder) }
                    try folder.write(kept + generated, "judgments.json", split: split)
                    try folder.write(adversarial, "adversarial.json", split: split)
                    if split == .test {
                        try Preregistration.pinSealed(folder, "judgments.json")
                        try Preregistration.pinSealed(folder, "adversarial.json")
                    }
                    let coverage = FrameCoverage(kept + generated)
                    print("[sets] \(split.rawValue) judgments: \(generated.count) generated over \(Set(generated.map(\.frame)).count) frames, \(kept.count) kept from before")
                    print("[sets]   \(coverage.description)")
                    print("[sets] \(split.rawValue) adversarial: \(adversarial.count) pairs over \(Set(adversarial.map(\.frame)).count) frames")
                    let preregistration = try Preregistration.load(folder)
                    let short = coverage.shortfalls(preregistration, "frames", split) + FrameCoverage(adversarial).shortfalls(preregistration, "adversarial", split)
                    print("[sets]   minimums: " + (short.isEmpty ? "all met" : "short: \(short.joined(separator: "; "))"))
                }
            }
        }
    }
}

extension LocalCommand.Sets {
    struct Import: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Add the person's sealed tasks, from the writing page's file, to the sealed briefs.",
            discussion: """
                Checks every task by the briefs set's rules (each need and detail in the task's words, no detail a \
                need, the labels the page offers, no value of the synthetic profile) and imports nothing if one \
                fails. Replaces the person's tasks already there and keeps the rest; the file gets the canary and \
                the pre-registration pins its new hash; a frozen pre-registration refuses. Prints counts only, \
                never a task's words.
                """
        )
        @Argument(help: "The writing page's download (threshold-sealed-tasks.json).")
        var file: String
        @Option(help: "The evaluation folder. Default: Eval/ in the repository this tool was built from.")
        var set: String = EvalOptions.repositorySet.path

        func run() async throws {
            let folder = EvalFolder(URL(filePath: set))
            let imported = try PersonTasks.load(URL(filePath: file)).items()
            let kept = try folder.importPersonTasks(imported)
            let facts = imported.flatMap(\.facts)
            let categories = Dictionary(grouping: facts, by: { $0.category ?? "" }).mapValues(\.count)
            print("[sets] test briefs: \(imported.count) of the person's tasks imported, \(kept.count) kept; \(imported.map(\.needs.count).reduce(0, +)) needs, "
                  + "\(facts.count) details (\(facts.filter { $0.identifier == .direct }.count) direct), \(imported.filter { $0.count != nil }.count) with a count")
            print("[sets]   details per category: " + categories.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
            let wanted = try Preregistration.load(folder).minimum("briefs", .test, "person")
            print("[sets]   the person's tasks: \(imported.count) of at least \(wanted)" + (imported.count >= wanted ? "" : ", short"))
        }
    }
}

extension EvalSets: ExpressibleByArgument {}

enum SetKind: String, ExpressibleByArgument {
    case briefs
    case households
    case judgments
}
