// Consistency check for data.js, and of its texts in both languages. Run: node check-data.mjs
// Exits 1 when any fact table no longer matches the board or the manual, or when the page says
// something in the wrong language.
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
import {
  createWalk, failsLoudly, hasVietnamese, iconsInUse, keysInUse, loadPage, parallelTable, pictographs, shippedFiles, strayVietnamese, textsOf,
} from '../web-checks.mjs';

const require = createRequire(import.meta.url);
const HI75 = require('./data.js');
const T = require('./strings.js');
const { ICONS } = require('./icons.js');
const failures = [];
const check = (ok, message) => { if (!ok) failures.push(message); };
const duplicates = (list) => [...new Set(list.filter((v, i) => list.indexOf(v) !== i))];

const { layout, categories, actions, troubles, fRow } = HI75;

// --- Layout ---
const ROW_COUNTS = [13, 15, 15, 14, 14, 10];
const EPS = 1e-9;
const keyIds = layout.keys.map((k) => k.id);
const codes = layout.keys.map((k) => k.code);

check(layout.keys.length === 81, `layout has ${layout.keys.length} keys, expected 81`);
check(duplicates(keyIds).length === 0, `duplicate key ids: ${duplicates(keyIds)}`);
check(!keyIds.includes('knob'), 'the knob must not be listed as a key');
const codeless = layout.keys.filter((k) => !k.code).map((k) => k.id);
check(codeless.length === 1 && codeless[0] === 'fn', `only fn may lack an event code, got: ${codeless}`);
const realCodes = codes.filter(Boolean);
check(duplicates(realCodes).length === 0, `duplicate event codes: ${duplicates(realCodes)}`);

const outOfRange = layout.keys.filter((k) => !(k.row in ROW_COUNTS)).map((k) => k.id);
check(outOfRange.length === 0, `keys outside rows 0-5: ${outOfRange}`);
ROW_COUNTS.forEach((expected, row) => {
  const keys = layout.keys.filter((k) => k.row === row).sort((a, b) => a.x - b.x);
  check(keys.length === expected, `row ${row} has ${keys.length} keys, expected ${expected}`);
  keys.forEach((k, i) => {
    const next = keys[i + 1];
    if (next) check(k.x + k.w <= next.x + EPS, `row ${row}: ${k.id} overlaps ${next.id}`);
  });
});
const rightEdge = Math.max(...layout.keys.map((k) => k.x + k.w));
check(rightEdge <= 16.25 + EPS, `right edge is ${rightEdge}u, expected at most 16.25u`);

// --- Actions ---
const known = new Set([...keyIds, 'knob']);
const catIds = new Set(categories.map((c) => c.id));
const actionIds = actions.map((a) => a.id);
check(duplicates(actionIds).length === 0, `duplicate action ids: ${duplicates(actionIds)}`);

for (const a of actions) {
  check(Array.isArray(a.keys) && a.keys.length > 0, `${a.id}: no keys`);
  for (const id of [...(a.keys ?? []), ...(a.indicators ?? [])]) {
    check(known.has(id), `${a.id}: unknown key id "${id}"`);
  }
  check(catIds.has(a.cat), `${a.id}: unknown category "${a.cat}"`);
  check(T.isText(a.title), `${a.id}: no title`);
  check(a.press === 'tap' || a.press === 'hold', `${a.id}: press is "${a.press}"`);
  check(typeof a.verified === 'boolean', `${a.id}: verified is not a boolean`);
  if (a.verified === false) check(T.isText(a.verifyNote), `${a.id}: unverified without verifyNote`);
  if (a.legend !== undefined) {
    for (const legend of T.isText(a.legend) ? T.LANGUAGES.map((l) => a.legend[l]) : [a.legend]) {
      check(legend.length > 0 && legend.length <= 10, `${a.id}: legend "${legend}" must be 1-10 characters`);
    }
  }
}

// --- Fn combos: must equal the manual's table exactly ---
const MANUAL_FN_KEYS = [
  'esc', 'grave', '1', '2', '3', 'q', 'w', 'e', 'r', 'backslash', 'tab',
  'up', 'down', 'left', 'right', 'lwin', 'u', 'i', 'o', 'del', 'end', 'backspace',
];
const fnTargets = new Set(
  actions.filter((a) => a.keys.includes('fn')).flatMap((a) => a.keys.filter((k) => k !== 'fn')),
);
const missing = MANUAL_FN_KEYS.filter((k) => !fnTargets.has(k));
const extra = [...fnTargets].filter((k) => !MANUAL_FN_KEYS.includes(k));
check(missing.length === 0, `Fn combos missing from actions: ${missing}`);
check(extra.length === 0, `Fn combos not in the manual: ${extra}`);

// --- Cap legends: exactly one per Fn combo, none elsewhere ---
const legendCount = new Map();
for (const a of actions.filter((x) => x.legend !== undefined)) {
  for (const k of a.keys.filter((id) => id !== 'fn')) legendCount.set(k, (legendCount.get(k) ?? 0) + 1);
}
for (const k of new Set([...MANUAL_FN_KEYS, ...legendCount.keys()])) {
  const n = legendCount.get(k) ?? 0;
  const expected = MANUAL_FN_KEYS.includes(k) ? 1 : 0;
  check(n === expected, `key "${k}" has ${n} cap legends, expected ${expected}`);
}

// --- Troubleshooting and F row ---
for (const t of troubles) {
  check(actionIds.includes(t.actionId), `trouble "${t.symptom.en}": unknown action "${t.actionId}"`);
}
const F_KEYS = Array.from({ length: 12 }, (_, i) => `f${i + 1}`);
for (const mode of ['mac', 'win']) {
  const got = (fRow[mode] ?? []).map((f) => f.key);
  check(got.join() === F_KEYS.join(), `fRow.${mode} is [${got}], expected f1..f12`);
  for (const f of fRow[mode] ?? []) {
    check(Boolean(f.tap && f.withFn), `fRow.${mode}.${f.key}: missing tap or withFn`);
    if (f.verified === false) check(Boolean(f.verifyNote), `fRow.${mode}.${f.key}: unverified without verifyNote`);
  }
}

for (const id of Object.keys(HI75.keyNames)) check(known.has(id), `keyNames: unknown key id "${id}"`);

// --- Two languages ---
const FOLDER = fileURLToPath(new URL('./', import.meta.url));
const told = [];
function gate(name, body) {
  try {
    told.push(`${name}: ${body()}`);
  } catch (error) {
    failures.push(`${name}: ${String(error.message).split('\n').slice(0, 8).join('\n      ')}`);
  }
}

gate('Vietnamese only in strings.js', () => strayVietnamese(FOLDER, 'check-data.mjs'));
gate('the same keys and values in both languages', () => parallelTable(T.TABLE, []));
gate('keys in use', () => keysInUse(FOLDER, 'check-data.mjs', T.TABLE));
gate('a missing key or value fails at once', () => failsLoudly(T));

// --- Icons ---
gate('icons: named and there', () => iconsInUse(FOLDER, 'check-data.mjs', ICONS));
gate('icons: no pictures that are characters', () => pictographs(shippedFiles(FOLDER, 'check-data.mjs').map((name) => FOLDER + name)));
gate('icons: one for each group', () => {
  const icons = categories.map((c) => c.icon);
  assert.deepEqual(duplicates(icons), []);
  return `${icons.length} groups`;
});

// Names, legends of keys and what the manual says in English.
const NAMES = [
  'LEOBOG', 'Hi75C Pro', 'Fn', 'Game', 'Email', 'Mac', 'Win', 'Android', 'iOS', 'Reset', 'PrtSc', 'ScrLk', 'Pause', 'Ins', 'Home', 'Page Up', 'Page Down',
  ...layout.keys.flatMap((k) => [k.label, k.printed]), ...actions.flatMap((a) => a.effects?.names ?? []),
];
const isAlike = (text) => NAMES.includes(text.trim()) || /^(BT \d|2\.4G|(Fn \+ )?(\S|F\d+|Win|Tab|Esc|Del|End|Backspace))$/.test(text);

/* Opens the page and goes through everything that can be selected, filtered and searched for;
   at every stop it is looked at in both languages. */
const walk = createWalk(isAlike);
function openPage(language) {
  const hash = { value: '' };
  const page = loadPage(FOLDER, {
    language,
    window: { addEventListener() {}, setTimeout() {}, innerHeight: 1000, history: { replaceState(_, __, url) { hash.value = url; } } },
  });
  const search = page.$('search');
  return {
    ...page,
    look: () => walk.look(page.root, page.window.HI75Shortcuts.setLanguage, page.root.getAttribute('lang')),
    press: (selector, id) => page.root.querySelectorAll(selector).find((el) => Object.values(el.dataset).includes(id)).click(),
    type: (text) => { search.value = text; search.listeners.input(); },
    tasks: () => page.root.querySelectorAll('.task').map((el) => el.dataset.action),
  };
}

gate('the page in English is English', () => {
  for (const language of T.LANGUAGES) {
    const page = openPage(language);
    page.look();
    for (const id of actionIds) { page.press('.task', id); page.look(); }
    for (const id of known) { page.press('[aria-pressed]', id); page.look(); }
    page.root.querySelectorAll('.clear')[0].click();
    page.look();
    for (const id of [...catIds, 'all']) { page.press('.chip', id); page.look(); }
    page.type('qqqq');
    page.look();
    page.press('.chip', 'os');
    page.type('bluetooth');
    page.look();
  }
  assert.deepEqual([...walk.problems].slice(0, 5), []);
  assert.ok(walk.controls.withIcon > 100, `control: ${walk.controls.withIcon} controls with an icon`);
  const accented = [...walk.said.vi].filter(hasVietnamese).length;
  assert.ok(walk.states.size > 90 && accented > 300, `control: ${walk.states.size} states, ${accented} Vietnamese texts`);
  assert.deepEqual(walk.unseen(T.TABLE).filter((key) => !key.startsWith('words.')), [], 'texts that the page never showed');
  return `${walk.states.size} states, ${walk.said.en.size} English texts, ${accented} Vietnamese ones`;
});

gate('a switch keeps what is selected and searched for', () => {
  const page = openPage('vi');
  const title = () => textsOf(page.$('huong-dan')).map(([, text]) => text);
  page.press('.task', 'os-mac');
  assert.ok(title().includes('Chuyển sang chế độ Mac'), 'control');
  page.type('den');
  const found = page.tasks();
  assert.ok(found.includes('light-effect') && !found.includes('os-mac'), 'control: found without its accents');
  page.window.HI75Shortcuts.setLanguage('en');
  assert.equal(page.root.getAttribute('lang'), 'en');
  assert.ok(title().includes('Switch to Mac mode'), 'the panel');
  assert.deepEqual(textsOf(page.root).filter(([, text]) => hasVietnamese(text)), []);
  assert.ok(!page.tasks().includes('light-effect'), 'the search is done again, in English');
  page.type('light effect');
  assert.deepEqual(page.tasks(), ['light-effect', 'light-slower', 'light-faster']);
  assert.equal(page.$('board').children.length, layout.keys.length + 1, 'one board');
  return '1 switch';
});

// --- Report ---
const population =
  `${layout.keys.length} keys, ${actions.length} actions, ${fnTargets.size} fn combos, ` +
  `${legendCount.size} cap legends, ${troubles.length} troubles, ${fRow.mac.length}+${fRow.win.length} F-row entries`;
if (failures.length > 0) {
  console.error(`FAIL: ${failures.length} problem(s). Checked ${population}`);
  for (const f of failures) console.error(`  - ${f}`);
  process.exit(1);
}
console.log(`OK. Checked ${population}`);
for (const line of told) console.log(`  ${line}`);
