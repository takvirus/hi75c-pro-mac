/* Interactive shortcut map. All facts come from data.js (window.HI75), all words from strings.js. */
(function () {
  'use strict';

  const DATA = window.HI75;
  // Texts are { vi, en } until they are put on the page; see i18n.js.
  const T = window.HI75TEXT;
  const { t, say, map, join, isText } = T;
  const { icon, fillIcons } = window.HI75Icon;
  const STORAGE_KEY = 'hi75c.filter';
  const SVG_NS = 'http://www.w3.org/2000/svg';
  const PRESS_MS = 160;

  const keyById = new Map(DATA.layout.keys.map((k) => [k.id, k]));
  const keyByCode = new Map(DATA.layout.keys.filter((k) => k.code).map((k) => [k.code, k]));
  const actionById = new Map(DATA.actions.map((a) => [a.id, a]));
  const catById = new Map(DATA.categories.map((c) => [c.id, c]));
  const macRow = new Map(DATA.fRow.mac.map((f) => [f.key, f]));
  const KNOB = DATA.layout.knob;

  const $ = (id) => document.getElementById(id);

  const state = {
    filter: loadFilter(),
    query: '',
    selection: null, // { type: 'action', id } | { type: 'key', id }
  };

  /* ---------- Small helpers ---------- */

  function h(tag, props, ...children) {
    const el = document.createElement(tag);
    for (const [name, value] of Object.entries(props || {})) {
      if (value === undefined || value === null || value === false) continue;
      if (name === 'class') el.className = value;
      else if (name === 'style') for (const [p, v] of Object.entries(value)) el.style.setProperty(p, v);
      else if (name.startsWith('on')) el.addEventListener(name.slice(2), value);
      else el.setAttribute(name, value === true ? '' : isText(value) ? say(value) : value);
    }
    el.append(...children.flat().filter((c) => c !== undefined && c !== null && c !== false).map((c) => (isText(c) ? say(c) : c)));
    return el;
  }

  // Lowercase, strip diacritics, also the stroke of the Vietnamese d, so that they need not be typed.
  function fold(text) {
    return text.toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '').replace(/\u0111/g, 'd');
  }

  function loadFilter() {
    try {
      const saved = window.localStorage.getItem(STORAGE_KEY);
      return catById.has(saved) ? saved : 'all';
    } catch (e) {
      return 'all';
    }
  }

  function saveFilter() {
    try {
      window.localStorage.setItem(STORAGE_KEY, state.filter);
    } catch (e) {
      /* storage is optional */
    }
  }

  function setHash(actionId) {
    try {
      const base = window.location.href.split('#')[0];
      window.history.replaceState(null, '', actionId ? `${base}#${actionId}` : base);
    } catch (e) {
      /* history is optional */
    }
  }

  const part = (id) => (id === KNOB.id ? KNOB : keyById.get(id));
  const named = (id) => DATA.keyNames[id] || {};
  const keyName = (id) => named(id).name || part(id).label;
  const spokenName = (id) => named(id).spoken || keyName(id);
  const comboText = (action) => join(action.keys.map(keyName), ' + ');
  const change = (text, make) => (isText(text) ? map(text, make) : make(text));
  const capitalize = (text) => change(text, (s) => s.charAt(0).toUpperCase() + s.slice(1));
  const lowerCase = (text) => change(text, (s) => s.toLowerCase());
  // The shape of a group, small enough for the front of a cap, and its icon, for wherever there is room.
  const mark = (cat) => h('span', { class: 'mark', 'data-cat': cat, 'aria-hidden': 'true' });
  const catIcon = (cat) => h('span', { class: 'cat-icon', 'data-cat': cat }, icon(catById.get(cat).icon));

  function pressText(action) {
    if (action.press === 'tap') return t('press.tap');
    return action.holdSeconds ? t('press.holdSeconds', { seconds: action.holdSeconds }) : t('press.hold');
  }

  function howText(action) {
    const names = action.keys.map(spokenName);
    if (action.keys.length === 1) {
      return action.keys[0] === KNOB.id ? t('how.knob') : t('how.holdOne', { key: names[0] });
    }
    const { spoken } = named(action.keys[1]);
    const second = spoken ? t('how.namedKey', { key: spoken }) : t('how.key', { key: names[1] });
    if (action.press === 'tap') return t('how.tap', { first: names[0], second });
    return t('how.hold', { first: names[0], second, seconds: action.holdSeconds });
  }

  // Actions answered by a reverse lookup of one key.
  function actionsForKey(id) {
    if (id === 'fn') return DATA.actions.filter((a) => a.keys.length === 1 && a.keys[0] === 'fn');
    return DATA.actions.filter((a) => a.keys.includes(id));
  }

  /* ---------- Caps ---------- */

  const legendByKey = new Map();
  for (const action of DATA.actions) {
    if (!action.legend) continue;
    legendByKey.set(action.keys.find((k) => k !== 'fn'), { text: action.legend, cat: action.cat });
  }

  // tag is 'button' on the board and 'span' for the static caps in the panel.
  function makeCap(id, tag) {
    const key = keyById.get(id);
    const legend = legendByKey.get(id);
    const isWord = /[a-z0-9]{2}/i.test(key.label); // "F1", "Shift"; not "Q" or "~ `"
    const el = h(
      tag,
      {
        class: 'key',
        type: tag === 'button' ? 'button' : null,
        'data-key': id,
        'data-cat': legend && legend.cat,
        style: { '--x': key.x, '--row': key.row, '--w': key.w },
      },
      h(
        'span',
        { class: 'cap', 'aria-hidden': tag === 'button' ? 'true' : null },
        h(
          'span',
          { class: key.symbol ? 'top top-modifier' : 'top' },
          key.symbol && h('span', { class: 'symbol' }, key.symbol),
          h('span', { class: isWord ? 'main word' : 'main' }, key.label),
          key.printed && h('span', { class: 'printed' }, key.printed),
        ),
        h(
          'span',
          { class: 'front' },
          legend && h('span', { class: 'fn-legend' }, legend.text),
          legend && mark(legend.cat),
        ),
      ),
    );
    return el;
  }

  function makeKnob(tag) {
    return h(
      tag,
      {
        class: 'knob',
        type: tag === 'button' ? 'button' : null,
        'data-key': KNOB.id,
        'data-cat': 'knob',
        style: { '--cx': KNOB.cx, '--d': KNOB.d },
      },
      h('span', { class: 'knob-face', 'aria-hidden': tag === 'button' ? 'true' : null }, h('span', {}, named(KNOB.id).label)),
    );
  }

  const makePart = (id, tag) => (id === KNOB.id ? makeKnob(tag) : makeCap(id, tag));

  function keyAriaLabel(id) {
    const name = capitalize(spokenName(id));
    const actions = actionsForKey(id);
    if (actions.length > 0) {
      return join([name, ...actions.map((a) => join([a.title, ': ', lowerCase(pressText(a)), ' ', comboText(a)], ''))], '. ');
    }
    const f = macRow.get(id);
    return f ? t('board.inMacMode', { key: name, does: f.tap }) : t('board.noFn', { key: name });
  }

  function makeRing() {
    const svg = document.createElementNS(SVG_NS, 'svg');
    svg.setAttribute('class', 'ring');
    svg.setAttribute('aria-hidden', 'true');
    for (const cls of ['ring-track', 'ring-fill']) {
      const rect = document.createElementNS(SVG_NS, 'rect');
      rect.setAttribute('class', cls);
      rect.setAttribute('width', '100%');
      rect.setAttribute('height', '100%');
      rect.setAttribute('rx', '8');
      rect.setAttribute('pathLength', '100');
      svg.append(rect);
    }
    return svg;
  }

  /* ---------- Board ---------- */

  const boardParts = new Map();

  // Builds it anew when the language changes, too.
  function buildBoard() {
    const board = $('board');
    board.replaceChildren();
    for (const id of [...keyById.keys(), KNOB.id]) {
      const el = makePart(id, 'button');
      el.setAttribute('aria-label', say(keyAriaLabel(id)));
      el.addEventListener('click', () => selectKey(id));
      boardParts.set(id, el);
    }
    // The knob sits in the top row, so keep it after F12 in tab order.
    for (const [id, el] of boardParts) {
      if (id === KNOB.id) continue;
      board.append(el);
      if (id === 'f12') board.append(boardParts.get(KNOB.id));
    }

    $('legend-key').replaceChildren(...DATA.categories.map((c) => h('li', {}, mark(c.id), catIcon(c.id), c.name)));
    $('fn-note').textContent = say(DATA.fnNote);
  }

  // What the board has to show for the current selection.
  function highlight() {
    const sel = state.selection;
    if (!sel) return null;
    if (sel.type === 'action') {
      const a = actionById.get(sel.id);
      return { lit: a.keys, indicators: a.indicators || [], cat: a.cat, holdSeconds: a.press === 'hold' && a.holdSeconds };
    }
    const actions = actionsForKey(sel.id);
    if (actions.length === 0) return { lit: [sel.id], indicators: [], cat: null, holdSeconds: null };
    // Several actions on one key (tap and hold): light the keys, no countdown.
    const only = actions.length === 1 ? actions[0] : null;
    return {
      lit: actions[0].keys,
      indicators: (only && only.indicators) || [],
      cat: actions[0].cat,
      holdSeconds: only && only.press === 'hold' && only.holdSeconds,
    };
  }

  function renderBoard() {
    const hl = highlight();
    const board = $('board');
    board.classList.toggle('has-selection', Boolean(hl));
    if (hl && hl.cat) board.setAttribute('data-active-cat', hl.cat);
    else board.removeAttribute('data-active-cat');

    for (const [id, el] of boardParts) {
      const lit = Boolean(hl && hl.lit.includes(id));
      el.classList.toggle('is-lit', lit);
      el.classList.toggle('is-indicator', Boolean(hl && hl.indicators.includes(id)));
      el.setAttribute('aria-pressed', String(lit));
      const oldRing = el.querySelector('.ring');
      if (oldRing) oldRing.remove();
      if (lit && hl.holdSeconds) {
        const ring = makeRing();
        ring.style.setProperty('--hold', `${hl.holdSeconds}s`);
        el.append(ring);
      }
    }
  }

  function flashPress(id) {
    const el = boardParts.get(id);
    el.classList.add('is-down');
    window.setTimeout(() => el.classList.remove('is-down'), PRESS_MS);
  }

  /* ---------- Instruction panel ---------- */

  function pressBadge(action) {
    // Drawn like a signal trace: short pulse for a tap, long plateau for a hold.
    const svg = document.createElementNS(SVG_NS, 'svg');
    svg.setAttribute('viewBox', '0 0 48 16');
    svg.setAttribute('class', 'trace');
    svg.setAttribute('aria-hidden', 'true');
    const path = document.createElementNS(SVG_NS, 'path');
    path.setAttribute('d', action.press === 'tap' ? 'M1 14H18V2H25V14H47' : 'M1 14H7V2H41V14H47');
    svg.append(path);
    return h('span', { class: `press press-${action.press}` }, svg, pressText(action));
  }

  function comboCaps(ids) {
    const nodes = [];
    ids.forEach((id, i) => {
      if (i > 0) nodes.push(h('span', { class: 'plus' }, '+'));
      const cap = makePart(id, 'span');
      // The space bar at full length would not fit the panel on a phone.
      if (id !== KNOB.id) cap.style.setProperty('--w', Math.min(keyById.get(id).w, 2.25));
      nodes.push(cap);
    });
    // The how-to sentence next to it says the same thing in words.
    return h('div', { class: 'combo', 'aria-hidden': 'true' }, nodes);
  }

  function unverifiedNote(note) {
    return h('p', { class: 'unverified' }, h('b', {}, t('unconfirmed')), ' ', note);
  }

  function actionDetails(action) {
    const rows = [
      [t('panel.before'), action.requires],
      [t('panel.how'), howText(action)],
      [t('panel.feedback'), action.feedback],
      [t('panel.note'), action.note],
    ].filter(([, text]) => text);
    return [
      h('dl', { class: 'details' }, rows.map(([term, text]) => h('div', {}, h('dt', {}, term), h('dd', {}, text)))),
      action.verified ? null : unverifiedNote(action.verifyNote),
      action.effects &&
        h(
          'details',
          { class: 'more' },
          h('summary', {}, t('panel.effects', { count: action.effects.names.length, source: lowerCase(action.effects.label) })),
          h('ol', { class: 'effects', lang: 'en' }, action.effects.names.map((n) => h('li', {}, n))),
        ),
      action.cat === 'knob' ? knobTable() : null,
    ];
  }

  function clearButton() {
    return h('button', { type: 'button', class: 'link-btn clear', onclick: clearSelection }, icon('x'), t('panel.clear'));
  }

  function panelHead(cat, eyebrow, title) {
    return h(
      'div',
      { class: 'panel-head' },
      h('div', {}, h('p', { class: 'eyebrow' }, cat && catIcon(cat), eyebrow), h('h2', {}, title)),
      clearButton(),
    );
  }

  function idlePanel() {
    return [
      h('div', { class: 'panel-head' }, h('h2', {}, t('panel.idle'))),
      h(
        'ul',
        { class: 'ways' },
        h('li', {}, h('b', {}, t('panel.knowTask')), ' ', t('panel.knowTask.do')),
        h('li', {}, h('b', {}, t('panel.knowKey')), ' ', t('panel.knowKey.do')),
      ),
    ];
  }

  function actionPanel(action) {
    return [
      panelHead(action.cat, catById.get(action.cat).name, action.title),
      h(
        'div',
        { class: 'panel-body' },
        h('div', { class: 'panel-combo' }, comboCaps(action.keys), pressBadge(action)),
        h('div', { class: 'panel-text' }, actionDetails(action)),
      ),
    ];
  }

  function multiActionPanel(actions) {
    return [
      panelHead(actions[0].cat, catById.get(actions[0].cat).name, t('panel.several', { combo: comboText(actions[0]), count: actions.length })),
      h(
        'div',
        { class: 'panel-body' },
        h('div', { class: 'panel-combo' }, comboCaps(actions[0].keys)),
        h(
          'div',
          { class: 'panel-text variants' },
          actions.map((a) => h('div', { class: 'variant' }, pressBadge(a), h('h3', {}, a.title), actionDetails(a))),
        ),
      ),
    ];
  }

  function plainKeyPanel(id) {
    const f = macRow.get(id);
    const body = f
      ? [
          h(
            'dl',
            { class: 'details' },
            h('div', {}, h('dt', {}, t('panel.pressOnce')), h('dd', {}, f.manual ? t('panel.manualSays', { does: f.tap, manual: f.manual }) : f.tap)),
            h('div', {}, h('dt', {}, join(['Fn', keyName(id)], ' + ')), h('dd', {}, t('panel.plainKey', { key: f.withFn }))),
          ),
          f.verified ? null : unverifiedNote(f.verifyNote),
        ]
      : [h('p', {}, t('panel.noFn'))];
    const title = named(id).spoken ? capitalize(spokenName(id)) : t('panel.key', { key: keyName(id) });
    return [
      panelHead(null, f ? t('panel.fRow') : t('panel.lookUp'), f ? join([keyName(id), f.tap], ': ') : title),
      h(
        'div',
        { class: 'panel-body' },
        h('div', { class: 'panel-combo' }, comboCaps([id])),
        h('div', { class: 'panel-text' }, body),
      ),
    ];
  }

  function renderPanel() {
    const sel = state.selection;
    let content;
    if (!sel) content = idlePanel();
    else if (sel.type === 'action') content = actionPanel(actionById.get(sel.id));
    else {
      const actions = actionsForKey(sel.id);
      if (actions.length === 0) content = plainKeyPanel(sel.id);
      else if (actions.length === 1) content = actionPanel(actions[0]);
      else content = multiActionPanel(actions);
    }
    $('huong-dan').replaceChildren(...content);
  }

  /* ---------- Selection ---------- */

  function applySelection(selection, { reveal = true } = {}) {
    state.selection = selection;
    renderBoard();
    renderPanel();
    markCurrentTask();
    if (reveal) revealStage();
  }

  function selectAction(id, options) {
    setHash(id);
    applySelection({ type: 'action', id }, options);
  }

  function selectKey(id) {
    setHash(null);
    applySelection({ type: 'key', id });
  }

  function clearSelection() {
    setHash(null);
    applySelection(null, { reveal: false });
    // The button that had focus is gone; keep keyboard users in place.
    $('huong-dan').focus({ preventScroll: true });
  }

  // Bring the drawing back when a selection was made further down the page.
  function revealStage() {
    const rect = $('board').getBoundingClientRect();
    if (rect.top < 0 || rect.bottom > window.innerHeight) $('ban-phim').scrollIntoView({ block: 'start' });
  }

  /* ---------- Task list ---------- */

  const haystack = new Map(DATA.actions.map((a) => [a.id, map(join([a.title, a.keywords], ' '), fold)]));

  function matches(action) {
    return fold(state.query).split(/\s+/).filter(Boolean).every((word) => say(haystack.get(action.id)).includes(word));
  }

  function setFilter(id) {
    state.filter = id;
    saveFilter();
    renderChips();
    renderTasks();
  }

  function buildChips() {
    const options = [{ id: 'all', name: t('tasks.all') }, ...DATA.categories];
    $('chips').replaceChildren(
      ...options.map((c) =>
        h(
          'button',
          { type: 'button', class: 'chip', 'data-filter': c.id, onclick: () => setFilter(c.id) },
          c.id !== 'all' && catIcon(c.id),
          c.name,
        ),
      ),
    );
    renderChips();
  }

  function renderChips() {
    for (const chip of $('chips').children) {
      chip.setAttribute('aria-pressed', String(chip.dataset.filter === state.filter));
    }
  }

  function taskButton(action) {
    return h(
      'button',
      {
        type: 'button',
        class: 'task',
        'data-action': action.id,
        'aria-label': join([action.title, join([pressText(action), comboText(action)], ' '), ...(action.verified ? [] : [t('unconfirmed')])], '. '),
        onclick: () => selectAction(action.id),
      },
      h(
        'span',
        { class: 'task-title' },
        action.title,
        action.verified ? null : h('span', { class: 'tag' }, t('unconfirmed')),
      ),
      h(
        'span',
        { class: 'task-combo' },
        h('span', {}, comboText(action)),
        action.press === 'hold' && h('span', { class: 'task-hold' }, pressText(action)),
      ),
    );
  }

  function visibleTasks() {
    return DATA.actions.filter((a) => (state.filter === 'all' || a.cat === state.filter) && matches(a));
  }

  function renderTasks() {
    const visible = visibleTasks();
    const groups = DATA.categories
      .map((c) => ({ cat: c, items: visible.filter((a) => a.cat === c.id) }))
      .filter((g) => g.items.length > 0)
      .map((g) =>
        h(
          'section',
          { class: 'task-group', 'data-cat': g.cat.id },
          h('h3', {}, icon(g.cat.icon, { size: 18 }), g.cat.name),
          h('ul', {}, g.items.map((a) => h('li', {}, taskButton(a)))),
        ),
      );

    if (groups.length === 0) {
      const elsewhere = state.filter !== 'all' && DATA.actions.some(matches);
      groups.push(
        h(
          'div',
          { class: 'empty' },
          h('p', {}, elsewhere ? t('tasks.noneInGroup') : t('tasks.none')),
          elsewhere && h('button', { type: 'button', class: 'link-btn', onclick: () => setFilter('all') }, t('tasks.searchAll')),
        ),
      );
    }
    $('task-list').replaceChildren(...groups);
    markCurrentTask();
  }

  function markCurrentTask() {
    const sel = state.selection;
    const current = !sel ? [] : sel.type === 'action' ? [sel.id] : actionsForKey(sel.id).map((a) => a.id);
    for (const btn of $('task-list').querySelectorAll('.task')) {
      if (current.includes(btn.dataset.action)) btn.setAttribute('aria-current', 'true');
      else btn.removeAttribute('aria-current');
    }
  }

  function bindSearch() {
    const input = $('search');
    input.addEventListener('input', () => {
      state.query = input.value;
      renderTasks();
    });
    input.addEventListener('keydown', (e) => {
      if (e.key !== 'Enter' || e.isComposing) return;
      const first = $('task-list').querySelector('.task');
      if (first && state.query.trim()) selectAction(first.dataset.action);
    });
  }

  /* ---------- Reference sections ---------- */

  function knobTable() {
    const modes = DATA.knobModes;
    const rows = [[t('knob.light'), 'light'], [t('knob.right'), 'right'], [t('knob.left'), 'left'], [t('knob.press'), 'press']];
    return h(
      'table',
      { class: 'table' },
      h('thead', {}, h('tr', {}, h('th', { scope: 'col' }, t('knob.action')), modes.map((m) => h('th', { scope: 'col' }, m.name)))),
      h('tbody', {}, rows.map(([label, field]) => h('tr', {}, h('th', { scope: 'row' }, label), modes.map((m) => h('td', {}, m[field]))))),
    );
  }

  function buildReference() {
    $('knob-table').replaceChildren(knobTable());

    $('troubles').replaceChildren(
      ...DATA.troubles.map((trouble) =>
        h(
          'li',
          {},
          h('h3', {}, trouble.symptom),
          h('p', {}, trouble.fix),
          h(
            'button',
            {
              type: 'button',
              class: 'link-btn',
              'aria-label': t('troubles.showFor', { title: actionById.get(trouble.actionId).title }),
              onclick: () => selectAction(trouble.actionId),
            },
            t('troubles.show'),
          ),
        ),
      ),
    );

    $('frow-mac').replaceChildren(
      ...DATA.fRow.mac.map((f) =>
        h(
          'li',
          {},
          h(
            'button',
            { type: 'button', class: 'frow-item', onclick: () => selectKey(f.key) },
            h('b', {}, keyName(f.key)),
            h('span', {}, f.tap),
            f.verified ? null : h('span', { class: 'tag' }, t('unconfirmed')),
          ),
        ),
      ),
    );
    $('frow-intro').textContent = say(DATA.fRow.macNote);
    const caveats = [...new Set(DATA.fRow.mac.filter((f) => !f.verified).map((f) => say(f.verifyNote)))];
    $('frow-caveat').textContent = caveats.join(' ');

    $('frow-win').replaceChildren(
      h(
        'table',
        { class: 'table' },
        h('thead', {}, h('tr', {}, [t('fRow.key'), t('panel.pressOnce'), t('fRow.withFn')].map((text) => h('th', { scope: 'col' }, text)))),
        h('tbody', {}, DATA.fRow.win.map((f) => h('tr', {}, h('th', { scope: 'row' }, keyName(f.key)), h('td', {}, f.tap), h('td', {}, f.withFn)))),
      ),
    );

    $('facts').replaceChildren(...DATA.facts.map((text) => h('li', {}, text)));
    $('sources').replaceChildren(
      ...DATA.sources.map((s) => h('li', {}, h('a', { href: s.url, target: '_blank', rel: 'noopener noreferrer' }, s.title))),
    );
  }

  /* ---------- Physical keyboard ---------- */

  const MODIFIER_CODES = new Set(['ShiftLeft', 'ShiftRight', 'ControlLeft', 'ControlRight', 'AltLeft', 'AltRight', 'MetaLeft', 'MetaRight']);
  const PREVENTED = /^(Arrow(Up|Down|Left|Right)|Space|Backspace|F([1-9]|1[0-2]))$/;

  function bindPhysicalKeys() {
    let tabNavigation = false; // the user is moving focus with Tab, not looking keys up
    let pendingModifier = null; // a modifier counts only when tapped on its own

    window.addEventListener('pointerdown', () => {
      tabNavigation = false;
      pendingModifier = null;
    }, true);
    window.addEventListener('blur', () => { pendingModifier = null; });

    window.addEventListener('keydown', (e) => {
      const active = document.activeElement;
      if (active === $('search')) return;

      const key = keyByCode.get(e.code);
      if (MODIFIER_CODES.has(e.code)) {
        if (!e.repeat) pendingModifier = pendingModifier ? null : e.code;
        if (key && !e.repeat) flashPress(key.id);
        return;
      }
      pendingModifier = null;
      if (e.metaKey || e.ctrlKey || !key) return;

      const focused = active && active !== document.body ? active : null;
      if (e.code === 'Tab') {
        // Look Tab up only from a resting page; otherwise it is plain focus movement.
        const isLookup = !focused && !e.shiftKey && !e.repeat;
        tabNavigation = true;
        if (isLookup) lookUp(key.id);
        return;
      }
      const control = focused && focused.closest('button, a, summary');
      if (control && (e.code === 'Enter' || e.code === 'Space')) {
        if (tabNavigation) return; // let the focused control activate
        control.blur(); // left over from a mouse click: this press is a lookup
      }
      if (PREVENTED.test(e.code)) e.preventDefault();
      if (!e.repeat) lookUp(key.id);
    });

    window.addEventListener('keyup', (e) => {
      if (document.activeElement === $('search')) return;
      // macOS browsers report turning Caps Lock off as a lone keyup.
      const isCapsRelease = e.code === 'CapsLock' && !(state.selection && state.selection.id === 'caps');
      if (e.code === pendingModifier || isCapsRelease) {
        const key = keyByCode.get(e.code);
        if (key) selectKey(key.id);
      }
      if (MODIFIER_CODES.has(e.code)) pendingModifier = null;
    });
  }

  function lookUp(id) {
    flashPress(id);
    selectKey(id);
  }

  /* ---------- Start ---------- */

  function readHash(options) {
    const id = window.location.hash.slice(1);
    if (actionById.has(id)) selectAction(id, options);
  }

  // Everything but the panel, which applySelection draws.
  function build(language) {
    T.setLanguage(language);
    document.documentElement.setAttribute('lang', language);
    T.fillStatic(document, T);
    buildBoard();
    buildChips();
    buildReference();
    renderTasks();
  }

  // For the app around this page. What is selected, searched for and filtered stays.
  window.HI75Shortcuts = {
    setLanguage(language) {
      if (language === T.language()) return;
      build(language);
      applySelection(state.selection, { reveal: false });
    },
  };

  fillIcons(document);
  build(T.languageOf(window.location, window.navigator.language));
  $('knob-open').addEventListener('click', () => selectKey(KNOB.id));
  bindSearch();
  bindPhysicalKeys();
  applySelection(null, { reveal: false });
  readHash({ reveal: false });
  window.addEventListener('hashchange', () => readHash());
})();
