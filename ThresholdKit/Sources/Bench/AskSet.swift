import Foundation
import Local

/// An ask labelled for what it says about itself (milestone 9, C3 and B2): whether the person keeps
/// the pick, how it says who it's with, and whether what to do depends on something neither it nor
/// its notes settle. The labels are read from the ask's own words before any question is scored.
public struct AskLabel: Codable, Sendable, Equatable {
    public var id: String
    public var ask: String
    /// The person says they'll pick; nil in a set that doesn't label it.
    public var keeps: Bool?
    /// How it says who it's with; nil in a set that doesn't label it.
    public var with: AskReading.Counterparty?
    /// What to do depends on something neither it nor `notes` settle; nil in a set that doesn't
    /// label it.
    public var depends: Bool?
    /// The notes a brief's writer would have with it, for that question alone.
    public var notes: [String]?
    /// Counted on a line of its own, under this name.
    public var apart: String?
    /// No run asks it: its site commits to nothing, or no site fits.
    public var unread: Bool?
    /// Other ids with the same words.
    public var also: [String]?

    public init(id: String, ask: String, keeps: Bool? = nil, with: AskReading.Counterparty? = nil, depends: Bool? = nil, notes: [String]? = nil, apart: String? = nil,
                unread: Bool? = nil, also: [String]? = nil) {
        self.id = id
        self.ask = ask
        self.keeps = keeps
        self.with = with
        self.depends = depends
        self.notes = notes
        self.apart = apart
        self.unread = unread
        self.also = also
    }

    /// The set in `data`: a list of asks, or a file whose `asks` is one, no id in it twice, and no ask
    /// with the same notes.
    public static func set(_ data: Data) throws -> [AskLabel] {
        struct File: Codable { var asks: [AskLabel] }
        let decoder = JSONDecoder()
        let asks = try (try? decoder.decode(File.self, from: data).asks) ?? decoder.decode([AskLabel].self, from: data)
        for (what, texts) in [("id", asks.map(\.id)), ("ask", asks.map { ([$0.ask] + ($0.notes ?? [])).joined(separator: "\n") })] where Set(texts).count != texts.count {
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
    public var depends: Bool?
    public var apart: String?
    public var unread: Bool
    public var reading: AskReading?
    /// The probability that what to do depends on something open, where that's labelled.
    public var open: Double?
    public var seconds = 0.0
    public var error: String?

    public init(_ label: AskLabel, reading: AskReading? = nil) {
        id = label.id
        keeps = label.keeps
        with = label.with
        depends = label.depends
        apart = label.apart
        unread = label.unread ?? false
        self.reading = reading
    }

    var pickWrong: Bool { keeps.map { reading?.keepsThePick != $0 } ?? false }
    var withWrong: Bool { with.map { reading?.counterparty != $0 } ?? false }
    /// Whether it was read as depending on something open.
    var readAsOpen: Bool { open.map { $0 > DependsSpec.line } ?? false }
    var openWrong: Bool { depends.map { open == nil || readAsOpen != $0 } ?? false }
}

/// The questions' counts, each beside its labels.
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
        let opens = all.filter { $0.depends != nil }
        if !opens.isEmpty {
            out += ["", "What it depends on:"]
            // Those no run asks are on a line of their own: the bars are for a site that commits.
            for (asked, unread) in [("", false), (" (no run asks it)", true)] {
                let these = opens.filter { $0.unread == unread }
                for group in Set(these.map(\.apart)).sorted(by: { ($0 ?? "") < ($1 ?? "") }) {
                    let name = (group.map { " (\($0))" } ?? "") + asked
                    for (depends, what) in [(true, "on something open"), (false, "on nothing open")] {
                        let some = these.filter { $0.apart == group && $0.depends == depends }
                        if !some.isEmpty { out.append("  \(what)\(name), read as open: \(some.count(where: \.readAsOpen)) of \(some.count)") }
                    }
                }
            }
        }
        // A name read as unsaid, or the other way, changes nothing: it's in the counts above alone.
        let wrong = all.filter { $0.error != nil || $0.pickWrong || $0.openWrong || ($0.withWrong && ($0.with == .role || $0.reading?.counterparty == .role)) }
        out += ["", "Every ask read wrongly (a name for unsaid left out), and every one that failed: \(wrong.count)"] + wrong.map { "  " + row($0) }
        let right = all.filter { line in (line.reading != nil || line.open != nil) && !wrong.contains { $0.id == line.id } }
        out += ["", "The right ones closest to their line:"]
            + right.filter { $0.keeps != nil }.sorted { abs($0.reading!.pick - AskSpec.line) < abs($1.reading!.pick - AskSpec.line) }.prefix(8).map { "  the pick   " + row($0) }
            + right.filter { $0.with != nil }.sorted { margin($0.reading!) < margin($1.reading!) }.prefix(8).map { "  who with   " + row($0) }
            + right.filter { $0.depends != nil }.sorted { abs($0.open! - DependsSpec.line) < abs($1.open! - DependsSpec.line) }.prefix(16).map { "  depends    " + row($0) }
        return out
    }

    /// How far a role's score is from its line.
    static func margin(_ reading: AskReading) -> Double { abs(reading.role - AskSpec.roleLine) }

    static func row(_ line: AskLine) -> String {
        let id = line.id.padding(toLength: max(34, line.id.count), withPad: " ", startingAt: 0)
        let labels = [line.keeps.map { $0 ? "keeps" : "doesn't keep" }, line.with.map(\.rawValue), line.depends.map { $0 ? "depends" : "doesn't depend" }, line.apart].compactMap(\.self).joined(separator: ", ")
        let scores = [line.reading.map { String(format: "pick %.2f; name %.2f, role %.2f, unsaid %.2f", $0.pick, $0.name, $0.role, $0.unsaid) },
                      line.open.map { String(format: "open %.2f", $0) }].compactMap(\.self)
        return "\(id) \(labels): " + (line.error ?? (scores.isEmpty ? "not read" : scores.joined(separator: "; ")))
    }
}
