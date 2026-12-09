import Fields
import Foundation
import Testing

/// One Face ID covers a release only shortly after it (milestone 6, decision 2).
struct ReleaseWindowTests {
    static let read = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func aTapWithinThirtySecondsSignsWithTheFaceIDThatShowedTheValues() {
        #expect(ReleaseWindow.reuse == 30)
        #expect(!ReleaseWindow.needsFreshFaceID(evaluatedAt: Self.read, now: Self.read))
        #expect(!ReleaseWindow.needsFreshFaceID(evaluatedAt: Self.read, now: Self.read.addingTimeInterval(29)))
        #expect(!ReleaseWindow.needsFreshFaceID(evaluatedAt: Self.read, now: Self.read.addingTimeInterval(30)))
    }

    @Test func aLaterTapOrAClockThatWentBackAsksAgain() {
        #expect(ReleaseWindow.needsFreshFaceID(evaluatedAt: Self.read, now: Self.read.addingTimeInterval(31)))
        #expect(ReleaseWindow.needsFreshFaceID(evaluatedAt: Self.read, now: Self.read.addingTimeInterval(90)))
        #expect(ReleaseWindow.needsFreshFaceID(evaluatedAt: Self.read, now: Self.read.addingTimeInterval(-1)))
    }
}
