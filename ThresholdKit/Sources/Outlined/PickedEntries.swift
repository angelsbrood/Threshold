/// What was picked from the site's lists, and what stood beside it there (milestone 9; the planner, 2026-12-27, after the 50): the person had
/// tapped one exam, and home's agent opened another whose name the outline kept from it. The addresses a page writes tell the two apart, and
/// nothing here reads a word of it. Kept on every run, and heard only where an agent inside is held to it (`OutlineScreen.keepsPicked`).
public struct PickedEntries: Sendable, Equatable {
    /// What a press leads to.
    public enum Leads: Sendable, Equatable {
        /// What was picked.
        case picked
        /// Something else that was in the same list.
        case another
        /// No code can tell, and the outline keeps words of it from the agent.
        case unread
    }

    /// One of the site's things, as its records name it.
    public struct Thing: Sendable, Equatable {
        public var id: String
        /// Whether an address is the thing's own, not that of a part of it.
        public var isWhole: Bool
        /// Whether an errand for several of them names it: then it's to be opened whichever was picked before it.
        public var isAsked: Bool

        public init(id: String, isWhole: Bool, isAsked: Bool = false) { (self.id, self.isWhole, self.isAsked) = (id, isWhole, isAsked) }
    }

    /// A list's, by the question it was decided under: decided again, the last one stands.
    private var lists: [String: (picked: [String], others: [String])] = [:]

    public init() {}

    public static func == (one: PickedEntries, other: PickedEntries) -> Bool {
        one.lists.keys == other.lists.keys && one.lists.allSatisfy { key, its in other.lists[key].map { $0 == its } ?? false }
    }

    /// `picked`: more than one where an errand has several things of a list. None, where what was picked elsewhere isn't on this one.
    mutating func keep(_ key: String, picked: [String], others: [String]) { lists[key] = (picked, others) }

    /// Which of the two `way` leads to; nil: no code can tell. `thing`: what the site's own records name at an address; nil where they don't
    /// say, or there are none.
    func leads(_ way: String, thing: (String) -> Thing?) -> Leads? {
        let picked = lists.values.flatMap(\.picked), its = Set(picked.compactMap { thing($0)?.id }), here = thing(way)
        if here?.isAsked == true { return .picked }
        guard !picked.isEmpty else { return nil }
        if !its.isEmpty, let here {
            guard its.contains(here.id) else { return .another }
            if here.isWhole { return .picked }
        }
        // A list of the site's kinds of thing may hold the way to one of them: what the address has most in common with is what it leads to.
        let toPicked = picked.compactMap { Self.shared(way, with: $0) }.max(), toOther = lists.values.flatMap(\.others).compactMap { Self.shared(way, with: $0) }.max()
        switch (toPicked, toOther) {
        case (nil, nil): return nil
        case (let one?, let other): return one >= other ?? 0 ? .picked : .another
        case (nil, _?): return .another
        }
    }

    /// How much of `way` is `entry`'s address, where it leads to it or to a page under it; nil where it doesn't. A site's first page has
    /// every other under it, so it's only ever itself.
    static func shared(_ way: String, with entry: String) -> Int? {
        if OutlineHandlers.leads(way, to: entry) { return entry.count }
        let path = OutlineHandlers.trimmed(entry)
        return !path.isEmpty && !entry.contains("?") && way.hasPrefix(path + "/") ? path.count : nil
    }
}
