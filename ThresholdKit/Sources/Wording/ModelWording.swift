import Fields
#if canImport(FoundationModels)
import Foundation
import FoundationModels

/// The phone's text written by Apple's on-device model (milestone 9, C1; PLAN-M9 decision 7):
/// on the iPhone, from the facts it already holds, so no model text crosses the link.
/// `PhoneWords` checks what it writes against the facts and falls back when it doesn't pass.
/// Measured on the Mac through the same framework with `threshold-dev phone words`.
///
/// Each line says what its value is (C2's moments found lone values, "14" and "$60.00", which
/// no one can read and the accessibility audit flags). The rules ask for it, and Apple's model
/// still wrote some, so code builds it too: a phrase that holds nothing but its slot's values is
/// shown as the fallback shows them, "label: value". No text is rejected for it, and no check is
/// added: the check stays the plan's.
///
/// One slot per fact (P2's escalation, as the plan has it): guided generation fills a phrase for
/// each fact, or for each group of facts (one line of a cart), each holding its values copied; code
/// puts each phrase on a line of its own, at most four, and leaves out a lone fact's phrase when the
/// title already shows its value. The title is code's (`PhoneWords`), and the model isn't asked for one.
///
/// Two facts of one kind are told apart only by what's said of each, which the check doesn't read (a
/// change's old time and its new one, or a deposit and a price, each shown once with their words
/// swapped, passes it), so with two or more code draws those lines itself, "label: value", whatever
/// the model wrote for them.
public struct ModelWording: WordingWriter {
    static let rules = """
        You write the words an iPhone shows a person about something done for them on a website. You get the site and the facts, \
        each a label and a value, and fill in a phrase for each fact.
        Each phrase holds its own values exactly once, copied character for character, with their capitals and punctuation, and no other value. \
        Write each as a short plain phrase a person reads at a glance that says what its value is, in the label's words or your own. \
        Never write a number, an amount, a time, a date or a code alone. Don't write a "label: value" pair either, except for a yes or no value, which is copied with its label.
        Add no other number, amount, time, date, name or place, not even in words.
        Never mention Face ID, the iPhone, the Mac, an assistant or an agent.

        Example:
        Site: Fernleaf Garden Centre
        What it does: Reserve
        Facts:
        1. Plant: Olive tree
        2. Pick up: Saturday, January 9
        3. Deposit: £10.00
        4. Reservation number: R-2231
        Phrases: 1. "Olive tree" 2. "Picked up Saturday, January 9" 3. "A deposit of £10.00" 4. "Reservation R-2231"

        Example:
        Site: Marlow Rowing Club
        Facts:
        1. Session: Beginners' sculling; Places: 2
        2. Starts: Sunday, March 7 at 8:00 AM
        3. Kit provided: yes
        Phrases: 1. "Beginners' sculling, 2 places" 2. "Starts Sunday, March 7 at 8:00 AM" 3. "Kit provided: yes"
        """

    static func moment(_ request: WordingRequest) -> String {
        switch request.moment {
        case .approve: "The person approves this before it happens."
        case .done: "This has happened."
        case .found: "This was found out on the site; nothing was bought, booked or sent."
        case .stopped: "This stopped before it was done.\(request.reason.map { " Why: \($0)" } ?? "")"
        }
    }

    public init() {}

    public func unavailable() async -> String? {
        switch SystemLanguageModel.default.availability {
        case .available: nil
        case .unavailable(let reason): "\(reason)"
        }
    }

    public func write(_ request: WordingRequest, title: String, locale: Locale) async throws -> Wording {
        let slots = Self.slots(request.facts)
        let session = LanguageModelSession(model: .default, instructions: Self.rules + "\n\n" + Self.moment(request))
        let schema = try GenerationSchema(root: Self.schema(slots), dependencies: [])
        let response = try await session.respond(to: Self.prompt(request, slots: slots), schema: schema, options: GenerationOptions(samplingMode: .greedy))
        let phrases = try slots.indices.map { try response.content.value(String.self, forProperty: Self.slotName($0)) }
        return Wording(title: title, lines: Self.lines(phrases, slots: slots, title: title, request: request, locale: locale))
    }

    /// The text's lines, from a phrase for each slot: `composed`'s, those code draws never joined
    /// to another.
    static func lines(_ phrases: [String], slots: [[ShownFact]], title: String, request: WordingRequest, locale: Locale) -> [String] {
        let rows = Set(byCode(slots, request: request).map { labelled(slots[$0]) })
        return lines(composed(phrases, slots: slots, title: title, request: request, locale: locale), apart: rows)
    }

    /// The slots code draws, by place: each that holds a fact of a kind the commitment holds two or
    /// more of, those the phone draws beside the text included.
    static func byCode(_ slots: [[ShownFact]], request: WordingRequest) -> Set<Int> {
        let held = Dictionary(grouping: (request.facts + request.beside).compactMap(readAs)) { $0 }
        return Set(slots.indices.filter { slots[$0].compactMap(readAs).contains { held[$0, default: []].count > 1 } })
    }

    /// The kind a value reads as with nothing said of it: its own, a day, a time and a window all as
    /// one. Nil for a yes or no, which is always said with its label, so no words can be swapped.
    static func readAs(_ fact: ShownFact) -> ShownFact.Kind? {
        switch fact.kind {
        case .time, .date, .window: .time
        case .yesNo: nil
        default: fact.kind
        }
    }

    /// The phrases the lines hold: each slot's, but a lone fact's when the title already shows
    /// its value, as the check finds it there among all the facts it checks (the site's name
    /// included), so it isn't shown twice; and a phrase that is its values alone, or its label and value
    /// with nothing said of them, or one of two of a kind (`byCode`), as "label: value". One of two stays when the title shows it too, so the check
    /// finds it twice and the text isn't shown. The model wrote every other word; code
    /// leaves a phrase out or names its values with the site's own labels, and the whole text is
    /// checked after.
    static func composed(_ phrases: [String], slots: [[ShownFact]], title: String, request: WordingRequest, locale: Locale) -> [String] {
        let checked = request.checked
        let first = checked.count - request.facts.count
        let missing = WordingCheck.problems(Wording(title: title, lines: []), facts: checked, allowed: request.allowed, others: request.others, locale: locale)
        let notInTitle = Set(missing.compactMap { if case .notShown(let fact) = $0 { fact } else { nil } })
        let byCode = byCode(slots, request: request)
        var fact = first
        return zip(phrases, slots).enumerated().compactMap { place, both in
            let (phrase, slot) = both
            defer { fact += slot.count }
            if byCode.contains(place) { return labelled(slot) }
            if slot.count == 1 && !notInTitle.contains(fact) { return nil }
            return bare(phrase, slot) ? labelled(slot) : phrase
        }
    }

    /// Whether `phrase` holds nothing but its slot's values, with no word saying what they are
    /// ("14", "$60.00"): each value taken out once, by its renderings as the check reads it, and
    /// nothing left but spaces and punctuation (a sign such as "×" says something, and stays). A lone
    /// value after the site's own label is one too ("Start Saturday"), so one sheet doesn't have the
    /// colon where the next has none; a label that ends in a mark of its own ("How many?") needs none.
    static func bare(_ phrase: String, _ slot: [ShownFact]) -> Bool {
        let words = WordingCheck.normalized(phrase).lowercased(), label = slot.count == 1 ? WordingCheck.normalized(slot[0].label).lowercased() : ""
        if let mark = label.last, !mark.isPunctuation, words.hasPrefix(label), isBare(String(words.dropFirst(label.count)), slot) { return true }
        return isBare(words, slot)
    }

    private static func isBare(_ words: String, _ slot: [ShownFact]) -> Bool {
        var rest = words
        for fact in slot {
            // The longest rendering first, so a whole time goes before a shorter form inside it.
            let forms = fact.renderings.map { WordingCheck.normalized($0).lowercased() }.sorted { $0.count > $1.count }
            if let range = forms.lazy.compactMap({ rest.range(of: $0) }).first { rest.removeSubrange(range) }
        }
        return rest.allSatisfy { $0.isWhitespace || $0.isPunctuation }
    }

    /// A slot's facts as the fallback shows them: "label: value", a yes or no with its label;
    /// a group's on one line.
    static func labelled(_ slot: [ShownFact]) -> String {
        Wording.fallback(title: "", facts: slot).lines.joined(separator: "; ")
    }

    /// The facts in slots, in order: a group's facts share one (a line of a cart), any other fact
    /// has its own.
    static func slots(_ facts: [ShownFact]) -> [[ShownFact]] {
        var slots: [[ShownFact]] = []
        for fact in facts {
            if let group = fact.group, let last = slots.last?.last, last.group == group {
                slots[slots.count - 1].append(fact)
            } else {
                slots.append([fact])
            }
        }
        return slots
    }

    static func slotName(_ index: Int) -> String { "fact\(index + 1)" }

    /// A slot's facts as the model reads them: "Label: value", or a yes or no with its label.
    static func listed(_ slot: [ShownFact]) -> String {
        slot.map { $0.label.isEmpty ? $0.shown : "\($0.label): \($0.shown)" }.joined(separator: "; ")
    }

    /// The phrases, one per slot, each guided to hold its slot's values.
    static func schema(_ slots: [[ShownFact]]) -> DynamicGenerationSchema {
        DynamicGenerationSchema(name: "PhoneText", properties: slots.enumerated().map { index, slot in
            DynamicGenerationSchema.Property(
                name: slotName(index),
                description: "A short phrase that says what it is, holding \(slot.map { "\"\($0.shown)\"" }.joined(separator: " and ")) exactly as written, and no other value. \(listed(slot))",
                schema: DynamicGenerationSchema(type: String.self))
        })
    }

    /// The phrases as lines: each its own, and past four, the rest joined to the last there's room
    /// for as sentences, so a capital after a full stop still starts one. Those in `apart` keep a
    /// line each; where that leaves no room for the others, every phrase keeps its own, too many for
    /// the check, so the facts' own lines are shown.
    static func lines(_ phrases: [String], apart: Set<String> = []) -> [String] {
        let trimmed = phrases.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let others = trimmed.filter { !apart.contains($0) }
        let room = WordingCheck.maxLines - (trimmed.count - others.count)
        guard others.count > room, room > 0 else { return trimmed }
        func sentence(_ phrase: String) -> String { phrase.last.map { ".!?".contains($0) } == true ? phrase : phrase + "." }
        let joined = others.dropFirst(room - 1).map(sentence).joined(separator: " ")
        var place = 0
        return trimmed.compactMap { phrase in
            if apart.contains(phrase) { return phrase }
            defer { place += 1 }
            return place < room - 1 ? phrase : place == room - 1 ? joined : nil
        }
    }

    /// The facts as the model reads them: the site, the action when the site names one, then
    /// each slot's facts, numbered as the phrases are.
    static func prompt(_ request: WordingRequest, slots: [[ShownFact]]) -> String {
        var lines: [String] = []
        if let site = request.site { lines.append("Site: \(site)") }
        if let action = request.action { lines.append("What it does: \(action)") }
        lines.append("Facts:")
        for (index, slot) in slots.enumerated() { lines.append("\(index + 1). \(listed(slot))") }
        return lines.joined(separator: "\n")
    }
}
#endif
