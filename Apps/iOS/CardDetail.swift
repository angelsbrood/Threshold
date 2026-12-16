import Fields
import Household
import Link
import SwiftUI

/// A task's card, opened (milestone 6, item 5; DESIGN-Moments 6.2): what you asked, what
/// happened, and who learned what, by party, from the card's footprint. Every line is a fact
/// the Mac checked or the phone holds itself; the phone words each one, and names notes in
/// their own words from its own vault, by id (the footprint carries ids only). A card without
/// a footprint (from before item 5, or a task stopped before its room) has the first two parts.
struct CardDetail: View {
    @Environment(PhoneLink.self) private var link
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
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
                    ForEach(Array(happened(entry).enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .accessibilityIdentifier("detail.happened")
                    }
                    if let replied = entry.card?.footprint?.replied {
                        // That the counterparty replied, and when, never its words (decision 4),
                        // with Reply beside it: the reply is a new task on this one's thread (A7).
                        // Beside the line, since a row that's only a button audits as clipped.
                        HStack(alignment: .firstTextBaseline) {
                            Text(Self.replied(entry, at: replied))
                                .accessibilityIdentifier("detail.replied")
                            Spacer()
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

    /// The reply's row: who replied and when, from the message's recipient.
    static func replied(_ entry: TaskEntry, at date: Date) -> LocalizedStringResource {
        let time = date.formatted(date: .omitted, time: .shortened)
        if let name = entry.card?.footprint?.committed.last?.commitment?.to {
            return LocalizedStringResource("\(name) replied at \(time).",
                                           comment: "A task's detail: the counterparty replied to the message it sent; the reply's words are never shown. The first variable is who, such as Ash; the second the time.")
        }
        return LocalizedStringResource("A reply came at \(time).", comment: "A task's detail: a reply to the message it sent came; its words are never shown. The variable is the time.")
    }

    /// Under a reply's words: the task it answers, or that that card is gone from this iPhone.
    static func inReply(to first: TaskEntry?) -> LocalizedStringResource {
        if let text = first?.text {
            return LocalizedStringResource("In reply to “\(text)”.", comment: "A reply task's detail, under its words: the task it went on. The variable is that task's words.")
        }
        return LocalizedStringResource("In reply to an earlier task.", comment: "A reply task's detail, under its words, when the task it went on isn't on this iPhone.")
    }

    /// What happened, in order: the notes, the profile, the agent, the release, and the end.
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
            if let profile = draw.profile {
                let label = link.vault.labels[profile] ?? String(localized: "a profile not on this iPhone")
                switch footprint?.draw?.profileSource {
                case "answered": lines.append(LocalizedStringResource("You chose \(label).", comment: "A task's detail: the person chose the profile. The variable is its label."))
                case "drawn": lines.append(LocalizedStringResource("Threshold chose \(label) from your notes.",
                                                                   comment: "A task's detail: the draw chose the profile. The variable is its label."))
                default: lines.append(LocalizedStringResource("It used \(label).", comment: "A task's detail: the profile used. The variable is its label."))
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
            lines.append(Self.row(agent, choice: footprint?.choice, ordered: card.state == .completed))
            if agent.role == "researcher", let choice = footprint?.choice {
                lines += Self.rows(choice)
            }
        }
        // On a site behind a sign-in (milestone 8, C5), what the agent saw of it.
        if let pages = footprint?.outlinePages, pages > 0, let agent = footprint?.agents.first {
            lines.append(LocalizedStringResource("\(Self.name(of: agent.provider)) saw an outline of ^[\(pages) page](inflect: true), in listed words only.",
                                                 comment: "A task's detail on a site behind a sign-in: the agent saw each page only as an outline in a fixed list of words. The first variable names the agent, such as Claude; the second is a count."))
        }
        for release in footprint?.signIns ?? [] {
            let site = release.commitment?.words[Commitment.Role.at] ?? URL(string: release.endpoint)?.host() ?? release.endpoint
            lines.append(release.faceID
                ? LocalizedStringResource("Signed in to \(site) with Face ID.", comment: "A task's detail: Threshold signed in to the site. The variable is the site's name.")
                : LocalizedStringResource("Signed in to \(site).", comment: "A task's detail: Threshold signed in to the site without Face ID (a test stub). The variable is the site's name."))
        }
        for release in footprint?.committed ?? [] {
            // A visit's release (C5) carried the person's own note and headache summary.
            if release.content?.isEmpty == false {
                let site = release.commitment?.words[Commitment.Role.at] ?? URL(string: release.endpoint)?.host() ?? release.endpoint
                lines.append(release.faceID
                    ? LocalizedStringResource("Your note and headache summary went to \(site) with Face ID.",
                                              comment: "A task's detail: a visit's release, with the note and the journal's summary. The variable is the clinic's name.")
                    : LocalizedStringResource("Your note and headache summary were sent to \(site).",
                                              comment: "A task's detail: a visit's release without Face ID (a test stub). The variable is the clinic's name."))
                continue
            }
            lines.append(release.faceID
                ? LocalizedStringResource("You sent your details with Face ID.", comment: "A task's detail: the release.")
                : LocalizedStringResource("Your details were sent.", comment: "A task's detail: a release without Face ID (a test stub)."))
        }
        switch card.state {
        case .completed:
            if let result = card.result {
                // Whoever made the commitment, by its address (milestone 8, B3): a shop, a clinic, a messenger.
                // A visit (milestone 8, C5): what was booked, in the kind's words, before its reference.
                if footprint?.committed.last?.content?.isEmpty == false, let booked = Self.completed(card, labels: link.vault.labels) {
                    lines.append(booked)
                }
                if let endpoint = footprint?.committed.last?.endpoint {
                    let name = URL(string: endpoint)?.host() ?? endpoint
                    lines.append(LocalizedStringResource("\(name) confirmed it: reference \(result).", comment: "A task's detail: its end. The first variable is the site's address, the second its confirmation reference, such as an order's or a booking's number."))
                } else {
                    lines.append(LocalizedStringResource("Confirmed: reference \(result).", comment: "A task's detail: its end. The variable is the site's confirmation reference, such as an order's or a booking's number."))
                }
            } else {
                // As the card says it: "Done." alone repeats the title, and audits as unreadable.
                lines.append(Self.completed(card, labels: link.vault.labels)
                    ?? LocalizedStringResource("Done.", comment: "A task's detail: its end, with no order number."))
            }
        case .refused, .failed, .cancelled:
            if let reason = card.reason { lines.append(reason.line) }
        default:
            break
        }
        return lines
    }

    /// A finished task's end in its kind's words, as its card's line says it (milestone 7, B4):
    /// "Found “Direct debit”, from …", "Ordered 2 × Canvas tote bag, $36.00, to Home.", "Sent a
    /// message to Ash.", or nil for a kind without them. Where the sentence runs on into the
    /// site's phrase, its first letter is lowered (milestone 8, B4: "Booked new concern or
    /// symptom, …"; `SiteWords`).
    static func completed(_ card: LinkWire.Card, labels: [UUID: String]) -> LocalizedStringResource? {
        if let answer = card.footprint?.answer, let completed = answer.kind.descriptor?.sheet.completed {
            return KindWords.resource(completed, ["summary": SiteWords.phrase(answer.subject, for: "summary", in: completed), "host": answer.host])
        }
        if let release = card.footprint?.committed.last, let commitment = release.commitment,
           let completed = commitment.kind.descriptor?.sheet(on: URL(string: release.endpoint)?.host() ?? release.endpoint).completed {
            let label = labels[release.profile] ?? String(localized: "a profile not on this iPhone")
            let summary = SiteWords.phrase(commitment.summary, for: "summary", in: completed)
            return KindWords.resource(completed, commitment.words.merging(["summary": summary, "label": label]) { $1 })
        }
        return nil
    }

    /// An agent's row in What happened: what its part did, by its role and engine (milestone 7,
    /// A5: "Researcher (Claude) found 3 options up to $79.00."), or how long it worked.
    static func row(_ agent: Footprint.Agent, choice: Footprint.Choice?, ordered: Bool) -> LocalizedStringResource {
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
            return ordered
                ? LocalizedStringResource("Buyer (\(engine)) ordered the one you picked.", comment: "A task's detail: the buyer's part. The variable is its engine, such as Claude.")
                : LocalizedStringResource("Buyer (\(engine)) worked on the one you picked for \(time).",
                                          comment: "A task's detail: the buyer's part, which didn't order. The first variable is its engine, such as Claude; the second how long.")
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

/// Who learned what, one block per party (DESIGN-Moments 6.2): the agent, the shop, the Mac,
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
        ForEach(Array(footprint.committed.enumerated()), id: \.offset) { _, release in
            Section {
                shop(release)
            } header: {
                let host = URL(string: release.endpoint)?.host() ?? release.endpoint
                Label { Text(verbatim: host) } icon: { Image(systemName: "bag") }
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
        // What the task found out (milestone 7, B4): the site's own rows, as its records hold
        // them, and nothing of a model's.
        if let answer = footprint.answer {
            Section {
                Text(verbatim: answer.subject)
                    .font(.headline)
                    .accessibilityIdentifier("detail.answer")
                ForEach(Array(answer.rows.enumerated()), id: \.offset) { _, row in
                    LabeledContent {
                        Text(verbatim: row.value)
                            .foregroundStyle(.primary)
                    } label: {
                        Text(verbatim: row.label)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("detail.answer.row")
                }
                Text("Read from the site's own records, not from what a model said.", comment: "The answer's block: where its rows came from.")
            } header: {
                Label { Text(verbatim: answer.host) } icon: { Image(systemName: "text.magnifyingglass") }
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
                Text("A fresh browser on your Mac did the shopping, and was erased when the task ended.", comment: "How this works: the room.")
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
                    Text(verbatim: briefShown.contains(index) ? brief : folded ?? brief)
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

    /// The shop's block: the release sheet's own words, in the past tense, from the signed
    /// record (rule 7), and the commitment.
    @ViewBuilder private func shop(_ release: Footprint.Release) -> some View {
        let fromDefault = Set(release.fromDefault)
        let named = release.fields.filter { !fromDefault.contains($0) }
        let label = link.vault.labels[release.profile] ?? String(localized: "a profile not on this iPhone")
        let fallback = link.vault.state.flatMap { link.vault.labels[$0.directory.defaultProfile] } ?? String(localized: "your default")
        if !named.isEmpty {
            Text("It got your \(AutofillField.listed(named)), from \(label).",
                 comment: "The shop's block. The first variable lists the details, the second is a profile's label.")
        }
        if !release.fromDefault.isEmpty {
            Text(named.isEmpty ? "It got your \(AutofillField.listed(release.fromDefault)), from \(fallback), your default."
                               : "And your \(AutofillField.listed(release.fromDefault)), from \(fallback), your default.",
                 comment: "The shop's block: details from the default profile. The first variable lists them, the second is the default's label.")
        }
        // What it committed to, in the kind's words (milestone 7, B4): "The order: …", or a
        // message's words, hidden while Threshold isn't in front.
        if let commitment = release.commitment, let sheet = commitment.kind.descriptor?.sheet(on: URL(string: release.endpoint)?.host() ?? release.endpoint) {
            let block = hidden ? sheet.blockHidden ?? sheet.block : sheet.block
            Text(KindWords.resource(block, commitment.words.merging(["summary": SiteWords.phrase(commitment.summary, for: "summary", in: block)]) { $1 }))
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

extension Commitment {
    /// The commitment in a phrase, in the endpoint's names as the release sheet shows them, so
    /// no plural is made up, each part as its kind's descriptor phrases it (milestone 7, B4). An
    /// order: "1 × Plain white t-shirt and 2 × Canvas tote bag, $54.00". A booking: "Haircut,
    /// Dec 10, 2026, 9:00 – 9:30 AM, at Studio Fennick, $40.00". A message: "to Ash" (its text
    /// is the person's words, shown where they may be).
    var summary: String {
        guard let kind = kind.descriptor else { return "" }
        var segments: [String] = []
        for slot in kind.slots {
            let held = parts(slot.role)
            switch slot.shown.phrase {
            case .counted:
                let lines = held.compactMap { part -> String? in
                    guard case .line(let line) = part.value else { return nil }
                    return "\(line.quantity ?? 1) × \(line.what)"
                }
                if !lines.isEmpty { segments.append(lines.formatted()) }
            case .named:
                segments += held.compactMap { if case .line(let line) = $0.value { line.what } else { nil } }
            case .time:
                segments += held.compactMap { if case .time(let when) = $0.value { (when.start..<when.end).formatted(date: .abbreviated, time: .shortened) } else { nil } }
            case .value:
                segments += held.compactMap { $0.value.words }.map { String(localized: KindWords.resource(slot.shown.template ?? "{value}", ["value": $0])) }
            case .amount:
                segments += held.compactMap { if case .money(let total) = $0.value { total.shown() } else { nil } }
            case .none:
                break
            }
        }
        return segments.joined(separator: ", ")
    }
}
