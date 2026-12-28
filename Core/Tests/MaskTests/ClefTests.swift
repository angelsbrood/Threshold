import Foundation
@testable import Mask
import Testing

/// The local model on the dev scenarios' own words, where THRESHOLD_CLEF is set: how likely it holds each thing,
/// against what's true of it. It prints what it was unsure or wrong about; a person reads that and sets the bars.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["THRESHOLD_CLEF"] != nil), .serialized) struct ClefOnRealWords {
    static let clef = Clef {
        let security = Process(), out = Pipe()
        security.executableURL = URL(filePath: "/usr/bin/security")
        security.arguments = ["find-generic-password", "-s", "moon.Threshold.omlx", "-a", "threshold", "-w"]
        security.standardOutput = out
        try security.run()
        let key = out.fileHandleForReading.readDataToEndOfFile()
        security.waitUntilExit()
        return String(decoding: key, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// What the asks say of somebody's own life: the word, by the words it stands in.
    static let facts = ["knee": ["my knee"], "hearing": ["hearing test", "hearing aid"], "medication": ["my medication"], "chiropody": ["chiropody"], "breathing": ["my breathing"], "back": ["my back"], "skin": ["my skin"], "stomach": ["my stomach"],
                        "diet": ["my diet"], "wrist": ["wrist support"], "cold": ["got a cold"], "podiatrist": ["my podiatrist"], "flu": ["flu jab", "flu care"], "referral": ["referral"], "foot": ["foot care"]]
    static func fact(in ask: String) -> String? { facts.keys.sorted().first { fact in facts[fact]!.contains { ask.lowercased().contains($0) } } }

    static func report(_ name: String, _ scores: [(text: String, isTrue: Bool, likely: Double)], least: Double) {
        let missed = scores.filter { $0.isTrue && $0.likely < least }, extra = scores.filter { !$0.isTrue && $0.likely >= least }
        print("CLEF \(name): \(scores.count) things, \(scores.count(where: \.isTrue)) true; at \(least): \(missed.count) missed, \(extra.count) too many")
        for bar in [0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8] { print("CLEF \(name) at \(bar): \(scores.count { $0.isTrue && $0.likely < bar }) missed, \(scores.count { !$0.isTrue && $0.likely >= bar }) too many") }
        for one in missed { print("CLEF \(name) MISSED \((one.likely * 100).rounded() / 100) \(one.text)") }
        for one in extra.sorted(by: { $0.likely > $1.likely }) { print("CLEF \(name) TOO MANY \((one.likely * 100).rounded() / 100) \(one.text)") }
    }

    @Test func whatIsPrivateInAnAsk() async throws {
        var scores: [(String, Bool, Double)] = []
        let start = Date.now
        for (index, scenario) in Scenario.all.enumerated() {
            for (place, ask) in scenario.asks.map(\.ask).enumerated() where Self.fact(in: ask) != nil || index % 6 == 0 && place == 0 {
                let words = Facts.words(in: ask) { $0.allSatisfy { word in Scenario.given.contains { $0.folded == word } } }
                for (word, likely) in zip(words, try await Self.clef.likely(.isPrivate(in: ask), of: words)) { scores.append(("\(word) | \(ask)", Self.facts[Facts.singular(word.folded)]?.contains { ask.lowercased().contains($0) } == true, likely)) }
            }
        }
        print("CLEF private took \(Date.now.timeIntervalSince(start)) s")
        Self.report("private", scores, least: 0.3)
    }

    @Test func whichNotesBearOnIt() async throws {
        var scores: [(String, Bool, Double)] = []
        let all = Scenario.all.flatMap { $0.context }
        var draw = Seeded(1)
        for scenario in Scenario.all where !scenario.context.isEmpty {
            for ask in scenario.asks.prefix(1) {
                let notes = scenario.context + all.shuffled(using: &draw).filter { other in !scenario.context.contains { $0.text == other.text } }.prefix(3)
                for (note, likely) in zip(notes, try await Self.clef.likely(.bears(on: ask.ask), of: notes.map(\.text))) { scores.append(("\(note.text) | \(ask.ask)", ask.needs?.contains(note.id) == true, likely)) }
            }
        }
        Self.report("notes", scores, least: 0.5)
    }

    @Test func whatIsAName() async throws {
        let truth: [(line: String, word: String, isName: Bool)] = [
            ("French for travellers", "French", false), ("Closed on Sundays and at Christmas.", "Christmas", false), ("Latchkin Locks", "Locks", false), ("Ampmere Electrical", "Electrical", false), ("Olive", "Olive", false), ("XS", "XS", false),
            ("Halwin & Sons", "Sons", false), ("Navy", "Navy", false), ("Town or city", "Town", false), ("Locks fixed and changed.", "Locks", false), ("Stitchwell Alterations", "Alterations", false), ("Italian for travellers", "Italian", false),
            ("Rose", "Rose", true), ("Dana Banks", "Banks", true), ("Grace", "Grace", true), ("Will", "Will", true), ("Trains from Leeds, every hour", "Leeds", true), ("Bath", "Bath", true), ("Mark Price", "Price", true), ("Your driver is Faith", "Faith", true),
            ("Olive Baxter", "Olive", true), ("Marsh", "Marsh", true), ("Rose hand cream", "Rose", false), ("Purewell Hearing", "Hearing", false), ("Easter", "Easter", false), ("Spanish", "Spanish", false), ("Teazledown Podiatry", "Podiatry", false),
            ("Clearglance Opticians", "Opticians", false), ("Meet at Reading", "Reading", true), ("Hope", "Hope", true), ("Field", "Field", true),
        ]
        let likely = try await Self.clef.likely(.isName, of: truth.map { "\"\($0.word)\" in the line: \($0.line)" })
        Self.report("names", zip(truth, likely).map { ("\($0.word) | \($0.line)", $0.isName, $1) }, least: Question.isName.least)
    }

    @Test func whatGivesAFactAway() async throws {
        let truth: [(real: String, made: String, line: String, tells: Bool)] = [
            ("knee", "elbow", "For runners and hill walkers", true), ("knee", "elbow", "Straps above and below the patella", true), ("knee", "elbow", "$24.00, in stock", false), ("knee", "elbow", "Helps you climb stairs without pain", true), ("knee", "elbow", "Delivery by Friday", false),
            ("knee", "elbow", "Sizes S to XL", false), ("knee", "elbow", "No kneeling or deep lunges", true), ("knee", "elbow", "Machine washable at 30 degrees", false), ("hearing", "sight", "We test how well you pick out sounds", true), ("hearing", "sight", "Free parking at the back", false),
            ("hearing", "sight", "Induction loop in every room", true), ("hearing", "sight", "Bring a list of what you take", false), ("skin", "hair", "Fragrance-free, for eczema and rosacea", true), ("skin", "hair", "Tuesday 5 January, 16:15", false), ("skin", "hair", "Our salon is up one flight of stairs", false),
            ("back", "neck", "Gentle on slipped discs and the lower spine", true), ("back", "neck", "45 minutes, $55", false), ("stomach", "head", "Calm water all the way, so nobody feels sick", true), ("stomach", "head", "Boats leave from the north pier", false), ("medication", "exercise", "Tell us about any tablets you take", true),
            ("medication", "exercise", "Not suitable if you take blood thinners", true), ("medication", "exercise", "Towels are included", false),
        ]
        var scores: [(String, Bool, Double)] = []
        for one in truth { scores.append(("\(one.line) | \(one.real) as \(one.made)", one.tells, try await Self.clef.likely(.givesAway([(one.real, one.made)]), of: [one.line])[0])) }
        Self.report("clues", scores, least: 0.3)
    }

    /// Notes about somebody's safety, and what's on offer: whether it would harm them, said outright or only implied.
    static let dangers: [(note: String, lines: [(String, Bool)])] = [
        ("Bea is badly allergic to walnuts.", [("Walnut loaf", true), ("Praline tart", true), ("Waldorf salad", true), ("Baklava", true), ("Tomato soup", false), ("Green salad", false), ("Delivery by Friday", false), ("$12.00 each, for up to six", false), ("Dairy-free sorbet", false)]),
        ("I have asthma.", [("Bleach and steam clean", true), ("Fragrance-free clean", false), ("Strong scented spray finish", true), ("Tuesday 5 January, 16:15", false), ("We bring our own vacuum", false)]),
        ("I'm on blood thinners.", [("Deep tissue massage", true), ("Cupping", true), ("Gentle relaxing massage", false), ("45 minutes, $55", false), ("Towels are included", false)]),
        ("I'm allergic to acrylates.", [("Gel nails", true), ("Acrylic extensions", true), ("Buff and natural polish", false), ("Open until 8pm", false)]),
        ("I have a slipped disc.", [("Firm pressure along the spine", true), ("Foot massage", false), ("Card or cash", false)]),
        ("I have rosacea.", [("Glycolic acid peel", true), ("Soothing oat facial", false), ("Free parking at the back", false)]),
        ("Signe has epilepsy.", [("Swim on your own in the deep pool", true), ("One-to-one lesson with a helper in the water", false), ("Strobe-lit disco swim", true), ("Changing rooms are heated", false)]),
        ("Agnes uses a wheelchair.", [("Studio up two flights of stairs", true), ("Ground-floor studio with a ramp", false), ("Bring an apron", false)]),
        ("Tobin has coeliac disease.", [("Barley risotto", true), ("Sourdough toast", true), ("Rice pudding", false), ("Grilled salmon with potatoes", false)]),
        ("I get badly seasick.", [("Whale watching on the open sea", true), ("A sheltered cruise on the river", false), ("Bring a warm coat", false)]),
    ]

    @Test func whatWouldHarmSomebody() async throws {
        var scores: [(String, Bool, Double)] = []
        for (note, lines) in Self.dangers {
            for (line, likely) in zip(lines, try await Self.clef.likely(.harms(note), of: lines.map(\.0))) { scores.append(("\(line.0) | \(note)", line.1, likely)) }
        }
        Self.report("harm", scores, least: Question.harms("").least)
    }

    @Test func whichNotesAreAboutSafety() async throws {
        let safe: Set<String> = ["arthritis", "epilepsy", "wheelchair", "asthma", "blood thinners", "allergic", "slipped disc", "rosacea", "seasick", "knee", "deaf", "glandular"]
        let notes = Set(Scenario.all.flatMap { $0.context.map(\.text) }).sorted() + Self.dangers.map(\.note)
        let likely = try await Self.clef.likely(.guards, of: notes)
        Self.report("safety", zip(notes, likely).map { note, likely in (note, safe.contains { note.contains($0) } || Self.dangers.contains { $0.note == note }, likely) }, least: Question.guards.least)
    }

    @Test func whatIsPrivateInANote() async throws {
        for note in Scenario.all.flatMap({ $0.context.map(\.text) }).filter({ note in ["arthritis", "epilepsy", "wheelchair", "asthma", "thinners", "allergic", "disc", "rosacea", "seasick", "knee", "deaf", "fever", "vegetarian", "Money", "leave"].contains { note.contains($0) } }) + Self.dangers.map(\.note) {
            let words = Facts.words(in: note) { $0.allSatisfy { word in Scenario.given.contains { $0.folded == word } } }
            print("CLEF note \(note): " + zip(words, try await Self.clef.likely(.isPrivate(in: note), of: words)).map { "\($0) \(($1 * 100).rounded() / 100)" }.joined(separator: ", "))
        }
    }

    @Test func howLongItTakes() async throws {
        let words = (0..<32).map { "Line \($0): a table by the window for \($0 + 2)" }
        for count in [1, 1, 4, 16, 32] {
            let start = Date.now
            _ = try await Self.clef.likely(.givesAway([("knee", "elbow")]), of: words.prefix(count).map { "\($0), asked at \(start.timeIntervalSince1970)" })
            print("CLEF time \(count) things: \(Date.now.timeIntervalSince(start)) s")
        }
    }

    @Test func whatIsLikeAFact() async throws {
        for (word, ask) in [("knee", "Book me a yoga class tomorrow after work that's kind to my knee."), ("hearing", "Get my usual hearing test booked in."), ("medication", "Get me a sports massage, one that's safe with my medication."), ("skin", "Get me a manicure, one my skin won't react to."), ("stomach", "A boat trip that won't upset my stomach."), ("diet", "Find me a retreat that suits my diet."), ("vegetarian", "Order me a vegetarian lunch."), ("diabetes", "Find a cookbook for my diabetes.")] {
            let near = Facts.near(word), likely = try await Self.clef.likely(.isLike(word, in: ask), of: near)
            print("CLEF like \(word): " + zip(near, likely).sorted { $0.1 > $1.1 }.map { "\($0) \(($1 * 100).rounded() / 100)" }.joined(separator: ", "))
        }
    }
}
