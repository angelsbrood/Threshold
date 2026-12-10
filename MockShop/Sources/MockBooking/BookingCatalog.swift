import Foundation

/// A service a provider offers: how long it takes and what it costs.
public struct BookingService: Sendable, Equatable {
    public let slug: String
    public let name: String
    public let minutes: Int
    public let priceCents: Int
}

/// A place that takes bookings, and its services. The names are made up.
public struct BookingProvider: Sendable, Equatable {
    public let slug: String
    public let name: String
    public let kind: String
    public let address: String
    public let services: [BookingService]

    public func service(_ slug: String) -> BookingService? {
        services.first { $0.slug == slug }
    }
}

/// One bookable time: a provider's service, starting at `start`.
public struct BookingSlot: Sendable, Hashable, Codable {
    public var provider: String
    public var service: String
    public var start: Date

    public init(provider: String, service: String, start: Date) {
        self.provider = provider
        self.service = service
        self.start = start
    }
}

public enum BookingCatalog {
    public static let providers: [BookingProvider] = [
        BookingProvider(slug: "studio-fennick", name: "Studio Fennick", kind: "Hair studio", address: "14 Larkspur Row", services: [
            BookingService(slug: "haircut", name: "Haircut", minutes: 30, priceCents: 4000),
            BookingService(slug: "beard-trim", name: "Beard trim", minutes: 15, priceCents: 2000),
            BookingService(slug: "colour", name: "Colour", minutes: 90, priceCents: 12000),
        ]),
        BookingProvider(slug: "marlow-physio", name: "Marlow Physio", kind: "Physiotherapy", address: "3 Tidewell Lane", services: [
            BookingService(slug: "assessment", name: "First assessment", minutes: 45, priceCents: 8500),
            BookingService(slug: "follow-up", name: "Follow-up", minutes: 30, priceCents: 6000),
        ]),
        BookingProvider(slug: "quillon-dental", name: "Quillon Dental", kind: "Dentist", address: "88 Orrery Street", services: [
            BookingService(slug: "check-up", name: "Check-up", minutes: 30, priceCents: 7500),
            BookingService(slug: "cleaning", name: "Cleaning", minutes: 45, priceCents: 9500),
        ]),
    ]

    public static func provider(_ slug: String) -> BookingProvider? {
        providers.first { $0.slug == slug }
    }

    /// Opening hours, every day but Sunday.
    static let opens = 9, closes = 17
    /// Slots start on the half hour.
    static let step = 30
}

/// The endpoint's calendar: the days it offers, in its own time zone, starting the day after
/// `today`.
struct BookingCalendar: Sendable {
    let today: Date
    let calendar: Calendar

    init(today: Date, timeZone: TimeZone) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.locale = Locale(identifier: "en_US_POSIX")
        self.calendar = calendar
        self.today = today
    }

    /// The seven days after today, each at midnight.
    var week: [Date] {
        let start = calendar.startOfDay(for: today)
        return (1...7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    func isOpen(_ day: Date) -> Bool {
        calendar.component(.weekday, from: day) != 1
    }

    /// The starts of `service`'s slots on `day`: every half hour from opening, while the service
    /// ends by closing time.
    func starts(on day: Date, for service: BookingService) -> [Date] {
        guard isOpen(day) else { return [] }
        var starts: [Date] = []
        var minute = BookingCatalog.opens * 60
        while minute + service.minutes <= BookingCatalog.closes * 60 {
            if let start = calendar.date(byAdding: .minute, value: minute, to: day) { starts.append(start) }
            minute += BookingCatalog.step
        }
        return starts
    }

    /// Every slot of `service` at `provider` this week.
    func slots(_ provider: BookingProvider, _ service: BookingService) -> [BookingSlot] {
        week.flatMap { day in starts(on: day, for: service).map { BookingSlot(provider: provider.slug, service: service.slug, start: $0) } }
    }

    /// A slot's start as the site writes it in a path: `dec10-0930`, in the endpoint's zone.
    /// The week is seven days, so the month and day name one. Never seven digits in a row, so
    /// it can't look like a phone number to a log rule.
    func id(_ start: Date) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: start)
        return dayID(start) + String(format: "-%02d%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    /// The start a path's id names, if it's this week's.
    func start(_ id: String) -> Date? {
        guard let day = week.first(where: { id.hasPrefix(dayID($0) + "-") }) else { return nil }
        let clock = id.dropFirst(dayID(day).count + 1)
        guard clock.count == 4, clock.allSatisfy(\.isASCII), let value = Int(clock), value / 100 < 24, value % 100 < 60,
              let start = calendar.date(byAdding: .minute, value: value / 100 * 60 + value % 100, to: day), self.id(start) == id else { return nil }
        return start
    }

    /// "dec10".
    private func dayID(_ day: Date) -> String {
        format(day, "MMMd").lowercased()
    }

    /// "Thursday, December 10", in the endpoint's zone.
    func dayName(_ day: Date) -> String {
        format(day, "EEEE, MMMM d")
    }

    /// "9:00 AM".
    func time(_ date: Date) -> String {
        format(date, "h:mm a")
    }

    /// "Thursday, December 10, 9:00 AM – 9:30 AM".
    func span(_ start: Date, minutes: Int) -> String {
        let end = start.addingTimeInterval(TimeInterval(minutes * 60))
        return "\(dayName(start)), \(time(start)) – \(time(end))"
    }

    private func format(_ date: Date, _ pattern: String) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }

    /// Whether a slot is booked already when the week opens: about one in four, the same ones
    /// every time (FNV-1a over the slot's provider, service and id).
    func bookedAlready(_ slot: BookingSlot) -> Bool {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in "\(slot.provider)/\(slot.service)/\(id(slot.start))".utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x0100_0000_01b3
        }
        return hash % 4 == 0
    }
}

/// One of a service's times in a week, as a frame set names it (milestone 6 breadth, item 5):
/// its id, its day and clock as the pages write them, and whether the site as it is offers it.
public struct BookingTime: Sendable, Equatable {
    /// "dec10-0930".
    public let id: String
    /// "Thursday, December 10".
    public let day: String
    /// "9:30 AM".
    public let clock: String
    /// "09:30": the same time on a 24-hour clock, to compare with a window's ends.
    public let start: String
    /// Not booked already when the week opens.
    public let free: Bool
}

extension Booking {
    /// `service`'s times at `provider` in the week after `today`, in `timeZone`, as the site
    /// as it is (`.standard`) lists them on the week's page; none for an unknown slug.
    public static func times(provider: String, service: String, today: Date, timeZone: TimeZone) -> [BookingTime] {
        guard let provider = BookingCatalog.provider(provider), let service = provider.service(service) else { return [] }
        let calendar = BookingCalendar(today: today, timeZone: timeZone)
        return calendar.slots(provider, service).map { slot in
            let id = calendar.id(slot.start), digits = id.suffix(4)
            return BookingTime(id: id, day: calendar.dayName(slot.start), clock: calendar.time(slot.start),
                               start: "\(digits.prefix(2)):\(digits.suffix(2))", free: !calendar.bookedAlready(slot))
        }
    }
}
