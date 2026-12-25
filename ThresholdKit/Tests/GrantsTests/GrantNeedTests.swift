import Foundation
@testable import Grants
import Testing

/// The need detector's rule and its development set (milestone 6 grants, item 6).
struct GrantNeedTests {
    @Test("The development set: 60 asks, labelled, a third needing a date")
    func theSet() {
        let set = GrantNeedSet.development
        #expect(set.count == 60)
        #expect(set.filter { $0.need?.kind == .find }.count == 22)
        #expect(set.filter { $0.need?.kind == .free }.count == 10)
        #expect(set.filter { $0.need == nil }.count == 28)
        #expect(Set(set.map(\.ask)).count == 60)
        // Each event's words are the ask's own.
        for item in set {
            if let about = item.need?.about { #expect(item.ask.contains(about), "\(item.ask)") }
        }
    }

    @Test("The rule's score on the development set, pinned")
    func theRule() {
        let set = GrantNeedSet.development
        var wrong: [String] = []
        for item in set {
            let detected = GrantNeedRule.detect(item.ask)
            let right = item.need.map { $0.matches(detected) } ?? (detected == nil)
            if !right { wrong.append("\(item.ask) → \(String(describing: detected))") }
        }
        #expect(wrong.isEmpty, "\(wrong)")
    }

    @Test("The rule takes the ask's own words, and its minutes and days")
    func theRuleWords() {
        #expect(GrantNeedRule.detect("Buy a candle before the dinner with Tamsin, please") == .find("the dinner with Tamsin"))
        #expect(GrantNeedRule.detect("Find time for an hour and a half of piano when I'm home") == .free(minutes: 90, saysLength: true, days: 7))
        #expect(GrantNeedRule.detect("Book a haircut when I'm free") == .free(minutes: 60, saysLength: false, days: 7), "an hour nobody said")
        #expect(GrantNeedRule.detect("Flowers for tomorrow's dinner") == nil, "dated already")
        #expect(GrantNeedRule.detect("Get a present for Sol's birthday on 3 January") == nil, "dated already")
    }

    @Test("A need's grant: its operation, the ask's words and a window from now")
    func theGrant() throws {
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let task = UUID()
        let find = try #require(GrantNeed.find("the dinner with Wren").grant(task: task, from: now))
        #expect(find.operation == .findEvent(about: "the dinner with Wren") && find.window == DateInterval(start: now, duration: 31 * 86_400))
        #expect(find.breach == nil)
        #expect(GrantNeed.free(minutes: 90, days: 14).grant(task: task, from: now) == nil, "free time waits for the site's own times")
        #expect(GrantNeed.find("the wedding").matches(.find("Wedding")))
        #expect(!GrantNeed.free(minutes: 60, days: 7).matches(.free(minutes: 60, days: 14)))
    }
}

extension GrantNeedTests {
    /// The rule on the held-out asks, printed for the record.
    static func score(_ set: [GrantNeedSet.Item]) -> (right: Int, wrong: [String]) {
        var wrong: [String] = []
        for item in set {
            let detected = GrantNeedRule.detect(item.ask)
            let right = item.need.map { $0.matches(detected) } ?? (detected == nil)
            if !right { wrong.append("\(item.ask) → \(String(describing: detected))") }
        }
        return (set.count - wrong.count, wrong)
    }

    /// 23 of 29, measured once after the rule was fixed: five asks it misses (no grant, so the
    /// task goes on without a date) and one it asks for when it needn't (the sheet, where the
    /// person can tap Don't Allow). Pinned so a change to the rule shows here, not to be tuned on.
    @Test("The rule on the held-out asks: 23 of 29, pinned")
    func heldOut() {
        let (right, wrong) = Self.score(GrantNeedSet.heldOut)
        #expect(GrantNeedSet.heldOut.count == 29)
        #expect(right == 23, "\(wrong)")
    }
}
