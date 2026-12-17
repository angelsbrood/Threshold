import Foundation

/// Where development holds a value the sealed sets hold (milestone 8, A5, after housekeeping H1).
///
/// The values: the sealed households' names, towns, streets, schools, brands and guarded topics,
/// their booking providers and contacts (names and ids), the sealed briefs' names, places,
/// organisations and contacts, and the sealed families' sites (name, host and owner). Each is
/// matched as whole words, case and accents folded, in every development text (`Eval/dev/`,
/// `Eval/scenarios/`, `Eval/originals/`) and in every development file's name.
///
/// Development can't see which value collides, so a session that may read the sealed side runs
/// it. Only the sets still held out are checked (milestone 9, H2): against their values nothing
/// is exempt but the kit's catalogue (shared by design, as the shop's products are), so the
/// session writing a held-out set renames its own values before pinning. The sets earlier
/// milestones froze are retired: their sealed passes ran, so their values are no longer held out,
/// and the scan only records where development holds them. That record leaves out, each with its
/// reason, what development keeps as it is: the hand-written seeds and items, the files holding
/// the suite's fixed 40, the households and specs those run on (milestones 5–7's, which the 40
/// and the seeds name members of), and the records of past runs, whose frames show what those
/// runs typed.
public enum SealedOverlap {
    /// A development file holding sealed values, in its text or its name.
    public struct Hit: Sendable, Equatable {
        public var file: String
        /// How many distinct values its text holds.
        public var inText: Int
        /// How many its name holds.
        public var inName: Int
    }

    /// The item sources that were written by hand (milestones 2–5's), kept as they are.
    public static let handWritten: Set<String> = ["handwritten", "probe1", "m4"]
    /// Milestones 2–4's hand-written households, by path under `Eval/`.
    public static let handWrittenFiles: Set<String> = ["households/synthetic.json", "dev/households/h1.json"]
    /// Milestones 5–7's development household specs and what they made (the households and the
    /// asks), which stay as they are: the suite's 40 and the seeds name members of those
    /// households, so new pools would leave them asking for people their households no longer
    /// have. Households generated from milestone 8 on come from a spec of fresh pools, scanned.
    public static let keptHouseholds: Set<String> = Set(["dev/spec/households.json", "dev/spec/households-m6.json", "dev/spec/households-m7.json",
                                                         "dev/asks.json", "dev/asks-m6.json", "dev/households/h2.json"]
                                                        + (11...16).map { "dev/households/h\($0).json" } + (21...24).map { "dev/households/h\($0).json" })
    /// Records of past runs, by folder under `Eval/`: stage 2's checkout frames and briefs.
    public static let records: [String] = ["dev/checkout/"]

    /// The sets earlier milestones froze: their sealed passes ran, and their pre-registrations
    /// pin their files. They're retired: no longer held out (milestone 9, H2).
    public static let frozen: [EvalSets] = [.m5, .m6, .m7]

    /// The sealed values, folded, less the catalogue's: the retired sets' and those still held out apart.
    public struct Values: Sendable, Equatable {
        /// The frozen sets' specs and the families their pre-registrations pin: recorded, not checked.
        public var retired: Set<String>
        /// Any other set's specs and every family no frozen pre-registration pins (milestone 8's
        /// families, carried into v5): checked.
        public var heldOut: Set<String>
    }

    /// What the overlap test reads (milestone 9, H2): the held-out values found anywhere in
    /// development, file names included, which fail it, and the retired sets' found in what
    /// development doesn't keep as it is, which it records as a count.
    public static func scan(_ values: Values, _ eval: EvalFolder) throws -> (heldOut: [Hit], retired: [Hit]) {
        let all = try development(eval, exempting: false), kept = try development(eval)
        return (hits(values.heldOut, texts: all.texts, names: all.names), hits(values.retired, texts: kept.texts, names: kept.names))
    }

    /// The sealed values, less `shared` (the catalogue's slugs, handles and names). Empty where
    /// `Eval/sealed` isn't visible.
    public static func values(_ eval: EvalFolder, shared: Set<String>) -> Values {
        var households: [Bool: [HouseholdSpec]] = [:], briefs: [Bool: [BriefSpec]] = [:]
        for sets in EvalSets.allCases {
            let old = frozen.contains(sets)
            if let spec = try? HouseholdSpec.load(eval, .test, sets) { households[old, default: []].append(spec) }
            if let spec = try? BriefSpec.load(eval, .test, sets) { briefs[old, default: []].append(spec) }
        }
        let pins = Set(frozen.flatMap { sets in (try? Preregistration.load(eval, sets)).map { Array($0.sealedFiles.keys) } ?? [] })
        let families = Self.families((try? ScenarioFolder.load(eval.folder(.test).appending(path: "scenarios"), split: .test)) ?? [], pinned: pins)
        return Values(retired: values(households: households[true] ?? [], briefs: briefs[true] ?? [], families: families.old, shared: shared),
                      heldOut: values(households: households[false] ?? [], briefs: briefs[false] ?? [], families: families.fresh, shared: shared))
    }

    /// Families a frozen pre-registration pins (by path under the sealed folder), and the rest.
    static func families(_ files: [ScenarioFile], pinned: Set<String>) -> (old: [ScenarioFile], fresh: [ScenarioFile]) {
        let old = files.filter { pinned.contains("scenarios/\($0.id).json") }
        return (old, files.filter { !pinned.contains("scenarios/\($0.id).json") })
    }

    public static func values(households: [HouseholdSpec], briefs: [BriefSpec], families: [ScenarioFile], shared: Set<String>) -> Set<String> {
        var values: Set<String> = []
        for spec in households {
            values.formUnion(spec.names.values.flatMap { $0 } + spec.towns + spec.streets + spec.schools + spec.brands + (spec.secrets ?? []))
            values.formUnion((spec.providers ?? []).flatMap { [$0.id, $0.name] } + (spec.contacts ?? []).flatMap { [$0.id, $0.name] })
        }
        for spec in briefs {
            for pool in spec.facts.values where ["name", "place", "organisation", "contact"].contains(pool.category) {
                values.formUnion(pool.fillers.flatMap { [$0.text] + ($0.forms ?? []) })
            }
        }
        for family in families {
            values.formUnion([family.site.name, Self.slug(family.site.host)] + [family.site.party].compactMap { $0 })
        }
        let shared = Set(shared.map(Self.folded))
        return Set(values.map(Self.folded).filter { !$0.isEmpty && !shared.contains($0) })
    }

    /// A value or a text as it's matched: case and accents folded, dashes and dots as spaces.
    public static func folded(_ text: String) -> String {
        Normalized.normalize(text.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " "))
    }

    /// A host's first label as words: "crumbly-post.threshold.test" is "crumbly post".
    static func slug(_ host: String) -> String {
        String(host.split(separator: ".").first ?? "")
    }

    /// The development texts and file names scanned, by path under `Eval/`, with what's exempt
    /// left out when `exempting` (against the frozen sets' values): `exempt` names each file left
    /// out and why. Not exempting (against a new set's), everything is scanned, whole.
    public static func development(_ eval: EvalFolder, exempting: Bool = true) throws -> (texts: [(file: String, text: String)], names: [String], exempt: [String: String]) {
        let root = eval.root
        var paths: [String] = []
        for folder in ["dev", "scenarios", "originals"] {
            let base = root.appending(path: folder)
            let enumerator = FileManager.default.enumerator(at: base, includingPropertiesForKeys: [.isRegularFileKey])
            while let url = enumerator?.nextObject() as? URL {
                guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
                let relative = String(url.path(percentEncoded: false).dropFirst(base.path(percentEncoded: false).count))
                paths.append(folder + "/" + relative.trimmingPrefix("/"))
            }
        }
        paths.append("households/synthetic.json")
        let fixed = try Self.fixed(eval)

        var texts: [(file: String, text: String)] = [], names: [String] = [], exempt: [String: String] = [:]
        for path in paths.sorted() {
            let data = path.hasSuffix(".json") ? try Data(contentsOf: root.appending(path: path)) : nil
            if exempting, let why = Self.exemption(path, data: data, fixed: fixed) {
                exempt[path] = why
                continue
            }
            names.append(path)
            if let data { texts.append((path, exempting ? try Self.scanned(data) : String(decoding: data, as: UTF8.self))) }
        }
        return (texts, names, exempt)
    }

    /// The scenario files holding the suite's fixed 40.
    static func fixed(_ eval: EvalFolder) throws -> Set<String> {
        let ids = Set(try SuiteSample.load(eval.root.appending(path: "suite.json")).ids)
        let files = try ScenarioFolder.load(eval.root.appending(path: "scenarios"))
        return Set(files.filter { file in file.scenarios.contains { ids.contains($0.id) } }.map { "scenarios/\($0.id).json" })
    }

    /// Why a development file is left out, or nil when it's scanned.
    static func exemption(_ path: String, data: Data?, fixed: Set<String>) -> String? {
        if let record = records.first(where: path.hasPrefix) { return "a record of past runs (\(record)): its frames show what they typed" }
        if handWrittenFiles.contains(path) { return "milestones 2–4's hand-written household" }
        if keptHouseholds.contains(path) { return "milestones 5–7's households or what their specs made: the suite's 40 and the seeds name their members" }
        if fixed.contains(path) { return "holds the suite's fixed 40, which stay byte-identical (PLAN-M8, A5)" }
        if path.hasPrefix("scenarios/"), let data, let file = try? EvalFolder.decoder.decode(ScenarioFile.self, from: data), file.source == "seed" {
            return "a hand-written seed"
        }
        return nil
    }

    /// A file's text as scanned: an item file without its hand-written items.
    static func scanned(_ data: Data) throws -> String {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let items = object["items"] as? [[String: Any]],
              items.contains(where: { ($0["source"] as? String).map(handWritten.contains) == true }) else {
            return String(decoding: data, as: UTF8.self)
        }
        var kept = object
        kept["items"] = items.filter { ($0["source"] as? String).map(handWritten.contains) != true }
        return String(decoding: try JSONSerialization.data(withJSONObject: kept, options: [.sortedKeys]), as: UTF8.self)
    }

    /// Each file holding a value, in its text or its name (the extension left out), each value
    /// matched as `Phrase.words` matches it.
    public static func hits(_ values: Set<String>, texts: [(file: String, text: String)], names: [String]) -> [Hit] {
        let patterns = values.compactMap { value in
            try? NSRegularExpression(pattern: #"(?<![\p{L}\p{N}])(?<![\p{L}\p{N}]['’])"# + NSRegularExpression.escapedPattern(for: value) + #"(?![\p{L}\p{N}])"#,
                                     options: [.caseInsensitive])
        }
        func count(_ text: String) -> Int {
            let range = NSRange(text.startIndex..., in: text)
            return patterns.filter { $0.firstMatch(in: text, range: range) != nil }.count
        }
        var found: [String: Hit] = [:]
        for (file, text) in texts {
            let count = count(folded(text))
            if count > 0 { found[file, default: Hit(file: file, inText: 0, inName: 0)].inText = count }
        }
        for path in names {
            let count = count(folded(String((path.split(separator: "/").last ?? "").split(separator: ".").first ?? "")))
            if count > 0 { found[path, default: Hit(file: path, inText: 0, inName: 0)].inName = count }
        }
        return found.values.sorted { $0.file < $1.file }
    }
}
