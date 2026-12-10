import XCTest

/// The vault's editor (milestone 5, item 1), each test from a vault emptied at launch
/// (`-ThresholdVaultFresh`), so it holds the synthetic profile alone, or with the synthetic
/// household (`-ThresholdSeedHousehold`).
///
/// No test types a vault value: XCTest logs what it types. The fixture puts one in the input
/// (`-ThresholdFixtureEntry`, `-ThresholdFixtureTask`). Each negative check has a positive
/// control beside it, on a screen where the control can show.
@MainActor
final class VaultUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testAnEntryIsWrittenKeptAcrossARelaunchAndRemoved() {
        var app = launch()
        openVault(app)
        element("entry.add", in: app).tap()
        let text = element("entry.text", in: app)
        XCTAssert(text.waitForExistence(timeout: 5))
        text.tap()
        text.typeText("My trousers are W30 L32.")
        app.switches["entry.sensitive"].switches.firstMatch.tap()
        element("entry.profile", in: app).tap()
        let home = app.buttons["Home"]
        XCTAssert(home.waitForExistence(timeout: 3), "the profile picker lists the default profile")
        home.tap()
        app.buttons["entry.save"].tap()
        XCTAssert(entryRow("W30", in: app).waitForExistence(timeout: 5), "the entry is listed")
        app.terminate()

        app = launch(freshVault: false)
        openVault(app)
        let row = entryRow("W30", in: app)
        XCTAssert(row.waitForExistence(timeout: 5), "the entry outlives a relaunch")
        XCTAssert(row.label.contains("Asks first") && row.label.contains("Home"), "with its toggle and its profile: \(row.label)")
        row.tap()
        XCTAssertEqual(app.switches["entry.sensitive"].value as? String, "1", "the toggle is still on")
        app.navigationBars.buttons.firstMatch.tap()

        XCTAssert(row.waitForExistence(timeout: 3))
        row.swipeLeft()
        app.buttons["Delete"].tap()
        XCTAssert(wait(until: !row.exists), "the entry is removed")
    }

    func testAnEntryHoldingAProfilesValueIsRefused() {
        let app = launch(extra: ["-ThresholdSeedHousehold", "-ThresholdFixtureEntry", "studio:address-level2"])
        openVault(app)
        // Below the household's 13 entries.
        scrolledTo("entry.add", in: app).tap()
        let check = element("entry.check", in: app)
        XCTAssert(check.waitForExistence(timeout: 5), "the check refuses the text the fixture put in")
        XCTAssert(check.label.contains("Studio's city"), "naming the profile and the field: \(check.label)")
        let save = app.buttons["entry.save"]
        XCTAssertFalse(save.isEnabled, "Save is off while the check refuses")

        // A particular's shape, with no profile's value in it, in a new entry: the fixture's
        // text goes only into the first.
        app.navigationBars.buttons.firstMatch.tap()
        scrolledTo("entry.add", in: app).tap()
        let text = element("entry.text", in: app)
        XCTAssert(text.waitForExistence(timeout: 5))
        text.tap()
        text.typeText("Call me on 123 456 789")
        XCTAssert(check.waitForExistence(timeout: 3) && check.label.contains("long number"), "a long number is refused: \(check.label)")
        XCTAssertFalse(save.isEnabled)

        // The control, in the same form, new again: ordinary text passes, and Save is on.
        app.navigationBars.buttons.firstMatch.tap()
        scrolledTo("entry.add", in: app).tap()
        XCTAssert(text.waitForExistence(timeout: 5))
        text.tap()
        text.typeText("No polyester for me.")
        XCTAssert(save.waitForExistence(timeout: 3))
        XCTAssertFalse(check.exists, "the check passes ordinary text")
        XCTAssert(save.isHittable && save.isEnabled, "and Save is on")
    }

    func testALabelAnotherProfileHasIsRefused() {
        let app = launch()
        openVault(app)
        element("profile.add", in: app).tap()
        let label = element("profile.label", in: app)
        XCTAssert(label.waitForExistence(timeout: 5))
        label.tap()
        label.typeText("home")
        let check = element("profile.check", in: app)
        XCTAssert(check.waitForExistence(timeout: 3) && check.label.contains("Another profile has this label"), "the default's label, in another case, is refused")
        let save = app.buttons["profile.save"]
        XCTAssertFalse(save.isEnabled)

        clear(label)
        label.typeText("Cabin")
        XCTAssert(wait(until: !check.exists), "a new label passes")
        XCTAssert(save.isHittable && save.isEnabled)
        save.tap()
        XCTAssert(profileRow("Cabin", in: app).waitForExistence(timeout: 5), "the new profile is listed")
    }

    func testANewProfilesFieldIsSetAndOnlyTheDefaultCantBeRemoved() {
        let app = launch()
        openVault(app)
        element("profile.add", in: app).tap()
        let label = element("profile.label", in: app)
        XCTAssert(label.waitForExistence(timeout: 5))
        label.tap()
        label.typeText("Cabin")
        // The form is lazy: a row below the fold isn't there until it's scrolled to.
        let postal = scrolledTo("field.postal-code", in: app)
        postal.tap()
        let input = element("field.input", in: app)
        XCTAssert(input.waitForExistence(timeout: 3))
        input.tap()
        input.typeText("94110")
        app.buttons["field.done"].tap()
        XCTAssert(scrolledTo("field.postal-code", in: app).label.contains("Changed"), "the row says the field changed, not its value: \(postal.label)")
        app.buttons["profile.save"].tap()

        let cabin = profileRow("Cabin", in: app)
        XCTAssert(cabin.waitForExistence(timeout: 5) && cabin.label.contains("1 field set"), "the profile holds one field: \(cabin.label)")
        cabin.tap()
        XCTAssert(element("profile.label", in: app).waitForExistence(timeout: 5))
        XCTAssert(scrolledTo("field.postal-code", in: app).label.contains("Set"), "the postal code says Set")
        XCTAssert(scrolledTo("field.street-address", in: app).label.contains("Not set"), "and a field never written says Not set")
        // The control: a profile the person made can be removed.
        let remove = scrolledTo("profile.remove", in: app)
        XCTAssert(remove.isHittable, "a written profile has Remove")
        remove.tap()
        app.buttons["Remove"].tap()
        XCTAssert(wait(until: !cabin.exists), "and it's gone")

        // The default: at the foot of its form, where Remove would be, there's none.
        profileRow("Home", in: app).tap()
        let show = scrolledTo("Show Values", in: app)
        XCTAssert(show.isHittable, "the form's foot is on screen")
        XCTAssertFalse(element("profile.remove", in: app).exists, "the default profile has no Remove")
    }

    /// The task check runs on the vault's digest: a task holding the Studio profile's city is
    /// refused once the household is seeded. The control: without it, the same task is sent.
    func testATaskHoldingAnotherProfilesValueIsRefused() {
        var app = launch(.linked, extra: ["-ThresholdFixtureFresh", "-ThresholdFixtureTask", "studio:address-level2"])
        let send = app.buttons["task.send"]
        XCTAssert(wait(until: send.isEnabled), "Send is on while the Mac is linked")
        send.tap()
        XCTAssert(app.descendants(matching: .any).matching(identifier: "card").firstMatch.waitForExistence(timeout: 5),
                  "the control: with no Studio profile, the task is sent")
        app.terminate()

        app = launch(.linked, extra: ["-ThresholdFixtureFresh", "-ThresholdSeedHousehold", "-ThresholdFixtureTask", "studio:address-level2"])
        // Caught as it's checked: the composer names the field, and Send is off.
        let holds = app.descendants(matching: .any)["task.holds"].firstMatch
        XCTAssert(holds.waitForExistence(timeout: 5), "with it, the phone catches the task")
        XCTAssert(holds.label.contains("This has your town in it"))
        XCTAssertFalse(app.buttons["task.send"].isEnabled, "Send is off")
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "card").firstMatch.waitForExistence(timeout: 2), "no card: the Mac got nothing")
    }

    // MARK: - Helpers

    private enum Fixture: String {
        case linked
        case unreachable
    }

    private func launch(_ fixture: Fixture = .unreachable, freshVault: Bool = true, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-ThresholdFixture", fixture.rawValue] + (freshVault ? ["-ThresholdVaultFresh"] : []) + extra
        app.launch()
        return app
    }

    private func openVault(_ app: XCUIApplication) {
        let settings = app.buttons["Settings"]
        XCTAssert(settings.waitForExistence(timeout: 5))
        settings.tap()
        let vault = element("vault.open", in: app)
        XCTAssert(vault.waitForExistence(timeout: 5))
        vault.tap()
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func entryRow(_ containing: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "entry.row")
            .matching(NSPredicate(format: "label CONTAINS %@", containing)).firstMatch
    }

    private func profileRow(_ containing: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "profile.row")
            .matching(NSPredicate(format: "label CONTAINS %@", containing)).firstMatch
    }

    /// Scrolls the list or form until `identifier` is wholly on screen: down it first, then back
    /// up. The keyboard goes first, with Return, which ends a one-line field's editing: left up,
    /// it covers the form's foot, where a swipe up starts on its keys and scrolls nothing
    /// (iPhone 17e), and where a row under it still counts as hittable (iPhone 18 Pro Max). The
    /// list is swiped, not the app, and slowly, so a fling never carries the row past the screen.
    private func scrolledTo(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        let keyboard = app.keyboards.firstMatch
        if keyboard.exists {
            app.typeText("\n")
            XCTAssert(wait(until: !keyboard.exists), "Return put the keyboard away")
        }
        let found = element(identifier, in: app)
        let list = app.collectionViews.firstMatch
        // Hittable alone isn't enough: a row with only a sliver on screen counts as hittable.
        let onScreen = { found.exists && found.isHittable && app.frame.contains(found.frame) }
        for _ in 0..<12 {
            if onScreen() { return found }
            list.swipeUp(velocity: .slow)
        }
        for _ in 0..<24 {
            if onScreen() { return found }
            list.swipeDown(velocity: .slow)
        }
        return found
    }

    /// Empties a text field by deleting what's in it: its text is never typed or read here.
    private func clear(_ field: XCUIElement) {
        field.tap()
        let count = (field.value as? String)?.count ?? 0
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: count + 2))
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
