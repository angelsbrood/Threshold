import Grants
import SwiftUI
import UIKit

/// Settings' Sources (milestone 6 grants, item 5; DESIGN-Moments 7): Calendar, with what iOS
/// allows, and the calendars Threshold may use, a toggle each. iOS gives an app every calendar or
/// none; the toggles are Threshold's own narrowing, the same as the grant sheet's. Every calendar
/// is off until the person turns it on (2026-12-09). Then the headache journal: the standing
/// Health grant, given here once and stopped here (milestone 8, C4).
struct SourcesSection: View {
    @Environment(PhoneLink.self) private var link
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @State private var access: CalendarAccess?
    @State private var calendars: [SourceCalendar] = []
    @State private var givingHealth = false
    @State private var stoppingHealth = false

    var body: some View {
        Section {
            LabeledContent {
                Text(status)
            } label: {
                Label(String(localized: "Calendar", comment: "Settings, Sources: the calendar as a source Threshold can ask."), systemImage: "calendar")
            }
            .accessibilityIdentifier("sources.calendar")
            if access == .denied || access == .writeOnly, let settings = URL(string: UIApplication.openSettingsURLString) {
                Button(String(localized: "Allow Full Access in Settings", comment: "Settings, Sources: opens iOS's Settings when Threshold can't read the calendar."), systemImage: "gear") {
                    openURL(settings)
                }
            }
        } header: {
            Text("Sources", comment: "Settings: the header over the iPhone's sources a task may ask, such as the calendar.")
        } footer: {
            Text(footer)
        }
        // Read again on coming back from Settings, where iOS's access may have changed.
        .task(id: phase) {
            guard phase == .active else { return }
            await load()
        }
        if access?.reads == true {
            Section {
                ForEach(calendars) { CalendarToggle(calendar: $0, identifier: "sources.toggle") }
            } header: {
                CalendarToggle.header
            } footer: {
                Text("Each calendar is off until you turn it on. A task's calendar request shows the same switches.", comment: "Under the calendars Threshold may use, in Settings.")
            }
        }
        health
    }

    /// The standing Health grant: its state, and the way to give or stop it.
    private var health: some View {
        Section {
            LabeledContent {
                Text(healthStatus)
            } label: {
                Label(String(localized: "Headache journal", comment: "Settings, Sources: the headache journal in Health as a source Threshold can use."), systemImage: "heart.text.square")
            }
            .accessibilityIdentifier("sources.health")
            // Each presentation on the button that opens it, on screen when it's tapped: one on a
            // Form's Section didn't present, nor did one on a row scrolled off a lazy form, as
            // the status row is at the largest text sizes (2026-12-15).
            if link.healthGrant?.isOn == true {
                Button(String(localized: "Stop Using", comment: "Settings, Sources: stops the standing Health grant."), role: .destructive) {
                    stoppingHealth = true
                }
                .accessibilityIdentifier("sources.health.stop")
                .confirmationDialog(Text("Stop using your headache journal?", comment: "Settings, Sources: the confirmation before stopping the standing Health grant."),
                                    isPresented: $stoppingHealth, titleVisibility: .visible) {
                    Button(String(localized: "Stop Using", comment: "Settings, Sources: stops the standing Health grant."), role: .destructive) {
                        Task { await link.stopHealthGrant() }
                    }
                    .accessibilityIdentifier("sources.health.confirmStop")
                } message: {
                    Text("Threshold won't read it again until you turn it back on here. Tasks that used it keep their cards.",
                         comment: "Settings, Sources: what stopping the standing Health grant does.")
                }
            } else {
                Button(String(localized: "Use for Care…", comment: "Settings, Sources: opens the standing Health grant's sheet."), systemImage: "plus.circle") {
                    givingHealth = true
                }
                .accessibilityIdentifier("sources.health.use")
                .sheet(isPresented: $givingHealth) { HealthGrantSheet() }
            }
        } footer: {
            Text("Threshold reads only the journal it keeps in Health, from the last 90 days, each time a task needs it. Your Mac gets at most a range of hours to avoid.",
                 comment: "Settings, Sources: under the headache journal.")
        }
        .task { await link.loadHealthGrant() }
    }

    private var healthStatus: LocalizedStringResource {
        guard let grant = link.healthGrant else {
            return LocalizedStringResource("Off", comment: "Settings, Sources: the standing Health grant was never given, or is stopped.")
        }
        guard grant.isOn else { return LocalizedStringResource("Off", comment: "Settings, Sources: the standing Health grant was never given, or is stopped.") }
        return LocalizedStringResource("On since \(grant.given.formatted(.dateTime.day().month(.wide)))",
                                       comment: "Settings, Sources: the standing Health grant is on. The variable is the day it was given, such as \"15 December\".")
    }

    private func load() async {
        let access = await link.calendarSource.access()
        self.access = access
        calendars = access.reads ? await link.calendarSource.calendars() : []
    }

    private var status: LocalizedStringResource {
        switch access {
        case nil: LocalizedStringResource("Checking…", comment: "Settings, Sources: iOS's calendar access, before it's read.")
        case .notDetermined?: LocalizedStringResource("Not asked yet", comment: "Settings, Sources: iOS hasn't asked about calendar access.")
        case .full?: LocalizedStringResource("Full access", comment: "Settings, Sources: iOS lets Threshold read the calendar.")
        case .writeOnly?: LocalizedStringResource("Add events only", comment: "Settings, Sources: iOS lets Threshold add events, not read them.")
        case .denied?: LocalizedStringResource("Not allowed", comment: "Settings, Sources: calendar access is off in iOS Settings.")
        case .restricted?: LocalizedStringResource("Restricted", comment: "Settings, Sources: a profile or Screen Time doesn't allow calendar access.")
        }
    }

    private var footer: LocalizedStringResource {
        switch access {
        case .notDetermined?:
            LocalizedStringResource("When a task needs a date, Threshold asks you first, each time. iOS asks once, the first time you allow it.",
                                    comment: "Settings, Sources' footer, before iOS has asked.")
        default:
            LocalizedStringResource("When a task needs a date, Threshold asks you first, each time. iOS lets an app read every calendar or none; Threshold looks only at the calendars below, in the task's dates.",
                                    comment: "Settings, Sources' footer.")
        }
    }
}

/// One calendar's switch: in Settings > Sources and on the grant sheet, the same choice
/// (`PhoneLink.calendarChoices`). Off until the person turns it on.
struct CalendarToggle: View {
    @Environment(PhoneLink.self) private var link
    let calendar: SourceCalendar
    let identifier: String

    /// The header over the switches, in both places.
    static var header: Text {
        Text("Calendars Threshold may use", comment: "The header over a switch for each calendar, in Settings and on the grant sheet.")
    }

    var body: some View {
        Toggle(isOn: Binding {
            link.calendarChoices.allows(calendar)
        } set: { on in
            link.calendarChoices.set(calendar, on: on)
        }) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: calendar.title)
                if let kind {
                    Text(kind)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityIdentifier(identifier)
    }

    private var kind: LocalizedStringResource? {
        switch calendar.kind {
        case .own: nil
        case .birthdays: LocalizedStringResource("Birthdays from Contacts", comment: "The Birthdays calendar's kind, under its switch in Settings and on the grant sheet.")
        case .subscribed: LocalizedStringResource("Subscribed", comment: "A subscribed calendar's kind, such as holidays, under its switch in Settings and on the grant sheet.")
        }
    }
}
