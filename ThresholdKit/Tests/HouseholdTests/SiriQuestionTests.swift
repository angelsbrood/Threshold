import Foundation
import Household
import Testing

/// Which draw questions Siri asks (milestone 6): a detail the vault doesn't hold, or a date the
/// calendar didn't give; never a note marked to ask first. Whose details go is chosen on the
/// approval sheet (milestone 9), so it's no question here.
struct SiriQuestionTests {
    static let note = UUID()

    @Test(arguments: [DrawQuestion(missing: true), DrawQuestion(missingDate: true)])
    func aMissingDetailGoesOnWithAnEmptyAnswer(question: DrawQuestion) throws {
        let asked = try #require(SiriQuestion(question))
        #expect(asked.missingDate == question.missingDate && asked.answer == DrawAnswer())
        #expect(question.admits(asked.answer))
    }

    /// Left to the app: a note (Siri would say its words), alone or beside a missing detail, and
    /// nothing to ask.
    @Test(arguments: [
        DrawQuestion(sensitive: [SiriQuestionTests.note]),
        DrawQuestion(sensitive: [SiriQuestionTests.note], missing: true),
        DrawQuestion(missingDate: true, contradictions: [[SiriQuestionTests.note, UUID()]]),
        DrawQuestion(),
    ])
    func whatSiriLeavesToTheApp(question: DrawQuestion) {
        #expect(SiriQuestion(question) == nil)
    }
}
