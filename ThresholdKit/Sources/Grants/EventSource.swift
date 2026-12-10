import Foundation

/// One event, as the broker sees it. **This type is the read limit:** nothing else crosses from
/// EventKit into the broker, so "reads titles and times" is a fact of the code, not a promise. No
/// notes, location, attendees, links or calendar name. `EventSourceTests` pins its shape.
public struct Slot: Sendable, Equatable, Hashable {
    /// The event's identifier on the iPhone, with its start for a repeating event's occurrence.
    public var id: String
    public var title: String
    public var interval: DateInterval
    /// True if the event keeps the person from other things: a timed event unless it's marked
    /// free, an all-day one only if it's marked busy.
    public var busy: Bool

    public init(id: String, title: String, interval: DateInterval, busy: Bool = true) {
        self.id = id
        self.title = title
        self.interval = interval
        self.busy = busy
    }
}

/// One of the iPhone's calendars: its identifier, its name for Settings and the grant sheet, and
/// its kind, which Settings names.
public struct SourceCalendar: Sendable, Equatable, Hashable, Identifiable, Codable {
    public enum Kind: String, Sendable, Codable, CaseIterable {
        /// On this iPhone, or synced through iCloud, CalDAV or Exchange: the person's own.
        case own
        /// Subscribed: holidays, a team's or a sports schedule.
        case subscribed
        /// Contacts' birthdays.
        case birthdays
    }

    public var id: String
    public var title: String
    public var kind: Kind

    public init(id: String, title: String, kind: Kind) {
        self.id = id
        self.title = title
        self.kind = kind
    }
}

/// What iOS lets Threshold do with the calendar: the system's layer of permission, under
/// Threshold's own grant.
public enum CalendarAccess: String, Sendable, Codable, CaseIterable {
    /// Not asked yet: the first Allow Once asks iOS.
    case notDetermined = "not-determined"
    /// Full access: the only kind that lets Threshold read events (iOS 17 and later).
    case full
    /// Add events only: no reading.
    case writeOnly = "write-only"
    case denied
    /// A profile or Screen Time doesn't allow it.
    case restricted

    /// True if Threshold may read events.
    public var reads: Bool { self == .full }
}

/// Where the broker reads events: EventKit in the iPhone app (`EventKitSource`), a scripted
/// calendar in tests, the fixture and the eval.
public protocol EventSource: Sendable {
    /// What iOS lets Threshold do.
    func access() async -> CalendarAccess
    /// Asks iOS for full access, if it hasn't been asked: the first Allow Once. Returns the access
    /// after.
    func requestAccess() async -> CalendarAccess
    /// The iPhone's calendars.
    func calendars() async -> [SourceCalendar]
    /// The events in `calendars` that overlap `window`. A source may return more than that; the
    /// broker filters by window and calendar itself, so the limit holds whatever the source does.
    func slots(in calendars: Set<String>, overlapping window: DateInterval) async throws -> [Slot]
}

/// The person's choice of calendars Threshold may use: a switch per calendar, in Settings and on
/// the grant sheet. Every calendar is off until the person switches it on (the person,
/// 2026-12-09: iOS gives every calendar or none, so a Full Access tapped by mistake reads nothing
/// until a calendar is chosen).
public struct CalendarChoices: Sendable, Equatable, Codable {
    /// The person's switches, by identifier. An entry that's false is off, as a missing one is:
    /// choices saved when own calendars started on kept their offs that way.
    public var overrides: [String: Bool]

    public init(overrides: [String: Bool] = [:]) {
        self.overrides = overrides
    }

    public func allows(_ calendar: SourceCalendar) -> Bool {
        overrides[calendar.id] ?? false
    }

    /// Switches `calendar` on or off.
    public mutating func set(_ calendar: SourceCalendar, on: Bool) {
        overrides[calendar.id] = on ? true : nil
    }

    /// The identifiers of the calendars in `calendars` the person allows.
    public func allowed(of calendars: [SourceCalendar]) -> Set<String> {
        Set(calendars.filter(allows).map(\.id))
    }
}

/// A calendar written down: the tests', the fixture's and the eval's. It returns every event it
/// holds in the calendars asked for, whatever the window, so the broker's own filter is what's
/// tested. It counts what it hands out.
public final class ScriptedEventSource: EventSource, @unchecked Sendable {
    private let lock = NSLock()
    private var _access: CalendarAccess
    private let afterRequest: CalendarAccess
    private let held: [SourceCalendar]
    private let events: [String: [Slot]]
    private var _asked: [Set<String>] = []
    private var _handedOut = 0
    private var _requests = 0

    /// `events` by calendar identifier. `access` is iOS's answer until asked; `afterRequest`,
    /// after the first Allow Once asks.
    public init(calendars: [SourceCalendar], events: [String: [Slot]], access: CalendarAccess = .full,
                afterRequest: CalendarAccess = .full) {
        held = calendars
        self.events = events
        _access = access
        self.afterRequest = afterRequest
    }

    /// The calendar sets the broker asked for, in order.
    public var asked: [Set<String>] { lock.withLock { _asked } }
    /// The events handed to the broker, counted.
    public var handedOut: Int { lock.withLock { _handedOut } }
    /// How many times iOS was asked.
    public var requests: Int { lock.withLock { _requests } }

    public func access() async -> CalendarAccess {
        lock.withLock { _access }
    }

    public func requestAccess() async -> CalendarAccess {
        lock.withLock {
            _requests += 1
            if _access == .notDetermined { _access = afterRequest }
            return _access
        }
    }

    public func calendars() async -> [SourceCalendar] {
        held
    }

    public func slots(in calendars: Set<String>, overlapping window: DateInterval) async throws -> [Slot] {
        lock.withLock {
            _asked.append(calendars)
            let slots = calendars.sorted().flatMap { events[$0] ?? [] }
            _handedOut += slots.count
            return slots
        }
    }
}
