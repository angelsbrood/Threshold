import EventKit
import Foundation
import Grants

/// The broker's calendar on this iPhone (milestone 6 grants, item 3): EventKit, read through
/// `Slot` alone. A title, the dates and whether the event is busy cross; its notes, location,
/// attendees, links and calendar don't, because `Slot` has nowhere to put them.
///
/// iOS gives an app all of the calendar or none of it. The narrowing is Threshold's own: the
/// broker asks only for the calendars the person allows, in the grant's window.
final class EventKitSource: EventSource, @unchecked Sendable {
    private let store = EKEventStore()

    func access() async -> CalendarAccess {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .notDetermined: .notDetermined
        case .fullAccess: .full
        case .writeOnly: .writeOnly
        case .denied: .denied
        case .restricted: .restricted
        @unknown default: .denied
        }
    }

    /// Shows iOS's prompt, the first time: the usage string says what Threshold does with it.
    func requestAccess() async -> CalendarAccess {
        if EKEventStore.authorizationStatus(for: .event) == .notDetermined {
            _ = try? await store.requestFullAccessToEvents()
        }
        return await access()
    }

    func calendars() async -> [SourceCalendar] {
        guard await access().reads else { return [] }
        return store.calendars(for: .event)
            .map { SourceCalendar(id: $0.calendarIdentifier, title: $0.title, kind: Self.kind(of: $0)) }
            // The person's own first, then by name.
            .sorted { ($0.kind == .own ? 0 : 1, $0.title) < ($1.kind == .own ? 0 : 1, $1.title) }
    }

    func slots(in calendars: Set<String>, overlapping window: DateInterval) async throws -> [Slot] {
        let chosen = store.calendars(for: .event).filter { calendars.contains($0.calendarIdentifier) }
        guard !chosen.isEmpty else { return [] }
        let predicate = store.predicateForEvents(withStart: window.start, end: window.end, calendars: chosen)
        return store.events(matching: predicate).map { event in
            let start: Date = event.startDate
            let end: Date = max(start, event.endDate)
            // A repeating event's occurrences share an identifier: its start tells them apart.
            return Slot(id: "\(event.eventIdentifier ?? event.calendarItemIdentifier)@\(start.timeIntervalSinceReferenceDate)",
                        title: event.title ?? "", interval: DateInterval(start: start, end: end), busy: Self.busy(event))
        }
    }

    static func kind(of calendar: EKCalendar) -> SourceCalendar.Kind {
        switch calendar.type {
        case .birthday: .birthdays
        // Holidays are subscribed calendars too.
        case .subscription: .subscribed
        default: .own
        }
    }

    /// A timed event keeps the person busy unless it's marked free; an all-day one only if it's
    /// marked busy or away.
    static func busy(_ event: EKEvent) -> Bool {
        if event.isAllDay { return event.availability == .busy || event.availability == .unavailable }
        return event.availability != .free
    }
}
