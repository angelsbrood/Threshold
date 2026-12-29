import Foundation

/// The page's side of the reader. It runs in a script world of its own, where the site's scripts can
/// neither see it nor change what it finds, and in one go, so nothing moves while it reads.
///
/// Only what a person could see goes in. A word counts as seen when the browser itself, asked what's at
/// its place, finds it there with nothing solid over it, large enough and in a colour that stands out.
enum PageScript {
    static let world = "threshold"

    /// Everything both the reading and the deeds need, kept in the world as `threshold`.
    static let shared = #"""
        (() => {
          if (globalThis.threshold) return;
          const squeezed = words => (words ?? '').replace(/\s+/g, ' ').trim();
          const smallestText = 5, smallestPicture = 32;

          // Colours, whatever they're written in, by painting one.
          const pixel = new OffscreenCanvas(1, 1).getContext('2d', {willReadFrequently: true}), painted = new Map();
          const rgba = colour => {
            if (!painted.has(colour)) {
              pixel.clearRect(0, 0, 1, 1);
              pixel.fillStyle = colour;
              pixel.fillRect(0, 0, 1, 1);
              const [r, g, b, a] = pixel.getImageData(0, 0, 1, 1).data;
              painted.set(colour, [r, g, b, a / 255]);
            }
            return painted.get(colour);
          };
          const opacityOf = e => { let all = 1; for (; e; e = e.parentElement ?? e.getRootNode().host) all *= Number(getComputedStyle(e).opacity); return all; };
          const isSolid = e => {
            const style = getComputedStyle(e);
            if (opacityOf(e) < 0.5) return false;
            return style.backgroundImage !== 'none' || rgba(style.backgroundColor)[3] > 0.5 || e.matches('img, video, canvas, iframe, embed, object');
          };
          // Whether words of `e` stand out from what's behind them.
          const standsOut = (e, behind) => {
            const style = getComputedStyle(e), [r, g, b, a] = rgba(style.webkitTextFillColor || style.color), ink = a * opacityOf(e);
            const back = behind.find(isSolid), its = back ? getComputedStyle(back) : null;
            if (its && its.backgroundImage !== 'none') return ink > 0.15 || its.backgroundClip === 'text' || its.webkitBackgroundClip === 'text';
            if (ink < 0.15) return false;
            const [x, y, z] = its ? rgba(its.backgroundColor) : [255, 255, 255];
            return ink * (Math.abs(r - x) + Math.abs(g - y) + Math.abs(b - z)) > 30;
          };

          // Scrolls what holds it, as a person would, so it can be asked for. `restore` puts everything back.
          let moved = new Map(), stood = null;
          const bring = (e, rect) => {
            let r = rect();
            if (r.top < innerHeight * 0.05 || r.bottom > innerHeight * 0.95 || r.left < 0 || r.right > innerWidth)
              scrollTo({top: scrollY + r.top - innerHeight / 3, left: scrollX + Math.min(0, r.left) + Math.max(0, r.right - innerWidth), behavior: 'instant'});
            for (let a = e.parentElement; a && a !== document.body && a !== document.documentElement; a = a.parentElement) {
              if (a.scrollHeight <= a.clientHeight && a.scrollWidth <= a.clientWidth) continue;
              const style = getComputedStyle(a), its = a.getBoundingClientRect();
              r = rect();
              const down = /auto|scroll/.test(style.overflowY) && (r.top < its.top || r.bottom > its.bottom), across = /auto|scroll/.test(style.overflowX) && (r.left < its.left || r.right > its.right);
              if (!down && !across) continue;
              if (!moved.has(a)) moved.set(a, [a.scrollLeft, a.scrollTop]);
              if (down) a.scrollTo({top: a.scrollTop + r.top - its.top - a.clientHeight / 3, behavior: 'instant'});
              if (across) a.scrollTo({left: a.scrollLeft + r.left - its.left, behavior: 'instant'});
            }
            return rect();
          };
          const restore = () => { for (const [e, [left, top]] of moved) e.scrollTo({left, top, behavior: 'instant'}); moved = new Map(); if (stood) scrollTo({left: stood[0], top: stood[1], behavior: 'instant'}); stood = null; };

          // Whether `e` is what's seen at this point of the window.
          const isAt = (e, x, y, inWords) => {
            const root = e.getRootNode(), stack = (root.elementsFromPoint ? root : document).elementsFromPoint(x, y);
            let own = e;
            while (own && !stack.includes(own) && getComputedStyle(own).display === 'contents') own = own.parentElement;
            const at = stack.indexOf(own);
            if (at < 0 || stack.slice(0, at).some(isSolid)) return false;
            return !inWords || standsOut(e, stack.slice(at));
          };
          const across = [0.5, 0.05, 0.95];
          const isShown = e => getComputedStyle(e).display === 'contents' || e.checkVisibility({visibilityProperty: true, opacityProperty: true});
          // A box, a button or a picture.
          const isSeen = (e, least = 4) => {
            if (!isShown(e)) return false;
            const r = bring(e, () => e.getBoundingClientRect());
            if (r.width < least || r.height < least) return false;
            const top = Math.max(r.top, 1), bottom = Math.min(r.bottom, innerHeight - 1), left = Math.max(r.left, 1), right = Math.min(r.right, innerWidth - 1);
            return across.some(u => [0.5, 0.2, 0.8].some(v => isAt(e, left + (right - left) * u, top + (bottom - top) * v, false)));
          };
          const seenOf = (range, e) => {
            const pieces = [...range.getClientRects()].filter(r => r.width > 0 && r.height > 0);
            if (!pieces.length) return [];
            return pieces.slice(0, 40).flatMap((_, i) => {
              const r = bring(e, () => [...range.getClientRects()].filter(r => r.width > 0 && r.height > 0)[i] ?? pieces[i]);
              if (r.height < smallestText) return [false];
              return across.map(u => isAt(e, r.left + r.width * u, r.top + r.height / 2, true));
            });
          };
          // The words of a text that can be seen: all of it, none of it, or those of a cut-off one that show.
          const seenWords = node => {
            const e = node.parentElement ?? node.getRootNode().host;
            if (!e || !node.data.trim() || !isShown(e)) return '';
            if (parseFloat(getComputedStyle(e).fontSize) < smallestText) return '';
            const range = document.createRange();
            range.selectNodeContents(node);
            const seen = seenOf(range, e);
            if (seen.length <= 120 && seen.every(Boolean)) return seen.length ? node.data : '';
            if (!seen.some(Boolean)) return '';
            return [...node.data.matchAll(/\S+\s*/g)].filter(word => {
              range.setStart(node, word.index);
              range.setEnd(node, word.index + word[0].trimEnd().length);
              return seenOf(range, e)[0] ?? false;
            }).map(word => word[0]).join('');
          };

          const boxes = 'textarea, [contenteditable=""], [contenteditable=true], [role=textbox], [role=searchbox], input:not([type=hidden], [type=submit], [type=button], [type=reset], [type=image], [type=checkbox], [type=radio], [type=file])';
          const buttons = 'button, summary, input[type=submit], input[type=button], input[type=reset], input[type=image], [role=button], [role=menuitem], [role=tab]';
          const links = 'a[href], area[href], [role=link]', ticks = 'input[type=checkbox], [role=checkbox], [role=switch]', answers = 'input[type=radio], [role=radio], [role=option]';
          const pictures = 'img, svg, canvas, video, iframe, [role=img]';
          const kindOf = e => {
            if (e.matches(boxes) && !e.parentElement?.closest('[contenteditable=""], [contenteditable=true]')) return 'box';
            if (e.matches(ticks)) return 'tick';
            if (e.matches(answers)) return 'choice';
            if (e.matches('select')) return 'select';
            if (e.matches(buttons)) return 'button';
            if (e.matches(links)) return 'link';
            if (e.matches('input[type=file]')) return 'file';
            // What the page shows a hand over, whatever it's made of.
            if (!e.matches('label, html, body') && !e.closest('label') && getComputedStyle(e).cursor === 'pointer' && getComputedStyle(e.parentElement ?? e).cursor !== 'pointer') return 'button';
            return null;
          };
          const childrenOf = e => e.matches('slot') && e.assignedNodes().length ? e.assignedNodes() : (e.shadowRoot ?? e).childNodes;
          const skipped = 'script, style, template, noscript, datalist, option, select, textarea';
          const isInline = e => { const display = getComputedStyle(e).display; return display === 'contents' || display.startsWith('inline'); };
          // Every seen word within `e`, with a line break between pieces the page draws apart.
          const within = e => {
            const parts = [];
            const walk = node => {
              if (node.nodeType === Node.TEXT_NODE) parts.push(seenWords(node).replace(/\s+/g, ' '));
              else if (node.nodeType === Node.ELEMENT_NODE && !node.matches(skipped)) {
                const apart = node.matches('br') || !isInline(node) ? '\n' : '';
                parts.push(apart);
                for (const child of childrenOf(node)) walk(child);
                parts.push(apart);
              }
            };
            for (const child of childrenOf(e)) walk(child);
            return parts.join('').split('\n').map(squeezed).filter(Boolean).join('\n');
          };
          const named = e => squeezed((e.getAttribute('aria-labelledby') ?? '').split(/\s+/).map(id => id && document.getElementById(id)).filter(Boolean).map(within).join(' '));
          // The grey hint in an empty box. What's written there hides it, but whoever wrote it has read it, so it stays the box's name.
          const hints = new WeakMap();
          const hintOf = e => {
            if (!['textarea', 'input'].includes(e.localName)) return '';
            if (!e.value) hints.set(e, squeezed(e.placeholder));
            return hints.get(e) ?? '';
          };
          const labelOf = e => squeezed([...(e.labels ?? [])].map(within).join(' ')) || named(e) || hintOf(e);
          const isDrawn = e => isSeen(e) || [...(e.labels ?? [])].some(l => isSeen(l));

          let changedAt = performance.now();
          new MutationObserver(() => { changedAt = performance.now(); }).observe(document, {subtree: true, childList: true, characterData: true, attributes: true});

          globalThis.threshold = {places: [], squeezed, rgba, isSeen, isDrawn, seenWords, within, labelOf, named, kindOf, childrenOf, skipped, isInline, pictures, smallestPicture, bring, restore,
            begin() { stood = [scrollX, scrollY]; painted.clear(); },
            rest: () => ({ready: document.readyState === 'complete', quiet: performance.now() - changedAt})};
        })();
        """#

    /// The page's lines, in its order. What each stands on is kept in the world, for the deeds.
    static let read = #"""
        (() => {
          const t = globalThis.threshold, lines = [], places = [], groups = new Map();
          // While it reads, whatever lies on top answers for its place, also what lets a press through.
          const open = new CSSStyleSheet();
          open.replaceSync('*, *::before, *::after { pointer-events: auto !important }');
          document.adoptedStyleSheets = [...document.adoptedStyleSheets, open];
          t.begin();
          const add = (kind, words, e, more = {}) => { lines.push({kind, words, place: places.length, asks: [], ...more}); places.push(e); };
          const groupOf = key => { if (!groups.has(key)) groups.set(key, groups.size); return groups.get(key); };

          // Words outside anything that can be acted on: one line for each block, and one for each row of a table.
          let run = null;
          const flush = () => {
            if (!run) return;
            const words = t.squeezed(run.parts.join(''));
            if (words) add(run.heading ? 'heading' : 'text', words, run.e);
            run = null;
          };
          const put = (node, words) => {
            const e = node.parentElement ?? node.getRootNode().host, cell = e.closest('td, th');
            let block = cell?.closest('tr') ?? e;
            while (!cell && block.parentElement && t.isInline(block)) block = block.parentElement;
            const heading = !!e.closest('h1, h2, h3, h4, h5, h6, [role=heading]');
            if (run && (run.block !== block || run.heading !== heading)) flush();
            if (run && run.cell !== cell) run.parts.push(' | ');
            if (!run) run = {block, heading, e, parts: []};
            run.cell = cell;
            run.parts.push(words);
          };

          const asksOf = e => {
            const type = (e.type ?? '').toLowerCase(), marks = t.squeezed(e.getAttribute('autocomplete')).toLowerCase().split(' ').filter(m => m && !['on', 'off'].includes(m));
            return [...marks, ...(e.matches('input') && !['text', ''].includes(type) ? [type] : []), ...(e.inputMode ? [e.inputMode] : [])];
          };
          // What a password, a code or a card's box holds is never read.
          const isKept = e => e.type === 'password' || asksOf(e).some(a => a.startsWith('cc-') || a === 'one-time-code');
          const holds = e => isKept(e) ? (e.value ? '•••' : '') : e.matches('input, textarea') ? e.value : t.squeezed(e.innerText);
          const isClosed = e => e.matches(':disabled') || e.getAttribute('aria-disabled') === 'true' || !!e.closest('[inert]');
          const questionOf = e => {
            const set = e.closest('fieldset'), legend = set?.querySelector(':scope > legend'), group = e.closest('[role=radiogroup], [role=listbox], [role=group]');
            return (legend ? t.squeezed(t.within(legend)) : '') || (group ? t.named(group) : '') || null;
          };
          const isOn = (e, state) => e.matches('input') ? e.checked : e.getAttribute('aria-' + state) === 'true';

          const control = (e, kind) => {
            flush();
            const closed = isClosed(e);
            switch (kind) {
              case 'box': {
                if (!t.isSeen(e)) return;
                const words = t.labelOf(e);
                if (closed || e.readOnly) add('text', t.squeezed(words + ' ' + holds(e)), e); else add('box', words, e, {holds: holds(e), asks: asksOf(e)});
                return;
              }
              case 'file': if (t.isDrawn(e)) add('text', t.labelOf(e), e); return;
              case 'select': {
                if (!t.isSeen(e)) return;
                const question = t.labelOf(e) || null, group = groupOf(e);
                for (const o of e.options) if (!o.hidden && !(o.value === '' && !o.selected) && !(o.value === '' && o.disabled)) {
                  if (closed || o.matches(':disabled')) continue;
                  if (o.value === '') continue;
                  add('choice', t.squeezed(o.text), o, {question, group, isOn: o.selected, asks: asksOf(e)});
                }
                return;
              }
              case 'tick': case 'choice': {
                if (!t.isDrawn(e)) return;
                const words = [...(e.labels ?? [])].map(t.within).filter(Boolean).join('\n') || t.labelOf(e) || t.within(e), on = isOn(e, e.getAttribute('role') === 'option' ? 'selected' : 'checked');
                if (closed) { add('text', words, e); return; }
                if (kind === 'tick') add('tick', words, e, {isOn: on});
                else add('choice', words, e, {question: questionOf(e), isOn: on, group: groupOf(e.matches('input') ? (e.form ? [...document.forms].indexOf(e.form) : '') + ':' + e.name : e.closest('[role=radiogroup], [role=listbox]') ?? e.parentElement)});
                return;
              }
              default: {
                const words = e.matches('input') ? (t.isSeen(e) ? t.squeezed(e.value) : '') : t.within(e);
                if (!words && !t.isSeen(e)) return;
                add(closed ? 'text' : kind, words, e);
                // Anything to act on inside it stands for itself as well.
                for (const inner of e.querySelectorAll('a[href], button, input, select, textarea')) { const its = t.kindOf(inner); if (its) control(inner, its); }
              }
            }
          };
          // `isMute`: a label's own words, which stand at its box.
          const walk = (node, isMute) => {
            if (node.nodeType === Node.TEXT_NODE) { if (!isMute) { const words = t.seenWords(node); if (words) put(node, words); else if (run && node.data && !node.data.trim()) run.parts.push(' '); } return; }
            if (node.nodeType !== Node.ELEMENT_NODE) return;
            const style = getComputedStyle(node);
            if (style.display !== 'contents' && !node.checkVisibility({opacityProperty: true})) return;
            const kind = t.kindOf(node);
            if (kind) { control(node, kind); return; }
            if (node.matches(t.skipped)) return;
            // A drawing with something to press in it is a plan, not a picture.
            if (node.matches(t.pictures) && !(node.matches('svg') && [...node.querySelectorAll('*')].some(t.kindOf))) {
              if (t.isSeen(node, t.smallestPicture)) { flush(); add('picture', '', node); }
              return;
            }
            if (node.matches('br')) { flush(); return; }
            const isLabel = node.matches('label') && node.control && ['box', 'tick', 'choice', 'select', 'file'].includes(t.kindOf(node.control)) && t.isDrawn(node.control);
            const isQuestion = node.matches('fieldset > legend') && node.parentElement.querySelector('input, select, textarea')?.type === 'radio';
            if (!t.isInline(node) && !node.closest('td, th')) flush();
            for (const child of t.childrenOf(node)) walk(child, isMute || isLabel || isQuestion);
            if (!t.isInline(node) && !node.closest('td, th')) flush();
          };
          try {
            walk(document.body, false);
            flush();
          } finally {
            t.restore();
            document.adoptedStyleSheets = document.adoptedStyleSheets.filter(s => s !== open);
          }
          t.places = places;
          t.lines = lines;
          return {title: t.squeezed(document.title).slice(0, 200), lines};
        })()
        """#

    /// Where a press on the thing at `place` lands on it, or on its label; null when nothing of it can be pressed.
    static func point(_ place: Int) -> String {
        #"""
        (() => {
          const t = globalThis.threshold, e = t?.places[\#(place)];
          if (!e?.isConnected) return null;
          // Everything opens in this tab: it's the one Threshold watches.
          const link = e.closest('a[target], area[target]'), form = e.form;
          if (link) link.target = '_self';
          if (form?.target) form.target = '_self';
          if (e.hasAttribute('formtarget')) e.removeAttribute('formtarget');
          for (const its of [e, ...(e.labels ?? [])]) {
            its.scrollIntoView({block: 'center', inline: 'nearest', behavior: 'instant'});
            for (const r of its.getClientRects()) for (const [u, v] of [[0.5, 0.5], [0.25, 0.5], [0.75, 0.5], [0.1, 0.2], [0.9, 0.8]]) {
              const x = r.left + r.width * u, y = r.top + r.height * v, hit = (e.getRootNode().elementFromPoint ? e.getRootNode() : document).elementFromPoint(x, y);
              if (!hit || r.width < 1) continue;
              const label = hit.closest('label');
              if (its.contains(hit) && !(its !== e && hit.closest('a, button')) || label?.control === e && !hit.closest('a, button')) return [x, y];
            }
          }
          return null;
        })()
        """#
    }

    /// Makes a box ready for words: "type" when they can be typed over what it held, "set" when it took them here,
    /// as a date's box does, "shape" when it takes none like these.
    static func ready(_ place: Int, for words: String) -> String {
        #"""
        (() => {
          const e = globalThis.threshold?.places[\#(place)], words = \#(quoted(words));
          if (!e?.isConnected) return 'gone';
          e.scrollIntoView({block: 'center', behavior: 'instant'});
          e.focus();
          if (!(e instanceof HTMLInputElement || e instanceof HTMLTextAreaElement)) { getSelection().selectAllChildren(e); return 'type'; }
          const shaped = ['date', 'time', 'month', 'week', 'datetime-local', 'number', 'range', 'color'].includes(e.type);
          if (!shaped && words !== '') { e.select(); return 'type'; }
          if (shaped && words !== '') { const copy = e.cloneNode(); copy.value = words; if (copy.value === '') return 'shape'; }
          Object.getOwnPropertyDescriptor(Object.getPrototypeOf(e), 'value').set.call(e, words);
          for (const name of ['input', 'change']) e.dispatchEvent(new Event(name, {bubbles: true}));
          return 'set';
        })()
        """#
    }

    /// Chooses an answer of a list. False for anything else, which gets a press.
    static func choose(_ place: Int) -> String {
        #"""
        (() => {
          const e = globalThis.threshold?.places[\#(place)], list = e instanceof HTMLOptionElement ? e.closest('select') : null;
          if (!list) return false;
          if (list.multiple) e.selected = !e.selected; else Object.getOwnPropertyDescriptor(HTMLSelectElement.prototype, 'selectedIndex').set.call(list, [...list.options].indexOf(e));
          for (const name of ['input', 'change']) list.dispatchEvent(new Event(name, {bubbles: true}));
          return true;
        })()
        """#
    }

    /// Where a plain link leads, on its own site; null for anything else.
    static func address(_ place: Int) -> String {
        """
        (() => {
          const link = globalThis.threshold?.places[\(place)]?.closest?.('a[href]');
          return link && link.origin === location.origin && !link.hasAttribute('download') ? link.href : null;
        })()
        """
    }

    /// The page's shapes and colours in the window, around the thing at `place`, for Threshold to draw them anew: boxes, borders, and the
    /// drawings Claude has no words for. No word is among them, and whatever could hold one, a photo, a film, another page or a
    /// drawing that's only looked at, is a black box.
    static func shapes(around place: Int) -> String {
        #"""
        (() => {
          const t = globalThis.threshold, lines = t.lines, shapes = [], spots = {}, most = 4000;
          t.places[\#(place)]?.scrollIntoView({block: 'center', inline: 'center', behavior: 'instant'});
          const isControl = line => !['heading', 'text', 'picture'].includes(line.kind);
          const controls = t.places.filter((_, i) => isControl(lines[i])), mute = t.places.filter((_, i) => isControl(lines[i]) && !lines[i].words);
          // A drawing stays where it's what's pressed: a plan with things to press in it, or a button that says nothing else.
          const isKept = svg => controls.filter(c => svg.contains(c)).length > 1 || mute.some(c => c.contains(svg));
          const all = {left: 0, top: 0, right: innerWidth, bottom: innerHeight};
          const cut = (r, by) => ({left: Math.max(r.left, by.left), top: Math.max(r.top, by.top), right: Math.min(r.right, by.right), bottom: Math.min(r.bottom, by.bottom)});
          const isThere = r => r.right - r.left > 0.5 && r.bottom - r.top > 0.5;
          const colour = (words, o) => { const [r, g, b, a] = t.rgba(words); return [r, g, b, Math.round(a * o * 100) / 100]; };
          const put = (kind, r, layer, more) => { if (shapes.length < most) shapes.push({kind, x: r.left, y: r.top, w: r.right - r.left, h: r.bottom - r.top, layer, ...more}); };
          const drawn = (e, clip, layer, o) => {
            const style = getComputedStyle(e), r = e.getBoundingClientRect(), length = e.getTotalLength?.() ?? 0, at = e.getScreenCTM(), seen = cut(r, clip);
            // Marks this small are no seat and no arrow, but may be a code's.
            if (!length || !at || !isThere(seen) || Math.max(r.width, r.height) < 6) return;
            const points = [...Array(49).keys()].map(i => { const p = e.getPointAtLength(length * i / 48).matrixTransform(at); return [Math.round(p.x * 10) / 10, Math.round(p.y * 10) / 10]; });
            const paint = (its, by) => /^(none|url)/.test(its) ? [0, 0, 0, 0] : colour(its, o * by);
            put('drawn', r, layer, {points, fill: paint(style.fill, style.fillOpacity), line: paint(style.stroke, style.strokeOpacity), width: parseFloat(style.strokeWidth) * Math.hypot(at.a, at.b) || 0});
          };
          const walk = (e, clip, layer, over, inDrawing) => {
            const style = getComputedStyle(e);
            if (style.display === 'none' || e.matches('script, style, template, noscript, title, desc, metadata, defs, clipPath, mask, symbol')) return;
            const o = over * Number(style.opacity), r = e.getBoundingClientRect(), its = cut(r, clip), isIn = style.visibility === 'visible' && isThere(its) && o > 0.1;
            if (style.position !== 'static' && style.zIndex !== 'auto') layer = Math.max(layer, 0) + Number(style.zIndex);
            const isDrawing = e instanceof SVGSVGElement;
            if (e.matches('img, video, canvas, iframe, embed, object, audio, image, foreignObject') || isDrawing && !inDrawing && !isKept(e)) { if (isIn) put('hidden', its, layer); return; }
            if (inDrawing || isDrawing) { if (isIn && e instanceof SVGGeometryElement) drawn(e, clip, layer, o); for (const child of e.children) walk(child, clip, layer, o, true); return; }
            if (isIn) {
              const fill = colour(style.backgroundColor, o), isPhoto = /url\(/.test(style.backgroundImage + style.borderImageSource + style.maskImage), width = parseFloat(style.borderTopWidth) || 0;
              if (isPhoto) put('hidden', its, layer);
              else if ((fill[3] > 0.02 || width > 0) && (Math.min(r.width, r.height) >= 6 || Math.max(r.width, r.height) >= 60 || controls.includes(e))) put('box', its, layer, {fill, line: colour(style.borderTopColor, o), width, round: Math.min(parseFloat(style.borderTopLeftRadius) * (style.borderTopLeftRadius.endsWith('%') ? r.width / 100 : 1) || 0, r.width / 2)});
            }
            const inner = style.overflow === 'visible' || style.display === 'contents' ? clip : cut(clip, r);
            for (const child of t.childrenOf(e)) if (child.nodeType === Node.ELEMENT_NODE) walk(child, inner, layer, o, false);
          };
          walk(document.documentElement, all, 0, 1, false);
          t.places.forEach((e, i) => {
            const its = e.getBoundingClientRect().width > 1 ? e : e.labels?.[0] ?? e.closest?.('select') ?? e, r = its.getBoundingClientRect();
            if (isThere(cut(r, all))) spots[i] = [r.left, r.top, r.width, r.height];
          });
          return {width: innerWidth, height: innerHeight, shapes, spots};
        })()
        """#
    }

    /// Ways to the site that no request goes by, and so nothing could be searched on: the page does without them.
    static let withoutSideDoors = """
        for (const name of ['WebSocket', 'WebSocketStream', 'WebTransport', 'RTCPeerConnection', 'webkitRTCPeerConnection', 'SharedWorker'])
          try { delete globalThis[name]; } catch {}
        // Everything opens in the one tab Threshold watches.
        globalThis.open = address => { if (address) location.assign(address); return globalThis; };
        """

    static func quoted(_ words: String) -> String {
        String(decoding: (try? JSONEncoder().encode(words)) ?? Data("\"\"".utf8), as: UTF8.self)
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028").replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }
}
