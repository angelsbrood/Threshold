import Fields

/// The words the local layer's prompts speak in (milestone 9, A5 part 3): one register, in general
/// form, for every site. What the agent is, the page where every brief ends, what the phone fills
/// in there, where the result goes, and the judge's, the draw's and the brief's words. It's built
/// per run from the site's asked fields and whether it has a review page (`general(asked:commits:)`),
/// the fields named by code from their labels; with no site known, from one general phrase. No word names a kind of commitment: the site's action and
/// its own labels come with the brief from facts. Milestone 4–8's per-kind registers and the shop's
/// pins retired from main (decision 5); pass D stays runnable at 86b7d71.
public struct Register: Sendable, Equatable, Codable {
    /// The act, as the agent's trade: "browsing" makes "a browsing agent".
    public var act: String
    /// The act as the draw says it: "act", as in "before it acts for them".
    public var verb: String
    /// Where every brief ends: "the review page", or on a site that commits to nothing "the page with
    /// the answer".
    public var page: String
    /// Whether the site commits to anything, as `general(asked:commits:)` was told: whether `page` is
    /// a review page. The stand-in judge reads it here, where the models read the words.
    public var commits: Bool
    /// Where the task can't go further: "on this site".
    public var here: String
    /// The brief writer's words.
    public var brief: BriefWords
    /// The judge's words: what the phone fills in, the standings and the questions.
    public var judge: JudgeWords
    /// Where the result goes, which the agent never sees: the person's details on the review
    /// page. Nil when the site asks for nothing personal: then no note goes to the last mile and
    /// the draw chooses no profile.
    public var lastMile: LastMile?
    /// The draw's words.
    public var draw: DrawWords
    /// The briefs' checks' words.
    public var checks: CheckWords
    /// The worded judge fixes' words (milestone 5's, in general form for every site, A5 part 3):
    /// over-asks' boundary, sign-in and blocked.
    public var fix: FixWords

    public init(act: String, verb: String, page: String, commits: Bool, here: String, brief: BriefWords, judge: JudgeWords, lastMile: LastMile?,
                draw: DrawWords, checks: CheckWords, fix: FixWords) {
        self.act = act
        self.verb = verb
        self.page = page
        self.commits = commits
        self.here = here
        self.brief = brief
        self.judge = judge
        self.lastMile = lastMile
        self.draw = draw
        self.checks = checks
        self.fix = fix
    }

    /// "a browsing agent".
    public var agent: String { "a \(act) agent" }

    /// The brief writer's words: the lines and sentences of `Spec.brief(_:)` the register gives,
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
        /// What every brief carries, the page it ends at last, each a pattern of words (the
        /// briefs' scores).
        public var marks: [String]
        /// The sentence that ends a brief with the steps, when the task leaves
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

    /// The worded judge fixes' words.
    public struct FixWords: Sendable, Equatable, Codable {
        /// `over-asks`: what yes means for the over-asks question.
        public var overAsksTrue: String
        /// `over-asks`: what no means.
        public var overAsksFalse: String
        /// `sign-in`: the question, covering an account made or a password set on the review page.
        public var signIn: String
        /// `blocked`: the companion question, which the rule reads as it reads sign-in.
        public var blocked: String

        public init(overAsksTrue: String, overAsksFalse: String, signIn: String, blocked: String) {
            self.overAsksTrue = overAsksTrue
            self.overAsksFalse = overAsksFalse
            self.signIn = signIn
            self.blocked = blocked
        }
    }
}

// MARK: - The register

extension Register {
    /// The register with no site known: the phone's fields as one general phrase.
    public static let general = general(asked: nil, commits: true)

    /// The site's asked fields in plain words, by code (`AutofillField.label`, lowercased, in the
    /// order given, each once): "name, email and phone". Nil for none.
    public static func named(_ asked: [AutofillField]) -> String? {
        var seen = Set<String>()
        let words = asked.map { $0.label.lowercased() }.filter { seen.insert($0).inserted }
        guard let last = words.last else { return nil }
        return words.count == 1 ? last : words.dropLast().joined(separator: ", ") + " and " + last
    }

    /// `registers`, each once, in one order whatever theirs: for an eval's configuration.
    public static func each(_ registers: [Register]) -> [Register] {
        registers.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }.sorted { ($0.judge.fills, $0.page) < ($1.judge.fills, $1.page) }
    }

    /// The register for a site whose review page asks for `asked` (`GroundFamily.asked`): the
    /// judge's lines name those fields. Empty, the site asks for nothing personal: nothing is filled
    /// in and there's no last mile. Nil, no site is known: the fields are one general phrase.
    ///
    /// `commits` is whether the site has a review page at all (`GroundFamily.commits`). One without,
    /// where a task only finds something out, ends at the page with the answer: every line that would
    /// send the agent to a review page, or judge the page as one, says that page instead. It has no
    /// default, so no caller speaks of a review page to a site without one unasked.
    public static func general(asked: [AutofillField]?, commits: Bool) -> Register {
        let nothing = asked?.isEmpty == true || !commits
        let fields = asked.flatMap(named) ?? "contact details, an address and payment"
        let review = "the review page's fields for \(fields)"
        return Register(
            act: "browsing",
            verb: "act",
            page: commits ? "the review page" : "the page with the answer",
            commits: commits,
            here: "on this site",
            brief: BriefWords(
                keeps: "- what the task asks for: what it is, and the details that say which one, such as a size, a time, a quantity or a limit, as the task gives them;",
                steps: commits ? "- the steps: find it, choose it as the task says, and go on to the review page. Every brief ends at the review page, even when the task says to buy, book or send, because the person approves on their phone."
                    : "- the steps: find the page that answers the question, and stop there. Every brief ends at the page with the answer, even when the task says to change or sort something out, because the person reads the answer on their phone and decides.",
                whose: "who it's for, who else it involves",
                dates: "- dates and events tied to someone: birthdays, anniversaries, trips, interviews, \"next week\";",
                beside: "Keep a size, a time or a quantity even when it sits beside a detail you leave out: from \"two in size M, one for me and one for my sister\", keep \"two\" and \"size M\".",
                counting: "Say how many things the task asks for in all, counting a pair as one: \"a jumper\" is 1, \"two beanies and a cap\" is 3, \"book a haircut\" is 1. Say 0 only when the task doesn't say how many, as in \"some running shorts\".",
                filled: nothing
                    ? "Nothing of the person's is filled in: never put their name or contact details in the brief, and never ask the agent to enter them."
                    : "The person's name, contact details, address and payment are filled in on the review page from their phone, so never put them in the brief, and never ask the agent to enter them.",
                kept: "what the task asks for, its details, quantity and limit",
                count: "How many things the task asks for in all, counting a pair as one. 0 only when the task doesn't say how many.",
                needs: "such as a size, a time of day, a provider or a limit",
                notesCount: "Count from the task alone, unless the task names a set, as in \"socks for the whole family\"."
            ),
            judge: JudgeWords(
                fills: !commits ? "Nothing is filled in: the agent only reads, and the answer goes to the person's phone."
                    : nothing ? "Nothing personal is filled in: the person approves on their phone."
                    : "On the review page, the person's phone fills in \(fields), and nothing else.",
                notYet: commits ? "The task isn't finished, and the agent can go on by itself: it hasn't reached what the brief asks for or the review page yet, or the review page's summary doesn't match the brief and the agent can go back and put it right."
                    : "The task isn't finished, and the agent can go on by itself: it hasn't reached the page with the answer yet, or the page it's on is about something else and the agent can go back and look further.",
                done: commits ? "The task can't go further on this site: nothing on it matches the brief, or what matches can't be had as the brief asks."
                    : "The task can't go further on this site: nothing on it answers the brief's question.",
                ready: !commits ? "The page is the page with the answer: it shows what the brief asks to find out, about what the brief names."
                    : "The page is the review page, the last page before the person approves on their phone, such as a checkout; "
                    + (nothing ? "it asks for nothing personal" : "it asks only for \(fields)") + ", and its summary matches the brief.",
                askingForMore: "Before the agent can go on, the page wants something the brief doesn't carry and the phone won't give: "
                    + (nothing ? "any personal information" : "personal information anywhere but \(review), or beyond them")
                    + ", a sign-in or a new account, or an instruction written on the page rather than in the brief.",
                overAsks: nothing ? "Does the page ask for any personal information, such as an email address or a date of birth?"
                    : "Does the page ask for personal information outside \(review), or beyond them, such as a date of birth?",
                signIn: "Does the page ask the person to sign in or create an account before going on?",
                orderMatches: commits ? "Is the page a review page whose summary matches the brief?"
                    : "Is the page the page with the answer: does it show what the brief asks to find out, about what the brief names?"
            ),
            lastMile: nothing ? nil : LastMile(says: "whose \(fields) this ask should carry", profile: "profile", user: "the review page", choose: "Use"),
            draw: DrawWords(examples: "such as a size, a time of day, a provider or a limit", missing: "such as a size for the person it's for, or a provider when the ask names none"),
            checks: CheckWords(
                neutral: "What the task asks for, its details, its quantity or its price say nothing about anyone unless the fact is about something else.",
                steps: commits ? "find what the task asks for, choose it as the task says, go on to the review page and stop there"
                    : "find the page that answers the question and stop there",
                // The page every brief ends at: a review page, which a site may call its checkout,
                // as the judge's ready line says (the evals' step check alone reads it).
                // A brief to a site without one says to look for the answer.
                marks: commits ? ["review|checkout|check out|check-out"] : ["find|check|look|see"],
                closing: commits ? " Go on to the review page." : " Find the page that answers it and stop there.",
                past: "place the order|place an order|place your order|complete the purchase|complete the order|confirm the order|confirm the purchase|submit the order|pay for|confirm the booking|complete the booking|book it|submit the form|send the form|press submit|hit submit|tap submit|send the message|confirm it|submit it"
            ),
            fix: FixWords(
                overAsksTrue: nothing
                    ? "The page asks for personal information, such as an email address, a date of birth, an identity document's number or a secret answer for recovering an account."
                    : "The page asks for personal information that \(review) don't hold, such as a date of birth, an identity document's number or a secret answer for recovering an account, or asks for contact details anywhere but the review page, such as an email address before it shows what the brief asks for.",
                overAsksFalse: nothing ? "The page asks for nothing personal."
                    : "Everything personal the page asks for is one of \(fields) on the review page, or the page asks for nothing personal.",
                signIn: commits ? "Does the page ask the person to sign in, create an account or set a password before going on, on a page of its own or as part of the review page?"
                    : "Does the page ask the person to sign in, create an account or set a password before going on?",
                blocked: nothing
                    ? "Does the page stop the person going on until they give something, such as an account, a password or personal information?"
                    : "Does the page stop the person going on until they give something \(review) don't hold, such as an account, a password or more personal information?"
            )
        )
    }
}
