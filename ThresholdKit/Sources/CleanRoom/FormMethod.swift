/// How the browser would send a form (milestone 9): the filler and the outline's sign-in both read
/// it here, so neither puts anything of the person's in a form that would send it in an address.
public enum FormMethod: Sendable, Equatable {
    /// As a request that can change something: what a commitment or a sign-in is sent by.
    case post
    /// As a query, which asks for a page and commits to nothing: a search box's.
    case get
    /// Not at all: it closes its dialog.
    case dialog
    /// By GET, since nothing else is written. But a script in the page may send it itself, as
    /// many do, and the page doesn't say whether one does.
    case unstated

    /// The method a page states, or none: nil, or a word the standard doesn't know.
    public init(stated: String?) {
        switch stated?.lowercased() {
        case "post": self = .post
        case "get": self = .get
        case "dialog": self = .dialog
        default: self = .unstated
        }
    }
}

// The page's side: functions a browser runs, which read its own properties, never its words.
extension FormMethod {
    /// Of a form: the method the browser would send it by, or null for one the page doesn't state;
    /// the browser says GET for that too. Read by the prototype's getter, since a control named
    /// "method" hides the form's own.
    public static let ofForm = """
        function() {
          const method = Object.getOwnPropertyDescriptor(HTMLFormElement.prototype, 'method').get.call(this);
          return method === 'get' && (this.getAttribute('method') ?? '').toLowerCase() !== 'get' ? null : method;
        }
        """

    /// Of a form: its submit buttons, wherever they are on the page. `elements` leaves out an image.
    public static let buttonsOfForm = """
        function() {
          return [...this.getRootNode().querySelectorAll('button, input')].filter(e => e.form === this && (e.type === 'submit' || e.type === 'image'));
        }
        """

    /// Of a list of buttons: each one's own method, which overrides its form's, or null for none.
    public static let ofButtons = """
        function() { return this.map(e => e.formMethod || null); }
        """
}
