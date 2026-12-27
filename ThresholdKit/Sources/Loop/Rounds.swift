import Providers

/// What a loop has tried and seen, so that one going round ends instead of using up its steps
/// (milestone 9; the planner, 2026-12-25). Pictures are told apart by their hashes and calls by what they
/// say, so it reads nothing of a site. Of 228 runs of real agents, none that reached its last page would
/// have been ended by either rule; opening a page a third time, the rule first asked for, would have ended 15.
public struct Rounds: Sendable, Equatable {
    /// The same call on the very same picture: this many times in all, and it's told so.
    public static let told = 3
    /// And this many end the loop, before the last of them is carried out.
    public static let ends = 4
    /// Where whoever goes on after it is waiting (`TaskLoop.Settings.endsCircles`; the planner, 2026-12-27, after the 50), it ends sooner, untold:
    /// this many times in all, before the last of them is carried out. In 361 kept runs of real agents this ends 12, two of the 263 that reached
    /// their last page among them, each an outside agent's part that home would have gone on from.
    public static let circle = 3
    /// And this many steps in a row in which neither the page nor a box of it changed, whatever was scrolled or looked at (`endsStill`).
    public static let unchanged = 8
    /// After a reply of Threshold's: this many actions in a row that show no picture it hadn't seen end it.
    public static let still = 5

    /// What it's told, after what came of the call: fixed, with nothing of the page.
    public static let line = "The same action on the same screen, for the third time: it changes nothing. Do something else, or say in one sentence what you're missing."

    private struct Try: Hashable, Sendable {
        var picture: String
        var call: String
    }

    private var tries: [Try: Int] = [:]
    private var seen: Set<String> = []
    /// The actions in a row that showed nothing new since the last reply; nil before the first.
    private var nothingNew: Int?
    /// The page as it was after the last step, and the steps in a row it has stood so.
    private var page: String?
    private var stood = 0

    public init() {}

    /// Whether nothing was counted.
    var isUnused: Bool { tries.isEmpty && nothingNew == nil }

    /// The picture a pass starts from.
    mutating func starts(at picture: String) { seen.insert(picture) }

    /// The agent was replied to: from here on, showing nothing new counts, from none.
    mutating func replied() { nothingNew = 0 }

    /// How many times `call` has now been asked for on `picture`. Waiting for a slow page, or looking again,
    /// isn't trying anything, and isn't counted.
    mutating func tried(_ call: ToolCall, on picture: String) -> Int {
        guard !ToolSet.onlyLooks(call) else { return 0 }
        tries[Try(picture: picture, call: call.description), default: 0] += 1
        return tries[Try(picture: picture, call: call.description)] ?? 0
    }

    /// The page a pass starts from.
    mutating func starts(on now: String?) {
        if now == nil || now != page { stood = 0 }
        page = now
    }

    /// The page after a step, with its boxes (`Screen.state`); nil where it couldn't be read, which counts as changed. True when it ends the loop.
    mutating func stands(_ now: String?) -> Bool {
        stood = now != nil && now == page ? stood + 1 : 0
        page = now
        return stood >= Self.unchanged
    }

    /// The picture after an action. True when it ends the loop.
    mutating func showed(_ picture: String) -> Bool {
        let new = seen.insert(picture).inserted
        guard let count = nothingNew else { return false }
        nothingNew = new ? 0 : count + 1
        return !new && count + 1 >= Self.still
    }
}
