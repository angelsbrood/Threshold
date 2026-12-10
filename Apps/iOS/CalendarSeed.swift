#if DEBUG && targetEnvironment(simulator)
import EventKit
import Foundation
import Grants

/// `-ThresholdSeedCalendar` (milestone 6 grants, item 5): writes the synthetic household's Home
/// and Work calendars (`SyntheticCalendar`) into the Simulator's own calendar, from today, so a
/// grant runs through EventKit as on an iPhone. Events seeded before are replaced, by the
/// seed's own link on each. Birthdays and subscribed calendars can't be made by an app, so the
/// unit tests hold those. The harness allows full access first (`simctl privacy grant`); the
/// lines say what was written, never a title. It switches the two calendars on, as a person
/// who chose them (every calendar starts off). Simulator Debug builds only.
@MainActor
enum CalendarSeed {
    static let argument = "-ThresholdSeedCalendar"
    static let scheme = "threshold-seed"

    static func runIfAsked() {
        guard ProcessInfo.processInfo.arguments.contains(argument) else { return }
        let store = EKEventStore()
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            print("CALENDARSEED FAIL no full access: allow it with simctl privacy first")
            return
        }
        guard let source = store.sources.first(where: { $0.sourceType == .local }) else {
            print("CALENDARSEED FAIL no local source")
            return
        }
        var written = 0
        var removed = 0
        var seeded: [EKCalendar] = []
        let first = Calendar.current.startOfDay(for: Date())
        for synthetic in [SyntheticCalendar.home, SyntheticCalendar.work] {
            let calendar = store.calendars(for: .event).first { $0.title == synthetic.title && $0.source == source } ?? {
                let made = EKCalendar(for: .event, eventStore: store)
                made.title = synthetic.title
                made.source = source
                try? store.saveCalendar(made, commit: true)
                return made
            }()
            seeded.append(calendar)
            let span = store.predicateForEvents(withStart: first.addingTimeInterval(-30 * 86_400), end: first.addingTimeInterval(45 * 86_400), calendars: [calendar])
            for event in store.events(matching: span) where event.url?.scheme == scheme {
                try? store.remove(event, span: .thisEvent, commit: false)
                removed += 1
            }
            for (index, event) in SyntheticCalendar.events.enumerated() where event.calendar == synthetic.id {
                guard let interval = SyntheticCalendar.interval(of: event, from: first) else { continue }
                let made = EKEvent(eventStore: store)
                made.calendar = calendar
                made.title = event.title
                made.startDate = interval.start
                made.endDate = interval.end
                made.isAllDay = event.hours == nil
                made.availability = event.busy ? .busy : .free
                made.url = URL(string: "\(scheme)://\(index)")
                do {
                    try store.save(made, span: .thisEvent, commit: false)
                    written += 1
                } catch {
                    print("CALENDARSEED FAIL an event wasn't saved: \(error)")
                }
            }
        }
        do {
            try store.commit()
            for calendar in seeded {
                PhoneLink.shared.calendarChoices.set(SourceCalendar(id: calendar.calendarIdentifier, title: calendar.title, kind: .own), on: true)
            }
            print("CALENDARSEED passed: \(written) events written in 2 calendars, switched on, \(removed) seeded before removed")
        } catch {
            print("CALENDARSEED FAIL the calendar wasn't saved: \(error)")
        }
    }
}
#endif
