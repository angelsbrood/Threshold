import Fields
import Foundation
import Household
import Testing

/// The repository's evaluation set, beside this package.
private let evalFolder = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent().appending(path: "Eval")

/// The household file a run with no phone reads (`threshold-dev run --household`), its scripted
/// answers, and the compartment as it prints (milestone 5, item 2).
struct HouseholdFileTests {
    static let studio = SyntheticHousehold.studio
    static let home = SyntheticHousehold.home
    static let sensitive = SyntheticHousehold.entries(.household).filter(\.sensitive).map(\.id)

    func temporary(_ data: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "household-\(UUID().uuidString).json")
        try data.write(to: url)
        return url
    }

    /// Every value the synthetic household's profiles hold, as text: what the file must not.
    static var values: [String] {
        let all = [SyntheticProfile.values, SyntheticHousehold.studioValues, SyntheticHousehold.gransValues].flatMap(\.values)
        return all.flatMap { value -> [String] in
            switch value {
            case .text(let text): [text]
            case .country(let code, let name): [code, name]
            default: ["\(value)"]
            }
        }.filter { $0.count >= 8 }
    }

    @Test func theSeedFileIsTheSyntheticHouseholdAndHoldsNoValue() throws {
        let url = evalFolder.appending(path: "households/synthetic.json")
        #expect(try HouseholdFile.read(url) == .synthetic)
        let bytes = try Data(contentsOf: url)
        #expect(bytes == (try HouseholdFile.synthetic.encoded()), "written as `encoded()` writes it, so a review reads it")
        let text = String(decoding: bytes, as: UTF8.self)
        #expect(!Self.values.isEmpty && Self.values.allSatisfy { !text.contains($0) })
        #expect(text.contains("Studio") && text.contains("Wren is allergic to wool."), "the control: labels and entries are there")
    }

    @Test func theSyntheticHouseholdIsBothSeedSets() {
        let file = HouseholdFile.synthetic
        #expect(file.defaultProfile == Self.home)
        #expect(file.profiles.map(\.label) == ["Home", "Studio", "Gran's"])
        #expect(file.profiles.first { $0.id == Self.studio }?.fields == SyntheticHousehold.studioValues.keys.sorted())
        #expect(file.entries.count == 13 && file.entries.filter(\.sensitive).count == 2)
        #expect(file.compartment.malformation == nil && file.compartment.heldBack == 0)
    }

    @Test func aFileReadsBackAsItWasWritten() throws {
        let url = try temporary(try HouseholdFile.synthetic.encoded())
        #expect(try HouseholdFile.read(url) == .synthetic)
    }

    @Test func aFileOfAnotherVersionOrThatCantBeUsedIsRefused() throws {
        var newer = HouseholdFile.synthetic
        newer.version = 2
        #expect(throws: HouseholdFile.Failure.version(2)) { try HouseholdFile.read(try temporary(try newer.encoded())) }
        var noDefault = HouseholdFile.synthetic
        noDefault.defaultProfile = UUID()
        #expect(throws: HouseholdFile.Failure.malformed("its default profile isn't among its profiles")) {
            try HouseholdFile.read(try temporary(try noDefault.encoded()))
        }
        #expect(HouseholdFile.Failure.version(2).description == "the household file's version is 2; this build reads 1")
    }

    // MARK: - Scripted answers

    @Test func answersAreReadFromTheirWords() {
        #expect(ScriptedContext.Answer("profile:Studio") == .profile("Studio"))
        #expect(ScriptedContext.Answer("profile:Gran's") == .profile("Gran's"))
        #expect(ScriptedContext.Answer("sensitive:yes") == .sensitive(true))
        #expect(ScriptedContext.Answer("sensitive:no") == .sensitive(false))
        #expect(ScriptedContext.Answer("missing:go") == .missing(go: true))
        #expect(ScriptedContext.Answer("missing:cancel") == .missing(go: false))
        for wrong in ["profile:", "sensitive:maybe", "missing:yes", "studio", "colour:navy", ""] {
            #expect(ScriptedContext.Answer(wrong) == nil, "\(wrong)")
        }
    }

    @Test func answersAreCheckedAgainstTheFileAtTheStart() throws {
        #expect(throws: HouseholdFile.Failure.malformed("no profile is labeled as an answer names")) {
            try ScriptedContext(household: .synthetic, answers: [.profile("Office")])
        }
        #expect(throws: HouseholdFile.Failure.malformed("an answer of one kind is given twice")) {
            try ScriptedContext(household: .synthetic, answers: [.profile("Home"), .profile("Studio")])
        }
        #expect(throws: HouseholdFile.Failure.malformed("an answer of one kind is given twice")) {
            try ScriptedContext(household: .synthetic, answers: [.sensitive(true), .sensitive(false)])
        }
        #expect(throws: HouseholdFile.Failure.malformed("an answer of one kind is given twice")) {
            try ScriptedContext(household: .synthetic, answers: [.missing(go: true), .missing(go: false)])
        }
        _ = try ScriptedContext(household: .synthetic, answers: [.profile("studio"), .sensitive(false), .missing(go: true)])
    }

    /// A question that says something may be missing goes on with `missing:go`, stops as the
    /// person's cancel with `missing:cancel`, and stops unscripted without either (item 3).
    @Test func aMissingQuestionGoesOnOrCancelsAsScripted() async throws {
        let question = DrawQuestion(missing: true)
        let go = try ScriptedContext(household: .synthetic, answers: [.missing(go: true)])
        #expect(try await go.ask(question) == DrawAnswer())
        let cancel = try ScriptedContext(household: .synthetic, answers: [.missing(go: false)])
        await #expect(throws: ContextError.cancelled) { try await cancel.ask(question) }
        let none = try ScriptedContext(household: .synthetic, answers: [.profile("Home"), .sensitive(true)])
        await #expect(throws: ContextError.unscripted) { try await none.ask(question) }
        #expect(ContextError.cancelled.description == "the person cancelled the task at the question")
    }

    /// The fields item 3 adds are written only when true, so item 2's questions and lines read
    /// and write byte for byte as they did, and each new field reads back.
    @Test func theNewFieldsAreWrittenOnlyWhenTrue() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let id = SyntheticHousehold.studio
        let question = DrawQuestion(profiles: [id], sensitive: [])
        #expect(String(decoding: try encoder.encode(question), as: UTF8.self) == "{\"profiles\":[\"\(id.uuidString)\"],\"sensitive\":[]}")
        let line = DrawLine(drawn: [], profile: id, stayed: 13)
        #expect(String(decoding: try encoder.encode(line), as: UTF8.self) == "{\"drawn\":[],\"heldBack\":0,\"profile\":\"\(id.uuidString)\",\"stayed\":13}")
        for question in [question, DrawQuestion(missing: true)] {
            #expect(try JSONDecoder().decode(DrawQuestion.self, from: encoder.encode(question)) == question)
        }
        for line in [line, DrawLine(drawn: [id], profile: nil, stayed: 2, heldBack: 1, followedTheAsk: true)] {
            #expect(try JSONDecoder().decode(DrawLine.self, from: encoder.encode(line)) == line)
        }
        #expect(DrawQuestion().isEmpty && !DrawQuestion(missing: true).isEmpty && !DrawQuestion(sensitive: [id]).isEmpty)
    }

    @Test func scriptedAnswersAnswerWhatTheyCover() async throws {
        let context = try ScriptedContext(household: .synthetic, answers: [.profile("studio"), .sensitive(true)])
        #expect(try await context.compartment() == HouseholdFile.synthetic.compartment)
        let both = DrawQuestion(profiles: [Self.home, Self.studio], sensitive: Self.sensitive)
        #expect(try await context.ask(both) == DrawAnswer(profile: Self.studio, allowed: Self.sensitive))
        #expect(try await context.ask(DrawQuestion(sensitive: Self.sensitive)) == DrawAnswer(allowed: Self.sensitive))
        let no = try ScriptedContext(household: .synthetic, answers: [.profile("Studio"), .sensitive(false)])
        #expect(try await no.ask(both) == DrawAnswer(profile: Self.studio))
    }

    /// A question the answers don't cover stops the run: no profile scripted, the one
    /// scripted not offered, or no answer for the ask-first entries.
    @Test func aQuestionTheAnswersDontCoverThrows() async throws {
        let profileOnly = try ScriptedContext(household: .synthetic, answers: [.profile("Studio")])
        let sensitiveOnly = try ScriptedContext(household: .synthetic, answers: [.sensitive(true)])
        await #expect(throws: ContextError.unscripted) { try await sensitiveOnly.ask(DrawQuestion(profiles: [Self.home, Self.studio])) }
        await #expect(throws: ContextError.unscripted) { try await profileOnly.ask(DrawQuestion(profiles: [Self.home, SyntheticHousehold.grans])) }
        await #expect(throws: ContextError.unscripted) { try await profileOnly.ask(DrawQuestion(profiles: [Self.studio], sensitive: Self.sensitive)) }
        #expect(ContextError.unscripted.description == "no scripted answer for the question")
    }

    // MARK: - The compartment

    @Test func aChoiceIsTheProfileWithTheDefaultFillingTheRest() throws {
        let compartment = HouseholdFile.synthetic.compartment
        let studio = try #require(compartment.choice(Self.studio))
        #expect(studio.label == "Studio" && studio.held == Set(SyntheticHousehold.studioValues.keys))
        #expect(studio.defaultHeld == SyntheticProfile.fields)
        #expect(compartment.defaultChoice == ReleaseChoice(profile: Self.home, label: "Home", held: SyntheticProfile.fields))
        #expect(compartment.choice(UUID()) == nil)
        // The phone's own: the directory gives the same choices.
        let directory = Directory(defaultProfile: Self.home, profiles: SeedSet.allCases.flatMap(SyntheticHousehold.profiles).map(\.profile))
        #expect(directory.choice(Self.studio) == studio && directory.choice(Self.home) == compartment.defaultChoice)
        #expect(directory.choice(UUID()) == nil)
        #expect(compartment.kinds[.size] == 3 && compartment.kinds.values.reduce(0, +) == 13)
    }

    @Test func aCompartmentPrintsItsShapeAndNoTextOrLabel() {
        let compartment = HouseholdFile.synthetic.compartment
        var dumped = ""
        dump(compartment, to: &dumped)
        let printed = ["\(compartment)", String(describing: compartment), String(reflecting: compartment), dumped,
                       "\(compartment.entries)", "\(compartment.profiles)", "\(SyntheticHousehold.entries(.household))"]
        #expect("\(compartment)" == "‹compartment: 13 entries (2 ask first), 3 profiles, 0 held back›")
        #expect("\(compartment.entries[0])" == "‹size entry›" && "\(compartment.profiles[1])" == "‹profile, 13 fields›")
        for words in compartment.entries.map(\.text) + compartment.profiles.map(\.label) {
            #expect(printed.allSatisfy { !$0.contains(words) }, "\(words.count) characters printed")
        }
    }
}
