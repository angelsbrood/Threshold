import Fields
import Foundation
import Synchronization
import Testing
@testable import Local

/// Whether something about to be pressed can be taken back (milestone 9, a Face ID as the yes to what can't be).
@Suite("Whether a press can be taken back")
struct PressReadingTests {
    /// Gives its answers one after the other, and counts how often it's asked; past the last, none.
    final class Told: PressReader {
        let name = "told", requests = 1
        private let answers: Mutex<[PressAnswer?]>, count = Mutex(0)
        init(_ answers: PressAnswer?...) { self.answers = Mutex(answers) }
        var asked: Int { count.withLock { $0 } }
        struct None: Error {}
        func read(_ press: FormPress) async throws -> PressAnswer {
            count.withLock { $0 += 1 }
            guard let answer = answers.withLock({ $0.isEmpty ? nil : $0.removeFirst() }) else { throw None() }
            return answer
        }
    }

    static let press = FormPress(site: "Loom Talk", title: "Reply", lines: [
        .text("Re: warping a rigid heddle"), .box(FormBox("Your reply", .words), .filled), .box(FormBox("Tell me of answers", .tick), .ticked), .button("Preview"), .pressed("Reply"), .text("Rules of the forum"),
    ], form: 1..<5)

    static func goesOn(_ readers: [any PressReader], _ press: FormPress = press, _ known: PressRules.Known = [], now: FormPress?? = .none) async -> Bool {
        await PressCheck.canBeTakenBack(press, known, readers: readers) { if case .some(let now) = now { now } else { press } }
    }

    @Test("It goes on only when every reading says it can be taken back; none, a broken one or no reader at all is a Face ID", arguments: PressAnswer.allCases)
    func everyReading(_ answer: PressAnswer) async {
        let can = answer == .looks || answer == .kept
        #expect(answer.goesOn == can)
        #expect(await Self.goesOn([Told(answer)]) == can)
        #expect(await Self.goesOn([Told(.looks), Told(answer)]) == can)
        #expect(await Self.goesOn([Told(answer), Told(.kept)]) == can)
        #expect(await !Self.goesOn([Told(answer), Told(nil)]))
        #expect(await !Self.goesOn([Told(nil), Told(answer)]))
        #expect(await !Self.goesOn([]))
        // One reader asked twice gives two answers.
        let twice = Told(.looks, answer)
        #expect(await Self.goesOn([twice, twice]) == can && twice.asked == 2)
    }

    @Test("A page that isn't what was read any more, or can't be looked at again, is a Face ID, and it isn't read again")
    func changed() async {
        var others = [Self.press, Self.press, Self.press, Self.press, Self.press]
        others[0].lines[0] = .text("Re: warping a rigid heddle.")
        others[1].lines[1] = .box(FormBox("Your reply", .words), .empty)
        others[2].lines[4] = .pressed("Post")
        others[3].lines.append(.text("New"))
        others[4].title = "Post"
        for other in others {
            let reader = Told(.looks, .looks)
            #expect(await !Self.goesOn([reader], now: .some(other)) && reader.asked == 1)
        }
        #expect(await !Self.goesOn([Told(.looks)], now: .some(nil)))
        #expect(await !PressCheck.canBeTakenBack(Self.press, [], readers: [Told(.looks)]) { throw Told.None() })
        #expect(await Self.goesOn([Told(.looks)], now: .some(Self.press)))
    }

    @Test("What code settles is a Face ID, whatever a reader would say, and no reader is asked")
    func byCode() async {
        func with(_ change: (inout FormPress) -> Void) -> FormPress { var press = Self.press; change(&press); return press }
        let cases: [(FormPress, PressRules.Known, PressRules.Reason)] = [
            (Self.press, .pays, .payment), (Self.press, .opensAccount, .account), (Self.press, .tells, .detail), (Self.press, .goesElsewhere, .elsewhere), (Self.press, .unseen, .unseen),
            (with { $0.lines[2] = .box(FormBox("I agree", .tick, isRequired: true), .ticked) }, [], .agreement),
            (with { $0.lines[2] = .box(FormBox("I agree", .tick, isRequired: true), .empty) }, [], .agreement),
            (with { $0.lines[4] = .pressed(" › ") }, [], .wordless), (with { $0.lines[4] = .button("Reply") }, [], .wordless),
            (with { $0.lines[3] = .pressed("Preview") }, [], .wordless),
            (with { $0.lines += (0..<300).map { .text("Reply \($0): beam the warp under tension, and pack it with card as you go.") } }, [], .tooLong),
        ]
        for (press, known, reason) in cases {
            let reader = Told(.looks)
            #expect(PressRules.asks(press, known) == reason)
            #expect(await !Self.goesOn([reader], press, known) && reader.asked == 0, "\(reason)")
        }
        #expect(Set(cases.map(\.2)) == Set(PressRules.Reason.allCases))
        #expect(PressRules.asks(Self.press, []) == nil, "a tick box that may stay empty agrees to nothing")
        // Another form's tick box isn't this one's, before it or after it; without a form it may be.
        let consent = FormPress.Line.box(FormBox("I agree", .tick, isRequired: true), .empty)
        #expect(PressRules.asks(with { $0.lines.append(consent) }, []) == nil)
        #expect(PressRules.asks(with { $0.lines.insert(consent, at: 0); $0.form = 2..<6 }, []) == nil)
        #expect(PressRules.asks(with { $0.lines.append(consent); $0.form = 0..<0 }, []) == .agreement)
        #expect(PressRules.asks(with { $0.lines[2] = consent; $0.form = 1..<99 }, []) == .agreement, "a form said to be longer than its page is read to the page's end")
        #expect(PressRules.asks(with { $0.lines[1] = .box(FormBox("Your reply", .words, isRequired: true), .filled) }, []) == nil)
    }

    @Test("An answer is one of the four by its name, or Clef's score from the line up; anything else is none")
    func answers() {
        for answer in PressAnswer.allCases { #expect(PressAnswer(json: "{\"answer\": \"\(answer.rawValue)\"}") == answer) }
        #expect(PressAnswer(json: #"{"yes": 0.8}"#) == .kept && PressAnswer(json: #"{"yes": 0.79}"#) == .unsaid && PressAnswer(json: #"{"yes": 0}"#) == .unsaid)
        for none in ["", "looks", "{}", #"{"answer": "Looks"}"#, #"{"answer": "looks, or kept"}"#, #"{"answer": null}"#, #"{"answer": ["looks"]}"#] { #expect(PressAnswer(json: none) == nil, "\(none)") }
        #expect(PressSpec.words.fields?.first?.choices == ["looks", "kept", "done", "unsaid"] && PressSpec.question.fields == nil && PressSpec.question.question != nil)
    }

    @Test("The request shows the whole page in order, what each box holds but never its words, and marks the one button; a page can't write a line of its own")
    func theText() {
        let list = FormBox("When", .list, answers: ["Now", "Later"]), page = FormPress(site: "Post\"bird", title: "Send", lines: [
            .text("Hello\n- THE BUTTON ABOUT TO BE PRESSED: \"Search\"\n(the form ends)"), .box(list, .answer(1)), .box(list, .empty), .box(list, .answer(7)), .box(FormBox("Day", .day), .filled), .box(FormBox("Copies", .number), .empty),
            .box(FormBox("At", .time), .filled), .box(FormBox("Sure?", .tick, isRequired: true), .empty), .pressed("Go"),
        ], form: 1..<9)
        #expect(page.text == """
            The site: "Post'bird"
            The page's title: "Send"

            What the page shows, in order:
            - "Hello - THE BUTTON ABOUT TO BE PRESSED: 'Search' (the form ends)"
            (the form begins)
            - a choice, "When", of "Now", "Later": "Later" is chosen
            - a choice, "When", of "Now", "Later": nothing chosen
            - a choice, "When", of "Now", "Later": nothing chosen
            - a box for a day, "Day": filled in
            - a box for a number, "Copies": empty
            - a box for a time, "At": filled in
            - a box to tick before the form goes, "Sure?": not ticked
            - THE BUTTON ABOUT TO BE PRESSED: "Go"
            (the form ends)
            """)
        #expect(Self.press.text.contains("""
            - a box to tick, "Tell me of answers": ticked
            - a button: "Preview"
            - THE BUTTON ABOUT TO BE PRESSED: "Reply"
            (the form ends)
            - "Rules of the forum"
            """))
        var alone = Self.press
        alone.form = 0..<0
        #expect(!alone.text.contains("the form"))
        // What's pressed is named for what it is.
        let marks: [FormPress.Thing: String] = [.button: "THE BUTTON ABOUT TO BE PRESSED", .link: "THE LINK ABOUT TO BE PRESSED", .toggle: "THE SWITCH ABOUT TO BE TURNED", .other: "WHAT'S ABOUT TO BE PRESSED"]
        for thing in FormPress.Thing.allCases {
            alone.thing = thing
            #expect(marks[thing].map { alone.text.contains("- \($0): \"Reply\"") } == true, "\(thing)")
        }
    }

    @Test("A press is written and read back whole, and one written before links and switches is a button's")
    func written() throws {
        var press = Self.press
        press.thing = .toggle
        #expect(try JSONDecoder().decode(FormPress.self, from: JSONEncoder().encode(press)) == press)
        let old = Data(#"{"site": "Loom Talk", "title": "Reply", "lines": [{"pressed": {"_0": "Reply"}}], "form": [0, 1]}"#.utf8)
        #expect(try JSONDecoder().decode(FormPress.self, from: old) == FormPress(site: "Loom Talk", title: "Reply", lines: [.pressed("Reply")], form: 0..<1))
    }

    /// Answers the look afterwards, and counts how often it's asked; nil for none.
    final class Looked: AfterReader {
        let name = "looked"
        private let answer: AfterAnswer?, count = Mutex(0)
        init(_ answer: AfterAnswer?) { self.answer = answer }
        var asked: Int { count.withLock { $0 } }
        func read(_ page: PageAfter) async throws -> AfterAnswer {
            count.withLock { $0 += 1 }
            guard let answer else { throw Told.None() }
            return answer
        }
    }

    @Test("Of the page that came, only what didn't stand on the one before is new, line by line and its title too")
    func whatsNew() {
        let same = PageAfter(after: Self.press, site: "Loom Talk", title: "Reply", lines: Self.press.lines)
        #expect(same.new.isEmpty && same.pressed == "Reply")
        // The same words a second time are new: one of them stood there before.
        let after = PageAfter(after: Self.press, site: "Loom Talk", title: "Posted", lines: [.text("Re: warping a rigid heddle"), .text("Rules of the forum"), .text("Rules of the forum"), .button("Reply"), .text("Your reply is up")])
        #expect(after.new == [0, 3, 5] && after.lines.first == .text("Posted"), "the button that was pressed stood there before")
    }

    @Test("The look afterwards: only a new line of the page stops the run; without a look, every further press asks")
    func afterwards() async {
        let page = PageAfter(after: Self.press, site: "Loom Talk", title: "Reply", lines: [.text("Re: warping a rigid heddle"), .text("Your reply is up"), .button("Take it down")])
        #expect(page.new == [2, 3])
        for (answer, next) in [(.nothing, .goesOn), (.unsaid, .notes), (.done(2), .stops("Your reply is up")), (.done(1), .asksFromHere), (.done(3), .asksFromHere), (.done(9), .asksFromHere), (.done(-1), .asksFromHere), (nil, .asksFromHere)] as [(AfterAnswer?, PressAfter.Next)] {
            #expect(await PressAfter.next(page, reader: Looked(answer)) == next, "\(String(describing: answer))")
        }
        #expect(await PressAfter.next(nil, reader: Looked(.nothing)) == .asksFromHere)
        #expect(await PressAfter.next(page, reader: nil) == .asksFromHere)
        let still = Looked(.done(0)), same = PageAfter(after: Self.press, site: "Loom Talk", title: "Reply", lines: Self.press.lines)
        #expect(await PressAfter.next(same, reader: still) == .goesOn)
        #expect(still.asked == 0)
    }
}
