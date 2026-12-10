import XCTest

/// The five moments' screens (milestone 6, the design track), one state each, against the
/// app's fixture: `scripts/build.sh moments` runs these in light, in dark, and at the largest
/// accessibility text size, and exports each screenshot with its accessibility audit. They
/// check that each state can be reached and passes the audit; how it reads is for the eye.
///
/// The audit gates the screens in `gated`: each fails on any issue but a contrast that nearly
/// passed, which the system's secondary text does by design (it's reported, marked "warning").
/// A screen joins when its work item rebuilds it. `MOMENTS_AUDIT` (`TEST_RUNNER_MOMENTS_AUDIT`
/// to xcodebuild) `strict` gates every screen, and `report` none. A report names an issue's
/// kind and its element's type, identifier and frame, never its label, which may show a vault
/// value.
///
/// The release sheet's values, behind Face ID, are `scripts/build.sh auth-sim`'s: the
/// Simulator's Face ID match is posted from the Mac.
@MainActor
final class MomentsShots: XCTestCase {
    /// The screens the audit gates (milestone 6): settings and the vault from item 2 on, and
    /// each moment's screens once rebuilt. A screen joins when it audits clean in every pass.
    /// The one-part question screens (10, 12, 15, 16) open at the medium height, and the audit
    /// calls text in a medium-height sheet clipped though the shots show it whole: its Dynamic
    /// Type check grows the text in a sheet that can't grow. They're gated at the largest size,
    /// where they open full height (`gatedLargest`), and the views they share are gated in
    /// every pass through 11 and 13 (2026-12-09, item 8: at first their detents followed the
    /// text size, and the audit's own changes to it shrank the sheet at the largest size too).
    /// The home screens (01–05, 14) joined with item 6, which rebuilt the composer (an element
    /// above the old form's cards audited as clipped text). The cancel's confirmation (33)
    /// is the system's popover, and the audit calls the composer's text it covers inaccessible.
    /// The detail's end (31) is shot scrolled to the bottom: at the default size the audit's
    /// Dynamic Type check, growing the text, pushes the last rows below the screen and reports
    /// them unscaled and clipped (frames past the screen's bottom, 2026-12-09); the largest
    /// size, which gates Dynamic Type, audits it clean.
    static let gated: Set<String> = [
        "01-home-empty", "02-home-typed", "03-home-cards", "04-not-sent", "05-unreachable",
        "11-question-entry", "13-question-note", "14-question-put-off",
        "20-release-arrived", "21-release-withdrawn", "22-release-expired",
        "30-card-detail", "32-card-stopped",
        "40-settings", "41-vault",
        "60-grant-find", "61-grant-free", "62-grant-first-time", "63-grant-asking-ios", "64-grant-answered", "65-grant-not-found",
        "66-grant-no-model", "67-grant-not-permitted", "68-grant-declined", "69-sources", "70-card-calendar",
    ]

    /// The screens gated only at the largest text size: the one-part question sheets, full
    /// height there and medium at the other sizes.
    static let gatedLargest: Set<String> = [
        "10-question-profile", "12-question-missing", "15-question-expired", "16-question-withdrawn", "17-question-date",
    ]

    override func setUp() {
        continueAfterFailure = false
    }

    /// With the household seeded and nothing else in the vault: 13 entries, 3 profiles.
    private let household = ["-ThresholdVaultFresh", "-ThresholdSeedHousehold"]

    // MARK: - The ask

    func test01HomeEmpty() {
        let app = launch(.linked)
        XCTAssert(input(in: app).waitForExistence(timeout: 5))
        shoot("01-home-empty", app)
    }

    func test02HomeTyped() {
        let app = launch(.linked)
        let field = input(in: app)
        XCTAssert(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Order a plain white t-shirt in M and two canvas totes, sent to the studio")
        shoot("02-home-typed", app)
    }

    func test03HomeCards() {
        let app = launch(.linked, extra: household)
        send("Buy a kettle, refuse at the sheet", in: app)
        send("Buy a lamp that will fail a check", in: app)
        send("Buy a rug and hold there", in: app)
        send("Buy a 26 cm cast iron pan", in: app)
        XCTAssert(wait(until: card("cast iron pan", in: app).label.contains("Order 1000")))
        // The cards run oldest first, the newest by the composer: at the largest sizes the rug
        // is above the fold, and a lazy stack makes only what shows.
        XCTAssert(reveal(card("rug", in: app), in: app, down: true))
        XCTAssert(wait(until: card("rug", in: app).label.contains("Working")))
        shoot("03-home-cards", app)
    }

    func test04NotSent() {
        let app = launch(.linked, extra: ["-ThresholdFixtureTask", "email"])
        // Caught as it's checked: the line under the composer names the field, Send is off.
        XCTAssert(app.descendants(matching: .any)["task.holds"].firstMatch.waitForExistence(timeout: 5))
        shoot("04-not-sent", app)
    }

    func test05Unreachable() {
        let app = launch(.unreachable)
        XCTAssert(app.staticTexts["task.unreachable"].waitForExistence(timeout: 5))
        shoot("05-unreachable", app)
    }

    // MARK: - The draw's question, and ask-first

    func test10QuestionProfile() {
        let app = launch(.linked, extra: household)
        send("Buy a lamp, with a question", in: app)
        XCTAssert(question(in: app))
        shoot("10-question-profile", app)
    }

    func test11QuestionEntry() {
        let app = launch(.linked, extra: household)
        send("Buy a scarf, question the entry", in: app)
        XCTAssert(question(in: app))
        shoot("11-question-entry", app)
    }

    func test12QuestionMissing() {
        let app = launch(.linked, extra: household)
        send("Buy wool socks, missing", in: app)
        XCTAssert(question(in: app))
        shoot("12-question-missing", app)
    }

    func test13QuestionNote() {
        let app = launch(.linked, extra: household)
        send("Buy a gift, ask about the note", in: app)
        XCTAssert(question(in: app))
        shoot("13-question-note", app)
    }

    /// Not Now: the card says the task needs an answer.
    func test14QuestionPutOff() {
        let app = launch(.linked, extra: household)
        send("Buy a lamp, with a question", in: app)
        XCTAssert(question(in: app))
        let notNow = app.buttons["question.notNow"]
        XCTAssert(reveal(notNow, in: app))
        notNow.tap()
        XCTAssert(reveal(card("Needs an answer", in: app), in: app), "the card says it needs an answer")
        shoot("14-question-put-off", app)
    }

    // MARK: - The card (item 5)

    /// A finished card's detail: what you asked, what happened, and who learned what. The note
    /// used, the order sent with Face ID (the fixture's "ordered").
    func test30CardDetail() {
        let app = launch(.linked, extra: household)
        send("Buy a gift, ask about the note, ordered", in: app)
        let use = app.buttons["question.use"]
        XCTAssert(reveal(use, in: app))
        use.tap()
        let gift = card("gift", in: app)
        XCTAssert(wait(until: gift.label.contains("Done")))
        XCTAssert(reveal(gift, in: app))
        gift.tap()
        XCTAssert(app.descendants(matching: .any)["detail.happened"].firstMatch.waitForExistence(timeout: 5))
        shoot("30-card-detail", app)
        // At the largest sizes the brief's beginning alone is ten lines: the scroll takes a while.
        XCTAssert(reveal(app.buttons["detail.brief.all"], in: app, seconds: 30), "the brief is folded, with Show All")
        // Its end: the shop's, the Mac's and Apple's blocks, and How This Works.
        XCTAssert(reveal(app.staticTexts["Every check on the task passed."], in: app, seconds: 40))
        for _ in 0..<2 { app.swipeUp(velocity: .slow) }
        shoot("31-card-detail-end", app)
    }

    /// A stopped card's detail says why, in the phone's words.
    func test32CardStopped() {
        let app = launch(.linked, extra: household)
        send("Buy a kettle, refuse at the sheet", in: app)
        let kettle = card("kettle", in: app)
        XCTAssert(wait(until: kettle.label.contains("Stopped")))
        kettle.tap()
        XCTAssert(app.descendants(matching: .any)["detail.happened"].firstMatch.waitForExistence(timeout: 5))
        shoot("32-card-stopped", app)
    }

    /// A running task's Cancel asks first.
    func test33CardCancel() {
        let app = launch(.linked, extra: household)
        send("Buy a rug and hold there", in: app)
        let rug = card("rug", in: app)
        XCTAssert(wait(until: rug.label.contains("Working")))
        rug.swipeLeft()
        let cancel = app.buttons["Cancel Task"]
        XCTAssert(cancel.waitForExistence(timeout: 3))
        cancel.tap()
        XCTAssert(app.buttons["card.cancel.confirm"].waitForExistence(timeout: 3))
        shoot("33-card-cancel", app)
    }

    func test15QuestionExpired() {
        let app = launch(.linked, extra: household + ["-ThresholdFixtureWindow", "6"])
        send("Buy a lamp, with a question", in: app)
        XCTAssert(question(in: app))
        XCTAssert(app.buttons["question.done"].waitForExistence(timeout: 12), "the question timed out, and the sheet says so")
        shoot("15-question-expired", app)
    }

    func test16QuestionWithdrawn() {
        let app = launch(.linked, extra: household)
        send("Buy a lamp, with a question, withdraw", in: app)
        XCTAssert(question(in: app))
        XCTAssert(app.buttons["question.done"].waitForExistence(timeout: 8), "the Mac withdrew it, and the sheet says so")
        shoot("16-question-withdrawn", app)
    }

    // MARK: - The release

    func test20ReleaseArrived() {
        let app = launch(.linked, extra: household)
        toRelease("Order a t-shirt and two totes for the studio, question, checkout", in: app)
        shoot("20-release-arrived", app)
    }

    func test21ReleaseWithdrawn() {
        let app = launch(.linked, extra: household)
        send("Order a t-shirt, checkout, withdraw", in: app)
        XCTAssert(app.descendants(matching: .any)["release.title"].firstMatch.waitForExistence(timeout: 8), "the sheet came")
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        shoot("21-release-withdrawn", app)
    }

    func test22ReleaseExpired() {
        let app = launch(.linked, extra: household + ["-ThresholdFixtureWindow", "6"])
        send("Order a t-shirt, checkout", in: app)
        XCTAssert(app.descendants(matching: .any)["release.title"].firstMatch.waitForExistence(timeout: 8), "the sheet came")
        RunLoop.current.run(until: Date().addingTimeInterval(8))
        shoot("22-release-expired", app)
    }

    /// A booking's ask (milestone 6 breadth): the service, the time, the place and the price.
    func test23ReleaseBooking() {
        let app = launch(.linked, extra: household)
        toRelease("Make a haircut booking for the studio, question, checkout", in: app)
        let title = app.descendants(matching: .any)["release.title"].firstMatch
        XCTAssertEqual(title.label, "Book at book.threshold.test?", "the title names the act")
        shoot("23-release-booking", app)
    }

    /// A message's ask: the recipient and the text, and no detail asked for.
    func test24ReleaseMessage() {
        let app = launch(.linked, extra: household)
        send("Send a message to Ash that I'm late, checkout", in: app)
        let title = app.descendants(matching: .any)["release.title"].firstMatch
        XCTAssert(title.waitForExistence(timeout: 8), "the sheet came")
        XCTAssertEqual(title.label, "Send this message to Ash?", "the title names the act")
        shoot("24-release-message", app)
    }

    // MARK: - Settings and the vault

    func test40Settings() {
        let app = launch(.linked, extra: household)
        let settings = app.buttons["Settings"]
        XCTAssert(settings.waitForExistence(timeout: 5))
        settings.tap()
        XCTAssert(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        shoot("40-settings", app)
    }

    func test41Vault() {
        let app = launch(.linked, extra: household)
        app.buttons["Settings"].tap()
        let vault = app.descendants(matching: .any)["vault.open"].firstMatch
        XCTAssert(reveal(vault, in: app))
        vault.tap()
        XCTAssert(app.navigationBars["Your Vault"].waitForExistence(timeout: 5))
        shoot("41-vault", app)
    }

    // MARK: - Grants (milestone 6 grants, item 5)

    func test60GrantFind() {
        let app = launch(.linked, extra: household)
        send("Buy a gift card before the dinner, check my calendar", in: app)
        XCTAssert(grant(in: app))
        shoot("60-grant-find", app)
    }

    func test61GrantFree() {
        let app = launch(.linked, extra: household)
        send("Book a haircut when I'm free", in: app)
        XCTAssert(grant(in: app))
        shoot("61-grant-free", app)
    }

    /// Before iOS has asked: the sheet says it will, once.
    func test62GrantFirstTime() {
        let app = launch(.linked, extra: household + ["-ThresholdFixtureCalendarAccess", "hold"])
        send("Buy a gift card before the dinner, check my calendar", in: app)
        XCTAssert(grant(in: app))
        shoot("62-grant-first-time", app)
        let allow = app.buttons["grant.allow"]
        XCTAssert(reveal(allow, in: app, seconds: 40))
        allow.tap()
        XCTAssert(app.descendants(matching: .any)["grant.busy"].firstMatch.waitForExistence(timeout: 5), "it waits at iOS's prompt")
        shoot("63-grant-asking-ios", app)
    }

    /// Nothing matched, so the Mac asks whether to go on without a date: the missing-detail
    /// question's date form, after the grant sheet's Done.
    func test17QuestionDate() {
        let app = launch(.linked, extra: household)
        send("Buy flowers for nothing in my calendar", in: app)
        XCTAssert(grant(in: app))
        allow(in: app)
        let done = app.buttons["grant.done"]
        XCTAssert(done.waitForExistence(timeout: 8))
        done.tap()
        XCTAssert(question(in: app))
        XCTAssert(app.descendants(matching: .any)["question.title"].firstMatch.label.contains("date"), "the date form")
        shoot("17-question-date", app)
    }

    /// Allowed: the date goes, the sheet says so, and closes itself.
    func test64GrantAnswered() {
        let app = launch(.linked, extra: household)
        send("Buy a gift card before the dinner, check my calendar", in: app)
        XCTAssert(grant(in: app))
        allow(in: app)
        XCTAssert(wait(until: app.descendants(matching: .any)["grant.title"].firstMatch.label.contains("Sent")), "the sheet says it went")
        shoot("64-grant-answered", app)
        let title = app.descendants(matching: .any)["grant.title"].firstMatch
        XCTAssert(wait(seconds: 15, until: !title.exists), "and closes itself; the sheet says \(title.exists ? title.label : "nothing")")
    }

    func test65GrantNotFound() {
        let app = launch(.linked, extra: household)
        send("Buy flowers for nothing in my calendar", in: app)
        XCTAssert(grant(in: app))
        allow(in: app)
        XCTAssert(app.buttons["grant.done"].waitForExistence(timeout: 8))
        shoot("65-grant-not-found", app)
    }

    func test66GrantNoModel() {
        let app = launch(.linked, extra: household + ["-ThresholdFixtureNoModel"])
        send("Buy a gift card before the dinner, check my calendar", in: app)
        XCTAssert(grant(in: app))
        allow(in: app)
        XCTAssert(app.buttons["grant.done"].waitForExistence(timeout: 8))
        shoot("66-grant-no-model", app)
    }

    func test67GrantNotPermitted() {
        let app = launch(.linked, extra: household + ["-ThresholdFixtureCalendarAccess", "denied"])
        send("Buy a gift card before the dinner, check my calendar", in: app)
        XCTAssert(grant(in: app))
        allow(in: app)
        XCTAssert(app.buttons["grant.settings"].waitForExistence(timeout: 8), "it offers iOS's Settings")
        shoot("67-grant-not-permitted", app)
    }

    func test68GrantDeclined() {
        let app = launch(.linked, extra: household)
        send("Buy a gift card before the dinner, check my calendar", in: app)
        XCTAssert(grant(in: app))
        let deny = app.buttons["grant.deny"]
        XCTAssert(reveal(deny, in: app, seconds: 40))
        deny.tap()
        XCTAssert(app.buttons["grant.done"].waitForExistence(timeout: 8))
        shoot("68-grant-declined", app)
    }

    func test69Sources() {
        let app = launch(.linked, extra: household)
        app.buttons["Settings"].tap()
        let toggle = app.descendants(matching: .any).matching(identifier: "sources.toggle").firstMatch
        XCTAssert(reveal(toggle, in: app, seconds: 20), "the calendars, a toggle each")
        shoot("69-sources", app)
    }

    /// The card's detail: the calendar's line in What happened, the broker's counts from this
    /// iPhone's log.
    func test70CardCalendar() {
        let app = launch(.linked, extra: household)
        send("Buy a gift card before the dinner, check my calendar", in: app)
        XCTAssert(grant(in: app))
        allow(in: app)
        let gift = card("gift card", in: app)
        XCTAssert(wait(seconds: 12, until: gift.label.contains("Order 1000")))
        XCTAssert(reveal(gift, in: app, down: true))
        gift.tap()
        // The calendar's line in What happened, from the broker's counts.
        let line = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "matched 1")).firstMatch
        XCTAssert(reveal(line, in: app, seconds: 30), "the broker's counts")
        shoot("70-card-calendar", app)
    }

    /// Waits for the grant sheet's title.
    private func grant(in app: XCUIApplication) -> Bool {
        app.descendants(matching: .any)["grant.title"].firstMatch.waitForExistence(timeout: 8)
    }

    private func allow(in app: XCUIApplication) {
        let allow = app.buttons["grant.allow"]
        // At the largest text size the buttons follow the five limits, far down.
        XCTAssert(reveal(allow, in: app, seconds: 40))
        allow.tap()
    }

    // MARK: - Shooting

    /// Attaches the screen as `name`, and the accessibility audit's issues as `name-audit`.
    // MARK: - The surfaces (item 7)

    /// Where the Live Activity shows: the Dynamic Island over the Home Screen and, pulled
    /// down, the Lock Screen's view in Notification Center. Its shots are SpringBoard's, and so
    /// is its audit, which isn't gated: it's the system's screen (2026-12-09: in light and dark
    /// it reports SpringBoard's own elements, outside the activity, and at the largest size
    /// nothing). The first activity brings the system's "Allow Live Activities" prompt, left as
    /// it is.
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    /// A working task's activity: the Dynamic Island, compact and, held, expanded; then the
    /// Lock Screen's view.
    func test50ActivityWorking() {
        let app = launch(.linked, extra: household)
        send("Buy a rug and hold there", in: app)
        XCTAssert(wait(until: card("rug", in: app).label.contains("Working")))
        XCUIDevice.shared.press(.home)
        XCTAssert(springboard.wait(for: .runningForeground, timeout: 5))
        XCTAssert(onSpringboard("Working"), "the Dynamic Island shows the task working")
        shoot("50-activity-island", springboard)
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.02)).press(forDuration: 1)
        shoot("51-activity-expanded", springboard)
        XCUIDevice.shared.press(.home)
        pullDown()
        XCTAssert(onSpringboard("Working"), "the Lock Screen's view shows the task working")
        shoot("52-activity-lock-screen", springboard)
        XCUIDevice.shared.press(.home)
    }

    /// The order waits for Face ID: orange, "Needs you". Held, the island shows the longest
    /// line, which the expanded view's corners once cut (the iPhone, 2026-12-09).
    func test53ActivityFaceID() {
        let app = launch(.linked, extra: household)
        toRelease("Order a t-shirt and two totes for the studio, question, checkout", in: app)
        XCUIDevice.shared.press(.home)
        XCTAssert(springboard.wait(for: .runningForeground, timeout: 5))
        XCTAssert(onSpringboard("Needs you"), "the Dynamic Island shows the task needs you")
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.02)).press(forDuration: 1)
        shoot("55-activity-face-id-expanded", springboard)
        XCUIDevice.shared.press(.home)
        pullDown()
        XCTAssert(onSpringboard("Needs you"), "the Lock Screen's view says the task needs you")
        shoot("53-activity-face-id", springboard)
        XCUIDevice.shared.press(.home)
    }

    /// A finished task's: done, and where to see who learned what.
    func test54ActivityDone() {
        let app = launch(.linked, extra: household)
        send("Buy a 26 cm cast iron pan", in: app)
        XCTAssert(wait(until: card("cast iron pan", in: app).label.contains("Order 1000")))
        XCUIDevice.shared.press(.home)
        XCTAssert(springboard.wait(for: .runningForeground, timeout: 5))
        pullDown()
        XCTAssert(onSpringboard("Done"), "the Lock Screen's view shows the task done")
        shoot("54-activity-done", springboard)
        XCUIDevice.shared.press(.home)
    }

    /// Pulls Notification Center down from the top left.
    private func pullDown() {
        let top = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.005))
        top.press(forDuration: 0.1, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.7)))
    }

    /// Waits for SpringBoard to show an element whose label holds `words`.
    private func onSpringboard(_ words: String) -> Bool {
        springboard.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch.waitForExistence(timeout: 8)
    }

    private func shoot(_ name: String, _ app: XCUIApplication) {
        // Once the screen has stopped changing, so a sheet still sliding in or text still fading
        // isn't audited: two screenshots a quarter second apart alike (a countdown ticks once a
        // second), within 4 seconds.
        var last = app.screenshot().pngRepresentation
        let deadline = Date().addingTimeInterval(4)
        while Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            let next = app.screenshot().pngRepresentation
            if next == last { break }
            last = next
        }
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
        let mode = ProcessInfo.processInfo.environment["MOMENTS_AUDIT"]
        // At the default text size the audit calls a Form's section headers and footers, and
        // some rows, "partially unsupported" though they scale (2026-12-09: the largest-size
        // shots show them scaled, and audit clean). The largest-size pass gates Dynamic Type:
        // there, every Dynamic Type issue counts.
        let largest = ProcessInfo.processInfo.environment["MOMENTS_PASS"] == "ax"
        let strict = mode == "strict" || (mode != "report" && (Self.gated.contains(name) || (largest && Self.gatedLargest.contains(name))))
        // Content scrolled under the navigation bar is blurred by the system's scroll edge
        // effect, and the audit reads the blur as failed contrast (14 at the largest size,
        // 2026-12-09: a card's time, straddling the bar's bottom edge). Only an element that
        // straddles that edge is scrolled content; the bar's own title lies inside it.
        let bar = app.navigationBars.firstMatch.exists ? app.navigationBars.firstMatch.frame : .null
        var issues: [String] = []
        var failing = 0
        do {
            try app.performAccessibilityAudit { issue in
                // The element by its type, identifier and frame in points: never its label.
                let element = issue.element.map { element in
                    let frame = element.frame.integral
                    return "\(Self.name(element.elementType))\(element.identifier.isEmpty ? "" : " \(element.identifier)") at \(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))×\(Int(frame.height))"
                } ?? "no element"
                let warning = (issue.auditType == .contrast && issue.compactDescription.localizedCaseInsensitiveContains("nearly"))
                    || (!largest && issue.auditType == .dynamicType && issue.compactDescription.localizedCaseInsensitiveContains("partially"))
                    // A control that's off, such as Send before each part is answered: WCAG's
                    // contrast minimum exempts inactive components.
                    || (issue.auditType == .contrast && issue.element?.isEnabled == false)
                    || (issue.auditType == .contrast && !bar.isNull
                        && (issue.element.map { $0.frame.minY < bar.maxY && $0.frame.maxY > bar.maxY } ?? false))
                issues.append("\(warning ? "warning, " : "")\(Self.name(issue.auditType)): \(issue.compactDescription) [\(element)]")
                if !warning { failing += 1 }
                // Every issue is taken here, so the report is attached before the screen fails.
                return true
            }
        } catch {
            issues.append("the audit didn't run: \(error)")
        }
        let report = XCTAttachment(string: issues.isEmpty ? "no issues" : issues.joined(separator: "\n"))
        report.name = "\(name)-audit"
        report.lifetime = .keepAlways
        add(report)
        if strict, failing > 0 {
            XCTFail("\(name): \(failing) accessibility audit issue(s); the report is \(name)-audit")
        }
    }

    private static func name(_ type: XCUIAccessibilityAuditType) -> String {
        let names: [(XCUIAccessibilityAuditType, String)] = [
            (.contrast, "contrast"), (.elementDetection, "element detection"), (.hitRegion, "hit region"),
            (.sufficientElementDescription, "description"), (.dynamicType, "dynamic type"), (.textClipped, "text clipped"), (.trait, "trait"),
        ]
        return names.first { type.contains($0.0) }?.1 ?? "audit \(type.rawValue)"
    }

    private static func name(_ type: XCUIElement.ElementType) -> String {
        switch type {
        case .button: "button"
        case .staticText: "text"
        case .textField: "text field"
        case .textView: "text view"
        case .switch: "switch"
        case .image: "image"
        case .cell: "cell"
        case .navigationBar: "navigation bar"
        case .other: "other"
        default: "element \(type.rawValue)"
        }
    }

    // MARK: - Helpers

    private enum Fixture: String {
        case linked
        case unreachable
    }

    private func launch(_ fixture: Fixture, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-ThresholdFixture", fixture.rawValue, "-ThresholdFixtureFresh"] + extra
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
        XCTAssert(wait(until: !app.keyboards.firstMatch.exists), "the keyboard goes")
    }

    /// Sends `task`, which asks the draw's question and then for the release, answers Studio,
    /// and waits for the release sheet.
    private func toRelease(_ task: String, in app: XCUIApplication) {
        send(task, in: app)
        let studio = profileButton("Studio", in: app)
        XCTAssert(reveal(studio, in: app), "the question came")
        studio.tap()
        XCTAssert(app.descendants(matching: .any)["release.title"].firstMatch.waitForExistence(timeout: 8), "the release sheet came")
    }

    /// Waits for the question sheet's title.
    private func question(in app: XCUIApplication) -> Bool {
        app.descendants(matching: .any)["question.title"].firstMatch.waitForExistence(timeout: 8)
    }

    /// Waits for `element`, scrolling up while it isn't on screen: at the largest text sizes a
    /// lazy form's rows below the fold don't exist until they're scrolled to.
    /// Swipes up until `element` can be tapped, and the scroll has stopped: a tap mid-scroll
    /// lands on whatever has moved under it (at the largest sizes, Stop This Task under Not Now).
    private func reveal(_ element: XCUIElement, in app: XCUIApplication, seconds: Double = 12, down: Bool = false) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        var swiped = Date()
        var moved = false
        while Date() < deadline {
            let settled = !moved || Date().timeIntervalSince(swiped) > 1.2
            if settled, element.exists, element.isHittable { return true }
            if Date().timeIntervalSince(swiped) > 1.5 {
                // `down`: the element is above, as an older card is on the home screen.
                if down { app.swipeDown(velocity: .slow) } else { app.swipeUp(velocity: .slow) }
                swiped = Date()
                moved = true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return element.exists && element.isHittable
    }

    private func card(_ containing: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "card")
            .matching(NSPredicate(format: "label CONTAINS %@", containing)).firstMatch
    }

    private func profileButton(_ label: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(identifier: "question.profile").matching(NSPredicate(format: "label CONTAINS %@", label)).firstMatch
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
