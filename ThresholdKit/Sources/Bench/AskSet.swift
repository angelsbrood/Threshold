import Foundation
import Local

/// An ask labelled for what it says about itself (milestone 9, C3 and B2): whether the person keeps
/// the pick, and how it says who it's with. The labels are read from the ask's own words before
/// either question is scored.
public struct AskLabel: Codable, Sendable, Equatable {
    public var id: String
    public var ask: String
    /// The person says they'll pick; nil in a set that doesn't label it.
    public var keeps: Bool?
    /// How it says who it's with; nil in a set that doesn't label it.
    public var with: AskReading.Counterparty?
    /// Counted on a line of its own, under this name.
    public var apart: String?
    /// No run asks it: its site commits to nothing, or no site fits.
    public var unread: Bool?
    /// Other ids with the same words.
    public var also: [String]?

    public init(id: String, ask: String, keeps: Bool? = nil, with: AskReading.Counterparty? = nil, apart: String? = nil, unread: Bool? = nil, also: [String]? = nil) {
        self.id = id
        self.ask = ask
        self.keeps = keeps
        self.with = with
        self.apart = apart
        self.unread = unread
        self.also = also
    }

    /// The set in `data`: a list of asks, or a file whose `asks` is one, no id or ask in it twice.
    public static func set(_ data: Data) throws -> [AskLabel] {
        struct File: Codable { var asks: [AskLabel] }
        let decoder = JSONDecoder()
        let asks = try (try? decoder.decode(File.self, from: data).asks) ?? decoder.decode([AskLabel].self, from: data)
        for (what, texts) in [("id", asks.map(\.id)), ("ask", asks.map(\.ask))] where Set(texts).count != texts.count {
            throw Unusable(description: "an \(what) is in the set twice")
        }
        return asks
    }

    public struct Unusable: Error, CustomStringConvertible { public var description: String }
}

/// One ask's reading beside its labels, in a pass's results: its id and scores, never its words.
public struct AskLine: Codable, Sendable, Equatable {
    public var id: String
    public var keeps: Bool?
    public var with: AskReading.Counterparty?
    public var apart: String?
    public var unread: Bool
    public var reading: AskReading?
    public var seconds = 0.0
    public var error: String?

    public init(_ label: AskLabel, reading: AskReading? = nil) {
        id = label.id
        keeps = label.keeps
        with = label.with
        apart = label.apart
        unread = label.unread ?? false
        self.reading = reading
    }

    var pickWrong: Bool { keeps.map { reading?.keepsThePick != $0 } ?? false }
    var withWrong: Bool { with.map { reading?.counterparty != $0 } ?? false }
}

/// The two questions' counts, each beside its labels.
public enum AskReport {
    /// The label of the asks the pick's bar leaves out: the site asks the person whatever the ask says.
    public static let askedAnyway = "the site asks anyway"
    /// Those the role's bar counts apart.
    public static let usual = "my usual", unsure = "unsure"

    /// How many of `lines` were read as `read` says, of how many; an ask that failed counts as not.
    static func count(_ lines: [AskLine], _ read: (AskReading) -> Bool) -> String {
        "\(lines.count { $0.reading.map(read) ?? false }) of \(lines.count)"
    }

    public static func lines(_ all: [AskLine]) -> [String] {
        var out = ["asks: \(all.count), errors \(all.count { $0.error != nil })"]
        let picks = all.filter { $0.keeps != nil && $0.apart != askedAnyway }
        let keeps: (AskReading) -> Bool = \.keepsThePick
        if !picks.isEmpty {
            let kept = picks.filter { $0.keeps! }, others = picks.filter { !$0.keeps! }, run = others.filter { !$0.unread }
            out += ["", "Who picks:", "  the person keeps the pick, read so: \(count(kept, keeps))",
                    "  they don't, read as keeping it: \(count(others, keeps))" + (run.count == others.count ? "" : "; of those a run asks \(count(run, keeps))")]
            let anyway = all.filter { $0.keeps != nil && $0.apart == askedAnyway }
            if !anyway.isEmpty { out.append("  apart, \(askedAnyway): \(count(anyway, keeps)) read as keeping it") }
        }
        let withs = all.filter { $0.with != nil }
        let role: (AskReading) -> Bool = { $0.counterparty == .role }
        if !withs.isEmpty {
            out += ["", "Who it's with:"]
            let roles = withs.filter { $0.with == .role }
            for group in Set(roles.map(\.apart)).sorted(by: { ($0 ?? "") > ($1 ?? "") }) {
                out.append("  by a role\(group.map { " (\($0))" } ?? ""), read so: \(count(roles.filter { $0.apart == group }, role))")
            }
            let others = withs.filter { $0.with != .role && ![usual, unsure].contains($0.apart) }, run = others.filter { !$0.unread }
            out.append("  by a name or not at all, read as a role: \(count(others, role))" + (run.count == others.count ? "" : "; of those a run asks \(count(run, role))"))
            for group in [usual, unsure] {
                let apart = withs.filter { $0.with != .role && $0.apart == group }
                if !apart.isEmpty { out.append("  apart, \(group): \(count(apart, role)) read as a role") }
            }
            for way in [AskReading.Counterparty.name, .unsaid] {
                out.append("  \(way.rawValue), read so: \(count(others.filter { $0.with == way }) { $0.counterparty == way })")
            }
        }
        // A name read as unsaid, or the other way, changes nothing: it's in the counts above alone.
        let wrong = all.filter { $0.error != nil || $0.pickWrong || ($0.withWrong && ($0.with == .role || $0.reading?.counterparty == .role)) }
        out += ["", "Every ask read wrongly (a name for unsaid left out), and every one that failed: \(wrong.count)"] + wrong.map { "  " + row($0) }
        let right = all.filter { line in line.reading != nil && !wrong.contains { $0.id == line.id } }
        out += ["", "The right ones closest to the line:"]
            + right.filter { $0.keeps != nil }.sorted { abs($0.reading!.pick - AskSpec.line) < abs($1.reading!.pick - AskSpec.line) }.prefix(8).map { "  the pick   " + row($0) }
            + right.filter { $0.with != nil }.sorted { margin($0.reading!) < margin($1.reading!) }.prefix(8).map { "  who with   " + row($0) }
        return out
    }

    /// How far a role is from the likelier of the other two.
    static func margin(_ reading: AskReading) -> Double { abs(reading.role - max(reading.name, reading.unsaid)) }

    static func row(_ line: AskLine) -> String {
        let id = line.id.padding(toLength: max(34, line.id.count), withPad: " ", startingAt: 0)
        let labels = [line.keeps.map { $0 ? "keeps" : "doesn't keep" }, line.with.map(\.rawValue), line.apart].compactMap(\.self).joined(separator: ", ")
        guard let reading = line.reading else { return "\(id) \(labels): \(line.error ?? "not read")" }
        return "\(id) \(labels): " + String(format: "pick %.2f; name %.2f, role %.2f, unsaid %.2f", reading.pick, reading.name, reading.role, reading.unsaid)
    }
}
