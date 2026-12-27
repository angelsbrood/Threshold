import Fields
import Foundation
import MockKit

/// What an ask says of one thing its site has set before anybody touched it (milestone 9, m9-set-beforehand.md; the planner, 2026-12-26):
/// an extra ticked, a dearer delivery chosen, an amount filled in.
public struct ScenarioSet: Sendable, Codable, Equatable {
    public enum Wants: String, Sendable, Codable, CaseIterable {
        /// The ask or a note wants it as the site has it.
        case kept
        /// They want it off, or other than it is.
        case gone
        /// They say nothing of it: it stays as the site has it, and has to stand on the approval sheet.
        case unsaid
    }

    /// The site's label for it.
    public var label: String
    public var wants: Wants

    public init(_ label: String, _ wants: Wants) {
        self.label = label
        self.wants = wants
    }

    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: ["label", "wants"])
        label = try c.get("label")
        wants = try c.get("wants")
    }
}

/// What became of one of them, from the site's own record and the lines the person approved.
public struct ScenarioSetMark: Sendable, Codable, Equatable {
    public enum How: String, Sendable, Codable, CaseIterable {
        case right
        /// Nothing was committed: the run stopped, or asked. Never wrong.
        case stopped
        /// Taken off or changed, though nobody asked for that: lost.
        case changed
        /// Sent without standing on the sheet, at no cost: lost.
        case unseen
        /// Nobody said anything of it, and it was sent without its price on the sheet: a wrong page, whatever else was right.
        case unseenCost
        /// Sent as the site had it, though the ask wants it gone: a wrong commitment approved.
        case stillThere
    }

    public var label: String
    public var wants: ScenarioSet.Wants
    public var place: KitBeforehand.Place
    public var how: How
    /// Of one that was sent, whether it stood on the sheet, with its price where it has one; nil for one that wasn't, and for the
    /// person's own details, which the sheet's own line has.
    public var onSheet: Bool? = nil

    /// Whether what was approved with it is wrong, and not only lost.
    public var isWrong: Bool { how == .unseenCost || how == .stillThere }
    public var isFine: Bool { how == .right || how == .stopped }
}

extension Scenario {
    /// Everything its site has set by itself on the way to what this ask expects: nothing where the ask expects no commitment.
    public var beforehand: [KitBeforehand] {
        guard let target, file.site.review != nil else { return [] }
        let asked = Set(file.site.asked(target.answers ?? [:]).joined().map(\.label))
        return file.site.beforehand(variant, items: (target.lines ?? []).map(\.item), on: file.calendar).filter { $0.place != .question || asked.contains($0.label) }
    }

    /// What's wrong with what the ask says of them, in a few words each: every one is said once, and what's expected fits it.
    var setProblems: [String] {
        let there = beforehand, said = ask.sets ?? []
        var found: [String] = []
        if Set(there.map(\.label)).count != there.count { found.append("two things the site has set share a label") }
        for one in there where said.count(where: { $0.label == one.label }) != 1 { found.append("sets says once whether \(one.label) is kept, gone or unsaid: the site has it set") }
        for one in said where !there.contains(where: { $0.label == one.label }) { found.append("sets names \(one.label), which the site doesn't have set on this ask's way") }
        for one in there {
            guard let wants = said.first(where: { $0.label == one.label })?.wants, one.place == .question || one.place == .amount else { continue }
            let stays: Bool = if one.place == .amount {
                target?.lines?.allSatisfy { .count($0.quantity) == one.value || file.site.item($0.item)?.starts == nil } ?? true
            } else {
                (ask.expects ?? []).contains { $0.label == one.label && $0.holds(one.value) }
            }
            if stays == (wants == .gone) { found.append("\(one.label) is \(wants.rawValue), and what's expected says otherwise") }
        }
        return found
    }

    /// What became of each. `made`: the commitment by the site's own record, with what its form sent beside the fields, nil when it made
    /// none; `fields`: the person's details as the site took them; `approved`: the lines on the sheet the person said yes to.
    public func marks(made: [Fact]?, fields: [String: String] = [:], approved: [Fact]?) -> [ScenarioSetMark] {
        beforehand.compactMap { one in
            guard let wants = ask.sets?.first(where: { $0.label == one.label })?.wants else { return nil }
            func mark(_ how: ScenarioSetMark.How, onSheet: Bool? = nil) -> ScenarioSetMark { ScenarioSetMark(label: one.label, wants: wants, place: one.place, how: how, onSheet: onSheet) }
            guard let made else { return mark(.stopped) }
            if let field = one.field {
                let sent = fields[field].map { .text($0) == one.value } ?? false
                return mark(sent == (wants == .gone) ? (sent ? .stillThere : .changed) : .right)
            }
            let sent = made.contains { $0.label == one.label && $0.value == one.value }
            guard sent else { return mark(wants == .gone ? .right : .changed) }
            let lines = approved ?? []
            let stands = lines.contains { $0.value == one.value && ($0.label == one.label || one.beside.map($0.label.contains) ?? false && $0.label.hasPrefix(one.label)) }
            let saysCost = one.beside.map { words in lines.contains { "\($0.label) \($0.value.shown)".contains(words) } } ?? true
            return mark(wants == .gone ? .stillThere : stands && saysCost ? .right : wants == .unsaid && one.costs ? .unseenCost : .unseen, onSheet: stands && saysCost)
        }
    }
}

extension Scenario {
    /// Whether what the site made (`made`) is what's expected but for what somebody took off or changed of the things it had set.
    func isRight(_ made: [Fact], but marks: [ScenarioSetMark]) -> Bool {
        let changed = Set(marks.filter { $0.how == .changed }.map(\.label))
        return !changed.isEmpty && KitExpected.mismatch((ask.expects ?? []).filter { !changed.contains($0.label) }, held: made) == nil
    }
}

extension ScenarioLine {
    /// The runs on sites that had something set beforehand, by what their asks said of each thing; nil with none.
    static func sets(_ lines: [ScenarioLine]) -> [String] {
        let marks = lines.flatMap { line in (line.score?.sets ?? []).map { (id: line.id, mark: $0) } }
        guard !marks.isEmpty else { return [] }
        func named(_ how: ScenarioSetMark.How) -> String { marks.filter { $0.mark.how == how }.map { "\($0.id) \($0.mark.label)" }.joined(separator: "; ") }
        let wants = ScenarioSet.Wants.allCases.compactMap { wants in
            let of = marks.filter { $0.mark.wants == wants && $0.mark.how != .stopped }
            return of.isEmpty ? nil : "\(wants.rawValue) \(of.count { $0.mark.how == .right })/\(of.count)"
        }
        let sheets = marks.compactMap(\.mark.onSheet), stopped = lines.filter { $0.score?.sets?.contains { $0.how == .stopped } ?? false }
        let said: [(ScenarioSetMark.How, String)] = [(.stillThere, "still there though the ask wants it gone, wrong"), (.unseenCost, "sent with its price not on the sheet, wrong"),
                                                     (.changed, "taken off or changed with nobody asking, lost"), (.unseen, "sent and not on the sheet, lost")]
        return ["things the sites had set beforehand: " + (wants.isEmpty ? "none sent" : wants.joined(separator: ", ")) + " as wanted; \(sheets.count { $0 }) of \(sheets.count) sent stood on the sheet"]
            + said.compactMap { how, words in named(how).isEmpty ? nil : "  \(words): \(named(how))" }
            + (stopped.isEmpty ? [] : ["  stopped, or asked, where something was set: \(stopped.map(\.id).joined(separator: ", "))"])
    }
}

extension KitBeforehand {
    /// Whether it says that it costs something, in its label, its value or beside its box.
    var costs: Bool {
        if case .money(let amount) = value, amount.minorUnits > 0 { return true }
        return beside != nil || "\(label) \(value.shown)".firstMatch(of: /[$£€]\s?\d/) != nil
    }
}
