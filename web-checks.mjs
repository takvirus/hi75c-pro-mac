// What check.mjs (hi75c-app-ui) and check-data.mjs (hi75c-pro) share: the rules about the two
// languages, and a small stand-in for the DOM. Not part of the app.
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { createRequire } from 'node:module';
import vm from 'node:vm';

const require = createRequire(import.meta.url);

/* ---------- Texts ---------- */

// The letters Vietnamese has and English does not.
const VIETNAMESE = /[àáâãèéêìíòóôõùúýăđĩũơưạảấầẩẫậắằẳẵặẹẻẽếềểễệỉịọỏốồổỗộớờởỡợụủứừửữựỳỵỷỹ]/iu;
export const hasVietnamese = (text) => VIETNAMESE.test(text.normalize('NFC'));

export const TABLE_FILE = 'strings.js';

// What a folder has for its makers only, beside its check; see copy-ui.sh.
const TOOLS = 'tools';

// The files of a folder that go into the app: all but its own check and its tools.
export function shippedFiles(folder, check) {
  const names = readdirSync(folder).filter((name) => !name.startsWith('.'));
  for (const known of [check, 'index.html', TABLE_FILE, 'i18n.js']) assert.ok(names.includes(known), `control: ${known} is in the folder`);
  return names.filter((name) => ![check, TOOLS].includes(name));
}

/* Vietnamese only in the table: also not in comments, as there is no reason for it there. */
export function strayVietnamese(folder, check) {
  const files = shippedFiles(folder, check);
  const linesOf = (name) => readFileSync(folder + name, 'utf8').split('\n').flatMap((line, i) => (hasVietnamese(line) ? [`${name}:${i + 1}: ${line.trim().slice(0, 90)}`] : []));
  const inTable = linesOf(TABLE_FILE).length;
  assert.ok(inTable > 100, `control: the scan finds the Vietnamese of ${TABLE_FILE}, ${inTable} lines`);
  assert.deepEqual(files.filter((name) => name !== TABLE_FILE).flatMap(linesOf), [], `Vietnamese outside ${TABLE_FILE}`);
  return `${files.length} files, ${inTable} lines in the table`;
}

/* The same keys and values in both languages. same: the keys that may read the same in both. */
export function parallelTable(table, same) {
  const file = Object.entries(table);
  const values = (text) => [...text.matchAll(/\{(\w+)\}/g)].map((m) => m[1]).sort();
  const alike = [];
  let accented = 0;
  for (const [key, entry] of file) {
    assert.deepEqual(Object.keys(entry), ['vi', 'en'], `${key}: exactly these two languages`);
    for (const [language, text] of Object.entries(entry)) {
      assert.ok(typeof text === 'string' && text.trim() === text && text !== '', `${key}: blank or untrimmed ${language}`);
      assert.doesNotMatch(text.replace(/\{\w+\}/g, ''), /[{}]/, `${key}: a brace that is no value in ${language}`);
    }
    assert.deepEqual(values(entry.en), values(entry.vi), `${key}: the values differ`);
    assert.ok(!hasVietnamese(entry.en) || same.includes(key), `${key}: Vietnamese in the English text`);
    assert.doesNotMatch(entry.en.replace(/\{\w+\}/g, ''), /!|colour|'/i, `${key}: not our English: no exclamation marks, US spelling, curly apostrophes`);
    if (entry.vi === entry.en) alike.push(key);
    if (hasVietnamese(entry.vi)) accented += 1;
  }
  assert.deepEqual(alike.sort(), same.slice().sort(), 'the texts that are the same in both languages');
  assert.ok(accented > file.length * 0.8, `control: ${accented} of ${file.length} texts are recognized as Vietnamese`);
  return `${file.length} keys, ${same.length} of them alike`;
}

/* Every key the sources ask for is in the table, every one in the table is asked for, and t() is
   only ever given a literal, so that this scan sees them all. */
export function keysInUse(folder, check, table) {
  const sources = shippedFiles(folder, check).filter((name) => /\.(js|html)$/.test(name) && ![TABLE_FILE, 'i18n.js'].includes(name));
  const asked = new Set();
  let calls = 0;
  for (const name of sources) {
    const source = readFileSync(folder + name, 'utf8');
    for (const [, key, other] of source.matchAll(/(?<![\w.$'])t\((?:'([^']+)'|(?=(.{0,30})))/g)) {
      assert.ok(key, `${name}: a key that is no literal: t(${other}`);
      asked.add(key);
      calls += 1;
    }
    for (const [, key] of source.matchAll(/data-i18n(?:-[\w-]+)?="([\w.-]+)"/g)) { asked.add(key); calls += 1; }
    // Handed over in a list, such as the choices of the simulation, or put into the attribute later.
    const later = source.split('\n').filter((line) => line.includes("'data-i18n'")).flatMap((line) => [...line.matchAll(/'(\w+(?:\.\w+)+)'/g)]);
    for (const [, key] of [...source.matchAll(/, '(\w+(?:\.\w+)+)'\]/g), ...later]) { asked.add(key); calls += 1; }
  }
  const known = Object.keys(table);
  assert.deepEqual([...asked].filter((key) => !known.includes(key)), [], 'asked for, but not in the table');
  assert.deepEqual(known.filter((key) => !asked.has(key)), [], 'in the table, but never asked for');
  assert.ok(calls > known.length, `control: ${calls} uses`);
  return `${calls} uses of ${asked.size} keys in ${sources.length} files`;
}

/* ---------- Icons ---------- */

const ICON_FILES = ['icon.js', 'icons.js'];

/* Every place of a page that names an icon: [{ name, where }]. A name is always a literal, in one of
   the ways icon.js describes, so that this scan sees them all; anything else is refused here. */
export function iconsNamed(folder, check) {
  const named = [];
  for (const file of shippedFiles(folder, check).filter((name) => /\.(js|html)$/.test(name) && !ICON_FILES.includes(name))) {
    readFileSync(folder + file, 'utf8').split('\n').forEach((line, i) => {
      const where = `${file}:${i + 1}`;
      const add = (name) => named.push({ name, where });
      for (const { index } of line.matchAll(/(?<![\w.$'-])icon\(/g)) {
        const rest = line.slice(index + 'icon('.length);
        const [, name, inTable] = rest.match(/^(?:'([\w-]+)'[,)]|([\w.[\]()]+)\.icon[,)])/) || [];
        assert.ok(name || inTable, `${where}: an icon that is no literal: ${line.trim().slice(0, 90)}`);
        if (name) add(name);
      }
      for (const { index } of line.matchAll(/(?<![\w.$'-])icon: |\bicon = /g)) {
        const [, name] = line.slice(index).match(/^icon: '([\w-]+)'/) || [];
        assert.ok(name, `${where}: an icon in a table that is no literal: ${line.trim().slice(0, 90)}`);
        add(name);
      }
      for (const [, name] of line.matchAll(/data-icon="([^"]*)"/g)) add(name);
    });
  }
  return named;
}

/* What is named is there, and what is there is named. */
export function iconsInUse(folder, check, icons) {
  const named = iconsNamed(folder, check);
  assert.ok(named.length > 5, `control: the scan finds ${named.length} places`);
  assert.deepEqual(named.filter(({ name }) => !Object.hasOwn(icons, name)).map(({ name, where }) => `${name} at ${where}`), [], 'named, but not in icons.js');
  const names = new Set(named.map(({ name }) => name));
  assert.deepEqual(Object.keys(icons).filter((name) => !names.has(name)), [], 'in icons.js, but nothing uses them');
  for (const [name, shapes] of Object.entries(icons)) {
    assert.ok(shapes.length > 0 && shapes.every(([tag, attributes]) => /^(path|circle|rect|line|polyline|polygon|ellipse)$/.test(tag) && !('key' in attributes)), `${name}: not shapes`);
  }
  return `${names.size} icons, ${named.length} places that name one`;
}

// Pictures that are characters: every system draws them its own way. Arrows and signs of keys are not among them.
export const PICTOGRAPH = /[\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}]/u;

export function pictographs(files) {
  assert.ok(PICTOGRAPH.test('\u{2713}') && PICTOGRAPH.test('\u{1F512}') && !PICTOGRAPH.test('\u{2191}\u{2318}\u{2325}'), 'control: the pattern');
  assert.deepEqual(files.flatMap((file) => readFileSync(file, 'utf8').split('\n').flatMap((line, i) => (PICTOGRAPH.test(line) ? [`${file.split('/').slice(-2).join('/')}:${i + 1}: ${line.trim().slice(0, 80)}`] : []))), []);
  return `${files.length} files`;
}

// Buttons, links and the like that show nothing but an icon and do not say what they are.
const CONTROLS = ['button', 'a', 'summary', 'label'];
function namelessControls(root) {
  const controls = root.all().filter((el) => CONTROLS.includes(el.tag) && el.descendants().some((c) => c.tag === 'svg' && c.className.split(' ').includes('icon')));
  return { count: controls.length, nameless: controls.filter((el) => el.textContent.trim() === '' && !(el.getAttribute('aria-label') || '').trim()) };
}

export function failsLoudly(T) {
  const [key] = Object.entries(T.TABLE).find(([, text]) => /\{\w+\}/.test(text.vi) && text.vi.match(/\{/g).length === 1);
  const name = T.TABLE[key].vi.match(/\{(\w+)\}/)[1];
  assert.match(T.t(key, { [name]: 'xyz' }).en, /xyz/, 'control: a key that is there');
  assert.throws(() => T.t('no.such.key'), /no text "no\.such\.key"/);
  assert.throws(() => T.t('toString'), /no text/);
  assert.throws(() => T.t(key), /needs a value/);
  assert.throws(() => T.t(key, { [name]: 1, other: 2 }), /no place for other/);
  assert.throws(() => `${T.t(key, { [name]: 1 })}`, /used as a string/);
  for (const value of [undefined, null, 5, {}, { vi: 'x' }]) assert.throws(() => T.say(value), /Not a text/);
  assert.throws(() => T.setLanguage('fr'));
  const first = (search, preferred) => T.languageOf({ search }, preferred);
  assert.deepEqual(['?lang=vi', '?lang=en', '?lang=fr', ''].map((s) => first(s, 'vi-VN')), ['vi', 'en', 'vi', 'vi']);
  assert.deepEqual([first('', 'en-VN'), first('', 'vi'), first('', undefined), first('', 'fr')], ['en', 'vi', 'en', 'en']);
  return '13 refusals';
}

/* ---------- A small stand-in for the DOM ---------- */

/* `mutations` of the root of a page, when it is a list, takes a line for whatever a MutationObserver on
   the document would report: a write to an attribute counts also when it writes the value that is
   there, but taking away what is not there, or toggling a class to what it is, does not. Stricter than
   a browser in one point: a style property counts even if it keeps its value. */
export class FakeElement {
  #reflected = { className: '', hidden: false, disabled: false, tabIndex: 0 };
  constructor(tag) {
    Object.assign(this, { tag, children: [], attributes: {}, listeners: {}, open: false });
    this.vars = {};
    this.style = {
      setProperty: (name, value) => { this.vars[name] = value; this.note(`style ${name}`); },
      getPropertyValue: (name) => (name in this.vars ? String(this.vars[name]) : ''),
      removeProperty: (name) => { if (name in this.vars) this.note(`style ${name}`); delete this.vars[name]; },
    };
    this.classes = new Set(); // those toggled; the ones it was made with are in className
    const toggle = (name, on) => {
      if (this.classes.has(name) !== Boolean(on)) this.note(`class ${name}`);
      return on ? this.classes.add(name) : this.classes.delete(name);
    };
    this.classList = { toggle, add: (name) => toggle(name, true), remove: (name) => toggle(name, false) };
  }
  note(what) {
    let root = this;
    while (root.parentElement) root = root.parentElement;
    if (root.mutations) root.mutations.push(`${what} of ${this.tag}${this.id ? `#${this.id}` : ''}`);
  }
  #reflect(name, value, isNoted = true) {
    const isOff = value === false && this.#reflected[name] === false;
    this.#reflected[name] = value;
    if (isNoted && !isOff) this.note(name);
  }
  get className() { return this.#reflected.className; }
  set className(value) { this.#reflect('className', value); }
  get hidden() { return this.#reflected.hidden; }
  set hidden(value) { this.#reflect('hidden', value); }
  get disabled() { return this.#reflected.disabled; }
  set disabled(value) { this.#reflect('disabled', value); }
  get tabIndex() { return this.#reflected.tabIndex; }
  set tabIndex(value) { this.#reflect('tabIndex', value); }
  get id() { return this.attributes.id; }
  get dataset() { return Object.fromEntries(Object.entries(this.attributes).filter(([name]) => name.startsWith('data-')).map(([name, value]) => [name.slice(5), value])); }
  get firstElementChild() { return this.children.find((c) => c instanceof FakeElement); }
  get textContent() { return this.children.map((c) => (c instanceof FakeElement ? c.textContent : c)).join(''); }
  set textContent(text) { this.replaceChildren(text); }
  append(...nodes) {
    for (const node of nodes) {
      if (node instanceof FakeElement) {
        node.remove();
        node.parentElement = this;
      }
      this.children.push(node instanceof FakeElement ? node : String(node));
    }
    if (nodes.length > 0) this.note('children');
  }
  prepend(node) {
    const rest = this.children.filter((c) => c !== node);
    this.children = [];
    this.append(node, ...rest);
  }
  replaceChildren(...nodes) {
    if (this.children.length > 0) this.note('children');
    for (const child of this.children) if (child instanceof FakeElement) child.parentElement = null;
    this.children = [];
    this.append(...nodes);
  }
  remove() {
    if (this.parentElement) this.parentElement.note('children');
    if (this.parentElement) this.parentElement.children = this.parentElement.children.filter((c) => c !== this);
    this.parentElement = null;
  }
  setAttribute(name, value) {
    this.attributes[name] = String(value);
    if (name === 'hidden' || name === 'disabled') this.#reflect(name, true, false);
    if (name === 'class') this.#reflect('className', String(value), false);
    if (name === 'tabindex') this.#reflect('tabIndex', Number(value), false);
    this.note(name);
  }
  getAttribute(name) { return name in this.attributes ? this.attributes[name] : null; }
  removeAttribute(name) {
    if (name in this.attributes) this.note(name);
    delete this.attributes[name];
  }
  addEventListener(type, listener) { this.listeners[type] = listener; }
  click() { return this.listeners.click(); }
  // As in a browser: nothing that is hidden or not on the page takes the focus.
  focus() {
    let at = this;
    while (!at.hidden && at.parentElement) at = at.parentElement;
    if (!at.hidden && at.tag === 'html') at.focused = this;
  }
  contains(other) {
    let at = other;
    while (at && at !== this) at = at.parentElement;
    return Boolean(at);
  }
  scrollIntoView() {}
  getBoundingClientRect() { return { top: 0, bottom: 0 }; }
  showModal() { this.open = true; }
  close() {
    if (!this.open) return;
    this.open = false;
    if (this.listeners.close) Promise.resolve().then(this.listeners.close); // later, as in a browser
  }
  // Everything below this element; all() leaves out what is inside something hidden.
  descendants() { return this.children.flatMap((c) => (c instanceof FakeElement ? [c, ...c.descendants()] : [])); }
  all() { return this.children.flatMap((c) => (c instanceof FakeElement && !c.hidden ? [c, ...c.all()] : [])); }
  querySelectorAll(selector) {
    const [, attribute, name] = selector.match(/^(?:\[([\w-]+)\]|\.([\w-]+))$/) || assert.fail(`the stand-in does not know ${selector}`);
    return this.descendants().filter((c) => (attribute ? attribute in c.attributes : c.className.split(' ').includes(name) || c.classes.has(name)));
  }
  querySelector(selector) { return this.querySelectorAll(selector)[0] || null; }
}

const VOID = ['meta', 'link', 'input'];

// The elements, attributes and texts of an index.html, and the scripts it loads, in order.
export function parsePage(html) {
  const root = new FakeElement('html');
  const scripts = [];
  let at = root;
  for (const [, close, tag, attributes, text] of html.replace(/<!--[\s\S]*?-->|<!DOCTYPE html>/g, '').matchAll(/<(\/?)([a-z]\w*)((?:\s+[\w:-]+(?:="[^"]*")?)*)\s*>|([^<]+)/g)) {
    if (text !== undefined) {
      if (text.trim()) at.append(text.replace(/\s+/g, ' '));
    } else if (close) {
      if (tag === 'html') continue;
      assert.equal(at.tag, tag, 'control: the page is read as it is nested');
      at = at.parentElement;
    } else if (tag !== 'html') {
      const el = new FakeElement(tag);
      for (const [, name, value] of attributes.matchAll(/([\w:-]+)(?:="([^"]*)")?/g)) el.setAttribute(name, value || '');
      at.append(el);
      if (tag === 'script') scripts.push(el.getAttribute('src'));
      if (!VOID.includes(tag)) at = el;
    }
  }
  assert.equal(at, root, 'control: every element is closed');
  assert.ok(root.descendants().length > 30 && scripts.length > 3, 'control: the page is read');
  return { root, scripts };
}

/* Loads a page as the browser would: its HTML, then the scripts it names, except those left out. */
export function loadPage(folder, { language, search = '', without = [], globals = {}, window = {}, body = 'body' }) {
  const { root, scripts } = parsePage(readFileSync(`${folder}index.html`, 'utf8'));
  const $ = (id) => root.descendants().find((el) => el.id === id) || null;
  const document = {
    hidden: false, documentElement: root, body: root.descendants().find((el) => el.tag === body), listeners: {},
    // What was removed from the page has lost the focus.
    get activeElement() { return root.focused && root.contains(root.focused) ? root.focused : null; },
    getElementById: $, createElement: (tag) => new FakeElement(tag), createElementNS: (_, tag) => new FakeElement(tag),
    querySelectorAll: (selector) => root.querySelectorAll(selector),
    addEventListener(type, listener) { (this.listeners[type] ||= []).push(listener); },
    removeEventListener(type, listener) { this.listeners[type] = (this.listeners[type] || []).filter((l) => l !== listener); },
    dispatch(type) { for (const listener of this.listeners[type] || []) listener(); },
  };
  const location = { search: `?lang=${language}${search}`, hash: '', href: `app://page/index.html?lang=${language}` };
  Object.assign(window, { location, navigator: { language: 'fr' }, document });
  const context = vm.createContext({ window, document, Intl, URL, URLSearchParams, ...globals });
  for (const name of scripts.filter((s) => !without.includes(s))) vm.runInContext(readFileSync(folder + name, 'utf8'), context, { filename: name });
  return { $, root, window, document };
}

/* ---------- What a page says ---------- */

const SPOKEN = ['aria-label', 'title', 'placeholder'];

// [where, text] of every text and every spoken attribute, but for what is inside something hidden.
// A closed dialog counts as shown.
export function textsOf(root) {
  const texts = [];
  const visit = (el, path) => {
    if (el.hidden) return;
    const here = el.id ? `#${el.id}` : `${path} ${el.tag}`;
    for (const name of SPOKEN) if (name in el.attributes) texts.push([`${here}[${name}]`, el.attributes[name]]);
    for (const child of el.children) {
      if (child instanceof FakeElement) visit(child, here);
      else if (child.trim()) texts.push([here, child]);
    }
  };
  visit(root, '');
  return texts;
}

/* Looks at a page in both languages at every stop, by switching it there and back, and collects
   what is wrong. `alike`: whether a text may be the same in both. */
export function createWalk(alike) {
  const states = new Set();
  const said = { vi: new Set(), en: new Set() };
  const problems = new Set();
  const controls = { withIcon: 0 }; // looked at, one page after the other
  return {
    states,
    said,
    problems,
    controls,
    // switchTo(language) switches the page. ours: texts of the user, shown as they are.
    look(root, switchTo, language, ours = []) {
      const other = language === 'vi' ? 'en' : 'vi';
      const before = textsOf(root);
      switchTo(other);
      const there = textsOf(root);
      switchTo(language);
      const back = textsOf(root);
      const { count, nameless } = namelessControls(root);
      controls.withIcon += count;
      for (const el of nameless) problems.add(`nothing but an icon, and no aria-label: ${el.tag} #${el.id} .${el.className}`);
      if (JSON.stringify(before) !== JSON.stringify(back)) {
        const i = back.findIndex((text, n) => JSON.stringify(text) !== JSON.stringify(before[n]));
        problems.add(`not the same after a switch and back: ${JSON.stringify(before[i])} became ${JSON.stringify(back[i])}`);
      }
      const [vi, en] = language === 'vi' ? [back, there] : [there, back];
      states.add(JSON.stringify(en));
      if (vi.length !== en.length) problems.add(`${vi.length} texts in Vietnamese, ${en.length} in English, first different: ${JSON.stringify(vi.find(([where], i) => !en[i] || en[i][0] !== where))}`);
      en.forEach(([where, text], i) => {
        said.en.add(text);
        if (vi[i]) said.vi.add(vi[i][1]);
        if (/^#(setup-)?lang-vi$/.test(where) || ours.includes(text)) return;
        if (hasVietnamese(text)) problems.add(`Vietnamese in English at ${where}: ${text}`);
        if (/undefined|\bnull\b|\bNaN\b|\[object|\{\w+\}/.test(text + (vi[i] || [])[1])) problems.add(`not a text at ${where}: ${text}`);
        if (vi[i] && vi[i][1] === text && /\p{L}/u.test(text) && !alike(text)) problems.add(`the same in both languages at ${where}: ${text}`);
      });
    },
    // The keys whose English was never on the page.
    unseen(table) {
      const all = [...said.en].join('\n').toLowerCase();
      return Object.entries(table).filter(([, { en }]) => {
        const pattern = en.toLowerCase().split(/\{\w+\}/).map((part) => part.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')).join('.*');
        return !new RegExp(`(?<!\\p{L})${pattern}(?!\\p{L})`, 'u').test(all);
      }).map(([key]) => key);
    },
  };
}

/* ---------- No network, one font ---------- */

export const FONTS = 'fonts/';

/* Every address that a file makes a page load, as [how, address]; and every way a script has to ask
   for one without an element. `text` is a whole file. */
export function loads(name, text) {
  const all = (how, pattern) => [...text.matchAll(pattern)].map((m) => [how, m[2] ?? m[1]]);
  if (name.endsWith('.css')) return [...all('url()', /url\(\s*(["']?)([^"')]*)\1\s*\)/g), ...all('@import', /@import\s+(["'])([^"']*)\1/g)];
  if (name.endsWith('.html')) {
    return [...text.matchAll(/<([a-z]+)([^>]*)>/gi)].flatMap(([, tag, rest]) => {
      return [...rest.matchAll(/\s(src|href|srcset|data|poster|action|formaction|style|on\w+)\s*=\s*("[^"]*"|'[^']*'|[^\s"'>]+)/gi)]
        .filter(([, attribute, value]) => !(tag === 'a' && value.replace(/["']/g, '').startsWith('#') && attribute === 'href'))
        .map(([, attribute, value]) => [`${tag} ${attribute}`, value.replace(/^["']|["']$/g, '')]);
    });
  }
  return [
    ...all('call', /(?<![\w.$])((?:window\.)?(?:fetch|importScripts|import)\s*\()/g),
    ...all('call', /\b(XMLHttpRequest|WebSocket|WebTransport|EventSource|sendBeacon|serviceWorker|SharedWorker|Worker|RTCPeerConnection|FontFace|Image\s*\(|Audio\s*\()/g),
  ];
}

// Anything that names another place, wherever it is written.
export const outside = (address) => /^\s*(?:[a-z][a-z\d+.-]*:|\/\/|\\\\)/i.test(address);
export const addresses = (text) => [...text.matchAll(/\b[a-z][a-z\d+.-]*:\/\/(?=[\w$[])[^\s"'`<>)]*|(?<=["'`(=])\/\/[\w-]+\.[^\s"'`<>)]*/gi)].map((m) => m[0]);

// The parts of `unicode-range`, as [weight, from, to].
export function fontRanges(css) {
  return [...css.matchAll(/@font-face\s*{([^}]*)}/g)].flatMap(([, face]) => {
    const [, weight] = face.match(/font-weight:\s*(\d+)/);
    const [, ranges] = face.match(/unicode-range:\s*([^;]+);/);
    return ranges.split(',').map((range) => {
      const [, from, to = from] = range.trim().match(/^U\+([\dA-F]+)(?:-([\dA-F]+))?$/i) || assert.fail(`not understood: ${range}`);
      return [weight, parseInt(from, 16), parseInt(to, 16)];
    });
  });
}
