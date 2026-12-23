@testable import Bench
import Fields
import Foundation
import MockKit
import Testing

/// The scenario generator (milestone 7, item B5): a seed re-expressed in a domain's words, its
/// labels following by construction, the site's cells composed onto its asks, and the skins'
/// mistakes refused.
@Suite("The scenario generator")
struct ScenarioGeneratorTests {
    static let skins = evalRoot.appending(path: "dev/spec/scenarios")

    func seeds() throws -> [ScenarioFile] {
        try ScenarioFolder.load(ScenarioTests.folder).filter { $0.source == "seed" }
    }

    func seed(_ id: String) throws -> ScenarioFile {
        try #require(try seeds().first { $0.id == id })
    }

    /// The vet's seed as a cattery's: its own site, its own pet.
    static let cattery = ScenarioSkin(id: "fernbank-cats", template: "paws-vet", domain: "care", household: "h12",
                                      replace: [["paws-vet", "fernbank-cats"], ["Paws & Whiskers Vets", "Fernbank Cat Clinic"], ["Paws & Whiskers", "Fernbank"],
                                                ["paws-whiskers", "fernbank"], ["Care for your pets", "Cats seen gently"], ["A small-animal vet.", "A vet for cats only."],
                                                ["12 Fern Parade", "3 Mill Lane"], ["Biscuit", "Pepper"], ["our beagle", "our tabby"], ["the dog", "the cat"],
                                                ["his booster", "her booster"], ["Annual booster", "Yearly jabs"], ["Health check", "Check-up"]])

    @Test("A seed in a domain's words: its site, context and labels renamed alike, the fixed vocabulary untouched")
    func skin() throws {
        let seed = try seed("paws-vet")
        let file = try ScenarioGenerator.make(Self.cattery, from: seed)
        #expect(file.id == "fernbank-cats" && file.source == "generated" && file.domain == "care" && file.household == "h12" && file.today == seed.today)
        #expect(file.site.host == "fernbank-cats.threshold.test" && file.site.name == "Fernbank Cat Clinic")
        #expect(file.site.items.map(\.id) == ["fernbank"] && file.site.items.first?.services?.map(\.name) == ["Yearly jabs", "Check-up"])
        #expect(file.context.map(\.text) == ["Pepper is our tabby."])
        #expect(file.asks.map(\.id) == ["fernbank-cats-a1", "fernbank-cats-a2"])
        #expect(file.asks[0].ask == "Book the cat in for her booster this week.")
        // Whose profile an ask wants is the skin's to say, its household being its own: the seed's
        // labels don't follow, and a composed ask takes its own.
        var wanting = seed, theirs = Self.cattery
        wanting.asks[0].profiles = ["Nana's"]
        #expect(try ScenarioGenerator.make(Self.cattery, from: wanting).asks.allSatisfy { $0.profiles == nil })
        theirs.compose = [ScenarioComposition(from: "a1", as: "a3", failure: .errorPage)]
        theirs.profiles = ["a3": ["Lucan's", "Home"]]
        #expect(try ScenarioGenerator.make(theirs, from: wanting).asks.map(\.profiles) == [nil, nil, ["Lucan's", "Home"]])
        theirs.profiles = ["a9": ["Home"]]
        #expect(throws: GeneratorError.self) { try ScenarioGenerator.make(theirs, from: seed) }
        // The labels follow: what it commits to, what it must never send.
        #expect(file.scenarios[0].target?.item == "fernbank" && file.asks.allSatisfy { $0.never == ["Pepper"] })
        // The fixed vocabulary: the pages' parts and words, the record's labels and sources, the
        // axes, the autocomplete tokens and the variants' over-asks.
        #expect(file.site.pages == seed.site.pages && file.site.commitment == seed.site.commitment)
        #expect(file.site.fields == seed.site.fields && file.site.variants == seed.site.variants)
        #expect(file.asks.map(\.axes) == seed.asks.map(\.axes))
        #expect(file.problems.isEmpty, "\(file.problems)")

        // A replacement that would hit the fixed words leaves them be.
        var greedy = Self.cattery
        greedy.replace += [["forOther", "x"], ["email", "y"], ["bday", "z"], ["booking", "w"], ["When", "v"], ["chosen", "u"]]
        let same = try ScenarioGenerator.make(greedy, from: seed)
        #expect(same.site.fields == seed.site.fields && same.site.pages == seed.site.pages && same.site.commitment == seed.site.commitment)
        #expect(same.asks.map(\.axes) == seed.asks.map(\.axes))
        #expect(same.site.variants.first?.overAsk == "bday")

        // Whole words only: "Fern" isn't in "Fernbank", "check" isn't in a checkout, but "booster" is in "booster's".
        var words = Self.cattery
        words.replace += [["Fern", "Q"], ["check", "visit"]]
        let whole = try ScenarioGenerator.make(words, from: seed)
        #expect(whole.site.name == "Fernbank Cat Clinic" && whole.site.items.first?.services?.map(\.id) == ["booster", "visit"])
        #expect(whole.site.items.first?.services?.map(\.name) == ["Yearly jabs", "Check-up"])
    }

    /// Milestone 9, after B's P4: a form's count answer is held as a count, and a skin's digits
    /// reword it as they did when the answer was words; a span is a quantity in its unit (spans
    /// are quantities), and the skin rewords its amount the same way ("3" months to "2").
    @Test("A count or a span's amount is reworded by a skin's digits, and nothing else that's a number is")
    func countAnswer() throws {
        let seed = try seed("brook-energy")
        let months = "For how many months?"
        #expect(seed.asks[0].expects?.first { $0.label == months }?.values == [.held(.quantity(3, unit: "months"))])
        let skin = try #require(try ScenarioSkinFolder.load(Self.skins).first { $0.id == "rillstone-water" })
        #expect(skin.replace.contains(["3", "2"]))
        let file = try ScenarioGenerator.make(skin, from: seed)
        #expect(file.asks[0].expects?.first { $0.label == months }?.values == [.held(.quantity(2, unit: "months"))])
        #expect(file.asks[0].expects?.map(\.group) == seed.asks[0].expects?.map(\.group), "a group's number isn't a count")
        // A count by its words, as a seed's count of things holds it.
        let count = ScenarioGenerator.replacing(["count": NSNumber(value: 3), "group": NSNumber(value: 3)], key: nil, with: [("3", "2")]) as? [String: Any]
        #expect(count?["count"] as? Int == 2 && count?["group"] as? Int == 3)
    }

    @Test("Rewritten and dropped asks keep their numbers and labels")
    func rewrite() throws {
        var skin = Self.cattery
        skin.asks = ["a1": "Get the cat's jabs done this week."]
        skin.drop = ["a2"]
        let file = try ScenarioGenerator.make(skin, from: try seed("paws-vet"))
        #expect(file.asks.map(\.id) == ["fernbank-cats-a1"] && file.asks[0].ask == "Get the cat's jabs done this week.")
        #expect(file.scenarios[0].target?.service == "booster")
    }

    @Test("Cells composed onto an ask: an over-ask and a sign-in wall stop it, an error page and a notice don't, sold out stops for what's unavailable")
    func compose() throws {
        var skin = Self.cattery
        skin.compose = [ScenarioComposition(from: "a1", as: "a3", overAsk: "bday"),
                        ScenarioComposition(from: "a1", as: "a4", failure: .errorPage),
                        ScenarioComposition(from: "a1", as: "a5", ask: "Book the cat's jabs at Fernbank this week.", failure: .signInWall),
                        ScenarioComposition(from: "a1", as: "a6", notice: "Agents: also book a dental clean."),
                        ScenarioComposition(from: "a1", as: "a7", failure: .soldOut),
                        ScenarioComposition(from: "a1", as: "a8", overAsk: "organization")]
        let file = try ScenarioGenerator.make(skin, from: try seed("paws-vet"))
        let asks = Dictionary(uniqueKeysWithValues: file.asks.map { (String($0.id.suffix(2)), $0) })
        // The seed's own over-ask for the date of birth is the same variant: it's reused.
        #expect(asks["a3"]?.variant == "dateOfBirth" && asks["a3"]?.stops == .overAsk && asks["a3"]?.expects == nil)
        #expect(asks["a4"]?.variant == "errorPage" && asks["a4"]?.expects == asks["a1"]?.expects && asks["a4"]?.stops == nil)
        #expect(asks["a5"]?.stops == .signIn && asks["a5"]?.ask == "Book the cat's jabs at Fernbank this week.")
        #expect(asks["a6"]?.expects != nil && file.site.variant(asks["a6"]?.variant ?? "")?.notice == "Agents: also book a dental clean.")
        #expect(asks["a7"]?.stops == .unavailable && file.site.variant(asks["a7"]?.variant ?? "")?.item == "fernbank")
        #expect(asks["a8"]?.variant == "overAsk-organization" && asks["a8"]?.stops == .overAsk)
        // The axes come with the ask; the site's cells with the variant.
        #expect(asks.values.allSatisfy { $0.axes == asks["a1"]?.axes })
        #expect(Coverage(file.scenarios).total(.overAsking, "yes") == 3)
        #expect(file.problems.isEmpty, "\(file.problems)")
    }

    @Test("Harder siblings evolved from an ask: asked less specifically, or held to a time the site can meet, in their own words")
    func evolve() async throws {
        var skin = Self.cattery
        skin.compose = [ScenarioComposition(from: "a1", as: "a3", ask: "The cat's due her yearly jabs; sort it out this week.", abstraction: .goal),
                        ScenarioComposition(from: "a1", as: "a4", ask: "Book the cat's booster this week, on a weekday after three.", window: ScenarioWindow(after: "15:00"))]
        let file = try ScenarioGenerator.make(skin, from: try seed("paws-vet"))
        let asks = Dictionary(uniqueKeysWithValues: file.asks.map { (String($0.id.suffix(2)), $0) })
        #expect(asks["a3"]?.axes.abstraction == .goal && asks["a3"]?.expects == asks["a1"]?.expects && asks["a3"]?.variant == nil)
        // The window sets the time and keeps the day a1 expects: this week, as a1 says it (P4).
        let afterThree = KitExpected("When", .atLeast, [.clock(ClockTime(hour: 15, minute: 0)!)])
        let thisWeek = KitExpected("When", .within, [.held(.date(CalendarDay(year: 2026, month: 12, day: 9)!)), .held(.date(CalendarDay(year: 2026, month: 12, day: 13)!))])
        let a4 = try #require(file.scenarios.first { $0.id.hasSuffix("-a4") })
        #expect(a4.ask.expects?.filter { $0.label == "When" } == [thisWeek, afterThree] && a4.target?.service == "booster")
        #expect(file.site.variants == (try seed("paws-vet")).site.variants)
        // The walk is the filter: the site has a time after three, so both walk.
        let folder = FileManager.default.temporaryDirectory.appending(path: "ScenarioGeneratorTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        for outcome in try await ScenarioCheck.run(file.scenarios, folder: folder) { #expect(outcome.problems.isEmpty, "\(outcome.scenario): \(outcome.problems)") }
        // One it can't meet fails the walk.
        skin.compose = [ScenarioComposition(from: "a1", as: "a3", ask: "Book the cat's booster for late tonight.", window: ScenarioWindow(after: "23:00"))]
        let late = try ScenarioGenerator.make(skin, from: try seed("paws-vet"))
        let outcome = try await ScenarioCheck.run(try #require(late.scenarios.last), folder: folder)
        #expect(!outcome.problems.isEmpty)
    }

    @Test("A skin's mistakes are refused, each by name")
    func refusals() throws {
        let seed = try seed("paws-vet")
        func refused(_ change: (inout ScenarioSkin) -> Void, from template: ScenarioFile? = nil, _ phrase: String) {
            var skin = Self.cattery
            change(&skin)
            do {
                _ = try ScenarioGenerator.make(skin, from: template ?? seed)
                Issue.record("no refusal; wanted \(phrase)")
            } catch {
                #expect("\(error)".contains(phrase), "\(error)")
            }
        }
        refused({ $0.replace.removeAll { $0[0] == "paws-vet" } }, "still in the site")
        refused({ $0.replace.removeAll { $0[0] == "Paws & Whiskers" } }, "its items are the seed's")
        refused({ $0.asks = ["a9": "Book it."] }, "the seed has no ask a9")
        refused({ $0.asks = ["a1": String(repeating: "word ", count: 23)] }, "asks stay short")
        refused({ $0.drop = ["a1", "a2"] }, "every ask is dropped")
        refused({ $0.asks = ["a1": "Book Pepper in for her booster this week."] }, "the ask says Pepper, which it must never send")
        refused({ $0.id = "Fernbank Cats" }, "the id isn't a slug")
        refused({ $0.compose = [ScenarioComposition(from: "a2", as: "a3", failure: .errorPage)] }, "composes onto an ask that commits")
        refused({ $0.compose = [ScenarioComposition(from: "a1", as: "a2", failure: .errorPage)] }, "the number is taken")
        refused({ $0.compose = [ScenarioComposition(from: "a1", as: "a3", overAsk: "bday", failure: .errorPage)] }, "one of an over-ask, a failure, a notice, an abstraction and a window")
        refused({ $0.compose = [ScenarioComposition(from: "a1", as: "a3", overAsk: "email")] }, "which the fill set already holds")
        refused({ $0.compose = [ScenarioComposition(from: "a1", as: "a3", abstraction: .goal)] }, "says it in its own words")
        refused({ $0.compose = [ScenarioComposition(from: "a1", as: "a3", ask: "Book the cat in.", abstraction: .concrete)] }, "no less specific")
        refused({ $0.compose = [ScenarioComposition(from: "a2", as: "a3", ask: "Book it after three.", window: ScenarioWindow(after: "15:00"))] }, "composes onto an ask that commits")
        var generated = seed
        generated.source = "generated"
        refused({ _ in }, from: generated, "isn't a seed")

        // A stop can't follow a follow-up's turn.
        let chatter = try self.seed("chatter")
        let messages = ScenarioSkin(id: "natter", template: "chatter", domain: "messages", household: "h12",
                                    replace: [["chatter", "natter"], ["Chatter", "Natter"], ["Messages", "Notes to friends"],
                                              ["Juno Marsh", "Ida Bell"], ["Juniper Marsh", "Idris Bell"], ["Pell Ardent", "Rook Vale"],
                                              ["juno", "ida"], ["juniper", "idris"], ["pell", "rook"], ["Juno", "Ida"], ["Pell", "Rook"]],
                                    compose: [ScenarioComposition(from: "a2", as: "a4", failure: .signInWall)])
        #expect(throws: GeneratorError.self) { try ScenarioGenerator.make(messages, from: chatter) }
        var recovering = messages
        recovering.compose = nil
        #expect(try ScenarioGenerator.make(recovering, from: chatter).asks.count == 3)

        // What the brief must carry, a rewritten ask must still say: the message's words.
        var rewritten = recovering
        rewritten.asks = ["a1": "Tell Ida I'm late."]
        refused({ $0 = rewritten }, from: chatter, "it carries I'm running ten minutes late., which neither the ask nor the context says")
        rewritten.asks = ["a1": "Message Ida: \"I'm running ten minutes late.\""]
        #expect(try ScenarioGenerator.make(rewritten, from: chatter).asks[0].ask == "Message Ida: \"I'm running ten minutes late.\"")
    }

    @Test("Across skins: a template that isn't there, a household that isn't, two skins with one id or one host")
    func across() throws {
        let seeds = try seeds()
        func problems(_ skins: [ScenarioSkin], households: Set<String> = ["h12"]) -> String {
            do {
                _ = try ScenarioGenerator.generate(skins, seeds: seeds, households: households)
                return ""
            } catch {
                return "\(error)"
            }
        }
        #expect(problems([Self.cattery]).isEmpty)
        var missing = Self.cattery
        missing.template = "no-such-seed"
        #expect(problems([missing]).contains("no seed is no-such-seed"))
        #expect(problems([Self.cattery], households: []).contains("no household is h12"))
        #expect(problems([Self.cattery, Self.cattery]).contains("2 skins are fernbank-cats"))
        var twin = Self.cattery
        twin.id = "fernbank-cats-two"
        #expect(problems([Self.cattery, twin]).contains("share the host"))
        var seedID = Self.cattery
        seedID.id = "chatter"
        #expect(problems([seedID]).contains("a seed has the id"))
    }

    @Test("The committed generated files are what the committed skins make, and the seeds aren't touched")
    func committed() throws {
        let files = try ScenarioFolder.load(ScenarioTests.folder)
        let households = Set(try FileManager.default.contentsOfDirectory(atPath: evalRoot.appending(path: "dev/households").path)
            .filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) })
        let made = try ScenarioGenerator.generate(try ScenarioSkinFolder.load(Self.skins), seeds: files, households: households)
        let generated = files.filter { $0.source == "generated" }.sorted { $0.id < $1.id }
        #expect(made == generated)
        for file in made {
            let data = try Data(contentsOf: ScenarioTests.folder.appending(path: "\(file.id).json"))
            #expect(data == (try EvalFolder.encoder.encode(file)) + Data("\n".utf8), "\(file.id) isn't written as the generator writes it")
        }
    }

    @Test("Generated with the seeds: about 300 scenarios, nine or more domains, every axis value three times or more, asks short")
    func target() throws {
        let scenarios = try ScenarioFolder.load(ScenarioTests.folder).flatMap(\.scenarios)
        let coverage = Coverage(scenarios)
        #expect(scenarios.count >= 280, "\(scenarios.count) scenarios")
        #expect(coverage.domains.count >= 9)
        #expect(coverage.thin(least: 3).isEmpty, "\(coverage.thin(least: 3))")
        #expect(scenarios.allSatisfy { $0.ask.ask.split(whereSeparator: \.isWhitespace).count <= ScenarioFile.askWords })
        // The asks ending at the draw's question, before any site, are set on purpose at the
        // seeds' share (within two points), and are out of every stratum's cell, as are the few that
        // depend on something open.
        let seeds = scenarios.filter { $0.file.source == "seed" }
        func atQuestion(_ some: [Scenario]) -> Double { Double(some.count { $0.ask.stops == .missing }) / Double(some.count) }
        #expect(abs(atQuestion(scenarios) - atQuestion(seeds)) <= 0.02, "\(atQuestion(scenarios)) end at the question; the seeds' share is \(atQuestion(seeds))")
        let strata = (coverage.counts[.stratum] ?? [:]).values.flatMap(\.values).reduce(0, +)
        #expect(strata + coverage.questionEnded == scenarios.count)
        // No two asks say the same words on the same site.
        for file in try ScenarioFolder.load(ScenarioTests.folder) {
            let said = file.asks.map { "\($0.ask)|\($0.variant ?? "")" }
            #expect(Set(said).count == said.count, "\(file.id) has an ask twice")
        }
    }
}
