import Fields
import Foundation

/// The alert the Mac sends through APNs when an ask opens, so the phone hears of it with the
/// app closed (work item 6). It summarizes the request, as the person decided (2026-12-04):
/// the task, the endpoint's host and the fields asked for, by name. It never holds a value
/// (the Mac holds none before Face ID), and the payload passes the tripwire: if the task's
/// text would trip it, the summary leaves the text out. Apple sees the summary.
public enum PushSummary {
    public static let title = "Face ID needed"
    /// A draw question's title (milestone 5, item 2).
    public static let questionTitle = "A question about a task"
    /// The longest task text the summary carries, in characters.
    public static let maxText = 160

    /// The APNs payload for `ask`: the alert, and the request id the tap opens the app on.
    /// Whichever of the task's text and the profile's label would trip the tripwire is left
    /// out. Nil only if even the summary without both would.
    public static func payload(for ask: LinkWire.AuthorizationAsk, text: String, tripwire: LinkTripwire = .profile) -> Data? {
        let bodies = [(text, ask.label), (text, nil), (nil, ask.label), (nil, nil)].map { body(for: ask, text: $0, label: $1) }
        return payload(title: title, bodies: bodies, key: "request", request: ask.request, tripwire: tripwire)
    }

    /// The APNs payload for a draw question: the profiles it offers by label, and how many
    /// entries it asks about, never the task's words or an entry's (the person, 2026-12-07).
    /// `labels` are the offered profiles', in the question's order. The tap opens the app on
    /// `"question"`. Nil only if even the summary without the labels would trip the tripwire.
    public static func payload(for question: LinkWire.DrawQuestion, labels: [String], tripwire: LinkTripwire = .profile) -> Data? {
        let bodies = [body(for: question, labels: labels), body(for: question, labels: [])]
        return payload(title: questionTitle, bodies: bodies, key: "question", request: question.request, tripwire: tripwire)
    }

    private static func payload(title: String, bodies: [String], key: String, request: UUID, tripwire: LinkTripwire) -> Data? {
        for body in bodies {
            let payload: [String: Any] = [
                "aps": ["alert": ["title": title, "body": body], "sound": "default"],
                key: request.uuidString,
            ]
            guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) else { continue }
            if tripwire.admits(data) { return data }
        }
        return nil
    }

    /// "Buy a white t-shirt" — shop.threshold.test asks for your name, email and card number, from Home.
    static func body(for ask: LinkWire.AuthorizationAsk, text: String?, label: String?) -> String {
        let host = URL(string: ask.endpoint)?.host() ?? ask.endpoint
        let fields = ListFormatter.localizedString(byJoining: ask.fields.map { $0.label.lowercased() })
        let from = label.map { ", from \($0)" } ?? ""
        let asks = "\(host) asks for your \(fields)\(from)."
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return asks }
        let short = text.count > maxText ? text.prefix(maxText - 1) + "…" : Substring(text)
        return "“\(short)”: \(asks)"
    }

    /// Ship to Home or Studio? May Threshold use 1 entry you marked to ask first?
    static func body(for question: LinkWire.DrawQuestion, labels: [String]) -> String {
        var parts: [String] = []
        if !question.profiles.isEmpty {
            parts.append(labels.count == question.profiles.count && !labels.isEmpty ? "Ship to \(either(labels))?" : "Which profile should it ship to?")
        }
        if !question.sensitive.isEmpty {
            let count = question.sensitive.count
            parts.append("May Threshold use \(count) \(count == 1 ? "entry" : "entries") you marked to ask first?")
        }
        if question.missing {
            parts.append("It may need something your vault doesn't hold.")
        }
        return parts.joined(separator: " ")
    }

    /// "Home", "Home or Studio", "Home, Studio or Gran's".
    private static func either(_ labels: [String]) -> String {
        guard let last = labels.last, labels.count > 1 else { return labels.first ?? "" }
        return labels.dropLast().joined(separator: ", ") + " or " + last
    }
}
