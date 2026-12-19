import Testing
@testable import Scanning

/// The screen check's reading of a line (milestone 9, C2): exact first, then only the look-alike
/// classes, and nothing else passes.
struct ScreenReadTests {
    @Test func aLineReadAsShownIsExact() {
        #expect(ScreenRead.match("Total: $44.00", in: "placeanorder total:$44.00 approve") == .exact)
        // A full stop read as a comma is still the line.
        #expect(ScreenRead.match("See you at the station.", in: "seeyouatthestation,") == .exact)
    }

    @Test func aZeroReadAsOPassesThroughItsClassAlone() {
        #expect(ScreenRead.match("At 10:00 AM GMT+0; Ticket: General", in: "at10:00amgmt+o;ticket:general") == .alike([.zeroAndO]))
    }

    @Test func aCapitalIReadAsLOrABarPassesThroughItsClassAlone() {
        #expect(ScreenRead.match("Text: I've just left", in: "text:l'vejustleft") == .alike([.iAndL]))
        #expect(ScreenRead.match("Text: I've just left", in: "text:|'vejustleft") == .alike([.iAndL]))
        #expect(ScreenRead.match("Train's delayed, I'll be late", in: "train'sdelayed,i'ilbelate") == .alike([.iAndL]))
    }

    @Test func bothClassesAreNamedWhenALineNeedsBoth() {
        #expect(ScreenRead.match("Illness at 10:00", in: "lllnessat1o:oo") == .alike([.iAndL, .zeroAndO]))
    }

    @Test func aWrongDigitStillFails() {
        #expect(ScreenRead.match("Quantity: 2; Price each: $22.00", in: "quantity:3;priceeach:$22.00") == .missing)
        #expect(ScreenRead.match("December 12", in: "december17") == .missing)
    }

    @Test func aWrongLetterOutsideTheClassesStillFails() {
        #expect(ScreenRead.match("Saturday", in: "saturdav") == .missing)
    }

    @Test func aLineNotOnTheScreenFails() {
        #expect(ScreenRead.match("Total: $44.00", in: "placeanorderatbrindlefoodfair") == .missing)
        #expect(ScreenRead.match("", in: "anything") == .missing)
    }

    @Test func aMissingWordIsNeverSkipped() {
        #expect(ScreenRead.match("Ticket: General; Quantity: 2", in: "ticket:quantity:2") == .missing)
    }
}
