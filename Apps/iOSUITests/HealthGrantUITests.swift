import XCTest

/// The standing Health grant on the phone (milestone 8, C4): given once in Settings, under
/// Sources, on its own sheet; a use runs with no sheet and says what it read on the task's card;
/// stopped, a use reads nothing. The journal is the demo's, scripted, so no test needs iOS's
/// Health prompt (`JournalSeedTests` has it). Each negative check has its positive control.
@MainActor
final class HealthGrantUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testTheGrantIsGivenOnItsSheetAndStoppedInSources() {
        let app = launch()
        openSources(app)
        let row = element("sources.health", in: app)
        XCTAssert(reveal(row, in: app), "Sources lists the headache journal")
        XCTAssert(row.label.contains("Off"), "off until given: \(row.label)")
        element("sources.health.use", in: app).tap()
        let allow = app.buttons["health.allow"]
        XCTAssert(allow.waitForExistence(timeout: 5), "the grant's sheet")
        XCTAssert(app.staticTexts["Let Threshold use your headache journal?"].exists)
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "grant.row").count, 5, "its five limits, each with its badge")
        allow.tap()
        XCTAssert(wait(until: !allow.exists), "the sheet closes once it's given")
        XCTAssert(wait(until: row.label.contains("On since")), "on: \(row.label)")
        element("sources.health.stop", in: app).tap()
        // iOS 27's dialog nests its button in another with the same identifier: the first.
        let confirm = app.buttons.matching(identifier: "sources.health.confirmStop").firstMatch
        XCTAssert(confirm.waitForExistence(timeout: 5), "stopping asks first")
        confirm.tap()
        // The dialog leaves the list a little higher, and a Form's rows below the fold aren't
        // in the tree: the row is found again.
        let stopped = element("sources.health", in: app)
        XCTAssert(wait(until: !confirm.exists) && reveal(stopped, in: app), "the row, after the dialog")
        XCTAssert(wait(until: stopped.label.contains("Off")), "stopped: \(stopped.label)")
        XCTAssert(reveal(element("sources.health.use", in: app), in: app), "and it can be given again")
    }

    func testAUseRunsWithNoSheetAndTheCardSaysWhatItRead() {
        let app = launch(extra: ["-ThresholdFixtureHealth"])
        send("Book a headache appointment", in: app)
        let card = card("headache", in: app)
        XCTAssert(wait(seconds: 15, until: card.exists && card.label.contains("Done")), "the task completes: \(card.label)")
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "grant.row").firstMatch.exists, "no grant sheet: the grant stands")
        XCTAssert(detail(of: card, in: app, says: "Your headache journal: this iPhone read the start times of 19 headaches",
                         "gave your Mac one range of hours to avoid, not the headaches"))
    }

    func testStoppedAUseReadsNothing() {
        let app = launch()
        send("Book a headache appointment", in: app)
        let card = card("headache", in: app)
        XCTAssert(wait(seconds: 15, until: card.exists && card.label.contains("Done")), "the task completes: \(card.label)")
        XCTAssert(detail(of: card, in: app, says: "Your headache journal isn't on for Threshold, so nothing was read.",
                         absent: "read the start times"), "the control: the same task with the grant on reads 19")
    }

    // MARK: - Helpers

    private func launch(extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-ThresholdFixture", "linked", "-ThresholdFixtureFresh"] + extra
        app.launch()
        return app
    }

    private func openSources(_ app: XCUIApplication) {
        let settings = app.buttons["Settings"]
        XCTAssert(settings.waitForExistence(timeout: 5))
        settings.tap()
        XCTAssert(app.navigationBars["Settings"].waitForExistence(timeout: 5))
    }

    private func send(_ task: String, in app: XCUIApplication) {
        let field = app.descendants(matching: .any)["task.input"].firstMatch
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
        app.descendants(matching: .any).matching(identifier: "card").matching(NSPredicate(format: "label CONTAINS %@", containing)).firstMatch
    }

    private func detail(of card: XCUIElement, in app: XCUIApplication, says lines: String..., absent: String? = nil) -> Bool {
        card.tap()
        let said = { (words: String) in app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch }
        let found = app.descendants(matching: .any)["detail.happened"].waitForExistence(timeout: 5)
            && lines.allSatisfy { said($0).waitForExistence(timeout: 3) || reveal(said($0), in: app) }
        let clean = absent.map { !said($0).exists } ?? true
        app.navigationBars.buttons.firstMatch.tap()
        _ = wait(until: card.isHittable)
        return found && clean
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func reveal(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
        for _ in 0..<4 where !element.exists {
            app.swipeUp(velocity: .slow)
            RunLoop.current.run(until: Date().addingTimeInterval(1))
        }
        return element.exists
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

/// The seed (milestone 8, C4): writes the demo journal into the Simulator's Health under
/// Threshold's own source, through iOS 27's Health sheet (P2: Select All, Continue, then how much
/// of the past to share). The harness reads the seed's line, counts only, from the app's
/// container (`scripts/build.sh journal-seed`).
@MainActor
final class JournalSeedTests: XCTestCase {
    func testSeedsTheDemoJournal() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ThresholdSeedJournal"]
        app.launch()
        let service = XCUIApplication(bundleIdentifier: "com.apple.HealthPrivacyService")
        let selectAll = service.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Select All'")).firstMatch
        if selectAll.waitForExistence(timeout: 20) {
            selectAll.tap()
            let next = service.buttons["UIA.Health.Allow.Button"]
            var tries = 0
            while !(next.exists && next.isHittable), tries < 4 {
                service.swipeUp()
                tries += 1
            }
            XCTAssert(next.exists && next.isHittable, "the Health sheet's Continue")
            next.tap()
            // Own samples are never limited by how much of the past is shared (P2).
            let past = service.staticTexts["Past 30 Days and Future Data"]
            if past.waitForExistence(timeout: 10) {
                past.tap()
                let allow = service.buttons["Allow"]
                let enabled = expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: allow)
                XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 10), .completed, "the second page's Allow")
                allow.tap()
            }
        }
        // The seed writes and reads back in a few seconds; the harness waits for its line.
        RunLoop.current.run(until: Date().addingTimeInterval(8))
    }
}
