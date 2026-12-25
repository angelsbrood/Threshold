import Foundation

/// One line of the broker's log, on the phone only: the grant as it was asked, how it ended, and
/// what the broker did, by counts. Never a title, a calendar's name or an event; nor a site's times
/// (milestone 9), which with the answer would say when the person was busy: they're counted. The
/// card's detail words its line in What happened from it, by the grant's id.
public struct GrantRecord: Sendable, Equatable, Codable, Identifiable {
    /// What the broker did, counted as it did it.
    public struct Counts: Sendable, Equatable, Codable {
        /// Events in the window, in the calendars it looked at.
        public var events: Int
        /// The calendars it looked at: the person's allowed ones.
        public var calendars: Int
        /// The titles the judge read: the events' in the window, for finding one; none for free time.
        public var titlesRead: Int
        /// The events it matched: one or none.
        public var matched: Int
        /// The dates it gave the Mac.
        public var returned: Int
        /// The site's times it was asked about (milestone 9); nil for any other grant.
        public var times: Int?
        /// The journal's samples it read, by type (milestone 8, C4): nil for a calendar grant, and
        /// for a type the operation doesn't read.
        public var headaches: Int?
        public var nausea: Int?
        public var nights: Int?

        public init(events: Int = 0, calendars: Int = 0, titlesRead: Int = 0, matched: Int = 0, returned: Int = 0,
                    headaches: Int? = nil, nausea: Int? = nil, nights: Int? = nil) {
            self.events = events
            self.calendars = calendars
            self.titlesRead = titlesRead
            self.matched = matched
            self.returned = returned
            self.headaches = headaches
            self.nausea = nausea
            self.nights = nights
        }

        /// Nothing read: a grant declined, or one that couldn't run.
        public static let none = Counts()
    }

    public var grant: Grant
    /// When the answer went.
    public var answered: Date
    public var outcome: GrantOutcome.Kind
    /// Why it couldn't run, when it couldn't.
    public var unavailable: GrantUnavailable?
    public var counts: Counts

    public var id: UUID { grant.id }

    public init(grant: Grant, answered: Date, outcome: GrantOutcome, counts: Counts) {
        self.grant = grant.logged
        self.answered = answered
        self.outcome = outcome.kind
        if case .unavailable(let reason) = outcome { unavailable = reason } else { unavailable = nil }
        self.counts = counts
        if case .firstFree(let times) = grant.operation { self.counts.times = times.starts.count }
    }
}
