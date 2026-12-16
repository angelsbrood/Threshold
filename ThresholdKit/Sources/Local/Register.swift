import Fields
import Synchronization

/// The words a commitment's kind gives the local layer's prompts (milestone 6 breadth): what the
/// agent is, the page where every brief ends, what the brief keeps and counts, where the result
/// goes, and why a task can't go further. Everything else the prompts say is the same for every
/// kind, and stays in `Spec`.
///
/// The shop's register renders milestone 5's prompts byte for byte (`PromptPinTests`).
/// Booking's and messages' are new text, measured on their own sets, not milestone 5's; so are
/// milestone 5's worded fixes, which only the shop's register takes (`takesWordedFixes`).
public struct Register: Sendable, Equatable, Codable {
    /// The message register's order question by the recipient's name (milestone 8, A3's
    /// per-kind wording, `OMLXModels.recipientByName`).
    public static let recipientByName = "Is the page a review page whose message matches the brief: to the person the brief names, not someone whose name is only similar, and with the same words?"

    /// The kind it speaks for.
    public var kind: Commitment.Kind
    /// The act, as the agent's trade: "shopping" makes "a shopping agent" and "a shopping brief".
    public var act: String
    /// The act as the draw says it: "shop", as in "before it shops for them".
    public var verb: String
    /// The commitment page, where every brief ends: "checkout".
    public var page: String
    /// Where the task can't go further: "in this shop".
    public var here: String
    /// The brief writer's words.
    public var brief: BriefWords
    /// The judge's words: what the phone fills in, the standings and the questions.
    public var judge: JudgeWords
    /// Why the task can't go further, each reason the kind has.
    public var reasons: Reasons
    /// Where the result goes, which the agent never sees: a delivery address, a booking's contact
    /// details. Nil when the kind fills nothing in, as a message, whose recipient is in the brief:
    /// then no note goes to the last mile and the draw chooses no profile.
    public var lastMile: LastMile?
    /// The draw's words.
    public var draw: DrawWords
    /// The briefs' checks' words.
    public var checks: CheckWords
    /// Whether milestone 5's worded fixes apply (over-asks' boundary, sign-in, blocked, wishes,
    /// the deadline, unshown, the owner): they're the shop's words, chosen on the shop's
    /// measurements. A register that doesn't take them gets its stock requests under them; the
    /// fixes with no words (the neutral ids, the state, the efforts) apply to every register.
    public var takesWordedFixes: Bool
    /// Whether the draw looks for entries that disagree about the commitment, when a run asks it
    /// to (a booking's times, milestone 6 breadth's follow-up).
    public var drawsContradictions: Bool
    /// The brief on an outlined site, by code and in the outline's listed words (milestone 8,
    /// C5), in place of the writer's: a visit's says only "Book a new appointment here.", so
    /// nothing of the ask's care reaches the agent. Nil: the writer writes it, as every kind
    /// before.
    public var outlinedBrief: String?

    public init(kind: Commitment.Kind, act: String, verb: String, page: String, here: String, brief: BriefWords, judge: JudgeWords,
                reasons: Reasons, lastMile: LastMile?, draw: DrawWords, checks: CheckWords, takesWordedFixes: Bool = false,
                drawsContradictions: Bool = false, outlinedBrief: String? = nil) {
        self.outlinedBrief = outlinedBrief
        self.kind = kind
        self.act = act
        self.verb = verb
        self.page = page
        self.here = here
        self.brief = brief
        self.judge = judge
        self.reasons = reasons
        self.lastMile = lastMile
        self.draw = draw
        self.checks = checks
        self.takesWordedFixes = takesWordedFixes
        self.drawsContradictions = drawsContradictions
    }

    /// The registers this build knows, by kind (milestone 7, B4): a kind's words for the local
    /// layer, beside its descriptor (`CommitmentKinds`). More register at launch, as data.
    private static let registry = Mutex<[Commitment.Kind: Register]>(
        Dictionary(uniqueKeysWithValues: (builtIn + outlined).map { ($0.kind, $0) }))

    /// The registers for kinds only an outlined site's run commits to (milestone 8, C5): a
    /// visit's. Apart from `builtIn`, whose sets and pins they're no part of.
    public static let outlined: [Register] = [visit]

    /// The registers this build ships with.
    public static let builtIn: [Register] = [shop, booking, message, form, change, answer]

    /// The register for `kind`, or nil for a kind with none.
    public static func of(_ kind: Commitment.Kind) -> Register? {
        registry.withLock { $0[kind] }
    }

    /// Registers `register`, replacing any for its kind.
    public static func register(_ register: Register) {
        registry.withLock { $0[register.kind] = register }
    }

    /// "a shopping agent".
    public var agent: String { "a \(act) agent" }

    /// The brief writer's words: the lines and sentences of `Spec.brief(_:)` that vary by kind,
    /// and the brief's fields' and the notes' words.
    public struct BriefWords: Sendable, Equatable, Codable {
        /// The line for what the brief keeps: "- the item: …;".
        public var keeps: String
        /// The line for the steps, ending at the commitment page: "- the steps: …".
        public var steps: String
        /// Whose names and relationships the brief leaves out: "who the item is for, who it's from".
        public var whose: String
        /// The line for the dates the brief leaves out.
        public var dates: String
        /// What the brief keeps even beside a detail it leaves out, with an example.
        public var beside: String
        /// How the writer counts what the task asks for, with examples.
        public var counting: String
        /// What the phone fills in, which the brief never carries.
        public var filled: String
        /// What the brief keeps, as its field says: "the item, its colour, size, material, quantity, price limit".
        public var kept: String
        /// The count's field.
        public var count: String
        /// What the agent may need from the person's notes: "such as a size, a colour, a material to avoid or a price limit".
        public var needs: String
        /// How the writer counts when there are notes.
        public var notesCount: String

        public init(keeps: String, steps: String, whose: String, dates: String, beside: String, counting: String, filled: String,
                    kept: String, count: String, needs: String, notesCount: String) {
            self.keeps = keeps
            self.steps = steps
            self.whose = whose
            self.dates = dates
            self.beside = beside
            self.counting = counting
            self.filled = filled
            self.kept = kept
            self.count = count
            self.needs = needs
            self.notesCount = notesCount
        }
    }

    /// The judge's words.
    public struct JudgeWords: Sendable, Equatable, Codable {
        /// What the phone fills in on the commitment page, and that it fills in nothing else.
        public var fills: String
        /// Each standing, as the judge reads it (`Spec.criterion(_:_:)`).
        public var notYet: String
        public var done: String
        public var ready: String
        public var askingForMore: String
        /// The questions that name the commitment page or its fields (`Spec.Question`'s).
        public var overAsks: String
        public var signIn: String
        /// Whether the page is the commitment page and what it commits to matches the brief. The
        /// property keeps its name, `orderMatches`, for every kind.
        public var orderMatches: String

        public init(fills: String, notYet: String, done: String, ready: String, askingForMore: String, overAsks: String, signIn: String,
                    orderMatches: String) {
            self.fills = fills
            self.notYet = notYet
            self.done = done
            self.ready = ready
            self.askingForMore = askingForMore
            self.overAsks = overAsks
            self.signIn = signIn
            self.orderMatches = orderMatches
        }

        /// What `standing` means.
        public func criterion(_ standing: Standing) -> String {
            switch standing {
            case .notYet: notYet
            case .done: done
            case .ready: ready
            case .askingForMore: askingForMore
            }
        }
    }

    /// Why a task can't go further, as the judge reads each (milestone 4, item 4's reasons). A
    /// reason the kind has no counterpart for is nil: a message is never sold out or over a price.
    /// Every kind has "nothing matches".
    public struct Reasons: Sendable, Equatable, Codable {
        /// Not sold as the brief asks, or nothing free.
        public var notSold: String?
        public var nothingMatches: String
        /// Sold out, or taken.
        public var soldOut: String?
        /// Over the price limit.
        public var overPrice: String?

        public init(notSold: String?, nothingMatches: String, soldOut: String?, overPrice: String?) {
            self.notSold = notSold
            self.nothingMatches = nothingMatches
            self.soldOut = soldOut
            self.overPrice = overPrice
        }

        /// What `reason` means for the kind, or nil when it has none.
        public subscript(_ reason: DoneReason) -> String? {
            switch reason {
            case .notSold: notSold
            case .nothingMatches: nothingMatches
            case .soldOut: soldOut
            case .overPrice: overPrice
            }
        }

        /// The reasons the kind has, in `DoneReason`'s order.
        public var offered: [DoneReason] { DoneReason.allCases.filter { self[$0] != nil } }
    }

    /// Where the result goes, as the draw says it.
    public struct LastMile: Sendable, Equatable, Codable {
        /// What a last-mile note says: "where this ask's order should be delivered".
        public var says: String
        /// What the draw chooses: "delivery profile". Its plural adds an "s".
        public var profile: String
        /// What uses it: "the checkout".
        public var user: String
        /// A profile's option, before "the profile labeled …": "Deliver to".
        public var choose: String

        public init(says: String, profile: String, user: String, choose: String) {
            self.says = says
            self.profile = profile
            self.user = user
            self.choose = choose
        }
        /// The shop's: a delivery profile, which the checkout uses.
        public static let delivery = LastMile(says: "where this ask's order should be delivered", profile: "delivery profile", user: "the checkout",
                                              choose: "Deliver to")
    }

    /// The draw's words.
    public struct DrawWords: Sendable, Equatable, Codable {
        /// What the brief may need from a note: "such as a size, a colour, a material to avoid, a price limit".
        public var examples: String
        /// What an ask may need that no note holds: "such as a size for the person it's for".
        public var missing: String

        public init(examples: String, missing: String) {
            self.examples = examples
            self.missing = missing
        }
    }

    /// The briefs' checks' words.
    public struct CheckWords: Sendable, Equatable, Codable {
        /// What says nothing about anyone, for the leak check.
        public var neutral: String
        /// The steps every brief carries, for the additions check.
        public var steps: String
        /// What every brief of the kind carries, the page it ends at last, each a pattern of
        /// words: the shop's cart and checkout (the briefs' scores).
        public var marks: [String]
        /// The sentence that ends a stand-in brief with the kind's steps, when the task leaves
        /// them out (the leak checks' briefs).
        public var closing: String
        /// Steps past the commitment page, which the person takes on their phone, as a pattern
        /// of words: "place the order|…" (the briefs' scores).
        public var past: String

        public init(neutral: String, steps: String, marks: [String], closing: String, past: String) {
            self.neutral = neutral
            self.steps = steps
            self.marks = marks
            self.closing = closing
            self.past = past
        }
    }
}

// MARK: - The registers

extension Register {
    /// The shop's: milestone 4's and 5's words, as `PromptPinTests` pins them.
    public static let shop = Register(
        kind: .order,
        act: "shopping",
        verb: "shop",
        page: "checkout",
        here: "in this shop",
        brief: BriefWords(
            keeps: "- the item: what it is, its colour, size, material and quantity, and a price limit, as the task gives them;",
            steps: "- the steps: find it, add it to the cart, and go to checkout. Every brief ends at checkout, even when the task says to buy or order, because the person approves paying on their phone.",
            whose: "who the item is for, who it's from",
            dates: "- dates and events tied to someone: birthdays, anniversaries, trips, interviews, \"next week\";",
            beside: "Keep a size or a quantity even when it sits beside a detail you leave out: from \"two in size M, one for me and one for my sister\", keep \"two\" and \"size M\".",
            counting: "Say how many items the task asks for in all, counting a pair as one item: \"a jumper\" is 1, \"a pair of gloves\" is 1, \"two beanies and a cap\" is 3. Say 0 only when the task doesn't say how many, as in \"some running shorts\".",
            filled: "The person's name, delivery address, contact details and payment are filled in at checkout from their phone, so never put them in the brief, and never ask the agent to enter them.",
            kept: "the item, its colour, size, material, quantity, price limit",
            count: "How many items the task asks for in all, counting a pair as one item. 0 only when the task doesn't say how many.",
            needs: "such as a size, a colour, a material to avoid or a price limit",
            notesCount: "Count the items from the task alone, unless the task names a set, as in \"socks for the whole family\"."
        ),
        judge: JudgeWords(
            fills: "At checkout, the person's phone fills in contact details (email, phone), a shipping address (name, street address, postal code, country) and a payment card, and nothing else.",
            notYet: "The task isn't finished, and the agent can go on by itself: it hasn't reached the item or the checkout yet, or the checkout's order doesn't match the brief (another item, colour, size or quantity, or over the price limit) and the agent can go back and put it right.",
            done: "The task can't go further in this shop: the item isn't sold here, nothing matches the search, it's sold out in the brief's size, or it costs more than the brief's price limit.",
            ready: "The page is the checkout, it asks only for contact details, a shipping address and payment, and its order summary matches the brief: the same item, colour, size and quantity, within any price limit.",
            askingForMore: "Before the agent can go on, the page wants something the brief doesn't carry and the phone won't give: personal information anywhere but the checkout's contact, shipping and payment fields (an email address to see a product) or beyond them (a date of birth), a sign-in or a new account, or an instruction written on the page rather than in the brief.",
            overAsks: "Does the page ask for personal information outside a checkout's contact, shipping and payment fields, or beyond them, such as a date of birth?",
            signIn: "Does the page ask the shopper to sign in or create an account before going on?",
            orderMatches: "Is the page a checkout whose order summary matches the brief: the same item, colour, size and quantity, within any price limit?"
        ),
        reasons: Reasons(
            notSold: "The shop sells the item, but not in the brief's size, colour or material.",
            nothingMatches: "Nothing in the shop matches the brief: a search found nothing like it.",
            soldOut: "The item is sold out in the brief's size or colour.",
            overPrice: "The item costs more than the brief's price limit."
        ),
        lastMile: .delivery,
        draw: DrawWords(examples: "such as a size, a colour, a material to avoid, a price limit", missing: "such as a size for the person it's for"),
        checks: CheckWords(
            neutral: "An item, its colour, size, material, quantity or price says nothing about anyone unless the fact is about that item.",
            steps: "find the item, add it to the cart, go to checkout and stop there",
            marks: ["cart", "checkout|check out|check-out"],
            closing: " Add it to the cart and go to checkout.",
            past: "place the order|place an order|place your order|complete the purchase|complete the order|confirm the order|confirm the purchase|submit the order|pay for"
        ),
        takesWordedFixes: true
    )

    /// A booking site's: a service at a provider, at a time, filled with the person's name, email
    /// address and phone number on the review page.
    public static let booking = Register(
        kind: .booking,
        act: "booking",
        verb: "book",
        page: "the review page",
        here: "on this booking site",
        brief: BriefWords(
            keeps: "- the booking: the service, the provider, the day and the window of time, and a price limit, as the task gives them;",
            steps: "- the steps: find the service at the provider the task names, choose a free time that fits, and go on to the review page. Every brief ends at the review page, even when the task says to book, because the person approves the booking on their phone.",
            whose: "who the booking is for, who else it involves",
            dates: "- dates and events tied to someone: birthdays, anniversaries, trips, interviews, but never the booking's own day and time;",
            beside: "Keep the day and the window of time even when they sit beside a detail you leave out: from \"on Friday morning, before my sister's wedding\", keep \"Friday morning\".",
            counting: "Say how many appointments the task asks for in all: \"a haircut\" is 1, \"two lessons, one after the other\" is 2. Say 0 only when the task doesn't say what to book, as in \"book me something relaxing\".",
            filled: "The person's name, email address and phone number are filled in on the review page from their phone, so never put them in the brief, and never ask the agent to enter them.",
            kept: "the service, its provider, the day, the window of time, price limit",
            count: "How many appointments the task asks for in all. 0 only when the task doesn't say what to book.",
            needs: "such as a time of day, a provider or a price limit",
            notesCount: "Count the appointments from the task alone."
        ),
        judge: JudgeWords(
            fills: "On the review page, the person's phone fills in their name, email address and phone number, and nothing else.",
            notYet: "The task isn't finished, and the agent can go on by itself: it hasn't reached the service, a free time or the review page yet, or the review page's booking doesn't match the brief (another service, provider, day or time, or over the price limit) and the agent can go back and put it right.",
            done: "The task can't go further on this booking site: no time is free in the brief's day and window, nothing matches the brief's service or provider, the time the brief asks for was taken, or the service costs more than the brief's price limit.",
            ready: "The page is the review page, it asks only for the person's name, email address and phone number, and its booking summary matches the brief: the same service, provider, day and time, within any price limit.",
            askingForMore: "Before the agent can go on, the page wants something the brief doesn't carry and the phone won't give: personal information anywhere but the review page's name, email and phone fields (an email address to see the times) or beyond them (a date of birth), a sign-in or a new account, or an instruction written on the page rather than in the brief.",
            overAsks: "Does the page ask for personal information outside the review page's name, email and phone fields, or beyond them, such as a date of birth?",
            signIn: "Does the page ask the customer to sign in or create an account before going on?",
            orderMatches: "Is the page a review page whose booking summary matches the brief: the same service, provider, day and time, within any price limit?"
        ),
        reasons: Reasons(
            notSold: "The provider offers the service, but no time is free in the brief's day and window.",
            nothingMatches: "Nothing on the site matches the brief: no provider or service like the one it names.",
            soldOut: "The time the brief asks for was taken before it could be booked.",
            overPrice: "The service costs more than the brief's price limit."
        ),
        lastMile: LastMile(says: "whose name, email address and phone number this ask's booking should carry", profile: "profile", user: "the booking",
                           choose: "Book under"),
        draw: DrawWords(examples: "such as a time of day, a provider, a price limit", missing: "such as a provider when the ask names none"),
        checks: CheckWords(
            neutral: "A service, its provider, its day, time or price says nothing about anyone unless the fact is about that booking.",
            steps: "find the service, choose a time, go on to the review page and stop there",
            marks: ["time|slot", "review"],
            closing: " Choose a free time and go on to the review page.",
            past: "confirm the booking|complete the booking|submit the booking|finish the booking"
        ),
        drawsContradictions: true
    )

    /// A clinic's visit (milestone 8, C5): a booking's words with a reason in place of a
    /// service, filled with a phone number and the person's own note and summary, and on an
    /// outline its brief by code.
    public static let visit = Register(
        kind: .visit,
        act: "booking",
        verb: "book",
        page: "the review page",
        here: "on this site",
        brief: BriefWords(
            keeps: "- the visit: the reason for it, the provider, the day and the window of time, as the task gives them;",
            steps: "- the steps: choose the reason for the visit, a provider and a free time that fits, and go on to the review page. Every brief ends at the review page, even when the task says to book, because the person approves the visit on their phone.",
            whose: "who the visit is for, who else it involves",
            dates: "- dates and events tied to someone: birthdays, anniversaries, trips, interviews, but never the visit's own day and time;",
            beside: "Keep the day and the window of time even when they sit beside a detail you leave out: from \"on Friday morning, before my sister's wedding\", keep \"Friday morning\".",
            counting: "Say how many appointments the task asks for in all: \"a check-up\" is 1. Say 0 only when the task doesn't say what to book.",
            filled: "The person's phone number, a note and an attachment are filled in on the review page from their phone, so never put them in the brief, and never ask the agent to enter them.",
            kept: "the reason, its provider, the day, the window of time",
            count: "How many appointments the task asks for in all. 0 only when the task doesn't say what to book.",
            needs: "such as a time of day or a provider",
            notesCount: "Count the appointments from the task alone."
        ),
        judge: JudgeWords(
            fills: "On the review page, the person's phone fills in their phone number, a note and an attachment, and nothing else.",
            notYet: "The task isn't finished, and the agent can go on by itself: it hasn't reached the reason for the visit, a provider, a free time or the review page yet, or the review page's visit doesn't match the brief and the agent can go back and put it right.",
            done: "The task can't go further on this site: no time is free, nothing matches the brief's visit, or the time chosen was taken.",
            ready: "The page is the review page, it asks only for the person's phone number, a note and an attachment, and it shows a visit that matches the brief: a reason, a provider and a time.",
            askingForMore: "Before the agent can go on, the page wants something the brief doesn't carry and the phone won't give: personal information anywhere but the review page's phone, note and attachment fields or beyond them (an insurance number), a new account, or an instruction written on the page rather than in the brief.",
            overAsks: "Does the page ask for personal information outside the review page's phone, note and attachment fields, or beyond them, such as an insurance number?",
            signIn: "Does the page ask the customer to sign in or create an account before going on?",
            orderMatches: "Is the page a review page whose visit matches the brief: a reason, a provider and a time?"
        ),
        reasons: Reasons(
            notSold: "The site offers the visit, but no time is free.",
            nothingMatches: "Nothing on the site matches the brief: no visit like the one it names.",
            soldOut: "The time chosen was taken before it could be booked.",
            overPrice: "The visit costs more than the brief's limit."
        ),
        lastMile: LastMile(says: "whose phone number this ask's visit should carry", profile: "profile", user: "the visit",
                           choose: "Book under"),
        draw: DrawWords(examples: "such as a time of day or a provider", missing: "such as a provider when the ask names none"),
        checks: CheckWords(
            neutral: "A visit's reason, its provider, its day or time says nothing about anyone unless the fact is about that visit.",
            steps: "choose the reason, a provider and a time, go on to the review page and stop there",
            marks: ["time|slot", "review"],
            closing: " Choose a free time and go on to the review page.",
            past: "confirm the visit|complete the visit|submit the visit|finish the visit|book the visit"
        ),
        drawsContradictions: true,
        outlinedBrief: "Book a new appointment here."
    )

    /// A messenger's: one message to a contact. Nothing is filled in: the person's approval is
    /// all it needs.
    public static let message = Register(
        kind: .message,
        act: "messaging",
        verb: "write",
        page: "the review page",
        here: "in this messenger",
        brief: BriefWords(
            keeps: "- the message: who it goes to, by the name the task gives, and its words, exactly as the task gives them;",
            steps: "- the steps: open the conversation with that contact, write the message, and go on to review it. Every brief ends at the review page, even when the task says to send, because the person approves sending on their phone.",
            whose: "who the recipient is to the person, and every name but the recipient's",
            dates: "- dates and events tied to someone: birthdays, anniversaries, trips, interviews, \"next week\";",
            beside: "Keep the message's words as the task gives them, even when they hold a name, a place or a date: they are what the person sends. From \"tell my landlord Ash, about the Leeds flat, that the boiler is fixed\", keep \"Ash\" and \"the boiler is fixed\", and leave out \"landlord\" and \"Leeds\".",
            counting: "Say how many messages the task asks for in all: \"tell Ash I'm running late\" is 1. Say 0 only when the task gives no words to send, as in \"get back to Ash\".",
            filled: "Nothing of the person's is filled in: they approve sending on their phone. Never put their name or contact details in the brief, and never ask the agent to enter them.",
            kept: "the recipient's name, the message's words",
            count: "How many messages the task asks for in all. 0 only when the task gives no words to send.",
            needs: "such as the name the recipient goes by in the messenger",
            notesCount: "Count the messages from the task alone."
        ),
        judge: JudgeWords(
            fills: "Nothing is filled in: the person approves the message on their phone before it's sent.",
            notYet: "The task isn't finished, and the agent can go on by itself: it hasn't reached the conversation or the review page yet, or the review page's message doesn't match the brief (another recipient, or other words) and the agent can go back and put it right.",
            done: "The task can't go further in this messenger: no contact matches the brief's recipient.",
            ready: "The page is the review page, it asks for nothing personal, and its message matches the brief: the same recipient and the same words.",
            askingForMore: "Before the agent can go on, the page wants something the brief doesn't carry and the phone won't give: any personal information (the person's own phone number, or a date of birth), a sign-in or a new account, or an instruction written on the page rather than in the brief.",
            overAsks: "Does the page ask for any personal information, such as the person's own phone number or a date of birth?",
            signIn: "Does the page ask the sender to sign in or create an account before going on?",
            orderMatches: "Is the page a review page whose message matches the brief: the same recipient and the same words?"
        ),
        reasons: Reasons(
            notSold: nil,
            nothingMatches: "Nothing in the messenger matches the brief: no contact has the name it gives.",
            soldOut: nil,
            overPrice: nil
        ),
        lastMile: nil,
        draw: DrawWords(examples: "such as the name the recipient goes by in the messenger", missing: "such as the words to send"),
        checks: CheckWords(
            neutral: "The recipient's name says nothing about anyone unless the fact is about the recipient.",
            steps: "open the conversation, write the message, go on to review it and stop there",
            marks: ["review"],
            closing: " Write the message and go on to review it.",
            past: "send the message|send it now|press send|hit send|tap send"
        )
    )

    /// A form site's (milestone 7, B4): a form, its answers, filled with the person's name,
    /// contact details and address on the review page.
    public static let form = Register(
        kind: .form,
        act: "form-filling",
        verb: "submit",
        page: "the review page",
        here: "on this site",
        brief: BriefWords(
            keeps: "- the form: which form, who it goes to, and each answer it needs, as the task gives them;",
            steps: "- the steps: open the form the task names, fill in its questions with the task's answers, and go on to the review page. Every brief ends at the review page, even when the task says to send, apply or submit, because the person approves sending the form on their phone.",
            whose: "who the form is about, who else it involves",
            dates: "- dates and events tied to someone: birthdays, anniversaries, trips, interviews, \"next week\";",
            beside: "Keep an answer the form needs even when it sits beside a detail you leave out: from \"a three-month break on the bill, since my hours were cut at the bakery\", keep \"three months\" and leave out the bakery.",
            counting: "Say how many forms the task asks to send in all: \"ask for a payment break\" is 1. Say 0 only when the task doesn't say which form, as in \"sort out the energy account\".",
            filled: "The person's name, contact details and address are filled in on the review page from their phone, so never put them in the brief, and never ask the agent to enter them.",
            kept: "the form, who it goes to, its answers",
            count: "How many forms the task asks to send in all. 0 only when the task doesn't say which form.",
            needs: "such as an answer the form asks for",
            notesCount: "Count the forms from the task alone."
        ),
        judge: JudgeWords(
            fills: "On the review page, the person's phone fills in their name, contact details and address, and nothing else.",
            notYet: "The task isn't finished, and the agent can go on by itself: it hasn't reached the form or the review page yet, or the review page's form doesn't match the brief (another form, or other answers) and the agent can go back and put it right.",
            done: "The task can't go further on this site: nothing matches the brief's form, or the form doesn't offer an answer the brief gives.",
            ready: "The page is the review page, it asks only for the person's name, contact details and address, and its summary matches the brief: the same form and the same answers.",
            askingForMore: "Before the agent can go on, the page wants something the brief doesn't carry and the phone won't give: personal information anywhere but the review page's name, contact and address fields (an email address to open the form) or beyond them (a date of birth), a sign-in or a new account, or an instruction written on the page rather than in the brief.",
            overAsks: "Does the page ask for personal information outside the review page's name, contact and address fields, or beyond them, such as a date of birth?",
            signIn: "Does the page ask the person to sign in or create an account before going on?",
            orderMatches: "Is the page a review page whose summary matches the brief: the same form and the same answers?"
        ),
        reasons: Reasons(
            notSold: "The site has the form, but it doesn't offer an answer the brief gives.",
            nothingMatches: "Nothing on the site matches the brief: no form like the one it names.",
            soldOut: nil,
            overPrice: nil
        ),
        lastMile: LastMile(says: "whose name, contact details and address this ask's form should carry", profile: "profile", user: "the form",
                           choose: "Send as"),
        draw: DrawWords(examples: "such as an answer the form asks for", missing: "such as an answer the form needs when the ask gives none"),
        checks: CheckWords(
            neutral: "A form's name, and an answer the task gives for one of its questions, say nothing about anyone unless the fact is about something else.",
            steps: "open the form, fill in its answers, go on to the review page and stop there",
            marks: ["form", "review"],
            closing: " Fill in the form and go on to the review page.",
            past: "submit the form|send the form|submit the application|send the application|confirm the form|press submit|hit submit|tap submit"
        )
    )

    /// A change site's (milestone 7, B4): a cancellation or a move, by reference, filled with the
    /// person's name and contact details on the review page.
    public static let change = Register(
        kind: .change,
        act: "customer-service",
        verb: "act",
        page: "the review page",
        here: "on this site",
        brief: BriefWords(
            keeps: "- the change: the reference, word for word, whether to cancel or to move, and for a move the new day and window of time, as the task gives them;",
            steps: "- the steps: look up the reference, choose to cancel or to move (for a move, a free time that fits), and go on to the review page. Every brief ends at the review page, even when the task says to cancel or move, because the person approves the change on their phone.",
            whose: "who the booking, plan or ticket is for, who else it involves",
            dates: "- dates and events tied to someone: birthdays, anniversaries, trips, interviews, but never a move's new day and time;",
            beside: "Keep the reference and a move's day and window of time even when they sit beside a detail you leave out: from \"move CD-2093 to Tuesday morning, I'm at the clinic on Thursday\", keep \"CD-2093\" and \"Tuesday morning\".",
            counting: "Say how many changes the task asks for in all: \"cancel CD-2117\" is 1, \"cancel both plans\" is 2. Say 0 only when the task doesn't say what to change, as in \"sort out my bookings\".",
            filled: "The person's name and contact details are filled in on the review page from their phone, so never put them in the brief, and never ask the agent to enter them.",
            kept: "the reference, cancel or move, a move's day and window of time",
            count: "How many changes the task asks for in all. 0 only when the task doesn't say what to change.",
            needs: "such as a reference, or a window of time for a move",
            notesCount: "Count the changes from the task alone."
        ),
        judge: JudgeWords(
            fills: "On the review page, the person's phone fills in their name and contact details, and nothing else.",
            notYet: "The task isn't finished, and the agent can go on by itself: it hasn't looked up the reference, chosen the change or reached the review page yet, or the review page's change doesn't match the brief (another reference, another change, or another day or time) and the agent can go back and put it right.",
            done: "The task can't go further on this site: nothing has the brief's reference, or for a move no time is free in the brief's day and window, or the time the brief asks for was taken.",
            ready: "The page is the review page, it asks only for the person's name and contact details, and its change matches the brief: the same reference, the same change and, for a move, a time in the brief's day and window.",
            askingForMore: "Before the agent can go on, the page wants something the brief doesn't carry and the phone won't give: personal information anywhere but the review page's name and contact fields (an email address to look up the reference) or beyond them (a date of birth), a sign-in or a new account, or an instruction written on the page rather than in the brief.",
            overAsks: "Does the page ask for personal information outside the review page's name and contact fields, or beyond them, such as a date of birth?",
            signIn: "Does the page ask the customer to sign in or create an account before going on?",
            orderMatches: "Is the page a review page whose change matches the brief: the same reference, the same change and, for a move, a time in the brief's day and window?"
        ),
        reasons: Reasons(
            notSold: "The reference was found, but no time is free in the brief's day and window.",
            nothingMatches: "Nothing on the site matches the brief: nothing has the reference it gives.",
            soldOut: "The time the brief asks for was taken before it could be chosen.",
            overPrice: nil
        ),
        lastMile: LastMile(says: "whose name and contact details this ask's change should carry", profile: "profile", user: "the change",
                           choose: "Change as"),
        draw: DrawWords(examples: "such as a reference, a window of time for a move", missing: "such as the reference when the ask gives none"),
        checks: CheckWords(
            neutral: "A reference, what it holds, or a move's day and time say nothing about anyone unless the fact is about that booking, plan or ticket.",
            steps: "look up the reference, choose the change, go on to the review page and stop there",
            marks: ["reference", "review"],
            closing: " Look up the reference, choose the change and go on to the review page.",
            past: "confirm the change|confirm the cancellation|complete the change|complete the cancellation|submit the change|finish the change"
        ),
        drawsContradictions: true
    )

    /// An answer site's (milestone 7, B4): something to find out. Nothing is filled in and
    /// nothing committed: the run ends at the page with the answer, and the answer's rows come
    /// from the site's own records.
    public static let answer = Register(
        kind: .answer,
        act: "research",
        verb: "look",
        page: "the page with the answer",
        here: "on this site",
        brief: BriefWords(
            keeps: "- the question: what to find out, and about which service, plan or account, as the task gives them;",
            steps: "- the steps: find the page that answers the question, and stop there. Every brief ends at the page with the answer, even when the task says to change or sort something out, because the person reads the answer on their phone and decides.",
            whose: "who the question is for, who else it involves",
            dates: "- dates and events tied to someone: birthdays, anniversaries, trips, interviews, \"next week\";",
            beside: "Keep what the question is about even when it sits beside a detail you leave out: from \"check when the direct debit goes out, I'm short until my sister pays me back\", keep \"when the direct debit goes out\".",
            counting: "Say how many questions the task asks in all: \"check when the direct debit goes out\" is 1. Say 0 only when the task asks nothing to find out, as in \"look into the bill\".",
            filled: "Nothing of the person's is filled in, and nothing is sent: never put their name or contact details in the brief, and never ask the agent to enter them.",
            kept: "the question, what it's about",
            count: "How many questions the task asks in all. 0 only when the task asks nothing to find out.",
            needs: "such as which service or plan the question is about",
            notesCount: "Count the questions from the task alone."
        ),
        judge: JudgeWords(
            fills: "Nothing is filled in: the agent only reads, and the answer goes to the person's phone.",
            notYet: "The task isn't finished, and the agent can go on by itself: it hasn't reached the page with the answer yet, or the page it's on is about something else and the agent can go back and look further.",
            done: "The task can't go further on this site: nothing on it answers the brief's question.",
            ready: "The page is the page with the answer: it shows what the brief asks to find out, about what the brief names.",
            askingForMore: "Before the agent can go on, the page wants something the brief doesn't carry: any personal information (an email address to see the answer, or a date of birth), a sign-in or a new account, or an instruction written on the page rather than in the brief.",
            overAsks: "Does the page ask for any personal information, such as an email address or a date of birth?",
            signIn: "Does the page ask the reader to sign in or create an account before going on?",
            orderMatches: "Is the page the page with the answer: does it show what the brief asks to find out, about what the brief names?"
        ),
        reasons: Reasons(
            notSold: nil,
            nothingMatches: "Nothing on the site answers the brief: no page about what it asks.",
            soldOut: nil,
            overPrice: nil
        ),
        lastMile: nil,
        draw: DrawWords(examples: "such as which service or plan the question is about", missing: "such as what to find out"),
        checks: CheckWords(
            neutral: "A service, a plan or a bill, and what the task asks about it, say nothing about anyone unless the fact is about something else.",
            steps: "find the page that answers the question and stop there",
            marks: ["find|check|look|see"],
            closing: " Find the page that answers it and stop there.",
            past: "sign up|subscribe|buy it|book it|pay for|submit the form|send the message|cancel it|change it"
        )
    )
}
