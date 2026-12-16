import Fields
import Foundation
@testable import Link
import Testing

/// Milestone 8, B4 (the person's call on the cards' booked line): where a sentence of the
/// phone's runs on into a site's phrase, the site's first letter is lowered, and only that; a
/// proper noun or an acronym keeps its capital. Each rule has a control that only it keeps.
struct SiteWordsTests {
    /// The clinic's reason, the booking's service and a hyphenated reason run on in small letters,
    /// the rest of each phrase exactly as the site wrote it (the names after the comma too).
    @Test func aCommonWordRunsOnInSmallLetters() {
        #expect(SiteWords.runningOn("New concern or symptom, with Dr. Ada Quillfeather, Dec 17, 2026, at Ferrowyn Clinic")
                == "new concern or symptom, with Dr. Ada Quillfeather, Dec 17, 2026, at Ferrowyn Clinic")
        #expect(SiteWords.runningOn("Haircut, Dec 10, 2026, 9:00 – 9:30 AM, at Studio Fennick, $40.00")
                == "haircut, Dec 10, 2026, 9:00 – 9:30 AM, at Studio Fennick, $40.00")
        #expect(SiteWords.runningOn("Follow-up visit") == "follow-up visit")
        #expect(SiteWords.runningOn("Annual check-up") == "annual check-up")
    }

    /// The controls, one per rule, each a phrase only that rule keeps: an acronym, a second
    /// capital, a digit, a title (its first word common), a day (the lexicon holds it only
    /// capitalised), a word the lexicon doesn't know, and a common word the tagger reads as a name.
    @Test func properNounsAndAcronymsKeepTheirCapitals() {
        let kept = [
            "MRI scan",                         // an acronym
            "IT support",                       // an acronym that's a common word in small letters
            "McKenzie review",                  // a second capital
            "B12 shot",                         // a capital joined to a digit
            "Studio3 class",                    // a common word joined to a digit
            "Glass Comet 3D, 7:30 PM",          // another capital before the comma; "glass" is common
            "Saturday class",                   // the lexicon holds it only as "Saturday"
            "Ostlemere tour",                   // a word the lexicon doesn't know
            "Imogen Hale, follow-up",           // a name the lexicon doesn't know
            "Carol service",                    // "carol" is common; the tagger reads a name
            "Jack review",                      // likewise
        ]
        for phrase in kept {
            #expect(SiteWords.runningOn(phrase) == phrase, "\(phrase)")
        }
        // Each control is kept by its own rule alone: "it", "studio", "glass", "carol" and "jack"
        // are common words, the title without its second capital runs on, and the tagger reads
        // the two names.
        #expect(["it", "studio", "glass", "carol", "jack"].allSatisfy(SiteWords.common))
        #expect(SiteWords.runningOn("Glass comet, 7:30 PM") == "glass comet, 7:30 PM")
        #expect(SiteWords.named("Carol service", word: "Carol service".startIndex..<"Carol service".index("Carol service".startIndex, offsetBy: 5)))
        #expect(!SiteWords.common("saturday") && SiteWords.common("new"))
    }

    /// A phrase already in small letters, one that starts with a count, a single capital and
    /// an empty phrase are as they are.
    @Test func otherPhrasesStayAsTheyAre() {
        for phrase in ["to Ash", "1 × Plain white t-shirt and 2 × Canvas tote bag, $54.00", "X-ray of the wrist", "I", ""] {
            #expect(SiteWords.runningOn(phrase) == phrase, "\(phrase)")
        }
    }

    /// A slot runs on after a word and a space; never at the start, after a colon or inside quotes.
    @Test func aSlotRunsOnOnlyMidSentence() {
        #expect(SiteWords.runsOn("Booked {summary}.", slot: "summary"))
        #expect(SiteWords.runsOn("Booked {summary}, as {label}.", slot: "summary"))
        #expect(SiteWords.runsOn("Sent a message {summary}.", slot: "summary"))
        #expect(!SiteWords.runsOn("The visit: {summary}.", slot: "summary"))
        #expect(!SiteWords.runsOn("Found “{summary}”, from {host}.", slot: "summary"))
        #expect(!SiteWords.runsOn("{summary} was booked.", slot: "summary"))
        #expect(!SiteWords.runsOn("{action}: {summary}.", slot: "summary"))
        #expect(!SiteWords.runsOn("Booked {label}.", slot: "summary"))
    }

    /// On the shipped kinds' own sentences: the visit's and the booking's ends run on, so the
    /// card says "Booked new concern or symptom, …"; their blocks follow a colon and the
    /// answer's end a quotation mark, so those keep the site's capital.
    @Test func theShippedKindsSentences() {
        let reason = "New concern or symptom, with Dr. Ada Quillfeather"
        let visit = CommitmentKinds.visit
        #expect(SiteWords.phrase(reason, for: "summary", in: visit.sheet.completed) == "new concern or symptom, with Dr. Ada Quillfeather")
        #expect(SiteWords.phrase(reason, for: "summary", in: visit.sheet.block) == reason)
        let booking = CommitmentKinds.booking
        #expect(SiteWords.phrase("Haircut", for: "summary", in: booking.sheet.completed) == "haircut")
        #expect(SiteWords.phrase("Haircut", for: "summary", in: booking.sheet.block) == "Haircut")
        let answer = CommitmentKinds.answer
        #expect(SiteWords.phrase("Direct debit", for: "summary", in: answer.sheet.completed) == "Direct debit")
    }
}
