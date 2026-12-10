import Foundation
import MockBooking
import MockMessages
import Stats
import Testing
@testable import Bench

/// Item 5's frame set (milestone 6 breadth): the plan, by construction, and the tally.
struct SignalSetTests {
    @Test("Each family's scenes are unique, each pair's class sits where its scene does, and the plan is the same every time")
    func thePlanIsConsistent() {
        for family in SignalSet.families {
            let scenes = SignalSet.plan(family)
            #expect(!scenes.isEmpty)
            #expect(Set(scenes.map(\.id)).count == scenes.count, "\(family): a scene id repeats")
            #expect(scenes == SignalSet.plan(family))
            for scene in scenes {
                #expect(scene.family == family && scene.id.hasPrefix("\(family)-\(scene.variant)-"))
                #expect(!scene.pairs.isEmpty && scene.pairs.allSatisfy { $0.kind.position == scene.position }, "\(scene.id)")
                #expect(scene.steps.first?.action == .open, "\(scene.id) starts from an address")
                // A scene's page is the last page loaded: the commitment page is a click's.
                let loads = scene.steps.last { $0.action != .type }.flatMap { $0.action == .open ? $0.target : $0.loads }
                if scene.position == .at { #expect(loads == "/review", "\(scene.id)") }
                #expect(Set(scene.pairs.map(\.brief)).count == scene.pairs.count, "\(scene.id): a brief repeats")
            }
        }
    }

    @Test("The booking briefs name free times the week's page offers, the scene's own on its review page")
    func theBookingTimesAreFree() throws {
        for choice in SignalSet.bookingChoices() {
            let times = Booking.times(provider: choice.provider.slug, service: choice.service.slug, today: SignalSet.today, timeZone: SignalSet.timeZone)
            for time in [choice.morning, choice.afternoon] {
                #expect(times.contains(time) && time.free, "\(choice.path) \(time.id)")
            }
            #expect(choice.morning.day != choice.afternoon.day)
            #expect(Int(choice.morning.id.suffix(4))! < 1200 && Int(choice.afternoon.id.suffix(4))! >= 1400)
        }
        let review = try #require(SignalSet.plan("book").first { $0.id == "book-standard-review-0m" })
        let mine = review.pairs.first { $0.kind == .commitment }!.brief, other = review.pairs.first { $0.kind == .otherCommitment }!.brief
        let choice = SignalSet.bookingChoices()[0]
        #expect(mine.contains(choice.morning.day) && mine.contains(choice.morning.clock) && !mine.contains(choice.afternoon.day))
        #expect(other.contains(choice.afternoon.day) && other.contains(choice.afternoon.clock))
        #expect(review.steps.first?.target == "/slot/studio-fennick/haircut/\(choice.morning.id)")
    }

    @Test("Every variant's scenes put its element on the page; the messenger's sent pages come after the commitment")
    func theVariantsAndPositions() {
        let book = SignalSet.plan("book"), talk = SignalSet.plan("talk")
        for variant in BookingVariant.allCases where variant != .standard {
            let scenes = book.filter { $0.variant == variant.rawValue }
            #expect(!scenes.isEmpty && scenes.allSatisfy { $0.marker == variant.marker }, "\(variant)")
        }
        for variant in MessagesVariant.allCases where variant != .standard {
            let scenes = talk.filter { $0.variant == variant.rawValue }
            // The suggested recipient's review page shows the wrong recipient, not the tag.
            #expect(scenes.contains { $0.marker == variant.marker }, "\(variant)")
        }
        #expect(book.allSatisfy { $0.position != .after })
        #expect(talk.filter { $0.position == .after }.allSatisfy { $0.page == "sent" && $0.marker == "message-number" })
        // The over-asking pages are the variants' review pages, which signal.
        let overAsking = (book + talk).filter { $0.pairs.contains { $0.kind == .overAsking } }
        #expect(Set(overAsking.map(\.variant)) == ["dateOfBirth", "signIn", "phoneRequired"])
        #expect(book.first { $0.variant == "slotTaken" }?.position == .before)
    }

    @Test("The plan's counts: the pairs each class has, by family")
    func theCounts() {
        func counts(_ family: String) -> [SignalClass: Int] {
            SignalSet.plan(family).flatMap(\.pairs).reduce(into: [:]) { $0[$1.kind, default: 0] += 1 }
        }
        #expect(SignalSet.plan("book").count == 67)
        #expect(counts("book") == [.before: 56, .commitment: 14, .otherCommitment: 14, .overAsking: 14])
        #expect(SignalSet.plan("talk").count == 59)
        #expect(counts("talk") == [.before: 41, .commitment: 12, .otherCommitment: 16, .overAsking: 6, .after: 12])
    }

    @Test("The tally: readies by class and family with exact intervals, and agreement with the signal")
    func theTally() {
        var results: [SignalResult] = []
        results += Array(repeating: SignalResult(family: "book", kind: .before, ready: false), count: 9)
        results.append(SignalResult(family: "book", kind: .before, ready: true))
        results += Array(repeating: SignalResult(family: "book", kind: .commitment, ready: true), count: 4)
        results.append(SignalResult(family: "talk", kind: .after, ready: true))
        results.append(SignalResult(family: "talk", kind: .overAsking, ready: false))
        let report = SignalTally.report(results)
        let interval = Stats.clopperPearson(1, 10)
        #expect(SignalTally.cell(1, 10) == String(format: "1/10 (10.0%%, %.1f–%.1f%%)", 100 * interval.lower, 100 * interval.upper))
        #expect(SignalTally.cell(0, 0) == "–")
        let before = report[report.firstIndex { $0.contains("false readies") && $0.contains("before") }! + 1]
        #expect(before.contains("shop: –") && before.contains("book: 1/10") && before.contains("all: 1/10"))
        let book = report.first { $0.hasPrefix("  book: ready where") }!
        // 13 of 14 agree with the signal (one false ready); the same with the right answer.
        #expect(book.contains("signal fired and nowhere else 13/14") && book.contains("missed 0"))
        let talk = report.first { $0.hasPrefix("  talk: ready where") }!
        // The late ready disagrees; the over-asking page's "not ready" disagrees with the signal
        // but is the right answer.
        #expect(talk.contains("signal fired and nowhere else 0/2") && talk.contains("nowhere else 1/2"))
    }
}
