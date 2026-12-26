import Fields
import Household
import Link
import SwiftUI
import Wording

/// A task's card, opened (milestone 6, item 5; DESIGN-Moments 6.2): what you asked, what
/// happened, and who learned what, by party, from the card's footprint. Every line is a fact
/// the Mac checked or the phone holds itself; the phone words each one, and names notes in
/// their own words from its own vault, by id (the footprint carries ids only). A card without
/// a footprint (from before item 5, or a task stopped before its room) has the first two parts.
struct CardDetail: View {
    @Environment(PhoneLink.self) private var link
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var size
    let id: UUID

    var body: some View {
        if let entry = link.tasks.first(where: { $0.id == id }) {
            List {
                Section("What you asked") {
                    if let text = entry.text {
                        Text("“\(text)”", comment: "The task's words, quoted.")
                            .accessibilityIdentifier("detail.task")
                    } else {
                        Text("The task's text was withheld.")
                            .italic()
                    }
                    if let thread = entry.card?.footprint?.thread {
                        // A reply (milestone 7, A7): which task it answers.
                        Text(Self.inReply(to: link.tasks.first { $0.id == thread }))
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("detail.thread")
                    }
                }
                Section("What happened") {
                    // Each line carries the section's identifier, not the section: an identifier on
                    // a container replaces its rows' own, and Reply's is needed.
                    let addresses = Self.addresses(entry.card?.footprint)
                    ForEach(Array(happened(entry).enumerated()), id: \.offset) { _, line in
                        AddressText(line, addresses: addresses)
                            .accessibilityIdentifier("detail.happened")
                    }
                    if let card = entry.card, let words = CardWords(card) {
                        CardWorded(words: words, addresses: addresses, hidden: phase != .active)
                    }
                    ForEach(Array(ended(entry).enumerated()), id: \.offset) { _, line in
                        AddressText(line, addresses: addresses)
                            .accessibilityIdentifier("detail.happened")
                    }
                    if let replied = Self.replied(in: entry.card?.footprint) {
                        // That the counterparty replied, and when, never its words (decision 4),
                        // with Reply beside it: the reply is a new task on this one's thread (A7).
                        // Beside the line, since a row that's only a button audits as clipped.
                        // At the accessibility sizes it's under the line: beside it, the line is too
                        // narrow for its time, which breaks inside its AM or PM.
                        let row = size.isAccessibilitySize
                            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
                        row {
                            Text(Self.replied(entry, at: replied))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityIdentifier("detail.replied")
                            Button {
                                link.replying = entry.id
                                dismiss()
                            } label: {
                                Text("Reply", comment: "Beside a reply's row on a task's card: starts a new task on the same thread.")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityIdentifier("detail.reply")
                        }
                    }
                }
                if let footprint = entry.card?.footprint {
                    Footprints(entry: entry, footprint: footprint, hidden: phase != .active)
                }
            }
            .navigationTitle(Text(Phase(entry, waiting: false).title))
            .navigationBarTitleDisplayMode(.inline)
        } else {
            ContentUnavailableView("This task isn't here anymore", systemImage: "tray")
        }
    }

    /// When a reply came: the site's "Replied" status fact (dialect 5), never the reply's words.
    static func replied(in footprint: Footprint?) -> Date? {
        footprint?.status?.lazy.compactMap { fact -> Date? in
            guard fact.label == Footprint.repliedLabel, case .time(let date, _) = fact.value else { return nil }
            return date
        }.first
    }

    /// The reply's row: that a reply came, and when (milestone 9, C2: no recipient read from a
    /// kind's part).
    static func replied(_ entry: TaskEntry, at date: Date) -> LocalizedStringResource {
        let time = date.formatted(date: .omitted, time: .shortened)
        return LocalizedStringResource("A reply came at \(time).", comment: "A task's detail: a reply to the message it sent came; its words are never shown. The variable is the time.")
    }

    /// Under a reply's words: the task it answers, or that that card is gone from this iPhone.
    static func inReply(to first: TaskEntry?) -> LocalizedStringResource {
        if let text = first?.text {
            return LocalizedStringResource("In reply to “\(text)”.", comment: "A reply task's detail, under its words: the task it went on. The variable is that task's words.")
        }
        return LocalizedStringResource("In reply to an earlier task.", comment: "A reply task's detail, under its words, when the task it went on isn't on this iPhone.")
    }

    /// What happened, in order: the notes, whose details, the agent and the release. The card's
    /// words follow, then how it ended (`ended`).
    private func happened(_ entry: TaskEntry) -> [LocalizedStringResource] {
        guard let card = entry.card else {
            return [LocalizedStringResource("Sent to your Mac. Nothing has happened yet.", comment: "A task's detail, before the Mac answers.")]
        }
        let footprint = card.footprint
        var lines: [LocalizedStringResource] = []
        if let draw = card.draw {
            switch draw.drawn.count {
            case 0: lines.append(LocalizedStringResource("Your Mac read your notes and used none.", comment: "A task's detail: the draw used no note."))
            default: lines.append(LocalizedStringResource("Your Mac read your notes and used \(draw.drawn.count).",
                                                          comment: "A task's detail: how many notes the draw used. The variable is a count."))
            }
            if let kept = footprint?.draw?.keptBack.count, kept > 0 {
                lines.append(LocalizedStringResource("You kept \(kept) back.", comment: "A task's detail: ask-first notes the person didn't allow. The variable is a count."))
            }
            // Whose details: the one the draw was sure of, unless the person chose another as they
            // approved, which the releases below say. With none of the two, nobody's named.
            if let profile = draw.profile, !picked(draw, footprint), let label = link.vault.labels[profile] {
                switch footprint?.draw?.profileSource {
                // A card from before the approval sheet's choice (milestone 9).
                case "answered": lines.append(Self.chose(label))
                case "drawn": lines.append(LocalizedStringResource("Threshold chose \(label) from your notes.",
                                                                   comment: "A task's detail: the draw chose the profile. The variable is its label."))
                default:
                    // No one chose it: it only names whose details a site gets, and chooses nothing
                    // else, so with none sent, nothing used it.
                    if footprint?.committed.contains(where: { !$0.fields.isEmpty }) == true {
                        lines.append(LocalizedStringResource("It used \(label).", comment: "A task's detail: the profile used. The variable is its label."))
                    }
                }
            }
            if draw.followedTheAsk {
                lines.append(LocalizedStringResource("Your task and one of your notes disagreed, and Threshold followed the task.",
                                                     comment: "A task's detail: the ask disagreed with a note, and the ask was followed."))
            }
            if draw.wentOnWithout {
                lines.append(LocalizedStringResource("It went on without a detail your vault doesn't have.",
                                                     comment: "A task's detail: the person said go on without a missing detail, such as a size."))
            }
        }
        // What each grant did, from this iPhone's own log, in order: after the draw, before the
        // agent (milestone 6 grants, item 5). A section of its own, with a header, audited as
        // failed contrast with no element (2026-12-09).
        lines += GrantWords.lines(link.grantRecords(for: entry.id))
        // One row per agent; a task split between agents (milestone 7, A5) has one per role, and
        // the person's choice after the researcher's.
        for agent in footprint?.agents ?? [] {
            lines.append(Self.row(agent, choice: footprint?.choice, finished: card.state == .completed))
            if agent.role == "researcher", let choice = footprint?.choice {
                lines += Self.rows(choice)
            }
        }
        // On a site behind a sign-in (milestone 8, C5), what the agent saw of it.
        if let pages = footprint?.outlinePages, pages > 0, let agent = footprint?.agents.first {
            lines.append(LocalizedStringResource("\(Self.name(of: agent.provider)) saw an outline of ^[\(pages) page](inflect: true), in listed words only.",
                                                 comment: "A task's detail on a site behind a sign-in: the agent saw each page only as an outline in a fixed list of words. The first variable names the agent, such as Claude; the second is a count."))
        }
        for told in footprint?.signInsTold ?? [] {
            let site = Self.site(told.release)
            // A site may ask for the name on one page and never for the password (milestone 9).
            switch told.use {
            case .unused:
                lines.append(LocalizedStringResource("You approved signing in to \(site), but your sign-in wasn't used.",
                                                     comment: "A task's detail: the person approved a sign-in, and the task stopped before any of it went to the site. The variable is the site's name."))
            case .nameAlone:
                lines.append(LocalizedStringResource("Your username went to \(site). Your password wasn't used.",
                                                     comment: "A task's detail: the site asked for the username on one page and never for the password the person approved with it. The variable is the site's name."))
            case .given:
                // The site refused it, or asked for more: what Threshold did, and no more than that.
                lines.append(LocalizedStringResource("Gave \(site) your sign-in.",
                                                     comment: "A task's detail: Threshold put the person's sign-in into the site's pages, and the site never went on to a page behind it. The variable is the site's name."))
            case .signedIn:
                lines.append(told.release.faceID
                    ? LocalizedStringResource("Signed in to \(site) with Face ID.", comment: "A task's detail: Threshold signed in to the site. The variable is the site's name.")
                    : LocalizedStringResource("Signed in to \(site).", comment: "A task's detail: Threshold signed in to the site without Face ID (a test stub). The variable is the site's name."))
            }
        }
        if let draw = card.draw, picked(draw, footprint), let label = footprint?.committed.first(where: { !$0.fields.isEmpty }).flatMap({ link.vault.labels[$0.profile] }) {
            lines.append(Self.chose(label))
        }
        for release in footprint?.committed ?? [] {
            // A visit's release (C5) carried the person's own note and headache summary.
            if release.content?.isEmpty == false {
                let site = Self.site(release)
                lines.append(release.faceID
                    ? LocalizedStringResource("Your note and headache summary went to \(site) with Face ID.",
                                              comment: "A task's detail: a visit's release, with the note and the journal's summary. The variable is the clinic's name.")
                    : LocalizedStringResource("Your note and headache summary were sent to \(site).",
                                              comment: "A task's detail: a visit's release without Face ID (a test stub). The variable is the clinic's name."))
                continue
            }
            // A site can ask for no detail at all, such as a messenger.
            guard !release.fields.isEmpty else { continue }
            lines.append(release.faceID
                ? LocalizedStringResource("You sent your details with Face ID.", comment: "A task's detail: the release.")
                : LocalizedStringResource("Your details were sent.", comment: "A task's detail: a release without Face ID (a test stub)."))
        }
        return lines
    }

    /// Whether the person chose whose details went, as they approved: the release came from another
    /// than the one the draw was sure of, or it was sure of none (milestone 9).
    private func picked(_ draw: DrawLine, _ footprint: Footprint?) -> Bool {
        footprint?.committed.contains { !$0.fields.isEmpty && $0.profile != draw.profile } == true
    }

    private static func chose(_ label: String) -> LocalizedStringResource {
        LocalizedStringResource("You chose \(label).", comment: "A task's detail: the person chose whose details to use. The variable is its label.")
    }

    /// How it ended, after the card's words: the site's confirmation, or why it stopped.
    private func ended(_ entry: TaskEntry) -> [LocalizedStringResource] {
        guard let card = entry.card else { return [] }
        let footprint = card.footprint
        // What the site's record holds after the commit (dialect 5); a reply's arrival has its own row.
        let status = (footprint?.status ?? []).filter { $0.label != Footprint.repliedLabel }
        var lines: [LocalizedStringResource] = []
        switch card.state {
        case .completed:
            if let result = card.result {
                // Whoever made the commitment, by its name or address (milestone 8, B3).
                if let release = footprint?.committed.last {
                    let name = Self.site(release)
                    lines.append(LocalizedStringResource("\(name) confirmed it: reference \(result).", comment: "A task's detail: its end. The first variable is the site's name or address, the second its confirmation reference, such as an order's or a booking's number."))
                } else {
                    lines.append(LocalizedStringResource("Confirmed: reference \(result).", comment: "A task's detail: its end. The variable is the site's confirmation reference, such as an order's or a booking's number."))
                }
            } else if CardWords(card) == nil, status.isEmpty {
                // "Done." alone repeats the title, and audits as unreadable; the card's words, where
                // it has them, say what it came to.
                lines.append(LocalizedStringResource("Done.", comment: "A task's detail: its end, with no confirmation reference."))
            }
            for fact in status {
                lines.append(LocalizedStringResource("\(fact.label): \(Rendering().value(fact))",
                                                     comment: "A task's detail after it ended: a fact the site's record holds, under the site's own label, such as Status: Leading."))
            }
            if card.reason == .checkFailed, let line = link.line(of: card) { lines.append(line) }
        case .refused, .failed, .cancelled:
            if let line = link.line(of: card) { lines.append(line) }
        default:
            break
        }
        return lines
    }

    /// The site a release went to: the name its commitment gives (dialect 5), else its host.
    nonisolated static func site(_ release: Footprint.Release) -> String {
        release.commitment?.site ?? host(release)
    }

    /// The addresses a card's lines may hold: each site a release went to, and the one an answer is from.
    nonisolated static func addresses(_ footprint: Footprint?) -> [String] {
        guard let footprint else { return [] }
        return footprint.releases.map(host) + [footprint.answer?.host].compactMap(\.self)
    }

    nonisolated private static func host(_ release: Footprint.Release) -> String {
        URL(string: release.endpoint)?.host() ?? release.endpoint
    }

    /// An agent's row in What happened: what its part did, by its role and engine (milestone 7,
    /// A5: "Researcher (Claude) found 3 options up to $79.00."), or how long it worked.
    static func row(_ agent: Footprint.Agent, choice: Footprint.Choice?, finished: Bool) -> LocalizedStringResource {
        let time = Duration.seconds(agent.seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide, maximumUnitCount: 2))
        let engine = Self.engine(of: agent)
        switch agent.role {
        case "researcher"? where choice != nil:
            let found = (choice?.shown ?? 0) + (choice?.dropped ?? 0)
            if let top = choice?.topPriceCents.map(Self.price) {
                return LocalizedStringResource("Researcher (\(engine)) found ^[\(found) option](inflect: true) up to \(top).",
                                               comment: "A task's detail: the researcher's part. The first variable is its engine, such as Claude; the second a count; the third the dearest option's price.")
            }
            return LocalizedStringResource("Researcher (\(engine)) found ^[\(found) option](inflect: true).",
                                           comment: "A task's detail: the researcher's part. The first variable is its engine, such as Claude; the second a count.")
        case "buyer"?:
            // The agent that acted, by its own name and no role word (the person's review, 2026-12-18).
            let name = Self.name(of: agent.engine ?? agent.provider)
            return finished
                ? LocalizedStringResource("\(name) finished with the one you picked.",
                                          comment: "A task's detail: the part of a split task that acted on the person's pick and ended with a commitment. The variable names the agent, such as Claude.")
                : LocalizedStringResource("\(name) worked on the one you picked for \(time).",
                                          comment: "A task's detail: the part of a split task that acted on the person's pick and made no commitment. The first variable names the agent, such as Claude; the second is how long.")
        case let role? where role != "executor":
            return LocalizedStringResource("\(Self.role(role)) (\(engine)) worked for \(time).",
                                           comment: "A task's detail: an agent's part. The first variable is its role, such as Planner; the second its engine, such as Claude; the third how long.")
        default:
            return LocalizedStringResource("\(Self.name(of: agent.provider)) worked for \(time).",
                                           comment: "A task's detail. The first variable names the agent, such as Claude; the second is how long, such as 2 minutes.")
        }
    }

    /// The person's choice, after the researcher's row: the pick or none, and the rows left out.
    static func rows(_ choice: Footprint.Choice) -> [LocalizedStringResource] {
        var rows = [choice.picked
            ? LocalizedStringResource("You picked one on your iPhone.", comment: "A task's detail: the person picked one of the researcher's options.")
            : LocalizedStringResource("You didn't pick one.", comment: "A task's detail: the person picked none of the researcher's options.")]
        if choice.dropped > 0 {
            rows.append(LocalizedStringResource("Threshold left out ^[\(choice.dropped) option](inflect: true) that held one of your details.",
                                                comment: "A task's detail: options a tripwire kept from the phone. The variable is a count."))
        }
        return rows
    }

    /// A role as the detail names it: "Researcher", "Buyer", "Planner".
    static func role(_ role: String) -> LocalizedStringResource {
        switch role {
        case "researcher": LocalizedStringResource("Researcher", comment: "An agent's role: it finds options and buys nothing.")
        case "buyer": LocalizedStringResource("Buyer", comment: "An agent's role: it acts on the option the person picked.")
        case "planner": LocalizedStringResource("Planner", comment: "An agent's role: it plans the task for the agent that acts.")
        default: LocalizedStringResource("Agent", comment: "An agent whose role the phone doesn't name.")
        }
    }

    /// An agent's engine, in a role's row: "Claude", "on your Mac".
    static func engine(of agent: Footprint.Agent) -> LocalizedStringResource {
        switch agent.engine ?? agent.provider {
        case "claude": LocalizedStringResource("Claude", comment: "The agent's name.")
        case "scripted": LocalizedStringResource("scripted", comment: "The test agent's engine, in a role's row: Researcher (scripted).")
        case "pcc": LocalizedStringResource("Private Cloud Compute", comment: "An agent's engine: Apple's Private Cloud Compute.")
        default:
            agent.inside == true
                ? LocalizedStringResource("on your Mac", comment: "An agent's engine: a model on the person's Mac, in a role's row: Planner (on your Mac).")
                : LocalizedStringResource("an agent", comment: "An agent's engine the phone doesn't name.")
        }
    }

    /// A price in cents as the card shows it: "$79.00".
    static func price(_ cents: Int) -> String {
        String(format: "$%d.%02d", cents / 100, cents % 100)
    }

    /// The agent as the detail names it.
    static func name(of provider: String) -> LocalizedStringResource {
        switch provider {
        case "claude": LocalizedStringResource("Claude", comment: "The agent's name.")
        case "scripted": LocalizedStringResource("The scripted agent", comment: "The test agent that runs a fixed walk on the Mac.")
        case "openai", "pcc": LocalizedStringResource("The agent", comment: "An agent the phone doesn't name.")
        // Any other is a model on the Mac (milestone 8, B3): what it sees stays in the house.
        default: LocalizedStringResource("An agent on your Mac", comment: "The agent's name when it's a model running on the person's Mac, such as on a card: An agent on your Mac is working on it.")
        }
    }
}

/// Who learned what, one block per party (DESIGN-Moments 6.2): the agent, the site, the Mac,
/// Apple; the browser under How This Works, the last. Lines say only what the footprint says
/// the Mac checked.
private struct Footprints: View {
    @Environment(PhoneLink.self) private var link
    let entry: TaskEntry
    let footprint: Footprint
    /// Threshold isn't in front: the brief's and the notes' words are hidden.
    let hidden: Bool
    @State private var briefShown: Set<Int> = []

    var body: some View {
        ForEach(Array(footprint.agents.enumerated()), id: \.offset) { index, agent in
            Section {
                brief(agent, index: index)
                if agent.wroteBrief {
                    Text("It got this brief, not your notes.", comment: "The agent's block: the local layer wrote the brief.")
                } else {
                    Text("It got your task as you wrote it.", comment: "The agent's block: no local layer, so the task's own words.")
                }
                if agent.sawNoValue {
                    Text("It never saw your name, address, phone or card: your Mac checked everything sent to it.",
                         comment: "The agent's block: the request log's scan found no vault value.")
                } else {
                    Text("Your Mac found one of your details in what it sent. The task's checks failed.",
                         comment: "The agent's block: the request log's scan found a vault value.")
                }
                if agent.role == "buyer", footprint.choice?.picked == true, footprint.checksPassed {
                    Text("It saw only the one you picked, never your other options.",
                         comment: "The buyer's block: its brief named the pick alone, and its pages were checked for the others.")
                }
            } header: {
                Label { Text(Self.title(agent)) } icon: { Image(systemName: "sparkles") }
                    .accessibilityIdentifier("detail.agent")
            }
        }
        // A site that got no detail has nothing to list.
        ForEach(Array(footprint.committed.filter { !$0.fields.isEmpty }.enumerated()), id: \.offset) { _, release in
            Section {
                site(release)
            } header: {
                let host = CardDetail.site(release)
                Label { AddressText(verbatim: host, addresses: CardDetail.addresses(footprint)) } icon: { Image(systemName: "globe") }
                    // A host alone reads as an identifier, not words (87, milestone 8, B4).
                    .accessibilityLabel(Text("Sent to \(host)", comment: "A card's block header, read aloud: the site the details went to, by its address."))
            }
        }
        // What no single party learned (milestone 7, A5 and A6): a line for each of the
        // ledger's rules it checked and that held, and for a split task, what each part never saw.
        let apart = Self.apart(footprint)
        if !apart.isEmpty {
            Section {
                ForEach(Array(apart.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .accessibilityIdentifier("detail.apart")
                }
            } header: {
                Label { Text("Kept apart", comment: "The card's block for what no single party learned.") } icon: { Image(systemName: "square.split.2x1") }
            }
        }
        // The ask left nothing to do by what the site showed (milestone 9): the site's own words for it.
        if let shown = footprint.shown, !shown.isEmpty {
            Section {
                ForEach(Array(shown.enumerated()), id: \.offset) { _, line in
                    Text(verbatim: line)
                        .accessibilityIdentifier("detail.shown")
                }
                Text("Read off the site's own pages, not written by a model.", comment: "Under the site's words that say there was nothing to do: where they came from.")
            } header: {
                Label { Text("What the site showed", comment: "The card's block for the site's own words that say there was nothing to do.") } icon: { Image(systemName: "text.quote") }
            }
        }
        // What the task found out (milestone 7, B4): the site's own rows, as its records hold
        // them, and nothing of a model's.
        if let answer = footprint.answer {
            Section {
                Text(verbatim: answer.subject)
                    .font(.headline)
                    .accessibilityIdentifier("detail.answer")
                ForEach(Array(answer.facts.enumerated()), id: \.offset) { _, fact in
                    LabeledContent {
                        Text(verbatim: Rendering().value(fact))
                            .foregroundStyle(.primary)
                    } label: {
                        Text(verbatim: fact.label)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("detail.answer.row")
                }
                Text("Read from the site's own records, not from what a model said.", comment: "The answer's block: where its rows came from.")
            } header: {
                Label { AddressText(answer.host) } icon: { Image(systemName: "text.magnifyingglass") }
                    // A host alone reads as an identifier, not words (35, milestone 8, B4).
                    .accessibilityLabel(Text("Found on \(answer.host)", comment: "A card's block header, read aloud: the site the answer was found on, by its address."))
            }
        }
        if let line = entry.card?.draw {
            Section {
                mac(line)
            } header: {
                Label("Your Mac", systemImage: "desktopcomputer")
            }
        }
        if !footprint.pushes.isEmpty {
            Section {
                ForEach(footprint.pushes, id: \.self) { push in
                    switch push {
                    case .authorization:
                        Text("Its push service carried a notice that a task was ready for your Face ID.", comment: "Apple's block: the release ask's push.")
                    case .question:
                        Text("Its push service carried a notice that Threshold had a question.", comment: "Apple's block: the draw question's push.")
                    case .progress:
                        Text("Its push service carried the task's progress to your Lock Screen, a step at a time.", comment: "Apple's block: the Live Activity's updates.")
                    }
                }
                Text("The notices held none of the task's words.", comment: "Apple's block: what the pushes didn't hold.")
            } header: {
                Label("Apple", systemImage: "apple.logo")
            }
        }
        Section("How this works") {
            if footprint.roomErased {
                Text("A fresh browser on your Mac visited the site, and was erased when the task ended.", comment: "How this works: the room.")
            }
            if footprint.checksPassed {
                Text("Every check on the task passed.", comment: "How this works: the run's checks.")
            } else {
                Text("Not every check on the task passed. Your Mac's report says which.", comment: "How this works: a check failed.")
            }
        }
    }

    /// An agent's block's title: its role and engine for a task with roles ("Researcher (Claude)"),
    /// else its name.
    static func title(_ agent: Footprint.Agent) -> LocalizedStringResource {
        guard let role = agent.role, role != "executor" else { return CardDetail.name(of: agent.provider) }
        return LocalizedStringResource("\(CardDetail.role(role)) (\(CardDetail.engine(of: agent)))",
                                       comment: "An agent's block's title: its role and its engine, such as Researcher (Claude).")
    }

    /// What no single party learned: the ledger's rules that held, by the phone's own words for
    /// each, and for a split task whose checks passed, what each part never saw. A rule this
    /// build has no words for says nothing.
    static func apart(_ footprint: Footprint) -> [LocalizedStringResource] {
        var lines: [LocalizedStringResource] = []
        if footprint.held?.contains("address-and-browsing") == true {
            lines.append(LocalizedStringResource("No one learned both your address and what you looked at.",
                                                 comment: "The kept-apart block: the disclosure ledger's check held for every party."))
        }
        let roles = Set(footprint.agents.compactMap(\.role))
        let researcherSawNothing = footprint.agents.filter { $0.role == "researcher" }.allSatisfy(\.sawNoValue)
        if footprint.choice?.picked == true, roles.isSuperset(of: ["researcher", "buyer"]), researcherSawNothing, footprint.checksPassed {
            lines.append(LocalizedStringResource("The researcher never saw your details; the buyer never saw your other options.",
                                                 comment: "The kept-apart block: what each part of a split task never saw."))
        }
        return lines
    }

    /// The brief, word for word: its beginning, about two lines, until Show All (decision 9).
    /// The beginning is cut at a word, not truncated, so the text shown is never clipped.
    @ViewBuilder private func brief(_ agent: Footprint.Agent, index: Int) -> some View {
        if agent.briefWithheld {
            Text("It was told something that matches one of your details, so it isn't shown here.",
                 comment: "The agent's block: the phone found a vault value in the brief and dropped it.")
        } else if let brief = agent.brief {
            VStack(alignment: .leading, spacing: 6) {
                Text("What it was told", comment: "The agent's block: the brief's label.")
                    .font(.subheadline.weight(.semibold))
                let folded = Self.beginning(of: brief)
                if hidden {
                    Text("Hidden")
                } else {
                    AddressText(verbatim: briefShown.contains(index) ? brief : folded ?? brief, addresses: CardDetail.addresses(footprint))
                        .accessibilityIdentifier("detail.brief")
                }
                if agent.briefCut, folded == nil || briefShown.contains(index) {
                    Text("This is its beginning.", comment: "The agent's block: the brief was longer than the card carries.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if folded != nil, !hidden {
                    Button(briefShown.contains(index) ? "Show Less" : "Show All") {
                        if briefShown.contains(index) { briefShown.remove(index) } else { briefShown.insert(index) }
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("detail.brief.all")
                }
            }
        }
    }

    /// A brief's beginning, cut at a word, for the folded view; nil if it's short enough to
    /// show whole.
    static func beginning(of brief: String) -> String? {
        let limit = 100
        guard brief.count > limit + 20 else { return nil }
        let head = brief.prefix(limit)
        let cut = head.lastIndex(where: \.isWhitespace) ?? head.endIndex
        return String(head[..<cut]) + "…"
    }

    /// The site's block: the details it got and from which profile, from the signed record
    /// (rule 7). What it committed to is the card's words, above (milestone 9, C2).
    @ViewBuilder private func site(_ release: Footprint.Release) -> some View {
        let fromDefault = Set(release.fromDefault)
        let named = release.fields.filter { !fromDefault.contains($0) }
        let label = link.vault.labels[release.profile]
            ?? String(localized: "details no longer on this iPhone", comment: "Stands in for whose details went to a site, such as Studio, mid-sentence, once they've been removed from this iPhone.")
        let fallback = link.vault.state.flatMap { link.vault.labels[$0.directory.defaultProfile] } ?? String(localized: "your default")
        if !named.isEmpty {
            Text("It got your \(AutofillField.listed(named)), from \(label).",
                 comment: "The site's block. The first variable lists the details, the second is a profile's label.")
        }
        if !release.fromDefault.isEmpty {
            Text(named.isEmpty ? "It got your \(AutofillField.listed(release.fromDefault)), from \(fallback), your default."
                               : "And your \(AutofillField.listed(release.fromDefault)), from \(fallback), your default.",
                 comment: "The site's block: details from the default profile. The first variable lists them, the second is the default's label.")
        }
    }

    /// The Mac's block: how many notes it read for the task, and the ones it used, each in its
    /// own words from this iPhone's vault.
    @ViewBuilder private func mac(_ line: DrawLine) -> some View {
        let read = line.drawn.count + line.stayed
        Text("It read \(read) notes to understand the task, and used \(line.drawn.count).",
             comment: "Your Mac's block. The first variable is how many notes it read, the second how many it used.")
        let context = link.vault.state?.context ?? []
        let allowed = Set(footprint.draw?.allowed ?? [])
        ForEach(line.drawn, id: \.self) { id in
            VStack(alignment: .leading, spacing: 2) {
                if hidden {
                    Text("Hidden")
                } else if let entry = context.first(where: { $0.id == id }) {
                    Text("“\(entry.text)”", comment: "A note the task used, in its own words.")
                } else {
                    Text("A note that's no longer on this iPhone.", comment: "Your Mac's block: a used note the vault no longer has.")
                }
                if allowed.contains(id) {
                    Text("You allowed this one.", comment: "Your Mac's block: an ask-first note the person allowed.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
        }
        if line.heldBack > 0 {
            Text("It couldn't see \(line.heldBack), which you keep off this Mac.",
                 comment: "Your Mac's block: entries the vault holds back from the Mac. The variable is a count.")
        }
    }
}

/// A card's words (milestone 9, C1 and C2): what it found, as the answer's facts, or what it
/// committed to, as the release's facts, written on this iPhone by Apple's on-device model and
/// checked by code, else the facts' "label: value" lines. Nil for a card with neither.
struct CardWords {
    let key: PhoneWording.Key
    let request: WordingRequest
    /// Whether they hold words the person entered (a message's text): hidden while Threshold
    /// isn't in front, as the task's words are.
    let holdsEntered: Bool

    init?(_ card: LinkWire.Card) {
        if let answer = card.footprint?.answer {
            // The page's subject under the phone's own label, then each row under the site's.
            let facts = [Fact(String(localized: "About", comment: "A found answer's first line: what the page it came from is about, such as About: Direct debit."),
                              .text(answer.subject), origin: .site)] + answer.facts
            key = PhoneWording.Key(id: card.id, moment: .found)
            request = PhoneWording.request(.found, site: answer.host, facts: facts)
            holdsEntered = false
        } else if card.state == .completed, let release = card.footprint?.committed.last, let commitment = release.commitment {
            key = PhoneWording.Key(id: card.id, moment: .done)
            request = PhoneWording.request(.done, site: CardDetail.site(release), action: commitment.action, facts: commitment.facts)
            holdsEntered = commitment.facts.contains { $0.origin == .entered && $0.value.type == .text }
        } else {
            return nil
        }
    }
}

/// A card's words in its detail: the title, then the lines, each its own row; a spinner for
/// the moment they're being written (they start as the card ends, so it's rarely seen).
private struct CardWorded: View {
    @Environment(PhoneLink.self) private var link
    let words: CardWords
    /// The addresses its lines may hold.
    let addresses: [String]
    let hidden: Bool

    var body: some View {
        let wording = link.wording.words(words.key, words.request)
        Group {
            if wording == nil {
                ProgressView()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel(Text("Writing what this task did", comment: "A task's detail, read aloud, for the moment its words are being written on this iPhone."))
                    .accessibilityIdentifier("detail.writing")
            }
            ForEach(Array((wording.map { [$0.title] + $0.lines } ?? []).enumerated()), id: \.offset) { place, line in
                Group {
                    if hidden, words.holdsEntered {
                        Text("Hidden")
                    } else {
                        AddressText(verbatim: line, addresses: addresses)
                    }
                }
                .fontWeight(place == 0 ? .semibold : nil)
                .accessibilityIdentifier("detail.worded.\(place)")
            }
        }
        .task(id: words.key) { await link.wording.write(words.key, words.request) }
    }
}
