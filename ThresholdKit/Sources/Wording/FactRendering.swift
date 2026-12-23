import Fields
import Foundation

extension Rendering {
    /// `fact` as the phone shows it (milestone 9, C1): its label, its value's canonical rendering
    /// and the others the check accepts, and its group. Every one of dialect 5's thirteen types
    /// has a rendering, so no commitment needs words of its own here.
    public func shown(_ fact: Fact) -> ShownFact {
        var shown: ShownFact
        switch fact.value {
        case .text(let words): shown = self.words(fact.label, words, kind: .text)
        case .number(let value): shown = number(fact.label, value)
        case .quantity(let value, let unit): shown = quantity(fact.label, value, unit: unit)
        case .money(let money): shown = self.money(fact.label, minorUnits: money.minorUnits, currency: money.currency)
        case .count(let value): shown = count(fact.label, value)
        case .time(let at, let zone): shown = time(fact.label, at, zone: TimeZone(identifier: zone))
        case .date(let day): shown = date(fact.label, year: day.year, month: day.month, day: day.day)
        case .window(let from, let to, let zone): shown = window(fact.label, from: from, to: to, zone: TimeZone(identifier: zone))
        case .duration(let seconds): shown = duration(fact.label, seconds: seconds)
        case .party(let words): shown = self.words(fact.label, words, kind: .party)
        case .reference(let words): shown = self.words(fact.label, words, kind: .reference)
        case .yesNo(let value): shown = yesNo(fact.label, value)
        case .option(let words): shown = self.words(fact.label, words, kind: .option)
        }
        shown.group = fact.group
        return shown
    }

    /// `fact`'s value alone, for a row that draws the label itself: a yes or no without the label
    /// its line says it with ("Gift wrap: yes"), any other as `shown` has it.
    public func value(_ fact: Fact) -> String {
        if case .yesNo(let value) = fact.value { return value ? "yes" : "no" }
        return shown(fact).shown
    }

    /// Each of `facts`, in order.
    public func shown(_ facts: [Fact]) -> [ShownFact] { facts.map(shown) }
}
