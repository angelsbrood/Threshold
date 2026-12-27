import Vision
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
    /// size, which gates Dynamic Type, audits it clean. What was kept apart (87) is shot
    /// scrolled to that section, so the audit reads the rows the screen's top and bottom edges
    /// cut, blurred under the bar, as failed contrast and clipped text (2026-12-12); the test's
    /// own checks still gate it. Sources with the Health grant on (91) is the same, at the foot
    /// of Settings (2026-12-15). Three more left with milestone 9's C2, whose words from the
    /// facts run longer: the visit's content (29-release-visit-content, scrolled to the note and
    /// summary, in every pass, even scrolled to the sheet's end), and the clinic's and the
    /// cinema's cards (36, 95, scrolled to a line of what happened, at the largest size). The
    /// audit reported Dynamic Type unsupported and text clipped with no element, as it does on
    /// 31, 35, 87 and 91; their tests' own checks still gate them, and the screens they scroll
    /// from (29-release-visit, 30) stay gated.
    static let gated: Set<String> = [
        "01-home-empty", "02-home-typed", "03-home-cards", "04-not-sent", "05-unreachable",
        "11-question-entry", "13-question-note", "14-question-put-off", "18-question-times",
        "20-release-arrived", "21-release-withdrawn", "22-release-expired",
        "30-card-detail", "32-card-stopped",
        "40-settings", "41-vault",
        "60-grant-find", "61-grant-free", "61-grant-free-length", "61-grant-free-none", "61-grant-free-declined", "62-grant-first-time", "63-grant-asking-ios", "64-grant-answered", "65-grant-not-found",
        "66-grant-no-model", "67-grant-not-permitted", "68-grant-declined", "69-sources", "70-card-calendar", "71-grant-choose",
        "23-release-booking", "24-release-message", "25-release-form", "26-release-change", "27-release-bid", "27-release-bid-plain", "27-release-repair",
        "27-whose-sure", "27-whose-changed", "27-whose-not-sure", "27-whose-chosen", "27-whose-lacking",
        "34-card-answer", "35-card-answer-detail",
        "28-release-sign-in", "29-release-visit",
        "82-choice-picked", "83-choice-put-off", "86-choice-card", "88-message-replied", "89-reply-composer",
        "90-health-sheet", "92-card-health", "93-choice-showtimes",
        "96-release-tickets",
        "111-box-two", "113-release-entered", "117-release-unasked",
    ]

    /// The screens gated only at the largest text size: the one-part question sheets, full
    /// height there and medium at the other sizes.
    static let gatedLargest: Set<String> = [
        "12-question-missing", "15-question-expired", "16-question-withdrawn", "17-question-date",
        "78-choice-note", "79-choice-notes-disagree", "80-choice-open", "81-choice-held", "84-choice-expired", "85-choice-withdrawn",
        // Scrolled to the mark at the other sizes, by as much as the day's name makes the rows wrap:
        // on a Wednesday the audit reported what it does on 31 and 35, with no element.
        "94-choice-showtimes-why",
        // The site's words under the page's question (question 5): three rows, at medium height.
        "99-choice-site-words",
        // A site's one question, at the lower height. What the site wants agreed to: with two lines over its button the bar covers
        // whole rows of the details, which the audit judges by the bar's pixels (light and dark, 2026-12-25); scrolled into view, they pass.
        "110-box-number", "114-release-agree",
    ]

    private static var warmed = false

    override func setUp() {
        continueAfterFailure = false
        // The first launch after xcodebuild installed the app came up without its launch
        // arguments, so without the fixture, while SpringBoard was still taking in the install:
        // each pass's first test failed at Send (2026-12-10). A launch of its own takes that.
        // That launch itself sometimes fails, "No such process", and then so does the test, to be
        // run again: XCTest goes from a failed launch straight to the test's end, so with that
        // failure let through the test passed in 3 s having shot nothing (milestone 9).
        if !Self.warmed {
            Self.warmed = true
            let app = XCUIApplication()
            app.launch()
            app.terminate()
        }
    }

    /// With the household seeded and nothing else in the vault: 13 entries, 3 profiles.
    private let household = ["-ThresholdVaultFresh", "-ThresholdSeedHousehold"]

    // MARK: - The ask

    func test01HomeEmpty() {
        let app = launch(.linked)
        let field = input(in: app)
        XCTAssert(field.waitForExistence(timeout: 5))
        let height = field.frame.height
        shoot("01-home-empty", app)
        // The audit tries other text sizes and comes back to this one. The empty field kept
        // the largest size's height, two lines at this one, and pushed the cards up under the
        // audit's frames (milestone 7, A9).
        XCTAssert(wait(seconds: 2, until: abs(field.frame.height - height) < 1),
                  "the empty composer is back to its height after other text sizes: \(Int(height)) pt, now \(Int(field.frame.height)) pt")
    }

    func test02HomeTyped() {
        let app = launch(.linked)
        let field = input(in: app)
        XCTAssert(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Order a plain white t-shirt in M and two canvas totes, sent to the studio")
        let keyboard = app.keyboards.firstMatch.exists
        shoot("02-home-typed", app)
        // The audit's other text sizes don't take the field being typed in, or its keyboard,
        // away (milestone 7, A9: a new field at each size did, and the screen moved under the
        // audit). With a hardware keyboard there's none on screen either way.
        XCTAssertEqual(app.keyboards.firstMatch.exists, keyboard, "the keyboard stays through the audit's text sizes")
    }

    func test03HomeCards() {
        let app = launch(.linked, extra: household)
        send("Buy a kettle, refuse at the sheet", in: app)
        send("Buy a lamp that will fail a check", in: app)
        send("Buy a rug and hold there", in: app)
        send("Buy a 26 cm cast iron pan", in: app)
        XCTAssert(wait(until: card("cast iron pan", in: app).label.contains("reference 1000")))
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

    func test11QuestionEntry() {
        let app = launch(.linked, extra: household + ["-ThresholdSeedTimes"])
        send("Buy a scarf, ask about the note, times disagree", in: app)
        XCTAssert(question(in: app))
        shoot("11-question-entry", app)
    }

    func test12QuestionMissing() {
        let app = launch(.linked, extra: household)
        send("Buy wool socks, missing", in: app)
        XCTAssert(question(in: app))
        shoot("12-question-missing", app)
    }

    /// Two notes that disagree about the time of day (milestone 6 breadth's follow-up): full
    /// height, as a note is.
    func test18QuestionTimes() {
        let app = launch(.linked, extra: household + ["-ThresholdSeedTimes"])
        send("Book a haircut, times disagree", in: app)
        XCTAssert(question(in: app))
        shoot("18-question-times", app)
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
        send("Buy a lamp, missing", in: app)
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
        XCTAssert(written(in: app), "the card's words are written")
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
        XCTAssert(written(in: app), "the card's words are written")
        shoot("32-card-stopped", app)
    }

    /// A card stopped on a decided fact the site didn't hold says which and how, in fixed words
    /// (milestone 9, C2): the fact's label, never a value, and never worded as the person's no.
    func test37CardRuledOut() {
        let app = launch(.linked, extra: household)
        send("Book a haircut on a day I haven't ruled out", in: app)
        let haircut = card("haircut", in: app)
        XCTAssert(wait(until: haircut.label.contains("was one you ruled out. The last step wasn't taken.")), haircut.label)
        XCTAssertFalse(haircut.label.contains("You chose not to"), "a stop is the Mac's check, never the person's no")
        shoot("37-card-ruled-out", app)
    }

    /// A card stopped on a decided fact the Mac couldn't confirm says that, and never that the site
    /// had it wrong (the planner, 2026-12-23).
    func test38CardUnconfirmed() {
        let app = launch(.linked, extra: household)
        send("Book a haircut on a day my Mac couldn't confirm", in: app)
        let haircut = card("haircut", in: app)
        XCTAssert(wait(until: haircut.label.contains("couldn't confirm “Day” on the site's page. Nothing was sent.")), haircut.label)
        XCTAssertFalse(haircut.label.contains("wasn't what you asked for"), "nothing found the site wrong")
        shoot("38-card-unconfirmed", app)
    }

    /// A card stopped because the site requires a number, or a date or time, says which, asks for it
    /// again and never blames the agent (the planner, 2026-12-23).
    func test39CardMissing() {
        let app = launch(.linked, extra: household)
        send("Report the bats I saw, not saying how many", in: app)
        let bats = card("bats", in: app)
        XCTAssert(wait(until: bats.label.contains("The site needs a number") && bats.label.contains("Ask again and include it")), bats.label)
        XCTAssert(bats.label.contains("Stopped") && !bats.label.contains("the agent"), bats.label)
        send("Book a haircut, not saying what day", in: app)
        let haircut = card("haircut", in: app)
        XCTAssert(wait(until: haircut.label.contains("The site needs a date or time")), haircut.label)
        shoot("39-card-missing", app)
    }

    /// How far a stopped task got with its site (milestone 9; the person's words, 2026-12-24): stopped by
    /// a check at the last page; the last button pressed with no confirmation; after Don't Approve, on the
    /// sheet and its card; a sign-in declined, on both; and with no Face ID.
    func test101HowFarItGot() {
        let untaken = "The last step wasn't taken."
        for (name, task, line) in [("stopped-by-a-check", "Book a haircut on a day I haven't ruled out", "was one you ruled out. \(untaken)"),
                                   ("not-confirmed", "Buy a lamp, ordered, that will fail", "The site didn't confirm this, so it may or may not have gone through. Check with the site before you ask again.")] {
            let app = launch(.linked, extra: household)
            send(task, in: app)
            let stopped = card(String(task.prefix(12)), in: app)
            XCTAssert(wait(until: stopped.label.contains(line)), stopped.label)
            shoot("101-\(name)", app)
            app.terminate()
        }
        for (name, task, line) in [("declined", "Order a t-shirt, checkout", untaken), ("sign-in-declined", "Sign in to the clinic, checkout", "You weren't signed in.")] {
            let app = launch(.linked, extra: household)
            send(task, in: app)
            XCTAssert(worded(in: app), "the sheet came, with its words")
            // At the largest text sizes the sheet's buttons are its last rows.
            let no = app.buttons["release.dontSend"]
            XCTAssert(reveal(no, in: app), "Don't Approve can be tapped")
            no.tap()
            // The sheet closes itself a moment later, so it's shot at once, with no audit.
            let ended = app.descendants(matching: .any)["release.ended"].firstMatch
            XCTAssert(ended.waitForExistence(timeout: 3), "it says how it ended")
            let said = ended.label
            let sheet = XCTAttachment(screenshot: app.screenshot())
            (sheet.name, sheet.lifetime) = ("101-\(name)-sheet", .keepAlways)
            add(sheet)
            XCTAssert(said.contains("Not approved. \(line)"), said)
            let stopped = card(String(task.prefix(12)), in: app)
            XCTAssert(wait(until: stopped.label.contains("You chose not to go ahead. \(untaken)")), stopped.label)
            shoot("101-\(name)-card", app)
            app.terminate()
        }
        let app = launch(.linked, extra: household + ["-ThresholdFixtureWindow", "6"])
        send("Order a t-shirt, checkout", in: app)
        XCTAssert(app.descendants(matching: .any)["release.ended"].firstMatch.waitForExistence(timeout: 20), "the request expired")
        let done = app.buttons["release.done"]
        XCTAssert(reveal(done, in: app), "Done can be tapped")
        done.tap()
        let shirt = card("Order a t-sh", in: app)
        XCTAssert(wait(until: shirt.label.contains("No Face ID came in time. \(untaken)")), shirt.label)
        shoot("101-no-face-id", app)
    }

    /// A card stopped because the site requires details the profile doesn't have names them, says
    /// where to add them, and never blames the site or the agent (the planner, 2026-12-24).
    func test42CardLacking() {
        let app = launch(.linked, extra: household)
        send("Book the boiler service, which needs my phone", in: app)
        let boiler = card("boiler", in: app)
        XCTAssert(wait(until: boiler.label.contains("The site needs your phone number, and Home doesn't have it. The last step wasn't taken. Add it to Home, then ask again.")), boiler.label)
        XCTAssert(boiler.label.contains("Stopped") && !boiler.label.contains("the agent"), boiler.label)
        send("Book the piano tuner, who needs my phone and address", in: app)
        let piano = card("piano", in: app)
        XCTAssert(wait(until: piano.label.contains("postal code") && piano.label.contains("doesn't have them. Nothing was sent. Add them to Home")), piano.label)
        shoot("42-card-lacking", app)
    }

    /// A running task's Cancel asks first.
    func test33CardCancel() {
        let app = launch(.linked, extra: household)
        send("Buy a rug and hold there", in: app)
        let rug = card("rug", in: app)
        XCTAssert(wait(until: rug.label.contains("Working")))
        rug.swipeLeft()
        let cancel = app.buttons["card.cancel"]
        XCTAssert(cancel.waitForExistence(timeout: 3))
        cancel.tap()
        XCTAssert(app.buttons["card.cancel.confirm"].waitForExistence(timeout: 3))
        shoot("33-card-cancel", app)
    }

    /// The probe's bid (milestone 9, C2): a commitment of facts alone, from an auction no code on
    /// this iPhone knows, worded as any other, by Apple's model where it's there, else as
    /// "label: value" lines.
    func test27ReleaseBid() {
        let app = launch(.linked, extra: household)
        toRelease("Place a bid on the walnut desk for the studio, checkout", in: app)
        XCTAssert(worded(in: app), "the sheet's words: a title and its lines")
        shoot("27-release-bid", app)
    }

    /// The bid in its facts' own lines, as an iPhone without Apple's model shows it (milestone 9).
    func test27ReleaseBidPlain() {
        let app = launch(.linked, extra: household + ["-ThresholdWordingFallback"])
        toRelease("Place a bid on the walnut desk for the studio, checkout", in: app)
        XCTAssert(worded(in: app), "the sheet's words: a title and its lines")
        shoot("27-release-bid-plain", app)
    }

    /// A repair whose issue the site's page has no place for (the person's review, 2026-12-18): the
    /// sheet's lines from the site's facts, then the issue as the person decided it, and a yes or no,
    /// its label said once, each with "the site's page doesn't say this" under it. Its top is gated; at the largest sizes the row is below the fold,
    /// and the form's rows there don't exist until scrolled to, so it's shot again scrolled to it.
    func test27ReleaseRepair() {
        let app = launch(.linked, extra: household)
        toRelease("Book a screen repair for the studio, checkout", in: app)
        XCTAssert(worded(in: app), "the sheet's words: a title and its lines")
        shoot("27-release-repair", app)
        let row = app.descendants(matching: .any).matching(identifier: "release.notHeld.0").firstMatch
        XCTAssert(reveal(row, in: app, seconds: 30), "the row of what the page has no place for")
        XCTAssert(row.label.contains("Issue") && row.label.contains("the site's page doesn't say this"), "its label, its value and the fixed words under it")
        let yes = app.descendants(matching: .any).matching(identifier: "release.notHeld.1").firstMatch
        XCTAssert(reveal(yes, in: app, seconds: 30), "the yes or no's row")
        XCTAssert(yes.label.components(separatedBy: "Wait for it").count == 2 && yes.label.contains("yes") && yes.label.contains("the site's page doesn't say this"), "its label once, and yes")
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "release.notHeld.2").firstMatch.exists, "two rows, for the two facts")
        shoot("27-release-repair-row", app)
    }

    /// What the agent chose where nothing decided it (milestone 9, C3): a booking whose time the ask
    /// left open. The written lines leave it out, and it has a row of its own with the mark.
    func test27ReleaseUndecided() {
        let app = launch(.linked, extra: household)
        toRelease("Make a booking next week, you decide when, checkout", in: app)
        XCTAssert(worded(in: app), "the sheet's words: a title and its lines")
        shoot("27-release-undecided", app)
        let row = app.descendants(matching: .any).matching(identifier: "release.undecided.0").firstMatch
        XCTAssert(reveal(row, in: app, seconds: 30), "the row of what nobody decided")
        XCTAssert(row.label.hasPrefix("When") && row.label.contains("chosen for you"), "its label, its value and the mark under it")
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "release.undecided.1").firstMatch.exists, "one row, for the one fact")
        let lines = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'release.line.'"))
        XCTAssert(lines.count > 0 && !lines.allElementsBoundByIndex.contains { $0.label.contains("When") }, "the written lines leave it out")
        shoot("27-release-undecided-row", app)
    }

    /// Who it's with, where the ask says that only by a role (B2): the name the site set has a row of
    /// its own with the mark. A mark the phone refuses would show no sheet at all.
    func test27ReleaseByRole() {
        let app = launch(.linked, extra: household)
        toRelease("Make a booking with my dentist, checkout", in: app)
        XCTAssert(worded(in: app), "the sheet's words: a title and its lines")
        let row = app.descendants(matching: .any).matching(identifier: "release.undecided.0").firstMatch
        XCTAssert(reveal(row, in: app, seconds: 30), "the row of who it's with")
        XCTAssert(row.label.hasPrefix("Where") && row.label.contains("chosen for you"), "its label, its name and the mark under it")
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "release.undecided.1").firstMatch.exists, "one row, for the one name")
        shoot("27-release-by-role-row", app)
    }

    /// The same where a note of the person's names them: the mark says so, beside one for the time
    /// nobody decided, in the site's order.
    func test27ReleaseNoted() {
        let app = launch(.linked, extra: household)
        toRelease("Make a booking with my usual dentist, you decide when, checkout", in: app)
        XCTAssert(worded(in: app), "the sheet's words: a title and its lines")
        for (id, label, mark) in [("release.undecided.0", "When", "chosen for you"), ("release.noted.0", "Where", "Your note")] {
            let row = app.descendants(matching: .any).matching(identifier: id).firstMatch
            XCTAssert(reveal(row, in: app, seconds: 30) && row.label.hasPrefix(label) && row.label.contains(mark), "\(label): its value and its mark")
        }
        let lines = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'release.line.'"))
        XCTAssert(lines.count > 0 && !lines.allElementsBoundByIndex.contains { $0.label.contains("Where") || $0.label.contains("When") }, "the written lines leave both out")
        shoot("27-release-noted-row", app)
    }

    /// A size that a note of the person's decided (C3), in a basket of two lines: under its item's
    /// name, with the mark that says so, and nothing marked as nobody's.
    func test27ReleaseNotedSize() {
        let app = launch(.linked, extra: household)
        toRelease("Order the shirt and the bag in my usual size, checkout", in: app)
        XCTAssert(worded(in: app), "the sheet's words: a title and its lines")
        let row = app.descendants(matching: .any).matching(identifier: "release.noted.0").firstMatch
        XCTAssert(reveal(row, in: app, seconds: 30), "the size's row")
        XCTAssert(row.label.hasPrefix("Plain white t-shirt: Size") && row.label.contains("Your note"), "its item, its label and the mark")
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "release.undecided.0").firstMatch.exists, "nothing else is marked")
        shoot("27-release-noted-size", app)
    }

    /// The same in a basket of two lines: each marked fact under its own item's name.
    func test27ReleaseUndecidedLines() {
        let app = launch(.linked, extra: household)
        toRelease("Order the shirt and the bag, you decide the rest, checkout", in: app)
        XCTAssert(worded(in: app), "the sheet's words: a title and its lines")
        for (place, words) in ["Plain white t-shirt: Size", "Canvas tote bag: Quantity"].enumerated() {
            let row = app.descendants(matching: .any).matching(identifier: "release.undecided.\(place)").firstMatch
            XCTAssert(reveal(row, in: app, seconds: 30) && row.label.hasPrefix(words) && row.label.contains("chosen for you"), "its item, its label and the mark")
        }
        shoot("27-release-undecided-lines", app)
    }

    // MARK: - Whose details, chosen on the approval sheet (milestone 9; the person, 2026-12-24)

    private static let auction = #"{"url":"http://auction.threshold.test","fields":["name","email"],"commitment":{"site":"Quillmoor Auctions","action":"Place bid","facts":[{"label":"Lot","origin":"chosen","text":"Walnut writing desk"},{"label":"Maximum bid","origin":"chosen","money":{"minorUnits":6000,"currency":"USD"}}]}}"#
    private static let heating = #"{"url":"http://heating.threshold.test","fields":["name","street-address","postal-code","tel"],"commitment":{"site":"Marrow Lane Heating","action":"Book visit","facts":[{"label":"Service","origin":"chosen","text":"Boiler check"},{"label":"Visit","origin":"chosen","option":"Friday, 9 to 11 AM"},{"label":"Price","origin":"site","money":{"minorUnits":8500,"currency":"USD"}}]}}"#

    /// The release sheet for a made-up task.
    private func whose(_ task: String, checkout: String, extra: [String] = []) -> XCUIApplication {
        continueAfterFailure = true
        let app = launch(.linked, extra: household + extra, environment: ["THRESHOLD_FIXTURE_CHECKOUT": checkout])
        toRelease(task, in: app)
        return app
    }

    private func approve(in app: XCUIApplication) -> XCUIElement { app.buttons["release.send"] }
    private func change(in app: XCUIApplication) -> XCUIElement { app.buttons["Change where your details come from"] }
    private var largest: Bool { ProcessInfo.processInfo.environment["MOMENTS_PASS"] == "ax" }

    /// Nothing on the sheet, read aloud, says "profile" or holds a value of the household's: whose
    /// they are is a label alone before Face ID.
    private func labelsAlone(_ app: XCUIApplication, line: UInt = #line) {
        for kept in ["profile", "Quaxby", "Brassmoor", "Thistledown", "Fenmarrow", "Mossbury", "Cinderbeck", "555 01", "@"] {
            let found = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", kept))
            XCTAssertEqual(found.count, 0, "the sheet says “\(kept)”", line: line)
        }
    }

    /// Where the draw is sure: whose details go, by the label, and Change beside them, which leaves
    /// Approve on for another who has them all.
    func test27WhoseSure() {
        let app = whose("Place a bid on the walnut desk, checkout", checkout: Self.auction)
        shoot("27-whose-sure", app)
        let change = change(in: app)
        XCTAssert(reveal(change, in: app))
        if largest { shoot("27-whose-sure-scrolled", app) }
        XCTAssertEqual(change.value as? String, "Home")
        XCTAssert(app.staticTexts["Your name and email, from Home."].exists)
        labelsAlone(app)

        change.tap()
        let studio = app.buttons["Studio"].firstMatch
        XCTAssert(studio.waitForExistence(timeout: 5))
        XCTAssert(app.buttons["Home"].firstMatch.isSelected, "the suggestion has the mark")
        XCTAssert(!studio.isSelected && app.buttons["Gran's"].firstMatch.exists)
        shoot("27-whose-sure-menu", app)
        studio.tap()
        XCTAssert(studio.waitForNonExistence(timeout: 5))
        XCTAssert(reveal(change, in: app))
        XCTAssert(app.staticTexts["Your name, from Studio."].waitForExistence(timeout: 5))
        XCTAssert(app.staticTexts["And your email, from Home, your default."].exists)
        XCTAssert(wait(until: change.value as? String == "Studio"))
        // At the largest size the sheet is scrolled here: shown, not gated.
        shoot(largest ? "27-whose-changed-scrolled" : "27-whose-changed", app)
        XCTAssert(!app.staticTexts["release.whose.first"].exists)
        let approve = approve(in: app)
        XCTAssert(reveal(approve, in: app) && approve.isEnabled, "Approve stays on")
    }

    /// Where it isn't sure: nobody's chosen, nothing says who was likeliest, and Approve waits for
    /// the person.
    func test27WhoseNotSure() {
        let task = "Book the boiler check for whoever's in on Friday morning, checkout"
        var app = whose(task, checkout: Self.heating)
        shoot("27-whose-not-sure", app)
        var choose = app.buttons["Choose where your details come from"]
        XCTAssert(reveal(choose, in: app))
        XCTAssert(app.staticTexts["Where should your name, street address, postal code, and phone number come from?"].exists)
        if largest { shoot("27-whose-not-sure-scrolled", app) }
        XCTAssert(!app.buttons["release.show"].exists, "nothing to show yet")
        labelsAlone(app)
        XCTAssert(reveal(approve(in: app), in: app))
        XCTAssert(!approve(in: app).isEnabled, "Approve with Face ID stays off")
        XCTAssertEqual(app.staticTexts["release.whose.first"].label, "To approve, first choose where your details come from.")
        if largest { shoot("27-whose-not-sure-end", app) }

        // Again from the top, where at the largest size the menu is a swipe or two down.
        app.terminate()
        app = whose(task, checkout: Self.heating)
        choose = app.buttons["Choose where your details come from"]
        XCTAssert(reveal(choose, in: app))
        choose.tap()
        let rows = ["Home", "Studio", "Gran's"].map { app.buttons[$0].firstMatch }
        XCTAssert(rows[2].waitForExistence(timeout: 5))
        for row in rows { XCTAssert(row.exists && !row.isSelected, "each by its label alone, none chosen") }
        shoot("27-whose-not-sure-menu", app)
        rows[2].tap()
        XCTAssert(rows[2].waitForNonExistence(timeout: 5))
        XCTAssert(reveal(change(in: app), in: app))
        XCTAssert(wait(until: change(in: app).value as? String == "Gran's"))
        // At the largest size the sheet is scrolled here: shown, not gated. The audit said "text clipped"
        // and named no element. Looked at, 2026-12-24: every line is whole but the commitment's row
        // that the sheet's top edge cuts.
        shoot(largest ? "27-whose-chosen-scrolled" : "27-whose-chosen", app)
        XCTAssert(!app.staticTexts["release.whose.first"].exists)
        XCTAssert(reveal(approve(in: app), in: app) && approve(in: app).isEnabled, "chosen, Approve is on")
        if largest { shoot("27-whose-chosen-end", app) }
        labelsAlone(app)
    }

    /// Where the draw's own suggestion lacks a detail the site needs: the sheet opens on it and says
    /// which, in the card's words, with Approve off, and never moves to another by itself.
    func test27WhoseLacking() {
        let app = whose("Book the boiler check for the allotment, checkout", checkout: Self.heating, extra: ["-ThresholdSeedPartial"])
        shoot("27-whose-lacking", app)
        let change = change(in: app)
        XCTAssert(reveal(change, in: app))
        XCTAssertEqual(change.value as? String, "Allotment", "still the draw's own")
        XCTAssert(app.staticTexts["Your name and street address, from Allotment."].exists)
        XCTAssert(app.staticTexts["The site needs your postal code, and Allotment doesn't have it."].exists)
        if largest { shoot("27-whose-lacking-scrolled", app) }
        XCTAssert(!app.buttons["release.show"].exists, "nothing to read, with nothing to approve")
        labelsAlone(app)
        XCTAssert(reveal(approve(in: app), in: app))
        XCTAssert(!approve(in: app).isEnabled, "Approve with Face ID stays off")
        XCTAssertEqual(app.staticTexts["release.whose.first"].label, "To approve, change where your details come from.")
        if largest { return }
        change.tap()
        let studio = app.buttons["Studio"].firstMatch
        XCTAssert(studio.waitForExistence(timeout: 5))
        studio.tap()
        XCTAssert(studio.waitForNonExistence(timeout: 5))
        XCTAssert(wait(until: approve(in: app).isEnabled), "one who has it: Approve is on")
        XCTAssert(!app.staticTexts["release.whose.first"].exists)
    }

    /// An answer's card (milestone 7, B4): what it found, the site's own rows, and nothing
    /// released.
    func test34CardAnswer() {
        let app = launch(.linked, extra: household)
        send("Check the bill: find out the direct debit day", in: app)
        let found = card("Check the bi", in: app)
        XCTAssert(wait(until: found.label.contains("Done")))
        shoot("34-card-answer", app)
        XCTAssert(reveal(found, in: app))
        found.tap()
        // The block's last row on screen, so the shot holds the whole block.
        let rows = app.descendants(matching: .any).matching(identifier: "detail.answer.row")
        // At the largest size the card's words come first, then what happened: a long scroll.
        XCTAssert(reveal(rows.element(boundBy: 1), in: app, seconds: 60), "the answer's rows")
        XCTAssertEqual(rows.count, 2, "one row per fact the site's records hold")
        XCTAssert(rows.element(boundBy: 0).label.contains("Payment day"), "a row is the site's label and value")
        shoot("35-card-answer-detail", app)
    }

    func test15QuestionExpired() {
        let app = launch(.linked, extra: household + ["-ThresholdFixtureWindow", "6"])
        send("Buy a lamp, missing", in: app)
        XCTAssert(question(in: app))
        XCTAssert(app.buttons["question.done"].waitForExistence(timeout: 12), "the question timed out, and the sheet says so")
        shoot("15-question-expired", app)
        app.buttons["question.done"].tap()
        let lamp = card("lamp", in: app)
        XCTAssert(wait(until: lamp.label.contains("Stopped") && lamp.label.contains("No answer came in time")), "no answer in time is the person's, never a failure: \(lamp.label)")
    }

    func test16QuestionWithdrawn() {
        let app = launch(.linked, extra: household)
        send("Buy a lamp, missing, withdraw", in: app)
        XCTAssert(question(in: app))
        XCTAssert(app.buttons["question.done"].waitForExistence(timeout: 8), "the Mac withdrew it, and the sheet says so")
        shoot("16-question-withdrawn", app)
    }

    // MARK: - The release

    /// Whether a card's detail is done writing its words (milestone 9, C2): no spinner where they
    /// go, within the 3 seconds' grace and some. A card with no words never shows one.
    func written(in app: XCUIApplication, seconds: TimeInterval = 8) -> Bool {
        let writing = app.descendants(matching: .any)["detail.writing"].firstMatch
        return wait(seconds: seconds, until: !writing.exists)
    }

    /// Whether the release sheet shows its words (milestone 9, C2), whatever wrote them: its
    /// title, which comes with its lines in one wording. The lines aren't looked for: at the
    /// largest size the title fills the screen and the Form builds no row below it until it's
    /// scrolled to (23, 25, 26 and 96 on 27.2).
    func worded(in app: XCUIApplication, seconds: TimeInterval = 8) -> Bool {
        let title = app.descendants(matching: .any)["release.title"].firstMatch
        return title.waitForExistence(timeout: seconds) && !title.label.isEmpty
    }

    func test20ReleaseArrived() {
        let app = launch(.linked, extra: household)
        toRelease("Order a t-shirt and two totes for the studio, checkout", in: app)
        shoot("20-release-arrived", app)
        XCTAssert(worded(in: app), "the sheet's words: a title and its lines")
    }

    func test21ReleaseWithdrawn() {
        let app = launch(.linked, extra: household)
        send("Order a t-shirt, checkout, withdraw", in: app)
        // The ask is withdrawn two seconds in, which may be before its words are written: the
        // sheet, with its title or already its ending (milestone 9, C2).
        let sheet = app.descendants(matching: .any).matching(NSPredicate(format: "identifier IN %@", ["release.title", "release.ended"])).firstMatch
        XCTAssert(sheet.waitForExistence(timeout: 8), "the sheet came")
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

    /// A form's ask (milestone 7, B4): the form, who it goes to, and each answer under the
    /// form's own question.
    func test25ReleaseForm() {
        let app = launch(.linked, extra: household)
        toRelease("Send the payment break form for the studio, checkout", in: app)
        XCTAssert(worded(in: app), "the sheet's words: a title and its lines")
        shoot("25-release-form", app)
    }

    /// A change's ask (milestone 7, B4): what the reference holds, the reference, the change and
    /// the new time.
    func test26ReleaseChange() {
        let app = launch(.linked, extra: household)
        toRelease("Move the studio's train FR-4821, checkout", in: app)
        XCTAssert(worded(in: app), "the sheet's words: a title and its lines")
        shoot("26-release-change", app)
    }

    /// A booking's ask (milestone 6 breadth): the service, the time, the place and the price.
    func test23ReleaseBooking() {
        let app = launch(.linked, extra: household)
        toRelease("Make a haircut booking for the studio, checkout", in: app)
        XCTAssert(worded(in: app), "the sheet's words: a title and its lines")
        shoot("23-release-booking", app)
    }

    /// A message's ask: the recipient and the text, and no detail asked for.
    func test24ReleaseMessage() {
        let app = launch(.linked, extra: household)
        send("Send a message to Ash that I'm late, checkout", in: app)
        XCTAssert(worded(in: app), "the sheet came, with its words: a title and its lines")
        shoot("24-release-message", app)
    }

    /// The clinic's sign-in as it arrives (milestone 8, C3): its words from its facts (milestone 9,
    /// C2), the account said only after Face ID, and that the agent never sees the site; from the
    /// vault's sign-ins entry for it, in the household seed.
    func test28ReleaseSignIn() {
        let app = launch(.linked, extra: household)
        send("Sign in to the clinic, checkout", in: app)
        XCTAssert(worded(in: app), "the sheet came, with its words: a title and its lines")
        shoot("28-release-sign-in", app)
        // Below the sheet's lines, which at the largest size run past the screen.
        let signedInAs = app.descendants(matching: .any)["release.signIn.as"].firstMatch
        XCTAssert(reveal(signedInAs, in: app, seconds: 30) && signedInAs.label.contains("After Face ID"), "no account before Face ID")
    }

    /// The clinic's visit (milestone 8, C5): the reason, the doctor and their focus, the time and
    /// the clinic, then under "Sent with it" the person's note word for word and their journal's
    /// summary, made on this iPhone with the standing Health grant on. Its top is gated; the
    /// content, scrolled to, is shot too.
    func test29ReleaseVisit() {
        let app = launch(.linked, extra: household + ["-ThresholdFixtureHealth"])
        send("Book a visit at the clinic, checkout", in: app)
        XCTAssert(worded(in: app), "the sheet came, with its words: a title and its lines")
        // Shot once the note is made, where "Sent with it" is on screen; at the largest sizes it's
        // below the fold, and the form's rows there don't exist until scrolled to.
        let note = app.descendants(matching: .any)["release.content.note"].firstMatch
        let sentWithIt = app.staticTexts["Sent with it"]
        XCTAssert(wait(seconds: 15, until: note.exists || !sentWithIt.exists), "the note is made before Face ID")
        shoot("29-release-visit", app)
        XCTAssert(reveal(note, in: app, seconds: 30), "the note is shown before Face ID")
        XCTAssert(reveal(app.descendants(matching: .any)["release.content.summary"].firstMatch, in: app, seconds: 30), "the summary is shown before Face ID")
        shoot("29-release-visit-content", app)
    }

    /// The clinic's card (milestone 8, C5): the outline the agent saw, the sign-in and the visit
    /// with its note and summary, each with Face ID, and what was booked.
    func test36CardVisit() {
        let app = launch(.linked, extra: household + ["-ThresholdFixtureHealth"])
        send("Book a headache visit at the clinic, booked", in: app)
        let visit = card("headache visit", in: app)
        XCTAssert(wait(seconds: 20, until: visit.label.contains("Done")))
        XCTAssert(reveal(visit, in: app, down: true))
        open(visit, in: app)
        // In their order down What happened: at the largest sizes each is scrolled to. Then the
        // card's words for what was booked, from its facts (milestone 9, C2).
        for (line, what) in [("outline of 5 pages", "the outline's line"), ("Signed in to ", "the sign-in's line"),
                             ("note and headache summary went to ", "the content's line")] {
            let text = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", line)).firstMatch
            XCTAssert(reveal(text, in: app, seconds: 30), what)
        }
        XCTAssert(reveal(app.descendants(matching: .any)["detail.worded.0"].firstMatch, in: app, seconds: 30), "the card's words for what was booked")
        shoot("36-card-visit", app)
    }

    /// A card stopped around a site's sign-in (milestone 9) says what the site was given, and never
    /// "Signed in" where the site let nobody in.
    func test100CardSignIn() {
        for (words, line, name) in [("to no use", "Gave ", "given"), ("by name alone", "Your password wasn't used", "name"), ("unused", "your sign-in wasn't used", "unused")] {
            let app = launch(.linked, extra: household)
            send("Book a visit at the clinic, signing in \(words)", in: app)
            let visit = card("visit", in: app)
            XCTAssert(wait(seconds: 20, until: visit.label.contains("Stopped")), visit.label)
            XCTAssert(reveal(visit, in: app, down: true))
            open(visit, in: app)
            let told = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", line)).firstMatch
            XCTAssert(reveal(told, in: app, seconds: 30), "\(name): what became of the sign-in")
            XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Signed in to ")).firstMatch.exists, "\(name): nobody was let in")
            shoot("100-card-sign-in-\(name)", app)
        }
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

    /// Which of a site's times the person is free for (milestone 9): what's checked, what goes back,
    /// and all the Mac learns.
    func test61GrantFree() {
        let app = launch(.linked, extra: household)
        send("Book a haircut when I'm free", in: app)
        XCTAssert(grant(in: app))
        shoot("61-grant-free", app)
        for words in ["times at Ferrowyn Clinic, 30 minutes each", "The first one you're free for, or none", "at the ones before it. If there's none"] {
            XCTAssert(says(words, in: app), words)
        }
        // The rest of it, which the largest text puts below the first screen. Not gated: scrolled, the
        // audit reports Dynamic Type with no element, and the same sheet unscrolled, above, is clean.
        if ProcessInfo.processInfo.environment["MOMENTS_PASS"] == "ax" {
            shoot("61-grant-free-learns", app)
            XCTAssert(reveal(app.buttons["grant.deny"], in: app, seconds: 40))
            shoot("61-grant-free-end", app)
        }
    }

    /// The same where neither the site nor the ask gives a length: the sheet says it's a guess.
    func test61GrantFreeLength() {
        let app = launch(.linked, extra: household)
        send("Book a haircut when I'm free, however long", in: app)
        XCTAssert(grant(in: app))
        shoot("61-grant-free-length", app)
        XCTAssert(says("1 hour each", in: app) && says("the length is a guess", in: app))
    }

    /// None of the site's times is free: the sheet says so and closes itself, since the next sheet is
    /// the site's other times, or a choice of them.
    func test61GrantFreeNone() {
        let app = launch(.linked, extra: household)
        send("Book a haircut when I'm free, or none", in: app)
        XCTAssert(grant(in: app))
        XCTAssert(says("One time at Ferrowyn Clinic", in: app))
        allow(in: app)
        let title = app.descendants(matching: .any)["grant.title"].firstMatch
        XCTAssert(wait(until: title.label.contains("You aren't free at any of those times")), "the sheet says none is")
        shoot("61-grant-free-none", app, settled: false)
        XCTAssert(wait(seconds: 15, until: !title.exists), "and closes itself")
    }

    /// The card's detail: what the check read, by counts, and what the Mac got. Shot scrolled to the
    /// line, as 92 is.
    func test61CardFree() {
        let app = launch(.linked, extra: household)
        send("Book a haircut when I'm free", in: app)
        XCTAssert(grant(in: app))
        allow(in: app)
        let haircut = card("haircut", in: app)
        XCTAssert(wait(seconds: 20, until: haircut.label.contains("reference 1000")), haircut.label)
        XCTAssert(reveal(haircut, in: app, down: true))
        haircut.tap()
        let line = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "gave your Mac the first free one")).firstMatch
        XCTAssert(reveal(line, in: app, seconds: 30), "what the iPhone checked, by counts")
        XCTAssert(line.label.contains("read no titles") && !line.label.contains(":"), "no time: \(line.label)")
        shoot("61-card-free", app)
    }

    /// The same where none of them was: the card says that's what the Mac was told.
    func test61CardFreeNone() {
        let app = launch(.linked, extra: household)
        send("Book a haircut when I'm free, or none", in: app)
        XCTAssert(grant(in: app))
        allow(in: app)
        let haircut = card("haircut", in: app)
        XCTAssert(wait(seconds: 30, until: haircut.label.contains("reference 1000")), haircut.label)
        XCTAssert(reveal(haircut, in: app, down: true))
        haircut.tap()
        let line = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "told your Mac that you aren't free at any of them")).firstMatch
        XCTAssert(reveal(line, in: app, seconds: 30), "what the Mac was told")
        XCTAssert(line.label.contains("read no titles") && !line.label.contains(":"), "no time: \(line.label)")
        shoot("61-card-free-none", app)
        // What the Mac was told, which the largest text puts below the first screen.
        if ProcessInfo.processInfo.environment["MOMENTS_PASS"] == "ax" {
            app.swipeUp(velocity: .slow)
            shoot("61-card-free-none-end", app)
        }
    }

    /// Don't Allow on it: nothing read, and the person picks.
    func test61GrantFreeDeclined() {
        let app = launch(.linked, extra: household)
        send("Book a haircut when I'm free", in: app)
        XCTAssert(grant(in: app))
        let deny = app.buttons["grant.deny"]
        XCTAssert(reveal(deny, in: app, seconds: 40))
        deny.tap()
        XCTAssert(app.buttons["grant.done"].waitForExistence(timeout: 8))
        XCTAssert(says("you pick a time yourself", in: app))
        shoot("61-grant-free-declined", app)
    }

    /// Some element says `words`, whatever its case: a row's parts are read as one. Scrolled to, as at
    /// the largest text only what's in view is there.
    private func says(_ words: String, in app: XCUIApplication) -> Bool {
        reveal(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", words)).firstMatch, in: app, seconds: 30)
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
        XCTAssert(wait(seconds: 12, until: gift.label.contains("reference 1000")))
        XCTAssert(reveal(gift, in: app, down: true))
        gift.tap()
        // The calendar's line in What happened, from the broker's counts.
        let line = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "matched 1")).firstMatch
        XCTAssert(reveal(line, in: app, seconds: 30), "the broker's counts")
        shoot("70-card-calendar", app)
    }

    /// The standing Health grant's sheet (milestone 8, C4): its scope and five limits, opened
    /// from Sources.
    func test90HealthSheet() {
        let app = launch(.linked, extra: household)
        app.buttons["Settings"].tap()
        let use = app.descendants(matching: .any)["sources.health.use"].firstMatch
        XCTAssert(reveal(use, in: app, seconds: 45), "Sources offers the headache journal")
        use.tap()
        // Its title: at the accessibility sizes Allow is in the form, below the fold.
        XCTAssert(app.staticTexts["Let Threshold use your headache journal?"].waitForExistence(timeout: 8), "the grant's sheet")
        shoot("90-health-sheet", app)
    }

    /// Sources with the standing grant on: the journal's row says since when, and Stop Using.
    /// Shot scrolled to the foot of Settings, as 87 is, so the audit reads the rows the screen's
    /// edges cut as failed contrast and clipped text (2026-12-15): not gated; the test's own
    /// checks gate it.
    func test91SourcesHealth() {
        let app = launch(.linked, extra: household + ["-ThresholdFixtureHealth"])
        app.buttons["Settings"].tap()
        let stop = app.descendants(matching: .any)["sources.health.stop"].firstMatch
        XCTAssert(reveal(stop, in: app, seconds: 45), "on: Stop Using")
        shoot("91-sources-health", app)
    }

    /// The card's detail: the journal's line in What happened, the broker's counts from this
    /// iPhone's log, and no sheet before it.
    func test92CardHealth() {
        let app = launch(.linked, extra: household + ["-ThresholdFixtureHealth"])
        send("Book a headache appointment", in: app)
        let booking = card("headache", in: app)
        XCTAssert(wait(seconds: 20, until: booking.label.contains("Done")))
        XCTAssert(reveal(booking, in: app, down: true))
        open(booking, in: app)
        let line = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "19 headaches")).firstMatch
        XCTAssert(reveal(line, in: app, seconds: 30), "the broker's counts")
        shoot("92-card-health", app)
    }

    /// The cinema's showtimes as a choice (milestone 8, C6): each row the option's facts as the
    /// site's records hold them (milestone 9, C2), and the journal's quiet mark, a symbol and a word, beside
    /// the showings whose advisories match its light trigger; tapped, the mark says why in counts
    /// and sends nothing. The sheet is shot once the first mark is made, where its row is on
    /// screen; at the largest sizes it's below the fold.
    func test93ChoiceShowtimes() {
        let app = launch(.linked, extra: household + ["-ThresholdFixtureHealth"])
        send("My partner and I want to see a movie tonight", in: app)
        XCTAssert(choice(in: app))
        let mark = app.buttons.matching(identifier: "choice.mark.journal").firstMatch
        let marked = option("Glass Comet", in: app)
        XCTAssert(wait(seconds: 15, until: mark.exists || !marked.exists), "the journal marks the 3D showing")
        shoot("93-choice-showtimes", app)
        XCTAssert(reveal(mark, in: app, seconds: 30), "a showing's mark")
        mark.tap()
        let why = app.staticTexts.matching(identifier: "choice.why").firstMatch
        XCTAssert(why.waitForExistence(timeout: 5), "the mark says why")
        XCTAssert(why.label.contains("migraine"), "in the journal's counts")
        XCTAssert(options(in: app).firstMatch.exists, "and sends nothing: the choice stays")
        shoot("94-choice-showtimes-why", app)
        // The reason opened under the row cut its facts to one line, its time gone, on a day whose
        // name is long (2026-12-23). At the largest text size the row is taller than the sheet.
        if ProcessInfo.processInfo.environment["MOMENTS_PASS"] != "ax" {
            XCTAssert(read(app.screenshot()).contains("science fiction"), "the row's last fact is still on the screen")
        }
    }

    /// A theatre's nights (milestone 9): the journal marks the one with typed flashing lights and no
    /// other, though no row says a start, a format or a genre as a cinema's does. The app asks its
    /// journal by the rows' own advisories, whatever the site.
    func test94ChoiceTheatre() {
        let app = launch(.linked, extra: household + ["-ThresholdFixtureHealth"])
        send("An evening at the theatre this week", in: app)
        XCTAssert(choice(in: app))
        let marks = app.buttons.matching(identifier: "choice.mark.journal")
        let marked = option("The Lamplighter", in: app)
        XCTAssert(wait(seconds: 15, until: marks.firstMatch.exists || !marked.exists), "the journal's check ran")
        XCTAssert(reveal(marks.firstMatch, in: app, seconds: 30), "it marks the night with flashing lights")
        XCTAssertEqual(marks.count, 1, "and no other")
        marks.firstMatch.tap()
        let why = app.staticTexts.matching(identifier: "choice.why").firstMatch
        XCTAssert(why.waitForExistence(timeout: 5) && why.label.localizedCaseInsensitiveContains("flashing"), "for its flashing lights")
    }

    /// The cinema's card (C6): the outline the agent saw, the tickets sent with Face ID, and the
    /// journal's marks counted from this iPhone's own log, which nothing left.
    func test95CardShowtimes() {
        let app = launch(.linked, extra: household + ["-ThresholdFixtureHealth"])
        send("My partner and I want to see a movie tonight", in: app)
        XCTAssert(choice(in: app))
        let mark = app.buttons.matching(identifier: "choice.mark.journal").firstMatch
        XCTAssert(wait(seconds: 15, until: mark.exists || !option("Glass Comet", in: app).exists), "the journal marks the 3D showing")
        let first = options(in: app).firstMatch
        XCTAssert(reveal(first, in: app))
        first.tap()
        XCTAssert(wait(until: !options(in: app).firstMatch.exists), "the sheet goes")
        let movie = card("movie tonight", in: app)
        XCTAssert(wait(seconds: 20, until: movie.label.contains("Done")))
        XCTAssert(reveal(movie, in: app, down: true))
        open(movie, in: app)
        let line = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "marked 2 options")).firstMatch
        XCTAssert(reveal(line, in: app, seconds: 30), "the journal's marks, counted")
        shoot("95-card-showtimes", app)
    }

    /// The tickets' release after the pick (C6): the cinema's order of two tickets for the
    /// showing, and only the name and email its checkout asks, as it arrives, in the cinema's
    /// words: the site holds the order, the ticket type as it is.
    func test96ReleaseTickets() {
        let app = launch(.linked, extra: household + ["-ThresholdFixtureHealth"])
        send("My partner and I want to see a movie tonight, checkout", in: app)
        XCTAssert(choice(in: app))
        let first = options(in: app).firstMatch
        XCTAssert(reveal(first, in: app))
        first.tap()
        XCTAssert(worded(in: app, seconds: 10), "the tickets' sheet came, with its words: a title and its lines")
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] %@", "shop")).firstMatch.exists, "no shop word")
        shoot("96-release-tickets", app)
    }

    /// Full Access with no calendar switched on (2026-12-09): Looks At says none yet, a switch
    /// for each calendar follows the limits, and in place of Allow Once a line asks for one. One
    /// switched on brings Allow Once back, and the grant runs.
    func test71GrantChoose() {
        let app = launch(.linked, extra: household + ["-ThresholdFixtureCalendarsChosen", "none"])
        send("Buy a gift card before the dinner, check my calendar", in: app)
        XCTAssert(grant(in: app))
        let none = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "None yet")).firstMatch
        XCTAssert(none.waitForExistence(timeout: 10), "Looks At says none is chosen")
        // At the sheet's top, as the person first sees it.
        shoot("71-grant-choose", app)
        let choose = app.descendants(matching: .any)["grant.choose"].firstMatch
        XCTAssert(place(choose, in: app), "in place of Allow Once, a line asks for a calendar")
        let waits = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "for your answer")).firstMatch
        let calendars = app.switches.matching(identifier: "grant.calendar")
        let last = calendars.matching(NSPredicate(format: "label CONTAINS %@", "Holidays")).firstMatch
        XCTAssert(place(last, above: waits, in: app), "the calendars, a switch each")
        // Not gated: scrolled, rows straddle the sheet's top edge or the pinned buttons', where
        // the audit read the scroll edge effect's blur as failed contrast and clipped text
        // (2026-12-09), wherever the drags stopped. The shot is for the eye.
        shoot("71-grant-choose-switches", app)
        switchOn("Home", among: calendars, above: waits, in: app)
        allow(in: app)
        XCTAssert(wait(until: app.descendants(matching: .any)["grant.title"].firstMatch.label.contains("Sent")), "it runs once a calendar is on")
    }

    /// iOS's first Full Access with no calendar switched on: the first Allow Once asks iOS, and
    /// the sheet stays open on the switches with nothing read; one switched on, the next Allow
    /// Once runs the grant.
    func test72GrantChooseAfterIOS() {
        let app = launch(.linked, extra: household + ["-ThresholdFixtureCalendarAccess", "not-determined", "-ThresholdFixtureCalendarsChosen", "none"])
        send("Buy a gift card before the dinner, check my calendar", in: app)
        XCTAssert(grant(in: app))
        allow(in: app)
        let choose = app.descendants(matching: .any)["grant.choose"].firstMatch
        // At the largest text size the switches come in above the buttons and push it off screen.
        XCTAssert(place(choose, in: app), "it asks for a calendar before reading")
        let waits = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "for your answer")).firstMatch
        switchOn("Home", among: app.switches.matching(identifier: "grant.calendar"), above: waits, in: app)
        allow(in: app)
        XCTAssert(wait(until: app.descendants(matching: .any)["grant.title"].firstMatch.label.contains("Sent")), "it runs once a calendar is on")
    }

    /// Brings the calendar's switch above the pinned buttons and switches it on.
    private func switchOn(_ title: String, among calendars: XCUIElementQuery, above bar: XCUIElement, in app: XCUIApplication) {
        let calendar = calendars.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
        XCTAssert(place(calendar, above: bar, in: app), "\(title) in view")
        calendar.switches.firstMatch.tap()
        XCTAssert(wait(until: calendar.value as? String == "1"), "\(title) switched on")
    }

    /// Scrolls by short drags that stop where they end, until `element` is whole on screen and
    /// above `bar`'s top. A swipe's momentum carried the switches off screen at the largest text
    /// size, and under the pinned buttons XCTest counted a switch hittable while a tap landed on
    /// the buttons. Not in the tree, it looks below (an audit puts the list back at its top),
    /// then above.
    private func place(_ element: XCUIElement, above bar: XCUIElement? = nil, in app: XCUIApplication, seconds: Double = 60) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        var blind = 0
        while Date() < deadline {
            let screen = app.frame
            let bottom = bar.map { $0.exists ? min($0.frame.minY, screen.maxY) : screen.maxY } ?? screen.maxY
            if element.exists {
                let frame = element.frame
                if frame.minY >= screen.minY + 100, frame.maxY <= bottom { return true }
                drag(app, by: frame.maxY > bottom ? -150 : 150)
            } else {
                drag(app, by: blind < 16 ? -250 : 250)
                blind += 1
            }
        }
        return false
    }

    /// Drags the screen's content by `dy` points, holding at the end so nothing coasts on.
    private func drag(_ app: XCUIApplication, by dy: CGFloat) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: dy < 0 ? 0.55 : 0.3))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: dy)), withVelocity: .slow, thenHoldForDuration: 0.3)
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

    // MARK: - What a site's form needs (milestone 9, stepping in)

    /// A site's one question, for a number: the site's words in quotation marks under its address, and nothing filled in.
    /// Send tapped too early says what's left; more digits than can be passed on aren't sent; an answer ends it.
    func test110BoxNumber() {
        let app = launch(.linked)
        send("Book a weaving workshop, one answer", in: app)
        XCTAssert(question(in: app) && app.descendants(matching: .any)["question.title"].firstMatch.label.contains("loom-hall.threshold.test"), "the site asks, by its address")
        XCTAssertEqual(app.staticTexts.matching(identifier: "box.question").firstMatch.label, "“How many people are coming?”", "in its own words")
        shoot("110-box-number", app)
        let field = app.textFields["box.number.0"].firstMatch, send = app.buttons["box.send"].firstMatch
        XCTAssert(reveal(send, in: app))
        send.tap()
        XCTAssert(wait(until: app.staticTexts["box.unanswered"].firstMatch.exists), "Send too early says what's left")
        XCTAssert(reach(field, in: app))
        field.tap()
        field.typeText("1500")
        XCTAssert(wait(until: app.staticTexts["box.tooLong"].firstMatch.exists), "four digits: it says why they can't be sent")
        shoot("110-box-too-long", app, settled: false)
        XCTAssert(reveal(send, in: app))
        send.tap()
        XCTAssert(send.exists && app.staticTexts["box.unanswered"].firstMatch.exists, "and they aren't sent")
        XCTAssert(reach(field, in: app))
        // At its end, so what's typed goes after what's there: at the largest size the middle can be inside the number.
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap()
        for _ in 0..<3 { field.typeText(XCUIKeyboardKey.delete.rawValue) }
        XCTAssertEqual(field.value as? String, "1", "three digits are gone")
        XCTAssert(wait(until: !app.staticTexts["box.tooLong"].firstMatch.exists), "one digit can be")
        XCTAssert(reveal(send, in: app))
        send.tap()
        XCTAssert(wait(until: !send.exists), "the answer went, and the sheet with it")
        XCTAssert(wait(until: card("Book a weavi", in: app).label.contains("Done")), "and the task ended")
    }

    /// Two of a site's questions on one card, a number and a list of its own answers; put off with what was typed, opened again
    /// from the card, and answered.
    func test111BoxTwo() {
        let app = launch(.linked)
        send("Book a weaving workshop", in: app)
        XCTAssert(question(in: app))
        shoot("111-box-two", app)
        let field = app.textFields["box.number.0"].firstMatch, answer = app.buttons.matching(identifier: "box.answer.1").matching(NSPredicate(format: "label == '14:00'")).firstMatch
        XCTAssert(reveal(field, in: app))
        field.tap()
        field.typeText("4")
        XCTAssert(reveal(answer, in: app))
        answer.tap()
        XCTAssert(wait(until: answer.isSelected), "the answer tapped has the check")
        shoot("111-box-two-answered", app)
        let later = app.buttons["box.notNow"].firstMatch
        XCTAssert(reveal(later, in: app))
        later.tap()
        let waiting = card("Book a weavi", in: app)
        XCTAssert(wait(until: waiting.exists && waiting.label.contains("answer")), "its card says it needs an answer")
        waiting.tap()
        XCTAssert(question(in: app))
        XCTAssert(wait(until: field.exists && field.value as? String == "4"), "opened again with what was typed")
        let send = app.buttons["box.send"].firstMatch
        XCTAssert(reveal(send, in: app))
        send.tap()
        XCTAssert(wait(until: waiting.label.contains("Done")), "the answers went")
    }

    /// Stop This Task on a site's question: the task ends as stopped, nothing sent.
    func test112BoxStop() {
        let app = launch(.linked)
        send("Book a weaving workshop, one answer", in: app)
        XCTAssert(question(in: app))
        let stop = app.buttons["box.cancel"].firstMatch
        XCTAssert(reveal(stop, in: app))
        stop.tap()
        XCTAssert(wait(until: !stop.exists), "the sheet closed")
        XCTAssertFalse(card("Book a weavi", in: app).label.contains("Done"), "and nothing was done")
    }

    /// The approval sheet with what went into the site's forms on the way: the site's question, the answer, and whose words.
    func test113ReleaseEntered() {
        let app = launch(.linked, extra: household)
        toRelease("Book a weaving workshop for the studio, checkout", in: app)
        XCTAssert(worded(in: app), "the sheet's words: a title and its lines")
        // What the site had set may cost money, and its lines are still below: the button says how many there are, before anything's scrolled.
        let count = app.staticTexts["release.set"].firstMatch
        if !largest { XCTAssert(count.exists && count.isHittable && app.buttons["release.send"].firstMatch.isHittable, "in sight with the button") }
        shoot("113-release-entered", app)
        let said = app.descendants(matching: .any).matching(identifier: "release.entered.0").firstMatch, note = app.descendants(matching: .any).matching(identifier: "release.entered.2").firstMatch
        XCTAssert(reveal(said, in: app, seconds: 30))
        XCTAssert(said.label.contains("How many people are coming?") && said.label.contains("4") && said.label.contains("You said"), "the question, the answer, whose words")
        XCTAssert(reveal(note, in: app, seconds: 30))
        XCTAssert(note.label.contains("We can't manage stairs.") && note.label.contains("Your note"), "a note's answer says so")
        // What the site had set stands after them, under a heading that says so, and never as the person's.
        let set = app.descendants(matching: .any).matching(identifier: "release.entered.1").firstMatch
        XCTAssert(reveal(app.staticTexts["Already set by the site"].firstMatch, in: app, seconds: 30))
        XCTAssert(reach(set, in: app), "its answer is clear of the buttons")
        XCTAssert(set.label.contains("Loom hire, $6 a person") && set.label.contains("Yes") && !set.label.contains("You said") && !set.label.contains("Your note"), "an extra the site ticked, with its price")
        shoot("113-release-entered-set", app)
        XCTAssert(reveal(app.buttons["release.send"].firstMatch, in: app, seconds: 30) && app.buttons["release.send"].firstMatch.isEnabled, "nothing to agree to: the approval is on")
        XCTAssert(reveal(count, in: app, seconds: 30))
        XCTAssertEqual(count.label, "and 2 things the site had set")
        shoot("113-release-entered-end", app)
    }

    /// What the site had set and nobody asked for: before everything else where it's still there, and as one line where it was taken out.
    func test117ReleaseUnasked() {
        let app = launch(.linked, extra: household)
        toRelease("Book a weaving workshop for the studio, extras, checkout", in: app)
        XCTAssert(worded(in: app), "the sheet's words: a title and its lines")
        // The audit takes a sheet as it opens: at the largest size the rows are further down.
        shoot("117-release-unasked", app)
        let first = app.descendants(matching: .any).matching(identifier: "release.entered.0").firstMatch, out = app.descendants(matching: .any).matching(identifier: "release.entered.4").firstMatch
        let same = app.descendants(matching: .any).matching(identifier: "release.entered.1").firstMatch, words = app.descendants(matching: .any).matching(identifier: "release.line.0").firstMatch
        XCTAssert(reveal(first, in: app, seconds: 30))
        XCTAssert(first.label.contains("Wool pack, $18") && first.label.contains("Yes") && app.staticTexts["Set by the site, not by you"].firstMatch.exists, "what nobody asked for, with its price")
        if !largest { XCTAssert(words.exists && first.frame.maxY <= words.frame.minY, "above the commitment's own lines") }
        shoot("117-release-unasked-set", app)
        XCTAssert(reveal(same, in: app, seconds: 30))
        XCTAssert(same.label.contains("Set menu, $11") && same.label.contains("Taken out, but the total didn't change. The site had: Yes"), "what came out while the total stayed")
        let changed = app.descendants(matching: .any).matching(identifier: "release.entered.2").firstMatch
        XCTAssert(reveal(changed, in: app, seconds: 30))
        XCTAssert(changed.label.contains("$42.00") && changed.label.contains("The site changed this when Threshold put a choice right. Before: $35.00"), "what the site changed with it")
        XCTAssert(reveal(out, in: app, seconds: 30) && reach(out, in: app))
        XCTAssert(out.label.contains("Loom hire, $6 a person") && out.label.contains("No") && out.label.contains("Taken out for you. The site had: Yes"), "what came out, and what the site had")
        shoot("117-release-unasked-out", app)
        let count = app.staticTexts["release.set"].firstMatch
        XCTAssert(reveal(count, in: app, seconds: 30))
        XCTAssertEqual(count.label, "and 2 things the site had set")
    }

    /// What the site wants agreed to: off when the sheet opens, the approval off until each is on, a long one there to its
    /// last sentence before its switch; and a form that was sent once already says so over the button.
    func test114ReleaseAgree() {
        let app = launch(.linked, extra: household)
        toRelease("Book a weaving workshop for the studio, long terms, again, checkout", in: app)
        XCTAssert(worded(in: app), "the sheet's words: a title and its lines")
        shoot("114-release-agree", app)
        let first = app.switches["release.agree.0"].firstMatch, second = app.switches["release.agree.1"].firstMatch, approve = app.buttons["release.send"].firstMatch
        XCTAssert(reveal(first, in: app, seconds: 90))
        XCTAssertEqual(first.value as? String, "0", "never agreed to beforehand")
        if app.staticTexts["release.set"].firstMatch.exists { XCTAssertEqual(app.staticTexts["release.set"].firstMatch.label, "and 1 thing the site had set") }
        shoot("114-release-agree-first", app)
        // The audit moves the list, at the largest size far enough that the row is gone.
        XCTAssert(reach(first, in: app))
        first.switches.firstMatch.exists ? first.switches.firstMatch.tap() : first.tap()
        XCTAssert(wait(until: first.value as? String == "1"))
        let end = app.descendants(matching: .any).matching(identifier: "release.agreement.1.end").firstMatch
        XCTAssert(reveal(end, in: app, seconds: 60))
        XCTAssert(end.label.hasSuffix("That's all of the hall's terms.”"), "a long one is there to its end")
        XCTAssert(reveal(second, in: app, seconds: 30))
        XCTAssertEqual(second.value as? String, "0")
        shoot("114-release-agree-second", app)
        if approve.exists { XCTAssertFalse(approve.isEnabled, "one of two isn't agreed to: the approval is off") }
        XCTAssert(reach(second, in: app))
        second.switches.firstMatch.exists ? second.switches.firstMatch.tap() : second.tap()
        XCTAssert(wait(until: second.value as? String == "1"))
        XCTAssert(reveal(approve, in: app, seconds: 30) && wait(until: approve.isEnabled), "both agreed to: the approval is on")
        XCTAssert(app.staticTexts["release.again"].firstMatch.exists, "and it was sent once already")
        shoot("114-release-agree-end", app)
    }

    /// The longest there may be to agree to, drawn to its last word: at the usual size, since it's a hundred screens at the largest.
    func test115ReleaseAgreeLongest() throws {
        try XCTSkipIf(largest, "a hundred screens")
        let app = launch(.linked, extra: household)
        toRelease("Book a weaving workshop for the studio, very long terms, checkout", in: app)
        XCTAssert(worded(in: app), "the sheet's words: a title and its lines")
        let end = app.descendants(matching: .any).matching(identifier: "release.agreement.1.end").firstMatch
        XCTAssert(reveal(end, in: app, seconds: 90))
        XCTAssert(end.label.hasSuffix("That's all of the hall's terms.”"))
        shoot("115-release-agree-longest", app)
    }

    /// More to agree to than a sheet can show whole: nobody's asked, and the card says why and how far it got.
    func test116AgreementTooLong() {
        let app = launch(.linked, extra: household)
        send("Rent a loom that has endless terms", in: app)
        let loom = card("loom", in: app)
        XCTAssert(wait(until: loom.label.contains("The site asks you to agree to something too long to show you here. The last step wasn't taken.")), loom.label)
        shoot("116-card-too-long", app)
    }

    /// Finds `element` below or above where the sheet stands, clear of the pinned buttons: under their bar a row counts as
    /// hittable, and a tap on it falls on the bar.
    private func reach(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
        guard reveal(element, in: app, seconds: 24) || reveal(element, in: app, seconds: 60, down: true) else { return false }
        func isClear() -> Bool {
            let pinned = app.descendants(matching: .any).matching(identifier: "pinned.bar").allElementsBoundByIndex.filter(\.isHittable).map(\.frame.minY)
            return element.isHittable && element.frame.maxY <= pinned.min() ?? app.windows.firstMatch.frame.maxY
        }
        for _ in 0..<3 where !isClear() {
            app.swipeUp(velocity: .slow)
            _ = wait(seconds: 3, until: isClear())
        }
        return isClear()
    }

    // MARK: - A choice mid-task (milestone 7, A5)

    /// "Which one?": the researcher's three options, each the shop's own name, price and site.
    /// Each is looked for in turn: at the largest text size the form makes only the rows on
    /// screen.
    func test80ChoiceOpen() {
        let app = launch(.linked)
        send("Find linen shirts and let me choose", in: app)
        XCTAssert(choice(in: app))
        shoot("80-choice-open", app)
        for name in ["Linen shirt, sand", "Relaxed linen shirt, white", "Linen overshirt, olive"] {
            XCTAssert(reveal(option(name, in: app), in: app), "the option \(name)")
        }
    }

    /// A choice nothing decided and no record types (the person's review, question 5): the site's
    /// question and options in its own words, plain text cut to a set length, under Threshold's
    /// fixed words that say so. Its top is gated; at the largest sizes the frame and the question
    /// fill it and the rows below don't exist until scrolled to, so they're counted by swiping.
    func test99ChoiceSiteWords() {
        let app = launch(.linked)
        send("Book a table and let me choose the seating", in: app)
        let frame = app.descendants(matching: .any).matching(identifier: "choice.siteWords").firstMatch
        XCTAssert(frame.waitForExistence(timeout: 8) && frame.label.contains("in its own words"), "Threshold's fixed words over the site's")
        XCTAssert(app.staticTexts.matching(identifier: "choice.question").firstMatch.label == "Seating", "the page's question")
        shoot("99-choice-site-words", app)
        XCTAssertEqual(counted(in: app), 3, "the site's three options")
        let cut = app.buttons.matching(NSPredicate(format: "identifier == 'choice.option' AND label ENDSWITH '…'")).firstMatch
        XCTAssert(reveal(cut, in: app, seconds: 30), "the long option cut, ending in an ellipsis")
    }

    /// A choice of more options than the sheet holds (milestone 9, C3): twelve, then a row that says how
    /// many others there are and brings them on, and from there back to the first.
    func test99ChoiceParts() {
        let app = launch(.linked)
        send("Buy something for the garden and let me choose a kind", in: app)
        XCTAssert(choice(in: app))
        let first = options(in: app).firstMatch.label
        shoot("99-choice-parts", app)
        let others = app.buttons.matching(identifier: "choice.others").firstMatch
        XCTAssert(reveal(others, in: app, seconds: 30), "a row for the others, under the twelve")
        XCTAssert(others.label.contains("3") && others.label.hasSuffix("Options"), "it says how many: \(others.label)")
        // The sheet's bar can cover the row, where it counts as hittable and a tap doesn't reach it.
        let bar = app.descendants(matching: .any).matching(identifier: "pinned.bar")
        func clear() -> Bool {
            app.swipeUp()
            return wait(until: others.frame.maxY <= bar.allElementsBoundByIndex.map(\.frame.minY).min() ?? 0)
        }
        XCTAssert(clear(), "the row clear of the bar")
        shoot("99-choice-parts-others", app)
        XCTAssert(clear(), "and after the picture's audit, which can move the list")
        let row = others.label
        others.tap()
        // The sheet is back at its top, where the largest text size shows neither the three rows nor
        // the one under them until scrolled to.
        let back = app.buttons.matching(identifier: "choice.others").firstMatch
        XCTAssert(wait(until: !back.exists || back.label != row), "the others in their place")
        XCTAssert(options(in: app).firstMatch.waitForExistence(timeout: 3) && options(in: app).firstMatch.label != first, "not the first twelve again")
        XCTAssertEqual(counted(in: app), 3, "the last three")
        XCTAssert(reveal(back, in: app, seconds: 30) && back.label.contains("12"), "and a row for the twelve before them")
        shoot("99-choice-parts-second", app)
        XCTAssert(reveal(back, in: app, seconds: 30))
        back.tap()
        XCTAssert(wait(until: options(in: app).firstMatch.exists && options(in: app).firstMatch.label == first), "round to the first again")
    }

    /// Away from Threshold, in the app switcher, the options can't be read: the sheet is there, its
    /// rows are covered (milestone 9). In front they are read first, as the control. The largest
    /// text size shows no row unscrolled, so this one is for the others.
    func test77ChoiceAway() throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["MOMENTS_PASS"] == "ax")
        let app = launch(.linked)
        send("Find linen shirts and let me choose", in: app)
        XCTAssert(choice(in: app))
        settle(app)
        let front = read(app.screenshot())
        XCTAssert(front.contains("relaxed") && front.contains("overshirt"), "in front the rows are read")
        let edge = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.999))
        edge.press(forDuration: 0.05, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)),
                   withVelocity: .slow, thenHoldForDuration: 1.5)
        Thread.sleep(forTimeInterval: 1)
        let away = XCUIScreen.main.screenshot(), words = read(away)
        let shot = XCTAttachment(screenshot: away)
        shot.name = "77-choice-away"
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssert(words.contains("which one"), "the sheet is in the app switcher")
        XCTAssertFalse(words.contains("relaxed") || words.contains("overshirt") || words.contains("sand"), "and none of its rows is read")
        XCUIDevice.shared.press(.home)
    }

    /// A site's address keeps its characters at the largest text size, where the system breaks a long
    /// one with a hyphen it doesn't have, wherever this iPhone draws one: a title, a sheet's footer, a
    /// choice's header, and a card's line and block. What's read aloud is the plain line, with
    /// no character added.
    func test99Address() {
        let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL", "-ThresholdWordingFallback"]
        func keeps(_ name: String, _ words: String, _ address: String, below top: CGFloat = 0, in app: XCUIApplication) {
            let line = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
            func inView() -> Bool { line.exists && line.frame.minY >= top && line.frame.maxY <= app.frame.maxY }
            // Down, then up: the last screen's audit left the list where its own checks did.
            func whole() -> Bool {
                for way: CGFloat in [-150, 150] {
                    for _ in 0..<40 where !inView() { drag(app, by: line.exists && line.frame.minY < top ? 150 : way) }
                }
                return inView()
            }
            _ = line.waitForExistence(timeout: 8)
            XCTAssert(whole(), "\(name): “\(words)”, read aloud")
            XCTAssertFalse(line.label.unicodeScalars.contains("\u{200B}"), "\(name): nothing added")
            settle(app)
            let drawn = read(line.screenshot()).filter { !$0.isWhitespace }
            shoot("99-address-\(name)", app)
            XCTAssert(drawn.contains(address), "\(name), as it's drawn: \(drawn)")
        }
        let site = "auction.threshold.test"
        var app = launch(.linked, extra: household + largest, environment: [
            "THRESHOLD_FIXTURE_CHECKOUT": #"{"url":"http://\#(site)","fields":["name","email"],"commitment":{"facts":[{"label":"Lot","origin":"chosen","text":"Walnut desk"}]}}"#])
        send("Bid on the walnut desk, checkout", in: app)
        keeps("title", "Approve this at \(site)?", site, in: app)
        keeps("footer", "They go straight to \(site) from a fresh browser on your Mac.", site, in: app)
        app.terminate()

        app = launch(.linked, extra: largest)
        send("Find linen shirts and let me choose", in: app)
        keeps("options", "Options at shop.threshold.test", "shop.threshold.test", in: app)
        app.terminate()

        app = launch(.linked, extra: household + largest)
        send("Check the bill: find out the direct debit day", in: app)
        let found = card("Check the bi", in: app)
        XCTAssert(wait(until: found.label.contains("Found at brook-help.threshold.test")), found.label)
        XCTAssert(reveal(found, in: app))
        found.tap()
        // Under the bar a line shows blurred, and can't be read.
        let bar = app.navigationBars.firstMatch.frame.maxY
        keeps("line", "Found at brook-help.threshold.test", "brook-help.threshold.test", below: bar, in: app)
        keeps("block", "Found on brook-help.threshold.test", "brook-help.threshold.test", below: bar, in: app)
    }

    /// What a screenshot's text says, read by Vision, in small letters.
    private func read(_ shot: XCUIScreenshot) -> String {
        guard let image = shot.image.cgImage else { return "" }
        let request = VNRecognizeTextRequest()
        request.usesLanguageCorrection = false
        try? VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ").lowercased()
    }

    /// A choice still open before the run (milestone 9): the mark on the answer the person's note
    /// points to. Tapped, it shows the note from this iPhone's vault and sends nothing; the note's
    /// words are on the screen only then. At the largest sizes the rows don't exist until scrolled
    /// to, so the sheet's own frame is waited for, and its top is what's gated there.
    func test78ChoiceNote() {
        let app = launch(.linked, extra: household)
        send("Order the blanket and let me choose before it starts", in: app)
        XCTAssert(app.descendants(matching: .any).matching(identifier: "choice.siteWords").firstMatch.waitForExistence(timeout: 8))
        let marks = app.buttons.matching(identifier: "choice.mark.note"), note = app.staticTexts.matching(identifier: "choice.note").firstMatch
        shoot("78-choice-note", app)
        XCTAssert(reveal(marks.firstMatch, in: app, seconds: 30), "the answer a note points to is marked")
        XCTAssertEqual(marks.count, 1, "and no other")
        XCTAssertEqual(marks.firstMatch.label, "Your note", "the mark's words, and what VoiceOver says of it")
        XCTAssertFalse(note.exists, "the note itself isn't shown yet")
        marks.firstMatch.tap()
        XCTAssert(note.waitForExistence(timeout: 5) && note.label.contains("budget"), "the note, from this iPhone's vault")
        XCTAssert(options(in: app).firstMatch.exists, "and nothing is sent: the choice stays")
        shoot("78-choice-note-shown", app)
    }

    /// Two notes that disagree, each answer marked (milestone 9).
    func test79ChoiceNotesDisagree() {
        let app = launch(.linked, extra: household)
        send("Order the blanket, both answers marked, and let me choose before it starts", in: app)
        XCTAssert(app.descendants(matching: .any).matching(identifier: "choice.siteWords").firstMatch.waitForExistence(timeout: 8))
        let marks = app.buttons.matching(identifier: "choice.mark.note")
        shoot("79-choice-notes-disagree", app)
        XCTAssert(reveal(marks.firstMatch, in: app, seconds: 30), "the answers the notes point to are marked")
        XCTAssertEqual(counted(in: app), 3, "all three answers are there, none picked for the person")
    }

    /// Who the ask means by what they are to the person (milestone 9, B2): the site's own names under
    /// the ask, and the one a note about them points to marked. The person's tap decides.
    func test76ChoiceWho() {
        let app = launch(.linked, extra: household)
        send("Book a court with my partner and let me choose before it starts", in: app)
        XCTAssert(app.descendants(matching: .any).matching(identifier: "choice.siteWords").firstMatch.waitForExistence(timeout: 8))
        let marks = app.buttons.matching(identifier: "choice.mark.note"), note = app.staticTexts.matching(identifier: "choice.note").firstMatch
        shoot("76-choice-who", app)
        XCTAssert(reveal(marks.firstMatch, in: app, seconds: 30), "the name a note points to is marked")
        XCTAssertEqual(marks.count, 1, "and no other")
        marks.firstMatch.tap()
        XCTAssert(note.waitForExistence(timeout: 5) && note.label.contains("my partner"), "the note, from this iPhone's vault")
        shoot("76-choice-who-shown", app)
        XCTAssertEqual(counted(in: app), 3, "all three names are there, none picked for the person")
    }

    /// A time past one ask's rows (milestone 9, C2): the day first, each row the site's date in
    /// this iPhone's words.
    func test97ChoiceDays() {
        let app = launch(.linked)
        send("Book an eye test and let me choose a time", in: app)
        XCTAssert(choice(in: app))
        XCTAssert(wait(until: options(in: app).count == 2), "two days")
        shoot("97-choice-days", app)
    }

    /// Then the day's times, each the site's window in this iPhone's words. They're counted as
    /// each is scrolled to: at the largest text size the form makes only the rows on screen.
    func test98ChoiceTimes() {
        let app = launch(.linked)
        send("Book an eye test and let me choose a time", in: app)
        XCTAssert(choice(in: app))
        let day = options(in: app).element(boundBy: 0)
        XCTAssert(reveal(day, in: app))
        let picked = day.label
        day.tap()
        XCTAssert(wait(until: options(in: app).firstMatch.exists && options(in: app).firstMatch.label != picked), "the day's times replace the days")
        shoot("98-choice-times", app)
        XCTAssertEqual(counted(in: app), 3, "the day's three times")
    }

    /// A row that held one of the person's details never shows, and the footer, under the rows,
    /// counts it.
    func test81ChoiceHeld() {
        let app = launch(.linked)
        send("Find linen shirts, choose, held", in: app)
        XCTAssert(choice(in: app))
        shoot("81-choice-held", app)
        XCTAssert(reveal(option("Relaxed linen shirt, white", in: app), in: app), "the second option")
        XCTAssert(reveal(app.descendants(matching: .any)["choice.dropped"].firstMatch, in: app), "the footer counts the dropped row")
        XCTAssertFalse(option("Linen overshirt", in: app).exists, "the row the tripwire dropped isn't shown")
    }

    /// One tap sends the pick, the sheet goes, and the buyer finishes the task.
    func test82ChoicePicked() {
        let app = launch(.linked)
        send("Find linen shirts and let me choose", in: app)
        XCTAssert(choice(in: app))
        let option = options(in: app).element(boundBy: 1)
        XCTAssert(reveal(option, in: app))
        option.tap()
        XCTAssert(wait(until: !options(in: app).firstMatch.exists), "the sheet goes")
        XCTAssert(reveal(card("Done", in: app), in: app), "the buyer finished the task")
        shoot("82-choice-picked", app)
    }

    /// Not Now: the card says the task needs an answer, and a tap on it opens the choice again.
    func test83ChoicePutOff() {
        let app = launch(.linked)
        send("Find linen shirts and let me choose", in: app)
        XCTAssert(choice(in: app))
        let notNow = app.buttons["choice.notNow"]
        XCTAssert(reveal(notNow, in: app))
        notNow.tap()
        let waiting = card("Needs an answer", in: app)
        XCTAssert(reveal(waiting, in: app), "the card says it needs an answer")
        shoot("83-choice-put-off", app)
        waiting.tap()
        XCTAssert(choice(in: app), "the card opens the choice again")
    }

    func test84ChoiceExpired() {
        let app = launch(.linked, extra: ["-ThresholdFixtureWindow", "6"])
        send("Find linen shirts and let me choose", in: app)
        XCTAssert(choice(in: app))
        XCTAssert(app.buttons["choice.done"].waitForExistence(timeout: 12), "the choice timed out, and the sheet says so")
        shoot("84-choice-expired", app)
    }

    func test85ChoiceWithdrawn() {
        let app = launch(.linked)
        send("Find linen shirts, choose, withdraw", in: app)
        XCTAssert(choice(in: app))
        XCTAssert(app.buttons["choice.done"].waitForExistence(timeout: 8), "the Mac withdrew it, and the sheet says so")
        shoot("85-choice-withdrawn", app)
    }

    /// A split task's card: one row per role, the person's pick between them, and a block per
    /// agent titled by its role and engine. On one shop, the control, no line says what no one
    /// learned; the buyer's block says it saw only the pick.
    func test86ChoiceCard() {
        let app = launch(.linked)
        let researcher = pickAndOpen("Find linen shirts and let me choose", in: app)
        shoot("86-choice-card", app)
        // After the shot, which stays unscrolled: at the largest sizes the row is below the fold.
        XCTAssert(reveal(researcher, in: app, seconds: 30), "the researcher's row, by its role and engine")
        let buyer = app.descendants(matching: .any).matching(identifier: "detail.agent").matching(NSPredicate(format: "label CONTAINS %@", "Buyer")).firstMatch
        XCTAssert(reveal(buyer, in: app, seconds: 30), "the buyer's block, titled by its role")
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "detail.apart").matching(NSPredicate(format: "label CONTAINS %@", "address")).firstMatch.exists,
                       "on one shop the ledger's line is withheld")
    }

    /// On two shops the ledger's rule held: the card says no one learned both the address and
    /// what was looked at, and what each part never saw.
    func test87ChoiceCardApart() {
        let app = launch(.linked)
        _ = pickAndOpen("Find linen shirts on two shops, choose", in: app)
        let apart = app.descendants(matching: .any).matching(identifier: "detail.apart")
        // At the largest sizes two agents' briefs come first, ten lines or more each.
        XCTAssert(reveal(apart.firstMatch, in: app, seconds: 90), "what was kept apart")
        XCTAssert(reveal(apart.element(boundBy: 1), in: app, seconds: 20), "both of its lines")
        XCTAssert(apart.element(boundBy: 0).label.contains("No one learned both your address"), "the ledger's line")
        shoot("87-choice-card-apart", app)
    }

    /// A sent message's reply (milestone 7, A7): the card says who replied and when, never the
    /// words, with Reply beside it. Shot unscrolled: at the largest sizes the row is below.
    func test88MessageReplied() {
        let app = launch(.linked)
        openSentMessage(in: app)
        shoot("88-message-replied", app)
        XCTAssert(reveal(app.buttons["detail.reply"], in: app, seconds: 30), "Reply, beside the reply's row")
        XCTAssert(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "A reply came at")).firstMatch.exists, "that a reply came, and when")
    }

    /// Reply opens the composer on the thread: it says what it replies to, the reply is a new
    /// task, and the reply's card names the task it went on, so the thread crossed the link.
    func test89ReplyComposer() {
        let app = launch(.linked)
        openSentMessage(in: app)
        let reply = app.buttons["detail.reply"]
        XCTAssert(reveal(reply, in: app, seconds: 30))
        reply.tap()
        let replying = app.descendants(matching: .any)["task.replying"].firstMatch
        XCTAssert(replying.waitForExistence(timeout: 5), "the composer says what it replies to")
        XCTAssert(replying.label.contains("In reply to"), replying.label)
        shoot("89-reply-composer", app)
        send("Reply to Ash: see you at eight, message", in: app)
        XCTAssert(wait(until: !replying.exists), "the send ends the reply")
        let answer = card("Reply to Ash", in: app)
        XCTAssert(wait(until: answer.label.contains("Done")))
        XCTAssert(reveal(answer, in: app, down: true))
        answer.tap()
        let thread = app.descendants(matching: .any)["detail.thread"].firstMatch
        XCTAssert(reveal(thread, in: app, seconds: 30), "the reply's card names its thread")
        XCTAssert(thread.label.contains("Message Ash"), thread.label)
    }

    /// Sends a message that Ash replies to, and opens its card once done.
    private func openSentMessage(in app: XCUIApplication) {
        send("Message Ash that I'm running late, replied", in: app)
        let sent = card("Message Ash", in: app)
        XCTAssert(wait(until: sent.label.contains("Done")))
        XCTAssert(reveal(sent, in: app))
        sent.tap()
        XCTAssert(app.descendants(matching: .any)["detail.happened"].firstMatch.waitForExistence(timeout: 5))
        XCTAssert(written(in: app), "the card's words are written")
    }

    /// Sends a "choose" task, picks its first option, and opens its card once done; returns What
    /// happened's researcher row.
    private func pickAndOpen(_ task: String, in app: XCUIApplication) -> XCUIElement {
        send(task, in: app)
        XCTAssert(choice(in: app))
        let option = options(in: app).firstMatch
        XCTAssert(reveal(option, in: app))
        option.tap()
        let done = card(String(task.prefix(12)), in: app)
        XCTAssert(wait(until: done.label.contains("Done")))
        XCTAssert(reveal(done, in: app))
        done.tap()
        XCTAssert(app.descendants(matching: .any)["detail.happened"].firstMatch.waitForExistence(timeout: 5))
        XCTAssert(written(in: app), "the card's words are written")
        return app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Researcher")).firstMatch
    }

    /// The choice sheet's rows.
    private func options(in app: XCUIApplication) -> XCUIElementQuery {
        app.buttons.matching(identifier: "choice.option")
    }

    /// The choice sheet's row whose label holds `name`.
    private func option(_ name: String, in app: XCUIApplication) -> XCUIElement {
        options(in: app).matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
    }

    private func choice(in app: XCUIApplication) -> Bool {
        options(in: app).firstMatch.waitForExistence(timeout: 8)
    }

    /// The choice sheet's rows, by their labels, counted as each is scrolled to: at the largest
    /// text sizes a lazy form makes only the rows on screen. It swipes until a swipe shows no
    /// row it hadn't seen.
    private func counted(in app: XCUIApplication, swipes: Int = 6) -> Int {
        var seen = Set(options(in: app).allElementsBoundByIndex.map(\.label))
        for _ in 0..<swipes {
            app.swipeUp(velocity: .slow)
            RunLoop.current.run(until: Date().addingTimeInterval(1.2))
            let now = Set(options(in: app).allElementsBoundByIndex.map(\.label))
            guard !now.isSubset(of: seen) else { break }
            seen.formUnion(now)
        }
        return seen.count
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
        toRelease("Order a t-shirt and two totes for the studio, checkout", in: app)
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
        XCTAssert(wait(until: card("cast iron pan", in: app).label.contains("reference 1000")))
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

    /// Until the screen has stopped changing, so a sheet still sliding in or text still fading
    /// isn't audited: two screenshots a quarter second apart alike (a countdown ticks once a
    /// second), within 4 seconds.
    private func settle(_ app: XCUIApplication) {
        var last = app.screenshot().pngRepresentation
        let deadline = Date().addingTimeInterval(4)
        while Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            let next = app.screenshot().pngRepresentation
            if next == last { break }
            last = next
        }
    }

    /// An audit issue's element, read once: none named, gone from the tree before it was read,
    /// or as it was then.
    enum Read {
        case none
        case lost
        case found(any XCUIElementSnapshot)
    }

    static func read(_ element: XCUIElement?) -> Read {
        guard let element else { return .none }
        guard let snapshot = try? element.snapshot() else { return .lost }
        return .found(snapshot)
    }

    /// What a screen's audit does with its lost elements (C5, milestone 9): none, nothing; one
    /// in the first run, the audit once more; a loss in that rerun, or more than one in the
    /// first run, fails the screen, each lost element an issue.
    enum Loss: Equatable {
        case none
        case rerun
        case fail(Int)
    }

    static func afterLoss(_ lost: Int, inRerun: Bool) -> Loss {
        if lost == 0 { return .none }
        if lost == 1, !inRerun { return .rerun }
        return .fail(lost)
    }

    /// Without `settled`, at once: a sheet that says one thing for a moment is gone before the largest
    /// text has settled, and the audit after it reads the screen behind.
    private func shoot(_ name: String, _ app: XCUIApplication, settled: Bool = true) {
        if settled { settle(app) }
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
        // 2026-12-09: a card's time, straddling the bar's bottom edge). Such a row is cut by the
        // top edge, below, and stands as a warning only on its control: an excused issue with
        // no row audited in full view is unproven (milestone 8, B4).
        let bar = app.navigationBars.firstMatch.exists ? app.navigationBars.firstMatch.frame : .null
        // The same blur sits at the screen's bottom edge: a row the edge cuts, its frame running
        // past the screen's bottom bound, is scrolled content too (86 at the default size,
        // milestone 8, B3: a card's longer line moved its next row onto the edge). Only such a
        // row, never one wholly on screen near the edge or under the home indicator; and on a
        // gated screen the warning stands only if the same row, scrolled fully into view,
        // passes contrast there (`edgeControl`). The top edge likewise: a row scrolled up under
        // the bar, wholly inside it or reaching above it into the status bar (35 at the default
        // size, milestone 8, B4: the brief's heading, under the bar's blur), never one of the
        // bar's own title and buttons, which are judged as any element is.
        let window = app.windows.firstMatch.exists ? app.windows.firstMatch.frame : .null
        let barOwn = bar.isNull ? [] : app.navigationBars.firstMatch.descendants(matching: .any).allElementsBoundByIndex.map(\.frame)
        // A sheet's pinned buttons, and the home's composer, sit on an opaque bar ("pinned.bar")
        // that the list scrolls beneath: on 27.0 the audit judged a row running under the bar's
        // top edge by the bar's pixels (68 at the largest size, milestones 7 and 8: the declined
        // grant's 21:1 text, its frame under Done). Such a row is cut by the bar's edge, as by
        // the screen's, with the same control; the bar's own buttons lie inside it. Only a bar in
        // front, that a tap reaches: under a sheet, the home's composer stays in the tree (68 at
        // the largest size: its bar's top at 573 points, behind the sheet's at 726).
        let pinned = app.descendants(matching: .any).matching(identifier: "pinned.bar").allElementsBoundByIndex.filter(\.isHittable).map(\.frame)
        // The system keyboard isn't Threshold's: its suggestion bar's empty slots are buttons
        // with no description (02 on an erased Simulator, milestone 7, A9). The bar is the
        // system's `SystemInputAssistantView`, beside the keys' `Keyboard` element, not inside its
        // frame. An issue on an element wholly inside those two is a warning, and counted.
        let keyboard = [app.keyboards.firstMatch, app.otherElements["SystemInputAssistantView"]]
            .filter(\.exists).map(\.frame).reduce(CGRect.null) { $0.union($1) }.insetBy(dx: -1, dy: -1)
        var issues: [String] = []
        var failing = 0
        var onKeyboard = 0
        var lost = 0
        var cut: [Row] = []
        func audit(_ types: XCUIAccessibilityAuditType) {
            do {
                try app.performAccessibilityAudit(for: types) { issue in
                    // The element read once, as the audit named it (C5, milestone 9): on 27.2 in
                    // dark an issue's element could leave the tree before its frame was read
                    // (test30, milestone 8). Such an issue is lost: counted, and never judged by
                    // a frame rule, warning or edge.
                    let read: (any XCUIElementSnapshot)?
                    switch Self.read(issue.element) {
                    case .none: read = nil
                    case .found(let snapshot): read = snapshot
                    case .lost:
                        lost += 1
                        issues.append("lost, \(Self.name(issue.auditType)): \(issue.compactDescription) [its element left the tree before it was read]")
                        return true
                    }
                    // The element by its type, identifier and frame in points: never its label.
                    let element = read.map { element in
                        let frame = element.frame.integral
                        return "\(Self.name(element.elementType))\(element.identifier.isEmpty ? "" : " \(element.identifier)") at \(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))×\(Int(frame.height))"
                    } ?? "no element"
                    let other = (issue.auditType == .contrast && issue.compactDescription.localizedCaseInsensitiveContains("nearly"))
                        || (!largest && issue.auditType == .dynamicType && issue.compactDescription.localizedCaseInsensitiveContains("partially"))
                        // A control that's off, such as Send before each part is answered: WCAG's
                        // contrast minimum exempts inactive components.
                        || (issue.auditType == .contrast && read?.isEnabled == false)
                    let bottom = !other && issue.auditType == .contrast && !window.isNull
                        && (read.map { $0.frame.minY < window.maxY && $0.frame.maxY > window.maxY } ?? false)
                    let top = !other && !bottom && issue.auditType == .contrast && !bar.isNull
                        && (read.map { element in element.frame.minY < bar.maxY && !barOwn.contains(element.frame) } ?? false)
                    let under = !other && !bottom && !top && issue.auditType == .contrast
                        && (read.map { element in pinned.contains { element.frame.minY < $0.minY && element.frame.maxY > $0.minY } } ?? false)
                    let edge = bottom || top || under
                    if edge, let read { cut.append(Row(type: read.elementType, identifier: read.identifier, label: read.label, above: top)) }
                    let warning = other || edge
                    let keyboards = !warning && !keyboard.isNull && (read.map { keyboard.contains($0.frame) } ?? false)
                    if keyboards { onKeyboard += 1 }
                    issues.append("\(warning || keyboards ? "warning, " : "")\(bottom ? "cut by the bottom edge, " : top ? "cut by the top edge, " : under ? "cut by the pinned bar's edge, " : "")\(keyboards ? "the system keyboard's, " : "")\(Self.name(issue.auditType)): \(issue.compactDescription) [\(element)]")
                    if !warning && !keyboards { failing += 1 }
                    // Every issue is taken here, so the report is attached before the screen fails.
                    return true
                }
            } catch {
                issues.append("the audit didn't run: \(error)")
            }
        }
        // Contrast first, on its own, on the screen as shot; then the rest. Contrast reads
        // pixels, and the other checks move the screen under it: in one audit of all of them,
        // the Dynamic Type check regrows the text and the list scrolls, so contrast read rows
        // in motion (35, milestone 8, B4: a row mid-screen failed, the list 65 points off when
        // the audit ended, and passed on its own; 86: a row the bottom edge cut, its element
        // lost, twice, where contrast alone placed it).
        audit(.contrast)
        audit(XCUIAccessibilityAuditType.all.subtracting(.contrast))
        // A lost element (C5): one reruns the screen's audit once, from the start, on the screen
        // settled again; a loss in the rerun, or a second one in the first run, fails the screen.
        switch Self.afterLoss(lost, inRerun: false) {
        case .none: break
        case .fail(let count): failing += count
        case .rerun:
            issues.append("rerun: an element was lost, so the audit runs once more from the start; the lines above don't count")
            failing = 0
            onKeyboard = 0
            lost = 0
            cut = []
            settle(app)
            audit(.contrast)
            audit(XCUIAccessibilityAuditType.all.subtracting(.contrast))
            if case .fail(let count) = Self.afterLoss(lost, inRerun: true) { failing += count }
        }
        if onKeyboard > 0 {
            issues.append("warning, the system keyboard: \(onKeyboard) issue(s) on its own elements made warnings")
        }
        // Last, as its drags move the screen: the other checks after them found text clipped
        // where none was on the screen as shot (86 in light and dark, milestone 8, B4).
        if strict, !cut.isEmpty {
            let control = edgeControl(cut, in: app, window: window, bar: bar, pinned: pinned)
            issues += control.lines
            failing += control.failing
        }
        let report = XCTAttachment(string: issues.isEmpty ? "no issues" : issues.joined(separator: "\n"))
        report.name = "\(name)-audit"
        report.lifetime = .keepAlways
        add(report)
        if strict, failing > 0 {
            XCTFail("\(name): \(failing) accessibility audit issue(s); the report is \(name)-audit")
        }
    }

    /// An element the audit judged, by what finds it again after a scroll: its type, its
    /// identifier and its label, and whether the top edge cut it. The label stays in memory and
    /// is never written to a report.
    private struct Row {
        let type: XCUIElement.ElementType
        let identifier: String
        let label: String
        let above: Bool

        init(_ element: XCUIElement, above: Bool) {
            self.init(type: element.elementType, identifier: element.identifier, label: element.label, above: above)
        }

        init(type: XCUIElement.ElementType, identifier: String, label: String, above: Bool) {
            self.type = type
            self.identifier = identifier
            self.label = label
            self.above = above
        }

        func find(in app: XCUIApplication) -> XCUIElement {
            app.descendants(matching: type).matching(NSPredicate(format: "identifier == %@ AND label == %@", identifier, label)).firstMatch
        }
    }

    /// The control for a row the bottom or the top edge cut, or a pinned bar's (milestone 8, B4),
    /// one line for each row, and a row it doesn't audit in full view fails
    /// (`testEdgeControlFailsUnprovenRows`): each is dragged to just under the bar, or as far as
    /// the content goes, clear of the edges' blur, the bar and any pinned bar's top, and audited
    /// for contrast with no edge warning; then
    /// the screen is dragged back by what the row moved. A row failing there is a real contrast
    /// bug, and fails the screen. The drags start on the content, as `drag`'s do: 60 in dark had a
    /// row under the pinned buttons, at the screen's bottom edge, that stayed there while drags
    /// started on the buttons.
    private func edgeControl(_ rows: [Row], in app: XCUIApplication, window: CGRect, bar: CGRect, pinned: [CGRect]) -> (lines: [String], failing: Int) {
        var lines: [String] = []
        var failing = 0
        let top = bar.isNull ? window.minY : bar.maxY
        let bottom = min(window.maxY - 100, pinned.map(\.minY).filter { $0 > top }.min() ?? window.maxY)
        for row in rows {
            let element = row.find(in: app)
            // The other checks can move the list from under a cut row (35 at the largest size:
            // the row the top edge cut was gone from the tree after them): look toward the edge
            // that cut it, then the other way, a quarter screen at a time.
            var looked = 0
            while !element.exists, looked < 16 {
                drag(app, by: (row.above == (looked < 8) ? 1 : -1) * window.height / 4)
                RunLoop.current.run(until: Date().addingTimeInterval(0.8))
                looked += 1
            }
            guard element.exists else {
                lines.append("the edge's control: a cut row wasn't found again; failed")
                failing += 1
                continue
            }
            // A quarter screen at a time, holding at the end so nothing coasts, until the row's
            // top is 60 points under the bar or the content stops; each move as the row made it,
            // to go back by.
            var moves: [CGFloat] = []
            for _ in 0..<6 {
                let now = element.frame
                let off = now.minY - (top + 60)
                guard abs(off) > 10 else { break }
                drag(app, by: off > 0 ? -min(off, window.height / 4) : min(-off, window.height / 4))
                RunLoop.current.run(until: Date().addingTimeInterval(0.8))
                let moved = element.frame.minY - now.minY
                guard abs(moved) >= 1 else { break }
                moves.append(moved)
            }
            let frame = element.frame
            guard frame.minY >= top, frame.maxY <= bottom else {
                lines.append("the edge's control: a cut row couldn't be brought fully into view (at \(Int(frame.minY)) to \(Int(frame.maxY)), clear from \(Int(top)) to \(Int(bottom)), pinned bars at \(pinned.map { "\(Int($0.minY))" }.joined(separator: ", ")); \(Int(window.height)) high); failed")
                failing += 1
                continue
            }
            var found: [String] = []
            do {
                try app.performAccessibilityAudit(for: .contrast) { issue in
                    // An issue on the row, or on what holds it: overlapping half the smaller. One
                    // whose element was lost can't be placed, so it fails the control (C5).
                    let judged: any XCUIElementSnapshot
                    switch Self.read(issue.element) {
                    case .none: return true
                    case .lost:
                        found.append("lost: \(issue.compactDescription)")
                        return true
                    case .found(let snapshot): judged = snapshot
                    }
                    let overlap = judged.frame.intersection(frame)
                    let smaller = min(judged.frame.width * judged.frame.height, frame.width * frame.height)
                    guard !overlap.isNull, overlap.width * overlap.height >= smaller / 2 else { return true }
                    let warning = issue.compactDescription.localizedCaseInsensitiveContains("nearly") || judged.isEnabled == false
                    if !warning { found.append("contrast: \(issue.compactDescription)") }
                    return true
                }
            } catch {
                found.append("the audit didn't run: \(error)")
            }
            let place = "\(Self.name(row.type))\(row.identifier.isEmpty ? "" : " \(row.identifier)") at \(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))×\(Int(frame.height))"
            if found.isEmpty {
                lines.append("control, passed: the cut row in full view passes contrast [\(place)]")
            } else {
                lines.append("the edge's control failed in full view, \(found.joined(separator: "; ")) [\(place)]")
                failing += found.count
            }
            // Back where the shot was, for the audit's other checks and the test's next steps.
            for move in moves.reversed() {
                drag(app, by: -move)
                RunLoop.current.run(until: Date().addingTimeInterval(0.8))
            }
        }
        return (lines, failing)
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

    // MARK: - The edges' control (milestone 8, B4)

    /// An edge's excused contrast stands only on its row audited in full view: a row the control
    /// doesn't find, or can't bring clear of the edges, fails the screen, never passes or is
    /// skipped. The home, empty, has nothing to scroll.
    func testEdgeControlFailsUnprovenRows() {
        let app = launch(.linked)
        // The composer's line, the last on the screen at every text size: the field above it
        // rises clear of the bottom at the largest.
        let line = app.staticTexts["task.line"]
        XCTAssert(line.waitForExistence(timeout: 5))
        let window = app.windows.firstMatch.frame
        XCTAssertGreaterThan(line.frame.maxY, window.maxY - 100, "the line sits in the bottom's 100 points")
        // The composer's pinned bar is found by its identifier, its line inside it by its own: the
        // audit takes the bar's edge from it.
        let bar = app.descendants(matching: .any).matching(identifier: "pinned.bar").allElementsBoundByIndex.filter(\.isHittable).map(\.frame)
        XCTAssertEqual(bar.count, 1)
        XCTAssert(bar.allSatisfy { $0.contains(line.frame) }, "the line lies inside the bar")
        // Not there: looked for both ways, then failed.
        let lost = edgeControl([Row(type: .staticText, identifier: "edge.none", label: UUID().uuidString, above: true)], in: app, window: window, bar: .null, pinned: bar)
        XCTAssertEqual(lost.failing, 1)
        XCTAssertEqual(lost.lines, ["the edge's control: a cut row wasn't found again; failed"])
        // There, but held at the screen's bottom, inside the pinned bar under the cards.
        let held = edgeControl([Row(line, above: false)], in: app, window: window, bar: .null, pinned: bar)
        XCTAssertEqual(held.failing, 1)
        XCTAssertEqual(held.lines.count, 1)
        XCTAssert(held.lines.allSatisfy { $0.hasPrefix("the edge's control: a cut row couldn't be brought fully into view") && $0.hasSuffix("; failed") }, "\(held.lines)")
    }

    // MARK: - A lost element (C5, milestone 9)

    /// An issue's element that isn't in the tree reads as lost, never as an element with a
    /// frame for a rule to judge; one lost element reruns the audit once, and a second loss fails.
    func testLostElementRerunsOnceThenFails() {
        let app = launch(.linked)
        let line = app.staticTexts["task.line"]
        XCTAssert(line.waitForExistence(timeout: 5))
        guard case .found(let snapshot) = Self.read(line) else { return XCTFail("the composer's line, on the screen, reads as found") }
        XCTAssertEqual(snapshot.identifier, "task.line")
        guard case .lost = Self.read(app.staticTexts["edge.none"]) else { return XCTFail("an element not in the tree reads as lost") }
        guard case .none = Self.read(nil) else { return XCTFail("an issue with no element reads as none") }
        XCTAssertEqual(Self.afterLoss(0, inRerun: false), .none)
        XCTAssertEqual(Self.afterLoss(1, inRerun: false), .rerun)
        XCTAssertEqual(Self.afterLoss(2, inRerun: false), .fail(2))
        XCTAssertEqual(Self.afterLoss(0, inRerun: true), .none)
        XCTAssertEqual(Self.afterLoss(1, inRerun: true), .fail(1))
    }

    // MARK: - Helpers

    private enum Fixture: String {
        case linked
        case unreachable
    }

    private func launch(_ fixture: Fixture, extra: [String] = [], environment: [String: String] = [:]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-ThresholdFixture", fixture.rawValue, "-ThresholdFixtureFresh"] + extra
        app.launchEnvironment.merge(environment) { _, given in given }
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

    /// Sends `task`, which asks for the release, and waits for its sheet.
    private func toRelease(_ task: String, in app: XCUIApplication) {
        send(task, in: app)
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

    /// Opens `card` with a tap where it's on screen, and waits for its detail: at the largest
    /// sizes a card can run taller than the screen, its middle above the top, where a tap opens
    /// nothing (36 on 27.0, the clinic's card).
    private func open(_ card: XCUIElement, in app: XCUIApplication) {
        let window = app.windows.firstMatch.frame
        let bar = app.navigationBars.firstMatch
        let top = bar.exists ? bar.frame.maxY : window.minY
        let pinned = app.descendants(matching: .any).matching(identifier: "pinned.bar").allElementsBoundByIndex.filter(\.isHittable).map(\.frame.minY)
        let bottom = pinned.filter { $0 > top }.min() ?? window.maxY
        let shown = card.frame.intersection(CGRect(x: window.minX, y: top, width: window.width, height: bottom - top))
        XCTAssert(!shown.isNull && shown.height > 0, "the card is on screen")
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: shown.midX, dy: shown.midY)).tap()
        XCTAssert(app.descendants(matching: .any)["detail.happened"].firstMatch.waitForExistence(timeout: 5), "the card's detail opened")
        XCTAssert(written(in: app), "the card's words are written")
    }

    private func card(_ containing: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "card")
            .matching(NSPredicate(format: "label CONTAINS %@", containing)).firstMatch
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
