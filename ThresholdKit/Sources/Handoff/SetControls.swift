import CleanRoom

/// Reads what a form has set, in the page (`AlreadySet`).
enum SetControls {
    /// A page's words for a control, `label(e)`: its label's, else what the page tells a screen reader, less those of any
    /// control inside it.
    static let wording = """
        const words = text => (text ?? '').replace(/\\s+/g, ' ').trim();
        const own = node => {
          const copy = node.cloneNode(true);
          copy.querySelectorAll('input, select, textarea, button, script, style, template').forEach(e => e.remove());
          return words(copy.textContent);
        };
        const named = ids => words(words(ids).split(' ').map(id => document.getElementById(id)).filter(e => e).map(own).join(' '));
        const said = e => named(e.getAttribute('aria-labelledby')) || words(e.getAttribute('aria-label'));
        const label = e => words([...(e.labels ?? [])].map(own).join(' ')) || said(e) || words(e.getAttribute('title')) || words(e.getAttribute('placeholder'));
        """

    /// Everything the form has set but its hidden inputs, in order: its own controls, wherever on the
    /// page they are and whether or not they're shown, since a site often hides the real box and draws
    /// its own; then the boxes it draws that state they're on (`aria-checked`) and hold no real one. A
    /// disabled control isn't sent. The words are the page's: a control's label, else what the page
    /// tells a screen reader, less those of any control inside it, and `rowWords` adds those beside it. A box for a detail of the person's,
    /// by its type or its token, says only that it holds one.
    ///
    /// Then what the form would send that none of them is, as the browser itself has it: a site's own
    /// component, or an entry its script adds as the form is sent. By name alone, each a thing set
    /// with no words. The browser is asked first, since asking lets the page's script act.
    static func ofForm(rowWords: Bool) -> String { """
        function() {
          const sent = [...new Set(new FormData(this).keys())];
          \(wording)
          \(RowWords.script(rowWords))
          const heading = e => {
            const group = e.parentElement?.closest('[role=radiogroup], [role=group], fieldset');
            const legend = group?.querySelector(':scope > legend');
            return group ? (legend ? own(legend) : '') || said(group) : '';
          };
          const isOn = (e, place, type, group, name) => group ? {place, type, state: 'chosen', label: heading(e), words: name} : {place, type, state: 'on', label: name};
          const controls = (\(DevToolsFormPage.controlsOfForm)).call(this);
          const read = rows => controls.flatMap((e, place) => {
            const type = e.type;
            if (e.matches(':disabled') || ['hidden', 'submit', 'button', 'reset', 'image', 'file'].includes(type)) return [];
            if (type === 'checkbox' || type === 'radio') return e.checked ? [isOn(e, place, type, type === 'radio', rows(e, label(e)))] : [];
            if (e instanceof HTMLSelectElement) {
              return [...e.selectedOptions].filter(o => o.value !== '' && !o.disabled).map(o => ({place, type, state: 'chosen', label: rows(e, label(e)), words: words(o.text)}));
            }
            if (words(e.value) === '') return [];
            const token = words(e.getAttribute('autocomplete')).toLowerCase();
            const isDetail = ['email', 'tel', 'password'].includes(type) || !['', 'on', 'off'].includes(token);
            return [isDetail ? {place, type, state: 'detail', label: label(e)} : {place, type, state: 'holds', label: rows(e, label(e)), words: e.value.trim()}];
          }).concat(drawn.map(e => {
            const role = words(e.getAttribute('role'));
            return isOn(e, null, role, role === 'radio' || role === 'menuitemradio', rows(e, said(e) || own(e)));
          }));
          const drawn = [...this.querySelectorAll('[aria-checked=true]:not(input):not([aria-disabled=true])')].filter(e => !e.querySelector('input'));
          // A box can send the direction of its words too, under a name of its own.
          const known = [...controls, ...(\(FormMethod.buttonsOfForm)).call(this), ...drawn].flatMap(e => [e.getAttribute('name'), e.getAttribute('dirname')]);
          const unread = sent.filter(name => name === '' || !known.includes(name));
          // Each beside the same without the row's words, where they make a difference.
          const set = read(rowsOf(this)), bare = read((e, said) => said);
          return set.map((one, i) => one.label === bare[i].label && one.words === bare[i].words ? one : {...one, own: {label: bare[i].label, words: bare[i].words}}).concat(unread.map(() => ({place: null, type: '', state: 'on', label: ''})));
        }
        """ }

    /// One of them, as the page gave it, with the handle of the control among `controls` it is.
    static func read(_ described: JSONValue, controls: [FormControl]) throws -> AlreadySet {
        func state(_ said: JSONValue) throws -> AlreadySet.State {
            let words = said["words"]?.string ?? ""
            return switch described["state"]?.string {
            case "on": .on
            case "chosen": .chosen(words)
            case "holds": .holds(words)
            case "detail": .detail
            default: throw FillerPageError(description: "a control's state couldn't be read")
            }
        }
        // One the page has added since the form was read has no handle yet, and is nobody's to fill.
        let control = described["place"]?.int.flatMap { controls.indices.contains($0) ? controls[$0].id : nil }
        return try AlreadySet(control: control, type: described["type"]?.string ?? "", label: described["label"]?.string ?? "", state: state(described),
                              own: described["own"].map { try AlreadySet.Own(label: $0["label"]?.string ?? "", state: state($0)) })
    }
}
