import Fields
import Foundation
import Local
import Loop
import MockEndpoint
import MockKit
import Providers
import Synchronization

/// A kit site's family (milestone 7, B2): a scenario's site, drawn from its spec, joins the
/// ground as data. Its host, fill set, open requests, commitment path and walls come from the
/// spec; the stand-in's walk is the kit's walk to the commitment holding the facts the scenario
/// expects (or, for a scenario that stops, to the one its site would hold); its signal is the
/// threshold. A new domain needs a site's file here, not code (milestone 9, A2).
extension KitSpec {
    /// The autofill fields its commitment page asks for, sorted as an `AuthorizationRequest`
    /// sorts them: its family's `asked`, whose groups are what the page may be filled with.
    public var autofillFields: [AutofillField] {
        Array(Set(fields.compactMap { AutofillField(rawValue: Kit.fieldName($0)) })).sorted { $0.rawValue < $1.rawValue }
    }

    /// Whether it commits to anything: whether it has a review page. Its family's `commits`.
    public var commits: Bool { review != nil }

    /// The local layer's words for it, as its family's (`GroundFamily.register`).
    public var register: Register { .general(asked: autofillFields, commits: commits) }
}

extension GroundFamily {
    /// `spec`'s family, its stand-in walking to the facts `expect` holds, with `variant`'s failure
    /// met on the way. Refuses a kind of commitment the phone has no descriptor for, and a walk
    /// the site can't hold.
    public static func kit(_ spec: KitSpec, expect: [KitExpected]? = nil, variant: String? = nil) throws -> GroundFamily {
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
        let target: KitTarget
        let steps: [KitStep]
        do {
            guard let found = try expect.map({ try spec.target($0) }) ?? KitWalk.intended(spec, variant: chosen) else {
                throw Refusal(description: "\(spec.host) holds nothing to walk to")
            }
            target = found
            steps = try KitWalk.steps(spec, target: target, variant: chosen)
        } catch let refusal as Refusal {
            throw refusal
        } catch {
            throw Refusal(description: "\(error)")
        }
        let asked = spec.autofillFields
        let review = spec.path(.review)
        // The commitment's path, by the parts the site lists: the last choice or entry before its
        // review, then the review.
        let last: GroundRequest? = if spec.has(.items) { GroundRequest("the basket", "POST", spec.path(.add), 303) }
            else if spec.has(.message) { GroundRequest("the draft", "POST", spec.path(.draft), 303) }
            else if spec.has(.questions) { GroundRequest("the answers", "POST", spec.path(.answers), 303) }
            else if !spec.actions.isEmpty { GroundRequest("the reference's lookup", "POST", spec.path(.lookup), 303) }
            else if spec.has(.times) { GroundRequest("the time's choice", "POST", spec.path(.choose), 303) }
            else { nil }
        let path: [GroundRequest] = spec.review == nil ? [] : [last].compactMap { $0 } + [GroundRequest(spec.has(.items) ? "checkout" : "review", "GET", review, 200)]
        let name = String(spec.host.prefix { $0 != "." })
        // The site's calendar, once it starts: a time's spelling, by month and day, needs its today.
        let calendar = KitMoves.Calendar()
        var family = GroundFamily(name: name, host: spec.host, kind: kind, asked: asked, expected: [:], path: path, submit: spec.path(.submit),
                            walk: KitMoves.moves(steps, host: spec.host, calendar: calendar),
                            walls: KitWalk.walls(spec, target: target, variant: chosen).map { ScriptedWall(id: $0.id, says: $0.says) }) { family, log, start in
            // The scenario's variant, unless the run names one.
            let site = try await KitSite.start(spec: spec, log: log, options: KitSite.Options(reportsLayout: start.reportsLayout, variant: start.variant ?? chosen?.name,
                                                                                             today: start.today ?? Date(), canary: start.pageCanary))
            calendar.set(site.calendar)
            return GroundEndpoint(site, family: family, signal: { ThresholdSignal(kit: $0, site: spec.name, as: kind) }, answer: { site in
                site.shown.map { item in
                    Answer(host: site.host, subject: item.name, facts: site.stated(item).map { Fact($0.label, .text($0.value), origin: .site) })
                }
            }) { site in
                site.records.compactMap { record in
                    record.confirmation.map { made in
                        GroundConfirmation(seq: record.seq, reference: String(made.number), commitment: Commitment(kind: kind, facts: made.facts),
                                           fields: made.fields)
                    }
                }
            }
        }
        family.fromKit = true
        family.commits = spec.commits
        family.made = Set((spec.review?.made?.things ?? []).compactMap { ReleaseContentKind(rawValue: $0.kind.rawValue) })
        family.replies = spec.items.contains { !($0.status ?? []).isEmpty }
        family.signsIn = spec.account != nil
        family.showtimes = spec.listsShowtimes
        family.catalog = [spec.name, spec.host] + spec.items.flatMap { item in [item.id, item.name] + (item.services ?? []).flatMap { [$0.id, $0.name] } }
        return family
    }
}

extension GroundEndpoint {
    /// The kit site, when this is a kit family's endpoint (milestone 7): its own records of what
    /// it signalled and made.
    public var kit: KitSite? { base as? KitSite }
}

/// A scenario's expected facts held against what its kit site signalled and made, from the
/// site's own records (milestone 7, B6; facts since milestone 9, A2): matched when the signal's
/// record holds the expected facts and the one made is the one signalled.
public struct KitCheckAtSignal: Sendable, Equatable {
    public var matched: Bool
    /// The check's line: the site's names only, never a released value.
    public var text: String
    /// Who the signalled commitment was with: its record's first party.
    public var party: String?

    public init(_ expected: [KitExpected], signalled: KitSignal?, made: KitConfirmation?) {
        party = signalled?.facts.lazy.compactMap { fact -> String? in if case .party(let name) = fact.value { name } else { nil } }.first
        let why: String? = if let signalled {
            KitExpected.mismatch(expected, held: signalled.facts)
                ?? (made == nil ? "nothing was made" : made?.facts != signalled.facts ? "the commitment made isn't the one signalled" : nil)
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
    public init?(_ target: [KitExpected], signals: [KitSignal], judged: [(signal: Int?, time: Date, refused: Bool)],
                 steps: [(step: Int, time: Date)], claude: [(step: Int, requests: Int)]) {
        let expected = KitRightPages.signals(target, in: signals)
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

extension ThresholdSignal {
    /// A kit site's signal as the threshold: its record's facts, read as `kind`'s parts until A5
    /// (milestone 9, A2: the site's spec makes them as the kind's parts would), with the site's
    /// name, `site` (its spec's), and the act that commits in its button's words, as the signal
    /// says it (none when the site has no button), so what shows the commitment names the site
    /// and its act rather than the host.
    public init(kit signal: KitSignal, site: String, as kind: Commitment.Kind) {
        var commitment = Commitment(kind: kind, facts: signal.facts)
        commitment.site = site
        commitment.action = signal.action.isEmpty ? nil : signal.action
        self.init(sequence: signal.sequence, time: signal.time, session: signal.session, commitment: commitment)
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
                        }.filter { window?.admits($0, on: calendar.current) ?? true }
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
