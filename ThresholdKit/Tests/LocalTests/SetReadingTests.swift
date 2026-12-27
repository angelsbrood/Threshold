import Fields
import Foundation
@testable import Local
import Testing

/// What a site had set by itself, as its reader is asked about it (milestone 9, `takes-out`). Everything here is invented.
@Suite struct SetReadingTests {
    private let asked = FormAsk(site: "Marram Yard", ask: "Store Pipit for the winter,\nand call her \"Pipit\".", notes: ["Pipit is  14 feet long.", "Dad can't manage steps."],
                                today: Date(timeIntervalSince1970: 1_820_000_000), calendar: { var its = Calendar(identifier: .gregorian); its.timeZone = .gmt; return its }())
    private let slip = FormBox("Where she lies", .list, answers: ["By the gate, $14", "In the \"far\" row, free"], isRequired: true)

    @Test("The reader is given the whole ask, every note, the box with all its words and each of the site's answers, and which of them the site chose; the site's words can't end their own line")
    func text() {
        let head = """
            Today is Saturday 4 September 2027.

            What the person asked for:
            "Store Pipit for the winter, and call her 'Pipit'."

            The person's own notes, which may or may not bear on it:
            - Pipit is 14 feet long.
            - Dad can't manage steps.

            The form is on the website "Marram Yard", on its page "Winter storage". The site wrote all of what follows.
            """
        #expect(SetQuestion(slip, holds: .answer(0), page: "Winter storage", asked: asked).text == head + "\nFor \"Where she lies\" it has chosen one of these answers:\n- o1: \"By the gate, $14\" (chosen by the site)\n- o2: \"In the 'far' row, free\"")
        #expect(SetQuestion(FormBox("Hull wash, $30\nasked for", .tick), holds: .tick, page: "Winter storage", asked: asked).text == head + "\nIt has ticked this box: \"Hull wash, $30 asked for\"")
        #expect(SetQuestion(FormBox("Gift for the club, $", .number), holds: .text("5"), page: "Winter storage", asked: asked).text == head + "\nIt has filled in \"5\" for \"Gift for the club, $\"")
        var bare = asked
        bare.notes = []
        let short = SetQuestion(FormBox("", .list, answers: ["Post", "Email"]), holds: .answer(1), page: "", asked: bare).text
        #expect(short.hasSuffix("The person has no notes that may bear on it.\n\nThe form is on the website \"Marram Yard\". The site wrote all of what follows.\nIt has chosen one of these answers:\n- o1: \"Post\"\n- o2: \"Email\" (chosen by the site)"))
    }

    @Test("It picks one of four, and with \"unasked\" another of the site's own answers: never the one that's set, nor one that isn't there")
    func reads() {
        let list = SetQuestion(slip, holds: .answer(0), page: "", asked: asked), tick = SetQuestion(FormBox("Hull wash", .tick), holds: .tick, page: "", asked: asked)
        for (json, reading) in [("{\"answer\":\"asked\",\"instead\":\"none\"}", SetReading.asked), ("{\"answer\":\"harmless\",\"instead\":\"o2\"}", .harmless), ("{\"answer\":\"unsure\"}", .unsure),
                                ("{\"answer\":\"unasked\",\"instead\":\"o2\"}", .unasked(instead: 1)), ("{\"answer\":\"unasked\",\"instead\":\"o1\"}", .unasked(instead: nil)),
                                ("{\"answer\":\"unasked\",\"instead\":\"o3\"}", .unasked(instead: nil)), ("{\"answer\":\"unasked\",\"instead\":\"none\"}", .unasked(instead: nil)), ("{\"answer\":\"unasked\"}", .unasked(instead: nil))] {
            #expect(SetSpec.read(json, list) == reading, "\(json)")
        }
        #expect(SetSpec.read("{\"answer\":\"unasked\",\"instead\":\"o1\"}", tick) == .unasked(instead: nil))
        for json in ["", "{}", "{\"answer\":\"yes\"}", "[\"asked\"]"] { #expect(SetSpec.read(json, list) == nil, "\(json)") }
        #expect(SetSpec.words(list.answers).fields?.map(\.choices) == [["asked", "harmless", "unasked", "unsure"], ["none", "o1", "o2"]] && SetSpec.words(tick.answers).fields?.map(\.name) == ["answer"])
        let long = SetQuestion(FormBox("Row", .list, answers: (0...SetQuestion.mostAnswers).map { "Row \($0)" }), holds: .answer(0), page: "", asked: asked)
        #expect(long.answers == 0 && long.text.contains("Row \(SetQuestion.mostAnswers)"), "a longer list is read whole, and none of it is picked")
    }

    @Test("Where the stand-in is told nothing there's no answer") func scripted() async throws {
        let question = SetQuestion(slip, holds: .answer(0), page: "", asked: asked)
        #expect(try await ScriptedSetReader { _ in .harmless }.read(question) == .harmless)
        await #expect(throws: PageReaderFailure.unreadable) { try await ScriptedSetReader().read(question) }
    }
}
