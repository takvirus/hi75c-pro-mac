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

// The files of a folder that go into the app: all but its own check; see copy-ui.sh.
export function shippedFiles(folder, check) {
  const names = readdirSync(folder).filter((name) => !name.startsWith('.'));
  for (const known of [check, 'index.html', TABLE_FILE, 'i18n.js']) assert.ok(names.includes(known), `control: ${known} is in the folder`);
  return names.filter((name) => name !== check);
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

export class FakeElement {
  constructor(tag) {
    Object.assign(this, { tag, children: [], attributes: {}, listeners: {}, className: '', hidden: false, disabled: false, tabIndex: 0, open: false });
    this.vars = {};
    this.style = { setProperty: (name, value) => { this.vars[name] = value; }, removeProperty: (name) => { delete this.vars[name]; } };
    this.classes = new Set(); // those toggled; the ones it was made with are in className
    const toggle = (name, on) => (on ? this.classes.add(name) : this.classes.delete(name));
    this.classList = { toggle, add: (name) => toggle(name, true), remove: (name) => toggle(name, false) };
  }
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
  }
  replaceChildren(...nodes) {
    for (const child of this.children) if (child instanceof FakeElement) child.parentElement = null;
    this.children = [];
    this.append(...nodes);
  }
  remove() {
    if (this.parentElement) this.parentElement.children = this.parentElement.children.filter((c) => c !== this);
    this.parentElement = null;
  }
  setAttribute(name, value) {
    this.attributes[name] = String(value);
    if (name === 'hidden') this.hidden = true;
    if (name === 'disabled') this.disabled = true;
    if (name === 'class') this.className = String(value);
  }
  getAttribute(name) { return name in this.attributes ? this.attributes[name] : null; }
  removeAttribute(name) { delete this.attributes[name]; }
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
  close() { this.open = false; }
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
    querySelectorAll: (selector) => root.querySelectorAll(selector), addEventListener() {},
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
  return {
    states,
    said,
    problems,
    // switchTo(language) switches the page. ours: texts of the user, shown as they are.
    look(root, switchTo, language, ours = []) {
      const other = language === 'vi' ? 'en' : 'vi';
      const before = textsOf(root);
      switchTo(other);
      const there = textsOf(root);
      switchTo(language);
      const back = textsOf(root);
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
