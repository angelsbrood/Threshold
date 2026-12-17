import Foundation
import Household
import Testing

/// Which draw questions Siri asks (milestone 6): a profile, a missing detail, or both; never a
/// note marked to ask first, nor a profile it couldn't name or tell apart by ear.
struct SiriQuestionTests {
    static let home = UUID()
    static let studio = UUID()
    static let note = UUID()
    static let labels = [home: "Home", studio: "Studio"]

    @Test func aProfileQuestionIsOneChoicePerLabelInItsOrder() throws {
        let asked = try #require(SiriQuestion(DrawQuestion(profiles: [Self.studio, Self.home]), labels: Self.labels))
        #expect(asked.choices.map(\.label) == ["Studio", "Home"])
        #expect(!asked.missing)
        let answer = asked.answer(asked.choices[1])
        #expect(answer == DrawAnswer(profile: Self.home))
        #expect(DrawQuestion(profiles: [Self.studio, Self.home]).admits(answer))
        // The fields the site will ask for go with it, for the words (milestone 8, B3; fields
        // since milestone 9, A1).
        #expect(asked.fields == nil
            && SiriQuestion(DrawQuestion(profiles: [Self.studio], fields: [.name, .email]), labels: Self.labels)?.fields == [.email, .name])
    }

    @Test func aMissingDetailAloneGoesOnWithAnEmptyAnswer() throws {
        let question = DrawQuestion(missing: true)
        let asked = try #require(SiriQuestion(question, labels: Self.labels))
        #expect(asked.choices.isEmpty && asked.missing)
        #expect(asked.answer() == DrawAnswer())
        #expect(question.admits(asked.answer()))
    }

    @Test func aProfileBesideAMissingDetailIsStillAsked() throws {
        let asked = try #require(SiriQuestion(DrawQuestion(profiles: [Self.home, Self.studio], missing: true), labels: Self.labels))
        #expect(asked.choices.count == 2 && asked.missing)
    }

    /// Left to the app: a note (Siri would say its words), nothing to ask, a profile with no
    /// label here, and two labels a spoken answer can't tell apart.
    @Test(arguments: [
        (DrawQuestion(sensitive: [SiriQuestionTests.note]), SiriQuestionTests.labels),
        (DrawQuestion(profiles: [SiriQuestionTests.home], sensitive: [SiriQuestionTests.note]), SiriQuestionTests.labels),
        (DrawQuestion(), SiriQuestionTests.labels),
        (DrawQuestion(profiles: [SiriQuestionTests.home, UUID()]), SiriQuestionTests.labels),
        (DrawQuestion(profiles: [SiriQuestionTests.home, SiriQuestionTests.studio]), [SiriQuestionTests.home: "Home", SiriQuestionTests.studio: " "]),
        (DrawQuestion(profiles: [SiriQuestionTests.home, SiriQuestionTests.studio]), [SiriQuestionTests.home: "Gran's", SiriQuestionTests.studio: "gran's"]),
    ])
    func whatSiriLeavesToTheApp(question: DrawQuestion, labels: [UUID: String]) {
        #expect(SiriQuestion(question, labels: labels) == nil)
    }
}
