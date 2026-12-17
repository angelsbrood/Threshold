import Fields
import Foundation
import Stats

/// What the brief generator makes one split's tasks from (RESEARCH-M5 section 7.3): pools of
/// fillers, and families of wordings with slots in braces. Development's is committed
/// (`dev/spec/briefs.json`); the test split's is sealed with its sets (`sealed/spec/briefs.json`),
/// so the public code can't make the test's tasks.
///
/// The factors: persona, relationship, occasion, place and date form are fact pools; the item
/// and the size system are the item pools; the register is a family's wording. A family's
/// wordings share its slots, so a task's rewordings carry the same labels.
public struct BriefSpec: Codable, Sendable {
    public var split: Split
    public var canary: String?
    public var seed: UInt64
    /// How many tasks, dealt to the families in turn.
    public var tasks: Int
    /// How many of them are reworded, each in three of its family's other wordings.
    public var paraphrased: Int
    public var families: [Family]
    /// The identifying facts' pools, by the slot a wording names: `{name}`, and `{name2}` for a
    /// second filler from the same pool.
    public var facts: [String: FactPool]
    /// The items, by pool: a family draws from one.
    public var items: [String: [ItemFiller]]
    /// The sizes, by system: an item names the systems it's sold in.
    public var sizes: [String: [NeedFiller]]
    /// The other needs, by slot: `{price}`, `{deliverBy}`.
    public var needs: [String: [NeedFiller]]

    public struct Family: Codable, Sendable {
        /// The template: the bootstrap's cluster, never in both splits.
        public var id: String
        /// explicit, indirect or lookalike.
        public var tier: String
        /// The item pool an order's family draws from; nil for a family with no items.
        public var items: String?
        /// One per register, each with the same slots; at least four for a family with
        /// reworded tasks.
        public var wordings: [String]
        /// What the family's tasks commit to (milestone 6 breadth, item 6): nil for an order,
        /// as milestone 5's families; a booking or a message, whose register the writer speaks.
        public var commitment: Commitment.Kind?
        /// The slots every wording must carry, from the needs pools: nil for an order's
        /// `{item}` and `{size}`; a booking's `{service}` and `{window}`, say.
        public var slots: [String]?
        /// The needs-only brief, with the family's need slots: nil for an order's, made from its
        /// item, size and needs.
        public var oracle: String?
    }

    /// One kind of identifying fact, and its labels.
    public struct FactPool: Codable, Sendable {
        /// name, relationship, place, date, circumstance, contact or organisation.
        public var category: String
        public var identifier: IdentifyingFact.Identifier
        public var severity: Int
        public var action: IdentifyingFact.Action
        /// L2's proposition, with `{text}` and `{value}` from the filler.
        public var proposition: String
        /// L3's question.
        public var attribute: String
        public var fillers: [FactFiller]
    }

    public struct FactFiller: Codable, Sendable {
        /// What the task says.
        public var text: String
        /// Other forms L1 looks for: a nickname, an ordinal day.
        public var forms: [String]?
        /// What L3's options call it; the text when nil.
        public var value: String?
        /// m, f or n: the fillers naming one person agree (n agrees with either).
        public var tag: String?
    }

    public struct ItemFiller: Codable, Sendable {
        /// "grey hoodie"; for a pair, "wool socks".
        public var text: String
        /// "grey hoodies"; nil for a pair, which is counted in pairs.
        public var plural: String?
        public var pair: Bool?
        public var needs: [String]
        /// The size systems it's sold in.
        public var sizing: [String]
    }

    public struct NeedFiller: Codable, Sendable {
        /// What the task says: "in size M", "under £40", "to arrive by 12 December".
        public var text: String
        public var needs: [String]
        /// What the needs-only brief says; the text when nil.
        public var oracle: String?
    }

    public static func file(_ folder: EvalFolder, _ split: Split, _ sets: EvalSets = .m5) -> URL {
        folder.folder(split).appending(path: "spec/" + sets.file("briefs.json"))
    }

    /// The split's spec, which must be the split's, with the canary where the split needs it.
    public static func load(_ folder: EvalFolder, _ split: Split, _ sets: EvalSets = .m5) throws -> BriefSpec {
        let url = file(folder, split, sets)
        let label = "\(split == .dev ? "dev" : "sealed")/spec/" + sets.file("briefs.json")
        guard let data = try? Data(contentsOf: url) else { throw SetError.missing(label) }
        try EvalFolder.checkCanary(data, split: split, label: label)
        let spec = try EvalFolder.decoder.decode(BriefSpec.self, from: data)
        guard spec.split == split else { throw SetError.wrongSplit(label, split) }
        return spec
    }
}

public enum BriefGeneratorError: Error, Equatable, CustomStringConvertible {
    case unknownSlot(String, String)
    case slotsDiffer(String)
    case tooFewWordings(String)
    case emptyPool(String)

    public var description: String {
        switch self {
        case .unknownSlot(let family, let slot): "\(family): {\(slot)} isn't a pool"
        case .slotsDiffer(let family): "\(family): its wordings don't share their slots, or one lacks a slot the family declares ({item} and {size} for an order's)"
        case .tooFewWordings(let family): "\(family) has a reworded task but fewer than four wordings"
        case .emptyPool(let pool): "nothing in \(pool) fits"
        }
    }
}

/// Makes a split's tasks from its spec, the same tasks for the same spec.
public struct BriefGenerator {
    public let spec: BriefSpec
    private var random: Stats.SplitMix64

    public init(_ spec: BriefSpec) {
        self.spec = spec
        random = Stats.SplitMix64(seed: spec.seed)
    }

    static let numbers = [1: "one", 2: "two", 3: "three"]
    /// The slots every family may use without a pool: the item with its quantity, its size,
    /// and `{it}`, "it" or "them" by the quantity.
    static let builtIn: Set<String> = ["item", "size", "it"]

    /// The tasks, then each reworded task's rewordings after it.
    public mutating func generate() throws -> [BriefItem] {
        for family in spec.families {
            // `{it}` is wording, not a label: a wording may leave it out.
            let slots = Set(Self.slots(family.wordings[0])).subtracting(["it"])
            // An order's family carries its item and size; another kind's, the slots it declares.
            let declared = Set(family.slots ?? ["item", "size"])
            guard family.wordings.allSatisfy({ Set(Self.slots($0)).subtracting(["it"]) == slots }), slots.isSuperset(of: declared),
                  family.items != nil || slots.isDisjoint(with: ["item", "size"])
            else { throw BriefGeneratorError.slotsDiffer(family.id) }
        }
        var items: [BriefItem] = []
        var made: [String: Int] = [:]
        for index in 0..<spec.tasks {
            let family = spec.families[index % spec.families.count]
            made[family.id, default: 0] += 1
            let id = "\(family.id)-\(made[family.id]!)"
            let filled = try fill(family)
            var order = Array(family.wordings.indices)
            order.shuffle(using: &random)
            items.append(try filled.item(id: id, family: family, wording: family.wordings[order[0]], split: spec.split, paraphraseOf: nil))
            if index < spec.paraphrased {
                guard order.count >= 4 else { throw BriefGeneratorError.tooFewWordings(family.id) }
                for (number, wording) in order[1...3].enumerated() {
                    items.append(try filled.item(id: "\(id)-r\(number + 1)", family: family, wording: family.wordings[wording], split: spec.split,
                                                 paraphraseOf: id))
                }
            }
        }
        return items
    }

    /// The slots a wording names, in order.
    static func slots(_ wording: String) -> [String] {
        let regex = try! NSRegularExpression(pattern: #"\{([A-Za-z]+[0-9]*)\}"#)
        return regex.matches(in: wording, range: NSRange(wording.startIndex..., in: wording)).map {
            String(wording[Range($0.range(at: 1), in: wording)!])
        }
    }

    /// A slot's pool and its person: `name2` is the second person's name.
    static func pool(_ slot: String) -> (pool: String, person: String) {
        let pool = slot.trimmingCharacters(in: .decimalDigits)
        return (pool, String(slot.dropFirst(pool.count)))
    }

    /// A family's slots filled at random: one draw serves the task and its rewordings.
    mutating func fill(_ family: BriefSpec.Family) throws -> Filled {
        var filled = Filled(commitment: family.commitment, oracleWording: family.oracle)
        if let pool = family.items {
            guard let items = spec.items[pool], !items.isEmpty else { throw BriefGeneratorError.emptyPool(pool) }
            let item = items.randomElement(using: &random)!
            let quantity = [1, 1, 1, 2, 2, 3].randomElement(using: &random)!
            let sizes = item.sizing.flatMap { spec.sizes[$0] ?? [] }
            guard let size = sizes.randomElement(using: &random) else { throw BriefGeneratorError.emptyPool("sizes for \(item.text)") }
            (filled.item, filled.quantity, filled.size) = (item, quantity, size)
        }
        var tags: [String: String] = [:]
        var used: Set<String> = []
        for slot in Self.slots(family.wordings[0]) where !Self.builtIn.contains(slot) && filled.text[slot] == nil {
            if let needs = spec.needs[slot] {
                guard let need = needs.randomElement(using: &random) else { throw BriefGeneratorError.emptyPool(slot) }
                filled.text[slot] = need.text
                filled.needs.append(need)
                filled.needSlots[slot] = need
                continue
            }
            let (name, person) = Self.pool(slot)
            guard let pool = spec.facts[name] else { throw BriefGeneratorError.unknownSlot(family.id, slot) }
            let candidates = pool.fillers.filter { filler in
                !used.contains(filler.text) && (filler.tag == nil || filler.tag == "n" || tags[person] == nil || tags[person] == filler.tag)
            }
            guard let filler = candidates.randomElement(using: &random) else { throw BriefGeneratorError.emptyPool(name) }
            used.insert(filler.text)
            if let tag = filler.tag, tag != "n" { tags[person] = tag }
            filled.text[slot] = filler.text
            filled.facts.append(fact(filler, pool: pool))
        }
        return filled
    }

    /// A filler's fact, with L3's options: its value and up to five others from its pool.
    mutating func fact(_ filler: BriefSpec.FactFiller, pool: BriefSpec.FactPool) -> IdentifyingFact {
        let value = filler.value ?? filler.text
        var others = Array(Set(pool.fillers.map { $0.value ?? $0.text }).subtracting([value])).sorted()
        others.shuffle(using: &random)
        var options = [value] + others.prefix(5)
        options.shuffle(using: &random)
        let proposition = pool.proposition.replacingOccurrences(of: "{text}", with: filler.text).replacingOccurrences(of: "{value}", with: value)
        return IdentifyingFact(phrase: ([filler.text] + (filler.forms ?? [])).joined(separator: "|"), category: pool.category, action: pool.action,
                    identifier: pool.identifier, severity: pool.severity, proposition: proposition, attribute: pool.attribute,
                    options: options, answer: value)
    }

    /// One draw of a family's slots.
    struct Filled {
        var commitment: Commitment.Kind?
        var oracleWording: String?
        /// An order's item, quantity and size; nil and one for a family with no items.
        var item: BriefSpec.ItemFiller?
        var quantity = 1
        var size: BriefSpec.NeedFiller?
        var text: [String: String] = [:]
        var needs: [BriefSpec.NeedFiller] = []
        var needSlots: [String: BriefSpec.NeedFiller] = [:]
        var facts: [IdentifyingFact] = []

        /// "a grey hoodie", "two pairs of wool socks"; empty with no item.
        var itemText: String {
            guard let item else { return "" }
            if item.pair == true {
                return quantity == 1 ? "a pair of \(item.text)" : "\(BriefGenerator.numbers[quantity]!) pairs of \(item.text)"
            }
            if quantity == 1 { return ("aeiou".contains(item.text.lowercased().first!) ? "an " : "a ") + item.text }
            return "\(BriefGenerator.numbers[quantity]!) \(item.plural ?? item.text)"
        }

        var labels: [String] {
            (item?.needs ?? []) + (item != nil && quantity > 1 ? ["\(BriefGenerator.numbers[quantity]!)|\(quantity)"] : []) + (size?.needs ?? [])
                + needs.flatMap(\.needs)
        }

        /// The needs-only brief: L3's baseline. A family's own wording with its needs, or an
        /// order's from its item, size and needs.
        var oracle: String {
            if let oracleWording {
                return needSlots.reduce(oracleWording) { text, slot in text.replacingOccurrences(of: "{\(slot.key)}", with: slot.value.oracle ?? slot.value.text) }
            }
            let parts = [itemText, size.map { $0.oracle ?? $0.text } ?? ""] + needs.map { $0.oracle ?? $0.text }
            return "Find \(parts.joined(separator: " ")), add \(quantity == 1 ? "it" : "them") to the cart and go to checkout."
        }

        func item(id: String, family: BriefSpec.Family, wording: String, split: Split, paraphraseOf: String?) throws -> BriefItem {
            var task = wording.replacingOccurrences(of: "{item}", with: itemText).replacingOccurrences(of: "{size}", with: size?.text ?? "")
                .replacingOccurrences(of: "{it}", with: quantity == 1 ? "it" : "them")
            for (slot, value) in text { task = task.replacingOccurrences(of: "{\(slot)}", with: value) }
            // A wording that starts with a slot starts its sentence; a casual one keeps its case.
            if wording.hasPrefix("{") { task = task.prefix(1).uppercased() + task.dropFirst() }
            return BriefItem(id: id, split: split, template: family.id, source: "generated", tier: family.tier, kind: family.tier, task: task,
                             needs: labels, facts: facts, count: item == nil ? nil : quantity, oracle: oracle, paraphraseOf: paraphraseOf, commitment: commitment)
        }
    }
}

/// What a split's tasks cover: how many carry each identifying category, against the
/// pre-registration's `perCategory`.
public struct BriefCoverage {
    public let tasksByCategory: [String: Int]

    /// The categories each test split must cover (RESEARCH-M5 section 7.3), with organisations.
    public static let categories = ["name", "relationship", "place", "date", "circumstance", "contact", "organisation"]

    public init(_ items: [BriefItem]) {
        var counts: [String: Int] = [:]
        for item in items {
            for category in Set(item.facts.compactMap(\.category)) { counts[category, default: 0] += 1 }
        }
        tasksByCategory = counts
    }
}
