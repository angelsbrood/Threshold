import Facts
import Foundation
import Handoff
import Household
import Local
import MockKit

// Milestone 9, the mask (the planner, 2026-12-25): what a run would send its agent, without the run. It's how a
// brief is asked whether it depends on a note: written with the note, with another in its place and with none, it
// should be the same brief (`local eval swap`).

extension Orchestrator {
    /// What a run's agent would be sent first, or why it would be sent nothing. Values, for a pass's own record.
    public struct Sent: Sendable, Equatable, Codable {
        /// The brief as the agent would get it; empty when nothing would go.
        public var text = ""
        /// Why nothing would: the person's stop, a branch left open, or the check's refusal.
        public var stop: String?
        /// What the person was asked before it: the draw's questions by kind, then the site's own by label.
        public var asked: [String] = []
        /// The brief's lines that are there by the person's tap, whole.
        public var tapped: [String] = []
        /// Whether the agent works from an outline of the site, where Threshold's own hand marks and fills.
        public var outlined = false
        /// By label, the facts a note alone says that the site needs: in a line of the brief; and at home, for
        /// Threshold's own hand on an outlined page.
        public var told: [String] = []
        public var byHand: [String] = []
        /// By label, what a writer wrote and code could neither find in its source nor type: the run can't be approved.
        public var lost: [String] = []
        public init() {}
    }

    /// The steps of `run` before its room, in its order and by its own code: the ask read, the outline chosen, the
    /// draw, what the ask depends on, and the brief with the person's answers. No room, no site, no agent, and
    /// nothing released: `authorizer` is only told the profile, as a run's is. A calendar's or Health's grant isn't
    /// asked for, and `options` must name the site. `memory` answers a request to the brief's writer it has seen before.
    public static func sent(_ options: Options, authorizer: any Authorizer, memory: WriterMemory? = nil) async throws -> Sent {
        let family = try options.ground.family(options.family)
        try FileManager.default.createDirectory(at: options.out, withIntermediateDirectories: true)
        guard options.routing == nil, let layer = try options.local?.layer(log: options.out.appending(path: "local.jsonl"), draw: options.draw, register: family.register,
                                                                          site: drawSite(options, host: family.host), facts: options.facts, adding: options.factsFixes)
        else { throw Refusal(description: "what a run would send is read with the local layer, on a site that's given") }
        defer { layer.close() }
        return try await sent(options, family: family, layer: memory.map(layer.remembering) ?? layer, authorizer: authorizer)
    }

    static func sent(_ options: Options, family: GroundFamily, layer opened: LocalLayer, authorizer: any Authorizer) async throws -> Sent {
        guard let source = options.context, let facts = opened.facts else { throw Refusal(description: "what a run would send is read with the facts layer, on a household") }
        let today = options.today ?? Date(), spec = siteSpec(options, family), register = family.register
        var sent = Sent()
        let reading = family.commits ? try await RunReading.run(ask: options.task, reader: facts.asks, wire: opened.wire).reading : nil
        sent.outlined = options.outline != nil || family.signsIn || family.listsAdvisories || reading?.keepsThePick == true
            || (family.commits && RunFreeTime.need(in: options.task, on: family.site) != nil)
        let layer = opened.forSite(isOutlined: sent.outlined), brief = layer.fixes.brief
        let byCode = sent.outlined && (!family.made.isEmpty || family.listsAdvisories) ? RunBrief.outlined : nil
        let written: RunBrief
        do {
            let draw = try await RunDraw.run(try await RunContext.read(source), ask: options.task, layer: layer, source: source, authorizer: authorizer, register: register,
                                             today: today, contradictions: options.contradictions,
                                             choices: brief.isSuperset(of: [.homeNotes, .askPrivate]) && register.commits ? spec?.choices : nil,
                                             askAlone: byCode == nil && brief.isSuperset(of: [.facts, .askAlone]), goesOn: brief.contains(.noEarlyStop))
            sent.asked = [(!draw.asked.sensitive.isEmpty, "ask-first"), (draw.asked.missing, "missing"), (!draw.asked.contradictions.isEmpty, "contradictions")].filter(\.0).map(\.1)
            var hangs = false
            if family.commits { hangs = try await RunDepends.run(ask: options.task, notes: (draw.atHome ?? []).map(\.words) + draw.notes, reader: facts.asks, wire: layer.wire).holds }
            if hangs, !RunDepends.startsAnyway(layer, spec: spec, byCode: byCode != nil) {
                sent.stop = "the ask depends on something open"
                return sent
            }
            written = try await RunBrief.ofRun(RunBrief.Making(
                layer: layer, task: options.task, draw: draw, register: register, site: siteLine(options, family), spec: spec, byCode: byCode,
                isByRole: reading?.counterparty == .role, keepsThePick: reading?.keepsThePick == true, asksOpen: options.part != .researcher, chooser: options.chooser, today: today, hangs: hangs))
        } catch let cancelled as ContextError where cancelled == .cancelled {
            sent.stop = "the person stopped at the draw's question"
            return sent
        } catch is NoAnswer {
            sent.stop = "the person stopped at the site's question"
            return sent
        } catch let refusal as RunBrief.Refusal {
            sent.stop = refusal.description
            return sent
        } catch let breach as RunDraw.Breach {
            sent.stop = breach.description
            return sent
        }
        sent.asked += (written.who?.how == .person ? [written.who?.label].compactMap(\.self) : []) + (written.home?.answered ?? [])
        sent.lost = written.droppedFacts.filter { $0.answer == nil }.map(\.label)
        if let refusal = written.refusal { sent.stop = refusal.description } else { sent.text = written.providerText }
        for (index, fact) in written.decided.enumerated() where written.needs.indices.contains(index) {
            let need = written.needs[index]
            // Under the sieve no line is there by a tap or by a note.
            let isTold = written.told == nil
            if isTold, fact.source == .person, written.needed.contains(index) { sent.tapped.append(FactLines.line(fact)) }
            guard fact.source.isANote, need.answered != .left else { continue }
            if need.atHome == true || !isTold { sent.byHand.append(fact.label) } else if need.answer != .left { sent.told.append(fact.label) }
        }
        return sent
    }
}

extension Orchestrator.Sent {
    /// What `other`, of the same ask, has otherwise, by label and never by value. An agent is sent only `lines`,
    /// `tapped` and whether anything comes (`stops`); what the person was asked stays between them and Threshold.
    public struct Difference: Sendable, Equatable, Codable {
        /// The brief's lines only one of the two has.
        public var lines: [String] = []
        /// Of those, the ones the person tapped on the phone in either.
        public var tapped: [String] = []
        /// Where one goes and the other doesn't, or stops for another reason: both, this one first.
        public var stops: [String] = []
        public var asked: [String] = []
        /// Whether the agent could tell the two apart.
        public var isSent: Bool { !(lines.isEmpty && tapped.isEmpty && stops.isEmpty) }
        public init() {}
    }

    public func differing(from other: Self) -> Difference {
        var found = Difference()
        func only(_ one: [String], _ two: [String]) -> [String] { one.filter { !two.contains($0) } + two.filter { !one.contains($0) } }
        found.asked = only(asked, other.asked)
        guard stop == other.stop else {
            found.stops = [stop ?? "it goes", other.stop ?? "it goes"]
            return found
        }
        guard text != other.text else { return found }
        func label(_ line: String) -> String { line.firstIndex(of: ":").map { String(line[..<$0]) } ?? "a line with no label" }
        let lines = only(text.components(separatedBy: "\n"), other.text.components(separatedBy: "\n")), taps = tapped + other.tapped
        found.lines = lines.filter { !taps.contains($0) }.map(label)
        found.tapped = lines.filter(taps.contains).map(label)
        if lines.isEmpty { found.lines = ["the lines' order"] }
        return found
    }
}
