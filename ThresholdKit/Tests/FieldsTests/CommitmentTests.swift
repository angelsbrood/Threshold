import CommitmentSamples
import Fields
import Foundation
import Testing

/// The commitment the phone shows before Face ID (2026-12-08; a site's facts since milestone 9):
/// what makes one showable, what it counts, how its facts read, and the one rule for the
/// endpoint's matching it.
struct CommitmentTests {
    static let tee = SampleLine("Plain white t-shirt", "M")
    /// 2026-12-10, 09:00 to 09:30 UTC.
    static let slot = DateInterval(start: Date(timeIntervalSince1970: 1_796_893_200), duration: 30 * 60)
    static let haircut = Commitment.booking("Haircut", when: slot, at: "Studio Fennick", total: 4000)
    static let note = Commitment.message(to: "Ash", "Running ten minutes late.")

    /// The probe's bid (C2): a site's record as facts.
    static let bid = Commitment(site: "Quillmoor Auctions", action: "Place bid", facts: [
        Fact("Lot", .text("Walnut writing desk"), origin: .site),
        Fact("Maximum bid", .money(Money(minorUnits: 6000, currency: "GBP")), origin: .chosen),
        Fact("Bidding ends", .time(Date(timeIntervalSince1970: 1_797_613_200), zone: "Europe/London"), origin: .site),
    ])

    @Test("Showable by its facts, with no kind looked up (milestone 9): a bid is, a commitment with no facts isn't; every type renders; a fact the person couldn't see makes it unshowable")
    func showableByFacts() throws {
        #expect(Self.bid.isShowable)
        #expect(!Commitment(facts: []).isShowable, "no facts")
        #expect(!Commitment(site: "Quillmoor Auctions", action: "Place bid", facts: []).isShowable, "a site and an action are no facts")
        #expect(Self.haircut.isShowable && Self.note.isShowable && Commitment.order([Self.tee], total: 1800).isShowable, "development commitments")
        // Every one of the 13 types renders by its type, alone.
        let start = Date(timeIntervalSince1970: 1_797_613_200)
        let values: [Fact.Value] = [
            .text("Walnut writing desk"), .number(4.5), .quantity(2, unit: "months"), .money(Money(minorUnits: 6000, currency: "GBP")), .count(0),
            .time(start, zone: "Europe/London"), .date(try #require(CalendarDay(year: 2026, month: 12, day: 18))),
            .window(from: start, to: start.addingTimeInterval(3600), zone: "Europe/London"), .duration(seconds: 0), .party("Quillmoor Auctions"),
            .reference("QM-4417"), .yesNo(false), .option("Large"),
        ]
        #expect(Set(values.map(\.type)) == Set(Fact.ValueType.allCases))
        for value in values {
            #expect(Commitment(facts: [Fact("Fact", value, origin: .site)]).isShowable, "\(value.type)")
        }
        // A fact the person couldn't see, beside one they could: the release would sign it unseen.
        let lot = Self.bid.facts[0]
        #expect(!Commitment(facts: [lot, Fact("Note", .text(" \n"), origin: .entered)]).isShowable, "blank words")
        #expect(!Commitment(facts: [lot, Fact("Seller", .party(""), origin: .site)]).isShowable, "a fact that isn't well formed")
        #expect(!Commitment(facts: [lot, Fact(" ", .count(1), origin: .site)]).isShowable, "no label")
        // Words that draw nothing are as good as none: the sheet would show a line with no name.
        for nothing in ["\u{200B}", "\u{2060}", "\u{200C}", "\u{3164}", " \u{FEFF}", "\u{2800}", "★ ★"] {
            for unseen in [Fact(nothing, .yesNo(true), origin: .site), Fact("Extra", .text(nothing), origin: .site), Fact("Extra", .option(nothing), origin: .chosen)] {
                #expect(!Commitment(facts: [lot, unseen]).isShowable, "\(unseen)")
            }
            #expect(Commitment(site: nothing, action: nothing, facts: [lot]) == Commitment(facts: [lot]))
        }
        #expect(Commitment(facts: [lot, Fact("Note", .text("Collect Friday"), origin: .entered)]).isShowable)
    }

    /// The count check's side: a cart's quantities added up, else one act the person chose or
    /// entered something for; nothing to count when the site's facts are all there is.
    @Test func theCountIsReadFromTheFacts() {
        #expect(Commitment.order([Self.tee, SampleLine("Cap", quantity: 3)], total: 3800).count == 4)
        #expect(Commitment.order([], total: 0).count == nil && Commitment(facts: []).count == nil)
        #expect(Self.haircut.count == 1 && Self.note.count == 1 && Self.bid.count == 1)
        #expect(Commitment.signIn(at: "Ferrowyn Clinic").count == nil)
        // A count outside a line is one of the act's facts, not how many acts there are.
        let table = Commitment(facts: [Fact("Guests", .count(4), origin: .chosen), Fact("Where", .party("The Copper Pot"), origin: .site)])
        #expect(table.count == 1)
    }

    /// The time and the party the signal's checks read, by type and origin, whatever the labels.
    @Test func theHeldTimeAndTheRecipient() throws {
        let zone = try #require(TimeZone(identifier: "Europe/London"))
        let (old, new) = (Self.slot.start, Self.slot.start.addingTimeInterval(86_400))
        let change = [Fact("Booked for", .time(old, zone: "Europe/London"), origin: .site), Fact("Moved to", .time(new, zone: "Europe/London"), origin: .chosen)]
        #expect(change.heldTime?.at == new && change.heldTime?.zone == zone, "the time chosen, not the one it had")
        #expect(Self.bid.facts.heldTime?.at == Date(timeIntervalSince1970: 1_797_613_200) && Self.haircut.facts.heldTime?.at == old)
        #expect(Commitment.order([Self.tee]).facts.heldTime == nil && [Fact("Starts", .time(old, zone: "UTC"), origin: .chosen, group: 1)].heldTime == nil)
        // Words go to the party the person chose; a booking's place is the site's, and a party
        // chosen with nothing typed is sent no words.
        #expect(Self.note.facts.recipient == "Ash" && Self.haircut.facts.recipient == nil)
        let donation = [Fact("Give to", .party("Hollow Lane Shelter"), origin: .chosen), Fact("Amount", .money(Money(minorUnits: 2000, currency: "USD")), origin: .entered)]
        #expect(donation.chosenParty == "Hollow Lane Shelter" && donation.recipient == nil)
    }

    @Test func moneyReadsInItsCurrency() {
        let us = Locale(identifier: "en_US")
        #expect(Money(minorUnits: 5400, currency: "USD").shown(locale: us) == "$54.00")
        #expect(Money(minorUnits: 1805, currency: "USD").shown(locale: us) == "$18.05")
        // A currency with no minor units reads its amount whole.
        #expect(Money(minorUnits: 5400, currency: "JPY").shown(locale: us) == "¥5,400")
        #expect(Money(minorUnits: 5400, currency: "EUR").shown(locale: Locale(identifier: "de_DE")) == "54,00\u{a0}€")
    }

    @Test func theReportsWordsNameEachFactAndNeverAMessagesText() {
        #expect(Commitment.order([Self.tee], total: 1800).description == "Item: Plain white t-shirt, Detail: M, Quantity: 1, Total: $18.00")
        #expect(Self.note.description == "To: Ash, Text: 25 characters")
        #expect(!Self.note.description.contains("late"))
    }

    /// The one rule for the handoff's stop and the report's check (2026-12-08). Each case
    /// changes one thing and keeps the rest, so only that part of the rule can catch it.
    @Test func theShopsOrderIsTheOrderApprovedOnlyWithTheSameLinesAndTotal() {
        let cap = SampleLine("Cap", quantity: 2, each: 1100)
        let approved = Commitment.order([Self.tee, cap], total: 3800)
        func change(_ change: (inout [SampleLine]) -> Void) -> Commitment {
            var lines = [Self.tee, cap]
            change(&lines)
            return .order(lines, total: 3800)
        }
        #expect(approved.mismatch(approved) == nil)
        #expect(approved.mismatch(change { $0[0].detail = "L" }) == "the site's Detail was L")
        #expect(approved.mismatch(change { $0[0].name = "Plain grey t-shirt" }) == "the site's Item was Plain grey t-shirt")
        #expect(approved.mismatch(change { $0[1].quantity = 3 }) == "the site's Quantity was 3")
        #expect(approved.mismatch(change { $0[1].each = 1000 }) == "the site's Price each was $10.00")
        #expect(approved.mismatch(change { $0[1].each = nil }) == "the site's record has no Price each")
        #expect(approved.mismatch(change { $0.reverse() }) == "the site's Item was Cap", "the lines the other way round")
        #expect(approved.mismatch(change { $0.append(cap) }) == "the site's Item was Cap", "a line more")
        #expect(approved.mismatch(change { $0.removeLast() }) == "the site's record has no Item", "a line fewer")
        #expect(approved.mismatch(change { $0 = [] }) == "the site's record has no Item")
        #expect(approved.mismatch(.order([Self.tee, cap], total: 4000)) == "the site's Total was $40.00")
        #expect(approved.mismatch(.order([Self.tee, cap], total: 3800, currency: "EUR")) == "the site's Price each was €11.00")
        // A fact on one side only is a difference: a total held where none was approved, or none
        // held where one was.
        #expect(approved.mismatch(.order([Self.tee, cap])) == "the site's record has no Total")
        #expect(Commitment.order([Self.tee, cap]).mismatch(approved) == "the site's Total was $38.00")
    }

    /// The same rule for a booking and a message: each fact, changed alone, is caught, and a
    /// message's text is never quoted.
    @Test func aBookingOrAMessageHeldIsTheOneApprovedOnlyWhole() {
        #expect(Self.haircut.mismatch(Self.haircut) == nil && Self.note.mismatch(Self.note) == nil)
        let later = Self.slot.start.addingTimeInterval(3600)
        #expect(Self.haircut.mismatch(Self.haircut.with("When", .window(from: later, to: later.addingTimeInterval(1800), zone: "UTC")))?
            .hasPrefix("the site's When was 2026-12-10 10:00") == true)
        #expect(Self.haircut.mismatch(Self.haircut.with("Where", .party("Studio Quill"))) == "the site's Where was Studio Quill")
        #expect(Self.haircut.mismatch(Self.haircut.with("Service", .text("Colour"))) == "the site's Service was Colour")
        #expect(Self.haircut.mismatch(Self.note) == "the site's To was Ash")
        #expect(Self.note.mismatch(Self.note.with("To", .party("Bryn"))) == "the site's To was Bryn")
        #expect(Self.note.mismatch(Self.note.with("Text", .text("Running twenty minutes late."))) == "the site's Text was another, of 28 characters")
        #expect(Self.note.mismatch(Self.haircut) == "the site's Service was Haircut")
    }

    /// Its JSON is its facts (milestone 9): the site and its action when named, the facts, and
    /// what the phone makes when there is something. Any other key is refused with its path, a
    /// kind's among them, and a released value too; and so are the forms from before the facts.
    @Test func itsJSONIsItsFacts() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let message = String(decoding: try encoder.encode(Self.note), as: UTF8.self)
        #expect(message == #"{"facts":[{"label":"To","origin":"chosen","party":"Ash"},{"label":"Text","origin":"entered","text":"Running ten minutes late."}]}"#)
        for commitment in [Commitment.order([Self.tee], total: 1800), Self.haircut, Self.note] {
            #expect(try JSONDecoder().decode(Commitment.self, from: encoder.encode(commitment)) == commitment)
        }

        // With its site, its action and what the phone makes.
        let bid = Commitment(site: "Quillmoor Auctions", action: "Place bid", facts: [
            Fact("Lot", .text("Walnut writing desk"), origin: .site),
            Fact("Maximum bid", .money(Money(minorUnits: 6000, currency: "GBP")), origin: .chosen),
            Fact("Bidding ends", .time(Date(timeIntervalSince1970: 1_797_613_200), zone: "Europe/London"), origin: .site),
        ], made: [Commitment.Made("A note for the seller", .note)])
        let bidJSON = String(decoding: try encoder.encode(bid), as: UTF8.self)
        #expect(bidJSON == #"{"action":"Place bid","facts":[{"label":"Lot","origin":"site","text":"Walnut writing desk"},{"label":"Maximum bid","money":{"currency":"GBP","minorUnits":6000},"origin":"chosen"},{"label":"Bidding ends","origin":"site","time":{"at":"2026-12-18T17:00:00Z","zone":"Europe\/London"}}],"made":[{"label":"A note for the seller","made":"note"}],"site":"Quillmoor Auctions"}"#)
        let read = try JSONDecoder().decode(Commitment.self, from: Data(bidJSON.utf8))
        #expect(read == bid && read.isShowable)
        #expect(bid.description == "Lot: Walnut writing desk, Maximum bid: £60.00, Bidding ends: 2026-12-18 17:00 Europe/London")
        // A key it doesn't know, at any level, is refused with its path; and a released value.
        for (broken, path) in [
            (#"{"facts":[],"seller":"Ash"}"#, "seller"),
            (#"{"facts":[],"kind":"order"}"#, "kind"),
            (#"{"facts":[{"label":"Lot","origin":"site","text":"Desk","colour":"red"}]}"#, "facts[0].colour"),
            (#"{"facts":[],"made":[{"label":"Note","made":"note","words":"x"}]}"#, "made[0].words"),
        ] {
            #expect(throws: DecodingError.self, "\(path)") { try JSONDecoder().decode(Commitment.self, from: Data(broken.utf8)) }
            do {
                _ = try JSONDecoder().decode(Commitment.self, from: Data(broken.utf8))
            } catch let DecodingError.dataCorrupted(context) {
                #expect(Strict.path(context.codingPath) == path)
            }
        }
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(Commitment.self, from: Data(#"{"facts":[{"label":"Card","origin":"released","text":"x"}]}"#.utf8))
        }
        #expect(try JSONDecoder().decode(Commitment.self, from: Data(#"{"facts":[]}"#.utf8)) == Commitment(facts: []))
        // The forms from before the facts, dialect 4's parts and dialect 2's fields, are only a kept card's.
        for old in [#"{"kind":"message","parts":[{"party":"Ash","role":"to"},{"role":"text","text":"Running ten minutes late."}]}"#,
                    #"{"kind":"message","lines":[],"text":"Running ten minutes late.","to":"Ash"}"#] {
            #expect(throws: DecodingError.self) { try JSONDecoder().decode(Commitment.self, from: Data(old.utf8)) }
        }
    }

    @Test("The site's name, its word for the act and its labels stay on their line too, and the Mac checks a release over the words the phone showed")
    func aSitesWordsStayOnTheirLine() throws {
        func message(_ commitment: Commitment) -> Data {
            ReleaseProof.message(request: UUID(uuidString: "00112233-4455-6677-8899-AABBCCDDEEFF")!, profile: UUID(uuidString: "5EED0000-0000-4000-8000-000000000002")!,
                                 nonce: Data([1, 2, 3]), endpoint: "http://auction.threshold.test", fields: [.name], fromDefault: [], commitment: commitment,
                                 approvedAt: Date(timeIntervalSince1970: 1_797_000_000))
        }
        let sent = #"""
            {"site":"Quillmoor\u202E\nAuctions","action":"Place\u2029bid\u0000","facts":[{"label":"Lot","origin":"site","text":"Desk\r\nMaximum bid: $20.00"}],
             "made":[{"label":"No\u200Fte\n","made":"note"}]}
            """#
        // The Mac reads the site's record, and the phone reads what the Mac sends.
        let mac = try JSONDecoder().decode(Commitment.self, from: Data(sent.utf8))
        let phone = try JSONDecoder().decode(Commitment.self, from: JSONEncoder().encode(mac))
        let shown = Commitment(site: "Quillmoor Auctions", action: "Place bid", facts: [Fact("Lot", .text("Desk Maximum bid: $20.00"), origin: .site)],
                               made: [Commitment.Made("Note ", .note)])
        #expect(mac == shown && phone == shown)
        #expect(message(phone) == message(shown) && message(mac) == message(phone), "one set of words: shown, signed and checked")
        // A phone sent the site's words as they were still signs only what it shows.
        #expect(message(try JSONDecoder().decode(Commitment.self, from: Data(sent.utf8))) == message(shown))
        // A name of nothing but marks is no name.
        let blank = try JSONDecoder().decode(Commitment.self, from: Data(#"{"site":"\u200E","action":"\n","facts":[]}"#.utf8))
        #expect(blank.site == nil && blank.action == nil)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(Commitment.self, from: Data(#"{"facts":[],"made":[{"label":"\u2060","made":"note"}]}"#.utf8)) }

        let answer = Answer(host: "help.threshold.test", subject: "Direct\ndebit\u{202E}", facts: [Fact("Day", .text("The 1st\nThe 2nd"), origin: .site)])
        #expect(answer.subject == "Direct debit" && answer.facts == [Fact("Day", .text("The 1st The 2nd"), origin: .site)])
        #expect(try JSONDecoder().decode(Answer.self, from: JSONEncoder().encode(answer)) == answer)
    }

    @Test("A commitment kept in any earlier form is read into its facts alone, with no kind, where the decoder reads what was kept")
    func keptCommitments() throws {
        let decoder = JSONDecoder()
        decoder.userInfo[.keptCommitments] = true
        func read(_ json: String) throws -> Commitment { try decoder.decode(Commitment.self, from: Data(json.utf8)) }
        // Dialect 5's form, and as it was while it kept a kind beside its facts, which is read past.
        for commitment in [Self.haircut, Self.note] {
            let json = String(decoding: try JSONEncoder().encode(commitment), as: UTF8.self)
            for kept in [json, #"{"kind":"booking","# + json.dropFirst()] {
                #expect(try read(kept) == commitment)
            }
        }
        // Its parts, and the first kinds' fields: the facts the kinds made of them.
        let order = Commitment.order([Self.tee], total: 1800)
        for json in [#"{"kind":"order","parts":[{"line":{"detail":"M","quantity":1,"what":"Plain white t-shirt"},"role":"line"},{"money":{"currency":"USD","minorUnits":1800},"role":"total"}]}"#,
                     #"{"kind":"order","lines":[{"detail":"M","quantity":1,"what":"Plain white t-shirt"}],"total":{"currency":"USD","minorUnits":1800}}"#] {
            #expect(try read(json) == order)
        }
        for json in [#"{"kind":"message","parts":[{"party":"Ash","role":"to"},{"role":"text","text":"Running ten minutes late."}]}"#,
                     #"{"kind":"message","lines":[],"text":"Running ten minutes late.","to":"Ash"}"#] {
            #expect(try read(json).facts == Self.note.facts)
        }
        // A role's fact goes by the role's words, or the part's own label; a time in UTC.
        let start = Self.slot.start
        let visit = try read(#"{"kind":"visit","parts":[{"role":"line","line":{"what":"New concern","unitMinor":4000}},{"role":"subject","text":"Dr. Ada Quillfeather"},{"role":"focus","text":"Migraine"},{"role":"when","time":{"start":\#(start.timeIntervalSinceReferenceDate),"duration":1800}},{"role":"at","party":"Ferrowyn Clinic"},{"role":"answer","label":"Reason","text":"Headaches"}]}"#)
        #expect(visit.facts == [
            Fact("Item", .text("New concern"), origin: .chosen, group: 1), Fact("Price each", .number(4000), origin: .site, group: 1),
            Fact("About", .text("Dr. Ada Quillfeather"), origin: .site), Fact("Focus", .text("Migraine"), origin: .site),
            Fact("When", .window(from: start, to: start.addingTimeInterval(1800), zone: "UTC"), origin: .chosen),
            Fact("Where", .party("Ferrowyn Clinic"), origin: .site), Fact("Reason", .text("Headaches"), origin: .entered),
        ])
        #expect(visit.isShowable)
        // A part with no value or two, and a key dialect 5 doesn't know, are still refused.
        for json in [#"{"kind":"order","parts":[{"role":"line"}]}"#, #"{"kind":"message","parts":[{"role":"to","party":"Ash","text":"Ash"}]}"#,
                     #"{"facts":[],"kind":"order","seller":"Ash"}"#] {
            #expect(throws: DecodingError.self) { try read(json) }
        }
    }

    /// Two commitments of facts alone (milestone 9, A1) differ by the first fact either holds
    /// that the other doesn't, named by its label; a typed text by its length, never its words.
    @Test func factsAloneDifferByTheirFirstFact() {
        let lot = Fact("Lot", .text("Walnut writing desk"), origin: .site)
        let bid = Fact("Maximum bid", .money(Money(minorUnits: 6000, currency: "GBP")), origin: .chosen)
        let note = Fact("Message to the seller", .text("Please hold it for me."), origin: .entered)
        let mine = Commitment(site: "Quillmoor Auctions", facts: [lot, bid, note])
        #expect(mine.mismatch(mine) == nil)
        var raised = bid
        raised.value = .money(Money(minorUnits: 9000, currency: "GBP"))
        #expect(mine.mismatch(Commitment(facts: [lot, raised, note])) == "the site's Maximum bid was £90.00")
        var other = note
        other.value = .text("Hold it.")
        #expect(mine.mismatch(Commitment(facts: [lot, bid, other])) == "the site's Message to the seller was another, of 8 characters")
        #expect(mine.mismatch(Commitment(facts: [lot, bid])) == "the site's record has no Message to the seller")
        #expect(mine.mismatch(Commitment(facts: [bid, lot, note])) == "the site's facts were in another order")
        // Where a fact came from isn't what it says: the same label, group and value is the same.
        var chosen = lot
        chosen.origin = .chosen
        #expect(mine.mismatch(Commitment(site: "Quillmoor Auctions", facts: [chosen, bid, note])) == nil)
        var grouped = lot
        grouped.group = 2
        #expect(mine.mismatch(Commitment(facts: [grouped, bid, note])) == "the site's Lot was Walnut writing desk")
    }
}
