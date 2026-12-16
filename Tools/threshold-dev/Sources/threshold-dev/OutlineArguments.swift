import ArgumentParser
import Orchestrator

// Milestone 8, C2: an outlined run's arguments.

extension OutlineOptions.List: ExpressibleByArgument {}

/// A switch spelled on or off.
enum OnOff: String, ExpressibleByArgument, CaseIterable {
    case on, off
}
