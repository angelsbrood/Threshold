import Foundation

/// A broker on the iPhone (milestone 8, C4): runs a grant for its source and gives back a typed
/// outcome, logging what it read by counts. `CalendarBroker` for the calendars (milestone 6,
/// unchanged), `HealthBroker` for the headache journal.
public protocol GrantBroker: Sendable {
    /// Why the phone won't run `grant` at all, or nil.
    func refusal(of grant: Grant) async -> GrantUnavailable?
    /// Runs `grant` and logs it; `progress` hears each step.
    func run(_ grant: Grant, progress: @Sendable (GrantBrokerStep) -> Void) async -> GrantOutcome
}

/// Where a broker's run is, for the sheet.
public enum GrantBrokerStep: Sendable, Equatable {
    /// iOS shows its own prompt for access: the first use.
    case askingIOS
    /// Reading, and judging where the operation judges.
    case looking
}
