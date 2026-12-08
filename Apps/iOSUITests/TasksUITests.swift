import XCTest

/// Tasks and cards on the phone (work item 7), against the app's fixture: a paired Mac that's
/// made up, served in memory by the Mac's own desk, with no network. Its runs come from the
/// task's words: "hold" works until cancelled, "refuse" and "fail" end so, and the rest
/// complete with order 1000. Every run reads the context first, and "question" asks one.
///
/// No test types a vault value: XCTest logs what it types. The fixture puts it in the input.
@MainActor
final class TasksUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testASentTaskGetsACardThatCompletesWithItsOrder() {
        let app = launch(.linked, fresh: true)
        send("Buy a 26 cm cast iron pan", in: app)
        let card = card("cast iron pan", in: app)
        XCTAssert(card.waitForExistence(timeout: 5), "the task has a card")
        XCTAssert(wait(for: card, toSay: "Completed", "Order 1000", "scripted"), "the card says it completed, with the order and the provider: \(card.label)")
        XCTAssertFalse((input(in: app).value as? String ?? "").contains("cast iron"), "the input is empty again")
    }

    func testATaskHoldingTheVaultsEmailIsRefusedNamingTheField() {
        refused(holding: "email", says: "holds your email")
    }

    func testATaskHoldingTheCardNumberTypedInFoursIsRefused() {
        refused(holding: "cc-number", says: "holds your card number")
    }

    func testAnUnreachableMacTurnsSendOff() {
        let app = launch(.unreachable, fresh: true)
        let unreachable = app.staticTexts["task.unreachable"]
        XCTAssert(unreachable.waitForExistence(timeout: 5), "the footer says the Mac can't be reached")
        XCTAssert(unreachable.label.contains("only on your home network"))
        input(in: app).tap()
        input(in: app).typeText("Buy a teapot")
        XCTAssertFalse(app.buttons["task.send"].isEnabled, "Send is off")
        XCTAssert(app.staticTexts["No tasks yet"].exists, "nothing was sent")
    }

    func testEachCardStateShows() {
        let app = launch(.linked, fresh: true)
        send("Buy a kettle, refuse at the sheet", in: app)
        send("Buy a lamp that will fail a check", in: app)
        send("Buy a rug and hold there", in: app)
        let finished = card("kettle", in: app)
        XCTAssert(wait(for: finished, toSay: "Refused", "the person tapped Decline"))
        XCTAssert(wait(for: card("lamp", in: app), toSay: "Failed", "a check failed"))
        let held = card("rug", in: app)
        XCTAssert(wait(for: held, toSay: "Working", "scripted"))

        // The finished card first, while no row's actions are open: a swipe that only closed
        // another row's would prove nothing. The running card's swipe after it shows that
        // swipes register.
        XCTAssert(finished.isHittable, "the finished card is on screen, not under the keyboard")
        finished.swipeLeft()
        let cancel = app.buttons["Cancel Task"]
        XCTAssertFalse(cancel.waitForExistence(timeout: 2), "a finished card has nothing to swipe")

        XCTAssert(held.isHittable)
        held.swipeLeft()
        XCTAssert(cancel.waitForExistence(timeout: 3), "a running task can be cancelled with a swipe")
        cancel.tap()
        XCTAssert(wait(for: held, toSay: "Cancelled"), "the cancelled run's card says so: \(held.label)")
    }

    func testCardsSurviveARelaunch() {
        var app = launch(.linked, fresh: true)
        send("Buy a bread knife", in: app)
        XCTAssert(wait(for: card("bread knife", in: app), toSay: "Completed", "Order 1000"))
        app.terminate()

        // With no Mac at all, the card can come only from the phone's own file.
        app = launch(.unreachable, fresh: false)
        let card = card("bread knife", in: app)
        XCTAssert(card.waitForExistence(timeout: 5), "the card is still there after a relaunch")
        XCTAssert(wait(for: card, toSay: "Completed", "Order 1000"), "and still says how it ended: \(card.label)")
    }

    // MARK: - The context and the draw's question (milestone 5, item 2)

    /// With the household seeded and nothing else in the vault: 13 entries, 3 profiles.
    private let household = ["-ThresholdVaultFresh", "-ThresholdSeedHousehold"]

    func testEveryTaskReadsTheContextAndItsCardShowsTheDraw() {
        let app = launch(.linked, fresh: true, extra: household)
        send("Buy a 26 cm cast iron pan", in: app)
        let card = card("cast iron pan", in: app)
        XCTAssert(wait(for: card, toSay: "Home · 13 stayed", "Context read", "Completed", "Order 1000"),
                  "nothing drawn, the default profile, and when the context was read: \(card.label)")
    }

    /// A question about the profile alone is answered with one tap, and the sheet goes.
    func testAQuestionAboutTheProfileIsOneTap() {
        let app = launch(.linked, fresh: true, extra: household)
        send("Buy a lamp, with a question", in: app)
        let studio = profileButton("Studio", in: app)
        XCTAssert(studio.waitForExistence(timeout: 8), "the question's sheet offers Studio")
        XCTAssert(studio.isHittable, "the control: the sheet is in front")
        XCTAssertFalse(app.buttons["question.send"].exists, "a question about the profile alone has no Send")
        studio.tap()
        XCTAssert(wait(until: !studio.isHittable), "one tap answered it, and the sheet went")
        XCTAssert(wait(for: card("lamp", in: app), toSay: "Studio · 13 stayed", "Completed", "Order 1000"), "the card shows the profile chosen")
    }

    /// An entry marked to ask first is Don't until it's turned on, and Send waits for the
    /// profile. Turned on, the card shows it drawn by its kind.
    func testAnEntryMarkedToAskFirstIsDontUntilTurnedOn() {
        let app = launch(.linked, fresh: true, extra: household)
        for use in [false, true] {
            let task = use ? "Buy a scarf, question the entry, use it" : "Buy a hat, question the entry"
            send(task, in: app)
            let studio = profileButton("Studio", in: app)
            XCTAssert(studio.waitForExistence(timeout: 8))
            let send = app.buttons["question.send"]
            XCTAssert(send.exists && !send.isEnabled, "Send waits for the profile")
            studio.tap()
            XCTAssert(wait(until: send.isEnabled), "and with it chosen, Send is on, and the sheet stays")
            let entry = app.switches["question.entry"].firstMatch
            XCTAssertEqual(entry.value as? String, "0", "the entry is Don't until it's turned on")
            if use { entry.switches.firstMatch.tap() }
            XCTAssertEqual(entry.value as? String, use ? "1" : "0")
            send.tap()
            XCTAssert(wait(until: !send.isHittable), "Send answered it, and the sheet went")
            let card = card(String(task.prefix(12)), in: app)
            XCTAssert(wait(for: card, toSay: use ? "Drew Health · Studio · 12 stayed" : "Studio · 13 stayed", "Completed"), "\(card.label)")
        }
    }

    func testCancellingFromAQuestionCancelsTheTask() {
        let app = launch(.linked, fresh: true, extra: household)
        send("Buy a vase, with a question", in: app)
        let cancel = app.buttons["question.cancel"]
        XCTAssert(cancel.waitForExistence(timeout: 8) && cancel.isHittable, "the question's sheet can cancel its task")
        cancel.tap()
        XCTAssert(wait(until: !cancel.isHittable), "the sheet went with the question")
        XCTAssert(wait(for: card("vase", in: app), toSay: "Cancelled"), "the task's card says it was cancelled")
    }

    /// When the task may need something the vault doesn't hold (milestone 5, item 3), the sheet
    /// says so, and Go On answers it alone in one tap. Asked with the profile, the line shows
    /// and the profile's tap answers both: there's no Go On.
    func testGoOnAnswersAMissingQuestionInOneTap() {
        let app = launch(.linked, fresh: true, extra: household)
        let line = app.staticTexts["This task may need something your vault doesn't hold, like a size."]
        send("Buy a lamp, with a question, missing", in: app)
        let studio = profileButton("Studio", in: app)
        XCTAssert(studio.waitForExistence(timeout: 8) && studio.isHittable && line.exists, "the control: the sheet and its missing line are in front")
        XCTAssertFalse(app.buttons["question.goOn"].exists || app.buttons["question.goOn"].isHittable, "no Go On beside the profiles")
        studio.tap()
        XCTAssert(wait(until: !studio.isHittable), "the profile's tap answered both")
        XCTAssert(wait(for: card("lamp", in: app), toSay: "Studio · 13 stayed", "Completed"), "and the task went on")

        send("Buy wool socks, missing", in: app)
        let goOn = app.buttons["question.goOn"]
        XCTAssert(goOn.waitForExistence(timeout: 8) && goOn.isHittable && line.exists, "Go On is in front, under the line")
        XCTAssertFalse(app.buttons["question.send"].exists, "missing alone has no Send")
        goOn.tap()
        XCTAssert(wait(until: !goOn.isHittable), "one tap answered it, and the sheet went")
        XCTAssert(wait(for: card("wool socks", in: app), toSay: "Home · 13 stayed", "Completed", "Order 1000"), "the task went on")
    }

    /// When the ask and the vault disagreed, the card says the ask was followed; a card without
    /// a conflict doesn't.
    func testTheCardSaysTheAskWasFollowed() {
        let app = launch(.linked, fresh: true, extra: household)
        send("Buy a kettle, conflict", in: app)
        XCTAssert(wait(for: card("kettle", in: app), toSay: "Home · 13 stayed · Followed your ask", "Completed"), "the conflict's card")
        send("Buy a mug", in: app)
        let mug = card("mug", in: app)
        XCTAssert(wait(for: mug, toSay: "Home · 13 stayed", "Completed"), "the control: the other card's line is there")
        XCTAssertFalse(mug.label.contains("Followed your ask"), "\(mug.label)")
    }

    // MARK: - Helpers

    private func profileButton(_ label: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(identifier: "question.profile").matching(NSPredicate(format: "label CONTAINS %@", label)).firstMatch
    }

    private enum Fixture: String {
        case linked
        case unreachable
    }

    private func launch(_ fixture: Fixture, fresh: Bool, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-ThresholdFixture", fixture.rawValue] + (fresh ? ["-ThresholdFixtureFresh"] : []) + extra
        app.launch()
        return app
    }

    private func input(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["task.input"].firstMatch
    }

    private func send(_ task: String, in app: XCUIApplication) {
        let field = input(in: app)
        XCTAssert(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(task)
        let send = app.buttons["task.send"]
        XCTAssert(wait(until: send.isEnabled), "Send is on while the Mac is linked")
        send.tap()
        XCTAssert(wait(until: card(String(task.prefix(12)), in: app).exists), "the task has a card")
        XCTAssert(wait(until: !app.keyboards.firstMatch.exists), "the keyboard goes, so the card shows")
    }

    private func card(_ containing: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "card")
            .matching(NSPredicate(format: "label CONTAINS %@", containing)).firstMatch
    }

    /// The fixture's task holding `field`'s vault value is refused, the alert names the field,
    /// and nothing reaches the Mac: no card ever comes.
    private func refused(holding field: String, says words: String) {
        let app = launch(.linked, fresh: true, extra: ["-ThresholdFixtureTask", field])
        let send = app.buttons["task.send"]
        XCTAssert(wait(until: send.isEnabled), "Send is on while the Mac is linked")
        send.tap()
        let alert = app.alerts["Not Sent"]
        XCTAssert(alert.waitForExistence(timeout: 5), "the phone refuses the task")
        let named = alert.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
        XCTAssert(named.exists, "the refusal names the field")
        alert.buttons["OK"].tap()
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "card").firstMatch.waitForExistence(timeout: 2), "no card: the Mac got nothing")
        XCTAssert(app.staticTexts["No tasks yet"].exists)
    }

    private func wait(for card: XCUIElement, toSay words: String...) -> Bool {
        wait(until: card.exists && words.allSatisfy { card.label.contains($0) })
    }

    private func wait(seconds: Double = 8, until condition: @autoclosure () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return condition()
    }
}
