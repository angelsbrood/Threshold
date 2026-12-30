import Foundation
@testable import Mask
import Synchronization
import Testing

/// Where Claude gets a label for all that's hidden: each says nothing, stands for one thing everywhere, and comes back as what it was.
@Suite struct LabelTests {
    /// Says rightly what's private, needed and like another, by lists.
    struct Knowing: Picking {
        var facts: Set<String> = [], names: Set<String> = [], bears: Set<String> = [], unneeded: [String] = [], secret: [String] = [], why: [String] = [], unlike: Set<String> = ["none of these", "other"], answers: [String] = [], tells: [String] = [], people: Set<String> = [], safety: [String] = [], elses: [String] = [], near: [String] = []
        func picks(_ question: Question, from things: [String]) async throws -> Set<Int> {
            Set(things.indices.filter { index in
                let thing = things[index]
                return switch question.kind {
                case .isName: names.contains(thing.words[0].folded)
                case .isPrivate: facts.contains(Facts.singular(thing.folded))
                case .bears: bears.contains { thing.contains($0) }
                case .isNeeded: !unneeded.contains { thing.contains($0) }
                case .isTelling: unneeded.contains { thing.contains($0) }
                case .isSecret: secret.contains { thing.contains($0) }
                case .isWhy: why.contains { thing.contains($0) }
                case .isLike: !unlike.contains(thing.folded)
                case .answers: answers.contains { thing.contains($0) }
                case .givesAway: tells.contains { thing.folded.contains($0) }
                case .isRelation: people.contains(thing.words[0].folded)
                case .guards, .matters: safety.contains { thing.contains($0) }
                case .isElses: elses.contains { thing.contains($0) }
                case .reaches: near.contains { thing.contains($0) }
                default: false
                }
            })
        }
    }
    static let details = ["name": "Hettie Marlowe", "email": "hettie@marlowe.test", "tel": "07700 900123", "bday": "1991-04-07", "street-address": "12 Mill Lane", "address-level2": "Leeds", "postal-code": "LS6 2AB", "country-name": "United Kingdom"]

    private func key(_ ask: String, notes: [String] = [], details: [String: String] = Self.details, site: String = "Fernleigh Clinic", _ knowing: Knowing = Knowing()) -> Key {
        Key(Errand(ask: ask, notes: notes, details: details, site: site, purpose: "appointments", today: Date(timeIntervalSince1970: 1_798_400_000)), picker: knowing, draw: Seeded(5))
    }
    private func page(_ lines: [String], _ kind: Line.Kind = .text) -> Page { Page(title: "Fernleigh Clinic", lines: lines.enumerated().map { Line(kind, $1, place: $0) }) }
    private func shown(_ key: Key, _ lines: [String], _ kind: Line.Kind = .text) async throws -> [String] { try await key.shown(page(lines, kind)).lines.sorted { $0.place < $1.place }.prefix(lines.count).map(\.words) }

    @Test func oneThingHasOneLabelEverywhere() async throws {
        let key = key("Move Kasia's appointment about her knee to Friday.", Knowing(facts: ["knee"], names: ["kasia", "nowak"]))
        #expect(try await key.told().hasPrefix("Move [name 1]'s appointment about her [private 1] to Friday."))
        #expect(try await shown(key, ["Kasia Nowak", "KASIA, your knee class is on Friday", "Both knees", "Nowak family", "An elbow or a knee"]) == [
            "[name 1] [name 2]", "[name 1], your [private 1] class is on Friday", "Both [private 1 as plural]", "[name 2] family", "An elbow or a [private 1]",
        ])
        #expect(try await key.real("For [name 1] [name 2], about [private 1 as plural].", for: nil) == "For Kasia Nowak, about knees.")
    }

    /// Somebody whose name is in the site's own, or is a month's, is somebody all the same.
    @Test func aNameTheSiteOrTheCalendarHasTooIsHidden() async throws {
        let shop = key("Send flowers to Kasia.", notes: ["Rosa Nowak's number is 07700 900456."], site: "Rosa & Co Florist")
        _ = try await shop.told()
        let theirs = try await shown(shop, ["Rosa & Co Florist", "Rosa Nowak", "Rosa's birthday"])
        #expect(theirs[0] == "Rosa & Co Florist" && theirs[1].wholeMatch(of: /\[name \d+\] \[name \d+\]/) != nil && theirs[2] == "\(theirs[1].prefix { $0 != "]" })]'s birthday", "\(theirs)")
        let garage = key("Book my car in.", site: "Abu Bakr Garage")
        _ = try await garage.told()
        let its = try await shown(garage, ["Abu Bakr Garage", "Noor Abu Bakr, born 5 August 1979"])
        #expect(its[0] == "Abu Bakr Garage" && !its[1].contains("Bakr") && !its[1].contains("Noor"))
        let month = key("Is there anything on this weekend?", notes: ["April Nowak's number is 07700 900456."])
        _ = try await month.told()
        #expect(try await shown(month, ["April Nowak", "Can April come too?", "Sat 3 April", "April showers bouquet"])[..<3] == ["[name 1] [name 2]", "Can [name 1] come too?", "Sat 3 April"])
        // And who only the ask names is asked about, as a month after "for" is.
        #expect(try await key("Message August that I'm late.", Knowing(names: ["august"])).told().hasPrefix("Message [name 1] that I'm late."))
        #expect(try await key("Message August that I'm late.").told().hasPrefix("Message August that I'm late."))
        #expect(try await key("Ask Kahu whether Min-jun can come too.", Knowing(names: ["min"])).told().hasPrefix("Ask [name 1] whether [name 2] can come too."))
    }

    /// "Uncle" over a message is a name to the model, and "my uncle" is him.
    @Test func whoIsCalledUncleIsTheirUncle() async throws {
        let key = key("Is there anything on this weekend?", Knowing(names: ["uncle"]))
        _ = try await key.told()
        #expect(try await shown(key, ["Uncle"]) == ["[person 1]"])
        #expect(try await shown(self.key("Get a card for Kasia.", Knowing(names: ["name", "kasia"])), ["Name on the card"]) == ["Name on the card"])
        #expect(try await shown(key, ["Can my uncle come too?"]) == ["Can my [person 1] come too?"])
    }

    /// A name that's a word too, in small letters: whether somebody does something there, or is greeted.
    @Test func aNameInSmallLettersIsHiddenWhereItsSomebody() async throws {
        let key = key("Message Rose and Will that I'm late.", notes: ["May Nowak is coming.", "Pat Nowak too."], Knowing(names: ["rose", "will", "pat", "may"]))
        _ = try await key.told()
        let its = try await shown(key, ["rose liked this", "pat sent you a photo", "hi may, all ok?", "will ship on Monday", "may contain nuts", "a rose, a tulip", "you will get a pat on the back"])
        #expect(its[0].hasPrefix("[name") && its[1].hasPrefix("[name") && its[2].hasPrefix("hi [name"), "\(its)")
        #expect(Array(its[3...]) == ["will ship on Monday", "may contain nuts", "a rose, a tulip", "you will get a pat on the back"])
    }

    /// Nobody the ask knows: who's greeted, stands beside a name, or is all of a line.
    @Test func aStrangersNameInSmallLettersIsAskedAbout() async throws {
        let key = key("What time do they open on Saturday?", Knowing(names: ["april", "bo", "dev", "bekele", "leilani", "ozturk", "jean", "luc", "choi", "tendai", "holland", "june"], people: ["neighbour", "lodger"]))
        _ = try await key.told()
        let its = try await shown(key, ["hi april, all ok?", "hey bo!", "hi dev", "Tendai bekele", "leilani öztürk", "jean-luc choi", "April Holland", "June (my lodger)", "Relationship: neighbour"])
        for name in ["april", "bo", "dev", "bekele", "leilani", "öztürk", "jean", "luc", "choi", "holland", "june", "lodger", "neighbour"] { #expect(!its.joined(separator: "\n").has(name), "\(name): \(its)") }
        let open = ["hi there, all ok?", "hi all", "sold out", "add to basket", "in April 2027", "the neighbour's cat sleeps"]
        #expect(try await Array(shown(key, open).prefix(5)) == Array(open.prefix(5)))
    }

    /// A word that was the site's own on one page is asked about again where it stands beside somebody, and so is a month that has a birthday.
    @Test func whoStandsBesideSomebodyIsAskedAbout() async throws {
        let isSomebody = ["Bell Kasia", "BELL-KASIA-scan-05.jpg", "WARD/KASIA MX", "KASIA_WARD.pdf", "Kasia D'Angelo", "April & Kasia", "June and Kasia", "April's birthday", "de la Cruz, Kasia", "M e i", "M i n a", "LI-WEN-scan-09.jpg", "No results for “August”", "The O household", "May English's number", "WARD/JI-HO MX"]
        struct ByLine: Picking { let lines: [String]; func picks(_ question: Question, from things: [String]) async throws -> Set<Int> { Set(things.indices.filter { at in question.kind == .isRelation || question.kind == .isName && lines.contains { things[at].hasSuffix(": " + $0) } }) } }
        let key = Key(Errand(ask: "Message Kasia that I'm late.", notes: ["Ji-ho is my friend."], site: "Fernleigh Market", today: .now), picker: ByLine(lines: isSomebody + ["goddaughter here"]), draw: Seeded(5))
        _ = try await key.told()
        let open = ["Bell pepper, red", "Ward 3", "April's offers", "The O ring", "X y z", "S a l e", "Plan B"]
        let same = try await shown(key, open)
        #expect(same == open, "\(same)")
        let its = try await shown(key, isSomebody).joined(separator: "\n")
        for name in ["bell", "ward", "angelo", "d'angelo", "april", "june", "may", "cruz", "li", "wen", "august", "M e i", "M i n a", "O"] { #expect(!its.has(name), "\(name): \(its)") }
        #expect(!its.contains("de la"), "\(its)")
        #expect(try await shown(key, ["Get in touch with Kasia", "Message Kasia"]) == ["Get in touch with [name 1]", "Message [name 1]"])
    }

    /// Whoever was taken for a name is asked about as what they are to somebody, and so is a word the Mac misreads.
    @Test func aRelationIsOneWhateverItWasTakenFor() async throws {
        let key = key("What time do they open on Saturday?", Knowing(names: ["goddaughter"], people: ["goddaughter", "neighbour"]))
        _ = try await key.told()
        let its = try await shown(key, ["hi goddaughter, all ok?", "my goddaughter", "my neighbour eats nothing that isn't halal"])
        #expect(its[1].wholeMatch(of: /my \[[a-z]+ \d+\]/) != nil && its[2].hasPrefix("my [person"), "\(its)")
    }

    /// Somebody who's called like the site: a word of its name by itself is asked about, and its name stays.
    @Test func whoeverIsCalledLikeTheSiteIsAskedAbout() async throws {
        func read(_ names: Set<String>) async throws -> (told: String, lines: [String]) {
            let key = key("Swap my Tuesday with Hye-jin's Friday.", site: "Hye-jin & Co Pharmacy", Knowing(names: names))
            return try await (key.told(), self.shown(key, ["Hye-jin & Co Pharmacy", "Hye-jin & Co, open until 9", "Write to Hye-jin", "Our pharmacy"]))
        }
        let (told, lines) = try await read(["hye"])
        #expect(told.hasPrefix("Swap my Tuesday with [name 1]'s Friday."), "\(told)")
        #expect(lines == ["Hye-jin & Co Pharmacy", "Hye-jin & Co, open until 9", "Write to [name 1]", "Our pharmacy"])
        let family = key("What time do they open on Saturday?", site: "de la Cruz Pharmacy", Knowing(names: ["de"]))
        let its = try await shown(family, ["de la Cruz Pharmacy", "de la Cruz, Kasia", "Write to J. de la Cruz"])
        #expect(its[0] == "de la Cruz Pharmacy" && !its[1...].joined().contains("Cruz"), "\(its)")
        // After a first name it's a surname, whatever the model says.
        let sure = try await shown(key("Write to Kasia", site: "de la Cruz Pharmacy", Knowing(names: ["kasia"])), ["de la Cruz Pharmacy", "Kasia de la Cruz", "De la Cruz"])
        #expect(sure == ["de la Cruz Pharmacy", "[name 2] [name 3]", "[name 3]"], "\(sure)")
        // By themselves, too: first in a list, or before who it is.
        for (site, line, name) in [("Ben-Ami & Co Dental", "Ben-Ami, Yael", "ben"), ("Wanjiru Dental", "Wanjiru (Grandpa)", "wanjiru")] {
            let its = try await shown(key("What time do they open on Saturday?", site: site, Knowing(names: [name, "yael"])), [site, line])
            #expect(its[0] == site && !its[1].contains("Ami") && !its[1].contains("Wanjiru"), "\(its)")
        }
        // "Goff" is a word too, and "Le Goff" two of the three in the site's name.
        let short = key("What time do they open on Saturday?", site: "Le Goff Dental", Knowing(names: ["rosa", "le"])), open = try await shown(short, ["Le Goff Dental", "Rosa Le Goff", "Le Goff, Rosa", "Order for Rosa Le Goff"])
        #expect(open[0] == "Le Goff Dental" && !open[1...].joined().contains("Goff"), "\(open)")
        // With no model to ask, it's the site.
        let alone = Key(Errand(ask: "Swap my Tuesday with Hye-jin's Friday.", site: "Hye-jin & Co Pharmacy", today: .now), draw: Seeded(5))
        _ = try await alone.told()
        #expect(try await shown(alone, ["Write to Hye-jin"]) == ["Write to Hye-jin"])
        #expect(try await read([]).told.hasPrefix("Swap my Tuesday with Hye-jin's Friday."))
    }

    /// Letters that are somebody's: those of a signature, one after a name, and both of a name in brackets.
    @Test func aLetterOfAStrangerIsHidden() async throws {
        let key = key("What time does Oskar Lindqvist open on Saturday?", notes: ["芳 is coming, and Paris Nowak."], Knowing(names: ["oskar", "lindqvist", "kasia"]))
        _ = try await key.told()
        func isLike(_ line: String, _ form: Regex<Substring>) async throws { let its = try await shown(key, [line])[0]; #expect(its.wholeMatch(of: form) != nil, "\(its)") }
        try await isLike("Yours, L.F.", /Yours, \[initials \d+\]\./)
        try await isLike("Thanks, A.d.", /Thanks, \[initials \d+\]\./)
        try await isLike("Yours, S.K.", /Yours, \[initials \d+\]\./)
        try await isLike("“Best in town” – N. Ó", /“Best in town” – \[initials \d+\]/)
        try await isLike("“Best in town” – J. von Lindqvist", /“Best in town” – \[initial \d+\]\. \[name \d+\]/)
        try await isLike("Passenger 1: O/OSKAR MX", /Passenger 1: \[initial \d+\]\/\[name \d+\] MX/)
        try await isLike("“Best in town” – A. de la Lindqvist", /“Best in town” – \[initial \d+\]\. \[name \d+\]/)
        try await isLike("Kasia_Ó_CV.pdf", /\[name \d+\]_\[initial \d+\]_CV.pdf/)
        try await isLike("“Best in town” – L. St. Lindqvist", /“Best in town” – \[initial \d+\]\. St\. \[name \d+\]/)
        try await isLike("“Best in town” – G. Stone", /“Best in town” – \[initial \d+\]\. \[name \d+\]/)
        #expect(try await shown(key, ["Kasia\nÓ"])[0].wholeMatch(of: /\[name \d+\]\n\[initial \d+\]/) != nil)
        try await isLike("5 stars from Paris K.", /5 stars from \[[a-z]+(?: \d+)?\] \[initial \d+\]\./)
        try await isLike("Kasia-hoO", /\[name \d+\]-\[initials \d+\]/)
        try await isLike("oskar o", /\[name \d+\] \[initial \d+\]/)
        try await isLike("Dear Mx O,", /Dear Mx \[name \d+\],/)
        try await isLike("芳M", /\[initials \d+\]/)
        try await isLike("5 stars from Kasia b.", /5 stars from \[name \d+\] \[initial \d+\]\./)
        try await isLike("Lead guest: Oskar Lindqvist (OL)", /Lead guest: \[name \d+\] \[name \d+\] \(\[initials \d+\]\)/)
        try await isLike("Lead guest: Oskar Lindqvist (XT)", /Lead guest: \[name \d+\] \[name \d+\] \(XT\)/)
        #expect(try await shown(key, ["Paris Nowak", "NP"])[1].wholeMatch(of: /\[initials \d+\]/) != nil)
        try await isLike("Kasia I can't eat nuts", /\[name \d+\] I can't eat nuts/)
        let open = ["Open until 5 P.M.", "Ships to the U.S.", "Size M.", "XS", "Boston, M.A.", "I can't eat nuts", "Plan A.", "Sizes, S.M. and L"]
        #expect(try await shown(key, open) == open)
    }

    /// A surname before the name, letters with a space between them, and a name in an address of the web.
    @Test func aNameWrittenAnotherWayIsHidden() async throws {
        let key = key("Message Dawn Field and Seo-yeon O that I'm late.", notes: ["Pål Nowak, Ji-ho Nowak, Min-jun Nowak and Éric Nowak are coming."], Knowing(names: ["field", "min", "min-jun", "june"]))
        _ = try await key.told()
        func isAll(_ lines: [String], _ form: Regex<AnyRegexOutput>, _ at: SourceLocation = #_sourceLocation) async throws {
            let its = try await shown(key, lines)
            #expect(its.allSatisfy { $0.wholeMatch(of: form) != nil }, "\(its)", sourceLocation: at)
        }
        try await isAll(["Field, Dawn", "Field, June"], Regex(/\[name \d+\], \[name \d+\]/))
        try await isAll(["O, Seo-yeon"], Regex(/\[initial \d+\], \[name \d+\]/))
        try await isAll(["Seo-yeon O's coat"], Regex(/\[name \d+\] \[initial \d+\]'s coat/))
        try await isAll(["D a w n", "S e o - y e o n", "B o h d a n", "Dawn", "Ji-ho", "min-jun"], Regex(/\[name \d+\]/))
        try await isAll(["pål liked this", "ji-ho liked this"], Regex(/\[name \d+\] liked this/))
        try await isAll(["?user=%C3%89ric&page=2"], Regex(/\?user=\[other handle \d+\]&page=2/))
        try await isAll(["%C3%89ric_scan.pdf", "%C3%89ric.pdf"], Regex(/\[(?:name|other handle) \d+\]\.pdf/))
        try await isAll(["https://pages.test/u/ase-lindqvist"], Regex(/https:\/\/pages\.test\/u\/\[other handle \d+\]/))
        try await isAll(["Á n h"], Regex(/\[name \d+\]/))
        let theirs = ["A B C", "X y z", "S m a l l", "100%25 wool"]
        #expect(try await shown(key, theirs) == theirs)
        #expect(try await key.real(shown(key, ["D a w n"])[0], for: nil) == "D a w n")
    }

    /// The person's own code, which is one only beside its town.
    @Test func aCodeOfAnyCountryIsTheirs() async throws {
        let key = key("What time do they open on Saturday?", details: ["address-level2": "Kraków", "postal-code": "31-147"])
        _ = try await key.told()
        let its = try await shown(key, ["31-147 Kraków", "Your postcode: 31-147"])
        #expect(its == ["[postcode] [town]", "Your postcode: [postcode]"], "\(its)")
        let run = try await shown(key, ["31147 Kraków"])[0]
        #expect(run.hasPrefix("[postcode"), "\(run)")
    }

    /// A word that's the site's in one line is somebody's in a list of names; and letters over a name are theirs either way round.
    @Test func aSurnameInAListIsAskedAboutThere() async throws {
        struct ByLine: Picking { func picks(_ question: Question, from things: [String]) async throws -> Set<Int> { Set(things.indices.filter { question.kind == .isName && things[$0].contains("Field, Dawn") }) } }
        let key = Key(Errand(ask: "Message Dawn that I'm late.", site: "Fernleigh Books", today: .now), picker: ByLine(), draw: Seeded(5))
        _ = try await key.told()
        #expect(try await shown(key, ["The Field Guide to Birds"]) == ["The Field Guide to Birds"])
        #expect(try await shown(key, ["Field, Dawn"])[0].wholeMatch(of: /\[name \d+\], \[name \d+\]/) != nil)
        let its = try await shown(key, ["芳王", "王 芳"])
        #expect(!its.joined().contains { "芳王".contains($0) }, "\(its)")
    }

    /// What's beside it in a list has a label too, or what's missing would say which it is. "None of these" stands for itself.
    @Test func whatStandsBesideItInAListIsHiddenToo() async throws {
        let key = key("Book me in about my knee.", Knowing(facts: ["knee"])), offered = ["Shoulder", "Hip", "Knee", "Elbow", "None of these"]
        _ = try await key.told()
        let its = try await shown(key, offered, .choice)
        #expect(its == ["[private 2]", "[private 3]", "[private 1]", "[private 4]", "None of these"])
        #expect(try await shown(key, ["Hip clinic", "Hips and knees"]) == ["[private 3] clinic", "[private 3 as plural] and [private 1 as plural]"])
        for (label, real) in zip(its, offered) { #expect(try await key.real(label, for: nil).folded == real.folded) }
    }

    /// But for what the ask itself says: the errand hangs on that, and Claude has to find it.
    @Test func whatIsToldStaysOpenBesideIt() async throws {
        let key = key("Move the Advent dinner, and say it's for Shabbat.", Knowing(facts: ["shabbat"])), offered = ["Shabbat", "Advent", "Lent", "None of these"]
        for _ in 0..<2 {
            #expect(try await shown(key, offered, .choice).dropFirst().first == "Advent")
            #expect(try await key.told().hasPrefix("Move the Advent dinner, and say it's for [private 1]."))
        }
        #expect(try await shown(key, offered, .choice) == ["[private 1]", "Advent", "[private 2]", "None of these"])
    }

    /// One or many of it: the errand hangs on "a weekend", and the list of what they're free for has "Weekends" beside what's private.
    @Test func whatIsToldStaysOpenAsAPluralToo() async throws {
        for (ask, beside) in [("Borrow the drill for a weekend", "Weekends"), ("Find something for my early starts", "Early start"), ("Ask about parties", "Party")] {
            let key = key(ask + ". I work night shifts.", Knowing(facts: ["night", "shift"]))
            _ = try await key.told()
            let its = try await shown(key, ["Night shifts", beside, "Dog walking"], .choice)
            #expect(its[1] == beside && its[0].hasPrefix("[") && its[2].hasPrefix("["), "\(its)")
        }
    }

    /// So too beside a thing of two words, beside a plural, and beside a name.
    @Test func whatStandsBesideMoreThanAWordIsHiddenToo() async throws {
        for (word, beside) in [("Hearing aid", ["Glasses", "Walking stick"]), ("Nuts", ["Gluten", "Shellfish"]), ("Kasia", ["Long", "Dawn"])] {
            let key = key("Ask about \(word == "Kasia" ? word : word.lowercased()).", Knowing(facts: ["hearing", "aid", "nut"], names: ["kasia"]))
            _ = try await key.told()
            let its = try await shown(key, [beside[0], word, beside[1], "None of these"], .choice)
            #expect(its.dropLast().allSatisfy { $0.hasPrefix(word == "Kasia" ? "[name " : "[private ") && $0.hasSuffix("]") } && Set(its).count == 4 && its.last == "None of these", "\(its)")
        }
    }

    /// What isn't told has a label as well: Claude can hand it on, and knows it again on the page.
    @Test func aPartThatIsntToldCanBeHandedOn() async throws {
        let key = key("Cancel my class on Friday, because my daughter has started dialysis.", Knowing(facts: ["dialysis"], unneeded: ["dialysis"]))
        #expect(try await key.told().hasPrefix("Cancel my class on Friday, because [private 1]."))
        #expect(try await key.real("I can't come, since [private 1].", for: Line(.box, "Message", place: 3)) == "I can't come, since my daughter has started dialysis.")
        #expect(try await shown(key, ["You wrote: my daughter has started dialysis."]) == ["You wrote: [private 1]."])
        #expect(try await !shown(key, ["Dialysis unit"])[0].contains("ialysis"))
    }

    /// A part that sounds needed stays home if it's a secret that only says why; one that's only either of them is told.
    @Test func aSecretReasonStaysHome() async throws {
        let note = "I need Friday evening free, and nobody at work knows. I'm new there."
        func told(_ secret: [String], _ why: [String]) async throws -> String {
            try await key("Swap my late shift", notes: [note], Knowing(bears: ["Friday"], secret: secret, why: why)).told()
        }
        #expect(try await !told(["nobody"], ["nobody"]).contains("nobody"))
        #expect(try await told(["nobody"], ["nobody"]).contains("Friday evening free"))
        for (secret, why) in [(["nobody"], []), ([], ["nobody"]), (["nobody"], ["new"])] as [([String], [String])] { #expect(try await told(secret, why).contains(note), "\(secret), \(why)") }
    }

    /// Whom a note is about is told with it, though nobody thinks that it's needed: the labels say nothing.
    @Test func whomItIsAboutIsAlwaysSaid() async throws {
        let key = key("Is there a flood warning where my sister lives?", notes: ["My sister (Kasia) lives by the lock, where she grew up."], Knowing(names: ["kasia"], bears: ["lock"], unneeded: ["My sister", "Kasia", "grew up"]))
        let told = try await key.told()
        #expect(told.contains("\nMy [person 1] ([name 1]) lives by the lock, [private 1]."), "\(told)")
    }

    @Test func whatThePersonAnswersIsTold() async throws {
        let key = key("Apply for the job.", Knowing(facts: ["divorce"]))
        _ = try await key.told()
        #expect(try await key.told("Four weeks, because of the divorce.", isAnswer: true) == "Four weeks, because of the [private 1].")
    }

    /// A part that stayed home comes in when a page asks for it.
    @Test func aPartThatsAskedForIsToldThen() async throws {
        let key = key("Apply for the job. I'm on a month's notice.", Knowing(unneeded: ["notice"], answers: ["month's notice"]))
        #expect(try await key.told().hasPrefix("Apply for the job. [private 1]."))
        let page = Page(title: "Apply", lines: [Line(.box, "How much notice do you have to give?", place: 0)])
        #expect(try await key.shown(page).lines.last?.words == "The person has noted, for what's asked here: I'm on a month's notice.")
    }

    @Test func detailsAreKnownHoweverTheyreWritten() async throws {
        let key = key("Book me in.", Knowing(names: ["ines"]))
        _ = try await key.told()
        let real = ["Hettie Marlowe", "Hettie", "7 April 1991", "United Kingdom", "07/04/1991", "Born 25 October 2014: Ines", "Delivery in the UK", "Call +44 161 496 0148 or 0161 496 0148", "Ines, 25/10/2014", "CONTACT US", "h•••@marlowe.test", "Order FW-2024-01934"]
        let its = try await shown(key, real)
        #expect(its == [
            "[full name]", "[given name]", "[birthday]", "[country]", "[birthday as 31/12/1999]", "Born [date 1]: [name 1]", "Delivery in the [country as form 2]", "Call [other phone 1] or [other phone 1 as form 2]", "[name 1], [date 1 as 31/12/1999]", "CONTACT US", "[private 1]", "Order [number 1]",
        ])
        for (one, was) in zip(its, real) { #expect(try await key.real(one, for: nil) == was) }
        #expect(try await key.real("[date 1 as December 31, 1999]", for: nil) == "October 25, 2014")
        #expect(try await key.real("[birthday]", for: Line(.box, "Day", place: 0, asks: ["bday-day"])) == "07")
    }

    @Test func lettersBesideANameAreHiddenToo() async throws {
        let key = key("Write to Kasia Nowak.", Knowing(names: ["kasia", "nowak"]))
        _ = try await key.told()
        let real = ["K\nKasia Nowak", "KN\nKasia Nowak", "K. Nowak", "Kasia N.", "Yours, K.N."], its = try await shown(key, real)
        #expect(its == ["[initial 1]\n[name 1] [name 2]", "[initials 1]\n[name 1] [name 2]", "[initial 1]. [name 2]", "[name 1] [initial 2].", "Yours, [initials 1 as form 2]."])
        for (one, was) in zip(its, real) { #expect(try await Table.key(key.real(one, for: nil)) == Table.key(was)) }
    }

    /// Whatever may be a name beside somebody is asked about: hidden after a yes, open after a no, and only in the line it's asked in.
    @Test(arguments: ClefOnRealWords.beside.indices) func whoStandsBesideSomebodyIsAskedAbout(_ index: Int) async throws {
        let (line, word, isName) = ClefOnRealWords.beside[index], key = key("Write to Kasia and Wen.", Knowing(names: Set(["kasia", "wen"] + (isName ? [word.words[0].folded, word.folded] : []))))
        _ = try await key.told()
        let its = try await shown(key, [line])[0]
func spaced(_ text: String) -> String { " " + text.words.map(\.text).joined(separator: " ") + " " }
        #expect((its == line || spaced(its).contains(spaced(word))) != isName, "\(its)")
        #expect(try await Table.key(key.real(its, for: nil)) == Table.key(line))
    }

    /// So is a word of the site's own name, where it stands like somebody, and a month in a list of people or by itself; and whoever's
    /// page it is, however short the name.
    @Test func whoIsCalledLikeTheSiteOrAMonthIsAskedAbout() async throws {
        for line in ["Write to Mere", "Kasia, Mere", "Kasia, Mere (4 May)", "The Mere household", "Mere Kasia", "You: tell Mere I'm late", "Mere sent you a photo", "Kasia, Jun", "Kasia, Jun (4 May)", "Jun", "/people/芳/photos"] {
            let key = Key(Errand(ask: "Write to Kasia.", site: "Mere Savings", today: .now), picker: Knowing(names: ["kasia", "mere", "jun", "芳"]))
            _ = try await key.told()
            let its = try await shown(key, [line])[0]
            #expect(!["Mere", "Jun", "芳"].contains { its.contains($0) }, "\(its)")
        }
        let key = Key(Errand(ask: "Write to Kasia.", site: "Mere Savings", today: .now), picker: Knowing(names: ["kasia", "mere", "jun"]))
        _ = try await key.told()
        let real = ["Mere app", "Mere", "Jun", "Aug"]
        #expect(try await shown(key, real) == real)
    }

    /// And so is a word that was none by itself.
    @Test func aWordThatWasNoneIsAskedAboutBesideSomebody() async throws {
        struct Minding: Picking { func picks(_ question: Question, from things: [String]) async throws -> Set<Int> {
            question.kind != .isName ? [] : Set(things.indices.filter { index in ["Kasia", "Ji-ho", "Jo"].contains { things[index].contains("\"\($0)\"") } || !things[index].hasSuffix(": Ward") && !things[index].hasSuffix(": D'Angelo") && (things[index].hasPrefix("\"W") || things[index].hasPrefix("\"D")) })
        } }
        for line in ["Ward Kasia", "Kasia Ward", "KASIA_WARD.pdf", "KASIA/WARD MR", "Ward Ji-ho", "Kasia D'Angelo", "Kasia-D'Angelo.pdf"] {
            let key = Key(Errand(ask: "Write to Kasia and Ji-ho.", site: "Marlowe Savings", today: .now), picker: Minding())
            _ = try await key.told()
            #expect(try await shown(key, ["Ward", "D'Angelo"]) == ["Ward", "D'Angelo"])
            let its = try await shown(key, [line])[0]
            #expect(!["ward", "angelo"].contains { its.folded.contains($0) }, "\(its)")
        }
    }

    /// Where no capital says that it's one surname, what stands between two names is of it, whatever the model says of "bin" and "de la".
    @Test func whatStandsBetweenTwoNames() async throws {
        struct Minding: Picking { func picks(_ question: Question, from things: [String]) async throws -> Set<Int> {
            question.kind != .isName ? [] : Set(things.indices.filter { index in ["abdulrahman", "rashid", "maria", "cruz", "pieter", "berg", "omar", "masri", "jean", "goff", "luca", "hettie", "boom", "marlowe"].contains(String(things[index].split(separator: "\"")[0]).folded) })
        } }
        for line in ["abdulrahman bin rashid", "ABDULRAHMAN BIN RASHID", "maria de la cruz", "pieter van den berg", "omar al-masri", "jean le goff", "F. De Luca", "hettie ten boom"] {
            let key = Key(Errand(ask: "Order lunch", site: "Marlowe Savings", today: .now), picker: Minding())
            let its = try await shown(key, [line, "Bin collection on Friday"])
            #expect(its[0].wholeMatch(of: #/\[(name|initial) \d+\]\.? \[name \d+\]/#) != nil && its[1] == "Bin collection on Friday", "\(line) -> \(its)")
        }
        for (line, its) in [("hettie ten minutes late", "[name 2] ten minutes late"), ("photos of hettie", "photos of [name 2]"), ("a parcel for omar, by marlowe savings", "a parcel for [name 2], by marlowe savings"), ("a rich hand cream", "a rich hand cream"),
                            ("more from marlowe", "more from marlowe"), ("hettie of omar", "[name 2] of [name 3]"), ("a parcel for pieter van den berg at noon", "a parcel for [name 2] [name 3] at noon")] {
            let key = Key(Errand(ask: "Order lunch", site: "Marlowe Savings", today: .now), picker: Minding())
            let shown = try await shown(key, [line])
            #expect(shown == [its], "\(shown)")
        }
        // Without a model such a word is nobody, or half a menu would be hidden, but beside a name it's one.
        let its = try await shown(Key(Errand(ask: "Write to Hettie", site: "Marlowe Savings", today: .now), picker: nil), ["new photos from hettie öztürk, all of them"])
        #expect(its[0].wholeMatch(of: /new photos from \[name \d\] \[name \d\], all of them/) != nil, "\(its)")
        #expect(try await shown(Key(Errand(ask: "Order lunch", site: "Marlowe Savings", today: .now), picker: nil), ["a plate of lamb bhuna"]) == ["a plate of lamb bhuna"])
    }

    /// Each question once, however many times stand under it; and none about what only begins a sentence. Beside somebody or before what they did it's asked about.
    @Test func nothingIsAskedInVain() async throws {
        final class Listening: Picking {
            let asked = Mutex<[[String]]>([])
            func picks(_ question: Question, from things: [String]) async throws -> Set<Int> {
                guard question.kind == .isName else { return [] }
                asked.withLock { $0.append(things) }
                return Set(things.indices.filter { things[$0].contains("Pickle") || things[$0].hasPrefix("\"How\"") || things[$0].hasPrefix("\"The\"") })
            }
        }
        let listening = Listening(), key = Key(Errand(ask: "Order lunch", site: "Marlowe Savings", today: .now), picker: listening)
        let times = ["10:00", "11:00", "12:00"].enumerated().map { Line(.choice, $1, question: "Pickle comes today", place: $0) }
        let shown = try await key.shown(Page(title: "", lines: times + [Line(.text, "Pickle comes at noon", place: 4), Line(.text, "What time today", place: 5), Line(.text, "Your order", place: 6), Line(.text, "How sent you a photo", place: 7), Line(.text, "Write to How", place: 8), Line(.text, "The is ill today", place: 9)]))
        let asked = listening.asked.withLock { Array($0.joined()) }
        #expect(Set(asked).count == asked.count && asked.contains { $0.contains("Pickle comes today") } && !asked.contains { $0.contains("\"What\"") || $0.contains("\"Your\"") }, "\(asked)")
        // Whatever stands more than once is hidden everywhere.
        #expect(!shown.texts.contains { $0.contains("Pickle") || $0.contains("How") || $0.contains("The") } && shown.lines.compactMap(\.question).count == 3, "\(shown.texts)")
    }

    /// The letter after a name that's a town's, too, and a surname with a mark in it isn't a name spaced out.
    @Test func whereALetterBelongs() async throws {
        let key = key("Write to Jo and O'Brien.", details: ["address-level2": "Paris"], Knowing(names: ["jo", "o'brien"]))
        _ = try await key.told()
        let its = try await shown(key, ["Paris K.", "J O'Brien"])
        #expect(!its[0].contains("K") && !its[1].contains("Brien") && !its[1].contains("'"), "\(its)")
        for (one, was) in zip(its, ["Paris K.", "J O'Brien"]) { #expect(try await Table.key(key.real(one, for: nil)) == Table.key(was)) }
    }

    /// Each half of a name of two words is somebody too: spaced out they stand by themselves.
    @Test func halfOfANameIsSomebodyToo() async throws {
        let key = key("What time do they open?", details: ["name": "Lee Ann D'Angelo", "given-name": "Lee Ann", "family-name": "D'Angelo"], Knowing(names: ["lee", "ann"]))
        _ = try await key.told()
        let real = ["Lee Ann", "L e e   A n n"], its = try await shown(key, real)
        #expect(!its[1].contains("L e e") && !its[1].contains("A n n"), "\(its)")
        for (one, was) in zip(its, real) { #expect(try await Table.key(key.real(one, for: nil)) == Table.key(was)) }
    }

    /// What a word was in one line it needn't be in the next.
    @Test func aNoHoldsForItsLine() async throws {
        struct Minding: Picking { func picks(_ question: Question, from things: [String]) async throws -> Set<Int> {
            question.kind != .isName ? [] : Set(things.indices.filter { things[$0].contains("Kasia") && !things[$0].contains("Bell") || things[$0].hasSuffix("Bell") })
        } }
        let key = Key(Errand(ask: "Write to Kasia.", site: "Marlowe Savings", today: .now), picker: Minding())
        _ = try await key.told()
        let first = try await shown(key, ["Bell Kasia"])[0]
        #expect(first.hasPrefix("Bell [name"), "\(first)")
        #expect(try await shown(key, ["Bell"])[0].hasPrefix("["))
    }

    /// A letter over a name goes where the name goes, and its number says nothing of where they stood.
    @Test func aLetterGoesWithItsName() async throws {
        let key = key("Write to Kasia.", Knowing(names: ["kasia", "bea", "zofia"]))
        _ = try await key.told()
        let real = ["B", "Bea", "K", "Kasia", "Z", "Zofia"], its = try await key.shown(Page(title: "People", lines: real.enumerated().map { Line($0 % 2 == 0 ? .text : .link, $1, place: $0) })).lines
        #expect(its.map(\.words) == ["[initial 1]", "[name 1]", "[initial 2]", "[name 2]", "[initial 3]", "[name 3]"])
        #expect(its[1].place == 3 && stride(from: 0, to: 6, by: 2).allSatisfy { its[$0].place + 1 == its[$0 + 1].place })
        for line in its { #expect(try await key.real(line.words, for: nil).folded == real[line.place].folded) }
    }

    /// "The US" is where somebody lives, "contact us" isn't, and "an" would say how the hidden word begins.
    @Test func smallWordsAreReadForWhatTheyAre() async throws {
        let key = key("Book me in about my elbow.", details: ["name": "Hettie Marlowe", "country-name": "United States"], Knowing(facts: ["elbow"]))
        _ = try await key.told()
        let real = ["An elbow class", "Ships to the US", "Contact us", "CONTACT US"], its = try await shown(key, real)
        #expect(its == ["A [private 1] class", "Ships to the [country as form 2]", "Contact us", "CONTACT US"])
        for (one, was) in zip(its, real) { #expect(try await key.real(one, for: nil) == was) }
    }

    @Test func whoSomebodyIsStaysHome() async throws {
        let key = key("Add my sister to the account.", Knowing(names: ["kasia"], people: ["landlady"]))
        #expect(try await shown(self.key("Who's on the lease?", Knowing(people: ["landlady"])), ["Relationship: landlady", "Relation to you: landlady", "Rent: monthly"]) == ["Relationship: [person 1]", "Relation to you: [person 1]", "Rent: monthly"])
        #expect(try await key.told().hasPrefix("Add my [person 1] to the account."))
        #expect(try await shown(key, ["My late husband", "Sisters", "Kasia (my landlady)", "Ex-husband", "The husband"]) == ["My [person 2]", "[person 1 as plural]", "[name 1] (my [person 3])", "[person 4]", "The [person 5]"])
    }

    /// A line that gives it away by what it means has a label as a whole, and is the same line when Claude hands it back.
    @Test func aLineThatGivesItAwayHasALabel() async throws {
        let key = key("Book me in about my knee.", Knowing(facts: ["knee"], tells: ["cartilage", "replacement"]))
        _ = try await key.told()
        let real = ["For worn cartilage in runners", "Knee replacement class", "Opening hours"], its = try await shown(key, real)
        #expect(its == ["[private 2]", "[private 1] [private 3] class", "Opening hours"])
        for (one, was) in zip(its, real) { #expect(try await Table.key(key.real(one, for: nil)) == Table.key(was)) }
    }

    /// "Duluth, MN", without a postcode: the two letters after the town are the state's, and those of somebody called so elsewhere are theirs.
    @Test func aStateAfterItsTown() async throws {
        let key = Key(Errand(ask: "Order a kettle.", details: ["address-level2": "Duluth", "address-level1": "MN", "given-name": "Al", "family-name": "Lindqvist"], site: "Fenn", today: .now), picker: Knowing(names: ["duluth"]), draw: Seeded(1))
        _ = try await key.told()
        let lines = ["Delivery to Duluth, MN", "Duluth, MN 55802", "Made in Duluth, MN, since 1990", "MN\nMark Ng", "MN"], its = try await shown(key, lines)
        #expect(Array(its[..<3]) == ["Delivery to [town], [state or region]", "[town], [state or region] [postcode]", "Made in [town], [state or region], since 1990"] || its[1].hasPrefix("[town], [state or region] [other postcode") && its[0] == "Delivery to [town], [state or region]" && its[2] == "Made in [town], [state or region], since 1990", "\(its)")
        #expect(its[3].hasPrefix("[initials 1]\n") && its[4] == "[state or region]", "\(its)")
        for (one, was) in zip(its, lines) { #expect(try await key.real(one, for: nil) == was) }
    }

    /// What home writes for a label is written as the person wrote it.
    @Test func aLabelIsWrittenAsThePersonDid() async throws {
        let key = key("Order flowers for my sister, and tell Mum I'm on Warfarin. James' coat goes to Noah.", Knowing(facts: ["warfarin"], names: ["james", "noah"])), told = try await key.told()
        #expect(told.hasPrefix("Order flowers for my [person 1], and tell [person 2] I'm on [private 1]. [name 1]'s coat goes to [name 2]."), "\(told)")
        #expect(try await key.real("[person 2], my [person 1] is on [private 1], and it's [name 1]'s. It's [name 2]'s.", for: nil) == "Mum, my sister is on Warfarin, and it's James'. It's Noah's.")
        #expect(try await key.real(shown(key, ["MUM", "James’ order", "James’s order"])[1], for: nil) == "James’ order")
    }

    /// "芳" is a name as it stands, and "Ó" is one letter, however its accent is written.
    @Test func aNameMayBeOneCharacter() async throws {
        let key = key("芳 Quillon's number is 07700 900456, and 王 Nowak's is on the list. Ask Dr 李.", Knowing(names: ["nowak", "quillon"])), told = try await key.told()
        #expect(told.hasPrefix("[name ") && !["芳", "王", "李"].contains { told.contains($0) }, "\(told)")
        #expect(try await key.real(told.components(separatedBy: "\n")[0], for: nil).hasPrefix("芳 Quillon's number is 07700 900456, and 王 Nowak's is on the list. Ask Dr 李."))
        for line in ["\u{D3}rla Nowak", "O\u{301}. Nowak", "Nowak O\u{301}", "O\u{301}.N."] {
            let its = try await shown(key, ["\u{D3}rla Nowak", line])[1]
            #expect(!its.unicodeScalars.contains { $0.value == 0x301 }, "\(its)")
            #expect(try await key.real(its, for: nil).decomposedStringWithCanonicalMapping == line.decomposedStringWithCanonicalMapping)
        }
    }

    /// How a name ends isn't said by an apostrophe either.
    @Test func whoseItIsSaysNoLetter() async throws {
        let key = key("James' coat goes to Noah. Find a doctors' surgery.", Knowing(facts: ["doctor"], names: ["james", "noah"]))
        #expect(try await key.told().hasPrefix("[name 1]'s coat goes to [name 2]. Find a [private 1 as plural]'s surgery."))
        #expect(try await key.real("[name 1]'s coat, [name 2]'s, and the [private 1 as plural]'s surgery", for: nil) == "James' coat, Noah's, and the doctors' surgery")
        #expect(try await key.real(shown(key, ["James’ order"])[0], for: nil) == "James’ order")
    }

    /// No site can call something of its own by a label's name.
    @Test func aSitesOwnBracketsAreNoLabel() async throws {
        let key = key("Book me in.")
        _ = try await key.told()
        let its = try await shown(key, ["Write [postcode] here", "[New] Classes on Friday"])
        #expect(its == ["Write [private 1] here", "[New] Classes on Friday"])
        #expect(try await key.real(its[1], for: nil) == "[New] Classes on Friday")
        await #expect(throws: Key.Refusal.self) { try await key.real(its[0], for: nil) }
    }

    @Test func aLabelLeftOverIsFoundAndAnUnknownOneRefused() async throws {
        let key = key("Write to Kasia about my knee.", Knowing(facts: ["knee"], names: ["kasia"]))
        _ = try await key.told()
        #expect(key.madeUp(in: "to=%5Bname+1%5D&about=a [private 1 as plural]") == ["[name 1]", "[private 1]"])
        #expect(key.madeUp(in: "private 1, name 1 and user[name]=").isEmpty)
        #expect(Set(key.everyMadeUp).isSuperset(of: ["[name 1]", "[private 1]", "[postcode]"]))
        for unknown in ["[private 9]", "Dear [name 4]", "[name 1 as something]"] { await #expect(throws: Key.Refusal.self) { try await key.real(unknown, for: nil) } }
    }

    /// The numbers go by what Claude has seen first, and by nothing the key knows.
    @Test func aNumberSaysNothing() async throws {
        let key = key("Write to my cousin.", notes: ["Zofia and Anna know."], Knowing(names: ["zofia", "anna", "bea"]))
        #expect(try await key.told().hasPrefix("Write to my [person 1]."))
        #expect(try await shown(key, ["Bea", "Anna", "Zofia"], .link) == ["[name 1]", "[name 2]", "[name 3]"])
    }

    /// Numbered as they stand in an alphabetical list, they'd say who comes first in it.
    @Test func numbersDontFollowTheAlphabet() async throws {
        let names = ["Anna", "Bea", "Dora", "Greta", "Ines", "Lena", "Mira", "Zofia"], knowing = Knowing(names: Set(names.map(\.folded)))
        var orders: Set<[String]> = []
        for seed in 0..<6 {
            let key = Key(Errand(ask: "Write to them.", site: "Fernleigh Clinic", today: Date(timeIntervalSince1970: 1_798_400_000)), picker: knowing, draw: Seeded(seed))
            let its = try await key.shown(page(names, .link)).lines
            #expect(its.map(\.words) == (1...8).map { "[name \($0)]" })
            orders.insert(its.map { names[$0.place] })
        }
        #expect(orders.count > 3 && !orders.contains(names))
    }

    /// Where a list of all countries stands, a label would say which one is theirs.
    @Test func allCountriesStandAsTheyAre() async throws {
        let key = key("Book me in for a visa for Portugal.", Knowing(names: ["portugal"]))
        #expect(try await key.told().hasPrefix("Book me in for a visa for [place 1]."))
        let all = ["France", "Portugal", "Spain", "United Kingdom", "Zambia"]
        #expect(try await shown(key, all, .choice) == all)
        #expect(try await key.real("[place 1]", for: nil) == "Portugal")
    }

    /// Nor does Claude see which of them is chosen, where it's one that has a label: it's told by that.
    @Test func whichCountryIsChosenIsSaidByItsLabel() async throws {
        let key = key("Book me in for a visa for Portugal.", Knowing(names: ["portugal"])), all = ["France", "Portugal", "Spain", "United Kingdom", "Zambia"]
        _ = try await key.told()
        for (country, says) in [("United Kingdom", "What's chosen in the list above is [country]."), ("Portugal", "What's chosen in the list above is [place 1]."), ("Spain", "Spain")] {
            let its = try await key.shown(Page(title: "", lines: all.enumerated().map { Line(.choice, $1, isOn: $1 == country, place: $0) })).lines
            #expect(its.prefix(5).map(\.words) == all && its.filter { $0.isOn == true || $0.kind == .text }.map(\.words) == [says])
        }
    }

    /// Where the model says nothing of what's private, each word that may be has a label.
    @Test func nothingIsEverBlackedOut() async throws {
        struct Silent: Picking { func picks(_ question: Question, from things: [String]) async throws -> Set<Int> { if [.isPrivate, .isRelation, .givesAway].contains(question.kind) { throw CancellationError() }; return [.bears, .isNeeded].contains(question.kind) ? Set(things.indices) : [] } }
        let key = Key(Errand(ask: "Order lunch.", notes: ["Noah can't stand walnuts."], details: Self.details, site: "Lunchbox", today: Date(timeIntervalSince1970: 1_798_400_000)), picker: Silent(), draw: Seeded(5))
        let told = try await key.told(), its = try await shown(key, ["Walnut loaf", "Kasia (my landlady)"])
        #expect(!([told] + its).contains { $0.contains(covered) || $0.folded.contains("walnut") || $0.contains("landlady") }, "\(told) \(its)")
    }

    /// "Mum" in the ask and "Hettie Marlowe" on the page: only a note at home says they're one person, and two labels don't.
    @Test(arguments: ["Mum is called Hettie Marlowe", "Hettie Marlowe is my mum", "My mum Hettie Marlowe lives in Leeds", "Mum (Hettie Marlowe) is 71", "Mum's full name is Hettie Marlowe"]) func whoIsWhoIsSaid(_ note: String) async throws {
        let key = Key(Errand(ask: "Send Mum four balls of yarn", notes: [note], site: "Woolly Corner", today: .now), picker: Knowing(names: ["hettie", "marlowe", "leeds", "kasia", "nowak"]))
        #expect(try await key.told().hasPrefix("Send [person 1] four balls of yarn"))
        let shown = try await key.shown(Page(title: "Who is it for?", lines: [Line(.choice, "Hettie Marlowe", place: 0), Line(.choice, "Kasia Nowak", place: 1)]))
        let label = try #require(shown.lines.first { $0.place == 0 }?.words)
        #expect(shown.lines.last?.words == "The person has noted: [person 1] is \(label).", "\(shown.texts)")
        // Where neither stands, nothing is said, and where Claude has read it, it isn't said again.
        #expect(try await key.shown(Page(title: "Thank you", lines: [Line(.text, "It's on its way", place: 0)])).lines.count == 1)
        let open = Key(Errand(ask: "Send Mum (Hettie Marlowe) four balls of yarn", site: "Woolly Corner", today: .now), picker: Knowing(names: ["hettie", "marlowe", "kasia"]))
        _ = try await open.told()
        #expect(try await open.shown(Page(title: "Who is it for?", lines: [Line(.choice, "Hettie Marlowe", place: 0)])).lines.count == 1)
    }

    // MARK: - Small rules, each by itself

    @Test func aWordWithAFactInItIsHiddenToo() async throws {
        let key = key("Book something for my knee", Knowing(facts: ["knee"]))
        _ = try await key.told()
        #expect(try await shown(key, ["Kneecap pain", "Kneeling mat", "Kneading class"]) == ["[private 2] pain", "[private 3] mat", "Kneading class"])
    }

    @Test func namesThatAreWordsToo() async throws {
        let key = key("Write to the team", Knowing(names: ["müller", "muller", "hettie", "price", "brook", "daubenton"]))
        // Without its marks it's a word, and it's a word elsewhere on the page.
        #expect(try await shown(key, ["Dana Müller", "The price is $4", "Hettie Price", "H. Brook"]).allSatisfy { !$0.contains("Müller") && !$0.contains("Hettie Price") && !$0.contains("Brook") })
        // One that opens a line may be a name, and is asked about.
        #expect(try await shown(self.key("Write to the team", Knowing(names: ["grace"])), ["Grace is late", "Grace"]) == ["[name 1] is late", "[name 1]"])
    }

    @Test func aListOfCountriesIsNobodys() async throws {
        let countries = ["Georgia", "Germany", "Ghana", "Greece", "Jordan", "Chad"], key = key("Where can it be sent?", details: ["name": "Hettie Marlowe"], Knowing(names: ["georgia", "jordan", "chad"]))
        #expect(try await shown(key, countries, .choice) == countries)
        // Nor where it's written out: "We send to these".
        #expect(try await shown(key, countries) == countries)
        #expect(try await shown(key, ["Jordan has written to you"]) == ["[place 1] has written to you"])
    }

    @Test func aCodeIsInCapitals() async throws {
        let key = key("Move my visit", details: Self.details.merging(["address-level1": "Maine", "address-level2": "Portland"]) { $1 })
        #expect(try await shown(key, ["Portland, ME 04101", "Call me", "Remind me 2 days before"]) == ["[town], [state or region as form 2] [other postcode 1]", "Call me", "Remind me 2 days before"])
    }

    @Test func thePostcodeIsCalledWhatItIs() async throws {
        #expect(try await shown(key("Move my visit"), ["LS6 2AB", "ls6 2ab", "LS62AB"]).allSatisfy { $0.hasPrefix("[postcode") })
    }

    /// Their own town opens a line where it may be a word: without a model, or with one that's silent, it has a label.
    @Test func aTownThatMayBeAWordIsHiddenWhereNobodyCanSay() async throws {
        struct Silent: Picking { func picks(_ question: Question, from things: [String]) async throws -> Set<Int> { if question.kind == .isName { throw CocoaError(.featureUnsupported) }; return question.kind == .isNeeded ? Set(things.indices) : [] } }
        for picker in [nil, Silent()] as [Silent?] {
            let key = Key(Errand(ask: "Find me a book", details: ["address-level2": "Reading"], site: "Fernleigh Clinic", today: .now), picker: picker)
            #expect(try await shown(key, ["Reading is fun"]) == ["[town] is fun"])
        }
    }

    /// Two notes answer what a page asks, and both are told.
    @Test func allThatAnswerAreTold() async throws {
        let key = key("Book me a check-up", notes: ["I sleep badly. That's since May.", "I take the bus. I can't come before ten."], Knowing(answers: ["sleep", "before ten"]))
        _ = try await key.told()
        let shown = try await key.shown(Page(title: "Before you come", lines: [Line(.box, "How do you sleep, and when can you come?", number: 1, place: 0)])).lines.last!.words
        #expect(shown.contains("I sleep badly") && shown.contains("before ten") && !shown.contains("the bus") && !shown.contains("since May"), "\(shown)")
    }

    /// What's the matter with somebody the errand doesn't reach is nothing for the kitchen, though it would answer the box.
    @Test func whatOthersCantEatStaysHome() async throws {
        let notes = ["My sister-in-law can't eat nuts.", "Bryn can't eat celery."], key = key("Order lunch for Bryn and me", notes: notes, Knowing(answers: ["eat"], elses: notes, near: ["Bryn"]))
        _ = try await key.told()
        let shown = try await key.shown(Page(title: "Your order", lines: [Line(.box, "Anything the kitchen should know?", number: 1, place: 0)])).lines.last!.words
        #expect(shown.contains("celery") && !shown.contains("nuts") && !shown.contains("sister"), "\(shown)")
    }

    /// "Cold" was the weather in the ask, and is an illness in what's said later.
    @Test func aWordMayMeanSomethingElseLater() async throws {
        struct Later: Picking { func picks(_ question: Question, from things: [String]) async throws -> Set<Int> { question.kind == .isPrivate ? Set(things.indices.filter { things[$0] == "cold" && question.context.contains("caught") }) : question.kind == .isNeeded ? Set(things.indices) : [] } }
        let key = Key(Errand(ask: "Find a jacket for cold days", site: "Outfitters", today: .now), picker: Later())
        #expect(try await key.told().contains("cold days"))
        #expect(try await key.told("I've caught a cold").contains("caught a [private 1]"))
    }

    /// Where no model runs, a name that's a word too is a name, at the start of a line, with its marks, and after a first name.
    @Test func withoutAModelANameIsAName() async throws {
        let key = Key(Errand(ask: "Write to the team", site: "Outfitters", today: .now)), lines = ["The price is $4", "Grace is late", "Hettie Price", "Dana Müller"]
        let its = try await shown(key, lines)
        #expect(its[0] == lines[0] && !its[1].contains("Grace") && !its[2].contains("Price") && !its[3].contains("Müller"), "\(its)")
    }

    /// Asked about where it stands, whatever it was elsewhere; and whoever has something or is spoken to is somebody, without a question.
    @Test func aWordIsANameWhereItStandsForOne() async throws {
        struct Here: Picking {
            let things: [String]
            func picks(_ question: Question, from things: [String]) async throws -> Set<Int> { question.kind == .isName ? Set(things.indices.filter { self.things.contains(things[$0]) }) : [] }
        }
        let key = Key(Errand(ask: "Write to the team", site: "Fernleigh Clinic", today: .now), picker: Here(things: ["\"Mere\" in the line: Order for Mere", "\"Wren\" in the line: Wren sent you a photo", "\"Will\" in the line: Write to Will"]))
        #expect(try await shown(key, ["Mere", "Wren"]) == ["Mere", "Wren"])
        #expect(try await shown(key, ["Order for Mere", "Wren sent you a photo"]) == ["Order for [name 1]", "[name 2] sent you a photo"])
        #expect(try await shown(key, ["Write to Will", "Will's basket", "Thank you, Will!"]) == ["Write to [name 3]", "[name 3]'s basket", "Thank you, [name 3]!"])
    }

    /// A danger comes in with the page it matters for: the part that carries it, and the same again when home's last look asks for it.
    @Test func aDangerComesInWithItsPage() async throws {
        let note = "Tom is allergic to walnuts. He's my brother's boy.", bakes = Page(title: "", lines: [Line(.link, "Walnut cake", number: 1, place: 0)])
        func key() -> Key { Key(Errand(ask: "Order a cake for Friday", notes: [note], site: "Thistle Cakes", today: .now), picker: Scripted(isPrivate: ["allergic"], bears: [], guards: ["allergic"], needless: ["allergic"], matters: ["allergic": "Walnut"], harmless: ["brother"])) }
        let mine = key()
        #expect(try await !mine.told().contains("walnuts"))
        let shown = try await mine.shown(bakes), its = try #require(shown.lines.last?.words)
        #expect(its.contains("is allergic to") && its.contains(", for somebody's safety") && !its.contains("boy"), "\(its)")
        // Home stops the errand for it: what it's told then is what the page brought, and as much where no page did.
        for one in [mine, key()] {
            _ = try await one.told()
            let again = try await one.told(note)
            #expect(again.contains("is allergic to") && !again.contains("boy"), "\(again)")
        }
    }

    /// Labels are in an order of their own, and what stands over a value isn't one of them.
    @Test func whatStandsOverAValueStaysThere() async throws {
        #expect(try await shown(key("Move my visit"), ["Arrival", "Friday", "Guest", "Hettie Marlowe"]) == ["Arrival", "Friday", "Guest", "[full name]"])
    }

    /// The person lives in Mobile, and "Mobile" is a word too: in a line of capitals the model says which it is there.
    @Test func theirTownMayBeAWord() async throws {
        let key = key("Move my visit", details: ["address-level2": "Mobile", "address-level1": "Alabama"])
        _ = try await key.told()
        let lines = ["Mobile phone", "Northgate Mobile Unit", "Our clinic in Mobile", "Mobile, AL"], its = try await shown(key, lines)
        #expect(its[0] == lines[0] && its[1] == "[name 1] [town] Unit" && its[2] == "Our clinic in [town]" && !its[3].contains("Mobile"), "\(its)")
    }
}
