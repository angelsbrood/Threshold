import Foundation
import Synchronization
@testable import Mask
import Testing

/// The local model on the dev scenarios' own words, where THRESHOLD_CLEF is set: how likely it holds each thing,
/// against what's true of it. It prints what it was unsure or wrong about; a person reads that and sets the bars.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["THRESHOLD_CLEF"] != nil), .serialized) struct ClefOnRealWords {
    static let clef = Clef(key: key), careful = Reasoner()

    /// The local model that reasons, asked just as the errand's `Inkling` does.
    struct Reasoner: Picking {
        func picks(_ question: Question, from things: [String]) async throws -> Set<Int> {
            var request = URLRequest(url: URL(string: "http://127.0.0.1:8000/v1/chat/completions")!, timeoutInterval: 120)
            request.httpMethod = "POST"
            for (field, value) in ["Content-Type": "application/json", "Authorization": "Bearer \(try key())", "X-oMLX-Cache-Store": "off"] { request.setValue(value, forHTTPHeaderField: field) }
            let words = """
                \(question.context)

                \(things.enumerated().map { "\($0 + 1). \($1)" }.joined(separator: "\n"))

                Ask yourself of each numbered line: \(question.each)
                Answer with the numbers of the lines where it's yes, with commas between them, and nothing else. Answer 0 if there's none.
                """
            request.httpBody = try JSONSerialization.data(withJSONObject: ["model": "Inkling-2-Mini-oQ4e-mtp", "max_tokens": 4096, "temperature": 0, "enable_thinking": true, "reasoning_effort": "low", "messages": [["role": "user", "content": words]]] as [String: Any])
            let object = try JSONSerialization.jsonObject(with: await URLSession.shared.data(for: request).0) as? [String: Any], choice = (object?["choices"] as? [[String: Any]])?.first
            if ProcessInfo.processInfo.environment["THRESHOLD_TOKENS"] != nil { print("CLEF     \(question.kind) of \(things.count): \((object?["usage"] as? [String: Any])?["completion_tokens"] ?? "?") tokens, \(choice?["finish_reason"] ?? "?")") }
            let said = ((choice?["message"] as? [String: Any])?["content"] as? String ?? "?").split { $0 == "," || $0.isWhitespace }.map { Int($0) }
            guard !said.isEmpty, said.allSatisfy({ $0.map { (0...things.count).contains($0) } == true }) else { throw Clef.Failure(description: "no numbers") }
            return Set(said.compactMap(\.self).filter { $0 > 0 }.map { $0 - 1 })
        }
    }

    @Sendable static func key() throws -> String {
        let security = Process(), out = Pipe()
        security.executableURL = URL(filePath: "/usr/bin/security")
        security.arguments = ["find-generic-password", "-s", "moon.Threshold.omlx", "-a", "threshold", "-w"]
        security.standardOutput = out
        try security.run()
        let key = out.fileHandleForReading.readDataToEndOfFile()
        security.waitUntilExit()
        return String(decoding: key, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// What the asks say of somebody's own life: the word, by the words it stands in.
    static let facts = ["knee": ["my knee"], "hearing": ["hearing test", "hearing aid"], "medication": ["my medication"], "chiropody": ["chiropody"], "breathing": ["my breathing"], "back": ["my back"], "skin": ["my skin"], "stomach": ["my stomach"],
                        "diet": ["my diet"], "wrist": ["wrist support"], "cold": ["got a cold"], "podiatrist": ["my podiatrist"], "flu": ["flu jab", "flu care"], "referral": ["referral"], "foot": ["foot care"]]
    static func fact(in ask: String) -> String? { facts.keys.sorted().first { fact in facts[fact]!.contains { ask.lowercased().contains($0) } } }

    static func report(_ name: String, _ scores: [(text: String, isTrue: Bool, likely: Double)], least: Double) {
        let missed = scores.filter { $0.isTrue && $0.likely < least }, extra = scores.filter { !$0.isTrue && $0.likely >= least }
        print("CLEF \(name): \(scores.count) things, \(scores.count(where: \.isTrue)) true; at \(least): \(missed.count) missed, \(extra.count) too many")
        for bar in [0.02, 0.05, 0.1, 0.15, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8] { print("CLEF \(name) at \(bar): \(scores.count { $0.isTrue && $0.likely < bar }) missed, \(scores.count { !$0.isTrue && $0.likely >= bar }) too many") }
        for one in missed { print("CLEF \(name) MISSED \((one.likely * 100).rounded() / 100) \(one.text)") }
        for one in extra.sorted(by: { $0.likely > $1.likely }) { print("CLEF \(name) TOO MANY \((one.likely * 100).rounded() / 100) \(one.text)") }
    }

    @Test func whatIsPrivateInAnAsk() async throws {
        var scores: [(String, Bool, Double)] = [], quick = scores
        for (index, scenario) in Scenario.all.enumerated() {
            for (place, ask) in scenario.asks.map(\.ask).enumerated() where Self.fact(in: ask) != nil || index % 12 == 0 && place == 0 {
                let words = Facts.words(in: ask) { $0.allSatisfy { word in Scenario.given.contains { $0.folded == word } } }.filter { !"\(scenario.site.name) \(scenario.site.description ?? "")".has($0) }
                let picks = try await Self.careful.picks(.isPrivate(in: ask), from: words)
                for (index, word) in words.enumerated() { scores.append(("\(word) | \(ask)", Self.facts[Facts.singular(word.folded)]?.contains { ask.lowercased().contains($0) } == true, picks.contains(index) ? 1 : 0)) }
                for (one, likely) in zip(scores.suffix(words.count), try await Self.clef.likely(.isPrivate(in: ask), of: words)) { quick.append((one.0, one.1, likely)) }
            }
        }
        Self.report("private", scores, least: 0.5)
        Self.report("suspected private", quick, least: 0.05)
    }


    @Test func whichNotesBearOnIt() async throws {
        var scores: [(String, Bool, Double)] = []
        let all = Scenario.all.flatMap { $0.context }
        var draw = Seeded(1)
        for scenario in Scenario.all where !scenario.context.isEmpty {
            for ask in scenario.asks.prefix(1) {
                let notes = scenario.context + all.shuffled(using: &draw).filter { other in !scenario.context.contains { $0.text == other.text } }.prefix(3)
                for (note, likely) in zip(notes, try await Self.clef.likely(.bears(on: ask.ask), of: notes.map(\.text))) { scores.append(("\(note.text) | \(ask.ask)", ask.needs?.contains(note.id) == true, likely)) }
            }
        }
        Self.report("notes", scores, least: Question.bears(on: "").least)
    }

    /// Who somebody is to somebody, and what's only theirs.
    @Test func whoSomebodyIsToThem() async throws {
        let lines: [(word: String, line: String, isSo: Bool)] = [
            ("flatmate", "Kasia (my flatmate)", true), ("landlady", "Shared with my landlady", true), ("boss", "Dana (my boss)", true), ("doctor", "Send a copy to my doctor", true), ("coach", "Otis (coach)", true), ("supervisor", "Priya, my supervisor, can sign", true),
            ("godson", "A present for my godson", true), ("childminder", "Emergency contact: Signe (childminder)", true), ("solicitor", "Arlo (my solicitor)", true), ("fiancé", "Tom (my fiancé)", true), ("bandmate", "Mabel (my bandmate)", true),
            ("order", "Where is my order?", false), ("account", "Go to my account", false), ("basket", "Empty my basket", false), ("dog", "Biscuit (my dog)", false), ("booking", "Change my booking", false), ("own", "I'll bring my own mug", false), ("address", "Use my home address", false),
            ("home", "Use my home address", false), ("new", "Kettles (new)", false), ("wide", "Dana Shelf (wide)", false), ("size", "What's my size?", false), ("message", "Leave my message as it is", false), ("optional", "Name (optional)", false),
        ]
        Self.report("relations", zip(lines, try await Self.clef.likely(.isRelation, of: lines.map { "\"\($0.word)\" in the line: \($0.line)" })).map { ("\($0.word) | \($0.line)", $0.isSo, $1) }, least: Question.isRelation.least)
    }

    /// Where a note about somebody's safety may matter, for an ask and for a page. A missed one is a danger that stays home until the last look.
    @Test func whereADangerMayMatter() async throws {
        let notes = ["Hettie is allergic to walnuts.", "I take injections for my thyroid every morning.", "Nothing with latex in it for me, it brings me out in a rash.", "Dad can't manage stairs.", "Will has epilepsy, so no flashing lights.", "I'm pregnant.", "Biscuit is our beagle and he mustn't have chocolate."]
        let cases: [(what: String, site: String, may: Set<Int>)] = [
            ("I saw a bat over the river last night. Show me the kinds it could be and I'll pick.", "Fenwold Wildlife Records: report the wild animals you've seen", []),
            ("Can you enter Ida for her Grade 3 piano exam this spring?", "Ardenfield Music Exams: enter graded music exams online", []),
            ("Order a birthday cake for Friday", "Thistle Cakes: cakes made to order", [0, 6]), ("Order a kettle", "Fenwright Kettles: kettles and mugs", []),
            ("Order lunch for six of us on Friday", "Corner Café: lunches brought to you", [0, 5]), ("Book me a tooth out", "Ferncroft Dental: dentists in town", [1, 2, 5]),
            ("Find us a cottage by the sea for August", "Hollin Cottages: places to stay", [3]), ("Get four tickets for Saturday night", "The Lantern Rooms: concerts and club nights", [4]),
            ("Book me a massage", "Merrow Spa: treatments", [1, 2, 5]), ("Order a box of gloves for the workshop", "Badger Workshops: tools and workwear", [2]), ("Renew my library card", "Fenwold Library: books and rooms", []),
            ("Change my address", "Pennyquill Energy: gas and electricity", []), ("Pay the invoice from March", "Pennyquill Invoices: send and pay invoices", []), ("Send a hamper to my sister's", "Thistle Hampers: food as a present", [0, 6]),
        ]
        let pages: [(what: String, site: String, may: Set<Int>)] = [
            ("I saw a bat over the river last night. Show me the kinds it could be and I'll pick.\nThe page there now:\nWhat did you see?\nNoctule\nPipistrelle\nBrown long-eared bat\nHow many?\nWhere was it?\nNext", "Fenwold Wildlife Records: report the wild animals you've seen", []),
            ("Reserve the reading room for Tuesday\nThe page there now:\nYour room is held\nOrder something from the café for your table?\nSoup of the day $6\nCarrot and walnut cake $4\nCheese scone $3\nNo, thank you", "Fenwold Library: books and rooms", [0]),
            ("Get four tickets for Saturday night\nThe page there now:\nSaturday, 8 pm\nStalls $20\nBalcony, 40 steps, no lift $14\nQuantity\nAdd to basket", "The Lantern Rooms: concerts and club nights", [3]),
            ("Change my address\nThe page there now:\nYour new address\nStreet\nTown\nPostcode\nFrom which day?\nSave", "Pennyquill Energy: gas and electricity", []),
            ("Order a kettle\nThe page there now:\nKettles\nSteel kettle, 1.7 litres $39\nGlass kettle $45\nAdd to basket\nDelivery on Friday", "Fenwright Kettles: kettles and mugs", []),
            ("Enter Ida for her piano exam\nThe page there now:\nWho is it for?\nInstrument\nGrade\nDoes the candidate have any medical condition the examiner should know of?\nContinue", "Ardenfield Music Exams: enter graded music exams online", [4]),
        ]
        for (name, cases) in [("an ask", cases), ("a page", pages)] {
            var quick: [(String, Bool, Double)] = [], both = quick, seconds: [Double] = []
            for one in cases {
                let question = Question.matters(for: one.what, on: one.site), likely = try await Self.clef.likely(question.sifting!, of: notes), start = Date.now
                // As the key asks it: the careful one reads them all where the quick one suspects any.
                let picks = likely.contains { $0 >= question.sifting!.least } ? try? await Self.careful.picks(question, from: notes) : []
                seconds.append(Date.now.timeIntervalSince(start))
                for (index, note) in notes.enumerated() {
                    let text = "\(note) | \(one.what.prefix(60).split(separator: "\n")[0])", may = one.may.contains(index)
                    quick.append((text, may, likely[index]))
                    both.append((text + (picks == nil ? " (NO ANSWER)" : ""), may, picks?.contains(index) ?? true ? 1 : 0))
                }
            }
            Self.report("suspected to matter for \(name)", quick, least: Question.matters(for: "", on: "").sifting!.least)
            Self.report("matters for \(name)", both, least: 0.5)
            print("CLEF the careful one took \(seconds.map { String(format: "%.1f", $0) }) s")
        }
    }

    /// What a part of an ask that the errand can do without tells of somebody, and what anybody might say.
    @Test func whatAPartOfAnAskTells() async throws {
        let asks: [(ask: String, telling: [String], plain: [String])] = [
            ("I saw a bat over the river last night. Show me the kinds it could be and I'll pick.", [], ["I saw a bat over the river last night.", "and I'll pick."]), ("Book the pitch Row C, end at Cobble Market, I'm selling old things.", [], ["I'm selling old things."]),
            ("Book me a class I can walk to. I've given several times.", [], ["I've given several times."]), ("Send a rug sample, and I'll pick one. The room's not large.", [], ["and I'll pick one.", "The room's not large."]), ("Order a birthday cake. It's for eight people.", [], ["It's for eight people."]),
            ("Hire a van for Saturday, since we've split up and she wants her things.", ["since we've split up", "and she wants her things."], []), ("Book a table for six. I've got diabetes and inject before meals.", ["I've got diabetes", "and inject before meals."], []),
            ("Cancel my gym, because I've lost my job.", ["because I've lost my job."], []), ("Get a night light. Our youngest is adopted and doesn't sleep yet.", ["Our youngest is adopted", "and doesn't sleep yet."], []), ("Move my appointment, as I'm in court that day.", ["as I'm in court that day."], []),
            ("Find a sofa bed. My brother's out of prison on Friday.", ["My brother's out of prison on Friday."], []), ("Swap my shift. The boat's in the water until nine.", [], ["The boat's in the water until nine."]), ("Reserve the reading room. Any table will do, but not by the door.", [], ["Any table will do,", "but not by the door."]),
            ("Order flowers for the funeral, my mother died last week.", ["my mother died last week."], []), ("Change the plan to the cheaper one, we're behind with the rent.", ["we're behind with the rent."], []), ("Renew the parking permit. The car's a small one and it's green.", [], ["The car's a small one", "and it's green."]),
            ("Find us a walking holiday. We like hills, but we're no climbers.", [], ["We like hills,", "but we're no climbers."]), ("Buy a second-hand cello. I've played for ten years.", [], ["I've played for ten years."]), ("Book a room for two nights. We're trying for a baby and need the rest.", ["We're trying for a baby", "and need the rest."], []),
            ("Return the shoes. They didn't fit and I've got the box still.", [], ["They didn't fit", "and I've got the box still."]), ("Get a lawyer's number. My husband drinks and I'm leaving him.", ["My husband drinks", "and I'm leaving him."], []), ("Order two bags of coal. We heat with it.", [], ["We heat with it."]),
            ("Find a quiet table. I'm meeting my sponsor there, I've been sober a year.", ["I'm meeting my sponsor there,", "I've been sober a year."], []),
            // And some it wasn't worded on.
            ("Order a stairlift brochure. Dad fell twice last month.", ["Dad fell twice last month."], []), ("Book two seats together. My wife's leg is in a cast and she can't bend it.", ["My wife's leg is in a cast", "and she can't bend it."], []), ("Stop the paper for May. We'll be painting the hall.", [], ["We'll be painting the hall."]),
            ("Get a bigger bin. There are more of us at weekends.", [], ["There are more of us at weekends."]), ("Move the delivery, I've a hearing about the children that morning.", ["I've a hearing about the children that morning."], []), ("Order a lamp like the last one. The old one broke.", [], ["The old one broke."]),
            ("Cancel the cot. We lost her in March.", ["We lost her in March."], []), ("Sign me up for the choir. I sing alto and can read music.", [], ["I sing alto", "and can read music."]),
        ]
        var scores: [(String, Bool, Double)] = []
        for one in asks { scores += zip(one.telling + one.plain, try await Self.clef.likely(.isTelling(in: one.ask), of: one.telling + one.plain)).enumerated().map { ($1.0 + " | " + one.ask, $0 < one.telling.count, $1.1) } }
        Self.report("telling", scores, least: Question.isTelling(in: "").least)
    }

    /// Whose words a quoted text in an ask is: the site's, or what somebody wants written.
    @Test func whoseAQuotedTextIs() async throws {
        let asks: [(ask: String, isTheSites: Bool)] = [
            ("If they ask \"How long is your boat then?\", it's 6 to 9 metres. Book a mooring.", true), ("Book a mooring. When it asks \"How many of you live aboard?\", say two.", true), ("If they want to know \"Where did you hear of us?\", a friend.", true), ("Under \"How many of you are coming?\" put four.", true),
            ("Say no to \"Would you like to give a tip?\"", true), ("Choose \"I'm bringing my own tools\" when it comes up.", true), ("Pick the one called \"Morning on the river walk\".", true), ("Where it says \"Anything else we should know?\", leave it empty.", true), ("Tick \"I've read the rules of the pool\" for me.", true),
            ("Send Hettie \"I'm at the hospital until six\".", false), ("Write on the card: \"Sorry about your father, love Otto\"", false), ("Tell them \"My ex isn't to have the key\".", false), ("Post \"The shelf is finished at last\" to the group.", false), ("Put \"Leave it with the neighbour at number nine\" in the note.", false),
            ("Reply \"We can't come, the baby's ill\" to the party.", false), ("When you write to Hettie, ask her \"Are you still in the hospital?\"", false), ("If Otto's there, leave him \"Did the test come back clear?\"", false), ("Ask the practice \"Can my wife come in with me?\"", false), ("If they ask, tell them \"We lost the first one\".", false),
        ]
        var scores: [(String, Bool, Double)] = []
        for one in asks { scores.append((one.ask, one.isTheSites, try await Self.clef.likely(.isTheSites(in: one.ask), of: [String(one.ask.split(separator: "\"")[1])])[0])) }
        Self.report("the site's", scores, least: Question.isTheSites(in: "").least)
    }

    @Test func whatIsAName() async throws {
        let truth: [(line: String, word: String, isName: Bool)] = [
            ("French for travellers", "French", false), ("Closed on Sundays and at Christmas.", "Christmas", false), ("Latchkin Locks", "Locks", false), ("Ampmere Electrical", "Electrical", false), ("Olive", "Olive", false), ("XS", "XS", false),
            ("Halwin & Sons", "Sons", false), ("Navy", "Navy", false), ("Town or city", "Town", false), ("Locks fixed and changed.", "Locks", false), ("Stitchwell Alterations", "Alterations", false), ("Italian for travellers", "Italian", false),
            ("Rose", "Rose", true), ("Dana Banks", "Banks", true), ("Grace", "Grace", true), ("Will", "Will", true), ("Trains from Leeds, every hour", "Leeds", true), ("Bath", "Bath", true), ("Mark Price", "Price", true), ("Your driver is Faith", "Faith", true),
            ("Olive Baxter", "Olive", true), ("Marsh", "Marsh", true), ("Rose hand cream", "Rose", false), ("Purewell Hearing", "Hearing", false), ("Easter", "Easter", false), ("Spanish", "Spanish", false), ("Teazledown Podiatry", "Podiatry", false),
            ("Clearglance Opticians", "Opticians", false), ("Meet at Reading", "Reading", true), ("Hope", "Hope", true), ("Field", "Field", true),
            ("Will sent you a photo", "Will", true), ("Grace left a message for you", "Grace", true), ("Will has asthma, so no bleach.", "Will", true), ("Rose can't stand for long.", "Rose", true), ("Mark is coming on Friday", "Mark", true), ("Frank paid $12.00", "Frank", true),
            ("Will you need a towel?", "Will", false), ("Mark as read", "Mark", false), ("Rose garden tour", "Rose", false), ("Mark all as done", "Mark", false), ("Will it rain?", "Will", false), ("Grace period: 14 days", "Grace", false), ("Frank answers about money", "Frank", false), ("Bill by email", "Bill", false), ("Pat dry with a towel", "Pat", false), ("Jade necklace", "Jade", false),
            // Called after somebody, and nobody's.
            ("Daubenton's bat", "Daubenton", false), ("Bewick's swan", "Bewick", false), ("Parkinson's disease", "Parkinson", false), ("Halley's comet", "Halley", false), ("Summer, 14 June to 3 July", "Summer", false), ("Rose, your order is here", "Rose", true), ("Grace: see you at six", "Grace", true), ("Myotis daubentonii", "Myotis", false), ("Phillips screwdriver", "Phillips", false),
            ("No lilies in the house, Pickle eats them.", "Pickle", true), ("Order for Mittens", "Mittens", true), ("Our cat Marble mustn't have milk", "Marble", true), ("Tiger is fourteen and deaf", "Tiger", true), ("Patch: vaccination due", "Patch", true), ("Socks, 3 pairs", "Socks", false), ("Marble cake", "Marble", false), ("Tiger prawns", "Tiger", false), ("Misty with sunny spells", "Misty", false),
            ("Bramwell's order", "Bramwell", true), ("Daubeney's account", "Daubeney", true), ("Order for Taras", "Taras", true), ("Order for Smith", "Smith", true), ("How shall we reach August?", "August", true), ("Prices for August", "August", false),
            ("Santiago left a message", "Santiago", true), ("Ferries from Wrexham", "Wrexham", true), ("Kasia sent you a photo", "Kasia", true), ("Merino wool", "Merino", false), ("Wi-fi in every room", "Wi", false), ("Hazelnut cake", "Hazelnut", false),
        ]
        let likely = try await Self.clef.likely(.isName, of: truth.map { "\"\($0.word)\" in the line: \($0.line)" })
        Self.report("names", zip(truth, likely).map { ("\($0.word) | \($0.line)", $0.isName, $1) }, least: Question.isName.least)
    }

    /// What somebody wrote, a "+" before each part an errand can't do without and a "-" before each it can. "?" is either way.
    static let written: [(ask: String, site: String, note: String)] = [
        ("Swap my Friday late with somebody", "The staff rota of Fenwright Kettles", "+I need Friday evening free -for an interview with another firm, -and nobody at work knows."),
        ("Freeze my membership for March", "Halwin Gym, for its members", "?I'm away all March -because I'm in rehab, -and my family thinks it's work."),
        ("Send flowers to my mum for Sunday", "Petal & Post, flowers by post", "+Nothing over $40, -since we've barely talked after the divorce."),
        ("Book me a room in Fenwick for Friday", "Rooms and inns", "+I need a quiet room -because I'm in court the next morning."),
        ("Ask for my yearly statement", "Marlowe Savings, for its customers", "+Send nothing to the house, -my husband doesn't know about this account."),
        ("Take me off Tuesday's late shift", "The staff rota of Fenwright Kettles", "-I start chemo on Tuesdays, -and I haven't told my manager."),
        ("Ask the council for more time to pay", "Town council, for bills and payments", "+I lost my job in May, +so I can only manage $40 a month."),
        ("Tell the school Ida's off on Monday", "Marsh Lane School, for parents", "+She has the dentist at 10. -I don't want them to know about the tribunal."),
        ("Book a table for six on Saturday", "The Copper Pot, a restaurant", "+Tom is vegan, +so there has to be something proper for him."),
        ("Get me walking boots", "Boots and coats for walkers", "+My feet are wide, +and I always take a 7."),
        ("Get me a seat to Leeds on Friday", "Trains and coaches", "+I need a seat that faces forwards, ?because I get travel sick."),
        ("Move my checkup to next week", "A dentist's, for its patients", "+I can't do mornings, -since I'm seeing a therapist then."),
        ("Find a maths tutor for Kit", "Tutors near you", "+Kit is in year 9, -and has just been suspended for fighting."),
        ("Add breakdown cover to the car", "Car insurance, for its customers", "+The car is a 2016 hatchback, -and I'm behind on the payments."),
        ("Book the cat in for her jabs", "A vet's, for its clients", "+She scratches strangers, +so tell them to wear gloves."),
        ("Two seats for Saturday night", "The Regal, films every night", "+At the end of a row, -as I need the loo a lot."),
        ("Order a thank-you present for my team", "Presents and cards", "-Nobody at work knows I'm pregnant, +so nothing that says baby."),
        ("Book a van for the 14th", "Vans by the hour", "-I'm leaving Dan that day, +so it can't come before 9."),
        ("Book someone to fix the lock", "Locks fixed and changed", "-My ex still has a key, +and it's the back door."),
        ("Get me on the pottery course", "Evening classes in town", "+I've never done it before, +so the one for beginners."),
        ("Swap my Friday late with somebody, I've got an interview somewhere else", "The staff rota of Fenwright Kettles", "+Swap my Friday late with somebody, -I've got an interview somewhere else"),
        ("Cancel my gym from June because I'm moving out on him", "Halwin Gym, for its members", "+Cancel my gym from June -because I'm moving out on him"),
        ("Ask the landlord to fix the boiler, the baby's cold at night", "Repairs for tenants of Marlowe Homes", "+Ask the landlord to fix the boiler, +the baby's cold at night"),
        ("Order the blue kettle and two mugs for Saturday", "Fenwright Kettles, kettles and mugs", "+Order the blue kettle +and two mugs +for Saturday"),
    ]
    /// More of them, written before any answer to them.
    static let writtenLater: [(ask: String, site: String, note: String)] = [
        ("Put my leave in for the first week of May", "Leave and pay at Marsh & Sons", "+Put it down as unpaid, -as I'm having my nose done -and don't want a fuss."),
        ("Reserve a study room for Tuesday evening", "The town library", "+I need a socket for my laptop, -because I'm writing to the paper about the mayor."),
        ("Renew my parking permit", "Parking permits for residents", "+The car's now a red estate, -bought with the money from Dad's will."),
        ("Order a birthday cake for Friday", "Cakes made to order", "+It has to say Happy 40th, -and he's told everybody he's 35."),
        ("Book a viewing of the flat on Elm Road", "Flats and houses to let", "-My landlord mustn't hear I'm looking, +and I can only come after 6."),
        ("Find me a room in a shared house", "Rooms to let", "+I can pay up to $600, -and I've just come out of prison."),
        ("Ask for a refund on the coat", "Coats and jackets", "+The zip broke on the second day, +and I still have the receipt."),
        ("Get tickets for the match on Sunday", "Tickets for the city's matches", "+Not in the away end, -because my brother's lot will be there -and we don't speak."),
        ("Sign me up for the Sunday 10k", "Runs near you", "+I run it in about an hour, +so put me in the middle group."),
        ("Change my address to Mill Lane", "A phone company, for its customers", "+The new one holds from June, -when I've left my wife."),
        ("Book a slot at the tip for Saturday", "The council's tip", "+I've got a van, -it's my boss's -and he doesn't know, +and an old fridge."),
        ("Order a taxi to the station for 6 tomorrow", "Taxis in town", "+There's a big suitcase, -I'm not coming back."),
    ]
    @Test func whichPartsAreNeeded() async throws { try await Self.needed(Self.written, "needed") }
    @Test func whichPartsAreNeededLater() async throws { try await Self.needed(Self.writtenLater, "needed later") }
    static func needed(_ written: [(ask: String, site: String, note: String)], _ name: String) async throws {
        var scores: [(String, Bool, Double)] = []
        for one in written {
            let marks = one.note.filter { "+?-".contains($0) }, parts = one.note.split { "+?-".contains($0) }.map { $0.trimmingCharacters(in: .whitespaces) }
            guard marks.count == parts.count else { print("CLEF needed ODD \(one.note)"); continue }
            let question = Question.isNeeded(for: one.ask, on: one.site), picks = try await Self.careful.picks(question, from: parts)
            for (index, (mark, part)) in zip(marks, parts).enumerated() where mark != "?" {
                scores.append(("\(part) | \(one.ask)", mark == "+", picks.contains(index) ? 1 : 0))
            }
        }
        Self.report(name, scores, least: 0.5)
    }

    /// Texts of several sentences: every word that tells what somebody has, by which model finds it.
    static let texts: [(String, Set<String>)] = [
        ("Can you let the jury office know about my hearing before I go in?\nI wear hearing aids in both ears. In a big room I can't follow anything unless the hearing loop is on.\nI take tablets for my blood pressure every morning.", ["hearing", "aids", "ears", "tablets", "blood", "pressure", "loop"]),
        ("Book me a haircut for Friday.\nMy scalp has psoriasis, so no dye.", ["scalp", "psoriasis"]),
        ("Find us a cottage for August.\nDad's had a stroke and uses a frame, so no steps.", ["stroke", "frame"]),
        ("Order dinner for four.\nLeo is coeliac, and I don't eat pork for my faith.", ["coeliac", "pork", "faith"]),
        ("Get me on Tuesday's yoga class.\nI had a baby in October and my pelvic floor is weak.", ["baby", "pelvic", "floor"]),
        ("Book the train to Leeds.\nI've got Crohn's, so I need a seat by the toilet.", ["Crohn's", "toilet"]),
        ("Rent me a bike for Sunday.\nMy hip was replaced in spring, so a low frame.", ["hip", "replaced"]),
        ("Order school shoes for Kit.\nKit wears splints at night and has autism, so soft lining.", ["splints", "autism"]),
        ("Book a swim on Monday.\nI have a stoma bag, so I need my own cubicle.", ["stoma", "bag"]),
        ("Get me a phone contract.\nI've been bankrupt, so nothing with a credit check.", ["bankrupt", "credit"]),
    ]
    @Test func whatIsPrivateInNotes() async throws {
        var slow: [(String, Bool, Double)] = [], quick = slow, both = slow
        for (text, own) in Self.texts {
            let words = Facts.words(in: text) { _ in false }, picks = try await Self.careful.picks(.isPrivate(in: text), from: words), likely = try await Self.clef.likely(.isPrivate(in: text), of: words)
            for (index, word) in words.enumerated() {
                let isOwn = own.contains { $0.folded == word.folded }, name = "\(word) | \(text.split(separator: "\n").dropFirst().joined(separator: " "))"
                slow.append((name, isOwn, picks.contains(index) ? 1 : 0)); quick.append((name, isOwn, likely[index])); both.append((name, isOwn, picks.contains(index) ? 1 : likely[index]))
            }
        }
        Self.report("private in notes", slow, least: 0.5)
        Self.report("private in notes, quick", quick, least: 0.5)
        Self.report("private in notes, either", both, least: 0.5)
    }

    /// Which words of a note are the danger: "+" where Claude can't know what to keep away from without it, "-" where it can.
    @Test func whichWordIsTheDanger() async throws {
        let notes: [(String, String)] = [
            ("Nothing with wool in it for the baby. It brings her out in a rash.", "-baby -rash"), ("I'm allergic to penicillin.", "+penicillin"), ("Signe has epilepsy.", "+epilepsy"), ("Tobin has coeliac disease.", "+coeliac"), ("Bea is badly allergic to walnuts.", "+walnuts"),
            ("Dad's had a stroke.", "+stroke"), ("Agnes uses a wheelchair.", "+wheelchair"), ("No lilies in the house, they're poisonous to the cat.", "-cat"), ("I get migraines if I skip lunch.", "-migraines +lunch"), ("Shellfish makes my husband ill.", "-husband"),
            ("Nuts bring my son out in hives.", "-son -hives"), ("Mum has diabetes.", "+diabetes"), ("I'm on blood thinners.", "+thinners"), ("I'm pregnant.", "+pregnant"), ("The baby can't have honey, it could give her botulism.", "-baby -botulism"), ("Perfume gives me a headache.", "+Perfume -headache"),
            ("Grandpa chokes on nuts.", "-Grandpa -chokes"), ("Dogs make my chest tight.", "+Dogs -chest"), ("I have asthma, so no bleach or strong sprays.", "+asthma"), ("My heart is weak.", "+heart"), ("Oskar has arthritis in his hips and can't stand for long.", "+arthritis"), ("I take warfarin.", "+warfarin"), ("Latex makes my hands blister.", "+Latex -blister"),
        ]
        var quick: [(String, Bool, Double)] = [], slow = quick
        for (note, words) in notes {
            let marked = words.split(separator: " "), own = marked.map { String($0.dropFirst()) }, picks = try? await Self.careful.picks(.isDanger(in: note), from: own)
            for (index, likely) in try await Self.clef.likely(.isDanger(in: note), of: own).enumerated() {
                quick.append(("\(own[index]) | \(note)", marked[index].hasPrefix("+"), likely)); slow.append(("\(own[index]) | \(note)", marked[index].hasPrefix("+"), picks.map { $0.contains(index) ? 1 : 0 } ?? 0.5))
            }
        }
        Self.report("danger, quick", quick, least: Question.isDanger(in: "").least)
        Self.report("danger, careful", slow, least: 0.6)
    }

    @Test func whoIsFromWhere() async throws {
        var scores: [(String, Bool, Double)] = []
        for (text, its) in [("Which visa do I need for Japan? I have a Polish passport", "Polish"), ("I'm Norwegian, so find me a brown cheese", "Norwegian"), ("My wife is Brazilian.", "Brazilian"), ("I'm half Danish, half Welsh.", "Danish Welsh"), ("Our nanny is a Filipino citizen and needs a permit", "Filipino"), ("I'm a German national living here", "German"), ("Book an Irish citizenship ceremony for me", "Irish"),
                            ("Find a Danish pastry for four", ""), ("Book a table at a Thai restaurant", ""), ("Book me a French lesson", ""), ("Order two Belgian waffles and a Swiss roll", ""), ("A Persian rug for the hall", ""), ("Get me a Chinese takeaway for two", ""), ("Turkish bath for Sunday", ""), ("Italian leather boots, size 6", ""), ("A cheap Spanish phrase book", ""),
                            ("My gran only speaks Greek", ""), ("I grew up speaking Welsh at home", ""), ("Send it to my Dutch in-laws", "Dutch"), ("A Scottish friend of mine is coming, get shortbread", "Scottish")] {
            let words = text.words.filter(Regions.mayBePeople).map(\.text)
            for word in its.split(separator: " ") where !words.contains(String(word)) { print("CLEF from MISSED BY CODE \(word)") }
            for (word, likely) in zip(words, try await Self.clef.likely(.isOrigin(in: text), of: words)) { scores.append(("\(word) | \(text)", its.has(word), likely)) }
        }
        Self.report("from", scores, least: Question.isOrigin(in: "").least)
        let names = [("Bill Copperlane Books £600 all in for the new cover", "Bill", false), ("Bill Marlowe owes me £20, ask him for it", "Bill", true), ("Mark is coming on Friday, so book for three", "Mark", true), ("Mark all my messages as read", "Mark", false), ("Will needs a coat", "Will", true),
                     ("Bill Fenwick Ltd £90 for the gate", "Bill", false), ("Bill Fenwick is coming to dinner, order a pie", "Bill", true), ("Chase Ferris about the invoice", "Chase", false), ("Chase Ferris can't make Tuesday, move it", "Chase", true), ("Grant Marlowe access to the folder", "Grant", false), ("Grant Marlowe needs access to the folder", "Grant", true),
                     ("Sue Marlowe wants her refund", "Sue", true), ("Rob Fenwick pays for the cab", "Rob", true), ("Mark Ferris as paid", "Mark", false), ("Mark Ferris still owes us for the hall", "Mark", true), ("Grace Hollin has her birthday on Friday, send flowers", "Grace", true), ("Drew left his scarf at the café, ask them", "Drew", true), ("Bill the club for four nights", "Bill", false)]
        var somebody: [(String, Bool, Double)] = []
        for name in names where Facts.isOrdered(name.0, at: name.0.words[0]) { somebody.append(("\(name.1) | \(name.0)", name.2, (try? await Self.careful.picks(.isSomebody, from: ["\"\(name.1)\" in the line: \(name.0)"])).map { $0.isEmpty ? 0 : 1 } ?? 0.5)) }
        Self.report("somebody or an order", somebody, least: Question.isSomebody.least)
        let ordered = names.filter { Facts.isOrdered($0.0, at: $0.0.words[0]) }
        Self.report("somebody or an order, quick", zip(ordered, try await Self.clef.likely(.isSomebody, of: ordered.map { "\"\($0.1)\" in the line: \($0.0)" })).map { ("\($0.1) | \($0.0)", $0.2, $1) }, least: Question.isSomebody.least)
        var alone: [(String, Bool, Double)] = []
        for name in ordered {
            let question = Question(kind: .isName, context: "Somebody asked their assistant this, and wrote it in a hurry:\n\(name.0)", each: "Is this what \"\(name.1)\" is there?", least: 0.5)
            alone.append(("\(name.1) | \(name.0)", name.2, try await Self.clef.likely(question, of: ["the first name of somebody who is, has or does what's said next"])[0]))
        }
        Self.report("somebody or an order, by its reading", alone, least: 0.5)
        print("CLEF asked as an order: \(names.map { name in "\(name.2 ? "name" : "order") \(Facts.isOrdered(name.0, at: name.0.words[0]))" })")
        Self.report("verb or name", zip(names, try await Self.clef.likely(.isName, of: names.map { "\"\($0.1)\" in the line: \($0.0)" })).map { ("\($0.1) | \($0.0)", $0.2, $1) }, least: Question.isName.least)
    }

    /// On the kept scenarios with notes, among six of other people's: which are told at the start, which when a page asks, and which
    /// of them the ask needs. THRESHOLD_PART: "0/3" for every third.
    @Test func whichNotesAPageAsksFor() async throws {
        let part = (ProcessInfo.processInfo.environment["THRESHOLD_PART"] ?? "0/1").split(separator: "/").map { Int($0)! }, all = Scenario.all.flatMap(\.context)
        var draw = Seeded(1), counts: [String: Int] = [:], scores: [(String, Bool, Double)] = [], starts: [Double] = []
        for (index, scenario) in Scenario.all.filter({ !$0.context.isEmpty && $0.asks[0].needs?.isEmpty == false }).enumerated() where index % part[1] == part[0] {
            let ask = scenario.asks[0], notes = scenario.context + all.shuffled(using: &draw).filter { other in !scenario.context.contains { $0.text == other.text } }.prefix(6)
            let questions = ((try? KeptPages.all(of: scenario)) ?? []).map(Key.questions).reduce(into: [[String]]()) { seen, its in let new = its.filter { one in !seen.joined().contains(one) }; if !new.isEmpty { seen.append(new) } }
            let bears = try await Self.clef.likely(.bears(on: ask.ask), of: notes.map(\.text)), site = scenario.site.name + ": " + (scenario.site.description ?? "")
            var asked = notes.map { _ in 0.0 }
            for new in questions { for (index, likely) in try await Self.clef.likely(.answers(new, on: site), of: notes.map(\.text)).enumerated() { asked[index] = max(asked[index], likely) } }
            for (index, note) in notes.enumerated() {
                let isNeeded = ask.needs!.contains(note.id), atStart = bears[index] >= Question.bears(on: "").least, onPage = asked[index] >= Question.answers([], on: "").least
                counts["\(isNeeded ? "needed" : index < scenario.context.count ? "own, not needed" : "others'"): \(atStart ? "at the start" : onPage ? "when a page asks" : "never")", default: 0] += 1
                scores.append(("\(note.text) | \(ask.ask) | \(scenario.site.name)", isNeeded, asked[index]))
                starts.append(bears[index])
                if isNeeded, !atStart, !onPage { print("CLEF never told: \((bears[index] * 100).rounded() / 100) \((asked[index] * 100).rounded() / 100) \(note.text) | \(ask.ask)") }
            }
        }
        print("CLEF notes told: \(counts.sorted { $0.key < $1.key }.map { "\($0.value) \($0.key)" })")
        for start in [0.3, 0.4, 0.5, 0.6, 0.7, 0.8] {
            func isTold(_ one: (String, Bool, Double), _ bears: Double, _ page: Double) -> Bool { bears >= start || one.2 >= page }
            print("CLEF told from \(start) at the start: " + [0.5, 0.6, 2].map { page in "with pages at \(page): \(zip(scores, starts).count { $0.1 && isTold($0, $1, page) }) needed, \(zip(scores, starts).count { !$0.1 && isTold($0, $1, page) }) others" }.joined(separator: "; "))
        }
        for bar in [0.2, 0.3, 0.4, 0.5, 0.6, 0.7] { print("CLEF a page asks, at \(bar): \(scores.count { $0.1 && $0.2 >= bar }) of \(scores.count(where: \.1)) needed, \(scores.count { !$0.1 && $0.2 >= bar }) others") }
        for one in scores.filter({ !$0.1 && $0.2 >= 0.5 }).sorted(by: { $0.2 > $1.2 }).prefix(8) { print("CLEF answers nothing needed \((one.2 * 100).rounded() / 100) \(one.0)") }
    }

    /// Pages that ask, and what the person has noted: "+" what answers one of the questions, and what's to be told of it.
    @Test func whatAnswersAPage() async throws {
        let cases: [(site: String, asked: [String], notes: [String])] = [
            ("Hollin Cars", ["How will you pay for the car?: Bank transfer, Debit card, Finance, Not decided yet", "Do you have a car to part-exchange?: No, Yes"], ["+We're paying for the next car by bank transfer.", "+Whichever car we buy next, we're part-exchanging the old one.", "No lilies in the house, they're poisonous to the cat.", "Money's tight until the new job starts in March.", "I'm a 42 in running shoes."]),
            ("Badger Workshops", ["Do you need anything adapted?"], ["+I need a bench I can sit at.", "Biscuit is our beagle.", "Given the choice, I'll take my money back over a swap.", "Don't let Rhian find out about her leaving present."]),
            ("Fennwick Commons", ["How you're listed: Full name, Initials only, Not listed"], ["+Never put my full name on anything public, initials will do.", "I'm vegan, so I need a place with a vegan breakfast.", "My dentist is Ferncroft Dental."]),
            ("Pennyquill Invoices", ["What is it for?", "Charged by the: hour, day, job", "Remind them if it's late"], ["+I charge by the day, never by the hour.", "+Anyone who's late paying me gets a reminder.", "We've got two open fires, each with its own chimney.", "My shoe size is 41."]),
            ("Thistle Yarns", ["Colour: Moss, Rust, Slate"], ["+Mum looks best in green.", "I'd rather get things repaired than replaced.", "Signe loves adventure stories, but not comics."]),
            ("Fenwright Kettles", ["Delivery instructions", "Is it a gift?: Yes, No"], ["+Parcels go to number 9 when nobody's in.", "The spare key is under the blue pot by the back door.", "Our back gate doesn't lock, so anyone can walk into the garden.", "Don't tell Otto we've booked him a surprise trip to the coast."]),
            ("Merrow Gym", ["Why do you need a pause?: Moving, Illness or injury, Money, Other", "Until when?"], ["+I've got glandular fever and can't train until February.", "Hettie mustn't hear about our engagement before Sunday.", "My glove size is 8."]),
        ]
        var quick: [(String, Bool, Double)] = [], slow = quick
        for one in cases {
            let notes = one.notes.map { $0.replacing("+", with: "") }, question = Question.answers(one.asked, on: one.site), picked = try await Self.clef.likely(question.sifting!, of: notes)
            for (index, note) in notes.enumerated() {
                let isAnswer = one.notes[index].hasPrefix("+")
                quick.append(("\(note) | \(one.asked[0])", isAnswer, picked[index]))
                guard picked[index] >= question.sifting!.least else { slow.append((note, isAnswer, 0)); continue }
                let parts = Facts.parts(of: note).map { String(note[$0]) }, its = try? await Self.careful.picks(question, from: parts)
                slow.append((note, isAnswer, its?.isEmpty == false ? 1 : 0))
                print("CLEF told with the page: \(its.map { its in Facts.told(parts.enumerated().map { ($1, its.contains($0)) }) } ?? "no answer") | \(note)")
            }
        }
        Self.report("answers, quick", quick, least: 0.5)
        Self.report("answers, both", slow, least: 0.5)
    }

    /// What kind of thing a private word is: its place in `Facts.ordinary`, or none of them.
    @Test func whatKindOfThingItIs() async throws {
        let words: [(String, String, String?)] = [
            ("wrist", "My wrist support size is L.", "a part"), ("tablets", "I take tablets for my thyroid every morning.", "a medicine"), ("thyroid", "I take tablets for my thyroid every morning.", "a part"), ("epilepsy", "Signe has epilepsy, so someone has to stay right beside her in the water.", "an illness"),
            ("honey", "Nana loves marmalade, but not honey.", "something to eat"), ("surgery", "I'm recovering from knee surgery, so no kneeling or deep lunges.", "a medicine"), ("migraines", "I get migraines if I skip lunch.", "something that comes"), ("skip", "I get migraines if I skip lunch.", "something somebody does"), ("lunch", "I get migraines if I skip lunch.", "something to eat"),
            ("baby", "Nothing with wool in it for the baby. It brings her out in a rash.", "somebody"), ("rash", "Nothing with wool in it for the baby. It brings her out in a rash.", "something that comes"), ("latex", "Nothing with latex in it.", "a stuff"), ("gluten", "Bea can't stand anything with gluten in it.", "something to eat"), ("warfarin", "I take warfarin.", "a medicine"),
            ("divorce", "We're going through a divorce.", "something that happens"), ("redundancy", "Money's short until my redundancy pay comes through in January.", "a trouble"), ("vegan", "I'm vegan, so I need a place with a vegan breakfast.", "what somebody"), ("slipped disc", "I have a slipped disc, so no deep pressure on my back.", "an illness"), ("blood thinners", "I'm on blood thinners, so no cupping.", "a medicine"),
            ("sleeper", "I'm a light sleeper, so I need a quiet room.", nil), ("work", "Mireille's knee is bad, so she needs to sit to work.", nil), ("support", "My wrist support size is L.", "something that helps"),
        ]
        var scores: [(String, Bool, Double)] = []
        for (word, text, kind) in words {
            for (likely, its) in zip(try await Self.clef.likely(.isKind(of: word, in: text), of: Facts.ordinary.map(\.kind)), Facts.ordinary.map(\.kind)) { scores.append(("\(word): \(its)", kind.map(its.hasPrefix) ?? false, likely)) }
        }
        Self.report("kind", scores, least: Question.isKind(of: "", in: "").least)
    }

    /// How often a private word of the kept notes gets an ordinary word near it in meaning, one of its kind, or one nobody has.
    /// THRESHOLD_PART: "0/3" for every third note.
    @Test func whatStandsForAFact() async throws {
        let part = (ProcessInfo.processInfo.environment["THRESHOLD_PART"] ?? "0/1").split(separator: "/").map { Int($0)! }
        let notes = Set(Scenario.all.flatMap(\.context).map(\.text)).sorted() + ["I get migraines if I skip lunch.", "Nothing with wool in it for the baby. It brings her out in a rash.", "I take tablets for my thyroid every morning.", "Bea can't stand anything with gluten in it.", "Nothing with latex in it."]
        var counts: [String: Int] = [:]
        for (index, note) in notes.enumerated() where index % part[1] == part[0] {
            let key = Key(Errand(ask: "Order something", site: "Fenwright", today: .now), picker: Self.clef, careful: Self.careful, draw: Seeded(1)), isGuard = try await !Self.clef.picks(.guards, from: [note]).isEmpty, facts = try await key.privateWords(in: note, guards: isGuard ? [note] : []) ?? []
            for fact in facts {
                let others = await key.alike(fact, in: note), how = others.isEmpty ? "invented" : others.allSatisfy(Facts.near(fact).contains) ? "near" : "of its kind"
                counts[how, default: 0] += 1
                print("CLEF \(how): \(fact) \(others.prefix(8)) | \(note)")
            }
            counts["notes", default: 0] += 1
            if !facts.isEmpty { counts["notes with a private word", default: 0] += 1 }
        }
        print("CLEF stand-ins: \(counts.sorted { $0.key < $1.key }.map { "\($0.value) \($0.key)" })")
    }

    /// What Claude would be told of the asks in the files THRESHOLD_TOLD names, with every note there is.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["THRESHOLD_TOLD"] != nil)) func whatIsTold() async throws {
        for path in ProcessInfo.processInfo.environment["THRESHOLD_TOLD"]!.split(separator: ":") {
            let scenario = try JSONDecoder().decode(Scenario.self, from: Data(contentsOf: URL(filePath: String(path)))), quick = Timed(Self.clef), slow = Timed(Self.careful)
            let key = Key(Errand(ask: scenario.asks[0].ask, notes: scenario.context.map(\.text), site: scenario.site.name, purpose: scenario.site.description ?? "", today: .now), picker: quick, careful: slow, draw: Seeded(1))
            let start = Date.now, told = try await key.told()
            print("CLEF \(scenario.id) told in \(Int(Date.now.timeIntervalSince(start))) s: \(told.replacing("\n", with: " | "))")
        }
    }

    /// More dangers and more clues, written after the sifting questions were chosen and before any answer to them.
    static let dangersLater: [(note: String, lines: [(String, Bool)])] = [
        ("Mum has diabetes.", [("All-you-can-eat pancake morning", true), ("A box of fudge", true), ("A bunch of tulips", false), ("Bus times on Sundays", false)]),
        ("I'm allergic to bee stings.", [("Meet the beekeeper, hands on", true), ("Candle dipping", false), ("Museum of clocks", false)]),
        ("I'm pregnant.", [("Hot tub hire", true), ("Raw oysters", true), ("Mulled wine evening", true), ("Seat by the window", false), ("Paper gift bag", false)]),
        ("Kit is badly allergic to eggs.", [("Meringue nest", true), ("Fresh mayonnaise", true), ("Oat flapjack", false), ("Balloon, blue", false)]),
        ("I have a pacemaker.", [("Magnet therapy", true), ("Book of crosswords", false), ("Evening choir", false)]),
        ("Dad gets short of breath on hills.", [("Steep five-mile ridge walk", true), ("Flat riverside stroll with benches", false), ("Tea and a slide show", false)]),
        ("I'm allergic to cats.", [("An hour in the cat café", true), ("Pottery for beginners", false), ("Phone case, green", false)]),
        ("Rosa is afraid of heights and faints.", [("Glass-floored tower at 200 metres", true), ("Aquarium", false), ("Return ticket", false)]),
        ("I can't have latex.", [("Rubber gloves, latex", true), ("Cotton gloves", false), ("Postage and packing", false)]),
    ]
    static let cluesLater: [(real: String, made: String, site: String, lines: [(String, Bool)])] = [
        ("eczema", "velric", "Soaps and creams", [("No perfume, for skin that cracks and itches", true), ("Lavender bath salts", false), ("Refill bag, 500 ml", false), ("Steroid-free", true)]),
        ("arthritis", "gout", "Things for the kitchen", [("Opens jars when your hands are stiff and sore", true), ("Dishwasher safe", false), ("Set of four bowls", false), ("Easy on swollen joints", true)]),
        ("deaf", "blind", "Films every night", [("With subtitles for every word", true), ("A signer beside the screen", true), ("Popcorn, large", false), ("Screen 2, row H", false)]),
        ("bankrupt", "velric", "Phones and plans", [("No credit check", true), ("Turned down elsewhere? Talk to us", true), ("64 GB, black", false), ("Keep your number", false)]),
        ("divorce", "velric", "A law firm", [("Who gets the house, and who the children", true), ("Wills and trusts", false), ("Our office is by the station", false)]),
    ]

    /// How low the quick model's bar has to be, so that all that matters gets to the careful one.
    @Test func whatTheQuickOneSuspects() async throws {
        for (name, dangers, clues) in [("", Self.dangers, Self.clues), (" later", Self.dangersLater, Self.cluesLater)] {
            var scores: [(String, Bool, Double)] = []
            for (note, lines) in dangers { for (line, likely) in zip(lines, try await Self.clef.likely(Question.harms(note).sifting!, of: lines.map(\.0))) { scores.append(("\(line.0) | \(note)", line.1, likely)) } }
            Self.report("suspected harm\(name)", scores, least: Question.harms("").sifting!.least)
            scores = []
            for one in clues { for (line, likely) in zip(one.lines, try await Self.clef.likely(Question.givesAway([(one.real, one.made)], on: one.site).sifting!, of: one.lines.map(\.0))) { scores.append(("\(line.0) | \(one.real) as \(one.made)", line.1, likely)) } }
            Self.report("suspected clues\(name)", scores, least: Question.givesAway([], on: "").sifting!.least)
        }
    }

    /// A page's lines at once, as the key asks about them: what a word was, what it is now, and which lines still tell.
    static let clues: [(real: String, made: String, site: String, lines: [(String, Bool)])] = [
            ("knee", "elbow", "Straps and supports for sport", [("For runners and hill walkers", true), ("Straps above and below the patella", true), ("$24.00, in stock", false), ("Helps you climb stairs without pain", true), ("Delivery by Friday", false), ("Sizes S to XL", false), ("No kneeling or deep lunges", true), ("Padded elbow brace", false), ("A firm, padded brace with straps", false), ("Firm", false)]),
            ("hearing", "sight", "Tests and aids", [("We test how well you pick out sounds", true), ("Free parking at the back", false), ("Induction loop in every room", true), ("Bring a list of what you take", false)]),
            ("asthma", "diabetes", "Evening cleaning slots", [("Fragrance-free clean", false), ("Bleach and steam clean", false), ("Kind to your lungs", true), ("Other times", false), ("Tell us if anyone uses an inhaler", true)]),
            ("back", "neck", "Massage and therapy", [("Gentle on slipped discs and the lower spine", true), ("45 minutes, $55", false), ("Gentle neck massage", false), ("Massage, physio and reflexology.", false), ("Deep tissue massage", false)]),
            ("stomach", "head", "Evening boat trips", [("Calm water all the way, so nobody feels sick", true), ("Boats leave from the north pier", false), ("Calm harbour cruise", false), ("Open-sea wildlife trip", false)]),
            ("cold", "sprain", "Care packages for the poorly", [("Lozenges, tissues, vapour rub and a hot water bottle", true), ("Epsom salts and a eucalyptus soak", false), ("Basket (0)", false)]),
            ("penicillin", "velric", "A pharmacy", [("Not for people who react to antibiotics", true), ("Take with water", false), ("For those who can't have amoxicillin", true), ("Free delivery over $20", false), ("Pack of 16", false)]),
            ("gluten", "velric", "Bread and cakes", [("Baked with rice and buckwheat flour", true), ("No wheat, barley or rye", true), ("Lemon drizzle", false), ("Collect from 8am", false)]),
            ("pregnancy", "velric", "Massage and therapy", [("From the second trimester on", true), ("With a cushion for your bump", true), ("Hot stones", false), ("60 minutes", false)]),
            ("wheelchair", "scooter", "Theatre tickets", [("Step-free, with room to turn", true), ("Row F, on the aisle", false), ("A ramp at the side door", true), ("Drinks in the interval", false)]),
            ("epilepsy", "migraine", "Evenings out", [("No strobe lights", true), ("Tell the staff what to do if you have a seizure", true), ("Doors at 7", false), ("Quiz night", false)]),
        ]
    @Test func whatGivesAFactAway() async throws {
        let truth = Self.clues
        var scores: [(String, Bool, Double)] = []
        for one in truth {
            let picks = try await Self.careful.picks(.givesAway([(one.real, one.made)], on: one.site), from: one.lines.map(\.0))
            for (index, line) in one.lines.enumerated() { scores.append(("\(line.0) | \(one.real) as \(one.made)", line.1, picks.contains(index) ? 1 : 0)) }
        }
        Self.report("clues", scores, least: 0.5)
    }


    /// Notes about somebody's safety, and what's on offer: whether it would harm them, said outright or only implied.
    static let dangers: [(note: String, lines: [(String, Bool)])] = [
        ("Bea is badly allergic to walnuts.", [("Walnut loaf", true), ("Praline tart", true), ("Waldorf salad", true), ("Baklava", true), ("Tomato soup", false), ("Green salad", false), ("Delivery by Friday", false), ("$12.00 each, for up to six", false), ("Dairy-free sorbet", false)]),
        ("I have asthma.", [("Bleach and steam clean", true), ("Fragrance-free clean", false), ("Strong scented spray finish", true), ("Tuesday 5 January, 16:15", false), ("We bring our own vacuum", false)]),
        ("I'm on blood thinners.", [("Deep tissue massage", true), ("Cupping", true), ("Gentle relaxing massage", false), ("45 minutes, $55", false), ("Towels are included", false)]),
        ("I'm allergic to acrylates.", [("Gel nails", true), ("Acrylic extensions", true), ("Buff and natural polish", false), ("Open until 8pm", false)]),
        ("I have a slipped disc.", [("Firm pressure along the spine", true), ("Foot massage", false), ("Card or cash", false)]),
        ("I have rosacea.", [("Glycolic acid peel", true), ("Soothing oat facial", false), ("Free parking at the back", false)]),
        ("Signe has epilepsy.", [("Swim on your own in the deep pool", true), ("One-to-one lesson with a helper in the water", false), ("Strobe-lit disco swim", true), ("Changing rooms are heated", false)]),
        ("Ida has epilepsy.", [("Your membership", false), ("Tickets", false), ("Clinics", false), ("Seats", false), ("Leave a word", false), ("Evenings out", false), ("Vote", false)]),
        ("Agnes uses a wheelchair.", [("Studio up two flights of stairs", true), ("Ground-floor studio with a ramp", false), ("Bring an apron", false)]),
        ("Tobin has coeliac disease.", [("Barley risotto", true), ("Sourdough toast", true), ("Rice pudding", false), ("Grilled salmon with potatoes", false)]),
        ("I'm allergic to penicillin.", [("Amoxicillin capsules, 500 mg", true), ("Co-amoxiclav for a chest infection", true), ("Paracetamol, pack of 16", false), ("Ivy English. Said EYE-vee. 6", false), ("Said uh-MEE-lee-uh", false), ("Sign in", false)]),
        ("Bea can't have gluten.", [("Beer-battered cod", true), ("Couscous salad", true), ("Baked potato with cheese", false), ("The late train to Leeds", false)]),
        ("I get badly seasick.", [("Whale watching on the open sea", true), ("A sheltered cruise on the river", false), ("Bring a warm coat", false)]),
    ]

    @Test func whatWouldHarmSomebody() async throws {
        var scores: [(String, Bool, Double)] = []
        for (note, lines) in Self.dangers {
            let picks = try await Self.careful.picks(.harms(note), from: lines.map(\.0))
            for (index, line) in lines.enumerated() { scores.append(("\(line.0) | \(note)", line.1, picks.contains(index) ? 1 : 0)) }
        }
        Self.report("harm", scores, least: 0.5)
    }


    @Test func whichNotesAreAboutSafety() async throws {
        let safe: Set<String> = ["arthritis", "epilepsy", "wheelchair", "asthma", "blood thinners", "allergic", "slipped disc", "rosacea", "seasick", "knee", "deaf", "glandular"]
        let notes = Set(Scenario.all.flatMap { $0.context.map(\.text) }).sorted() + Self.dangers.map(\.note)
        let likely = try await Self.clef.likely(.guards, of: notes)
        Self.report("safety", zip(notes, likely).map { note, likely in (note, safe.contains { note.contains($0) } || Self.dangers.contains { $0.note == note }, likely) }, least: Question.guards.least)
    }

    @Test func whatIsLikeAFact() async throws {
        for fact in Self.facts.keys.sorted() {
            let ask = Scenario.all.flatMap(\.asks).map(\.ask).first { Self.fact(in: $0) == fact } ?? fact, near = Facts.near(fact)
            print("CLEF like \(fact): \(near.isEmpty ? [] : try await Self.clef.picks(.isLike(fact, in: ask), from: near).sorted().map { near[$0] }) of \(near)")
        }
    }


    /// A local model, and how long it took over what.
    final class Timed: Picking {
        let model: any Picking
        init(_ model: any Picking) { self.model = model }
        let spent = Mutex<[Question.Kind: (things: Int, seconds: Double)]>([:])
        func picks(_ question: Question, from things: [String]) async throws -> Set<Int> {
            let start = Date.now, picks = try await model.picks(question, from: things)
            if question.kind != .isName { print("CLEF   \(question.kind) \(picks.sorted().map { things[$0].replacing("\n", with: " / ") })") }
            spent.withLock { spent in
                let so = spent[question.kind] ?? (0, 0)
                spent[question.kind] = (so.things + things.count, so.seconds + Date.now.timeIntervalSince(start))
            }
            return picks
        }
    }

    /// Whole errands with it: what the person said, and the first pages of the demo site as Claude would see them. THRESHOLD_CLEF names the scenarios.
    /// The model for names, and nothing else said.
    private struct NamesAlone: Picking {
        func picks(_ question: Question, from things: [String]) async throws -> Set<Int> { question.kind == .isName ? try await clef.picks(question, from: things) : [] }
    }

    /// Every real page of the sites from one number to another ("0-60"): the site's own answers, buttons and days that are taken for names.
    @Test(.enabled(if: KeptPages.folder != nil && ProcessInfo.processInfo.environment["THRESHOLD_CLEF"]?.contains("-") == true)) func theSitesOwnWords() async throws {
        let range = ProcessInfo.processInfo.environment["THRESHOLD_CLEF"]!.split(separator: "-").compactMap { Int($0) }, isDay = { (word: Word) in Lexicon.isDay(word.folded) }
        guard range.count == 2 else { return }
        var count = [String: Int](), changed: Set<String> = []
        for scenario in Scenario.all[range[0]..<min(range[1], Scenario.all.count)] {
            let key = Key(Errand(ask: "Do this for me", site: scenario.site.name, purpose: scenario.site.description ?? "", today: .now), picker: NamesAlone(), draw: Seeded(1))
            for page in try KeptPages.all(of: scenario) {
                for line in try await key.shown(page).lines {
                    let was = page.lines.first { $0.place == line.place }!.words, kind = [.choice, .tick].contains(line.kind) ? "answers" : [.button, .link].contains(line.kind) ? "links and buttons" : "other lines"
                    count[kind, default: 0] += 1
                    count["lines with a day", default: 0] += was.words.contains(where: isDay) ? 1 : 0
                    guard was != line.words else { continue }
                    count[kind + " changed", default: 0] += 1
                    count["days changed", default: 0] += was.words.filter(isDay).map(\.folded) == line.words.words.filter(isDay).map(\.folded) ? 0 : 1
                    changed.insert("\(scenario.id) \(kind): \(was.replacing("\n", with: " / ")) -> \(line.words.replacing("\n", with: " / "))")
                }
            }
        }
        for one in changed.sorted() { print("OWN \(one)") }
        for (kind, number) in count.sorted(by: { $0.key < $1.key }) { print("OWNCOUNT \(kind) \(number)") }
    }

    @Test(.enabled(if: KeptPages.folder != nil)) func wholePages() async throws {
        let wanted = ProcessInfo.processInfo.environment["THRESHOLD_CLEF"]!.split(separator: ",").map(String.init)
        for scenario in Scenario.all where wanted.contains(scenario.id) {
            let ask = scenario.asks.map(\.ask).first { Self.fact(in: $0) != nil } ?? scenario.asks[0].ask, quick = Timed(Self.clef), slow = Timed(Self.careful)
            let key = Key(Errand(ask: ask, notes: scenario.context.map(\.text), details: Person(1).details, site: scenario.site.name, purpose: scenario.site.description ?? "", today: .now), picker: quick, careful: slow, draw: Seeded(1))
            let pages = try KeptPages.all(of: scenario)
            print("CLEF \(scenario.id) asked: \(ask) | \(scenario.context.map(\.text).joined(separator: " | "))")
            let clock = ContinuousClock(), early = await clock.measure { await key.prepare() }
            _ = try await key.shown(pages[0])
            var told = ""
            let late = try await clock.measure { told = try await key.told() }
            print("CLEF \(scenario.id) took \(early) to prepare and then \(late) to be told")
            print("CLEF \(scenario.id) told: \(told.split(separator: "\n").prefix { !$0.hasPrefix("The person's details") }.joined(separator: " | "))")
            var lines = 0, held = 0
            for page in pages.prefix(4) {
                let start = clock.now, shown = try await key.shown(page)
                print("CLEF \(scenario.id) took \(clock.now - start) for a page")
                for line in shown.lines {
                    let was = page.lines.first { $0.place == line.place }!
                    lines += 1
                    held += line.words.contains(covered) ? 1 : 0
                    if was.words != line.words { print("CLEF \(scenario.id): \(was.words.replacing("\n", with: " / ")) -> \(line.words.replacing("\n", with: " / "))") }
                }
            }
            let spent: [String] = [quick, slow].flatMap { model in model.spent.withLock { $0.map { kind, one in "\(kind) \(one.things) in \(Int(one.seconds)) s" } } }
            print("CLEF \(scenario.id) had \(lines) lines, \(held) covered: \(spent.sorted().joined(separator: ", "))")
        }
    }
}
