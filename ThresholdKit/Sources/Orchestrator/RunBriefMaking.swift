import Fields
import Foundation
import Local
import MockKit

extension RunBrief {
    /// What a run knows when it comes to write its brief.
    struct Making {
        var layer: LocalLayer
        var task: String
        var draw: RunDraw?
        /// The notes a grant gave the run (`RunGrants`), which the writer gets after the draw's; under `ask-alone`
        /// they're read at home, as the draw's are.
        var granted: [String] = []
        var register: Register
        /// The site as the book describes it, by name and line, and its record.
        var site: String?
        var spec: KitSpec?
        /// The brief by code, on a site that has one.
        var byCode: String?
        /// Whether the ask says who it's with only by a role, and whether the person keeps the pick.
        var isByRole = false
        var keepsThePick = false
        /// False for a researcher's half, which asks nothing.
        var asksOpen = true
        var chooser: (any Chooser)?
        var today: Date
        /// Whether what to do hangs on something neither the ask nor what's at home settles, and the run starts all the same (`no-early-stop`).
        var hangs = false
    }

    /// The brief a run sends, from its draw to the person's answers, checked by no one yet. Every step of the
    /// run's that can put a word in a brief is here, so that what reads a brief without a run
    /// (`Orchestrator.sent`) goes through the same ones.
    static func ofRun(_ run: Making) async throws -> RunBrief {
        let layer = run.layer, spec = run.spec, draw = run.draw, register = run.register
        let notes = (draw?.notes ?? []) + (draw?.atHome == nil ? run.granted : []), entries = draw.map { $0.draw.noteEntries($0.compartment) } ?? []
        // The routed place (the planner, 2026-12-17): the party of the site the run is on,
        // whether routing chose it or the run was started there.
        let routedPlace = spec?.routedParty
        // Notes first, then ask (milestone 9, B2), on a site with something to fill in. A run
        // that keeps the pick asks on the page itself, and a researcher's half asks nothing.
        let home = layer.fixes.brief.contains(.homeNotes) && register.commits ? spec.flatMap { spec in
            draw.map { HomeRead(notes: $0.draw.home($0.compartment), spec: spec, calendar: KitCalendar(today: run.today, timeZone: .current), told: $0.told) }
        } : nil
        // Once a question before the start has passed its time, nobody is asked another (`no-early-stop`).
        let goesOn = layer.fixes.brief.contains(.noEarlyStop), phone = draw?.unanswered == true ? nil : run.chooser
        // Who it's with, where the ask says that only by a role: asked first, on a site that lists
        // several, unless the person keeps the pick.
        let who = home != nil && run.isByRole && !run.keepsThePick ? spec.map { spec in
            WhoQuestion(spec: spec, notes: draw.map { $0.draw.naming($0.compartment) } ?? [], chooser: phone, goesOn: goesOn)
        } : nil
        var written: RunBrief
        if let byCode = run.byCode {
            written = RunBrief.byCode(byCode, layer: layer, task: run.task, names: draw?.names ?? [], notes: notes, register: register)
            if let facts = layer.facts {
                written.carry(try await RunBrief.decide(facts, task: run.task, notes: notes, entries: entries, site: run.site, record: spec?.recordLabels ?? [], form: spec?.fields ?? [],
                                                        choices: spec?.choices ?? [], home: home, who: who, template: spec?.holds, routed: routedPlace, commits: register.commits,
                                                        today: run.today, zone: .current))
            }
        } else if let facts = layer.facts {
            written = try await RunBrief.fromFacts(layer, facts, task: run.task, notes: notes, entries: entries, names: draw?.names ?? [], register: register,
                                                   site: run.site, record: spec?.recordLabels ?? [], form: spec?.fields ?? [], choices: spec?.choices ?? [], home: home, who: who, template: spec?.holds,
                                                   routed: routedPlace, today: run.today)
        } else {
            written = try await RunBrief.written(layer, task: run.task, notes: notes, names: draw?.names ?? [], register: register, commits: register.commits)
        }
        guard let facts = layer.facts else { return written }
        let atHome = draw?.atHome, asks = home != nil && !run.keepsThePick && run.asksOpen, asked = goesOn && phone?.expired == true ? nil : phone
        if let home, asks { try await written.askOpen(home, facts: facts, chooser: asked, byHand: atHome != nil, goesOn: goesOn) }
        // The brief stands: only now is what the notes kept from its writer rule out read, and under `ask-alone` all they say.
        let site = NeedsSite(line: run.site, record: spec?.recordLabels ?? [], form: spec?.fields ?? [])
        if let home {
            let kept = home.notes.asked(in: draw?.asksAbout).filter { note in atHome?.contains { $0.id == note.id } != true }
            try await written.hold(limitsOf: kept, facts: facts, site: site, choices: spec?.choices ?? [], commits: register.commits, today: run.today)
        }
        if let atHome {
            try await written.keep(atHome: atHome, granted: run.granted, facts: facts, site: site, choices: spec?.choices ?? [],
                                   asked: asks && asked != nil && written.home?.unanswered != true, template: spec?.holds, today: run.today)
        }
        // Under the sieve what an agent outside is told was settled before any of this (`RunBrief.outside`), but for what the person answered
        // since. On a page Threshold enters every answer in itself, it stays as it is: some questions are asked only for a note's sake, and its line leaving would tell.
        if atHome == nil { try await written.heed(by: facts) }
        (written.hangs, written.asksThePick) = (run.hangs, run.keepsThePick && layer.fixes.brief.contains(.tellsChoices) && phone != nil)
        if let switches = layer.switches {
            written.note(layer.fixes.brief, in: switches, noAnswer: draw?.unanswered == true ? .noAnswer : goesOn && phone?.expired == true ? .noPick : nil)
        }
        return written
    }
}
