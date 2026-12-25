import XCTest

/// Tasks and cards on the phone (work item 7), against the app's fixture: a paired Mac that's
/// made up, served in memory by the Mac's own desk, with no network. Its runs come from the
/// task's words: "hold" works until cancelled, "refuse" and "fail" end so, and the rest
/// complete with order 1000. Every run reads the context first, and "question" asks one. A
/// card's detail holds who learned what (milestone 6, item 5); the card, its phase and line.
///
/// No test types a vault value: XCTest logs what it types. The fixture puts it in the input.
/// The cards run oldest first, the newest by the composer at the bottom (milestone 6, item 6).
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
        XCTAssert(wait(for: card, toSay: "Done", "reference 1000"), "the card says it's done, with the order: \(card.label)")
        XCTAssertFalse((input(in: app).value as? String ?? "").contains("cast iron"), "the input is empty again")
        // The provider is in the detail now, not on the card (milestone 6, item 5).
        XCTAssertFalse(card.label.contains("scripted"), "\(card.label)")
        XCTAssert(detail(of: card, in: app, says: "The scripted agent worked for", "reference 1000."))
    }

    func testATaskHoldingTheVaultsEmailIsRefusedNamingTheField() {
        refused(holding: "email", says: "This has your email in it")
    }

    func testATaskHoldingTheCardNumberTypedInFoursIsRefused() {
        refused(holding: "cc-number", says: "This has your card number in it")
    }

    func testAnUnreachableMacTurnsSendOff() {
        let app = launch(.unreachable, fresh: true)
        let unreachable = app.staticTexts["task.unreachable"]
        XCTAssert(unreachable.waitForExistence(timeout: 5), "the line under the composer says the Mac can't be reached")
        XCTAssert(unreachable.label.contains("home network"))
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
        // The line is the Mac's reason, as this iPhone words it (milestone 6).
        XCTAssert(wait(for: finished, toSay: "Stopped", "You chose not to go ahead."))
        XCTAssert(wait(for: card("lamp", in: app), toSay: "Didn't finish", "The site didn't confirm this"))
        let held = card("rug", in: app)
        XCTAssert(wait(for: held, toSay: "Working", "The scripted agent is working on it."))

        // The finished card first, while no row's actions are open: a swipe that only closed
        // another row's would prove nothing. Finished, it can be deleted, not cancelled.
        XCTAssert(finished.isHittable, "the finished card is on screen, not under the keyboard")
        finished.swipeLeft()
        let cancel = app.buttons["card.cancel"]
        XCTAssert(app.buttons["card.delete"].waitForExistence(timeout: 3), "a finished card can be deleted")
        XCTAssertFalse(cancel.exists, "and not cancelled")
        finished.swipeRight()
        XCTAssert(wait(until: !app.buttons["card.delete"].exists))

        // A running task's Cancel asks first: a tap outside the question keeps it (an iPhone
        // hides the dialog's cancel button), and Cancel Task stops it.
        XCTAssert(held.isHittable)
        held.swipeLeft()
        XCTAssert(cancel.waitForExistence(timeout: 3), "a running task can be cancelled with a swipe")
        cancel.tap()
        // The popover's button can be found twice while it presents: take the first.
        let confirm = app.buttons.matching(identifier: "card.cancel.confirm").firstMatch
        XCTAssert(confirm.waitForExistence(timeout: 3), "the cancel asks first")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.92)).tap()
        XCTAssert(wait(until: !confirm.exists), "a tap outside closed the question")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssert(held.label.contains("Working"), "kept running: \(held.label)")
        held.swipeLeft()
        XCTAssert(cancel.waitForExistence(timeout: 3))
        cancel.tap()
        XCTAssert(confirm.waitForExistence(timeout: 3))
        confirm.tap()
        XCTAssert(wait(for: held, toSay: "Stopped", "You cancelled this task."), "the cancelled run's card says so: \(held.label)")
    }

    /// A finished card deleted from the phone is gone, and stays gone after a relaunch, when
    /// the phone names it to the Mac as held (milestone 6, item 5).
    func testADeletedCardStaysGone() {
        var app = launch(.linked, fresh: true)
        send("Buy a bread knife", in: app)
        send("Buy a tea towel", in: app)
        let knife = card("bread knife", in: app)
        XCTAssert(wait(for: knife, toSay: "Done"))
        XCTAssert(wait(for: card("tea towel", in: app), toSay: "Done"))
        knife.swipeLeft()
        let delete = app.buttons["card.delete"]
        XCTAssert(delete.waitForExistence(timeout: 3))
        delete.tap()
        XCTAssert(wait(until: !knife.exists), "the card is gone")
        XCTAssert(card("tea towel", in: app).exists, "the control: the other card stays")
        app.terminate()

        app = launch(.linked, fresh: false)
        XCTAssert(card("tea towel", in: app).waitForExistence(timeout: 5))
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        XCTAssertFalse(card("bread knife", in: app).exists, "and stays gone after a relaunch")
    }

    func testCardsSurviveARelaunch() {
        var app = launch(.linked, fresh: true)
        send("Buy a bread knife", in: app)
        XCTAssert(wait(for: card("bread knife", in: app), toSay: "Done", "reference 1000"))
        app.terminate()

        // With no Mac at all, the card can come only from the phone's own file.
        app = launch(.unreachable, fresh: false)
        let card = card("bread knife", in: app)
        XCTAssert(card.waitForExistence(timeout: 5), "the card is still there after a relaunch")
        XCTAssert(wait(for: card, toSay: "Done", "reference 1000"), "and still says how it ended: \(card.label)")
    }

    // MARK: - The context and the draw's question (milestone 5, item 2)

    /// With the household seeded and nothing else in the vault: 13 entries, 3 profiles.
    private let household = ["-ThresholdVaultFresh", "-ThresholdSeedHousehold"]

    func testEveryTaskReadsTheContextAndItsCardShowsTheDraw() {
        let app = launch(.linked, fresh: true, extra: household)
        send("Buy a 26 cm cast iron pan, ordered", in: app)
        let card = card("cast iron pan", in: app)
        XCTAssert(wait(for: card, toSay: "Done"), "\(card.label)")
        XCTAssert(detail(of: card, in: app, says: "Your Mac read your notes and used none.", "It used Home.",
                         "It read 13 notes to understand the task, and used 0."), "nothing drawn, and the default profile")
    }

    /// Whose details went (milestone 9): the draw's, the person's own pick where they made one, as
    /// they approved, and nobody's where the draw wasn't sure and nothing went.
    func testTheCardSaysWhoseDetailsWent() {
        let app = launch(.linked, fresh: true, extra: household)
        let drawn = "Threshold chose Studio from your notes."
        for (task, says, absent) in [("Buy a lamp for the studio, ordered", drawn, "You chose Studio."),
                                     ("Buy a vase, whoever, ordered", "You chose Studio.", "It used Studio."),
                                     ("Buy a rug for the studio, switched, ordered", "You chose Home.", drawn),
                                     ("Buy a jug, whoever", "Your Mac read your notes and used none.", "It used")] {
            send(task, in: app)
            let card = card(String(task.prefix(9)), in: app)
            XCTAssert(wait(for: card, toSay: "Done"), "\(card.label)")
            XCTAssert(detail(of: card, in: app, says: says, absent: absent), "\(task): “\(says)”")
        }
    }

    /// Asked with notes that disagree, a note marked to ask first needs its own answer (milestone 6):
    /// Send says what's left until each part is answered. Used, the card shows it drawn by its kind.
    func testANoteMarkedToAskFirstNeedsItsOwnAnswer() {
        let app = launch(.linked, fresh: true, extra: household + ["-ThresholdSeedTimes"])
        for use in [false, true] {
            let task = use ? "Buy a scarf, ask about the note, times disagree" : "Buy a hat, ask about the note, times disagree"
            send(task, in: app)
            let send = app.buttons["question.send"]
            XCTAssert(send.waitForExistence(timeout: 8))
            let left = app.staticTexts["question.unanswered"]
            XCTAssert(send.isEnabled && !left.exists, "Send is on, and nothing is said until it's tapped")
            send.tap()
            XCTAssert(left.waitForExistence(timeout: 3) && send.exists, "tapped early, the bar says what's left, and the sheet stays")
            let entry = app.segmentedControls["question.entry"].firstMatch
            XCTAssert(entry.waitForExistence(timeout: 5), "beside another question, the note has its two answers in its row")
            let neither = app.buttons["question.timeNeither"]
            for _ in 0..<4 where !neither.isHittable { app.swipeUp(velocity: .slow) }
            neither.tap()
            RunLoop.current.run(until: Date().addingTimeInterval(1))
            send.tap()
            XCTAssert(wait(until: left.label.contains("Answer the note")), "with the times alone answered, the note is still left, and the sheet stays")
            for _ in 0..<4 where !entry.isHittable { app.swipeDown(velocity: .slow) }
            entry.buttons[use ? "Use It" : "Don't Use It"].tap()
            XCTAssert(wait(until: !left.exists), "with each part answered, nothing is left")
            send.tap()
            XCTAssert(wait(until: !send.isHittable), "Send answered it, and the sheet went")
            let card = card(String(task.prefix(12)), in: app)
            XCTAssert(wait(for: card, toSay: "Done"), "\(card.label)")
            if use {
                XCTAssert(detail(of: card, in: app, says: "Your Mac read your notes and used 1.", "Wren is allergic to wool.",
                                 "You allowed this one."), "used, the detail shows the note in its own words")
            } else {
                XCTAssert(detail(of: card, in: app, says: "Your Mac read your notes and used none.", "You kept 1 back."))
            }
        }
    }

    /// A note asked about alone is one tap: Use It for This Task, or Don't Use It.
    func testANoteAloneIsOneTap() {
        let app = launch(.linked, fresh: true, extra: household)
        send("Buy a gift, ask about the note", in: app)
        let use = app.buttons["question.use"]
        XCTAssert(use.waitForExistence(timeout: 8) && use.isHittable && app.buttons["question.dontUse"].exists, "the note's two answers are in front")
        XCTAssertFalse(app.buttons["question.send"].exists, "a note alone has no Send")
        use.tap()
        XCTAssert(wait(until: !use.isHittable), "one tap answered it, and the sheet went")
        let gift = card("gift", in: app)
        XCTAssert(wait(for: gift, toSay: "Done"))
        XCTAssert(detail(of: gift, in: app, says: "Wren is allergic to wool.", "You allowed this one."), "the detail shows the note used")
    }

    /// Notes that disagree about the time of day (milestone 6 breadth's follow-up), alone: a tap
    /// keeps one, and the card shows it used; Neither keeps both back.
    func testNotesThatDisagreeAreOneTap() {
        let app = launch(.linked, fresh: true, extra: household + ["-ThresholdSeedTimes"])
        for keep in [true, false] {
            let task = keep ? "Book a haircut, times disagree" : "Book a trim, times disagree"
            send(task, in: app)
            let times = app.buttons.matching(identifier: "question.time")
            let morning = times.matching(NSPredicate(format: "label CONTAINS %@", "in the morning")).firstMatch
            let neither = app.buttons["question.timeNeither"]
            XCTAssert(morning.waitForExistence(timeout: 8) && neither.exists, "the sheet offers both notes, and Neither")
            XCTAssertEqual(times.count, 2)
            XCTAssert(times.matching(NSPredicate(format: "label CONTAINS %@", "at lunchtime")).firstMatch.exists)
            XCTAssertFalse(app.buttons["question.send"].exists, "one group alone has no Send")
            (keep ? morning : neither).tap()
            XCTAssert(wait(until: !neither.isHittable), "one tap answered it, and the sheet went")
            let card = card(String(task.prefix(11)), in: app)
            XCTAssert(wait(for: card, toSay: "Done"), "\(card.label)")
            if keep {
                XCTAssert(detail(of: card, in: app, says: "Your Mac read your notes and used 1.", "I only book appointments in the morning.",
                                 absent: "I can only get away from work at lunchtime."), "kept, the detail shows the note used")
            } else {
                XCTAssert(detail(of: card, in: app, says: "Your Mac read your notes and used none."), "neither: none used")
            }
        }
    }

    /// Not Now puts the question on its card, which says it needs an answer; a tap on the card
    /// opens it again (milestone 6).
    func testNotNowPutsTheQuestionOnItsCard() {
        let app = launch(.linked, fresh: true, extra: household)
        send("Buy a lamp, missing", in: app)
        let notNow = app.buttons["question.notNow"]
        XCTAssert(notNow.waitForExistence(timeout: 8) && notNow.isHittable)
        notNow.tap()
        XCTAssert(wait(until: !notNow.isHittable), "the sheet went")
        let lamp = card("lamp", in: app)
        XCTAssert(wait(for: lamp, toSay: "Needs an answer"), "the card says it needs an answer: \(lamp.label)")
        lamp.tap()
        let goOn = app.buttons["question.goOn"]
        XCTAssert(goOn.waitForExistence(timeout: 5) && goOn.isHittable, "a tap on the card opened the question again")
        goOn.tap()
        XCTAssert(wait(for: lamp, toSay: "Done"), "and answered, the task went on")
        XCTAssertFalse(lamp.label.contains("Needs an answer"))
        XCTAssert(detail(of: lamp, in: app, says: "It went on without a detail your vault doesn't have."))
    }

    func testCancellingFromAQuestionCancelsTheTask() {
        let app = launch(.linked, fresh: true, extra: household)
        send("Buy a vase, missing", in: app)
        let cancel = app.buttons["question.cancel"]
        XCTAssert(cancel.waitForExistence(timeout: 8) && cancel.isHittable, "the question's sheet can cancel its task")
        cancel.tap()
        XCTAssert(wait(until: !cancel.isHittable), "the sheet went with the question")
        XCTAssert(wait(for: card("vase", in: app), toSay: "Stopped"), "the task's card says it stopped")
    }

    /// When the task may need something the vault doesn't hold (milestone 5, item 3), the sheet
    /// says so, and Go On Without It answers it alone in one tap. Asked with a note,
    /// the line shows and the note's tap answers both: there's no Go On.
    func testGoOnAnswersAMissingQuestionInOneTap() {
        let app = launch(.linked, fresh: true, extra: household)
        var line = app.staticTexts["Your notes don't have a detail this task needs, so it goes on without it."]
        send("Buy a lamp, ask about the note, missing", in: app)
        let use = app.buttons["question.use"]
        XCTAssert(use.waitForExistence(timeout: 8) && use.isHittable && line.exists, "the control: the sheet and its missing line are in front")
        XCTAssertFalse(app.buttons["question.goOn"].exists, "no Go On beside the note")
        use.tap()
        XCTAssert(wait(until: !use.isHittable), "the note's tap answered both")
        let lamp = card("lamp", in: app)
        XCTAssert(wait(for: lamp, toSay: "Done"), "and the task went on")
        XCTAssert(detail(of: lamp, in: app, says: "It went on without a detail your vault doesn't have.", "You allowed this one."), "from the top down")

        send("Buy wool socks, missing, ordered", in: app)
        line = app.staticTexts["Your notes don't have a detail this task needs."]
        let goOn = app.buttons["question.goOn"]
        XCTAssert(goOn.waitForExistence(timeout: 8) && goOn.isHittable && line.exists, "Go On is in front, under the line")
        XCTAssertFalse(app.buttons["question.send"].exists, "missing alone has no Send")
        goOn.tap()
        XCTAssert(wait(until: !goOn.isHittable), "one tap answered it, and the sheet went")
        let socks = card("wool socks", in: app)
        XCTAssert(wait(for: socks, toSay: "Done"), "the task went on")
        XCTAssert(detail(of: socks, in: app, says: "It used Home.", "It went on without a detail your vault doesn't have."))
    }

    /// When the ask and the vault disagreed, the card says the ask was followed; a card without
    /// a conflict doesn't.
    func testTheCardSaysTheAskWasFollowed() {
        let app = launch(.linked, fresh: true, extra: household)
        send("Buy a kettle, conflict", in: app)
        let kettle = card("kettle", in: app)
        XCTAssert(wait(for: kettle, toSay: "Done"))
        XCTAssert(detail(of: kettle, in: app, says: "Threshold followed the task."), "the conflict's detail")
        send("Buy a mug, ordered", in: app)
        let mug = card("mug", in: app)
        XCTAssert(wait(for: mug, toSay: "Done"))
        XCTAssert(detail(of: mug, in: app, says: "It used Home.", absent: "Threshold followed the task."), "the control: no conflict, no line")
    }

    // MARK: - What the approval sheet and its card say (milestone 9)

    /// A checkout given at launch, with a name the site gives itself, an act and no fields; its
    /// facts, or none.
    private func checkout(at url: String, site: String?, action: String?, fields: String = "[]", facts: String = #"{"label":"Lot","origin":"chosen","text":"Walnut writing desk"}"#) -> [String: String] {
        let named = [("site", site), ("action", action)].compactMap { key, words in words.map { "\"\(key)\":\"\($0)\"," } }.joined()
        return ["THRESHOLD_FIXTURE_CHECKOUT": #"{"url":"\#(url)","fields":\#(fields),"commitment":{\#(named)"facts":[\#(facts)]}}"#]
    }

    /// A no this iPhone gave by itself is never the person's, and says what's true of it: a journal
    /// with too few headaches for a summary, one that's off, and an ask with nothing to show. It
    /// still says so after a relaunch.
    func testANoThisIPhoneGaveIsNotThePersons() {
        let mine = "You chose not to go ahead."
        func stopped(_ task: String, _ app: XCUIApplication, says line: String) {
            send(task, in: app)
            let card = card(String(task.prefix(12)), in: app)
            XCTAssert(wait(for: card, toSay: "Stopped", line), card.label)
            XCTAssertFalse(card.label.contains(mine), card.label)
        }
        let few = "Your headache journal had too few headaches in the last 90 days for a summary. The last step wasn't taken."
        var app = launch(.linked, fresh: true, extra: household + ["-ThresholdFixtureHealth", "-ThresholdFixtureShortJournal"])
        stopped("Book a visit at the clinic, checkout", app, says: few)
        app.terminate()
        app = launch(.unreachable, fresh: false)
        XCTAssert(wait(for: card("Book a visit", in: app), toSay: few), "after a relaunch too")
        app.terminate()

        app = launch(.linked, fresh: true, extra: household)
        stopped("Book a visit at the clinic, checkout", app, says: "This needed your headache journal, which is off in Settings. The last step wasn't taken.")
        app.terminate()

        app = launch(.linked, fresh: true, extra: household, environment: checkout(at: "http://auction.threshold.test", site: nil, action: nil, facts: ""))
        stopped("Bid on the walnut desk, checkout", app, says: "Your iPhone couldn't show what the site asked you to approve. The last step wasn't taken.")
        app.terminate()

        // The person's own no is theirs.
        app = launch(.linked, fresh: true, extra: household)
        send("Send a message to Ash that I'm late, checkout", in: app)
        XCTAssert(app.buttons["release.dontSend"].waitForExistence(timeout: 8))
        app.buttons["release.dontSend"].tap()
        XCTAssert(wait(for: card("Send a message", in: app), toSay: "Stopped", mine))
    }

    /// With nobody choosing, the default profile only says whose details a site gets: a message asks
    /// for none, so its card doesn't name one; an order's card does.
    func testACardSaysWhoseDetailsOnlyWhenSomeWent() {
        let app = launch(.linked, fresh: true, extra: household)
        for (task, details) in [("Message Ash that I'm running late", false), ("Buy a rug, ordered", true)] {
            send(task, in: app)
            let card = card(String(task.prefix(9)), in: app)
            XCTAssert(wait(for: card, toSay: "Done"), card.label)
            card.tap()
            XCTAssert(app.descendants(matching: .any)["detail.happened"].firstMatch.waitForExistence(timeout: 5))
            let line = app.staticTexts["It used Home."]
            XCTAssertEqual(details ? reveal(line, in: app) : line.waitForExistence(timeout: 2), details, task)
            app.navigationBars.buttons.firstMatch.tap()
            XCTAssert(wait(until: card.isHittable))
        }
    }

    /// At the largest text size a reply's row has Reply under its line, so the line has the width
    /// for its time, AM or PM and all.
    func testAReplysTimeKeepsItsWidthAtTheLargestSize() {
        let app = launch(.linked, fresh: true, extra: household + ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        send("Message Ash that I'm running late, replied", in: app)
        let card = card("running late", in: app)
        XCTAssert(wait(for: card, toSay: "Done"), card.label)
        card.tap()
        let line = app.descendants(matching: .any)["detail.replied"].firstMatch, reply = app.buttons["detail.reply"]
        for _ in 0..<12 where !reply.exists { app.swipeUp() }
        XCTAssert(line.exists && reply.exists, "the reply's row")
        XCTAssertGreaterThanOrEqual(reply.frame.minY, line.frame.maxY, "Reply is under the line")
        XCTAssertGreaterThan(line.frame.width, app.frame.width * 0.7)
    }

    /// Every ask shows the site's address under its title, drawn by code: with no field asked for
    /// too, and under the name the site gives itself, which is only its own claim, unless the
    /// title, code's own, says that name already.
    func testEveryAskShowsTheSitesAddress() {
        var app = launch(.linked, fresh: true, extra: household, environment: checkout(at: "http://other.threshold.test", site: "Quillmoor Auctions", action: nil))
        send("Bid on the walnut desk, checkout", in: app)
        let site = app.descendants(matching: .any)["release.site"].firstMatch
        XCTAssert(site.waitForExistence(timeout: 8), "the sheet says where the site is")
        XCTAssert(app.descendants(matching: .any)["release.title"].firstMatch.waitForExistence(timeout: 8), "the title, once its words are there")
        XCTAssertEqual(app.descendants(matching: .any)["release.title"].firstMatch.label, "Approve this at Quillmoor Auctions?")
        XCTAssertEqual(site.label, "At other.threshold.test")
        // Ended, it still says which site it was, under what wasn't done.
        app.buttons["release.dontSend"].tap()
        let ended = app.descendants(matching: .any)["release.ended"].firstMatch
        XCTAssert(ended.waitForExistence(timeout: 3) && ended.label.contains("other.threshold.test") && ended.label.contains("Not approved. The last step wasn't taken."), ended.label)
        app.terminate()

        // A fact shows the name, so the title doesn't: it stays, over the address.
        app = launch(.linked, fresh: true, extra: household, environment: checkout(at: "http://other.threshold.test", site: "Quillmoor Auctions", action: nil,
                                                                                   facts: #"{"label":"Seller","origin":"site","party":"Quillmoor Auctions"}"#))
        send("Bid on the walnut desk, checkout", in: app)
        XCTAssert(app.descendants(matching: .any)["release.title"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(app.descendants(matching: .any)["release.title"].firstMatch.label, "Approve this?")
        XCTAssertEqual(app.descendants(matching: .any)["release.site"].firstMatch.label, "Quillmoor Auctions, at other.threshold.test")
        app.terminate()

        // A site that gives no name, asking for nothing.
        app = launch(.linked, fresh: true, extra: household)
        send("Send a message to Ash that I'm late, checkout", in: app)
        XCTAssert(app.descendants(matching: .any)["release.site"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(app.descendants(matching: .any)["release.site"].firstMatch.label, "At talk.threshold.test")
    }

    /// A site that names no act gives nothing to say what's done from: the sheet's title and the
    /// finished card's name the site alone.
    func testWithNoActTheTitleIsTheAppsOwn() {
        var app = launch(.linked, fresh: true, extra: household)
        send("Send a message to Ash that I'm late, checkout", in: app)
        let title = app.descendants(matching: .any)["release.title"].firstMatch
        XCTAssert(title.waitForExistence(timeout: 8))
        XCTAssertEqual(title.label, "Approve this at talk.threshold.test?")
        app.terminate()

        app = launch(.linked, fresh: true, extra: household)
        send("Message Ash that I'm running late", in: app)
        let done = card("running late", in: app)
        XCTAssert(wait(for: done, toSay: "At talk.threshold.test"))
        XCTAssertEqual(done.label.components(separatedBy: "Done").count, 2, "Done is said once: \(done.label)")
        done.tap()
        XCTAssert(wait(until: app.staticTexts["detail.worded.0"].firstMatch.exists))
        XCTAssertEqual(app.staticTexts["detail.worded.0"].firstMatch.label, "Done at talk.threshold.test")
    }

    /// A finished card's title is the app's own too: it quotes the site's words for the act, and so
    /// says no more was done than they do, and names no act for what a task only found out. In the
    /// list, under the word Done, its line doesn't say it again.
    func testAFinishedCardsTitleQuotesTheSite() {
        var app = launch(.linked, fresh: true, extra: household, environment: checkout(at: "http://returns.threshold.test", site: "Lantern & Weft Returns", action: "Submit!"))
        send("Send the desk back, ordered", in: app)
        let desk = card("the desk", in: app)
        XCTAssert(wait(for: desk, toSay: "“Submit” at Lantern & Weft Returns"))
        XCTAssertEqual(desk.label.components(separatedBy: "Done").count, 2, "Done is said once: \(desk.label)")
        desk.tap()
        XCTAssert(wait(until: app.staticTexts["detail.worded.0"].firstMatch.exists))
        XCTAssertEqual(app.staticTexts["detail.worded.0"].firstMatch.label, "Done: “Submit” at Lantern & Weft Returns")
        app.terminate()

        app = launch(.linked, fresh: true, extra: household)
        send("Check the bill: find out the direct debit day", in: app)
        XCTAssert(wait(for: card("Check the bi", in: app), toSay: "Found at brook-help.threshold.test"))
    }

    /// What the person approved and sent isn't done until the site's record says so: a task that then
    /// stopped, failed (the site answered with an error, or with nothing) or was cancelled never says
    /// Done, on its card or in its detail, and names no act as done.
    func testATaskThatDidntCompleteIsNeverDone() {
        let app = launch(.linked, fresh: true, extra: household, environment: checkout(at: "http://shop.threshold.test", site: "Harbor & Pine", action: "Place order"))
        func ends(_ task: String, _ item: String, says words: String...) {
            let card = card(item, in: app)
            XCTAssert(wait(until: words.allSatisfy { card.label.contains($0) }), card.label)
            XCTAssertFalse(card.label.contains("Done"), card.label)
            card.tap()
            XCTAssert(app.staticTexts["You sent your details with Face ID."].waitForExistence(timeout: 5), "the approval stays on the card")
            XCTAssertFalse(app.descendants(matching: .any)["detail.worded.0"].exists, "with no words for what it came to")
            XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Done'")).count, 0, "\(task): its detail says Done")
            app.navigationBars.buttons.firstMatch.tap()
        }
        send("Buy a lamp, ordered, that will fail", in: app)
        ends("failed", "lamp", says: "Didn't finish", "The site didn't confirm this")
        send("Buy a kettle, ordered, then refuse", in: app)
        ends("stopped", "kettle", says: "Stopped")
        send("Buy a rug, ordered, and hold there", in: app)
        let held = card("rug", in: app)
        XCTAssert(wait(for: held, toSay: "Working"))
        held.swipeLeft()
        XCTAssert(app.buttons["card.cancel"].waitForExistence(timeout: 3))
        app.buttons["card.cancel"].tap()
        let confirm = app.buttons.matching(identifier: "card.cancel.confirm").firstMatch
        XCTAssert(confirm.waitForExistence(timeout: 3))
        confirm.tap()
        ends("cancelled", "rug", says: "Stopped", "You cancelled this task.")
    }

    /// The site confirmed it, and one of Threshold's checks after it failed: the card says both, in
    /// place of its title, and so does the detail.
    func testACheckThatFailedAfterwardsIsSaid() {
        let line = "Done, but one of Threshold's checks afterwards failed."
        let app = launch(.linked, fresh: true, extra: household, environment: checkout(at: "http://shop.threshold.test", site: "Harbor & Pine", action: "Place order"))
        send("Buy a lamp, ordered, unsound", in: app)
        let card = card("lamp", in: app)
        XCTAssert(wait(for: card, toSay: line), card.label)
        card.tap()
        XCTAssert(app.staticTexts[line].waitForExistence(timeout: 5))
    }

    /// A sign-in's sheet says it's one, and to which address, which it doesn't repeat; never by the
    /// name a site gives itself, which the person can't check.
    func testASignInsTitleSaysSo() {
        for site in [nil, "Ferrowyn Clinic"] {
            let app = launch(.linked, fresh: true, extra: household, environment: checkout(at: "http://ferrowyn.threshold.test", site: site, action: nil,
                                                                                            fields: #"["username","current-password"]"#))
            send("Sign in to the clinic, checkout", in: app)
            let title = app.descendants(matching: .any)["release.title"].firstMatch
            XCTAssert(title.waitForExistence(timeout: 8))
            XCTAssertEqual(title.label, "Sign in to ferrowyn.threshold.test?")
            XCTAssert(app.descendants(matching: .any)["release.signIn.as"].firstMatch.waitForExistence(timeout: 5), "the rest of the sheet")
            XCTAssertFalse(app.descendants(matching: .any)["release.site"].exists, "the address once")
            app.terminate()
        }
    }

    /// Where the site names its act, the sheet's title says it in the site's own words, by code,
    /// and the site's name with it, so the small line under it is the address alone.
    func testTheTitleIsTheSitesOwnWordsForTheAct() {
        let app = launch(.linked, fresh: true, extra: household, environment: checkout(at: "http://auction.threshold.test", site: "Quillmoor Auctions", action: "Place bid!"))
        send("Bid on the walnut desk, checkout", in: app)
        let title = app.descendants(matching: .any)["release.title"].firstMatch
        XCTAssert(title.waitForExistence(timeout: 8))
        XCTAssertEqual(title.label, "“Place bid” at Quillmoor Auctions?")
        XCTAssertEqual(app.descendants(matching: .any)["release.site"].firstMatch.label, "At auction.threshold.test")
    }

    /// A message asks for no detail, so its card doesn't say one went, and has no block for a site
    /// that got nothing; an order's card says both.
    func testACardSaysDetailsWentOnlyWhenTheyDid() {
        let app = launch(.linked, fresh: true, extra: household)
        let went = "You sent your details with Face ID."
        let block = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Sent to ")).firstMatch
        for (task, details) in [("Message Ash that I'm running late", false), ("Buy a rug, ordered", true)] {
            send(task, in: app)
            let card = card(String(task.prefix(9)), in: app)
            XCTAssert(wait(for: card, toSay: "Done"), card.label)
            card.tap()
            XCTAssert(app.descendants(matching: .any)["detail.happened"].firstMatch.waitForExistence(timeout: 5))
            // The end of the card, so every row it has was built.
            for _ in 0..<5 { app.swipeUp(velocity: .fast) }
            app.swipeDown(velocity: .fast)
            XCTAssertEqual(reveal(block, in: app), details, "\(task): the site's block")
            for _ in 0..<5 { app.swipeDown(velocity: .fast) }
            XCTAssertEqual(app.staticTexts[went].waitForExistence(timeout: 2), details, "\(task): “\(went)”")
            app.navigationBars.buttons.firstMatch.tap()
            XCTAssert(wait(until: card.isHittable))
        }
    }

    // MARK: - Helpers

    private enum Fixture: String {
        case linked
        case unreachable
    }

    private func launch(_ fixture: Fixture, fresh: Bool, extra: [String] = [], environment: [String: String] = [:]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-ThresholdFixture", fixture.rawValue] + (fresh ? ["-ThresholdFixtureFresh"] : []) + extra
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
        XCTAssert(wait(until: !app.keyboards.firstMatch.exists), "the keyboard goes, so the card shows")
    }

    private func card(_ containing: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "card")
            .matching(NSPredicate(format: "label CONTAINS %@", containing)).firstMatch
    }

    /// The fixture's task holding `field`'s vault value is caught as it's checked (milestone 6,
    /// item 6): the line under the composer names the field, Send is off, and nothing reaches
    /// the Mac: no card ever comes.
    private func refused(holding field: String, says words: String) {
        let app = launch(.linked, fresh: true, extra: ["-ThresholdFixtureTask", field])
        let holds = app.descendants(matching: .any)["task.holds"].firstMatch
        XCTAssert(holds.waitForExistence(timeout: 5), "the composer's check caught it")
        XCTAssert(holds.label.contains(words), "the line names the field")
        let send = app.buttons["task.send"]
        XCTAssert(app.descendants(matching: .any)["task.line"].firstMatch.exists == false, "in place of where the words go")
        XCTAssertFalse(send.isEnabled, "Send is off")
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "card").firstMatch.waitForExistence(timeout: 2), "no card: the Mac got nothing")
        XCTAssert(app.staticTexts["No tasks yet"].exists)
    }

    /// Opens `card`'s detail, checks that it says each of `lines` and none of `absent`, and
    /// goes back to the list.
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

    /// Swipes up until `element` exists, for a detail longer than the screen.
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
        for _ in 0..<4 where !element.exists {
            app.swipeUp(velocity: .slow)
            RunLoop.current.run(until: Date().addingTimeInterval(1))
        }
        return element.exists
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
