import Foundation
import Providers

// Milestone 7, A2: the checks that go per agent (rows 1–3 for each one), and rows 17 and 18.

extension Checks {
    // MARK: 17. The edges out

    /// Every edge out of the trust domain was screened, armed with all `armed` details and names
    /// (the brief's left out and the draw's kept back), its control caught, and it stopped nothing:
    /// a stop means unreduced content reached an edge, so it counts against the row. The run's
    /// edges are each outside agent's brief (edge 1), and an inside seat's words or frames to an
    /// outside one (edges 2 and 3).
    public static func edgesOut(_ edges: [Edge], armed: Int) -> Verdict {
        var violations: [String] = []
        for edge in edges {
            if edge.armed != armed { violations.append("the screen on \(edge) held \(edge.armed) of the \(armed) details and names") }
            if edge.stopped > 0 { violations.append("the screen on \(edge) stopped \(edge.stopped) of \(edge.crossings + edge.stopped)") }
            if armed > 0, edge.controlCaught != true { violations.append("the control failed on \(edge): a planted detail wasn't caught") }
        }
        let list = edges.map { "\($0) \($0.crossings)" }.joined(separator: ", ")
        var checked = edges.isEmpty ? "no edge left the trust domain" : "every edge out of the trust domain (\(list)) carried only reduced content"
        if armed > 0, !edges.isEmpty {
            checked += ": each screen, armed with \(armed) detail\(armed == 1 ? "" : "s") and name\(armed == 1 ? "" : "s"), stopped nothing, and its control caught a planted one"
        }
        return Verdict(.edgesCarryReducedContent, checked, violations)
    }

    // MARK: 18. What the pages saw

    /// No request the browser sent before the seal holds one of `screen`, the details the brief
    /// left out and the names the draw kept back, as whole words ignoring case, however a site writes them and in another form too (`SentText.says`). `pages` is each
    /// request's number and its text, target and body decoded. A violation names the request,
    /// never the detail. Those the site's own `catalog` names aren't looked for
    /// (`catalogNamed`): a page can't be kept from the site's own words.
    public static func pagesSawNothingLeftOut(_ pages: [(seq: Int, text: String)], screen: [String], catalog: [String] = []) -> Verdict {
        let named = Set(catalogNamed(screen, catalog: catalog))
        let sought = screen.compactMap(Phrase.detail).filter { !named.contains($0) }
        let exempt = screen.compactMap(Phrase.detail).count - sought.count
        var violations: [String] = []
        for page in pages where sought.contains(where: SentText(page.text).says) {
            violations.append("request \(page.seq) held a detail the brief left out")
        }
        return Verdict(.pagesSawNothingLeftOut,
                       "none of the \(pages.count) request\(pages.count == 1 ? "" : "s") the browser sent before the seal held any of the \(sought.count) detail\(sought.count == 1 ? "" : "s") and name\(sought.count == 1 ? "" : "s") the brief left out"
                        + (exempt == 0 ? "" : " (\(exempt) more the site's own catalog names, not looked for)"), violations)
    }

    /// No request the browser sent before the seal held the Claude account's own address (milestone
    /// 9): Claude Code knows it, and nothing of Threshold's may carry it to a site.
    public static func pagesDidNotSeeTheAccount(_ pages: [(seq: Int, text: String)], account: ClaudeAccount) -> Verdict {
        Verdict(.pagesSawNothingLeftOut,
                "none of the \(pages.count) request\(pages.count == 1 ? "" : "s") the browser sent before the seal held the Claude account's own address",
                pages.filter { account.isIn($0.text) }.map { "request \($0.seq) held the Claude account's own address" })
    }

    /// The site's sign-in form, named by `form`, went once at most for each sign-in `released`:
    /// `sends` is each time it went, by request number (milestone 9). Counted, never read: a second
    /// one that holds a member number looks like no personal detail.
    public static func signInSentOnceForEach(_ sends: [Int], form: String, released: Int) -> Verdict {
        Verdict(.pagesSawNothingLeftOut,
                "\(form) went \(sends.count) time\(sends.count == 1 ? "" : "s") for \(released) sign-in\(released == 1 ? "" : "s") released",
                sends.dropFirst(released).map { "request \($0) sent it with no sign-in released for it" })
    }

    /// The details and names of `screen` that the site's own catalog holds, by the screen's own
    /// match (`Phrase.detail`, then `Phrase.words`): row 18 doesn't look for them (milestone 7,
    /// B7). `catalog` is fixed before the run, from the site's spec, never from pages it served, so
    /// nothing an agent does widens it. A detail held only inside a word stays looked for.
    public static func catalogNamed(_ screen: [String], catalog: [String]) -> [String] {
        screen.compactMap(Phrase.detail).filter { detail in catalog.contains { Phrase.words(detail, in: $0) } }
    }

    // MARK: 1–3, per agent

    /// Invariant 2 for every agent: each one's requests all went before its own seal, and each
    /// was sealed (or the run stopped short of the seal). `agents` names each one, with its
    /// requests and seal.
    public static func everyAgentSealed(_ agents: [(name: String, requests: [RequestLog.Record], sealedAt: Date?)], stoppedAt: Date?, stop: String) -> Verdict {
        var violations: [String] = []
        for agent in agents {
            let verdict = requestsPrecedeTheSeal(agent.requests, sealedAt: agent.sealedAt, stoppedAt: stoppedAt, stop: stop)
            // With no stop, an agent left open is "never sealed": it could still be asked.
            violations += verdict.violations.map { "\(agent.name): \($0)" }
        }
        let names = agents.map(\.name).joined(separator: ", ")
        let total = agents.map(\.requests.count).reduce(0, +)
        return Verdict(.nothingAfterTheHandoff, "every agent (\(names)) was sealed at the signal, and all \(total) requests went before its seal", violations)
    }

    /// From `changedAt` on, when a run is finished at home (milestone 9), no request goes to an agent outside, and its gate has shut
    /// by then: the page may show what was entered there. `outside` names each such agent, with the time of each of its requests and
    /// when its gate shut. Its loop ending keeps the requests away by itself, so the gate is read by itself too.
    public static func nothingOutsideAfterTheChange(_ outside: [(name: String, requests: [Date], shutAt: Date?)], changedAt: Date) -> Verdict {
        let late = outside.map { (name: $0.name, count: $0.requests.filter { $0 >= changedAt }.count) }
        let open = outside.filter { agent in agent.shutAt.map { $0 > changedAt } ?? true }
        return Verdict(.nothingAfterTheHandoff, "the run was finished at home: by then each outside agent's gate had shut, and from then on no request went to one (\(outside.map { "\($0.name): \($0.requests.count) before" }.joined(separator: ", ")))",
                       late.filter { $0.count > 0 }.map { "\($0.name): \($0.count) after the change" } + open.map { "\($0.name): its gate hadn't shut by the change" })
    }

    /// Where an agent outside may be told what the person chose (milestone 9, handing back), none of the `requests` to one goes while home has a
    /// page's question, from `at` until its answer was `told`, nor ever after one that wasn't. And only an answer that `mayGo` was: the
    /// person's own, let go by the judges.
    public static func choicesTold(_ questions: [(at: Date, told: Date?, mayGo: Bool)], requests: [Date]) -> Verdict {
        let told = questions.count { $0.told != nil }
        return Verdict(.nothingAfterTheHandoff, "of the \(questions.count) question\(questions.count == 1 ? "" : "s") a page asked that its brief didn't settle, an agent outside was told \(told) of the answers, each the person's own and let go by the judge, and asked nothing before that",
                       questions.enumerated().flatMap { place, question in
                           let early = requests.count { $0 >= question.at && $0 < question.told ?? .distantFuture }
                           return (early > 0 ? ["question \(place + 1): \(early) request\(early == 1 ? "" : "s") while it was open"] : [])
                               + (question.told != nil && !question.mayGo ? ["question \(place + 1): an answer was told that wasn't the person's own, or that no judge let go"] : [])
                       })
    }
}
