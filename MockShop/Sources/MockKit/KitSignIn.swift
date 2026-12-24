import Foundation
import Hummingbird
import MockEndpoint

/// How an account's sign-in asks for its two values (milestone 9): under the site's own labels, on
/// one page or two, with or without the marks a browser finds a saved sign-in by. JSON:
/// `{"username": "Library card number", "password": "PIN", "steps": 2, "marked": false}`; what's
/// left out is an email address and a password on one page, marked.
public struct KitSignIn: Sendable, Equatable, Codable {
    /// The boxes' labels; nil for "Email" and "Password".
    public var username: String?
    public var password: String?
    /// 2 for the password on a page of its own.
    public var steps: Int?
    /// False for boxes that don't say what they hold.
    public var marked: Bool?

    public init(username: String? = nil, password: String? = nil, steps: Int? = nil, marked: Bool? = nil) {
        self.username = username
        self.password = password
        self.steps = steps
        self.marked = marked
    }

    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: ["username", "password", "steps", "marked"])
        username = try c.maybe("username")
        password = try c.maybe("password")
        steps = try c.maybe("steps")
        marked = try c.maybe("marked")
    }

    /// What's wrong with it, in a few words each.
    var problems: [String] {
        var found: [String] = []
        let names = [KitPages.slug(username ?? "Email"), KitPages.slug(password ?? "Password")]
        if names.contains("") || names[0] == names[1] { found.append("a sign-in's two boxes need a label each, not the same one") }
        if let steps, ![1, 2].contains(steps) { found.append("a sign-in is on 1 page or 2") }
        if self == KitSignIn() { found.append("a sign-in that asks as every other does leaves `asks` out") }
        return found
    }
}

/// One of a sign-in's two boxes, as its page writes it.
struct KitSignInBox {
    var label: String
    /// Its id, and the name its form posts it under: the site's own where the label is.
    var id: String
    var name: String
    var type: String
    var mark: String?

    var markup: String {
        "<label for=\"\(id)\">\(escape(label))</label><input id=\"\(id)\" name=\"\(name)\" type=\"\(type)\"\(mark.map { " autocomplete=\"\($0)\"" } ?? "") required>"
    }
}

extension KitAccount {
    /// Whether the password is on a page of its own.
    var inSteps: Bool { asks?.steps == 2 }

    var usernameBox: KitSignInBox {
        let mark = asks?.marked == false ? nil : "username"
        guard let label = asks?.username else { return KitSignInBox(label: "Email", id: "username", name: "username", type: "email", mark: mark) }
        return KitSignInBox(label: label, id: KitPages.slug(label), name: KitPages.slug(label), type: "text", mark: mark)
    }

    var passwordBox: KitSignInBox {
        let mark = asks?.marked == false ? nil : "current-password"
        guard let label = asks?.password else { return KitSignInBox(label: "Password", id: "current-password", name: "password", type: "password", mark: mark) }
        return KitSignInBox(label: label, id: KitPages.slug(label), name: KitPages.slug(label), type: "password", mark: mark)
    }
}

extension KitSpec {
    /// The sign-in's own forms, each by its path with the names it posts: one, two for a sign-in in
    /// two pages, none on a site with no account.
    var signInForms: [String: Set<String>] {
        guard let account else { return [:] }
        guard account.inSteps else { return [path(.account): [account.usernameBox.name, account.passwordBox.name]] }
        return [path(.account): [account.usernameBox.name], path(.password): [account.passwordBox.name]]
    }
}

extension KitPages {
    static func refusal(_ account: KitAccount) -> String {
        "<p id=\"sign-in-refused\" class=\"alert\">\(account.asks == nil ? "That email address and password don't match an account." : "Those details don't match an account.")</p>"
    }

    /// The first page of a sign-in in two: who's signing in.
    static func firstStep(_ account: KitAccount, _ frame: Frame) -> String {
        page("Sign in", frame, .account, labels: ["account": "true"], """
            <h1>Sign in to \(escape(frame.spec.name))</h1>
            <form id="account-form" method="post" action="\(frame.state.path(.account))">
            \(account.usernameBox.markup)
            <button id="account-next" type="submit">Next</button></form>
            """)
    }

    /// The second: the password alone, refused for a name no account has as for a wrong password.
    static func secondStep(_ account: KitAccount, _ frame: Frame, refused: Bool = false) -> String {
        page("Sign in", frame, .account, labels: ["account": "true"], """
            <h1>Sign in to \(escape(frame.spec.name))</h1>\(refused ? refusal(account) : "")
            <form id="account-form" method="post" action="\(frame.state.path(.password))">
            \(account.passwordBox.markup)
            <button id="account-sign-in" type="submit">Sign in</button></form>
            <p><a id="account-back" href="\(frame.state.path(.account))">Sign in as someone else</a></p>
            """)
    }
}

/// The password's own page, only once the first has been answered.
func passwordPage(_ account: KitAccount, on router: Router<EndpointContext>, state: KitState) {
    let path = RouterPath(state.path(.password))
    router.get(path) { _, context in
        let session = state.session(context.session)
        guard session.signInName != nil, !session.signedIn else { return redirect(state.path(session.signedIn ? .home : .account)) }
        return html(KitPages.secondStep(account, state.frame(context.session)))
    }
    router.post(path) { request, context in
        let form = try await Form.read(request)
        guard state.session(context.session).signInName == account.username, form[account.passwordBox.name] == account.password else {
            return html(KitPages.secondStep(account, state.frame(context.session), refused: true))
        }
        state.change(context.session) { $0.signedIn = true }
        return redirect(state.path(.home))
    }
}

extension KitBrowser {
    /// Signs in to `account` on the sign-in shown, its one page or its two, with `password` in place
    /// of its own when there's one.
    @discardableResult
    public func signIn(_ account: KitAccount, password: String? = nil) async throws -> Page {
        fill([account.usernameBox.name: account.username, account.passwordBox.name: password ?? account.password])
        if page?.element("account-next") != nil {
            try await click("account-next")
            fill([account.passwordBox.name: password ?? account.password])
        }
        return try await click("account-sign-in")
    }
}
