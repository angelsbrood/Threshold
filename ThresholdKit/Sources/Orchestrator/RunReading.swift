import Foundation
import Local

/// What the run's ask says about itself (milestone 9, C3 and B2): whether the person keeps the
/// pick, and how it says who it's with. The facts layer reads both from the ask alone, before the
/// run chooses its room, so the app's runs and the bench's read them in this one place.
struct RunReading: Sendable {
    let reading: AskReading
    let reader: String
    /// Its requests through the layer's wire: row 14 counts them with the route's and the draw's.
    let requests: Int
    let took: Duration

    static func run(ask: String, reader: any AskReader, wire: LocalWire?) async throws -> RunReading {
        let started = ContinuousClock.now
        let before = wire?.records.count ?? 0
        let reading = try await reader.read(ask)
        return RunReading(reading: reading, reader: reader.name, requests: (wire?.records.count ?? 0) - before, took: started.duration(to: .now))
    }

    /// The report's line: both answers and their scores, never the ask's words.
    var line: String {
        let with = switch reading.counterparty {
        case .name: "by a name"
        case .role: "only by what they are to the person"
        case .unsaid: "not at all"
        }
        return "the ask, read by \(reader): the person \(reading.keepsThePick ? "keeps" : "doesn't keep") the pick, p \(String(format: "%.2f", reading.pick)); it says who it's with \(with), "
            + String(format: "name %.2f, role %.2f, unsaid %.2f", reading.name, reading.role, reading.unsaid)
            + ", in \(took.brief), \(requests) request\(requests == 1 ? "" : "s") through the local wire"
    }
}
