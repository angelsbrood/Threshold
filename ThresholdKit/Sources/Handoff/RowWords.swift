/// The words a page puts beside a box and not in its label, above all what it costs (milestone 9; the planner, 2026-12-26):
/// whoever approves has to see them with it, as the site has them.
///
/// Which words are a box's is told by the page's structure and by where it draws them, never by what they say: a part of the
/// page that holds this box and no other is its row, and so is the line it's drawn on, with what stands right under it. Where
/// a line holds several boxes, it's cut where the boxes stand: what's drawn after each up to the next one is its own, or what's
/// drawn before each where the line begins with words and ends with a box, and what stands under them is that of the box it
/// stands under. Where that leaves a box without words, or the line has some at both its ends, code can't tell whose they are,
/// and each box has all of the line's.
enum RowWords {
    /// The most characters a part of the page may hold to be a box's row whole. In a longer one only its line counts, and
    /// what stands right under it.
    static let longest = 160

    /// `rowsOf(form)(e, said, isTold)`: `said`, the words `e` is called by, with those of its row. Nothing is added to a box with
    /// no words of its own: nobody could tell what those beside it say of it. `isTold` when `said` has what describes the
    /// box (`aria-describedby`) in it already. The page is read at the first one asked for. Needs `words`.
    /// `isShared(e)`: whether code can't tell which of the words beside `e` are its own and which another box's.
    /// Without `isOn`, a box is called what it says and nothing more, as before.
    static func script(_ isOn: Bool = true) -> String { isOn ? reading : "const rowsOf = form => (e, said) => said;" }

    private static let reading = """
        const rowsOf = form => {
          let its = null;
          const read = () => its ??= readRows(form), rows = (e, said, isTold) => said ? read()(e, said, isTold) : said;
          return Object.assign(rows, {isShared: e => read().isShared(e)});
        };
        const readRows = form => {
          // A box can be a form's without standing in it.
          const root = [...form.elements].every(e => form.contains(e)) ? form : document.body;
          const boxes = [...root.querySelectorAll('input:not([type=hidden], [type=submit], [type=button], [type=reset], [type=image]), select, textarea, [aria-checked]')]
            .filter(b => b.matches('input') || !b.querySelector('input'));
          const by = (b, name) => words(b.getAttribute(name)).split(' ').map(id => document.getElementById(id)).filter(e => e);
          const names = new Map(boxes.map(b => [b, [b, ...(b.labels ?? []), ...by(b, 'aria-labelledby')]])), tells = new Map(boxes.map(b => [b, by(b, 'aria-describedby')]));
          const drawn = rects => [...rects].filter(r => r.width > 0 && r.height > 0);
          const places = new Map(boxes.map(b => [b, [b, ...(b.labels ?? [])].flatMap(e => drawn(e.getClientRects()))]));
          const onLine = (r, s) => Math.min(r.bottom, s.bottom) - Math.max(r.top, s.top) > Math.min(r.height, s.height) / 2;
          const within = new Map(), held = e => { if (!within.has(e)) within.set(e, boxes.filter(b => e.contains(b))); return within.get(e); };
          const texts = [], walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
          for (let t = walker.nextNode(); t; t = walker.nextNode()) {
            const on = t.parentElement;
            if (!words(t.data) || on.closest('button, [role=button], script, style, template, noscript, option, select, textarea, legend')
                || !on.checkVisibility({opacityProperty: true, visibilityProperty: true})) continue;
            const range = document.createRange();
            range.selectNodeContents(t);
            const rects = drawn(range.getClientRects());
            if (!rects.length) continue;
            const of = map => boxes.filter(b => map.get(b).some(e => e.contains(t)));
            let around = on;
            while (around !== root && !held(around).length) around = around.parentElement;
            texts.push({text: t.data, rects, on: [], named: of(names), told: of(tells), own: around !== root && held(around).length === 1 ? held(around)[0] : null});
          }
          // Words with a row of their own are read against its box alone; those nobody's row holds by itself, against every box.
          const loose = texts.filter(t => !t.named.length && !t.told.length), near = t => t.own ? [t.own] : boxes;
          for (const t of loose) t.on = near(t).filter(b => places.get(b).some(r => t.rects.some(s => onLine(r, s))));
          // What stands right under a line, and on no other box's, goes with it, line after line.
          for (let grown = true; grown;) {
            grown = false;
            for (const t of loose) if (!t.on.length) {
              const top = Math.min(...t.rects.map(r => r.top)), isUnder = r => Math.abs(top - r.bottom) < t.rects[0].height / 2;
              t.on = near(t).filter(b => [...places.get(b), ...loose.filter(f => f.on.includes(b)).flatMap(f => f.rects)].some(isUnder));
              grown ||= t.on.length > 0;
            }
          }
          // Whose each word of a line with several boxes is, or null where the way it's drawn doesn't say it of every one.
          const cut = first => {
            const all = new Set([first]);
            for (let more = true; more;) { const n = all.size; for (const t of loose) if (t.on.some(b => all.has(b))) t.on.forEach(b => all.add(b)); more = all.size > n; }
            const ends = rects => ({left: Math.min(...rects.map(r => r.left)), right: Math.max(...rects.map(r => r.right))});
            const zones = [...all].map(b => ({b, ...ends(places.get(b))})).sort((a, b) => a.left - b.left);
            if (zones.some((z, i) => i && zones[i - 1].right > z.left + 1)) return null;
            const drawnAt = t => ({t, ...ends(t.rects), beside: zones.some(z => places.get(z.b).some(r => t.rects.some(s => onLine(r, s))))});
            const its = loose.filter(t => t.on.some(b => all.has(b))).map(drawnAt), line = [...its, ...texts.filter(t => t.told.some(b => all.has(b))).map(drawnAt)].filter(t => t.beside);
            const isBefore = line.some(t => t.right <= zones[0].left + 1), isAfter = line.some(t => t.left >= zones.at(-1).right - 1);
            if (line.length && isBefore === isAfter) return null;
            const whose = new Map();
            for (const t of its) {
              const i = !t.beside ? zones.findLastIndex(z => z.left <= t.left + 1) : isAfter ? zones.findLastIndex(z => z.right <= t.left + 1) : zones.findIndex(z => z.left >= t.right - 1);
              const fits = i >= 0 && (t.beside && isBefore ? i === 0 || zones[i - 1].right <= t.left + 1 : i === zones.length - 1 || t.right <= zones[i + 1].left + 1);
              if (!fits || (t.t.own && t.t.own !== zones[i].b)) return null;
              whose.set(t.t, zones[i].b);
            }
            return [...all].every(b => [...whose.values()].includes(b) || texts.some(t => t.told.includes(b))) ? whose : null;
          };
          const joined = list => words(list.map(t => t.text).join(' '));
          const rowOf = (e, isTold) => {
            const isRow = joined(loose.filter(t => t.own === e)).length <= \(longest);
            const all = texts.filter(t => t.on.includes(e) || (isRow && loose.includes(t) && t.own === e) || (!isTold && t.told.includes(e)));
            const whose = all.some(t => t.on.some(b => b !== e)) ? cut(e) : null, its = whose ? all.filter(t => (whose.get(t) ?? e) === e) : all;
            const others = new Set(whose ? [] : its.flatMap(t => t.on).filter(b => b !== e)), isOf = b => b === e || others.has(b);
            return {row: joined(others.size ? texts.filter(t => its.includes(t) || t.on.some(isOf) || t.named.some(isOf)) : its), isShared: others.size > 0};
          };
          return Object.assign((e, said, isTold) => {
            const {row, isShared} = rowOf(e, isTold);
            if (!row || said.includes(row)) return said;
            if (isShared) return said + ' (' + row + ')';
            return row.includes(said) ? row : said + (/\\p{P}$/u.test(said) ? ' ' : ', ') + row;
          }, {isShared: e => rowOf(e, true).isShared});
        };
        """
}
