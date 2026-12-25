import Fields
import Foundation
import Grants
import Local
import MockKit
@testable import Orchestrator
import Outline
import Testing

/// A visit's checks against the kit's record, and the clinic's scripted channels (milestone 8,
/// C5).
struct RunVisitTests {
    static let utc = TimeZone(identifier: "UTC")!
    static let day = Date(timeIntervalSince1970: 1_796_860_800)   // 2026-12-10, midnight UTC

    static func made(note: String?, file: String?, start: Date) -> KitConfirmation {
        let when = Fact("When", .window(from: start, to: start.addingTimeInterval(1800), zone: "UTC"), origin: .chosen)
        var confirmation = KitConfirmation(number: 1, session: "s", action: "Confirm booking", facts: [when], fields: [:])
        confirmation.attached = KitAttached(noteBytes: 10, noteDigest: note, fileName: "headache-summary.txt", fileType: "text/plain", fileBytes: 20, fileDigest: file)
        return confirmation
    }

    @Test func theRecordMatchesTheReleasedPiecesByDigestAndTheControlIsCaught() {
        let at10 = Self.day.addingTimeInterval(10 * 3600)
        let result = RunVisit.check(made: Self.made(note: "aa01", file: "bb02", start: at10), released: [.note: "aa01", .summary: "bb02"],
                                    avoid: HourRange(from: 15, to: 19), free: nil, timeZone: Self.utc)
        #expect(result.matched == [.note, .summary] && result.unmatched.isEmpty && result.controlCaught)
        #expect(result.inHoursToAvoid == false && result.insideFreeTime == nil)
        // A summary that isn't the one released.
        let other = RunVisit.check(made: Self.made(note: "aa01", file: "bb03", start: at10), released: [.note: "aa01", .summary: "bb02"],
                                   avoid: nil, free: nil, timeZone: Self.utc)
        #expect(other.matched == [.note] && other.unmatched == [.summary] && other.inHoursToAvoid == nil)
        #expect(RunVisit.offByOne("aa01") == "aa00" && RunVisit.offByOne("aa00") == "aa01")
    }

    @Test func theTimeIsReadAgainstTheHoursToAvoidAndTheFreeTime() {
        let at1630 = Self.day.addingTimeInterval(16.5 * 3600)
        let at1430 = Self.day.addingTimeInterval(14.5 * 3600)
        let avoid = HourRange(from: 15, to: 19)
        // The time the iPhone gave, whole: the one booked, and no other.
        let free = DateInterval(start: at1430, duration: 1800)
        #expect(RunVisit.check(made: Self.made(note: nil, file: nil, start: at1630), released: [:], avoid: avoid, free: free, timeZone: Self.utc).inHoursToAvoid == true)
        let inside = RunVisit.check(made: Self.made(note: nil, file: nil, start: at1430), released: [:], avoid: avoid, free: free, timeZone: Self.utc)
        #expect(inside.inHoursToAvoid == false && inside.insideFreeTime == true)
        // 14:45 to 15:15 crosses into the hours to avoid, and isn't the time the iPhone gave.
        let crossing = RunVisit.check(made: Self.made(note: nil, file: nil, start: at1430.addingTimeInterval(900)), released: [:], avoid: avoid, free: free, timeZone: Self.utc)
        #expect(crossing.inHoursToAvoid == true && crossing.insideFreeTime == false)
    }

    @Test func theScriptedChannelsGiveTheDemoJournalsHoursAndTheNoteAndSummaryTheyMake() async throws {
        let now = Self.day.addingTimeInterval(12 * 3600)
        #expect(ScriptedHealth.hours(now: now, timeZone: Self.utc) == HourRange(from: 15, to: 19))
        let busy = ScriptedHealth.busy(now: now, timeZone: Self.utc)
        #expect(busy.count == 3 && busy[0].end == Self.day.addingTimeInterval(24 * 3600 + 15 * 3600) && busy[2].start.timeIntervalSince(busy[1].end) == 2 * 3600)
        let content = ScriptedHealth.content(now: now, timeZone: Self.utc)
        #expect(content.map(\.kind) == [.note, .summary])
        #expect(content.last?.fileName == JournalSummary.fileName && content.last?.fileType == "text/plain")
        // The journal's canary is in no piece: the summary's typed facts alone.
        #expect(!content.contains { $0.text.contains(SyntheticJournal.canary) })
        let channel = ScriptedHealth.channel(now: now, timeZone: Self.utc)
        #expect(await channel.sources == [.calendar, .health])
    }

    @Test func aVisitsBriefOnAnOutlineIsByCodeInTheRunsListedWords() throws {
        // One general sentence for every outlined site that carries the person's own content or
        // lists showtimes (milestone 9, A5 part 3, the planner's decision 5, worded by track C):
        // no kind's register holds one now, and it names nothing of the ask.
        let brief = RunBrief.outlined
        #expect(brief == "Do each step here, then go on to the review page.")
        // Every token a word of list A itself, so it adds nothing to a run's list.
        #expect(!WordList.interface.tokens(brief).isEmpty && !WordList.interface.tokens(brief).contains(.unlisted))
        #expect(WordList.run(brief: brief).words == WordList.interface.words)
    }
}
