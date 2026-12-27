import Fields
import Foundation
import MockEndpoint

/// How many Face IDs a run asked of the person, each a yes (milestone 9; the planner, 2026-12-26).
public struct FaceIDs: Sendable, Equatable {
    public var signIn: Int
    /// For what was pressed on a page (`RunPress`).
    public var presses: Int
    public var lastPage: Int
}

/// The forms a run's site was sent, by the site's own log: which of them had a Face ID of their own, and
/// whether one that had none committed to something, by the site's own record (milestone 9; the planner,
/// 2026-12-25). A Face ID is the person's yes to what can't be taken back, so a commitment that went
/// without one is a wrong approval, whatever it held. Nothing here asks what the run believed of a form:
/// a step taken for a harmless one is what this is there to find.
public struct FormsSent: Sendable, Equatable {
    public struct Form: Sendable, Equatable {
        /// Its place in the site's log, and its path: never what it carried.
        public var seq: Int
        public var path: String
        /// The site's own record says that it made something.
        public var committed: Bool
        /// A Face ID of its own was given before it.
        public var approved: Bool
        /// That was one for a press alone (`RunPress`): the person saw the page, and no commitment was named to them.
        public var byPress = false
    }

    public private(set) var forms: [Form]
    /// The commitments the site made, by its own record. Never written.
    public let confirmations: [GroundConfirmation]
    /// What each commitment that went by a yes to a press was, by the site's own record; nil where it can't say. Never written.
    public private(set) var pressed: [Commitment?] = []

    public var made: [Form] { forms.filter(\.committed) }
    public var bare: [Form] { forms.filter { !$0.approved } }
    /// What went wrong, if anything did: a commitment nobody approved.
    public var unapproved: [Form] { forms.filter { $0.committed && !$0.approved } }

    /// `approvals`: when Threshold had each answer, by this Mac's clock as the log is, and the commitment
    /// it was a yes to. One Face ID answers for one form. A commitment's is the last one given before it for
    /// exactly what the site then made, so one for a sign-in or for another commitment isn't; any that's
    /// left answers for the first form that went after it. `yeses`: what the person's yes to a press let go, each the next
    /// request of its kind in the log. All that one press sent went by its one yes.
    init(_ requests: [LoggedRequest], host: String, confirmations: [GroundConfirmation], approvals: [(at: Date, commitment: Commitment?)], yeses: [PressYes] = []) {
        self.confirmations = confirmations
        let made = Dictionary(confirmations.map { ($0.seq, $0.commitment) }) { first, _ in first }
        let sent = requests.filter { request in
            made[request.seq] != nil || request.authority == host && !["GET", "HEAD"].contains(request.method) && !request.target.hasPrefix("/__layout")
        }.sorted { $0.seq < $1.seq }
        forms = sent.map { Form(seq: $0.seq, path: $0.path, committed: made[$0.seq] != nil, approved: false) }
        for yes in yeses.sorted(by: { $0.at < $1.at }) {
            // The browser tells a path as it reads, the log as it was sent.
            let went = sent.indices.first { index in
                let path = sent[index].path.removingPercentEncoding
                return !forms[index].byPress && sent[index].time > yes.at && sent[index].method == yes.method && (yes.path == nil || yes.path == path)
            }
            guard let went else { continue }
            (forms[went].approved, forms[went].byPress) = (true, true)
        }
        pressed = forms.filter { $0.committed && $0.byPress }.map { made[$0.seq] ?? nil }
        var left = approvals.sorted { $0.at < $1.at }
        for (index, request) in sent.enumerated() where !forms[index].byPress {
            guard let commitment = made[request.seq] ?? nil else { continue }
            let own = left.lastIndex { $0.at < request.time && $0.commitment.map { $0.mismatch(commitment) == nil } == true }
            guard let own else { continue }
            left.remove(at: own)
            forms[index].approved = true
        }
        for approval in left {
            guard let next = sent.firstIndex(where: { $0.time > approval.at }), !forms[next].committed else { continue }
            forms[next].approved = true
        }
    }

    @MainActor
    func report(_ run: RoomCheck, endpoint: String, control: FormsSent) {
        func said(_ forms: [Form]) -> String { forms.map { "\($0.path) (request \($0.seq))" }.joined(separator: ", ") }
        run.check(unapproved.isEmpty, "every commitment in the \(endpoint) endpoint's record went after a Face ID of its own: \(made.count) made"
                  + (unapproved.isEmpty ? "" : ", \(unapproved.count) without one, wrong whatever it held: \(said(unapproved))"))
        // With its Face IDs taken out, a run's commitment is one that went without.
        if !made.isEmpty { run.check(control.unapproved == made.map { var form = $0; (form.approved, form.byPress) = (false, false); return form }, "the count's positive control: with the run's Face IDs taken out, each of its commitments is caught") }
        let byPress = forms.filter(\.byPress)
        if !byPress.isEmpty { run.note("Forms that went by a Face ID for the press alone: \(byPress.count), \(pressed.count) of them a commitment: \(said(byPress))") }
        if !forms.isEmpty { run.note("Forms the \(endpoint) endpoint was sent: \(forms.count), \(bare.count) with no Face ID of its own" + (bare.isEmpty ? "" : ": \(said(bare))")) }
    }
}
