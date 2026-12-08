import ArgumentParser
import Bench
import Foundation

// MARK: - local sets

extension LocalCommand {
    struct Sets: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Make the evaluation sets from their specs (Eval/dev/spec/, and Eval/sealed/spec/ on this Mac).",
            subcommands: [Generate.self]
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
            @Argument(help: "briefs.") var kind: SetKind
            @Option(name: .customLong("split"), help: "dev or test.") var splitName: SplitName = .dev
            @Option(help: "The evaluation folder. Default: Eval/ in the repository this tool was built from.")
            var set: String = EvalOptions.repositorySet.path

            func run() async throws {
                let folder = EvalFolder(URL(filePath: set))
                let split: Split = splitName == .dev ? .dev : .test
                switch kind {
                case .briefs:
                    var generator = BriefGenerator(try BriefSpec.load(folder, split))
                    let generated = try generator.generate()
                    let kept: [BriefItem]
                    do {
                        kept = try folder.load(BriefItem.self, "briefs.json", split: split, access: .inspection).filter { $0.source != "generated" }
                    } catch SetError.missing {
                        kept = []
                    }
                    if split == .test { try Preregistration.checkDraft(folder) }
                    try folder.write(kept + generated, "briefs.json", split: split)
                    if split == .test { try Preregistration.pinSealed(folder, "briefs.json") }
                    let tasks = generated.filter { $0.paraphraseOf == nil }
                    print("[sets] \(split.rawValue) briefs: \(tasks.count) generated tasks, \(generated.count - tasks.count) rewordings of "
                          + "\(Set(generated.compactMap(\.paraphraseOf)).count), \(kept.count) kept from before")
                    for tier in ["explicit", "indirect", "lookalike"] {
                        print("[sets]   \(tier): \(tasks.filter { $0.tier == tier }.count) tasks, \(Set(tasks.filter { $0.tier == tier }.map(\.template)).count) templates")
                    }
                    let categories = BriefCoverage(tasks).tasksByCategory
                    print("[sets]   tasks per category: " + categories.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
                }
            }
        }
    }
}

enum SetKind: String, ExpressibleByArgument {
    case briefs
}
