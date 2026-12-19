import Fields
import Foundation
import Household
import Local
@testable import Orchestrator
import Synchronization
import Testing

/// A run's draw with entries that disagree about the time of day (milestone 6 breadth's
/// follow-up): asked about for a booking when the option is on, never for the shop, and with
/// it off, the draw milestone 5's pass D measures.
@MainActor
@Suite("The run's draw, with entries that disagree")
struct RunContradictionsTests {
    static let today = Date(timeIntervalSince1970: 1_796_644_800) // 2026-12-07, noon UTC
    nonisolated static func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "5EED0000-0000-4000-8000-1000000000%02d", n))! }
    static let ask = "Book me a haircut at Studio Fennick."

    /// The synthetic household with the phone's two entries that disagree.
    nonisolated static let household: HouseholdFile = {
        let synthetic = HouseholdFile.synthetic
        return HouseholdFile(defaultProfile: synthetic.defaultProfile, profiles: synthetic.profiles,
                             entries: synthetic.entries + SyntheticHousehold.times.map(Compartment.Entry.init))
    }()

    /// The size entry and both times to the brief, Home drawn.
    static var layer: LocalLayer {
        let entries = Dictionary(uniqueKeysWithValues: household.entries.map { entry in
            let there = [1, 20, 21].map(id).contains(entry.id)
            return (entry.id, [Destination.brief: there ? 0.8 : 0.1, .lastMile: 0.1, .stays: there ? 0.1 : 0.8])
        })
        let scores = DrawScores(entries: entries, profiles: [SyntheticHousehold.home: 0.9], ask: 0, conflict: 0, missing: 0)
        return .scripted(drawer: ScriptedDrawer(.words, fixtures: [ask: scores]))
    }

    func draw(fields: [AutofillField] = AutofillField.contact.sorted(), contradictions: Bool, answers: [String] = []) async throws -> (RunDraw, [DrawQuestion]) {
        let scripted = try ScriptedContext(household: Self.household, answers: answers.compactMap(ScriptedContext.Answer.init))
        let source = Recorded(scripted)
        let draw = try await RunDraw.run(try await RunContext.read(source), ask: Self.ask, layer: Self.layer, source: source, authorizer: Choosing(),
                                         register: .general(asked: fields, commits: true), fields: fields, today: Self.today, contradictions: contradictions)
        return (draw, source.asked)
    }

    @Test("On, the draw asks which to keep: the first kept goes to the writer, the other stays, and the card's footprint says so")
    func keepsOne() async throws {
        let (draw, asked) = try await draw(contradictions: true, answers: ["contradictions:first"])
        #expect(asked == [DrawQuestion(contradictions: [[Self.id(20), Self.id(21)]], fields: AutofillField.contact.sorted())])
        #expect(draw.notes == ["[size] My shirt and jumper size is M in most brands.", "[preference] I only book appointments in the morning."])
        #expect(draw.footprint.brief == [Self.id(1), Self.id(20)])
    }

    @Test("Keeping neither: both stay, and the writer gets neither")
    func keepsNeither() async throws {
        let (draw, _) = try await draw(contradictions: true, answers: ["contradictions:none"])
        #expect(draw.notes == ["[size] My shirt and jumper size is M in most brands."])
        #expect(draw.draw.destination(Self.id(20)) == .stays && draw.draw.destination(Self.id(21)) == .stays)
    }

    @Test("Unanswered, the run stops before the room")
    func unscripted() async throws {
        await #expect(throws: ContextError.unscripted) { _ = try await draw(contradictions: true) }
    }

    @Test("Off, nothing is asked and both go to the writer, as milestone 5 drew, whatever the site fills")
    func off() async throws {
        for fields in [AutofillField.contact.sorted(), [], [.name, .postalCode, .streetAddress]] {
            let (draw, asked) = try await draw(fields: fields, contradictions: false)
            #expect(asked.isEmpty)
            #expect(draw.notes == ["[size] My shirt and jumper size is M in most brands.", "[preference] I only book appointments in the morning.",
                                   "[circumstance] I can only get away from work at lunchtime."])
        }
    }

    @Test("On, any site's draw asks, naming the fields that site fills: no kind decides it now (milestone 9, A5 part 3)")
    func anySite() async throws {
        let fields: [AutofillField] = [.name, .postalCode, .streetAddress]
        let (_, asked) = try await draw(fields: fields, contradictions: true, answers: ["contradictions:first"])
        #expect(asked == [DrawQuestion(contradictions: [[Self.id(20), Self.id(21)]], fields: fields)])
    }
}

/// A context source that keeps the questions it was asked.
private final class Recorded: ContextSource {
    let scripted: ScriptedContext
    private let questions = Mutex<[DrawQuestion]>([])
    var asked: [DrawQuestion] { questions.withLock { $0 } }
    init(_ scripted: ScriptedContext) { self.scripted = scripted }
    func compartment() async throws -> Compartment { try await scripted.compartment() }
    func ask(_ question: DrawQuestion) async throws -> DrawAnswer {
        questions.withLock { $0.append(question) }
        return try await scripted.ask(question)
    }
    func show(_ line: DrawLine) async {}
}
