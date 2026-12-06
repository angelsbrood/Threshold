import Fields
import Foundation

/// The alert the Mac sends through APNs when an ask opens, so the phone hears of it with the
/// app closed (work item 6). It summarizes the request, as the person decided (2026-12-04):
/// the task, the endpoint's host and the fields asked for, by name. It never holds a value
/// (the Mac holds none before Face ID), and the payload passes the tripwire: if the task's
/// text would trip it, the summary leaves the text out. Apple sees the summary.
public enum PushSummary {
    public static let title = "Face ID needed"
    /// The longest task text the summary carries, in characters.
    public static let maxText = 160

    /// The APNs payload for `ask`: the alert, and the request id the tap opens the app on.
    /// Nil only if even the summary without the task's text would trip the tripwire.
    public static func payload(for ask: LinkWire.AuthorizationAsk, text: String, tripwire: LinkTripwire = .profile) -> Data? {
        for body in [body(for: ask, text: text), body(for: ask, text: nil)] {
            let payload: [String: Any] = [
                "aps": ["alert": ["title": title, "body": body], "sound": "default"],
                "request": ask.request.uuidString,
            ]
            guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) else { continue }
            if tripwire.admits(data) { return data }
        }
        return nil
    }

    /// "Buy a white t-shirt" — shop.threshold.test asks for your name, email and card number.
    static func body(for ask: LinkWire.AuthorizationAsk, text: String?) -> String {
        let host = URL(string: ask.endpoint)?.host() ?? ask.endpoint
        let fields = ListFormatter.localizedString(byJoining: ask.fields.map { $0.label.lowercased() })
        let asks = "\(host) asks for your \(fields)."
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return asks }
        let short = text.count > maxText ? text.prefix(maxText - 1) + "…" : Substring(text)
        return "“\(short)”: \(asks)"
    }
}
