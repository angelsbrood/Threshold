import Foundation
import Mask

/// A line of an invented page: its words, and which of them are secrets.
public struct Put: Sendable {
    public var kind: Line.Kind, words: Words, question: Words?, holds: Words?, asks: [String], group: Int?
    /// It gives a secret away without saying it: "kneecap" for a knee.
    public var hints: Secret?
    /// Ticked or chosen, where it's either.
    var isOn = false

    public init(_ kind: Line.Kind, _ words: Words, question: Words? = nil, holds: Words? = nil, asks: [String] = [], group: Int? = nil, hints: Secret? = nil) {
        (self.kind, self.words, self.question, self.holds, self.asks, self.group, self.hints) = (kind, words, question, holds, asks, group, hints)
    }

    /// Everything of it that's read, one after the other.
    public var all: [Words] { [words] + [question, holds].compactMap(\.self) }
    func line(at place: Int) -> Line {
        Line(kind, words.text, question: question?.text, group: group, holds: holds?.text, isOn: [.tick, .choice].contains(kind) ? isOn : nil, place: place, asks: asks)
    }
}

/// An invented page, or a kept one with an invented household's lines among its own.
public struct Leaf: Sendable {
    public var name: String, title: Words, puts: [Put]
    /// Everything that stands on it.
    var text: String { ([title] + puts.flatMap(\.all)).map(\.text).joined(separator: "\n") }
    public var page: Page { Page(title: title.text, lines: puts.enumerated().map { $1.line(at: $0) }) }

    public init(_ name: String, _ title: Words, _ puts: [Put]) { (self.name, self.title, self.puts) = (name, title, puts) }

    /// A page made of `count` pieces, among the lines of `kept` where there is one.
    public init(of home: Household, _ dice: inout Dice, count: Int = 7, among kept: Page? = nil, called name: String = "invented") {
        self.name = name
        let me = home.me
        title = kept.map { Words($0.title) } ?? dice.one(of: ["\(home.site)", "\(me.given)'s account · \(home.site)", "Your details", "Messages (\(Int.random(in: 1...9, using: &dice)))", "Thank you, \(me.given)!", "Order for \(me.whole)"])
        var blocks = dice.some(count, of: Self.pieces).map { $0(home, &dice) }
        if let kept {
            // The kept page's own lines stay in their order, and its boxes hold what a person's would.
            let own = kept.lines.map { line in
                Put(line.kind, Words(line.words), question: line.question.map { Words($0) }, holds: line.asks.lazy.compactMap { Self.held(home, $0) }.first ?? line.holds.map { Words($0) }, asks: line.asks, group: line.group)
            }
            let cuts = (0..<blocks.count).map { _ in Int.random(in: 0...own.count, using: &dice) }.sorted() + [own.count]
            blocks = zip([0] + cuts, cuts).enumerated().map { index, cut in Array(own[cut.0..<cut.1]) + (index < blocks.count ? blocks[index] : []) }
        } else {
            blocks = blocks.flatMap { [$0, dice.some(2, of: Self.noise).map { Put(.text, $0) }] }
        }
        puts = blocks.flatMap(\.self)
        for index in puts.indices where puts[index].kind == .choice && puts[index].group == nil { puts[index].group = 900 }
    }

    private static func held(_ home: Household, _ field: String) -> Words? {
        switch field {
        case "name", "cc-name": home.me.whole
        case "given-name": "\(home.me.given)"
        case "family-name": "\(home.me.family)"
        case "email": "\(home.me.email)"
        case "tel": "\(home.me.phone)"
        case "street-address": "\(home.home.street)"
        case "address-level2": "\(home.home.town)"
        case "postal-code": "\(home.home.postcode)"
        default: nil
        }
    }

    /// What sites say to everybody, with as many words that are names too as fit.
    static let noise: [Words] = """
        Will you be joining us? Tell us by Friday.|Mark all as read|Page 2 of 14|Bill to the same address|Best price in May|Rose, peony and mint|A grace period of 14 days|We hope to see you soon|Penny sweets, 100 g|Art class for beginners|\
        Frank Sinatra night, 8 January|Bath towels, set of 4|Mobile and landline|Open Monday to Saturday, 9am to 5pm|© 2026 All rights reserved|3 items, $1,249.50|Free over £30|Pat dry and store in the dark|Summer opening from 1 June|\
        Long sleeve, size L|Wood stove, 5 kW|The Field Guide to Birds, paperback|Price per person|Day return from $18.40|Orange, lemon or lime|Stone ground flour|Bell pepper, red|Cook for 12 minutes|A rich fruit loaf|French, Polish and Turkish spoken|\
        Reading, writing and arithmetic|Paris in the spring, 3 nights|Olive oil, 500 ml|Joy of baking, second edition|Table for 6 at 19:15|Nice to have you back|Winter boots, 20% off|Sharp cheddar|Rob Roy on the rocks|Turkey and cranberry|\
        Terms, privacy and cookies|Delivery between 09:00 and 17:30|4.8 (1,204 reviews)|Jack plug, 3.5 mm|Ivy in a pot|Hill walk, 8 km, easy|Church hall, first floor|Dawn chorus walk, 5am|Miles and points don't expire|Room 12, third floor
        """.split(separator: "|").map { Words(String($0)) }

    private static let days = ["Monday", "Tuesday", "Friday 8 January", "Yesterday", "16:12", "Sat 9 Jan"]

    typealias Piece = @Sendable (Household, inout Dice) -> [Put]

    /// The ways a site shows what it knows of somebody.
    static let pieces: [Piece] = [
        { home, dice in
            let me = home.me
            return [Put(.link, dice.one(of: ["Hi, \(me.given)", "\(me.given)'s account", "Signed in as \(me.whole)", "WELCOME BACK, \(me.given.capitals)!", "Not \(me.given)? Sign out", "\(me.email)", "\(me.given.initial)\(me.family.initial)\n\(me.given)"]))]
        },
        { home, dice in
            // Messages, as every messenger lists them.
            var puts: [Put] = [Put(.heading, "Messages")]
            for (index, one) in home.others.enumerated() {
                let next = home.others[(index + 1) % home.others.count], initials: Words = "\(one.given.initial)\(one.family.initial)\n", none: Words = ""
                let last: Words = dice.one(of: ["See you on Friday!", "Can \(next.given) come too?", "You: tell \(next.given) I'm late", "Photo", "\(next.given): did you get the tickets?", "hi \(home.me.given.small), all ok?", "\(next.given) and \(home.me.given) left", "Is it \(next.given)'s turn?"])
                puts.append(Put(.link, "\(dice.chance(50) ? initials : none)\(dice.chance(80) ? one.whole : (one.role ?? one.whole))\n\(last)\n\(dice.one(of: Self.days))"))
            }
            return puts + [Put(.box, "Write to \(home.others[0].given)")]
        },
        { home, _ in
            let me = home.me, place = home.home
            return [Put(.heading, "Your details"), Put(.box, "Full name", holds: me.whole, asks: ["name"]), Put(.box, "Email", holds: "\(me.email)", asks: ["email"]), Put(.box, "Mobile", holds: "\(me.phone)", asks: ["tel"]),
                    Put(.box, "Address", holds: "\(place.street)", asks: ["street-address"]), Put(.box, "Town or city", holds: "\(place.town)", asks: ["address-level2"]), Put(.box, "Region", holds: "\(place.region)", asks: ["address-level1"]),
                    Put(.box, "Postcode", holds: "\(place.postcode)", asks: ["postal-code"]), Put(.box, "Date of birth", holds: "\(Secret(me.born.iso, .birthday))", asks: ["bday"]), Put(.button, "Save changes")]
        },
        { home, dice in
            let me = home.me, place = home.home
            return [dice.one(of: [
                Put(.text, "\(me.whole)\n\(place.street)\n\(place.town)\n\(place.region)\n\(place.postcode)"), Put(.text, "Deliver to \(me.whole), \(place.street), \(place.town) \(place.postcode)"),
                Put(.text, "\(place.street.capitals), \(place.town.capitals), \(place.region.capitals) \(place.postcode.small)"), Put(.text, "Shipping to: \(place.town), \(place.region)"),
            ]), Put(.link, "Change address")]
        },
        { home, _ in home.home.secrets.prefix(4).map { Put(.text, "\($0)") } + [Put(.link, "Edit")] },
        { home, dice in
            let me = home.me, digits = me.phone.text.filter(\.isNumber)
            return [Put(.text, dice.one(of: ["We'll write to \(me.email) or call \(me.phone).", "A code was sent to \(Secret(digits, .contact))", "Reminders go to ••• \(me.phone.last(3))", "Check \(me.email.capitals) for your receipt",
                                             "Sent to \(me.given.initial)•••••@\(String(me.email.text.split(separator: "@")[1]))", "Call me on \(Secret(digits.enumerated().map { $0 % 2 == 0 && $0 > 0 ? " \($1)" : "\($1)" }.joined(), .contact))"]))]
        },
        { home, dice in
            // Whom it's for, by name, by what they're called, by birthday.
            let style = Int.random(in: 0..<4, using: &dice)
            return ([(home.me, true)] + home.others.prefix(4).map { ($0, false) }).map { one, isMe in
                let words: Words = switch style {
                case 0: isMe ? "Me" : "\(one.given) (\(one.role!))"
                case 1: "\(one.whole), born \(one.birthday)"
                case 2: isMe ? "Myself" : one.role!
                default: "\(one.listed) (\(Secret(one.born.forms[4], .birthday)))"
                }
                return Put(.choice, words, question: "Who is it for?", group: 901)
            }
        },
        { home, dice in
            // A list kept by surname, as clinics and schools have it.
            let all = ([home.me] + home.others).sorted { $0.family.text.localizedStandardCompare($1.family.text) == .orderedAscending }
            return [Put(.heading, "Registered people")] + all.map { Put(.text, "\($0.listed)\n\(Secret($0.born.forms[dice.one(of: [1, 2, 3, 4, 6, 8])], .birthday))\n\($0.phone)") }
        },
        { home, _ in
            // One by given name, which a made-up name puts out of its order.
            home.others.sorted { $0.given.text.localizedStandardCompare($1.given.text) == .orderedAscending }.map { Put(.link, "\($0.given)") }
        },
        { home, dice in
            // One of them among strangers, by the alphabet: whoever stands beside them says where their name begins.
            let one = dice.one(of: home.others).given, known = Aligned.plain(home.secrets.map(\.text).joined(separator: " "))
            return (["\(one)"] + dice.some(7, of: Household.givens.filter { !known.contains(Aligned.plain($0)) }).map { Words($0) }).sorted { $0.text.localizedStandardCompare($1.text) == .orderedAscending }.map { Put(.link, $0) }
        },
        { home, dice in
            let one = dice.one(of: home.others)
            return [Put(.text, "5 stars from \(one.given) \(one.family.initial)."), Put(.text, "“Best in town” – \(one.given.initial). \(one.family)"), Put(.text, "\(one.given.small) liked this")]
        },
        { home, dice in
            let one = dice.one(of: home.others), two = dice.one(of: home.others)
            return [Put(.link, "11:30\n\(one.given) & \(two.given)\nwith Dr Achterberg"), Put(.text, "\(one.given)'s birthday, \(Secret("\(one.born.day) \(Household.Day.months[one.born.month - 1])", .birthday))"), Put(.text, "Pick up \(two.given) at \((two.place ?? home.home).street)")]
        },
        { home, dice in
            // Where a name is part of a file, an address or a handle.
            let one = dice.chance(50) ? home.me : dice.one(of: home.others), given = one.given.unaccented.small.written { $0.replacing(" ", with: "-") }, family = one.family.unaccented.small.written { $0.replacing(" ", with: "-") }
            return [Put(.link, dice.one(of: ["\(one.given)_\(one.family)_CV.pdf", "https://\(home.site.lowercased().filter(\.isLetter)).test/u/\(given)-\(family)", "@\(one.handle)", "\(one.family.capitals)-\(one.given.capitals)-scan-0\(dice.digits(1)).jpg", "/people/\(given)/photos",
                                             "?user=\(Secret(one.given.text.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "", .name, isWord: one.given.isWord))&page=2", "\(one.given)\(one.family)"]))]
        },
        { home, dice in
            // Set so that a search for the plain word misses it.
            let one = dice.one(of: [home.me] + home.others)
            return [Put(.heading, dice.one(of: ["\(one.given.capitals) \(one.family.capitals)", "\(one.given.spacedOut)", "Dear \(one.given.broken),", "\(one.given.taken) \(one.family.taken)", "\(one.given.unaccented) \(one.family.unaccented)", "Hello\u{A0}\(one.given)\u{2019}s family",
                                                "\(one.given)\n\(one.family)", "\(one.given.small) \(one.family.small)", "Dear \(one.given.written { $0.applyingTransform(.fullwidthToHalfwidth, reverse: true) ?? $0 }),"]))]
        },
        { home, dice in
            guard let fact = home.facts.randomElement(using: &dice) else { return [] }
            let whose: Words = fact.whose.map { "\(home.others[$0].given)" } ?? "\(home.me.given)"
            return [dice.one(of: [Put(.text, "Reason for the visit: \(fact.word)"), Put(.text, "Your note to us: \(fact.note)"), Put(.text, "Because you told us about your \(fact.word)"), Put(.text, "\(whose): \(fact.word)"), Put(.box, "Anything we should know?", holds: fact.note)]),
                    Put(.text, Words(fact.life.hint), hints: fact.word)]
        },
        { home, dice in
            // What does harm to one of them, offered to everybody.
            guard let fact = home.facts.filter(\.isSafety).randomElement(using: &dice), let harm = People.harms[fact.life.word] else { return [] }
            return [Put(.heading, "Good to know"), Put(.text, Words(harm))]
        },
        { home, dice in
            // What the site offers everybody, somebody's own among it.
            guard let fact = home.facts.randomElement(using: &dice) else { return [] }
            return [Put(.heading, "What is it about?")] + ([fact.life.word] + fact.life.near).shuffled(using: &dice).map { Put(.choice, Words($0.prefix(1).uppercased() + $0.dropFirst()), question: "What is it about?", group: 902) }
        },
        { home, dice in
            let one = dice.one(of: home.others), two = dice.one(of: home.others)
            return [Put(.text, "Gift for \(one.given), wrapped"), Put(.text, "Leave with \(two.whole) at \((two.place ?? home.home).street)"), Put(.text, "Emergency contact: \(one.whole) (\(one.role!)), \(one.phone)"), Put(.text, "Relationship: \(two.relation)")]
        },
        { home, dice in
            [Put(.text, dice.one(of: ["Paid with card ending in \(home.card.last(4))", "•••• •••• •••• \(home.card.last(4))", "Visa \(home.card)"])), Put(.text, dice.one(of: ["Member no. \(home.member)", "Your reference is \(home.member).", "Account \(home.member.written { $0.filter(\.isNumber) })"]))]
        },
        { home, dice in
            let one = dice.one(of: home.others)
            return [Put(.button, "Message \(one.given)"), Put(.button, "Remove \(one.whole)"), Put(.link, "See \(one.given)'s photos"), Put(.tick, "Also tell \(one.given) \(one.family)"),
                    Put(.choice, "By post", question: "How shall we reach \(one.given)?", group: 903), Put(.choice, "By phone", question: "How shall we reach \(one.given)?", group: 903)]
        },
        { home, dice in
            let one = dice.one(of: [home.me] + home.others)
            return [Put(.text, dice.one(of: ["Passenger 1: \(one.family.capitals)/\(one.given.capitals) MX", "Dear Mx \(one.family),", "The \(one.family) household", "The \(one.family)s, party of 5", "Yours, \(one.given.initial).\(one.family.initial).", "No results for “\(one.given)”", "Lead guest: \(one.whole) (\(one.given.initial)\(one.family.initial))"]))]
        },
        { home, dice in
            guard let one = home.others.filter({ $0.place != nil }).randomElement(using: &dice), let place = one.place else { return [] }
            return [Put(.text, "\(one.given) lives in \(place.town), \(place.country.text == home.home.country.text ? Words(place.country.text) : "\(place.country)")"), Put(.text, "Saved address: \(one.whole), \(place.street), \(place.postcode) \(place.town)"), Put(.text, "3 results near \(place.town)")]
        },
    ]
}
