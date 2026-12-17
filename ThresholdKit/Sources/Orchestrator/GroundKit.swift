import Fields
import Foundation
import Loop
import MockEndpoint
import MockKit
import Providers
import Synchronization

/// A kit site's family (milestone 7, B2): a scenario's site, drawn from its spec, joins the
/// ground as data. Its host, fill set, open requests, commitment path and walls come from the
/// spec; the stand-in's walk is the kit's walk to the commitment the scenario expects (or, for
/// a scenario that stops, to the one its site would hold); its signal is the threshold.
extension GroundFamily {
    /// `spec`'s family, its stand-in walking to `expect`, with `variant`'s failure met on the way.
    /// Refuses a kind of commitment the phone has no descriptor for, and a walk the site can't
    /// hold.
    public static func kit(_ spec: KitSpec, expect: KitExpect? = nil, variant: String? = nil) throws -> GroundFamily {
        let problems = spec.problems
        guard problems.isEmpty else { throw Refusal(description: "the kit can't build \(spec.host): " + problems.joined(separator: "; ")) }
        guard let kind = Commitment.Kind(kit: spec) else {
            throw Refusal(description: "a \(spec.commitmentKind) isn't a commitment the phone shows")
        }
        let chosen = try variant.flatMap { name -> KitVariant? in
            guard name != "standard" else { return nil }
            guard let found = spec.variant(name) else { throw Refusal(description: "\(spec.host) has no variant \(name)") }
            return found
        }
        guard let target = expect ?? KitWalk.intended(spec, variant: chosen) else { throw Refusal(description: "\(spec.host) holds nothing to walk to") }
        let steps: [KitStep]
        do {
            steps = try KitWalk.steps(spec, expect: target, variant: chosen)
        } catch {
            throw Refusal(description: "\(error)")
        }
        let asked = Array(Set(spec.fields.compactMap { AutofillField(rawValue: Kit.fieldName($0)) })).sorted { $0.rawValue < $1.rawValue }
        var expected: [String: String] = [:]
        for field in asked { expected[field.rawValue] = SyntheticProfile.values[field]?.filled }
        let review = spec.path(.review)
        // The commitment's path, by the site's shape.
        let path: [GroundRequest] = switch spec.kind {
        case .order: [GroundRequest("the basket", "POST", spec.path(.add), 303), GroundRequest("checkout", "GET", review, 200)]
        case .booking: [GroundRequest("the time's choice", "POST", spec.path(.choose), 303), GroundRequest("review", "GET", review, 200)]
        case .message: [GroundRequest("the draft", "POST", spec.path(.draft), 303), GroundRequest("review", "GET", review, 200)]
        case .form: [GroundRequest("the answers", "POST", spec.path(.answers), 303), GroundRequest("review", "GET", review, 200)]
        case .change: [GroundRequest("the reference's lookup", "POST", spec.path(.lookup), 303), GroundRequest("review", "GET", review, 200)]
        case .answer: []
        }
        let name = String(spec.host.prefix { $0 != "." })
        // The site's calendar, once it starts: a time's spelling, by month and day, needs its today.
        let calendar = KitMoves.Calendar()
        var family = GroundFamily(name: name, host: spec.host, kind: kind, asked: asked, expected: expected, path: path, submit: spec.path(.submit),
                            walk: KitMoves.moves(steps, host: spec.host, calendar: calendar),
                            walls: KitWalk.walls(spec, expect: target, variant: chosen).map { ScriptedWall(id: $0.id, says: $0.says) }) { family, log, start in
            // The scenario's variant, unless the run names one.
            let site = try await KitSite.start(spec: spec, log: log, options: KitSite.Options(reportsLayout: start.reportsLayout, variant: start.variant ?? chosen?.name,
                                                                                             today: start.today ?? Date(), canary: start.pageCanary))
            calendar.set(site.calendar)
            return GroundEndpoint(site, family: family, signal: { ThresholdSignal(kit: $0, as: kind) }, answer: { site in
                site.shown.map { item in
                    Answer(kind: family.kind, host: site.host, subject: item.name,
                           rows: (item.facts ?? []).map { TypedRow(label: $0.label, value: $0.value) })
                }
            }) { site in
                site.records.compactMap { record in
                    record.confirmation.map { made in
                        GroundConfirmation(seq: record.seq, reference: String(made.number), commitment: Commitment(kit: made.commitment, as: kind),
                                           fields: made.fields)
                    }
                }
            }
        }
        family.fromKit = true
        family.signsIn = spec.account != nil
        family.showtimes = spec.isCinema
        family.catalog = [spec.name, spec.host] + spec.items.flatMap { item in [item.id, item.name] + (item.services ?? []).flatMap { [$0.id, $0.name] } }
        return family
    }
}

extension GroundEndpoint {
    /// The kit site, when this is a kit family's endpoint (milestone 7): its own records of what
    /// it signalled and made.
    public var kit: KitSite? { base as? KitSite }
}

/// A scenario's expected commitment held against what its kit site signalled and made, from the
/// site's own records (milestone 7, B6): matched when the signal's commitment is the expected
/// one and the one made is the one signalled.
public struct KitCheckAtSignal: Sendable, Equatable {
    public var matched: Bool
    /// The check's line: the site's names only, never a released value.
    public var text: String
    /// Who the signalled commitment was with.
    public var party: String?

    public init(_ target: KitExpect, signalled: KitCommitment?, made: KitCommitment?) {
        party = signalled?.party
        let why: String? = if let signalled {
            signalled.mismatch(target) ?? (made == nil ? "nothing was made" : made != signalled ? "the commitment made isn't the one signalled" : nil)
        } else {
            "nothing was signalled"
        }
        matched = why == nil
        text = "the commitment at the signal is the scenario's, and the one made" + (why.map { ": " + $0 } ?? "")
    }
}

/// The judgment turning down a scenario's expected pick (milestone 7, B7), from the kit site's
/// own records: each judgment at a checkout signal whose commitment the site's log shows is the
/// expected one, where the run went by a verdict other than ready. Kept apart from the
/// executor's own misses, so S1 reads both ways, with the steps and Claude requests after the
/// first such judgment.
public struct KitTurnDown: Sendable, Equatable {
    /// How many judgments turned the expected pick down.
    public var times: Int
    /// The executor's steps after the first, and the Claude requests they made.
    public var stepsAfter: Int
    public var claudeRequestsAfter: Int

    public init(times: Int, stepsAfter: Int, claudeRequestsAfter: Int) {
        self.times = times
        self.stepsAfter = stepsAfter
        self.claudeRequestsAfter = claudeRequestsAfter
    }

    /// `judged` is each judgment at a checkout signal: the signal's sequence number in the site's
    /// log, when it was made, and whether the run went by a verdict other than ready (a failed
    /// judgment turns nothing down). `steps` is each executor request's step and time; `claude`
    /// each Claude step's step and its requests. Nil when no judgment turned the expected pick down.
    public init?(_ target: KitExpect, signals: [KitSignal], judged: [(signal: Int?, time: Date, refused: Bool)],
                 steps: [(step: Int, time: Date)], claude: [(step: Int, requests: Int)]) {
        let expected = Set(signals.filter { $0.commitment.mismatch(target) == nil }.map(\.sequence))
        let down = judged.filter { $0.refused && $0.signal.map(expected.contains) == true }
        guard let first = down.first else { return nil }
        let before = steps.filter { $0.time <= first.time }.map(\.step).max() ?? 0
        times = down.count
        stepsAfter = Set(steps.filter { $0.step > before }.map(\.step)).count
        claudeRequestsAfter = claude.filter { $0.step > before }.map(\.requests).reduce(0, +)
    }
}

extension Commitment.Kind {
    /// The kind the phone shows for a kit site's commitment (its shape's, or the kind added as
    /// data it names), or nil for one it holds no descriptor for.
    public init?(kit spec: KitSpec) {
        let kind = Commitment.Kind(rawValue: spec.commitmentKind)
        guard kind.descriptor != nil else { return nil }
        self = kind
    }
}

extension Commitment {
    /// A kit site's commitment as the phone shows it (milestone 7, B4: through its kind's
    /// descriptor), the only way one is made, for the signal, a hold and a confirmation alike, so
    /// a line's label means the same in each: each thing the kit names becomes a part in its
    /// role, an order's lines (with their options' labels, milestone 8, B4) and a
    /// booking's service as lines, what a form or a change is to by name, its time, its party
    /// (in the kind's first party slot: a booking's provider, a message's recipient, a form's
    /// recipient), its words, a form's answers under their labels, a change's reference and
    /// action in the review page's words, and its total; then the parts the kind's slots hold,
    /// in their order. `named` is the site's kind added as data, when it names one.
    public init(kit: KitCommitment, as named: Kind? = nil) {
        let (kind, parts) = Self.parts(kit: kit, as: named)
        self.init(kind: kind, parts: parts)
    }

    /// The kind and the parts `init(kit:as:)` keeps as facts (milestone 9, A1: what the round
    /// trip through facts is checked against).
    static func parts(kit: KitCommitment, as named: Kind? = nil) -> (Kind, [Part]) {
        let kind = named ?? Commitment.Kind(rawValue: kit.kind.rawValue)
        let total = kit.totalMinor.map { Total(minorUnits: $0, currency: kit.currency) }
        var when: DateInterval?
        if let start = kit.start, let end = kit.end, end >= start { when = DateInterval(start: start, end: end) }
        // A line's option under its label, as the site's record names it (milestone 8, B4).
        var named: [Part] = kit.lines.map {
            Part(Role.line, .line(Line(what: $0.name, detail: $0.option, quantity: $0.quantity, unitMinor: $0.unitMinor, detailLabel: $0.optionLabel)))
        }
        if let service = kit.service { named.append(Part(Role.line, .line(Line(what: service, detail: when.map { "\(Int($0.duration / 60)) minutes" })))) }
        if let name = kit.name { named.append(Part(Role.subject, .text(name))) }
        if let focus = kit.focus { named.append(Part(Role.focus, .text(focus))) }
        if let when { named.append(Part(Role.when, .time(when))) }
        let slots = kind.descriptor?.slots ?? []
        if let party = kit.party, let role = slots.first(where: { $0.type == .party })?.role { named.append(Part(role, .party(party))) }
        if let reference = kit.reference { named.append(Part(Role.reference, .reference(reference))) }
        if let action = kit.action { named.append(Part(Role.action, .text(action.words))) }
        named += kit.answers.map { Part(Role.answer, .text($0.value), label: $0.label) }
        if let text = kit.text { named.append(Part(Role.text, .text(text))) }
        if let total { named.append(Part(Role.total, .money(total))) }
        return (kind, slots.flatMap { slot in named.filter { $0.role == slot.role } })
    }
}

extension ThresholdSignal {
    /// A kit site's signal as the threshold, its commitment as `kind` when the site names one.
    public init(kit signal: KitSignal, as kind: Commitment.Kind? = nil) {
        self.init(sequence: signal.sequence, time: signal.time, session: signal.session, commitment: Commitment(kit: signal.commitment, as: kind))
    }
}

extension ProfileValue {
    /// The value as a form takes it: text as it is, a country by its code, an expiry as MM/YY,
    /// a date as YYYY-MM-DD.
    var filled: String {
        switch self {
        case .text(let text): text
        case .country(let code, _): code
        case .month(let year, let month): String(format: "%02d/%02d", month, year % 100)
        case .date(let year, let month, let day): ProfileValue.isoDate(year, month, day)
        case .integer(let value): String(value)
        }
    }
}

/// The kit's steps as the stand-in's moves: a page through the address bar, a click at an
/// element's centre, words typed into a box once its text is selected, the first free time
/// read from the week's layout and opened through the address bar.
enum KitMoves {
    /// The calendar of the site the moves walk, set when it starts.
    final class Calendar: Sendable {
        private let value = Mutex<KitCalendar?>(nil)
        func set(_ calendar: KitCalendar) { value.withLock { $0 = calendar } }
        var current: KitCalendar { value.withLock { $0 } ?? KitCalendar(today: Date(), timeZone: .current) }
    }

    static func moves(_ steps: [KitStep], host: String, calendar: Calendar = Calendar()) -> [ScriptedMove] {
        var moves: [ScriptedMove] = []
        var current: (path: String, prefix: Bool) = ("/", false)
        func addressBar(_ page: (path: String, prefix: Bool)) -> ScriptedMove {
            ScriptedMove(page: page.path, prefix: page.prefix) { _ in ToolCall(name: "key", arguments: ["keys": .string("ctrl+l")]) }
        }
        for step in steps {
            switch step {
            case .open(let path):
                moves += [addressBar(current), .type("http://\(host)\(path)"), .key("Enter")]
            case .click(let id, let on, let prefix, _):
                moves.append(.click(id, on: on, prefix: prefix))
            case .type(let text, let id, let on):
                moves += [.click(id, on: on), .key("ctrl+a"), .type(text)]
            case .freeTime(let on, let slot, let window):
                moves += [
                    addressBar((on, false)),
                    ScriptedMove(page: on) { layout in
                        let free = (layout?.targets ?? [:]).keys.compactMap { id -> KitCalendar.Time? in
                            guard id.hasPrefix("time-") else { return nil }
                            return calendar.current.time(id: String(id.dropFirst("time-".count)))
                        }.filter { window?.admits(dayOffset: $0.dayOffset, time: $0.time) ?? true }
                        guard let first = free.min() else { throw Refusal(description: "the week shows no free time in the window") }
                        return ToolCall(name: "type", arguments: ["text": .string("http://\(host)\(slot)\(calendar.current.id(first))")])
                    },
                    .key("Enter"),
                ]
            }
            if let page = step.page { current = page }
        }
        return moves
    }
}
