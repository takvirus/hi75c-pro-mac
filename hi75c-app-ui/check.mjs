// Checks the data, the mock keyboard, the write queue, the wizard and the page wiring.
// Usage: node check.mjs   (exit 1 on any failure)
//        node check.mjs --idle   only what the page does while nothing happens, with a table
import assert from 'node:assert/strict';
import { existsSync, readFileSync, readdirSync } from 'node:fs';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
import {
  FONTS, FakeElement, addresses, createWalk, failsLoudly, fontRanges, hasVietnamese, iconsInUse, keysInUse, loadPage, loads, outside, parallelTable, pictographs, shippedFiles, strayVietnamese, textsOf,
} from '../web-checks.mjs';

const require = createRequire(import.meta.url);
const file = (name) => fileURLToPath(new URL(name, import.meta.url));
const read = (name) => readFileSync(file(name), 'utf8');

const FX = require('./effects.js');
const T = require('./strings.js');
const { MOCK_CONFIG_HEX, createMockKeyboard, createNativeBridge } = require('./bridge.js');
const App = require('./app.js');
const Setup = require('./setup.js');

let failures = 0;
let passed = 0;
/* A check that opens pages runs twice: untouched, and then with every page looked at in both
   languages. The second alone would not do: a switch draws everything anew, and could hide that
   the page had forgotten to. */
const walking = { isOn: false, pages: 0 };
const onlyIdle = process.argv.includes('--idle');

async function check(name, body) {
  if (onlyIdle && !name.startsWith('idle: ')) return;
  try {
    Object.assign(walking, { isOn: false, pages: 0 });
    const population = await body();
    walking.isOn = true;
    if (walking.pages > 0) await body();
    passed += 1;
    console.log(`ok    ${name}${population ? ` (${population})` : ''}`);
  } catch (error) {
    failures += 1;
    console.log(`FAIL  ${name}\n      ${String(error.message).split('\n').slice(0, 6).join('\n      ')}`);
  }
}

const range = (from, to) => Array.from({ length: to - from + 1 }, (_, i) => from + i);
const diff = (a, b) => a.map((_, i) => i).filter((i) => a[i] !== b[i]);
const rejection = (fn) => {
  try {
    fn();
  } catch (error) {
    return error;
  }
  return assert.fail('expected a rejection');
};

// What the wizard measures on effect 8 of the mock's dump. Slots start at `base`.
const dumpWith = (values) => {
  const bytes = FX.hexToBytes(MOCK_CONFIG_HEX);
  for (const [offset, value] of Object.entries(values)) bytes[offset] = value;
  return FX.bytesToHex(bytes);
};
const evidenceFor = (base, max = 4) => ({
  before: dumpWith({ [base + 14]: 0 }), after: dumpWith({ [base + 14]: 1 }), maxSnapshot: dumpWith({ [base + 14]: max }),
});
const speedFor = (base, to = 0x37) => ({ speedBefore: dumpWith({ [base + 15]: 0x27 }), speedAfter: dumpWith({ [base + 15]: to }) });

const SOURCES = '../hi75c-driver/Sources/';

// Every effect the firmware has, from the driver's source.
function fnCycle() {
  const source = read(`${SOURCES}Hi75Core/FirmwareEffects.swift`);
  const [, list] = source.match(/static let fnCycle: \[Int\] = \[([\d, ]+)\]/) || assert.fail('fnCycle not found');
  const cycle = list.split(',').map(Number);
  assert.equal(cycle.length, 17, 'control: as many as the printed manual says');
  return cycle;
}

// The cases of OSMode, as { windows: 0, ... }, and the offset of the byte.
function osModes() {
  const source = read(`${SOURCES}Hi75Core/OSMode.swift`);
  const body = source.slice(source.indexOf('enum OSMode: UInt8'));
  const modes = [...body.matchAll(/^ *case (\w+) = (\d+)$/gm)].map((m) => [m[1], Number(m[2])]);
  assert.equal(modes.length, body.match(/^ *case\b/gm).length, 'control: every case is read');
  assert.ok(modes.some(([name]) => name === 'mac'), 'control: the scan finds mac');
  const [, offset] = body.match(/static let configOffset = (\d+)/) || assert.fail('configOffset not found');
  return { modes: Object.fromEntries(modes), offset: Number(offset) };
}

// A mock that has been measured. effectId: what it is on; may be a number that is no effect.
const settled = () => new Promise((resolve) => { setTimeout(resolve, 5); });
const listed = (keyboard) => keyboard.handle('listBackups').backups;
const calibrated = (effectId, osMode) => {
  const keyboard = createMockKeyboard({ effectId, osMode });
  keyboard.handle('calibrationSave', evidenceFor(58));
  return keyboard;
};

/* ---------- Texts that send the owner somewhere ----------
   node check.mjs --places lists them all. */

// The tabs and the sections of the page, by their names in one language. isHidden: not in the tab bar at first.
function placesOnPage(language, html = read('index.html')) {
  const tabs = [...html.matchAll(/<button [^>]*id="tab-(\w+)"[^>]*?( hidden)?><span data-i18n="([\w.]+)">/g)].map(([, id, hidden, key]) => ({ id, name: T.TABLE[key][language], isHidden: Boolean(hidden) }));
  const panels = html.split(/(?=<section class="panel[ "])/).slice(1);
  assert.equal(panels.length, tabs.length, 'control: a panel for each tab');
  const sections = panels.flatMap((panel, i) => [...panel.matchAll(/data-i18n="(section\.\w+)"/g)].map(([, key]) => ({ name: T.TABLE[key][language], tab: tabs[i].name })));
  return { tabs, sections };
}

/* Every tab and section `text` names, and what is wrong with them. `local`: headings close by that may
   be named without a tab. isLink: the text is that of the control that opens the place. */
function placesIn(text, language, { page = placesOnPage(language), local = [], isLink = false } = {}) {
  const plain = text.replace(/[“”"]/g, '').replace(/\s+/g, ' ');
  const isWord = (at) => !/^[\p{L}\p{N}]/u.test(plain.slice(at));
  const [found, wrong] = [[], []];
  const note = (kind, name) => {
    if (kind === 'section' && local.includes(name)) return;
    const place = page[`${kind}s`].find((p) => p.name === name);
    if (!place) wrong.push(`there is no ${kind} “${name}”`);
    else found.push(`${kind} ${name}`);
    if (place && place.isHidden && !isLink) wrong.push(`the tab “${name}” is hidden`);
  };
  const named = { tab: page.tabs.map((p) => p.name), section: page.sections.map((p) => p.name).concat(local) };
  if (language === 'vi') {
    for (const { 0: all, 1: word, index } of plain.matchAll(/(?<!\p{L}|\bthư )(thẻ|mục)(?!\p{L}) ?/giu)) {
      const kind = word.toLowerCase() === 'thẻ' ? 'tab' : 'section';
      const start = index + all.length;
      const rest = plain.slice(start);
      const name = named[kind].find((n) => rest.startsWith(n) && isWord(start + n.length));
      const isGeneral = kind === 'tab' ? /^(này|của ứng dụng|\\|$|\.)/.test(rest) : !/^\p{Lu}/u.test(rest);
      if (name || !isGeneral) note(kind, name || rest.split(/[.,;:(]/)[0]);
    }
  } else {
    for (const { 1: word, index } of plain.matchAll(/(?<![\p{L}-])(tabs?|sections?)(?!\p{L})/giu)) {
      const kind = /^tab/i.test(word) ? 'tab' : 'section';
      const before = plain.slice(0, index).trimEnd();
      if (/^(.*[ (])?(this|the|no)$/i.test(before) || before === '' || /Fn \+$/.test(before)) continue; // the last one is a key
      const name = named[kind].find((n) => before.endsWith(n));
      note(kind, name || before.split(' ').slice(-2).join(' '));
      const other = name && /s$/i.test(word) && before.slice(0, -name.length).match(/(\S+) and $/);
      if (other) note(kind, other[1]);
    }
  }
  // Named as a place would be, with a capital in the middle of a sentence, and without saying what it is.
  const names = { vi: 'Sao lưu|Thử nghiệm|Không dây', en: 'Backups|Lab|Wireless' }[language];
  const isPlace = language === 'vi' ? /(thẻ|mục) $/i : null;
  for (const { 0: name, index } of plain.matchAll(new RegExp(`(?<=[\\p{Ll},:] )(${names})(?!\\p{L})`, 'gu'))) {
    if (local.includes(name) || (isPlace ? isPlace.test(plain.slice(0, index)) : /^[\p{L} ]*? (tab|section)\b/u.test(plain.slice(index)))) continue;
    wrong.push(`“${name}” is named without saying what it is`);
  }
  // Whoever is sent to a section has to know the tab.
  for (const { name, tab } of page.sections) {
    if (!isLink && found.includes(`section ${name}`) && !found.includes(`tab ${tab}`)) wrong.push(`the section “${name}” without its tab`);
  }
  return { found, wrong };
}

// Everything the owner can read: [where, language, text, options].
function textsToRead() {
  const links = ['lab.show', 'lab.hide', 'backups.open'];
  const inLab = (language) => [T.TABLE['lab.bt.gathered'][language]]; // a heading of the lab, named next to it
  const tables = [['strings.js', T.TABLE], ['hi75c-pro/strings.js', require('../hi75c-pro/strings.js').TABLE]];
  const texts = tables.flatMap(([name, table]) => Object.entries(table).flatMap(([key, entry]) => Object.entries(entry).map(([language, text]) => [
    `${name} ${key}`, language, text, { isLink: links.includes(key), local: inLab(language) }])));
  const swift = readdirSync(file(SOURCES), { recursive: true }).filter((name) => name.endsWith('.swift')).sort();
  let labels = 0;
  for (const name of swift) {
    const source = read(SOURCES + name);
    const literals = [...source.matchAll(/\b(vi|en): (?:"{3}([\s\S]*?)"{3}|"((?:[^"\\]|\\.)*)")/g)];
    labels += literals.length;
    texts.push(...literals.map((m) => [`${name}:${source.slice(0, m.index).split('\n').length}`, m[1], (m[2] ?? m[3]).replace(/\\"/g, '"'), { local: inLab(m[1]) }]));
  }
  assert.ok(labels > 300, `control: ${labels} texts in ${swift.length} Swift files`);
  const guides = '../hi75c-driver/Guides/';
  for (const name of readdirSync(file(guides)).filter((n) => n.endsWith('.txt'))) {
    const text = read(guides + name);
    const language = hasVietnamese(text) ? 'vi' : 'en';
    const titles = text.split('\n').filter((line) => /\p{Lu}{2}/u.test(line) && line === line.toUpperCase()).map((line) => line[0] + line.slice(1).toLowerCase());
    for (const part of text.split(/\n\s*\n/)) texts.push([`Guides/${name}`, language, part, { local: titles }]);
  }
  return texts;
}

if (process.argv.includes('--places')) {
  const all = textsToRead().map(([where, language, text, options]) => [where, language, text, placesIn(text, language, options)]);
  const naming = all.filter(([, , , { found, wrong }]) => found.length + wrong.length > 0);
  for (const [where, language, text, { found, wrong }] of naming) console.log(`${wrong.length > 0 ? 'WRONG ' : 'ok    '}${where} [${language}] ${found.join(', ')}${wrong.map((w) => ` !! ${w}`).join('')}\n        ${text.replace(/\s+/g, ' ')}`);
  console.log(`\n${naming.length} of ${all.length} texts name a tab or a section, ${naming.filter(([, , , { wrong }]) => wrong.length > 0).length} wrongly`);
  process.exit(0);
}

await check('places: every text that names a tab or a section names one that is on the page, with its tab, and never the hidden one', () => {
  const texts = textsToRead();
  let naming = 0;
  const problems = [];
  const sources = new Set();
  for (const [where, language, text, options] of texts) {
    const { found, wrong } = placesIn(text, language, options);
    if (found.length > 0) { naming += 1; sources.add(where.split(/[ :]/)[0]); }
    problems.push(...wrong.map((why) => `${where} [${language}]: ${why}`));
  }
  assert.deepEqual(problems, []);
  // The guide lists the tabs by their keys, which no text shows: those of the tab bar and no other.
  const listed = [...read('app.js').matchAll(/\bt\('(tab\.\w+)'\)/g)].map((m) => T.TABLE[m[1]].vi);
  assert.deepEqual(listed, placesOnPage('vi').tabs.filter((tab) => !tab.isHidden).map((tab) => tab.name), 'the tabs of the guide');
  for (const known of ['strings.js', 'Hi75AppSupport/AppStrings.swift', 'Hi75Core/Strings.swift', 'Guides/Read']) assert.ok(sources.has(known), `control: ${known} has some, of ${[...sources]}`);

  // The control: what the texts said before is caught, each in its own way.
  const stale = [
    ['vi', 'Hãy cắm dây USB-C và khôi phục một bản ở thẻ Sao lưu.'], ['en', 'Connect the USB-C cable and restore a backup in the Backups tab.'],
    ['vi', 'Chưa cho phép ghi qua đầu thu 2.4G. Bật ở thẻ Thử nghiệm.'], ['en', 'Turn it on in the Lab tab.'], ['en', 'See the Lighting tab or the Lab tab.'],
    ['vi', 'trong thẻ "Sao lưu".'], ['en', 'in the “Backups” tab.'], ['en', 'in the Lighting and Backups tabs.'],
    ['vi', 'Bật ở mục Bluetooth của thẻ Bàn phím.'], ['en', 'in the Bluetooth section of the Keyboard tab.'],
    ['vi', 'Bật ở mục Không dây.'], ['en', 'Turn it on in the Wireless section.'], ['vi', 'Xem trong Sao lưu.'], ['en', 'Look under Backups.'], ['en', 'Open Lab first, then the Lab tab.'],
  ];
  for (const [language, text] of stale) assert.ok(placesIn(text, language).wrong.length > 0, `not caught: ${text}`);
  // And so is a place that goes away while the texts stay.
  const html = read('index.html');
  for (const key of ['section.wireless', 'section.backups', 'tab.light']) {
    const gone = html.replace(key.startsWith('tab') ? `><span data-i18n="${key}">` : `data-i18n="${key}"`, key.startsWith('tab') ? ` hidden><span data-i18n="${key}">` : '');
    assert.notEqual(gone, html, key);
    const counted = texts.filter(([, language, text, options]) => placesIn(text, language, { ...options, page: placesOnPage(language, gone) }).wrong.length > 0).length;
    assert.ok(counted > 0, `${key} is gone, and no text is caught`);
  }
  return `${naming} of ${texts.length} texts name one, ${stale.length} stale ones and 3 lost places caught`;
});

/* ---------- Data ---------- */

await check('effects: exactly those the firmware has, unique, named in vi and en, and 18 is not the storm', () => {
  const cycle = fnCycle();
  const named = FX.EFFECTS.map((e) => e.id);
  assert.deepEqual(cycle.filter((id) => !named.includes(id)), [], 'the keyboard can be in these, which have no name');
  assert.deepEqual(named.filter((id) => !cycle.includes(id)), [], 'named, but the firmware does not have them');
  assert.deepEqual(named, cycle, 'same order, none twice');
  for (const lang of ['vi', 'en']) {
    const names = FX.EFFECTS.map((e) => e.name[lang]);
    assert.ok(names.every((n) => typeof n === 'string' && n.trim() === n && n.length > 0), `blank ${lang} name`);
    assert.equal(new Set(names).size, cycle.length, `duplicate ${lang} name`);
  }
  const last = FX.effectById(18);
  assert.doesNotMatch(`${last.name.vi} ${last.name.en} ${last.vendor}`.normalize('NFC'), /storm|bão/i);
  return `${FX.EFFECTS.length} effects`;
});

await check('effects: each says whether it takes a colour and a speed, as in the vendor\'s table', () => {
  const cycle = fnCycle();
  const flags = ['takesColor', 'takesSpeed'];
  for (const id of cycle) {
    const effect = FX.effectById(id) || assert.fail(`effect ${id} is missing`);
    for (const flag of flags) assert.equal(typeof effect[flag], 'boolean', `effect ${id} lacks ${flag}`);
  }
  const without = (flag) => cycle.filter((id) => id !== FX.OFF_EFFECT && !FX.effectById(id)[flag]);
  assert.deepEqual(without('takesColor'), [3, 15, 16, 17]);
  assert.deepEqual(without('takesSpeed'), [1]);
  return `${cycle.length} effects, ${flags.length} flags each`;
});

await check('keyboard settings: offsets, range and knob modes are those of the driver; debounce has no way to be written', () => {
  const field = read(`${SOURCES}Hi75Core/Hypotheses.swift`);
  const offset = (name) => Number((field.match(new RegExp(`static let ${name} = (\\d+)`)) || assert.fail(`${name} not found`))[1]);
  assert.deepEqual([FX.SLEEP_OFFSET, FX.KNOB_OFFSET, FX.DEBOUNCE_OFFSET], ['sleepTimer', 'knobMode', 'debounce'].map(offset));
  const edit = read(`${SOURCES}Hi75Core/ConfigEdit.swift`);
  assert.match(edit, new RegExp(`static let sleepTimers = 0\\.\\.\\.${FX.SLEEP_MAX}\n`));
  assert.match(edit, /static let knobModes = 0\.\.\.1\n/);
  assert.deepEqual(FX.KNOB_MODES.map((m) => m.id).sort(), [0, 1]);
  const sleep = (units, lang) => FX.sleepText(units)[lang];
  assert.deepEqual(FX.SLEEP_PRESETS.map((u) => sleep(u, 'vi')), ['1 phút', '2 phút', '5 phút', '10 phút', '20 phút', 'Không ngủ']);
  assert.deepEqual([1, 3, 255].map((u) => sleep(u, 'vi')), ['30 giây', '1 phút 30 giây', '127 phút 30 giây']);
  assert.deepEqual([2, 40, 0, 1, 3].map((u) => sleep(u, 'en')), ['1 min', '20 min', 'Never', '30 sec', '1 min 30 sec']);
  return `${FX.SLEEP_PRESETS.length} presets`;
});

const quoted = (text) => [...text.matchAll(/'([^']*)'/g)].map((m) => m[1]);
const withoutComments = (text) => text.replace(/\/\*[\s\S]*?\*\//g, '').replace(/(^|\s)\/\/.*$/gm, '$1');

// The methods the page can call, from the driver's source.
function driverMethods() {
  const source = read(`${SOURCES}Hi75Core/Controller.swift`);
  const body = source.slice(source.indexOf('enum Method: String'), source.indexOf('public func handle('));
  return [...body.matchAll(/^ *case (.+)$/gm)].flatMap((m) => m[1].split(', '));
}

// What the app itself answers, from its source: the keyboard over Bluetooth.
function appMethods() {
  const source = read(`${SOURCES}Hi75AppSupport/BridgeService.swift`);
  const body = source.slice(source.indexOf('enum AppMethod: String'));
  const names = [...body.slice(0, body.indexOf('\n}')).matchAll(/^ *case (.+)$/gm)].flatMap((m) => m[1].split(', '));
  assert.ok(names.includes('wirelessState') && names.includes('wirelessOpenSettings'), 'control: the scan finds the first and the last');
  return names;
}

await check('methods: the mock has exactly those of the driver and of the app, and the page calls no other', () => {
  assert.deepEqual(createMockKeyboard().appMethods().sort(), appMethods().sort());
  assert.deepEqual(driverMethods().filter((name) => appMethods().includes(name)), [], 'one name, one meaning');
  const methods = [...driverMethods(), ...appMethods()];
  assert.ok(methods.includes('status') && methods.includes('restoreBackup'), 'control: the scan finds the first and the last');
  assert.deepEqual(createMockKeyboard().methods().sort(), driverMethods().sort());
  const app = withoutComments(read('app.js'));
  const [, map] = app.match(/const SETTING_METHODS = \{(.*)\};/);
  const [, own] = app.match(/const OWN_SWITCHES = \{(.*)\};/);
  const called = [...app.matchAll(/\bcall\('(\w+)'/g)].map((m) => m[1]).concat(quoted(map), quoted(own));
  assert.equal(called.length - quoted(map).length - quoted(own).length + 2, app.match(/(?<!\.)\bcall\(/g).length, 'control: every call is read');
  for (const method of called) assert.ok(methods.includes(method), method);
  return `${methods.length} methods, ${new Set(called).size} called by the page`;
});

// Lines of app.js, without comments, that contain `text`.
const appLines = (text) => withoutComments(read('app.js')).split('\n').map((line) => line.trim()).filter((line) => line.includes(text));

await check('colours: the page writes them in three places, each through writeColours and each started by a click', () => {
  const methods = driverMethods().filter((name) => /palette/i.test(name));
  assert.deepEqual(methods, ['setPaletteColour', 'resetPaletteColour', 'restorePalette'], 'what the driver offers');
  const writes = appLines('Palette').filter((line) => /'\w*Palette\w*'/.test(line));
  assert.deepEqual(writes, [
    "writeColours(() => call('setPaletteColour', params));",
    "writeColours(() => call('resetPaletteColour', params));",
    "const error = await writeColours(() => call('restorePalette'));",
  ]);
  assert.equal(appLines('writeColours(').length, writes.length + 1, 'and the function itself');
  // WebKit sends `input` and `change` while a colour is being dragged, so one listens, and only to redraw.
  const app = withoutComments(read('app.js'));
  assert.deepEqual([...app.matchAll(/\boninput\b.*?(?=,)|addEventListener\('input'.*/g)].map((m) => m[0]), ['oninput: () => update()']);
  assert.doesNotMatch(app, /\bonchange\b|addEventListener\('change'/);
  return `${writes.length} writes`;
});

await check('colours: which effects have their own, and the factory colours, are the same in the driver', () => {
  const source = read(`${SOURCES}Hi75Core/FirmwareEffects.swift`);
  const [, list] = source.match(/static let withoutColour: \[Int\] = \[([\d, ]+)\]/) || assert.fail('withoutColour not found');
  const [, game] = source.match(/static let customFlagEffect = (\d+)/) || assert.fail('customFlagEffect not found');
  const without = list.split(',').map(Number);
  assert.deepEqual(FX.EFFECTS.filter((e) => e.id !== FX.OFF_EFFECT && !e.takesColor).map((e) => e.id), without);
  assert.match(source, /withOwnColours = adjustable\.filter \{ !withoutColour\.contains\(\$0\) && \$0 != customFlagEffect \}/);
  const own = fnCycle().filter((id) => id !== FX.OFF_EFFECT && !without.includes(id) && id !== Number(game));
  assert.deepEqual(range(-1, 255).filter(FX.hasOwnColours), own);
  assert.equal(own.length, 11, 'control');
  const layout = read(`${SOURCES}Hi75Core/Palette.swift`);
  const row = layout.slice(layout.indexOf('static let factoryRow'), layout.indexOf('/// What the tail must hold'));
  const factory = [...row.matchAll(/0x([0-9A-F]{2})/g)].map((m) => m[1].toLowerCase()).join('');
  assert.equal(FX.COLORS.map((c) => c.rgb || '').join(''), factory);
  return `${own.length} with, ${without.length + 1} without`;
});

await check('OS modes: exactly those the firmware has, at the same offset, and the good one is Mac', () => {
  const { modes, offset } = osModes();
  const values = Object.values(modes);
  const named = FX.OS_MODES.map((m) => m.id);
  assert.deepEqual(values.filter((id) => !named.includes(id)), [], 'the keyboard can be in these, which have no name');
  assert.deepEqual(named.filter((id) => !values.includes(id)), [], 'named, but not in OSMode.swift');
  assert.equal(new Set(named).size, named.length, 'one named twice');
  assert.equal(FX.OS_MODE_OFFSET, offset);
  assert.equal(FX.MAC_MODE, modes.mac);
  for (const [name, id] of Object.entries(modes)) {
    assert.equal(FX.OS_MODES.find((m) => m.id === id).name.toLowerCase(), name, 'the name belongs to another mode');
  }
  return `${named.length} modes`;
});

await check('colours: exactly ids 0..7, each LED colour has a CSS token', () => {
  assert.deepEqual(FX.COLORS.map((c) => c.id), range(0, 7));
  const css = read('style.css');
  const tokens = FX.COLORS.map((c) => FX.tintFor(c.id, 1, 1, 0).token).filter(Boolean);
  for (const token of tokens) assert.match(css, new RegExp(`${token}: `), `${token} missing in style.css`);
  assert.equal(tokens.length, 7);
  return `${FX.COLORS.length} colours, ${tokens.length} tokens`;
});

await check('layout: 81 keys, same as the cheat sheet', () => {
  assert.equal(FX.LAYOUT.keys.length, 81);
  assert.equal(new Set(FX.LAYOUT.keys.map((k) => k.id)).size, 81);
  const source = file('../hi75c-pro/data.js');
  if (!existsSync(source)) return '81 keys; cheat sheet not present, comparison skipped';
  assert.deepEqual(FX.LAYOUT, require(source).layout);
  return `${FX.LAYOUT.keys.length} keys, compared with hi75c-pro/data.js`;
});

await check('design tokens: same blocks as the cheat sheet', () => {
  const source = file('../hi75c-pro/style.css');
  if (!existsSync(source)) return 'cheat sheet not present, comparison skipped';
  const theirs = readFileSync(source, 'utf8');
  const blocks = theirs.slice(theirs.indexOf(':root {'), theirs.indexOf('/* ---------- Base'));
  assert.ok(blocks.length > 1000, 'token blocks not found');
  assert.ok(read('style.css').includes(blocks.trim()), 'token blocks differ');
  return `${blocks.match(/--[\w-]+:/g).length} declarations`;
});

/* ---------- Bytes and tint ---------- */

await check('mock config: 128 bytes ending 5aa5, base 58 gives effect 8 at brightness 0', () => {
  const bytes = FX.hexToBytes(MOCK_CONFIG_HEX);
  assert.equal(bytes.length, 128);
  assert.ok(MOCK_CONFIG_HEX.endsWith('5aa5'));
  assert.ok(FX.trailerOK(bytes));
  assert.equal(FX.bytesToHex(bytes), MOCK_CONFIG_HEX);
  assert.equal(bytes[FX.EFFECT_OFFSET], 8);
  const slots = FX.decodeSlots(bytes, 58);
  assert.equal(slots.length, 18);
  assert.deepEqual(slots[7], { effect: 8, brightness: 0, speed: 3, color: 7 });
  assert.deepEqual(slots[9], { effect: 10, brightness: 4, speed: 3, color: 7 });
  assert.deepEqual(slots[12], { effect: 13, brightness: 4, speed: 1, color: 7 });
  assert.throws(() => FX.hexToBytes('abc'));
  return `${bytes.length} bytes, ${slots.length} slots`;
});

await check('tint: off at 0, rises with brightness, hue sweeps for multicolour only', () => {
  let cases = 0;
  for (const { id } of FX.COLORS) {
    for (const max of range(1, 9)) {
      const levels = range(0, max).map((b) => FX.tintFor(id, b, max, 0.5).strength);
      assert.equal(levels[0], 0);
      assert.equal(levels[max], 1);
      for (let i = 1; i < levels.length; i += 1) assert.ok(levels[i] > levels[i - 1]);
      cases += levels.length;
    }
  }
  assert.equal(FX.tintFor(0, 9, 4, 0).strength, 1, 'a level above the maximum is clamped');
  assert.equal(FX.tintFor(2, 1, 4, 0).hue, null);
  assert.ok(FX.tintFor(7, 1, 4, 0).hue < FX.tintFor(7, 1, 4, 1).hue);
  return `${cases} levels`;
});

/* ---------- Mock keyboard ---------- */

for (const [base, offset] of [[58, 72], [64, 78]]) {
  await check(`mock base ${base}: Fn+↑ changes only byte ${offset}, by +1`, () => {
    const keyboard = createMockKeyboard();
    keyboard.setBase(base);
    const before = keyboard.bytes();
    keyboard.pressFn('up');
    const after = keyboard.bytes();
    assert.deepEqual(diff(before, after), [offset]);
    assert.equal(after[offset], before[offset] + 1);
    assert.ok(FX.trailerOK(after));
    keyboard.pressFn('right');
    assert.deepEqual(diff(after, keyboard.bytes()), [offset + 1]);
    return `${before.length} bytes compared, twice`;
  });

  await check(`wizard on mock base ${base}: measures it and unlocks writing`, () => {
    const keyboard = createMockKeyboard();
    keyboard.setBase(base);
    const hex = () => keyboard.handle('snapshot').rawHex;
    const observe = (kind, arrow) => {
      const before = hex();
      keyboard.pressFn(arrow);
      const after = hex();
      return { type: 'analyzed', result: keyboard.handle('calibrationAnalyze', { before, after, kind }), before, after };
    };
    assert.equal(rejection(() => keyboard.handle('setLighting', { color: 2 })).code, 'not_calibrated');
    const brightness = observe('brightness', 'up');
    let state = App.wizardReduce(App.wizardInitial(), brightness);
    assert.equal(state.step, 'max');
    for (let i = 0; i < 6; i += 1) keyboard.pressFn('up');
    const maxSnapshot = hex();
    state = App.wizardReduce(state, { type: 'maxRead', rawHex: maxSnapshot });
    assert.equal(state.step, 'speed');
    const speed = observe('speed', 'right');
    state = App.wizardReduce(state, speed);
    assert.deepEqual(state.evidence, {
      before: brightness.before, after: brightness.after, maxSnapshot, speedBefore: speed.before, speedAfter: speed.after,
    });
    const { measuredAt, ...saved } = keyboard.handle('calibrationSave', state.evidence);
    assert.deepEqual(saved, { slotBase: base, brightnessMax: 4, speedFasterIsHigher: true });
    assert.ok(measuredAt);

    const before = keyboard.bytes();
    const reading = keyboard.handle('setLighting', { effectId: 8, color: 2 });
    assert.deepEqual(diff(before, keyboard.bytes()), [offset + 1]);
    assert.deepEqual(App.slotOf(reading), { effect: 8, brightness: 4, speed: 4, color: 2 });
    return 'brightness, max, speed, save, write';
  });
}

await check('mock effects: each one can be set, with the flag the firmware keeps for it; off has nothing to adjust', () => {
  const keyboard = createMockKeyboard();
  keyboard.handle('calibrationSave', evidenceFor(58));
  for (const id of [...fnCycle(), 0, 18, 5]) { // so both ways into and out of 18
    const before = keyboard.bytes();
    keyboard.handle('setLighting', { effectId: id });
    const after = keyboard.bytes();
    assert.deepEqual([after[FX.EFFECT_OFFSET], after[9]], [id, id === 18 ? 1 : 0]);
    assert.ok(diff(before, after).every((i) => i === 9 || i === FX.EFFECT_OFFSET), `effect ${id}`);
  }
  const values = { brightness: 1, speed: 1, color: 1 };
  for (const [field, value] of Object.entries(values)) {
    assert.equal(rejection(() => keyboard.handle('setLighting', { effectId: 0, [field]: value })).code, 'effect_not_adjustable');
  }
  keyboard.handle('setLighting', { effectId: 0 });
  const off = keyboard.bytes();
  for (const [field, value] of Object.entries(values)) {
    assert.equal(rejection(() => keyboard.handle('setLighting', { [field]: value })).code, 'effect_not_adjustable');
  }
  for (const arrow of ['up', 'down', 'left', 'right']) keyboard.pressFn(arrow);
  assert.deepEqual(keyboard.bytes(), off);
  assert.deepEqual(keyboard.handle('readState').slots.map((s) => s.effect), range(1, 18));
  return '17 effects, 6 refusals';
});

await check('mock effects: numbers that are no effect cannot be chosen, nor adjusted when the keyboard is on one', () => {
  const cycle = fnCycle();
  const refused = [];
  for (const id of range(-1, 255)) {
    const keyboard = calibrated();
    const before = keyboard.bytes();
    let code = null;
    try { keyboard.handle('setLighting', { effectId: id }); } catch (error) { code = error.code; }
    assert.equal(code, cycle.includes(id) ? null : 'out_of_range', `effect ${id}`);
    if (code) {
      refused.push(id);
      assert.deepEqual(keyboard.bytes(), before);
    }
  }
  assert.equal(refused.length, 257 - 17);
  const missing = range(0, 20).filter((id) => !cycle.includes(id));
  assert.deepEqual(missing, [9, 14, 19, 20]);
  for (const start of missing) {
    for (const patch of [{ brightness: 1 }, { speed: 1 }, { color: 1 }]) {
      assert.equal(rejection(() => calibrated(start).handle('setLighting', patch)).code, 'effect_not_adjustable', `${start}`);
    }
    for (const id of cycle) {
      const reading = calibrated(start).handle('setLighting', { effectId: id });
      const bytes = FX.hexToBytes(reading.rawHex);
      assert.deepEqual([reading.effectId, bytes[FX.CUSTOM_FLAG_OFFSET]], [id, id === 18 ? 1 : 0], `${start} to ${id}`);
    }
  }
  return `${refused.length} numbers refused, ${missing.length} starting points`;
});

await check('mock settings: one byte each, any value read as it is, out of range and odd parameters refused', () => {
  for (const [method, name, offset, max] of [['setSleepTimer', 'sleepTimer', 24, 40], ['setKnobMode', 'knobMode', 26, 1]]) {
    for (const held of [0, 1, 2, 3, 200, 255]) {
      for (const value of range(0, max)) {
        const keyboard = createMockKeyboard(); // not measured: these need no calibration
        keyboard.poke(offset, held);
        const before = keyboard.bytes();
        assert.equal(keyboard.handle('readState').settings[name], held);
        assert.equal(keyboard.handle(method, { value }).settings[name], value);
        assert.deepEqual(diff(before, keyboard.bytes()), held === value ? [] : [offset]);
        assert.equal(keyboard.handle('status').backups, held === value ? 3 : 4);
      }
    }
    const keyboard = createMockKeyboard();
    for (const value of [-1, max + 1, 256]) assert.equal(rejection(() => keyboard.handle(method, { value })).code, 'out_of_range');
    for (const params of [{}, { value: '1' }, { value: 1.5 }, { value: 1, x: 1 }]) assert.equal(rejection(() => keyboard.handle(method, params)).code, 'invalid_params');
  }
  return '2 settings';
});

await check('mock colours: a colour goes into its slot and the effect uses it; reset, restore and refusals as in the driver', () => {
  const types = read(`${SOURCES}Hi75Core/ControllerTypes.swift`);
  const reply = types.slice(types.indexOf('struct StateReply'), types.indexOf('struct SnapshotReply'));
  const keys = [...reply.matchAll(/^    (?:@Nullable )?public (?:let|var) (\w+):/gm)].map((m) => m[1]);
  assert.ok(keys.includes('effectId') && keys.includes('palette'), 'control: the scan finds known keys');
  assert.deepEqual(Object.keys(calibrated().handle('readState')).sort(), keys.sort());
  let population = 0;
  for (const effectId of fnCycle().filter(FX.hasOwnColours)) {
    for (const slot of range(0, 6)) {
      const keyboard = calibrated();
      const [before, config] = [keyboard.paletteBytes(), keyboard.bytes()];
      const reading = keyboard.handle('setPaletteColour', { effectId, slot, rgb: '0a0B0c' });
      const at = 21 * effectId + 3 * slot;
      assert.deepEqual(diff(before, keyboard.paletteBytes()).every((i) => i >= at && i < at + 3), true);
      assert.deepEqual(keyboard.paletteBytes().slice(at, at + 3), [10, 11, 12]);
      assert.deepEqual([reading.effectId, App.slotOf(reading).color], [effectId, slot]);
      assert.ok(diff(config, keyboard.bytes()).every((i) => i === FX.EFFECT_OFFSET || i === 59 + 2 * (effectId - 1)));
      assert.deepEqual(FX.ownColours(reading, effectId)[slot], { rgb: '0a0b0c', isFactory: false });
      const reset = keyboard.handle('resetPaletteColour', { effectId, slot });
      assert.deepEqual(FX.ownColours(reset, effectId)[slot], { rgb: FX.COLORS[slot].rgb, isFactory: true });
      assert.deepEqual(keyboard.paletteBytes(), before);
      population += 1;
    }
  }
  const keyboard = calibrated();
  const code = (method, params) => rejection(() => keyboard.handle(method, params)).code;
  assert.equal(code('restorePalette', {}), 'backup_not_found');
  assert.equal(keyboard.handle('status').originalPalette, 'none');
  for (const effectId of [-1, 0, 3, 9, 14, 15, 16, 17, 18, 19]) {
    assert.equal(code('setPaletteColour', { effectId, slot: 0, rgb: '010203' }), 'out_of_range', `${effectId}`);
    assert.equal(code('resetPaletteColour', { effectId, slot: 0 }), 'out_of_range', `${effectId}`);
  }
  for (const slot of [-1, 7, 1.5]) assert.equal(code('setPaletteColour', { effectId: 1, slot, rgb: '010203' }), 'out_of_range');
  for (const params of [{}, { effectId: 1, slot: 0 }, { effectId: 1, slot: 0, rgb: '#010203' }, { effectId: 1, slot: 0, rgb: '010203', x: 1 }]) {
    assert.equal(code('setPaletteColour', params), 'invalid_params');
  }
  assert.equal(rejection(() => createMockKeyboard().handle('setPaletteColour', { effectId: 1, slot: 0, rgb: '010203' })).code, 'not_calibrated');
  const factory = keyboard.paletteBytes();
  for (const effectId of [1, 5]) keyboard.handle('setPaletteColour', { effectId, slot: 2, rgb: '010203' });
  assert.equal(keyboard.handle('status').originalPalette, 'saved');
  keyboard.handle('restorePalette', {});
  assert.deepEqual(keyboard.paletteBytes(), factory);
  return `${population} slots`;
});

await check('mock errors: every contract code is reachable, and a failed write changes nothing', () => {
  const keyboard = createMockKeyboard();
  const code = (patch) => rejection(() => keyboard.handle('setLighting', patch)).code;
  const seen = [code({ brightness: 1 })];
  keyboard.handle('calibrationSave', evidenceFor(58));
  seen.push(code({ brightness: 5 }), code({ speed: 5 }), code({ color: 8 }), code({ effectId: 19 }));
  keyboard.setFailVerification(true);
  const before = keyboard.bytes();
  seen.push(code({ brightness: 1 }));
  assert.deepEqual(keyboard.bytes(), before);
  keyboard.setModel('B7');
  seen.push(code({ brightness: 1 }));
  keyboard.setConnected(false);
  seen.push(code({ brightness: 1 }));
  keyboard.setBusy(true);
  seen.push(code({ brightness: 1 }));
  assert.deepEqual(seen, [
    'not_calibrated', 'out_of_range', 'out_of_range', 'out_of_range', 'out_of_range',
    'write_verification_failed', 'wrong_model', 'device_not_found', 'busy',
  ]);
  return `${new Set(seen).size} codes in ${seen.length} calls`;
});

await check('mock calibrationSave: concludes from the evidence, refuses what does not add up', () => {
  for (const base of FX.SLOT_BASES) {
    for (const [speed, faster] of [[{}, null], [speedFor(base), true], [speedFor(base, 0x17), false]]) {
      const { measuredAt, ...saved } = createMockKeyboard().handle('calibrationSave', { ...evidenceFor(base, 9), ...speed });
      assert.deepEqual(saved, { slotBase: base, brightnessMax: 9, speedFasterIsHigher: faster });
    }
  }
  const good = { ...evidenceFor(58), ...speedFor(58) };
  const bad = {
    'nothing changed': [{ after: good.before }, 'calibration_inconclusive'],
    'two bytes changed': [{ after: dumpWith({ 72: 1, 78: 3 }) }, 'calibration_inconclusive'],
    'two steps': [{ after: dumpWith({ 72: 2 }) }, 'calibration_inconclusive'],
    'not a slot': [{ after: dumpWith({ 30: 2 }) }, 'calibration_inconclusive'],
    'another effect at maximum': [{ maxSnapshot: dumpWith({ 10: 9, 72: 4 }) }, 'calibration_inconclusive'],
    'maximum below observed': [{ before: dumpWith({ 72: 3 }), after: dumpWith({ 72: 4 }), maxSnapshot: dumpWith({ 72: 3 }) }, 'calibration_inconclusive'],
    'maximum 0': [{ maxSnapshot: dumpWith({ 72: 0 }) }, 'calibration_inconclusive'],
    'maximum 10': [{ maxSnapshot: dumpWith({ 72: 10 }) }, 'calibration_inconclusive'],
    'speed on another base': [speedFor(64), 'calibration_inconclusive'],
    'speed unchanged': [{ speedAfter: good.speedBefore }, 'calibration_inconclusive'],
    'half a speed pair': [{ speedAfter: undefined }, 'invalid_params'],
    'short dump': [{ maxSnapshot: good.maxSnapshot.slice(2) }, 'invalid_params'],
    'bad trailer': [{ after: '0'.repeat(256) }, 'bad_trailer'],
    'the old parameters': [{ slotBase: 58, brightnessMax: 4 }, 'invalid_params'],
  };
  const keyboard = createMockKeyboard();
  for (const [name, [change, code]] of Object.entries(bad)) {
    assert.equal(rejection(() => keyboard.handle('calibrationSave', { ...good, ...change })).code, code, name);
    assert.equal(keyboard.handle('status').calibration, null, name);
  }
  return `6 accepted, ${Object.keys(bad).length} refused`;
});

await check('mock backups: three to start, one of them a self-test state, one more per write, restore brings the bytes back', () => {
  const keyboard = createMockKeyboard();
  const count = () => listed(keyboard).length;
  assert.equal(count(), 3);
  assert.deepEqual(listed(keyboard).map((b) => b.selfTestState), [false, true, false]);
  keyboard.handle('calibrationSave', evidenceFor(58));
  const original = keyboard.bytes();
  keyboard.handle('setLighting', { effectId: 3 });
  assert.equal(count(), 4);
  const [newest] = listed(keyboard);
  assert.equal(newest.effectId, 8);
  assert.equal(newest.selfTestState, false);
  assert.equal(newest.bytes, undefined);
  keyboard.handle('restoreBackup', { id: newest.id });
  assert.deepEqual(keyboard.bytes(), original);
  assert.equal(count(), 5);
  return `${count()} backups at the end`;
});

await check('mock restore: like the driver, it keeps the OS mode of now and fixes the flag, all else is the backup', () => {
  const { offset } = osModes();
  let population = 0;
  for (const effectId of fnCycle()) { // the dump holds flag 0, so the backup of 18 has the wrong one
    for (const then of [0, 1, 2, 3, 9, 255]) {
      for (const now of [0, 1, 2, 3, 9, 255]) {
        const keyboard = createMockKeyboard({ effectId, osMode: then });
        const saved = keyboard.bytes();
        assert.equal(saved[FX.CUSTOM_FLAG_OFFSET], 0, 'control');
        const [{ id }] = listed(keyboard);
        keyboard.handle('calibrationSave', evidenceFor(58));
        keyboard.handle('setLighting', { effectId: effectId === 18 ? 3 : 18 }); // the other flag, too
        keyboard.setOsMode(now);
        const reply = keyboard.handle('restoreBackup', { id });
        const expected = saved.slice();
        expected[offset] = now;
        expected[FX.CUSTOM_FLAG_OFFSET] = effectId === 18 ? 1 : 0;
        assert.deepEqual(keyboard.bytes(), expected, `effect ${effectId}, mode ${then} onto ${now}`);
        assert.equal(reply.rawHex, FX.bytesToHex(expected));
        population += 1;
      }
    }
  }
  return `${population} restores`;
});

await check('native transport: string and object replies, JSON and plain rejections', async () => {
  const sent = [];
  const answer = (value) => createNativeBridge({ postMessage: async (m) => { sent.push(m); return value; } }).call('status');
  const refuse = (message) => createNativeBridge({ postMessage: async () => { throw new Error(message); } }).call('status').then(() => assert.fail('resolved'), (e) => e);
  assert.deepEqual(await answer('{"a":1}'), { a: 1 });
  assert.deepEqual(await answer({ a: 1 }), { a: 1 });
  assert.deepEqual(sent[0], { method: 'status', params: {} });
  assert.deepEqual(await refuse('{"code":"wrong_model","message":{"vi":"Sai","en":"Wrong"}}'), { code: 'wrong_model', message: { vi: 'Sai', en: 'Wrong' } });
  assert.equal((await refuse('{"code":"wrong_model","message":"Sai"}')).code, 'unknown', 'a message in one language only');
  const plain = await refuse('boom');
  assert.equal(plain.code, 'unknown');
  for (const lang of T.LANGUAGES) assert.match(plain.message[lang], /boom/);
  assert.equal((await answer('not json').catch((e) => e)).code, 'bad_reply');
  return '6 reply shapes';
});

await check('status: the mock has the keys of the native reply, and the mode only while the keyboard can be read', () => {
  const types = read(`${SOURCES}Hi75Core/ControllerTypes.swift`);
  const reply = types.slice(types.indexOf('struct StatusReply'), types.indexOf('struct CalibrationReply'));
  const keys = [...reply.matchAll(/public (?:let|var) (\w+):/g)].map((m) => m[1]);
  assert.ok(keys.includes('connection') && keys.includes('osMode'), 'control: the scan finds known keys');
  const keyboard = createMockKeyboard();
  assert.deepEqual(Object.keys(keyboard.handle('status')).sort(), keys.sort());
  assert.equal(keyboard.handle('status').osMode, osModes().modes.mac, 'the default');
  const before = keyboard.bytes();
  keyboard.setOsMode(9);
  assert.deepEqual([keyboard.handle('status').osMode, diff(before, keyboard.bytes())], [9, [osModes().offset]]);
  keyboard.setModel('B7');
  assert.equal(keyboard.handle('status').osMode, null, 'another model');
  keyboard.setModel('A3');
  keyboard.setConnected(false);
  assert.equal(keyboard.handle('status').osMode, null, 'unplugged');
  return `${keys.length} keys`;
});

/* ---------- Write queue ---------- */


const intent = (field, value) => ({ type: 'intent', field, value });

// Plays the queue against the mock: applies choices, then answers writes until idle.
function play(keyboard, choices) {
  let queue = App.createQueue(keyboard.handle('readState'));
  const writes = [];
  for (const [field, value] of choices) queue = App.queueReduce(queue, intent(field, value));
  const waiting = queue;
  while (queue.inflight) {
    writes.push(queue.inflight);
    queue = App.queueReduce(queue, { type: 'written', reading: keyboard.handle('setLighting', queue.inflight) });
  }
  return { queue, writes, waiting };
}

await check('queue: three rapid intents, one write in flight, last one wins', () => {
  const { queue, writes, waiting } = play(calibrated(), [['brightness', 1], ['brightness', 2], ['brightness', 3]]);
  assert.deepEqual(waiting.inflight, { effectId: 8, brightness: 1 });
  assert.deepEqual(waiting.pending, [{ effectId: 8, brightness: 3 }]);
  assert.equal(App.slotOf(App.queueView(waiting)).brightness, 3, 'the page already shows the last intent');
  assert.equal(waiting.saved, false);
  assert.deepEqual(writes, [{ effectId: 8, brightness: 1 }, { effectId: 8, brightness: 3 }]);
  assert.equal(App.slotOf(queue.confirmed).brightness, 3);
  assert.equal(queue.saved, true);
  return `3 intents, ${writes.length} writes`;
});

await check('queue: a slot change never lands in another effect', () => {
  const { queue, writes } = play(calibrated(), [['color', 1], ['brightness', 2], ['effectId', 2], ['effectId', 5], ['speed', 1]]);
  assert.deepEqual(writes, [{ effectId: 8, color: 1 }, { effectId: 8, brightness: 2 }, { effectId: 5, speed: 1 }]);
  assert.equal(queue.confirmed.effectId, 5);
  assert.deepEqual(queue.confirmed.slots[7], { effect: 8, brightness: 2, speed: 3, color: 1 });
  assert.deepEqual(queue.confirmed.slots[4], { effect: 5, brightness: 4, speed: 1, color: 7 });
  assert.deepEqual(queue.confirmed.slots[1], { effect: 2, brightness: 4, speed: 3, color: 7 });
  return `${writes.length} writes over 2 effects`;
});

await check('queue: every write names the effect on screen, whatever control was used', () => {
  const values = { effectId: 3, brightness: 2, speed: 1, color: 4 };
  assert.deepEqual(Object.keys(values).sort(), ['effectId', ...App.SLOT_FIELDS].sort(), 'every control is covered');
  for (const [field, value] of Object.entries(values)) {
    const [write, ...others] = play(calibrated(), [[field, value]]).writes;
    assert.deepEqual(write, { effectId: 8, [field]: value }, field);
    assert.equal(others.length, 0);
  }
  // The effect was changed on the keyboard itself since the page last read it.
  const keyboard = calibrated();
  const queue = App.queueReduce(App.createQueue(keyboard.handle('readState')), intent('brightness', 2));
  keyboard.handle('setLighting', { effectId: 5 });
  const before = keyboard.bytes();
  keyboard.handle('setLighting', queue.inflight);
  assert.deepEqual(diff(before, keyboard.bytes()), [FX.EFFECT_OFFSET, 72], 'effect 5 keeps its settings');

  // And the page has no other way to write: one place makes intents, one sends them.
  const app = read('app.js');
  const lines = (text) => app.split('\n').filter((line) => line.includes(text)).map((line) => line.trim());
  assert.deepEqual(lines("type: 'intent'"), ["const pick = (field) => (value) => { if (isFree()) dispatch({ type: 'intent', field, value }); };"]);
  assert.deepEqual(lines("'setLighting'"), ["const reading = await call('setLighting', patch);"]);
  assert.deepEqual(lines('send(').filter((l) => !l.startsWith('async function')), ['if (inflight && inflight !== before) send(inflight);']);
  return `${Object.keys(values).length} controls`;
});

await check('queue: choosing the current value writes nothing', () => {
  const { writes } = play(calibrated(), [['brightness', 0], ['effectId', 8]]);
  assert.deepEqual(writes, []);
  const back = play(calibrated(), [['brightness', 1], ['brightness', 2], ['brightness', 1]]);
  assert.deepEqual(back.writes, [{ effectId: 8, brightness: 1 }]);
  const there = play(calibrated(), [['brightness', 1], ['effectId', 2], ['effectId', 8]]);
  assert.deepEqual(there.writes, [{ effectId: 8, brightness: 1 }]);
  return '3 sequences';
});

await check('queue: an error restores the previous value and drops what was waiting', () => {
  let queue = App.createQueue(calibrated().handle('readState'));
  const before = App.queueView(queue);
  for (const [field, value] of [['brightness', 3], ['color', 2]]) queue = App.queueReduce(queue, intent(field, value));
  assert.notDeepEqual(App.queueView(queue), before);
  queue = App.queueReduce(queue, { type: 'failed', code: 'write_verification_failed', message: 'x' });
  assert.deepEqual(App.queueView(queue), before);
  assert.deepEqual([queue.inflight, queue.pending, queue.saved], [null, [], false]);
  assert.deepEqual(queue.error, { field: 'brightness', code: 'write_verification_failed', message: 'x' });
  queue = App.queueReduce(queue, intent('brightness', 3));
  assert.equal(queue.error, null);
  const stale = App.queueReduce(queue, { type: 'synced', reading: before });
  assert.equal(stale, queue, 'a read must not overwrite a write in flight');
  return '2 intents rolled back';
});

/* ---------- Wizard ---------- */

const { before: dark, after: lit } = evidenceFor(58);
const { speedBefore, speedAfter } = speedFor(58);
const hit = (extra) => ({ type: 'analyzed', before: dark, after: lit, result: { ok: true, slotBase: 58, offset: 72, from: 0, to: 1, effectId: 8, speedFasterIsHigher: null, message: '', ...extra } });
const speedHit = (extra) => ({ ...hit({ offset: 73, from: 2, to: 3, speedFasterIsHigher: true, ...extra }), before: speedBefore, after: speedAfter });
const miss = { type: 'analyzed', before: 'x', after: 'y', result: { ok: false, slotBase: null, message: 'chưa rõ' } };
const maxRead = (value, effect = 8) => ({ type: 'maxRead', rawHex: dumpWith({ 72: value, 10: effect }) });
const run = (...events) => events.reduce(App.wizardReduce, App.wizardInitial());

await check('wizard: brightness, max, speed or skip, save, done', () => {
  const steps = [[], [hit()], [hit(), maxRead(4)], [hit(), maxRead(4), { type: 'skip' }], [hit(), maxRead(4), { type: 'skip' }, { type: 'saved' }]].map((e) => run(...e).step);
  assert.deepEqual(steps, ['brightness', 'max', 'speed', 'save', 'done']);
  return `${steps.length} steps`;
});

await check('wizard: keeps the evidence of the accepted presses only, and saves nothing else', () => {
  const light = { before: dark, after: lit, maxSnapshot: maxRead(4).rawHex };
  assert.deepEqual(run(miss, hit(), maxRead(0), maxRead(4), { type: 'skip' }).evidence, light);
  assert.deepEqual(run(hit(), maxRead(4), miss, speedHit()).evidence, { ...light, speedBefore, speedAfter });
  assert.match(read('app.js'), /call\('calibrationSave', run\.state\.evidence\)/);
  for (const speed of [{ type: 'skip' }, speedHit()]) {
    const saved = createMockKeyboard().handle('calibrationSave', run(hit(), maxRead(4), speed).evidence);
    assert.deepEqual([saved.slotBase, saved.brightnessMax], [58, 4]);
  }
  return '2 ways through';
});

await check('wizard: anything inconclusive keeps the step and says why', () => {
  const cases = [
    ['brightness', [miss]],
    ['brightness', [hit({ slotBase: null })]],
    ['max', [hit(), maxRead(0)]],
    ['max', [hit(), maxRead(10)]],
    ['max', [hit({ from: 4, to: 3 }), maxRead(3)]],
    ['speed', [hit(), maxRead(4), miss]],
    ['speed', [hit(), maxRead(4), speedHit({ slotBase: 64 })]],
    ['save', [hit(), maxRead(4), { type: 'skip' }, { type: 'saveFailed', message: '' }]],
    ['save', [hit(), maxRead(4), { type: 'skip' }, { type: 'saveFailed', code: 'busy', message: 'bận' }]],
  ];
  for (const [step, events] of cases) {
    const state = run(...events);
    assert.equal(state.step, step);
    assert.ok(state.message, `${step}: no message`);
  }
  const moved = run(hit(), maxRead(4, 9));
  assert.equal(moved.step, 'brightness', 'another effect means the offset no longer applies');
  assert.ok(moved.message);
  assert.equal(run({ type: 'skip' }).step, 'brightness', 'only the speed step can be skipped');
  assert.equal(run(hit(), { type: 'skip' }).step, 'max');
  return `${cases.length + 3} cases`;
});

await check('wizard: refused evidence goes back to step 1 with the reason, and is forgotten', () => {
  const ready = run(hit(), maxRead(4), { type: 'skip' });
  const error = rejection(() => createMockKeyboard().handle('calibrationSave', { ...ready.evidence, after: dark }));
  const state = App.wizardReduce(ready, { type: 'saveFailed', code: error.code, message: error.message });
  assert.equal(error.code, 'calibration_inconclusive');
  assert.deepEqual(state, { ...App.wizardInitial(), message: error.message });
  const again = [hit(), maxRead(4), { type: 'skip' }].reduce(App.wizardReduce, state);
  assert.deepEqual([again.step, again.message, again.evidence], ['save', null, ready.evidence]);
  return '1 refusal, 1 second try';
});

/* ---------- Small decisions ---------- */

await check('backups: the original apart, then the newest 20, then all the rest; none is lost and none is there twice', () => {
  let population = 0;
  for (const total of [0, 1, 2, 20, 21, 22, 50, 130]) {
    const backups = range(1, total).map((id) => ({ id }));
    for (const id of [null, 1, 2, 20, 21, total, 'elsewhere']) {
      for (const state of ['none', 'saved', 'missing', 'damaged']) {
        const { original, shown, older } = App.splitBackups({ backups, original: { state, id } });
        const pinned = state === 'saved' ? backups.find((b) => b.id === id) || null : null;
        assert.equal(original, pinned);
        const others = backups.filter((b) => b !== pinned);
        assert.deepEqual([...shown, ...older], others);
        assert.equal(shown.length, Math.min(others.length, 20));
        population += 1;
      }
    }
  }
  return `${population} lists`;
});

await check('busy: recognised, rolls a write back with its message, never replaces the page', () => {
  const keyboard = calibrated();
  let queue = App.queueReduce(App.createQueue(keyboard.handle('readState')), intent('speed', 1));
  const before = queue.confirmed;
  keyboard.setBusy(true);
  const error = rejection(() => keyboard.handle('setLighting', queue.inflight));
  assert.ok(App.isBusy(error));
  for (const other of [undefined, { code: 'usb_error' }, { message: 'busy' }]) assert.equal(App.isBusy(other), false);
  queue = App.queueReduce(queue, { ...error, type: 'failed' });
  assert.deepEqual([App.queueView(queue), queue.error.field, queue.error.message], [before, 'speed', error.message]);

  // Every place that stores an error for the page asks first whether it is only a busy keyboard.
  const lines = read('app.js').split('\n').map((line) => line.trim());
  const stores = lines.map((line, i) => [line, lines.slice(Math.max(i - 4, 0), i + 1).join(' ')])
    .filter(([line]) => /(statusError|readError|backupsError) = .*error\.message/.test(line));
  assert.equal(stores.length, 5, 'control: the scan finds them all');
  for (const [line, context] of stores) assert.match(context, /noteBusy\(error\)/, line);
  return `${stores.length} error sites`;
});

/* ---------- Error codes ---------- */


// Every code that can reach the page: the driver's, and those the app's native side adds.
function realCodes() {
  const error = read(`${SOURCES}Hi75Core/Hi75Error.swift`);
  const body = error.slice(error.indexOf('var code: String'), error.indexOf('extension Hi75Error {'));
  const driver = [...body.matchAll(/case \.\w+: return "([a-z_]+)"/g)].map((m) => m[1]);
  const cases = error.slice(0, error.indexOf('public var exitCode')).match(/^    case \w+/gm);
  assert.equal(driver.length, cases.length, 'control: one code per case of Hi75Error');
  assert.ok(driver.includes('busy') && driver.includes('write_verification_failed'), 'control: known driver codes');

  const folder = `${SOURCES}Hi75AppSupport/`;
  const support = readdirSync(file(folder)).filter((name) => name.endsWith('.swift')).map((name) => read(folder + name)).join('\n');
  const native = [...support.matchAll(/(?:\bcode: |\.code \?\? )"(\w+)"/g)].map((m) => m[1]);
  for (const known of ['untrusted_sender', 'read_only', 'closing', 'unknown']) assert.ok(native.includes(known), `control: ${known}`);
  return { all: new Set([...driver, ...native]), driver, native };
}

await check('error codes: every one the page branches on is one the native side can send', () => {
  const { all, driver, native } = realCodes();
  const app = withoutComments(read('app.js'));

  // Every line that touches a code must have one of these shapes, or its literals would go unseen.
  const list = /^const [A-Z_]*CODES = \[(.*)\];$/;
  const compared = /\.code\)? *[!=]==? *('[^']*')/g;
  const passedOn = /\bcode: (?:event|error)\.code\b/g;
  const listed = /\b[A-Z_]*CODES\.includes\(error\.code\)/g;
  const literals = [];
  for (const line of app.split('\n').map((l) => l.trim()).filter((l) => /\bcode\b|CODES\b/.test(l))) {
    const found = list.test(line) ? quoted(line.match(list)[1]) : [...line.matchAll(compared)].flatMap((m) => quoted(m[1]));
    literals.push(...found);
    const rest = line.replace(list, '').replace(compared, '').replace(passedOn, '').replace(listed, '');
    assert.doesNotMatch(rest, /\bcode\b|CODES\b/, `a use of an error code this check cannot read: ${line}`);
  }
  for (const known of ['busy', 'calibration_inconclusive', 'device_not_found', 'usb_error']) {
    assert.ok(literals.includes(known), `control: the scan of app.js finds ${known}`);
  }
  for (const code of literals) assert.ok(all.has(code), `app.js branches on '${code}', which is never sent`);
  return `${literals.length} literals against ${driver.length} driver and ${native.length} app codes`;
});

await check('error codes: every one the mock can throw is one the native side can send', () => {
  const { all } = realCodes();
  const bridge = withoutComments(read('bridge.js'));
  const calls = [...bridge.matchAll(/\bbridgeError\(([^,]*),/g)].map((m) => m[1]);
  // `code, message` is the definition; the other passes on what the native side sent.
  const dynamic = ['code', "String(value.code || 'unknown')"];
  const codes = calls.filter((c) => !dynamic.includes(c)).map((c) => {
    assert.match(c, /^'[a-z_]+'$/, `not a literal code: ${c}`);
    return c.slice(1, -1);
  });
  for (const name of dynamic.slice(1)) assert.ok(calls.includes(name), `control: ${name}`);
  for (const known of ['busy', 'backup_not_found', 'device_not_found', 'usb_error', 'write_verification_failed']) {
    assert.ok(codes.includes(known), `control: the scan of bridge.js finds ${known}`);
  }
  for (const code of [...codes, 'unknown']) assert.ok(all.has(code), `bridge.js throws '${code}', which is never sent`);

  // No error is made any other way.
  const throws = [...bridge.matchAll(/\bthrow (\w+)/g)].map((m) => m[1]);
  assert.deepEqual([...new Set(throws)].sort(), ['bridgeError', 'inconclusive', 'invalidParams', 'parseRejection']);
  assert.equal(bridge.match(/\{ code\b/g).length, 1, 'only bridgeError builds an error');

  // And in the situations that involve the cable or a backup, the mock says what the driver says.
  const tryOn = (prepare, method, params) => {
    const keyboard = calibrated();
    prepare(keyboard);
    const error = rejection(() => keyboard.handle(method, params));
    return [error.code, keyboard.handle('status').connection, App.mayHaveLostCable(error)];
  };
  const patch = { effectId: 8, color: 1 };
  assert.deepEqual(tryOn((k) => k.setConnected(false), 'setLighting', patch), ['device_not_found', 'none', true]);
  assert.deepEqual(tryOn((k) => k.cutCableDuring('read'), 'setLighting', patch), ['usb_error', 'none', true]);
  assert.deepEqual(tryOn((k) => k.cutCableDuring('write'), 'setLighting', patch), ['write_verification_failed', 'none', true]);
  assert.deepEqual(tryOn((k) => k.setBusy(false), 'restoreBackup', { id: 'x' }), ['backup_not_found', 'wired', false]);
  return `${codes.length} literals, ${throws.length} throws`;
});

/* ---------- Page wiring ---------- */

await check('page: every looked-up id and CSS variable exists, no browser dialogs', () => {
  const [html, css, app, bridge] = ['index.html', 'style.css', 'app.js', 'bridge.js'].map(read);
  const scripts = app + bridge + ['i18n.js', 'strings.js', 'effects.js', 'setup.js', 'icons.js', 'icon.js'].map(read).join('');
  const ids = [...app.matchAll(/\$\('([\w-]+)'\)/g)].map((m) => m[1]);
  assert.ok(ids.includes('mock-bar'), 'control: the id scan finds a known id');
  for (const id of new Set(ids)) assert.ok(html.includes(`id="${id}"`) || app.includes(`button('${id}'`), `#${id} is not defined`);

  const defined = new Set([...(css + app).matchAll(/(--[\w-]+)'?:/g)].map((m) => m[1]));
  const used = new Set([...css.matchAll(/var\((--[\w-]+)/g)].map((m) => m[1]));
  assert.ok(used.has('--paper'), 'control: the variable scan finds a known variable');
  for (const name of used) assert.ok(defined.has(name), `${name} is used but not defined`);

  const dialogs = /(?<![\w.])(?:window\.)?(?:alert|confirm|prompt)\(/;
  assert.match('confirm("x")', dialogs);
  assert.doesNotMatch(scripts, dialogs);

  return `${new Set(ids).size} ids, ${used.size} variables`;
});

/* ---------- No network, one font ---------- */

// Every file the app serves, as [name in the repository, text]; the font files themselves have none.
const ROOT = file('../');
const served = () => {
  const pages = [['hi75c-app-ui/', 'check.mjs'], ['hi75c-pro/', 'check-data.mjs']]
    .flatMap(([folder, left]) => shippedFiles(ROOT + folder, left).map((name) => folder + name));
  const fonts = readdirSync(ROOT + FONTS).filter((name) => /\.(css|woff2)$/.test(name)).map((name) => FONTS + name);
  return [...pages, ...fonts].map((name) => [name, name.endsWith('.woff2') ? '' : readFileSync(ROOT + name, 'utf8')]);
};

await check('no network: nothing that a page loads, and no address in it, is outside the app', () => {
  // The lines the pages had before the font came with them, and one of each other kind: the control.
  const before = [
    '<link rel="preconnect" href="https://fonts.googleapis.com">',
    '<link rel="stylesheet" media="print" onload="this.media=\'all\'" href="https://fonts.googleapis.com/css2?family=Be+Vietnam+Pro:wght@400;500;600&display=swap">',
  ].join('\n');
  assert.equal(loads('index.html', before).filter(([, address]) => outside(address)).length, 2, 'control');
  assert.equal(addresses(before).length, 2, 'control');
  for (const [name, text] of [
    ['a.css', '@import "//a.example/b.css";'], ['a.css', 'src: url(https://a.example/b.woff2)'], ['a.css', "@import url('http://a.example/b.css');"],
    ['a.html', '<img src=//a.example/b.png>'], ['a.html', "<script defer src='https://a.example/b.js'></script>"],
  ]) assert.ok(loads(name, text).some(([, address]) => outside(address)), `control: ${text}`);
  for (const text of ['fetch(url)', 'window.fetch(url)', 'new XMLHttpRequest()', 'new WebSocket(url)', 'new EventSource(url)', 'navigator.sendBeacon(url)', "import('./a.js')", 'new Image()']) {
    assert.equal(loads('a.js', text).length, 1, `control: ${text}`);
  }
  assert.deepEqual(addresses("a = '//cdn.example/x'; b = `wss://${host}`; c = 1; // a comment"), ['//cdn.example/x', 'wss://${host}'], 'control');

  const files = served();
  assert.deepEqual(files.filter(([name]) => !/\.(html|css|js|woff2)$/.test(name)), [], 'a kind of file that this scan does not know');
  const asked = files.flatMap(([name, text]) => loads(name, text).map(([how, address]) => ({ name, how, address })));
  assert.deepEqual(asked.filter(({ how, address }) => how === 'call' || outside(address) || / (style|on\w+)$/.test(how)), []);
  for (const { name, address } of asked) assert.ok(existsSync(fileURLToPath(new URL(address, new URL(`../${name}`, import.meta.url)))), `${name}: there is no ${address}`);

  // Addresses that nothing is loaded from. The first is a name; the others are links to click.
  const NAMES_ONLY = ['http://www.w3.org/2000/svg'];
  const LINKS_TO_CLICK = [
    'https://manuals.plus/aula/leobog-hi75c-pro-keyboard-manual',
    'https://manuals.plus/m/450536bfcec5dd7d87cc644509ca63d9a58b13c58fffedd41e36a9edc87cd4d3',
    'https://manuals.plus/asin/B0F9PBGWFP',
  ];
  const written = new Set(files.flatMap(([, text]) => addresses(text)));
  assert.deepEqual([...written].sort(), [...NAMES_ONLY, ...LINKS_TO_CLICK].sort());
  return `${files.length} files, ${asked.length} loads, ${LINKS_TO_CLICK.length} links to click`;
});

await check('no network: both pages and the app allow their own files and nothing else', () => {
  const own = (frames) => `default-src 'none'; script-src 'self'; style-src 'self'; font-src 'self'; ${frames}base-uri 'none'; form-action 'none'`;
  const policyOf = (name) => (readFileSync(ROOT + name, 'utf8').match(/<meta http-equiv="Content-Security-Policy" content="([^"]*)">/) || assert.fail(name))[1];
  assert.equal(policyOf('hi75c-app-ui/index.html'), own("frame-src 'self'; "));
  assert.equal(policyOf('hi75c-pro/index.html'), own(''));
  // It counts only for what comes after it.
  for (const name of ['hi75c-app-ui/index.html', 'hi75c-pro/index.html']) assert.doesNotMatch(readFileSync(ROOT + name, 'utf8').split('<meta http-equiv')[0], /<(link|script|style)/, name);
  const [, list] = read(`${SOURCES}Hi75AppSupport/ResourceStore.swift`).match(/contentSecurityPolicy = \[([^\]]*)\]/) || assert.fail('the policy of the app is not found');
  const parts = [...list.matchAll(/"([^"]*)"/g)].map((m) => m[1].replace('\\(AppOrigin.scheme):', "'self'"));
  assert.deepEqual(parts, ["default-src 'none'", ...['script', 'style', 'font', 'frame'].map((kind) => `${kind}-src 'self'`), ...['connect-src', 'object-src', 'base-uri', 'form-action'].map((kind) => `${kind} 'none'`)]);
});

await check('font: one, with its three weights; every file is there and every file is used', () => {
  const css = readFileSync(`${ROOT}${FONTS}fonts.css`, 'utf8');
  const named = [...css.matchAll(/url\("([^"]+)"\)/g)].map((m) => m[1]).sort();
  assert.deepEqual(readdirSync(ROOT + FONTS).filter((name) => !name.startsWith('.')).sort(), ['OFL.txt', 'fonts.css', ...named].sort());
  assert.deepEqual([...new Set([...css.matchAll(/font-family: ([^;]+);/g)].map((m) => m[1]))], ['"Be Vietnam Pro"']);
  assert.equal([...css.matchAll(/font-display: swap;/g)].length, named.length);
  const bundled = new Set([...css.matchAll(/font-weight: (\d+);/g)].map((m) => m[1]));
  for (const name of ['hi75c-app-ui/style.css', 'hi75c-pro/style.css']) {
    const style = readFileSync(ROOT + name, 'utf8');
    const weights = new Set([...style.matchAll(/font(?:-weight)?:\s*(\d00)\b/g)].map((m) => m[1]));
    assert.deepEqual([...weights].sort(), [...bundled].sort(), `${name}: the weights in use`);
    assert.match(style, /--font-body: "Be Vietnam Pro", system-ui, sans-serif;\n  --font-display: var\(--font-body\);\n  --font-legend: var\(--font-body\);/);
  }
  return `${named.length} files, weights ${[...bundled].join(' ')}`;
});

await check('font: it has every character of every text, but for a short list', () => {
  // Left to the font of the system: signs of keys, and marks between words.
  const SYSTEM = [...'⌘⌥←→'];
  const ranges = fontRanges(readFileSync(`${ROOT}${FONTS}fonts.css`, 'utf8'));
  const weights = [...new Set(ranges.map(([weight]) => weight))];
  const isIn = (weight, char) => ranges.some(([w, from, to]) => w === weight && char.codePointAt(0) >= from && char.codePointAt(0) <= to);
  const missing = (text) => [...new Set(text)].filter((char) => char !== '\n' && !weights.every((weight) => isIn(weight, char)));
  assert.deepEqual(missing('Ghi đè “phím” ế ộ ữ · … – — ’ ₫'), [], 'control');
  assert.deepEqual(missing('Łódź ✓ 你'), ['Ł', 'ź', '✓', '你'], 'control');

  // More than is shown: whole files, so that a text is read wherever it is written.
  const swift = readdirSync(file(SOURCES), { recursive: true }).filter((name) => name.endsWith('.swift')).map((name) => [name, read(SOURCES + name).replace(/^ *\/\/.*$/gm, '')]);
  const files = [...served().filter(([name]) => /\.(js|html)$/.test(name)), ...swift];
  assert.ok(swift.some(([, text]) => text.includes('LocalizedText(')) && files.some(([, text]) => text.includes('Hiệu ứng')), 'control: the texts are among them');
  const found = files.flatMap(([name, text]) => missing(text).map((char) => [name, char]));
  assert.deepEqual(found.filter(([, char]) => !SYSTEM.includes(char)).map(([name, char]) => `${name}: ${char} U+${char.codePointAt(0).toString(16).toUpperCase()}`), []);
  assert.deepEqual(SYSTEM.filter((char) => !found.some(([, other]) => other === char)), [], 'on the list for nothing');
  return `${files.length} files, ${new Set(files.map(([, text]) => text).join('')).size} characters, ${SYSTEM.length} left to the system`;
});

/* ---------- The page itself, on a small stand-in for the DOM ---------- */

// What the page throws while drawing after a reply surfaces here, not in the check that opened it.
const pageErrors = [];
process.on('unhandledRejection', (error) => pageErrors.push(error));

// Texts that are the same in both languages: names, legends of keys, numbers with their units.
const NAMES = ['LEOBOG', 'Hi75C Pro', 'English', 'Bluetooth', '2.4G', 'Windows', 'Android', 'Mac', 'iOS', 'Tiếng Việt', ...FX.LAYOUT.keys.map((k) => k.label)];
const isAlike = (text) => NAMES.includes(text.trim()) || /^(#[0-9A-F]{6}|[0-9A-F]{2}( [0-9A-F]{2})*|x|Byte \d+)$/.test(text);

// Every page of every check below is looked at in both languages whenever it has settled.
const walk = createWalk(isAlike);

/* Loads index.html as the browser would, against a mock keyboard. Its scripts run in the order it
   names them, all but bridge.js, whose place `keyboard` takes. ours: texts the user wrote. */
async function openPage(keyboard, { language = 'vi', ours = [], mock = null, isWalked = true, search = '', hold = () => null } = {}) {
  // A reply is a copy, like a trip through JSON would make it. Timers run only when poll() says so.
  if (isWalked) walking.pages += 1;
  let timers = []; // those that wait: { id, run, ms, at }
  let now = 0;
  const made = { timers: 0, calls: [] }; // since the page was opened
  let isLooking = false;
  const call = async (method, params) => {
    if (isLooking) return {};
    made.calls.push(method);
    const isFree = hold(method); // a promise: the answer has to wait for it
    if (isFree) await isFree;
    return JSON.parse(JSON.stringify(keyboard.handle(method, params)));
  };
  const setTimer = (run, ms) => {
    made.timers += 1;
    timers.push({ id: made.timers, run, ms, at: now + ms });
    return made.timers;
  };
  const { $, root, window, document } = loadPage(file('./'), {
    language,
    search,
    without: ['bridge.js'],
    window: { HI75Bridge: { mock, call } },
    globals: { setTimeout: setTimer, clearTimeout: (id) => { timers = timers.filter((t) => t.id !== id); } },
  });
  document.baseURI = 'app://page/';
  document.head = new FakeElement('head');
  const shown = () => root.getAttribute('lang');
  const look = () => {
    if (!isWalked || !walking.isOn) return;
    isLooking = true; // looking is no choice of the user, so the keyboard does not hear of it
    walk.look(root, (l) => $(`lang-${l}`).click(), shown(), ours);
    isLooking = false;
  };
  const settle = async () => {
    await new Promise((resolve) => { setTimeout(resolve, 5); });
    if (pageErrors.length > 0) throw pageErrors.splice(0)[0];
    look();
  };
  // Lets `ms` of the simulated clock go by, with every timer that ends meanwhile, one after the other.
  async function pass(ms) {
    const end = now + ms;
    for (;;) {
      const [next] = timers.filter((t) => t.at <= end).sort((a, b) => a.at - b.at);
      if (!next) break;
      now = next.at;
      timers = timers.filter((t) => t !== next);
      next.run();
      await settle();
    }
    now = end;
  }
  await settle();
  return {
    $,
    made,
    window,
    document,
    look,
    shown,
    texts: () => textsOf(root),
    click: async (id) => { $(id).click(); await settle(); },
    // Lets the 2 s between two status polls pass; other timers with their own number of ms.
    poll: async (ms = 2000) => {
      const due = timers.filter((t) => t.ms === ms);
      // A wizard that was just left has its last timer running beside that of the next one.
      assert.ok(due.length === 1 || (ms !== 2000 && due.length === 2), 'control: the page waits for its next poll');
      timers = timers.filter((t) => t.ms !== ms);
      for (const { run } of due) run();
      await settle();
    },
    pass,
    waiting: () => timers.length,
    // As the browser does when the window is covered or minimized, and as the app does when nobody is at the Mac.
    setHidden: async (isHidden) => { document.hidden = isHidden; document.dispatch('visibilitychange'); await settle(); },
    /* What goes on in `ms` of the simulated clock, after `begin`: changes of the page, timers started,
       calls by name. */
    count: async (ms, begin = () => {}) => {
      const { timers: timersBefore, calls: { length: callsBefore } } = made;
      root.mutations = [];
      await begin();
      await pass(ms);
      const { mutations } = root;
      root.mutations = null;
      const calls = {};
      for (const method of made.calls.slice(callsBefore)) calls[method] = (calls[method] || 0) + 1;
      return { mutations, timers: made.timers - timersBefore, calls };
    },
    unplug: async () => { window.hi75Event({ type: 'connection', connection: 'none' }); await settle(); },
  };
}

// The backups are a section of the keyboard tab, and folded. The lab is a tab that is hidden at first.
async function toBackups(page) {
  await page.click('tab-keyboard');
  if (page.$('backups-toggle').getAttribute('aria-expanded') !== 'true') await page.click('backups-toggle');
}
async function toLab(page) {
  if (page.$('tab-lab').hidden) {
    await page.click('tab-keyboard');
    await page.click('lab-toggle');
  }
  await page.click('tab-lab');
}
const goTo = { backups: toBackups, lab: toLab };
const toPlace = (page, place) => (goTo[place] ? goTo[place](page) : page.click(`tab-${place}`));

await check('page: a cable lost during a write or a restore is said, whichever code comes back', async () => {
  const notice = /Dây vừa rút trong lúc đang lưu/;
  const pull = {
    device_not_found: (keyboard) => keyboard.setConnected(false),
    usb_error: (keyboard) => keyboard.cutCableDuring('read'),
    write_verification_failed: (keyboard) => keyboard.cutCableDuring('write'),
  };
  for (const [code, cut] of Object.entries(pull)) {
    const keyboard = calibrated();
    const page = await openPage(keyboard);
    assert.match(page.$('panel-light').textContent, /Độ sáng/, 'control: the lighting controls are on screen');
    cut(keyboard);
    await page.click('color-1');
    assert.match(page.$('panel-light').textContent, notice, `${code} on a write`);

    const second = calibrated();
    const [{ id }] = listed(second);
    const other = await openPage(second);
    await toBackups(other);
    await other.click(`restore-${id}`);
    cut(second);
    await other.click('restore-confirm');
    assert.match(other.$('backups-view').textContent, notice, `${code} on a restore`);
  }

  // The same code with the cable still in, and a cable pulled while nothing is being saved.
  const failing = calibrated();
  failing.setFailVerification(true);
  const page = await openPage(failing);
  await page.click('color-1');
  assert.match(page.$('panel-light').textContent, /Chưa lưu\./, 'control: the write did fail');
  assert.doesNotMatch(page.$('panel-light').textContent, notice);
  failing.setConnected(false);
  await page.unplug();
  assert.match(page.$('panel-light').textContent, /Cắm dây USB-C/);
  assert.doesNotMatch(page.$('panel-light').textContent, notice, 'pulled later, not while saving');
  const idle = calibrated();
  idle.setConnected(false);
  const unplugged = await openPage(idle);
  assert.match(unplugged.$('panel-light').textContent, /Cắm dây USB-C/);
  assert.doesNotMatch(unplugged.$('panel-light').textContent, notice);
  return `${Object.keys(pull).length} codes, 2 ways to write, 2 times silent`;
});

await check('page: a self-test state is listed in its place, dimmed, and never with a restore button', async () => {
  const keyboard = calibrated();
  const page = await openPage(keyboard);
  await toBackups(page);
  const backups = listed(keyboard);
  const rows = [...page.$('backup-list').children, ...page.$('backup-original-row').children]; // the original is the oldest here
  assert.equal(rows.length, backups.length);
  rows.forEach((row, i) => {
    const { id, reason, selfTestState } = backups[i];
    const controls = row.all().filter((el) => el.tag === 'button' || el.listeners.click).map((el) => el.id);
    assert.deepEqual(controls, selfTestState ? [] : [`restore-${id}`], reason.vi);
    assert.ok(row.textContent.includes(reason.vi), reason.vi);
    assert.equal(row.className.includes('is-self-test'), selfTestState, reason.vi);
  });
  const flagged = backups.filter((b) => b.selfTestState).length;
  assert.deepEqual([flagged, backups.length - flagged], [1, 2], 'control: rows of both kinds');
  assert.match(read('style.css'), /\.backup\.is-self-test \{ color: var\(--ink-soft\); \}/);
  return `${rows.length} rows, ${flagged} without a button`;
});

const HINT = 'Bấm Fn + E để về Mac';
// What the header says about the mode: badge, instruction, and the classes that colour the badge.
const modeOn = (page) => [page.$('os-mode').textContent, page.$('os-mode-hint').textContent, [...page.$('os-mode').classes].join()];
const NO_MODE = ['', '', ''];

await check('page: the OS mode has a badge of its own for every number, and only Mac needs no instruction', async () => {
  const { modes } = osModes();
  const texts = { windows: 'Chế độ Windows', android: 'Chế độ Android', mac: 'Chế độ Mac', ios: 'Chế độ iOS' };
  assert.deepEqual(Object.keys(texts).sort(), Object.keys(modes).sort(), 'every mode of the firmware has its text here');
  const nameOf = Object.fromEntries(Object.entries(modes).map(([name, id]) => [id, name]));
  for (const id of range(0, 255)) {
    const page = await openPage(calibrated(undefined, id));
    const expected = id === modes.mac ? [texts.mac, '', 'is-mac'] : [texts[nameOf[id]] || `Chế độ số ${id}`, HINT, 'is-not-mac'];
    assert.deepEqual(modeOn(page), expected, `mode ${id}`);
  }
  const html = read('index.html');
  for (const id of ['connection', 'battery', 'os-mode', 'os-mode-hint']) {
    assert.match(html, new RegExp(`<p class="[\\w -]+" id="${id}" role="status"></p>`), `${id} is announced`);
  }
  return `256 numbers, ${Object.keys(modes).length} with a name`;
});

await check('page: a poll brings a new OS mode, on every tab and in the wizard', async () => {
  const { modes } = osModes();
  const open = {
    light: async (keyboard) => openPage(keyboard),
    keyboard: async (keyboard) => { const page = await openPage(keyboard); await page.click('tab-keyboard'); return page; },
    shortcuts: async (keyboard) => { const page = await openPage(keyboard); await page.click('tab-shortcuts'); return page; },
    backups: async (keyboard) => { const page = await openPage(keyboard); await toBackups(page); return page; },
    lab: async (keyboard) => { const page = await openPage(keyboard); await toLab(page); return page; },
  };
  const tabs = [...read('index.html').matchAll(/ id="tab-(\w+)"/g)].map((m) => m[1]);
  assert.deepEqual(Object.keys(open).filter((place) => place !== 'backups'), tabs, 'every tab is covered, and the section');
  const plain = createMockKeyboard(); // not measured yet
  open.wizard = async () => {
    const page = await openPage(plain);
    assert.match(page.$('panel-light').textContent, /Đo bàn phím một lần/, 'control: the wizard is open');
    return page;
  };
  for (const [place, start] of Object.entries(open)) {
    const keyboard = place === 'wizard' ? plain : calibrated();
    const page = await start(keyboard);
    assert.deepEqual(modeOn(page), ['Chế độ Mac', '', 'is-mac'], place);
    keyboard.setOsMode(modes.windows);
    await page.poll();
    assert.deepEqual(modeOn(page), ['Chế độ Windows', HINT, 'is-not-mac'], place);
    keyboard.setOsMode(modes.mac);
    await page.poll();
    assert.deepEqual(modeOn(page), ['Chế độ Mac', '', 'is-mac'], `${place}, back`);
  }
  return `${Object.keys(open).length} places, 2 changes each`;
});

await check('page: no OS mode is shown when it was not read, and none is left over', async () => {
  // Each starts from a badge that needs its instruction, so that anything left over would show.
  const lose = {
    'unplugged, seen by a poll': (keyboard, page) => { keyboard.setConnected(false); return page.poll(); },
    'unplugged, reported by an event': (keyboard, page) => { keyboard.setConnected(false); return page.unplug(); },
    'another keyboard': (keyboard, page) => { keyboard.setModel('B7'); return page.poll(); },
    'config not readable': (keyboard, page) => { keyboard.unreadable = true; return page.poll(); },
    'busy': (keyboard, page) => { keyboard.setBusy(true); return page.poll(); },
    'status fails': (keyboard, page) => { keyboard.failing = true; return page.poll(); },
  };
  for (const [name, act] of Object.entries(lose)) {
    const inner = calibrated(undefined, 0);
    const keyboard = {
      ...inner,
      handle(method, params) {
        if (keyboard.failing) throw { code: 'usb_error', message: 'x' };
        const reply = inner.handle(method, params);
        // The number is there whatever else the reply says, so the page has to look at the rest too.
        return method === 'status' ? { ...reply, osMode: keyboard.unreadable ? null : 0 } : reply;
      },
    };
    const page = await openPage(keyboard);
    assert.deepEqual(modeOn(page), ['Chế độ Windows', HINT, 'is-not-mac'], `control: ${name}`);
    await act(keyboard, page);
    assert.deepEqual(modeOn(page), NO_MODE, name);
  }
  const css = read('style.css');
  // The icon of a badge goes with its text, so an empty one draws nothing.
  assert.match(css, /\.badges > :empty \{ position: absolute; \}/);
  assert.doesNotMatch(css, /\.pill[^{]*::before/, 'an empty badge draws no dot');
  return `${Object.keys(lose).length} ways`;
});

await check('page: the restore dialog says that the OS mode stays, and names it when it is known', async () => {
  const { modes } = osModes();
  const named = { windows: 'Windows', android: 'Android', mac: 'Mac', ios: 'iOS' };
  const nameOf = Object.fromEntries(Object.entries(modes).map(([name, id]) => [id, named[name]]));
  assert.deepEqual(range(0, 3).map((id) => typeof nameOf[id]), Array(4).fill('string'), 'control: 0 to 3 have names');
  const saying = (name) => `Riêng chế độ hệ điều hành giữ nguyên (đang là ${name}).`;
  const unnamed = 'Riêng chế độ hệ điều hành giữ nguyên.';
  const open = async (keyboard) => {
    const page = await openPage(keyboard);
    await toBackups(page);
    await page.click(`restore-${listed(keyboard)[0].id}`);
    assert.equal(page.$('restore-dialog').open, true, 'control: the dialog is open');
    return page;
  };
  const said = (page) => page.$('restore-os-mode').textContent;

  for (const id of [...range(0, 3), 4, 9, 255]) {
    const keyboard = calibrated(undefined, id);
    const page = await open(keyboard);
    assert.equal(said(page), saying(nameOf[id] || `số ${id}`), `mode ${id}`);
    // Changed on the keyboard while the dialog is open: said, and kept by the restore.
    const other = id === modes.mac ? modes.windows : modes.mac;
    keyboard.setOsMode(other);
    await page.poll();
    assert.equal(said(page), saying(nameOf[other]), `mode ${id}, then ${other}`);
    await page.click('restore-confirm');
    assert.equal(page.$('restore-dialog').open, false, 'control: restored');
    assert.equal(keyboard.bytes()[osModes().offset], other);
  }

  const inner = calibrated();
  const unreadable = {
    ...inner,
    handle: (method, params) => {
      const reply = inner.handle(method, params);
      return method === 'status' ? { ...reply, osMode: null } : reply;
    },
  };
  assert.equal(said(await open(unreadable)), unnamed);

  const html = read('index.html');
  const dialog = html.slice(html.indexOf('<dialog'), html.indexOf('</dialog>'));
  assert.match(dialog, /<p id="restore-os-mode"><\/p>/, 'inside the dialog');
  assert.match(T.TABLE['restore.ownColours'].vi, /^Màu bạn đã đặt trong các ô màu cũng giữ nguyên\./);
  assert.match(T.TABLE['restore.ownColours'].en, /^Colors you have set in the color slots stay too\./);
  assert.match(dialog, /<p id="restore-own-colours" data-i18n="restore\.ownColours"><\/p>/, 'a backup does not bring colours back');
  assert.match(dialog, /aria-describedby="restore-text restore-os-mode restore-own-colours"/, 'and read out with it');
  return '7 numbers, 1 unreadable';
});

const adjusters = [
  ...range(0, 4).map((i) => `brightness-${i}`), ...range(0, 4).map((i) => `speed-${i}`), ...range(0, 7).map((i) => `color-${i}`),
];

await check('page: on a number that is no effect it says why the light is off, and any effect turns it back on', async () => {
  const cycle = fnCycle();
  const missing = range(0, 20).filter((id) => !cycle.includes(id));
  for (const id of missing) {
    const page = await openPage(calibrated(id));
    assert.equal(page.$('effect-title').textContent, `Kiểu đèn số ${id}`);
    assert.equal(page.$('no-slot').hidden, false);
    assert.equal(page.$('no-slot').textContent, `Bàn phím đang ở kiểu số ${id}, kiểu mà dòng máy này không có nên đèn tắt. Chọn một hiệu ứng để bật lại.`);
    for (const control of adjusters) assert.equal(page.$(control).disabled, true, `${id}: ${control}`);
    assert.equal(page.$('preview').attributes['aria-label'], 'Hình bàn phím, đèn tắt');
    for (const field of App.SLOT_FIELDS) assert.equal(page.$(`value-${field}`).textContent, '', field);
    // One tile per effect, none chosen.
    const tiles = page.$('effectId').children;
    assert.deepEqual(tiles.map((t) => t.id), cycle.map((e) => `effectId-${e}`));
    assert.ok(tiles.every((t) => !t.disabled && t.attributes['aria-checked'] === 'false'));
  }
  for (const id of cycle.filter((e) => e !== FX.OFF_EFFECT)) {
    const keyboard = calibrated(14);
    const page = await openPage(keyboard);
    await page.click(`effectId-${id}`);
    assert.equal(keyboard.bytes()[FX.EFFECT_OFFSET], id);
    assert.equal(page.$('no-slot').hidden, true, `${id}`);
    for (const control of adjusters) assert.equal(page.$(control).disabled, false, `${id}: ${control}`);
  }
  return `${missing.length} numbers, ${adjusters.length} controls, ${cycle.length - 1} ways out`;
});

await check('page: every slot is read, those without a tile are skipped without an error', async () => {
  const keyboard = calibrated();
  const { slots } = keyboard.handle('readState');
  assert.deepEqual(slots.map((s) => s.effect), range(1, 18), 'control: the reading has slots 9 and 14');
  const withoutTile = slots.filter((s) => !FX.effectById(s.effect)).map((s) => s.effect);
  assert.deepEqual(withoutTile, [9, 14]);
  const page = await openPage(keyboard);
  assert.equal(page.$('effect-title').textContent, 'Sao lấp lánh');
  await page.click('effectId-18');
  assert.equal(page.$('effect-title').textContent, 'Chế độ game');
  assert.equal(page.$('save-state').textContent, 'Đã lưu vào bàn phím');
  return `${slots.length} slots, ${withoutTile.length} without a tile`;
});

await check('page: a control the effect does not use is hidden and the reason said; the others stay', async () => {
  const visible = (page, field) => page.$('panel-light').all().some((el) => el.id === field);
  let hidden = 0;
  for (const id of fnCycle()) {
    const page = await openPage(calibrated(id));
    const { takesColor, takesSpeed } = FX.effectById(id);
    const isOff = id === FX.OFF_EFFECT; // everything is disabled there, and says so already
    const expected = { brightness: true, color: isOff || takesColor, speed: isOff || takesSpeed };
    for (const [field, isShown] of Object.entries(expected)) assert.equal(visible(page, field), isShown, `${id}: ${field}`);
    const line = page.$('unused-controls'); // of this moment: the next click may build a new one
    const isComplete = expected.color && expected.speed;
    assert.equal(line.hidden, isComplete, `${id}`);
    if (!isComplete) {
      hidden += 1;
      assert.match(line.textContent, /theo bảng của hãng/);
      assert.equal(/không chọn màu/.test(line.textContent), !expected.color);
      assert.equal(/không có tốc độ/.test(line.textContent), !expected.speed);
      await page.click('effectId-2');
      assert.deepEqual([visible(page, 'color'), visible(page, 'speed'), page.$('unused-controls').hidden], [true, true, true], 'back on another effect');
    }
  }
  assert.equal(hidden, 5);
  return `17 effects, ${hidden} with a hidden control`;
});

// What the colour row shows.
const editorOn = (page) => {
  const seen = (id) => page.$('panel-light').all().some((el) => el.id === id);
  return { editor: seen('colour-editor'), input: seen('colour-input'), reset: seen('colour-reset'), hint: seen('colour-hint') };
};
const markedOn = (page) => page.$('color').children.filter((b) => b.classes.has('is-changed')).map((b) => b.id);
const ledOf = (page, slot) => page.$(`color-${slot}`).children[0].vars['--led'];
const drag = (page, value) => { // as WebKit does it: both events, again and again
  const input = page.$('colour-input');
  input.value = value;
  for (const type of ['input', 'change']) if (input.listeners[type]) input.listeners[type]();
};
// Counts the calls that reach the keyboard, apart from the reads of a poll.
const counting = (keyboard) => {
  const calls = [];
  return { ...keyboard, calls, handle: (method, params) => { if (!['status', 'readState'].includes(method)) calls.push([method, JSON.parse(JSON.stringify(params || {}))]); return keyboard.handle(method, params); } };
};

await check('page: the colour editor is there for effects with colours of their own, and asks for a slot on multicolour', async () => {
  let shown = 0;
  for (const id of fnCycle()) {
    const keyboard = calibrated(id);
    const page = await openPage(keyboard);
    const nothing = { editor: false, input: false, reset: false, hint: false };
    if (!FX.hasOwnColours(id)) {
      assert.deepEqual(editorOn(page), nothing, `${id}`);
      continue;
    }
    shown += 1;
    await page.click(`color-${FX.MULTICOLOR}`);
    assert.deepEqual(editorOn(page), { ...nothing, editor: true, hint: true }, `${id}, multicolour`);
    assert.match(page.$('colour-hint').textContent, /chọn một ô màu trước/);
    await page.click('color-2');
    assert.deepEqual(editorOn(page), { ...nothing, editor: true, input: true }, `${id}, a slot`);
    assert.equal(page.$('colour-input').value, '#0000ff');
    assert.equal(page.$('colour-save').disabled, true, 'nothing chosen yet');
    assert.match(page.$('colour-note').textContent, /lưu trong bàn phím.*LED/);
    assert.deepEqual(range(0, 6).map((slot) => ledOf(page, slot)), FX.COLORS.slice(0, 7).map((c) => `#${c.rgb}`));
    assert.deepEqual(markedOn(page), []);
    assert.equal(page.$('preview').vars['--led'], '#0000ff');
  }
  assert.equal(shown, 11);
  // A palette that could not be read: said, and the drawing falls back to the usual colours.
  const inner = calibrated(2);
  const blind = { ...inner, handle: (method, params) => { const reply = inner.handle(method, params); return method === 'status' ? reply : { ...reply, palette: null }; } };
  const page = await openPage(blind);
  await page.click('color-2');
  assert.deepEqual(editorOn(page), { editor: true, input: false, reset: false, hint: true });
  assert.match(page.$('colour-hint').textContent, /Chưa đọc được/);
  assert.equal(ledOf(page, 2), 'var(--led-2)');
  return `17 effects, ${shown} with the editor`;
});

await check('page: dragging a colour writes nothing and survives a poll; the button writes once, and the slot is marked', async () => {
  const keyboard = counting(calibrated(2));
  const page = await openPage(keyboard);
  await page.click('color-0');
  keyboard.calls.length = 0;
  for (const value of ['#112233', '#445566', '#00ff80']) drag(page, value);
  await page.poll();
  assert.deepEqual(keyboard.calls, [], 'no event of the input reaches the keyboard');
  assert.deepEqual([page.$('colour-input').value, page.$('colour-save').disabled], ['#00ff80', false]);
  assert.equal(page.$('preview').vars['--led'], '#ff0000', 'the drawing shows what the keyboard holds');

  page.$('colour-save').click();
  for (const id of ['colour-input', 'colour-save', 'colour-reset']) assert.equal(page.$(id).disabled, true, `${id} while writing`);
  assert.equal(page.$('save-state').textContent, 'Đang lưu…');
  page.look();
  page.$('colour-save').click(); // a second click on its way changes nothing
  await page.click('colour-reset');
  assert.deepEqual(keyboard.calls, [['setPaletteColour', { effectId: 2, slot: 0, rgb: '00ff80' }]]);
  assert.deepEqual([markedOn(page), ledOf(page, 0), page.$('preview').vars['--led']], [['color-0'], '#00ff80', '#00ff80']);
  assert.equal(page.$('value-color').textContent, '#00FF80');
  assert.equal(page.$('color-0').attributes['aria-label'], '#00FF80, đã đổi từ đỏ');
  assert.equal(page.$('save-state').textContent, 'Đã lưu vào bàn phím');
  assert.deepEqual([page.$('colour-save').disabled, editorOn(page).reset], [true, true]);

  await page.click('color-1');
  assert.deepEqual([page.$('colour-input').value, editorOn(page).reset, markedOn(page)], ['#00ff00', false, ['color-0']], 'another slot');
  await page.click('color-0');
  keyboard.calls.length = 0;
  await page.click('colour-reset');
  assert.deepEqual(keyboard.calls, [['resetPaletteColour', { effectId: 2, slot: 0 }]]);
  assert.deepEqual([markedOn(page), ledOf(page, 0), page.$('colour-input').value, editorOn(page).reset], [[], '#ff0000', '#ff0000', false]);
  return '3 drags, 2 writes';
});

await check('page: a colour that failed is said truthfully, whichever of the two writes it was', async () => {
  const keyboard = calibrated(2);
  const page = await openPage(keyboard);
  await page.click('color-0');
  keyboard.setFailVerification(true);
  drag(page, '#00ff80');
  await page.click('colour-save');
  assert.match(page.$('error-color').textContent, /^Chưa lưu\. /);
  assert.deepEqual([markedOn(page), page.$('colour-input').value, page.$('colour-save').disabled], [[], '#00ff80', false], 'can be tried again');
  assert.equal(page.$('save-state').textContent, '');

  keyboard.setFailVerification('config');
  await page.click('colour-save');
  assert.match(page.$('error-color').textContent, /^Màu mới đã nằm trong bàn phím, nhưng hiệu ứng chưa chuyển/);
  assert.deepEqual(markedOn(page), ['color-0']);
  keyboard.setFailVerification(false);
  await page.click('brightness-2');
  assert.equal(page.$('error-color').textContent, '', 'gone with the next choice');

  const pulled = calibrated(2);
  const other = await openPage(pulled);
  await other.click('color-0');
  pulled.cutCableDuring('write');
  drag(other, '#00ff80');
  await other.click('colour-save');
  assert.match(other.$('panel-light').textContent, /Dây vừa rút trong lúc đang lưu/);
  return '2 failures, 1 cable';
});

await check('page: all colours back needs an original, asks first, and leaves the lighting alone', async () => {
  const source = read(`${SOURCES}Hi75Core/PaletteWriter.swift`);
  const states = [...source.slice(source.indexOf('enum OriginalPaletteState'), source.indexOf('enum OriginalPalette {')).matchAll(/^ {4}case (\w+)$/gm)].map((m) => m[1]);
  assert.deepEqual(states.slice().sort(), ['damaged', 'none', 'saved']);
  for (const state of states) {
    const inner = calibrated();
    const page = await openPage({ ...inner, handle: (method, params) => { const reply = inner.handle(method, params); return method === 'status' ? { ...reply, originalPalette: state } : reply; } });
    await toBackups(page);
    assert.equal(page.$('restore-colours').disabled, state !== 'saved', state);
    assert.equal(/^Chưa dùng được: /.test(page.$('colours-reason').textContent), state !== 'saved', state);
    assert.ok(page.$('colours-reason').textContent.length > 20, state);
  }

  const keyboard = counting(calibrated(2));
  const factory = keyboard.paletteBytes();
  for (const effectId of [5, 2]) keyboard.handle('setPaletteColour', { effectId, slot: 0, rgb: '010203' });
  const config = keyboard.bytes();
  const page = await openPage(keyboard);
  await toBackups(page);
  keyboard.calls.length = 0;
  await page.click('restore-colours');
  assert.deepEqual([page.$('colours-dialog').open, keyboard.calls.filter((c) => (Array.isArray(c) ? c[0] : c) !== 'pageBusy')], [true, []], 'only asked');
  keyboard.setFailVerification(true);
  await page.click('colours-confirm');
  assert.match(page.$('colours-error').textContent, /^Chưa trả về được\. /);
  assert.equal(page.$('colours-dialog').open, true);
  await page.click('tab-light');
  assert.equal(page.$('error-color').textContent, '', 'not said beside the swatches as well');
  await toBackups(page);
  keyboard.setFailVerification(false);
  await page.click('colours-confirm');
  assert.deepEqual([page.$('colours-dialog').open, page.$('colours-state').textContent], [false, 'Đã trả mọi màu về màu gốc']);
  assert.deepEqual([keyboard.paletteBytes(), keyboard.bytes()], [factory, config]);
  assert.match(page.$('colours-text').textContent, /mọi hiệu ứng.*Hiệu ứng, độ sáng, tốc độ và ô màu đang chọn giữ nguyên/);
  assert.match(T.TABLE['colours.dialog.text'].en, /every effect.*The effect, brightness, speed, and selected color slot stay as they are/);
  return `${states.length} states, 1 failure, 1 restore`;
});

const settingShown = (page, name) => [page.$(`value-${name}`).textContent, page.$(name).children.filter((b) => b.attributes['aria-checked'] === 'true').map((b) => b.id)];

await check('page: the keyboard tab shows what the keyboard holds, known or not, before any calibration', async () => {
  const cases = [
    [2, 1, 2, '1 phút', ['sleepTimer-2'], 'Đèn', ['knobMode-1']],
    [0, 0, 0, 'Không ngủ', ['sleepTimer-0'], 'Âm lượng', ['knobMode-0']],
    [3, 7, 255, '1 phút 30 giây (số 3, ngoài các mức có sẵn)', [], 'Không rõ (số 7)', []],
  ];
  for (const [sleep, knob, debounce, sleepText, sleepOn, knobText, knobOn] of cases) {
    const keyboard = createMockKeyboard();
    for (const [offset, value] of [[24, sleep], [26, knob], [3, debounce]]) keyboard.poke(offset, value);
    const page = await openPage(keyboard);
    await page.click('tab-keyboard');
    assert.deepEqual(settingShown(page, 'sleepTimer'), [sleepText, sleepOn]);
    assert.deepEqual(settingShown(page, 'knobMode'), [knobText, knobOn]);
    assert.equal(page.$('value-debounce').textContent, `Số ${debounce}`);
    const text = page.$('panel-keyboard').textContent;
    for (const said of [/Bluetooth hoặc 2\.4G/, /Chưa kiểm chứng trên dòng máy này/, /Nhấn giữ núm/, /Chỉ xem, chưa đổi được/]) assert.match(text, said);
    const controls = page.$('panel-keyboard').all().filter((el) => el.tag === 'button').map((el) => el.id);
    assert.deepEqual(controls, [2, 4, 10, 20, 40, 0].map((v) => `sleepTimer-${v}`).concat('knobMode-1', 'knobMode-0', 'lab-switch', 'air-switch', 'app-menuBar', 'app-login', 'backups-toggle', 'lab-toggle'), 'no control for debounce');
    await page.click('knobMode-0'); // from an unknown mode too
    assert.equal(keyboard.bytes()[26], 0);
  }
  const damaged = createMockKeyboard();
  damaged.poke(127, 0);
  const page = await openPage(damaged);
  await page.click('tab-keyboard');
  assert.match(page.$('panel-keyboard').textContent, /không trọn vẹn/);
  return `${cases.length} keyboards, 1 damaged`;
});

await check('page: a setting is written alone, a failure is said and rolled back, a long press on the knob is noticed', async () => {
  const keyboard = calibrated();
  const page = await openPage(keyboard);
  await page.click('tab-keyboard');
  const before = keyboard.bytes();
  await page.click('sleepTimer-10');
  assert.deepEqual([diff(before, keyboard.bytes()), keyboard.bytes()[24]], [[24], 10]);
  assert.equal(page.$('setting-state').textContent, 'Đã lưu vào bàn phím');
  assert.deepEqual(settingShown(page, 'sleepTimer'), ['5 phút', ['sleepTimer-10']]);

  keyboard.holdKnob();
  await page.poll();
  assert.deepEqual(settingShown(page, 'knobMode'), ['Đèn', ['knobMode-1']]);

  // Three choices at once: the first is on its way, of the rest only the last is sent.
  const count = keyboard.handle('status').backups;
  for (const value of [4, 20, 40]) page.$(`sleepTimer-${value}`).click();
  await page.click('knobMode-0');
  assert.deepEqual([keyboard.bytes()[24], keyboard.bytes()[26]], [40, 0]);
  assert.equal(keyboard.handle('status').backups, count + 3);

  keyboard.setFailVerification(true);
  await page.click('sleepTimer-0');
  assert.match(page.$('error-sleepTimer').textContent, /^Chưa lưu\. /);
  assert.equal(page.$('error-knobMode').textContent, '');
  assert.deepEqual(settingShown(page, 'sleepTimer'), ['20 phút', ['sleepTimer-40']]);
  assert.equal(page.$('setting-state').textContent, '');

  const pulled = calibrated();
  const other = await openPage(pulled);
  await other.click('tab-keyboard');
  pulled.cutCableDuring('write');
  await other.click('sleepTimer-4');
  assert.match(other.$('panel-keyboard').textContent, /Dây vừa rút trong lúc đang lưu/);
  return '5 writes, 1 failure, 1 cable';
});

await check('page: off says why nothing can be adjusted, and names come from effects.js', async () => {
  const controls = ['brightness-1', 'speed-1', 'color-1'];
  const keyboard = calibrated();
  keyboard.handle('setLighting', { effectId: 0 });
  keyboard.handle('setLighting', { effectId: 18 }); // so the backups hold 0 and 18
  keyboard.handle('setLighting', { effectId: 0 });
  const off = await openPage(keyboard);
  assert.equal(off.$('effect-title').textContent, 'Tắt đèn');
  assert.equal(off.$('no-slot').hidden, false);
  assert.equal(off.$('no-slot').textContent, 'Đèn đang tắt. Chọn một hiệu ứng để bật lại.');
  for (const id of controls) assert.equal(off.$(id).disabled, true, id);

  await toBackups(off);
  const list = off.$('backup-list').textContent;
  assert.match(list, /Hiệu ứng 0 · Tắt đèn/);
  assert.match(list, /Hiệu ứng 18 · Chế độ game/);
  await off.click(off.$('backup-list').all().find((el) => /^restore-/.test(el.id || '')).id);
  assert.match(off.$('restore-text').textContent, /đang là hiệu ứng 0 · Tắt đèn.*hiệu ứng 18 · Chế độ game/);
  await off.click('tab-light');
  await off.click('effectId-5');
  assert.equal(off.$('no-slot').hidden, true);
  for (const id of controls) assert.equal(off.$(id).disabled, false, id);
  return '1 effect without controls, 2 names in 2 places';
});

/* ---------- Over Bluetooth ---------- */

await check('bluetooth: the reply of the mock has the keys of the driver\'s, at every level', () => {
  const source = read(`${SOURCES}Hi75AppSupport/WirelessMonitor.swift`);
  const reply = source.slice(source.indexOf('struct WirelessStateReply'), source.indexOf('/// When there is no reader'));
  const keysAt = (indent) => [...reply.matchAll(new RegExp(`^ {${indent}}(?:@Nullable )?public (?:let|var) (\\w+):`, 'gm'))].map((m) => m[1]);
  const keyboard = createMockKeyboard();
  keyboard.setConnected(false);
  keyboard.setWireless({ isOn: true });
  keyboard.handle('wirelessState');
  const state = keyboard.handle('wirelessState');
  const sorted = (keys) => keys.slice().sort();
  assert.ok(keysAt(4).includes('isSeen') && keysAt(8).includes('percent') && keysAt(12).includes('speed'), 'control: the scan finds known keys');
  assert.deepEqual(sorted(Object.keys(state)), sorted(keysAt(4)));
  assert.deepEqual(sorted([...Object.keys(state.battery), ...Object.keys(state.config)]), sorted(keysAt(8)));
  assert.deepEqual(sorted(Object.keys(state.config.slot)), sorted(keysAt(12)));
  const [, results] = reply.match(/case none, answered\n\s*case noAnswer = "(\w+)"/) || assert.fail('LastRead not found');
  keyboard.setWireless({ isAsleep: true });
  keyboard.handle('wirelessRefresh');
  assert.equal(keyboard.handle('wirelessState').lastRead, results);
  return `${keysAt(4).length + keysAt(8).length + keysAt(12).length} keys`;
});

// A page on a keyboard that is on Bluetooth. `change` alters the mock before the page opens, and
// `reply` what wirelessState says. All calls are recorded, those of the polls too.
async function openWireless({ effectId, osMode, wireless = {}, change = () => {}, reply = (r) => r } = {}) {
  const inner = calibrated(effectId, osMode);
  inner.setConnected(false);
  inner.setWireless({ isOn: true, ...wireless });
  change(inner);
  const calls = [];
  const keyboard = {
    ...inner,
    handle(method, params) {
      calls.push(method);
      const result = inner.handle(method, params);
      return method === 'wirelessState' ? reply(result) : result;
    },
  };
  const page = await openPage(keyboard);
  await page.poll();
  return { ...page, calls, keyboard: inner };
}
const pills = (page) => ['connection', 'battery', 'os-mode', 'os-mode-hint'].map((id) => page.$(id).textContent);
const seenIn = (page, tab, id) => page.$(tab === 'backups' ? 'backups-view' : `panel-${tab}`).all().some((el) => el.id === id);
const HELD = { 72: 3, 73: 0x25 }; // effect 8: brightness 3, speed 2, colour 5
const holding = (bytes) => (keyboard) => { for (const [offset, value] of Object.entries(bytes)) keyboard.poke(Number(offset), value); };

await check('bluetooth: whatever is clicked on any tab in any state, no driver method that writes is called, and every control is disabled', async () => {
  // Of the app's own methods, these write or allow it. Those for Bluetooth have a switch in the lab and
  // one on the keyboard tab, where a click asks first and a click in the dialog, which is none of this,
  // allows it. Showing the lab, which is not listed, allows nothing.
  const writers = ['labSetWrites', 'labRun', 'receiverLighting', 'labSetBluetoothWrites', 'labBluetoothRun',
    'labSetBluetoothLighting', 'bluetoothLighting', 'bluetoothLightingReview'];
  for (const method of writers) assert.ok(appMethods().includes(method), `control: ${method}`);
  const readers = ['status', 'listBackups', ...appMethods().filter((method) => !writers.includes(method))];
  assert.ok(driverMethods().includes('setLighting') && !readers.includes('setLighting'), 'control: there is something to call');
  // What may be pressed; an element that is not listed here has to be disabled.
  const allowed = ['wireless-ask', 'wireless-settings', 'backups-setup', 'backup-older', 'bluetooth-switch', 'air-switch', 'app-menuBar', 'backups-toggle', 'lab-toggle'];
  // Many reads and nothing else: to be pressed wherever the permission is there.
  const isAllowed = (el, options) => allowed.includes(el.id) || (el.id === 'census-start' && !(options.wireless && options.wireless.access));
  const states = {
    read: {},
    'no permission': { wireless: { access: 'denied' } },
    'never asked': { wireless: { access: 'not_determined' } },
    asleep: { wireless: { isAsleep: true } },
    'partial packets': { wireless: { packets: [1, 9] } },
    'nothing came': { wireless: { packets: [] } },
    'on USB power': { wireless: { percent: 0, flags: 0x11 } },
    'many backups': { change: (k) => k.setBackups(true, 40) },
    'not measured': { change: (k) => { k.setBase(64); k.setBase(58); } },
  };
  let pressed = 0;
  let disabled = 0;
  for (const [name, options] of Object.entries(states)) {
    for (const tab of ['light', 'keyboard', 'backups', 'lab']) {
      const page = await openWireless({ change: holding(HELD), ...options });
      const before = [page.keyboard.bytes(), page.keyboard.paletteBytes()];
      await toPlace(page, tab);
      assert.equal(page.$('wireless-bar').hidden, false, `${name}, ${tab}`);
      const controls = page.$(tab === 'backups' ? 'backups-view' : `panel-${tab}`).all().filter((el) => ['button', 'input'].includes(el.tag));
      for (const el of controls) {
        assert.equal(el.disabled, !isAllowed(el, options), `${name}, ${tab}: ${el.id}`);
        if (el.disabled) disabled += 1;
        else { el.click(); pressed += 1; }
        // As if a stray click got through all the same.
        if (el.disabled && el.listeners.click && !/^(restore-|remeasure)/.test(el.id)) el.click();
      }
      for (const id of ['restore-confirm', 'colours-confirm']) assert.equal(page.$(id).disabled, true, `${name}: ${id}`);
      await page.poll();
      const called = [...new Set(page.calls)];
      assert.ok(called.includes('wirelessState'), 'control: calls are recorded');
      assert.deepEqual(called.filter((method) => !readers.includes(method)), [], `${name}, ${tab}`);
      assert.deepEqual([page.keyboard.bytes(), page.keyboard.paletteBytes()], before);
    }
  }
  // Without the permission two buttons on two tabs, the guide in the backups section of every state, the older ones once,
  // the many reads in every state with the permission, and in every state the two switches for Bluetooth, the
  // section, the link for the lab and the switch for the menu bar.
  assert.ok(pressed === 2 * 2 * 2 + 6 * Object.keys(states).length + 1 + (Object.keys(states).length - 2) && disabled > 4 * FX.EFFECTS.length, `control: ${pressed}, ${disabled}`);
  return `${Object.keys(states).length} states, 4 places, ${disabled} disabled controls, ${pressed} presses`;
});

await check('bluetooth: the permission is asked for, and the settings opened, only by the button for it', async () => {
  for (const method of ['wirelessAskForAccess', 'wirelessOpenSettings', 'wirelessRefresh', 'reopenApp', 'backUpNow']) {
    assert.equal(appLines(`'${method}'`).length, 1, `${method} has one place`);
  }
  // Each in a function, and that function in the click handlers of two buttons, or of one.
  assert.deepEqual(appLines('requestAccess'), [
    "const requestAccess = () => askWireless(() => call('wirelessAskForAccess'));",
    "button('wireless-ask', [icon('shield-check'), t('wireless.access.ask')], requestAccess, { class: 'btn btn-main' }),",
    "foot: [skipBluetooth(facts), button('setup-ask', [icon('shield-check'), t('wireless.access.ask')], requestAccess, { class: 'btn btn-main' })],",
  ]);
  assert.deepEqual(appLines('openAccessSettings'), [
    "const openAccessSettings = () => askWireless(() => call('wirelessOpenSettings'));",
    "button('wireless-settings', [icon('settings'), t('wireless.access.settings')], openAccessSettings),",
    "foot: [skipBluetooth(facts), button('setup-settings', [icon('settings'), t('wireless.access.settings')], openAccessSettings, { class: 'btn btn-main' })],",
  ]);
  assert.deepEqual(appLines('reopenApp'), [
    "const reopenApp = () => askWireless(() => call('reopenApp'));",
    "[t('setup.bluetooth.restart'), null, button('setup-reopen', [icon('refresh-cw'), t('setup.bluetooth.reopen')], reopenApp)],",
  ]);
  assert.deepEqual(appLines('rereadWireless'), ['async function rereadWireless() {', "$('wireless-refresh').addEventListener('click', rereadWireless);"]);
  const page = await openWireless({ wireless: { access: 'not_determined' } });
  const count = (method) => page.calls.filter((c) => c === method).length;
  for (const tab of ['keyboard', 'shortcuts', 'backups', 'light']) { await toPlace(page, tab); await page.poll(); }
  assert.deepEqual([count('wirelessAskForAccess'), count('wirelessOpenSettings'), count('wirelessRefresh')], [0, 0, 0], 'not by itself');
  const text = page.$('panel-light').textContent;
  for (const said of [/Giám sát đầu vào/, /macOS coi việc đọc kênh này cũng là đọc bàn phím/, /không xem bạn gõ gì/, /bấm dấu − để bỏ, rồi bấm dấu \+ để thêm lại/]) assert.match(text, said);
  assert.deepEqual([pills(page), page.$('wireless-refresh').hidden], [['Bluetooth', '', '', ''], true]);
  await page.click('wireless-ask');
  await page.click('wireless-settings');
  assert.deepEqual([count('wirelessAskForAccess'), count('wirelessOpenSettings'), page.keyboard.settingsOpened()], [1, 1, 1]);
  page.keyboard.setWireless({ access: 'granted' });
  await page.poll();
  await page.poll();
  assert.equal(page.$('effect-title').textContent, 'Sao lấp lánh', 'and once it is given, the values come by themselves');
  return '5 methods, 4 tabs';
});

await check('bluetooth: brightness, speed and colour are shown exactly when their bytes arrived, for every effect and set of packets', async () => {
  let shown = 0;
  let missing = 0;
  for (const effectId of fnCycle()) {
    const slotPacket = Math.floor((58 + 2 * (effectId - 1)) / 14);
    for (const packets of [[0, 1, 5, 8], [0, 1, 9], [0, 1, slotPacket], range(0, 9), range(0, 9).filter((i) => i !== slotPacket)]) {
      const page = await openWireless({ effectId, wireless: { packets }, change: holding({ 9: effectId === 18 ? 1 : 0 }) });
      const effect = FX.effectById(effectId);
      const marked = page.$('effectId').children.filter((b) => b.attributes['aria-checked'] === 'true').map((b) => b.id);
      assert.deepEqual([page.$('effect-title').textContent, marked], [effect.name.vi, [`effectId-${effectId}`]]);
      const isThere = effectId !== FX.OFF_EFFECT && packets.includes(slotPacket);
      assert.equal(seenIn(page, 'light', 'wireless-slot'), isThere, `${effectId} with ${packets}`);
      const text = page.$('wireless-slot').textContent;
      if (isThere) {
        shown += 1;
        assert.deepEqual([/Độ sáng/, /Tốc độ/, /Ô màu/].map((r) => r.test(text)), [true, effect.takesSpeed, effect.takesColor], `${effectId}`);
      } else {
        assert.equal(text, '', `${effectId} with ${packets}`);
        assert.equal(page.$('preview').vars['--lit'], '0%');
        if (effectId !== FX.OFF_EFFECT) {
          missing += 1;
          assert.match(page.$('wireless-slot-note').textContent, /^Không đọc được độ sáng, tốc độ và màu của hiệu ứng này: /);
        }
      }
    }
  }
  const page = await openWireless({ change: holding(HELD) });
  assert.equal(page.$('wireless-slot').textContent, 'Độ sáng3 / 4Tốc độ2 (0–4)Ô màuXanh lơ');
  assert.match(page.$('wireless-slot-note').textContent, /Màu bạn tự đặt cho ô thì chỉ đọc và đổi được qua dây/);
  // Gone in the next read: not kept from the one before.
  page.keyboard.setWireless({ packets: [0, 1, 9] });
  page.keyboard.typeKey();
  await page.poll();
  assert.equal(seenIn(page, 'light', 'wireless-slot'), false);
  assert.equal(shown + missing, 16 * 5, 'control: every effect with a slot, every set');
  assert.ok(shown >= 32 && missing >= 16, 'control: both kinds');
  return `${shown} shown, ${missing} not`;
});

await check('bluetooth: values that were not read again are marked old everywhere, with their time; fresh ones never', async () => {
  const today = new Date();
  today.setHours(9, 5, 0, 0);
  const long = '2026-01-02T03:04:05Z';
  const aged = (iso) => (r) => ({ ...r, battery: r.battery && { ...r.battery, readAt: iso }, config: r.config && { ...r.config, readAt: iso } });
  for (const [iso, time] of [[today.toISOString(), /09:05/], [long, /2\/1\/26|02\/01\/26|2\/1\/2026/]]) {
    const page = await openWireless({ change: holding(HELD), reply: aged(iso) });
    const old = () => {
      const text = { battery: page.$('battery').textContent, mode: page.$('os-mode').textContent, read: page.$('wireless-read').textContent, light: page.$('wireless-old').textContent };
      return text;
    };
    let now = old();
    assert.deepEqual([now.battery, now.mode, now.light], ['Pin 87%', 'Chế độ Mac', ''], 'control: fresh');
    assert.match(now.read, /^Đọc lúc /);
    page.keyboard.setWireless({ isAsleep: true });
    await page.click('wireless-refresh');
    await page.poll();
    now = old();
    assert.match(now.read, /^Bàn phím không trả lời: có thể đang ngủ hoặc ở xa\. Gõ một phím để đánh thức\. Đang hiện số cũ, đọc lúc /);
    assert.deepEqual([now.battery, now.mode], ['Pin 87% (cũ)', 'Chế độ Mac (cũ)']);
    assert.match(now.light, /^Số cũ, đọc lúc /);
    for (const text of [now.read, now.light]) assert.match(text, time);
    await page.click('tab-keyboard');
    assert.match(page.$('panel-keyboard').textContent, /Số cũ, đọc lúc /);
    page.keyboard.typeKey();
    await page.poll();
    now = old();
    assert.deepEqual([now.battery, now.mode], ['Pin 87%', 'Chế độ Mac'], 'awake again');
    assert.doesNotMatch(page.$('panel-keyboard').textContent, /Số cũ/);
  }
  // Only the config failed to come: the battery is fresh, and only the config is marked.
  const half = await openWireless({});
  half.keyboard.setWireless({ packets: [5, 8], percent: 86 });
  half.keyboard.typeKey();
  await half.poll();
  assert.equal(half.$('battery').textContent, 'Pin 86%');
  assert.equal(half.$('os-mode').textContent, 'Chế độ Mac (cũ)');
  assert.match(half.$('wireless-read').textContent, /Lần này cài đặt không về tới máy\. Đang hiện số cũ/);
  // A keyboard that never answered shows no value at all.
  const silent = await openWireless({ wireless: { isAsleep: true } });
  assert.deepEqual(pills(silent), ['Bluetooth', '', '', '']);
  assert.match(silent.$('panel-light').textContent, /Chưa đọc được cài đặt của bàn phím/);
  return '2 ages, 4 places, 1 half, 1 silent';
});

await check('bluetooth: a number outside what is known is called unknown, and one that did not arrive is not made up', async () => {
  const cycle = fnCycle();
  let unknown = 0;
  for (const id of range(0, 255)) {
    for (const flag of [0, 1]) {
      const effect = App.wirelessEffect({ effectId: id, gameFlag: flag });
      const isKnown = cycle.includes(id) && flag === (id === 18 ? 1 : 0);
      assert.equal(effect ? effect.id : null, isKnown ? id : null, `${id}, flag ${flag}`);
      if (!isKnown) unknown += 1;
    }
    assert.equal(App.wirelessEffect({ effectId: id, gameFlag: 2 }), null);
    const sleep = App.wirelessSetting({ sleepTimer: id }, 'sleepTimer').vi;
    assert.equal(/^Không rõ/.test(sleep), id > FX.SLEEP_MAX, `sleep ${id}`);
    assert.equal(/^Không rõ/.test(App.wirelessSetting({ knobMode: id }, 'knobMode').vi), id > 1, `knob ${id}`);
    const slot = (values) => App.wirelessSlot({ effectId: 8, gameFlag: 0, slot: { brightness: 1, speed: 1, color: 1, ...values } }, 4).map((r) => /không rõ/.test(r.text.vi || r.text));
    assert.deepEqual(slot({ brightness: id }), [id > 4, false, false]);
    if (id < 16) assert.deepEqual([slot({ speed: id }), slot({ color: id })], [[false, id > 4, false], [false, false, id > 7]]);
    // The battery: a level only when it can be one.
    assert.equal(App.batteryText({ percent: id, isOnUSBPower: false }).vi, id > 100 ? `Pin không rõ (số ${id})` : `Pin ${id}%`);
    const onPower = App.batteryText({ percent: id, isOnUSBPower: true }).vi;
    assert.equal(onPower, id === 0 ? 'Đang có nguồn USB' : id > 100 ? `Pin không rõ (số ${id})` : `Pin ${id}%, có nguồn USB`);
  }
  for (const id of [9, 14, 18, 19, 255]) {
    const page = await openWireless({ effectId: id, change: holding({ 9: 0 }) });
    assert.equal(page.$('effect-title').textContent, `Kiểu đèn không rõ (số ${id})`);
    assert.ok(page.$('effectId').children.every((b) => b.attributes['aria-checked'] === 'false'));
    assert.equal(seenIn(page, 'light', 'wireless-slot'), false);
  }
  for (const id of [4, 9, 255]) assert.equal(pills(await openWireless({ osMode: id }))[2], `Chế độ không rõ (số ${id})`);
  // Packet 0 or 1 lost: what it holds is not shown, the rest is.
  const first = await openWireless({ wireless: { packets: [1, 5] } });
  assert.deepEqual([first.$('effect-title').textContent, pills(first)[2]], ['Lần này chưa đọc được hiệu ứng', 'Chế độ Mac']);
  assert.equal(seenIn(first, 'light', 'wireless-slot'), false);
  await first.click('tab-keyboard');
  assert.deepEqual(['sleepTimer', 'knobMode', 'debounce'].map((n) => first.$(`value-${n}`).textContent), ['1 phút', 'Âm lượng', 'Lần này chưa đọc được']);
  const second = await openWireless({ wireless: { packets: [0, 5] } });
  assert.deepEqual([second.$('effect-title').textContent, pills(second)[2]], ['Sao lấp lánh', '']);
  await second.click('tab-keyboard');
  assert.deepEqual(['sleepTimer', 'knobMode', 'debounce'].map((n) => second.$(`value-${n}`).textContent), ['Lần này chưa đọc được', 'Lần này chưa đọc được', 'Số 2']);
  return `256 numbers in 7 places, ${unknown} unknown effects`;
});

// A keyboard whose replies are changed on their way: { method: (reply) => reply }. One that throws is an error.
const altered = (inner, changes) => ({
  ...inner,
  handle(method, params) {
    const reply = inner.handle(method, params);
    return changes[method] ? changes[method](reply) : reply;
  },
});
const failing = (code, message = T.t('mock.usbError')) => () => { throw { code, message }; };

/* ---------- Over the 2.4G receiver ---------- */

// The same with the receiver plugged in and the keyboard on it. isOn: writing is allowed.
const openReceiver = ({ isOn = false, change = () => {}, ...options } = {}) => openWireless({
  ...options,
  change: (keyboard) => {
    keyboard.setWireless({ isOn: false });
    keyboard.setReceiver(true);
    keyboard.handle('labSetWrites', { isOn });
    change(keyboard);
  },
});

await check('receiver: the replies of the mock have the keys, steps, verdicts and gaps of the driver\'s', () => {
  const folder = `${SOURCES}Hi75AppSupport/`;
  const [desk, lab, reading, journal, core] = [`${folder}ReceiverDesk.swift`, `${folder}ReceiverLab.swift`, `${folder}ReceiverRead.swift`, `${folder}ReceiverJournal.swift`, `${SOURCES}Hi75Core/ConfigBlock.swift`].map(read);
  const between = (text, from, to) => { const start = text.indexOf(from); assert.ok(start >= 0, from); return text.slice(start, text.indexOf(to, start)); };
  const keysAt = (text, indent) => [...text.matchAll(new RegExp(`^ {${indent}}(?:@Nullable )?public (?:let|var) (\\w+):`, 'gm'))].map((m) => m[1]).sort();
  const sorted = (object) => Object.keys(object).sort();
  const reply = between(desk, 'struct LabStateReply', '/// When there is no reader');
  const result = between(lab, 'struct LabResult', '\n}');
  const steps = between(desk, 'struct Step', '\n    }');
  const keyboard = calibrated();
  keyboard.setConnected(false);
  keyboard.setReceiver(true);
  for (const _ of [1, 2]) keyboard.handle('wirelessState');
  keyboard.handle('labSetWrites', { isOn: true });
  const state = keyboard.handle('labState', {});
  assert.ok(keysAt(reply, 4).includes('isOnReceiver') && keysAt(result, 4).includes('verdict'), 'control: the scan finds known keys');
  assert.deepEqual(sorted(state), keysAt(reply, 4));
  assert.deepEqual([...sorted(state.steps[0]), ...sorted(state.read), ...sorted(state.backup)].sort(), keysAt(reply, 8));
  assert.deepEqual(sorted(state.steps[0]), keysAt(steps, 8));
  assert.deepEqual(sorted(state.concluded[0]), keysAt(result, 4));
  assert.deepEqual(sorted(state.concluded[0].early), keysAt(result, 8));
  assert.deepEqual(state.backup.changes.map((c) => c.offset), [14], 'the byte that differs between the links');
  assert.match(core, /struct ByteChange[\s\S]*?offset[\s\S]*?before[\s\S]*?after/);
  assert.deepEqual(sorted(state.backup.changes[0]), ['after', 'before', 'offset']);
  // The page knows every experiment of round 1, the mock those of round 2, and the page every reason for a missing read.
  const casesOf = (name) => [...lab.match(new RegExp(`enum ${name}[^{]*\\{\\n\\s*case (.+)`))[1].matchAll(/"(\w+)"/g)].map((m) => m[1]);
  assert.deepEqual(Object.keys(App.LAB_CONCLUDED), casesOf('ConcludedExperiment'));
  assert.deepEqual(state.steps.map((s) => s.id), casesOf('LabExperiment'));
  const gaps = [...between(reading, 'enum Gap', '\n    }').matchAll(/^\s*case (\w+)(?: = "(\w+)")?/gm)].map((m) => m[2] || m[1]);
  assert.deepEqual(gaps, Object.keys(App.LAB_GAPS));
  const verdicts = between(journal, 'enum ReceiverVerdict', '\n}');
  for (const verdict of ['undone', 'unknown']) assert.match(verdicts, new RegExp(`\\b${verdict}\\b`));
  // Every verdict that round 1 could give has words of its own on the page.
  const ofRound1 = ['asExpected', 'ignored', 'unconfirmed', 'unexpected'];
  for (const verdict of ofRound1) assert.match(verdicts, new RegExp(`\\b${verdict}\\b`));
  const words = ofRound1.map((verdict) => App.labResultText({ ...state.concluded[0], verdict })[0]);
  assert.equal(new Set(words.map((w) => w.vi)).size, ofRound1.length);
  return `${gaps.length} gaps, ${state.steps.length} + ${Object.keys(App.LAB_CONCLUDED).length} experiments`;
});

await check('census: the replies of the mock have the keys and the endings of the driver\'s', () => {
  const census = read(`${SOURCES}Hi75AppSupport/BluetoothCensus.swift`);
  const between = (text, from, to) => { const start = text.indexOf(from); assert.ok(start >= 0, from); return text.slice(start, text.indexOf(to, start)); };
  const keysAt = (text, indent) => [...text.matchAll(new RegExp(`^ {${indent}}(?:@Nullable )?public (?:let|var) (\\w+):`, 'gm'))].map((m) => m[1]).sort();
  const sorted = (object) => Object.keys(object).sort();
  const report = between(census, 'struct CensusReport', '\n}');
  const inside = (name) => between(report, `struct ${name}`, '\n    }');
  const keyboard = calibrated();
  keyboard.setConnected(false);
  keyboard.setReceiver(true);
  for (const _ of [1, 2]) keyboard.handle('wirelessState');
  keyboard.setWireless({ isOn: true });
  keyboard.handle('wirelessState');
  const running = keyboard.handle('labCensusStart', {}).census;
  for (const _ of [1, 2, 3]) keyboard.handle('labState', {});
  const { census: state } = keyboard.handle('labState', {});
  const reply = between(census, 'struct CensusStateReply', '\n}');
  assert.deepEqual(sorted(state), keysAt(reply, 4));
  assert.deepEqual(sorted(running.running), keysAt(reply, 8));
  assert.ok(keysAt(report, 4).includes('isWhole'), 'control');
  assert.deepEqual(sorted(state.last), keysAt(report, 4));
  assert.deepEqual([sorted(state.last.reads[0]), sorted(state.last.reads[0].packets[0])], [keysAt(inside('Read'), 8), keysAt(inside('Read'), 12)]);
  for (const [name, value] of [['Index', state.last.indexes[0]], ['Group', state.last.groups[0]], ['Comparison', state.last.receiver]]) assert.deepEqual(sorted(value), keysAt(inside(name), 8), name);
  const [, plain] = report.match(/enum End[^{]*\{\n\s*case ([\w, ]+)\n/);
  const ends = [...plain.split(', '), ...[...between(report, 'enum End', '\n    }').matchAll(/case \w+ = "(\w+)"/g)].map((m) => m[1])];
  assert.deepEqual(Object.keys(App.CENSUS_ENDS), ends);
  const [, wanted] = census.match(/static let reads = (\d+)/);
  assert.equal(state.last.wanted, Number(wanted));
  assert.ok(T.t('lab.census.start').vi.includes(wanted) && T.t('lab.census.what').en.includes(wanted), 'the number the page names');
  return `${ends.length} endings`;
});

await check('receiver: everything that writes over it has one place on the page, reached by a click', () => {
  assert.equal(read('app.js').includes('labRun'), false, 'round 2 is closed: the page has no way to run an experiment');
  assert.deepEqual(['labSetWrites', 'receiverLighting'].flatMap((method) => appLines(`'${method}'`)), [
    "const setReceiverWrites = (isOn) => askReceiver('switch', () => call('labSetWrites', { isOn }));",
    "askReceiver('lighting', () => call('receiverLighting', patch), patch);",
  ]);
  assert.deepEqual(appLines('setReceiverWrites('), [
    'if (app.lab.isOn) setReceiverWrites(false);',
    'allowing.error = await setReceiverWrites(true);',
  ], 'on only from the dialog');
  assert.deepEqual(appLines('confirmLab'), ['async function confirmLab() {', "$('lab-confirm').addEventListener('click', confirmLab);"]);
  // The many reads write nothing, and are the user's to start all the same.
  assert.deepEqual(['labCensusStart', 'labCensusStop'].flatMap((method) => appLines(`'${method}'`)), [
    "const startCensus = () => askCensus(() => call('labCensusStart'));", "const stopCensus = () => askCensus(() => call('labCensusStop'));",
  ]);
  assert.deepEqual([...appLines('startCensus'), ...appLines('stopCensus')].filter((line) => !line.startsWith('const s') || line.includes('button(')), [
    "const start = button('census-start', [icon('play'), t('lab.census.start')], startCensus);", "const stop = button('census-stop', [icon('square'), t('lab.census.stop')], stopCensus);",
  ]);
  assert.deepEqual(appLines('pickReceiver'), ['const pickReceiver = (field) => (value) => {', 'const pickOne = isAir ? pickBluetooth : pickReceiver;']);
  assert.equal(appLines('pickOne(').length, 4, 'effect, brightness, speed and colour');
  return '2 methods';
});

await check('receiver: while it is not allowed, or nothing was read whole, nothing can be written whatever is clicked', async () => {
  const states = {
    'not allowed': [{}, true],
    'not allowed, asleep': [{ wireless: { isAsleep: true } }, true],
    'not allowed, no permission': [{ wireless: { access: 'denied' } }, true],
    'allowed, asleep': [{ isOn: true, wireless: { isAsleep: true } }, false],
    'allowed, packets missing': [{ isOn: true, wireless: { isPartial: true } }, false],
    'allowed, no permission': [{ isOn: true, wireless: { access: 'denied' } }, false],
  };
  let pressed = 0;
  for (const [name, [options, isSwitchAlone]] of Object.entries(states)) {
    for (const tab of ['light', 'keyboard', 'backups', 'lab']) {
      const page = await openReceiver(options);
      await toPlace(page, tab);
      const before = page.keyboard.bytes();
      for (const el of page.$(tab === 'backups' ? 'backups-view' : `panel-${tab}`).all().filter((e) => ['button', 'input'].includes(e.tag))) {
        const isFree = ['wireless-ask', 'wireless-settings', 'backups-setup', 'backup-older', 'lab-switch', 'app-menuBar', 'backups-toggle', 'lab-toggle'].includes(el.id);
        assert.equal(el.disabled, !isFree, `${name}, ${tab}: ${el.id}`);
        if (el.id === 'lab-switch') continue;
        el.click(); // a stray one, too
        pressed += 1;
      }
      await settled();
      assert.deepEqual([page.keyboard.receiverWrites(), page.keyboard.writes(), page.keyboard.bytes()], [0, 0, before], `${name}, ${tab}`);
      if (tab === 'keyboard') assert.equal(page.$('lab-switch').getAttribute('aria-checked'), String(!isSwitchAlone));
    }
  }
  const open = await openReceiver({ isOn: true });
  await open.click('brightness-2');
  assert.equal(open.keyboard.receiverWrites(), 1, 'control: writes are counted');
  return `${Object.keys(states).length} states, ${pressed} presses`;
});

await check('receiver: the pill, the battery and the strip say what it is, and a keyboard that does not answer is a state of its own', async () => {
  const page = await openReceiver();
  assert.deepEqual(pills(page), ['2.4G', 'Pin 87%', 'Chế độ Mac', '']);
  assert.match(page.$('wireless-what').textContent, /đầu thu 2\.4G, chỉ xem được.*bật ghi qua 2\.4G ở mục Không dây của thẻ Bàn phím/);
  assert.equal(page.$('effect-title').textContent, 'Sao lấp lánh');
  await page.click('tab-keyboard');
  assert.equal(page.$('value-sleepTimer').textContent.length > 0, true);
  await toBackups(page);
  assert.equal(page.$('raw-dump').textContent, 'Cắm dây USB-C để đọc.');
  page.keyboard.setWireless({ isAsleep: true });
  await page.click('wireless-refresh');
  await page.poll();
  assert.equal(pills(page)[0], '2.4G, không trả lời');
  assert.match(page.$('wireless-read').textContent, /không trả lời qua đầu thu 2\.4G.*Gõ một phím, hoặc gạt công tắc sang 2\.4G/);
  const isLit = () => page.$('connection').classes.has('is-wired');
  assert.equal(isLit(), false);
  page.keyboard.typeKey();
  await page.poll();
  assert.equal(pills(page)[0], '2.4G');
  assert.equal(isLit(), true);
  // Bluetooth comes before the receiver, and the cable before both.
  page.keyboard.setWireless({ isOn: true });
  await page.poll();
  assert.equal(pills(page)[0], 'Bluetooth');
  page.keyboard.setConnected(true);
  await page.poll();
  assert.equal(pills(page)[0], 'Đã nối dây');
  return '5 states';
});

await check('receiver: once allowed, the lighting is changed there, and palette, knob and sleep timer are not', async () => {
  const page = await openReceiver({ isOn: true, change: holding(HELD) });
  assert.match(page.$('wireless-what').textContent, /chỉ chỉnh được đèn/);
  assert.equal(page.$('value-brightness').textContent, '3 / 4');
  assert.equal(seenIn(page, 'light', 'colour-editor'), false, 'no palette');
  page.$('brightness-4').click();
  page.$('brightness-1').click(); // the first one is still on its way
  assert.deepEqual([page.$('wireless-old').textContent, page.$('value-brightness').textContent, page.$('wireless-read').textContent], ['Đang lưu…', '4 / 4', 'Đang ghi…']);
  page.look();
  await settled();
  assert.deepEqual([page.keyboard.receiverWrites(), page.keyboard.bytes()[72], page.$('wireless-old').textContent], [1, 4, 'Đã lưu vào bàn phím']);
  await page.click('color-2');
  await page.click('speed-4');
  assert.equal(page.keyboard.bytes()[73], 0x42);
  await page.click('speed-4');
  assert.equal(page.keyboard.receiverWrites(), 3, 'the value it has is not sent again');
  await page.click('effectId-18');
  assert.deepEqual([page.keyboard.bytes()[10], page.keyboard.bytes()[9], page.$('effect-title').textContent], [18, 1, 'Chế độ game']);
  await page.click('effectId-3');
  assert.equal(page.$('brightness-0').disabled, false);
  await page.click('effectId-0');
  assert.match(page.$('wireless-slot-note').textContent, /Đèn đang tắt/);
  await page.click('tab-keyboard');
  assert.equal(page.$('keyboard-view').all().filter((el) => ['button', 'input'].includes(el.tag)).length, 0);
  assert.equal(page.keyboard.writes(), 0, 'nothing by the way of the cable');
  // Not measured: nothing to go by, so nothing to press.
  const bare = await openReceiver({ isOn: true, change: (k) => { k.setCalibrated(false); } });
  assert.equal(bare.$('effectId-1').disabled, true);
  return '4 controls';
});

await check('receiver: a write that failed is said in the strip, whatever became of it', async () => {
  for (const [firmware, said, isWritable] of [['ignores', /vẫn giữ cài đặt cũ/, true], ['refuses', /vẫn giữ cài đặt cũ/, true], ['unheard', /vẫn giữ cài đặt cũ/, true], ['corrupts', /Đã đưa về cài đặt cũ/, true], ['vanishes', /Hãy cắm dây USB-C và khôi phục một bản ở mục Sao lưu và khôi phục của thẻ Bàn phím/, false]]) {
    const page = await openReceiver({ isOn: true, change: (k) => k.setFirmware(firmware) });
    const before = page.keyboard.bytes();
    await page.click('brightness-2');
    assert.match(page.$('wireless-error').textContent, said, firmware);
    assert.deepEqual([page.keyboard.receiverWrites(), page.keyboard.bytes()], [1, before], firmware);
    assert.equal(page.$('effectId-1').disabled, !isWritable, firmware);
    assert.notEqual(page.$('wireless-old').textContent, 'Đã lưu vào bàn phím');
  }
  const page = await openReceiver({ isOn: true, change: (k) => k.loseOriginal() });
  await page.click('brightness-2');
  assert.match(page.$('wireless-error').textContent, /chưa có đường lùi/);
  assert.equal(page.keyboard.receiverWrites(), 0);
  return '6 ways';
});

await check('receiver: off it the switch says what is needed and is off, and so does the lab, shown on every link', async () => {
  const wired = await openPage(calibrated());
  await toLab(wired);
  const nothing = await openWireless({ wireless: { isOn: false } });
  await toLab(nothing);
  const bluetooth = await openWireless({});
  await toLab(bluetooth);
  for (const [name, page] of Object.entries({ wired, nothing, bluetooth })) {
    assert.match(page.$('panel-lab').textContent, /không gõ được nữa.*Fn \+ Esc 3 giây.*Hai công tắc đổi đèn.*mục Không dây/, name);
    assert.equal(seenIn(page, 'lab', 'lab-switch'), false, name);
    await page.click('tab-keyboard');
    assert.match(page.$('lab-link').textContent, /^Để dùng: cắm đầu thu, rút dây, gạt bàn phím sang 2\.4G\.$/, name);
    assert.equal(page.$('lab-switch').disabled, true, name);
  }
  // Allowed on the receiver, then moved: it can be taken back anywhere.
  const moved = await openReceiver({ isOn: true });
  moved.keyboard.setWireless({ isOn: true });
  await moved.click('tab-keyboard');
  assert.equal(moved.$('lab-switch').disabled, false);
  await moved.click('lab-switch');
  assert.deepEqual([moved.$('lab-switch').getAttribute('aria-checked'), moved.$('lab-switch').disabled], ['false', true]);
  // What the receiver itself can be like.
  for (const [options, said] of [
    [{}, /^Đã đọc trọn/], [{ wireless: { isAsleep: true } }, /bàn phím không trả lời/], [{ wireless: { isPartial: true } }, /chưa về đủ/],
    [{ wireless: { access: 'denied' } }, /macOS chưa cho quyền đọc/],
  ]) {
    const page = await openReceiver(options);
    await page.click('tab-keyboard');
    assert.match(page.$('lab-link').textContent, said);
  }
  const early = altered(calibrated(), {});
  early.setConnected(false);
  early.setReceiver(true);
  const page = await openPage(altered(early, { labState: (r) => ({ ...r, read: null }) }));
  await page.click('tab-keyboard');
  assert.match(page.$('lab-link').textContent, /Đang chờ đọc bàn phím/);
  return '9 situations';
});

await check('receiver: the switch asks first, says what is sent, and only a yes turns it on', async () => {
  const page = await openReceiver();
  await page.click('tab-keyboard');
  await page.click('lab-switch');
  const text = page.$('lab-dialog-text').textContent;
  for (const said of [/mười khung, mỗi khung 20 byte/, /chỉ khác các byte của đèn/, /công tắc không mở thêm gì/, /từng không gõ được nữa/, /cắm dây USB-C và khôi phục/, /Fn \+ Esc 3 giây/]) assert.match(text, said);
  assert.equal(page.$('lab-switch').getAttribute('aria-checked'), 'false', 'not yet');
  await page.click('lab-cancel');
  assert.equal(page.calls.includes('labSetWrites'), false);
  await page.click('lab-switch');
  await page.click('lab-confirm');
  assert.equal(page.$('lab-switch').getAttribute('aria-checked'), 'true');
  assert.doesNotMatch(text, /thử nghiệm/i, 'nothing it does not open');
  assert.match(T.t('lab.dialog.undo').vi, /riêng khung cuối không bao giờ được gửi lại một mình/);
  assert.match(T.t('lab.dialog.undo').en, /only the last frame is never sent again by itself/);
  for (const key of ['lab.dialog.sent', 'lab.dialog.undo', 'lab.risk', 'lab.recover']) assert.doesNotMatch(T.t(key).en, /experiment/i, key);
  await page.click('lab-switch');
  assert.equal(page.$('lab-switch').getAttribute('aria-checked'), 'false', 'off without a question');
  assert.equal(page.keyboard.receiverWrites(), 0);
  // It could not be saved: said in the dialog, and still off.
  const failingSave = await openPage(altered((() => { const k = calibrated(); k.setConnected(false); k.setReceiver(true); k.handle('wirelessState'); return k; })(), { labSetWrites: failing('file_error', T.t('mock.languageNotSaved')) }));
  await failingSave.click('tab-keyboard');
  await failingSave.click('lab-switch');
  await failingSave.click('lab-confirm');
  assert.match(failingSave.$('lab-dialog-error').textContent, /Không ghi được tệp cài đặt/);
  return '1 question';
});

// The lab, open, with parts of its state replaced.
const openLab = async (change, open = openReceiver) => {
  const { keyboard } = await open();
  const page = await openPage(altered(keyboard, { labState: change }));
  await toLab(page);
  return page;
};

await check('lab: round 1 is told with its results, round 2 in two sentences, and neither can be run', async () => {
  const page = await openReceiver({ isOn: true });
  await toLab(page);
  assert.match(page.$('lab-conclusion').textContent, /gói lẻ không được áp dụng/);
  assert.match(page.$('lab-result-X1').textContent, /^Đúng dự kiến: đọc lại không thấy byte nào đổi.*xác nhận đúng gói đã gửi \(gửi 1 lần\).*Chạy lúc/);
  assert.match(page.$('lab-result-X2').textContent, /^Bàn phím không áp dụng gói lẻ/);
  assert.deepEqual(['lab-result-X1', 'lab-result-X2'].map((id) => page.$(id).classes.has('is-ok')), [true, false]);
  assert.equal(seenIn(page, 'lab', 'lab-result-X3'), false, 'never run');
  assert.equal(page.$('lab-intended').textContent, 'X2: 1 byte khác: byte số 10: 1 → 8');
  assert.equal(page.$('lab-read').textContent, 'lần hỏi 1: 0 1 2 3 4 5 6 7 8 9');
  assert.match(page.$('lab-backup').textContent, /^1 byte khác: byte số 14: 0 → 1$/);
  const said = T.t('lab.round2.closed');
  for (const language of ['vi', 'en']) assert.equal(said[language].match(/[.!?](?= |$)/g).length, 2, language);
  assert.equal(page.$('lab-round2').textContent, said.vi);
  // Every control of the tab, by name: allowed or not, there is none for an experiment.
  const controls = page.$('panel-lab').all().filter((el) => ['button', 'input', 'select', 'a'].includes(el.tag)).map((el) => el.id);
  assert.deepEqual(controls, ['census-start', 'bluetooth-switch', 'bluetooth-run-B1', 'bluetooth-run-B2'], 'and the button that stops the reads, hidden now');
  for (const experiment of ['Y1', 'Y2', 'Y3']) assert.throws(() => page.keyboard.handle('labRun', { experiment, isRestarted: true }), (error) => error.code === 'lab_closed');
  assert.equal(page.keyboard.receiverWrites(), 0);
  assert.equal(page.$('lab-locked').hidden, true);

  const none = await openLab((r) => ({ ...r, concluded: [], isLocked: true, intended: null }));
  assert.match(none.$('lab-conclusion').textContent, /không có kết quả nào của vòng 1/);
  assert.match(none.$('lab-locked').textContent, /^Các thử nghiệm đã khóa/);
  assert.equal(none.$('lab-intended').textContent, 'Chưa có gì để so.');
  return `${controls.length} controls`;
});

await check('lab: every end round 1 can have had, and every reason for a missing read, has its words', async () => {
  const change = [{ offset: 10, before: 8, after: 1 }];
  const look = { changes: [], gap: null };
  const last = { experiment: 'X2', time: new Date().toISOString(), intended: change, sends: 3, isEchoed: true, isRefused: false, early: look, late: look, events: [], verdict: 'ignored', undo: null };
  const openWith = (result, read = {}) => openLab((r) => ({ ...r, concluded: [{ ...last, ...result }], read: { ...r.read, ...read } }));
  for (const [result, said, mark] of [
    [{ verdict: 'asExpected', late: { changes: change, gap: null } }, /chỉ byte cần đổi đã đổi.*1 byte khác: byte số 10: 8 → 1/, 'is-ok'],
    [{ verdict: 'unconfirmed', isEchoed: false, isRefused: true }, /^Chưa kết luận được.*từ chối gói này \(gửi 3 lần\)/, null],
    [{ verdict: 'unconfirmed', isEchoed: false }, /^Chưa kết luận được.*không xác nhận gói này \(gửi 3 lần\)/, null],
    [{ verdict: 'unexpected', undo: 'undone', events: ['07 01 00 00'] }, /Ngoài dự kiến\. Ứng dụng đã ghi lại toàn bộ cài đặt cũ.*gõ thử vài phím.*Bàn phím tự báo: 07 01 00 00/, 'is-bad'],
    [{ verdict: 'unexpected', undo: 'unknown' }, /không xác nhận được.*cắm dây USB-C/, 'is-bad'],
  ]) {
    const node = (await openWith(result)).$('lab-result-X2');
    assert.match(node.textContent, said);
    assert.deepEqual(['is-ok', 'is-bad'].filter((c) => node.classes.has(c)), mark ? [mark] : []);
  }
  for (const experiment of ['X3', 'X4']) {
    const page = await openWith({ experiment, verdict: 'asExpected', intended: [] });
    assert.match(page.$('lab-concluded').textContent, new RegExp(`^${experiment}\\. Gói 4.*Đúng dự kiến`), 'not run on this Mac, and known all the same');
  }
  for (const [gap, text] of Object.entries(App.LAB_GAPS)) {
    const missing = { changes: null, gap };
    const page = await openWith({ early: missing, late: missing, verdict: 'unexpected', undo: 'undone' }, { attempts: [[]], isComplete: false });
    assert.ok(page.$('lab-result-X2').textContent.includes(text.vi), gap);
    assert.equal(page.$('lab-read').textContent, 'lần hỏi 1: không gói nào');
  }
  return `${Object.keys(App.LAB_GAPS).length} reasons, 5 ends`;
});

/* ---------- Reading many times over Bluetooth ---------- */

await check('census: off Bluetooth it says what is needed, and there is nothing to press', async () => {
  const wired = await openPage(calibrated());
  await toLab(wired);
  const nothing = await openWireless({ wireless: { isOn: false } });
  await toLab(nothing);
  const receiver = await openReceiver({ isOn: true });
  await toLab(receiver);
  const denied = await openWireless({ wireless: { access: 'denied' } });
  await toLab(denied);
  for (const [name, page] of Object.entries({ wired, nothing, receiver, denied })) {
    assert.match(page.$('census-link').textContent, name === 'denied' ? /macOS chưa cho quyền đọc/ : /^Cần Bluetooth: rút dây USB-C/, name);
    assert.deepEqual([page.$('census-start').disabled, page.$('census-stop').hidden, page.$('census-result').hidden], [true, true, true], name);
    page.$('census-start').click();
    await settled();
  }
  // The app has the last word.
  assert.match(receiver.$('census-error').textContent, /không nối qua Bluetooth\. Chưa đọc gì/);
  return '4 situations';
});

await check('census: how far it is, what came of it, and against which block it is held', async () => {
  // Over the receiver first, so that there is a whole block to compare with.
  const page = await openReceiver();
  page.keyboard.setWireless({ isOn: true });
  await page.poll();
  await toLab(page);
  assert.match(page.$('census-link').textContent, /khoảng một phút, lâu nhất 90 giây\. Đừng gõ phím/);
  assert.equal(page.$('census-result').hidden, true);
  const { calls } = page;
  await page.click('census-start');
  assert.match(page.$('census-link').textContent, /^Đang đọc: 14 \/ 40 lần/);
  assert.deepEqual([page.$('census-start').disabled, page.$('census-stop').hidden, page.$('census-stop').disabled], [true, false, false]);
  await page.poll();
  assert.match(page.$('census-link').textContent, /^Đang đọc: 28 \/ 40 lần/);
  await page.poll();
  assert.deepEqual([page.$('census-start').disabled, page.$('census-stop').hidden, page.$('census-result').hidden], [false, true, false]);
  const text = page.$('census-result').textContent;
  for (const said of [
    /^Đã đọc đủ 40 lần\.Gom được trọn cài đặt/, /gói 0: 40, gói 1: 30, gói 2: 10/, /0 1 5 9 \(10 lần\); /,
    /So với lần đọc trọn qua đầu thu 2\.4G lúc .+ \(0 phút trước đó\), ở các gói 0 1 2 3 4 5 6 7 8 9: 1 byte khác: byte số 14: 1 → 2\. Dự kiến chỉ khác byte số 14/,
  ]) assert.match(text, said);
  assert.equal(page.$('census-result').classes.has('is-ok'), true);
  assert.deepEqual(calls.filter((c) => /Census/.test(c)), ['labCensusStart']);

  // Not whole, not steady, and stopped; nothing to compare with.
  for (const [kind, said] of [['holes', /Chưa gom được trọn cài đặt\.Gói về chưa đủ hai lần: 3 4 7\./], ['unsteady', /Chưa gom được trọn cài đặt\.Gói có nội dung lúc này lúc khác: 5\./]]) {
    const bare = await openWireless({ change: (k) => k.setCensus(kind) });
    await toLab(bare);
    await bare.click('census-start');
    for (const _ of [1, 2, 3]) await bare.poll();
    assert.match(bare.$('census-result').textContent, said, kind);
    assert.match(bare.$('census-result').textContent, /Chưa có lần đọc trọn nào qua đầu thu 2\.4G để so/);
    assert.equal(bare.$('census-result').classes.has('is-ok'), false);
  }
  const stopped = await openWireless({});
  await toLab(stopped);
  await stopped.click('census-start');
  await stopped.click('census-stop');
  assert.match(stopped.$('census-result').textContent, /^Dừng theo ý bạn sau 14 \/ 40 lần đọc/);
  const asleep = await openWireless({ wireless: { isAsleep: true } });
  await toLab(asleep);
  await asleep.click('census-start');
  assert.match(asleep.$('census-result').textContent, /ba lần liền bàn phím không trả lời.*không gói nào \(3 lần\)/);
  return '5 results';
});

await check('census: every ending has its words, and so has an age', async () => {
  const some = { time: new Date().toISOString(), wanted: 40, reads: [{ packets: [] }], indexes: range(0, 9).map((index) => ({ index, seen: 2, payloads: ['00'], isSteady: true })), groups: [], isWhole: false, receiver: null };
  const show = async (last) => (await openLab((r) => ({ ...r, census: { ...r.census, last: { ...some, end: 'finished', ...last } } }))).$('census-result').children.map((p) => p.textContent);
  const first = [];
  for (const end of Object.keys(App.CENSUS_ENDS)) first.push((await show({ end }))[0]);
  assert.equal(new Set(first).size, first.length);
  assert.ok((await show({})).includes('Hai byte cuối không phải 5A A5.'));
  assert.equal((await show({ reads: [], end: 'not_opened' })).length, 2, 'nothing was read, so nothing is said of it but when');
  const ages = [[0, '0 phút'], [29, '0 phút'], [3540, '59 phút'], [3600, '1 giờ'], [47 * 3600, '47 giờ'], [49 * 3600, '2 ngày']];
  for (const [ageSeconds, text] of ages) {
    const lines = await show({ receiver: { readAt: some.time, ageSeconds, packets: [0], changes: [] } });
    assert.ok(lines.some((line) => line.includes(`(${text} trước đó), ở các gói 0: không byte nào khác`)), text);
  }
  return `${first.length} endings, ${ages.length} ages`;
});

/* ---------- Writing over Bluetooth: B1 and B2 ---------- */

await check('bluetooth writes: the replies of the mock have the keys, kinds, verdicts and experiments of the driver\'s', () => {
  const folder = `${SOURCES}Hi75AppSupport/`;
  const [desk, lab, config] = ['BluetoothDesk', 'BluetoothLab', 'BluetoothConfig'].map((name) => read(`${folder}${name}.swift`));
  const between = (text, from, to) => { const start = text.indexOf(from); assert.ok(start >= 0, from); return text.slice(start, text.indexOf(to, start)); };
  const keysAt = (text, indent) => [...text.matchAll(new RegExp(`^ {${indent}}(?:@Nullable )?public (?:let|var) (\\w+):`, 'gm'))].map((m) => m[1]).sort();
  const sorted = (object) => Object.keys(object).sort();
  const reply = between(desk, 'struct BluetoothStateReply', '/// When there is no reader');
  const run = between(lab, 'struct BluetoothRun', '\n}');
  const inside = (text, name) => between(text, `struct ${name}`, '\n    }');
  const keyboard = readyKeyboard();
  const { block } = keyboard.handle('labState', {}).bluetooth;
  keyboard.handle('labBluetoothRun', { experiment: 'B1', block });
  keyboard.setWireless({ isOn: false });
  for (const _ of [1, 2]) keyboard.handle('wirelessState');
  const state = keyboard.handle('labState', {}).bluetooth;
  assert.ok(keysAt(reply, 4).includes('isLocked') && keysAt(run, 4).includes('verdict'), 'control: the scan finds known keys');
  assert.deepEqual(sorted(state), keysAt(reply, 4));
  assert.deepEqual(sorted(state.packets[0]), keysAt(inside(reply, 'Packet'), 8));
  assert.deepEqual(sorted(state.steps[0]), keysAt(inside(reply, 'Step'), 8));
  const { last } = state.steps[0];
  assert.deepEqual(sorted(last), keysAt(run, 4));
  assert.deepEqual(sorted(last.packets[0]), keysAt(inside(run, 'Packet'), 8));
  assert.deepEqual([sorted(last.reads[0]), sorted(last.reads[0].packets[0])], [keysAt(inside(run, 'Read'), 8), keysAt(inside(run, 'Read'), 12)]);
  const checks = [...between(lab, 'enum Kind', '\n        }').matchAll(/^\s*case (\w+)(?: = "(\w+)")?$/gm)].map((m) => m[2] || m[1]);
  assert.deepEqual(Object.keys(App.BLUETOOTH_CHECKS), checks);
  assert.deepEqual([sorted(last.events[0]), sorted(last.check)], [keysAt(inside(run, 'Event'), 8), keysAt(inside(run, 'Check'), 8)]);
  assert.deepEqual(sorted(state.problems[0] || { kind: 0, packets: 0 }), keysAt(between(config, 'struct BluetoothProblem', '\n}'), 4));
  const kinds = [...between(config, 'enum Kind', '\n    }').matchAll(/^\s*case (\w+)(?: = "(\w+)")?/gm)].map((m) => m[2] || m[1]);
  assert.deepEqual(Object.keys(App.BLUETOOTH_PROBLEMS).sort(), kinds.sort());
  const verdicts = between(lab, 'enum BluetoothVerdict', '\n}');
  assert.deepEqual(Object.keys(App.BLUETOOTH_VERDICTS), [...verdicts.matchAll(/^ {4}case (\w+)$/gm)].map((m) => m[1]));
  assert.deepEqual(verdicts.match(/var locks: Bool \{ (.*) \}/)[1].match(/\.\w+/g).map((v) => v.slice(1)).sort(), App.BLUETOOTH_BAD.slice().sort());
  assert.deepEqual(state.steps.map((s) => s.id), [...between(lab, 'enum BluetoothExperiment', '\n}').matchAll(/^ {4}case \w+ = "(\w+)"$/gm)].map((m) => m[1]));
  return `${kinds.length} problems, ${Object.keys(App.BLUETOOTH_VERDICTS).length} verdicts`;
});

// A keyboard that was read whole over the receiver and forty times over Bluetooth. isOn: the experiments are allowed.
function readyKeyboard({ isOn = true, change = () => {} } = {}) {
  const keyboard = calibrated();
  keyboard.setConnected(false);
  keyboard.setReceiver(true);
  keyboard.setCensus('measured');
  change(keyboard);
  toReceiver(keyboard);
  toBluetooth(keyboard);
  if (isOn) {
    keyboard.handle('labSetShown', { isOn }); // or the experiments are refused
    keyboard.handle('labSetBluetoothWrites', { isOn });
  }
  readMany(keyboard);
  return keyboard;
}
function toReceiver(keyboard) { keyboard.setWireless({ isOn: false }); for (const _ of [1, 2]) keyboard.handle('wirelessState'); keyboard.handle('labState', {}); }
function toBluetooth(keyboard) { keyboard.setWireless({ isOn: true }); for (const _ of [1, 2]) keyboard.handle('wirelessState'); keyboard.handle('labState', {}); }
function readMany(keyboard) { keyboard.handle('labCensusStart', {}); for (const _ of [1, 2, 3]) keyboard.handle('labState', {}); }
const openWrites = async (options) => {
  const keyboard = readyKeyboard(options);
  const calls = [];
  const page = await openPage({ ...keyboard, handle: (method, params) => { calls.push(method); return keyboard.handle(method, params); } });
  await page.poll();
  await toLab(page);
  return { ...page, keyboard, calls };
};
const said = (page, id) => page.$(id).textContent;

await check('bluetooth writes: each method has one place on the page, behind a dialog', () => {
  assert.deepEqual(['labSetBluetoothWrites', 'labBluetoothRun'].flatMap((method) => appLines(`'${method}'`)), [
    "const setBluetoothWrites = (isOn) => askReceiver('bluetooth', () => call('labSetBluetoothWrites', { isOn }));",
    "const runOverBluetooth = (experiment, block) => askReceiver('bluetooth', () => call('labBluetoothRun', { experiment, block }));",
  ]);
  assert.deepEqual(appLines('setBluetoothWrites('), [
    'if (app.lab.bluetooth.isOn) setBluetoothWrites(false);', 'allowingBluetooth.error = await setBluetoothWrites(true);',
  ], 'on only from the dialog');
  assert.deepEqual(appLines('runOverBluetooth('), ['await runOverBluetooth(experiment, block);']);
  assert.deepEqual(appLines('confirmRun'), ['async function confirmRun() {', "$('bluetooth-run-confirm').addEventListener('click', confirmRun);"]);
  assert.deepEqual(appLines('confirmBluetooth'), ['async function confirmBluetooth() {', "$('bluetooth-confirm').addEventListener('click', confirmBluetooth);"]);
  return '2 methods';
});

await check('bluetooth writes: while it is not allowed, locked, or there is no block, no method that writes can be reached', async () => {
  const states = {
    'not allowed': readyKeyboard({ isOn: false }),
    locked: (() => { const k = readyKeyboard(); k.setBluetoothOutcome('corrupts'); k.handle('labBluetoothRun', { experiment: 'B1', block: k.handle('labState', {}).bluetooth.block }); toReceiver(k); toBluetooth(k); readMany(k); return k; })(),
    'not saved': (() => { const k = readyKeyboard(); k.setBluetoothOutcome('unsaved'); k.handle('labBluetoothRun', { experiment: 'B1', block: k.handle('labState', {}).bluetooth.block }); toReceiver(k); toBluetooth(k); readMany(k); return k; })(),
    'nothing gathered': (() => { const k = readyKeyboard(); k.typeKey(); return k; })(),
    'packets missing': readyKeyboard({ change: (k) => k.setCensus('holes') }),
    'packets varying': readyKeyboard({ change: (k) => k.setCensus('unsteady') }),
    'no whole read': (() => { const k = calibrated(); k.setConnected(false); k.setCensus('measured'); toBluetooth(k); k.handle('labSetShown', { isOn: true }); k.handle('labSetBluetoothWrites', { isOn: true }); readMany(k); return k; })(),
    'no way back': readyKeyboard({ change: (k) => k.loseOriginal() }),
    'on the receiver': (() => { const k = readyKeyboard(); toReceiver(k); return k; })(),
    'on the cable': (() => { const k = readyKeyboard(); k.setConnected(true); return k; })(),
    'no permission': (() => { const k = readyKeyboard(); k.setWireless({ access: 'denied' }); return k; })(),
  };
  for (const [name, keyboard] of Object.entries(states)) {
    const before = [keyboard.bluetoothWrites(), keyboard.bytes()];
    const calls = [];
    const page = await openPage({ ...keyboard, handle: (method, params) => { calls.push(method); return keyboard.handle(method, params); } });
    await page.poll();
    await toLab(page);
    for (const id of ['bluetooth-run-B1', 'bluetooth-run-B2']) {
      assert.equal(page.$(id).disabled, true, `${name}: ${id}`);
      assert.notEqual(said(page, id.replace('run', 'refusal')), '', `${name}: ${id} says why`);
      page.$(id).click();
      page.$('bluetooth-run-confirm').click(); // a stray one, too
      await settled();
    }
    assert.notEqual(page.$('bluetooth-run-dialog').open, true, name);
    assert.equal(calls.includes('labBluetoothRun'), false, name);
    for (const experiment of ['B1', 'B2']) assert.ok(rejection(() => keyboard.handle('labBluetoothRun', { experiment, block: keyboard.handle('labState', {}).bluetooth.block || '' })), name);
    assert.deepEqual([keyboard.bluetoothWrites(), keyboard.bytes()], before, name);
  }
  // The lighting tab has nothing to press either, allowed or not.
  const light = await openWrites();
  await light.click('tab-light');
  for (const el of light.$('panel-light').all().filter((e) => ['button', 'input'].includes(e.tag))) { el.click(); }
  await settled();
  assert.deepEqual([light.keyboard.bluetoothWrites(), light.keyboard.receiverWrites(), light.keyboard.writes()], [0, 0, 0]);
  await toLab(light);
  assert.equal(light.$('bluetooth-run-B1').disabled, false, 'control: here it can');
  return `${Object.keys(states).length} states`;
});

await check('bluetooth writes: the switch asks first and says plainly what may happen, in both languages', async () => {
  const page = await openWrites({ isOn: false });
  assert.equal(page.$('bluetooth-switch').getAttribute('aria-checked'), 'false');
  await page.click('bluetooth-switch');
  assert.equal(page.$('bluetooth-dialog').open, true);
  const text = said(page, 'bluetooth-dialog-text');
  for (const part of [/mười khung.*B1 giữ nguyên/, /Gói 3 và 7, tổng cộng 28 byte, lấy từ lần đọc qua 2\.4G/, /không đọc lại được/, /không nhận ra các tổ hợp Fn/, /gạt sang 2\.4G.*Đừng chạm bàn phím cho tới khi kiểm tra xong.*kể cả do chỉnh bằng tay.*khóa hẳn/, /từ Linux, và về sau đã bỏ/, /chỉ chạy trên Windows/, /mục Sao lưu và khôi phục của thẻ Bàn phím/, /Fn \+ Esc 3 giây/]) assert.match(text, part);
  assert.match(T.t('lab.bt.known').en, /^One project reports doing it on a related model from Linux and later removed its wireless writes; we know of nobody who has on this model or from a Mac\.$/);
  await page.click('bluetooth-cancel');
  assert.equal(page.calls.includes('labSetBluetoothWrites'), false);
  await page.click('bluetooth-switch');
  await page.click('bluetooth-confirm');
  assert.deepEqual([page.$('bluetooth-dialog').open, page.$('bluetooth-switch').getAttribute('aria-checked')], [false, 'true']);
  assert.equal(page.keyboard.bluetoothWrites(), 0);
  assert.deepEqual([page.keyboard.handle('labState', {}).isOn, page.keyboard.handle('labState', {}).bluetooth.lighting.isOn], [false, false], 'the other switches are others');
  await page.click('bluetooth-switch');
  assert.equal(page.$('bluetooth-switch').getAttribute('aria-checked'), 'false', 'off without a question');
  const unsaved = await openPage(altered(readyKeyboard({ isOn: false }), { labSetBluetoothWrites: failing('file_error', T.t('mock.languageNotSaved')) }));
  await unsaved.poll();
  await toLab(unsaved);
  await unsaved.click('bluetooth-switch');
  await unsaved.click('bluetooth-confirm');
  assert.match(said(unsaved, 'bluetooth-dialog-error'), /Không ghi được tệp cài đặt/);
  return '1 question';
});

await check('bluetooth writes: B1 shows the ten packets and asks again, 2.4G checks it, and only then B2 opens', async () => {
  const page = await openWrites();
  assert.match(said(page, 'bluetooth-link'), /^Đủ để ghi/);
  assert.match(said(page, 'bluetooth-gathered'), /40 lần đọc trong 15 phút qua.*ngủ hoặc bàn phím nối lại Bluetooth thì phải đọc lại từ đầu/);
  assert.match(said(page, 'bluetooth-refusal-B2'), /Cần chạy B1 trước/);
  await page.click('census-start');
  await page.poll();
  await page.poll();
  assert.match(said(page, 'bluetooth-gathered'), /80 lần đọc/, 'a second time adds to the first');

  await page.click('bluetooth-run-B1');
  assert.equal(page.$('bluetooth-run-dialog').open, true);
  assert.equal(page.keyboard.bluetoothWrites(), 0, 'only asked');
  const rows = page.$('bluetooth-run-table').all().filter((el) => el.tag === 'tr').slice(1).map((tr) => tr.children.map((c) => c.textContent));
  assert.deepEqual(rows.map((r) => r[1]), range(0, 9).map((i) => ([3, 7].includes(i) ? 'lần đọc qua 2.4G' : 'Bluetooth')));
  const held = page.keyboard.bytes();
  held[14] = 2;
  assert.equal(rows.map((r) => r[3]).join(' '), held.map((b) => b.toString(16).toUpperCase().padStart(2, '0')).join(' '));
  assert.match(said(page, 'bluetooth-run-carried'), /^Qua 80 lần đọc, Bluetooth không đưa về gói 3 7\./);
  assert.match(said(page, 'bluetooth-run-text'), /không đổi byte nào/);
  await page.click('bluetooth-run-cancel');
  await page.click('bluetooth-run-confirm');
  assert.equal(page.keyboard.bluetoothWrites(), 0, 'cancelled is cancelled');
  await page.click('bluetooth-run-B1');
  page.$('bluetooth-run-confirm').click();
  assert.match(said(page, 'bluetooth-link'), /Đừng chạm bàn phím/);
  page.look();
  await settled();
  assert.deepEqual([page.keyboard.bluetoothWrites(), page.keyboard.bluetoothPackets(), page.$('bluetooth-run-dialog').open], [1, range(0, 9), false]);
  const result = said(page, 'bluetooth-result-B1');
  for (const part of [/^Không thấy gì sai/, /Đã gửi 10 \/ 10 gói, được xác nhận đúng 10 gói\.Xác nhận chậm nhất: 45 ms/, /07 00 00 00 sau 900 ms/, /tín hiệu 07, thường thấy/, /Gạt sang 2\.4G một lần.*Đừng chạm bàn phím.*tới khi kiểm tra 2\.4G xong.*bằng tay cũng khiến ghi qua Bluetooth bị khóa hẳn/]) assert.match(result, part);
  assert.equal(page.$('bluetooth-result-B1').classes.has('is-ok'), true);
  assert.deepEqual([page.$('bluetooth-run-B1').disabled, page.$('bluetooth-run-B2').disabled], [true, true], 'nothing is left to write with');
  assert.match(said(page, 'bluetooth-link'), /Đã ghi vào bàn phím sau lần đọc trọn.*Gạt sang 2\.4G một lần.*trong vòng 60 phút/);

  toReceiver(page.keyboard);
  await page.poll();
  assert.match(said(page, 'bluetooth-result-B1'), /Đọc trọn qua 2\.4G lúc .*cả mười gói đều đúng như dự kiến/);
  assert.match(said(page, 'bluetooth-link'), /^Cần Bluetooth/);
  toBluetooth(page.keyboard);
  readMany(page.keyboard);
  await page.poll();
  assert.deepEqual([page.$('bluetooth-run-B1').disabled, page.$('bluetooth-run-B2').disabled], [false, false]);
  await page.click('bluetooth-run-B2');
  const [before, after] = [8, 1].map((id) => `hiệu ứng ${id} \\(${FX.effectById(id).name.vi.replace(/[()]/g, '\\$&')}\\)`);
  assert.match(said(page, 'bluetooth-run-text'), new RegExp(`^Lần này có đổi cài đặt: .*chỉ byte số 10, ở gói 0, đổi từ ${before} sang ${after}\\. Đèn bàn phím sẽ đổi`));
  const shown = page.$('bluetooth-run-table').all().filter((el) => el.tag === 'samp').map((el) => el.textContent).join(' ').split(' ');
  const wanted = page.keyboard.bytes().map((b, i) => ({ 10: 1, 14: 2 }[i] ?? b).toString(16).toUpperCase().padStart(2, '0'));
  assert.deepEqual(shown, wanted, 'as it will be sent');
  await page.click('bluetooth-run-confirm');
  assert.match(said(page, 'bluetooth-result-B2'), /^Hiệu ứng đã đổi đúng như dự kiến.*Định đổi: 1 byte khác: byte số 10: 8 → 1\./);
  assert.equal(page.keyboard.bytes()[10], 1);
  return '2 runs';
});

await check('bluetooth writes: what was shown is what is asked for, and every end has its words', async () => {
  const page = await openWrites();
  await page.click('bluetooth-run-B1');
  page.keyboard.poke(72, 1); // changed after the table was shown, and read again
  toReceiver(page.keyboard);
  toBluetooth(page.keyboard);
  readMany(page.keyboard);
  await page.click('bluetooth-run-confirm');
  assert.match(said(page, 'bluetooth-error'), /đã khác với bảng bạn vừa xem\. Chưa gửi gì/);
  assert.equal(page.keyboard.bluetoothWrites(), 0);

  const first = new Set();
  const ends = { applies: /^Không thấy gì sai/, unheard: /^Đã dừng trước gói cuối.*Đã gửi 5 \/ 10 gói, được xác nhận đúng 4 gói/, refuses: /Bàn phím từ chối gói 4/, unsent: /^Đã dừng trước gói cuối.*Đã gửi 1 \/ 10 gói, được xác nhận đúng 0 gói\.macOS từ chối gửi gói 0 \(mã -536870212\), nên có thể bàn phím chưa hề nhận/, silentEarly: /^Đã dừng trước gói cuối, rồi không đọc lại được đủ.*không gói nào/, lastUnheard: /^Chưa rõ/, vanishes: /^Gói cuối đã gửi, rồi không đọc lại được đủ.*cắm dây USB-C/, corrupts: /^Ngoài dự kiến.*cắm dây USB-C/ };
  for (const [outcome, words] of Object.entries(ends)) {
    const one = await openWrites({ change: (k) => k.setBluetoothOutcome(outcome) });
    await one.click('bluetooth-run-B1');
    await one.click('bluetooth-run-confirm');
    assert.match(said(one, 'bluetooth-result-B1'), words, outcome);
    const isBad = ['vanishes', 'corrupts'].includes(outcome);
    assert.deepEqual([one.$('bluetooth-locked').hidden, one.$('bluetooth-result-B1').classes.has('is-bad')], [!isBad, isBad], outcome);
    first.add(one.$('bluetooth-result-B1').children[0].textContent);
  }
  assert.equal(first.size, Object.keys(ends).length - 2, 'a refusal ends like a missing answer, and so does a packet that was not sent');
  // Packet 7 is seen over the receiver alone: that locks as well.
  const unseen = await openWrites({ change: (k) => k.setBluetoothOutcome('corruptsUnseen') });
  await unseen.click('bluetooth-run-B1');
  await unseen.click('bluetooth-run-confirm');
  assert.equal(unseen.$('bluetooth-locked').hidden, true);
  toReceiver(unseen.keyboard);
  await unseen.poll();
  assert.match(said(unseen, 'bluetooth-result-B1'), /không giống cài đặt trước khi ghi, cũng không giống cài đặt định ghi\. So với định ghi có 1 byte khác: byte số 100.*chỉnh bằng tay/);
  assert.match(said(unseen, 'bluetooth-locked'), /đã khóa.*cắm dây USB-C/);
  assert.deepEqual(['is-ok', 'is-bad'].map((name) => unseen.$('bluetooth-result-B1').classes.has(name)), [false, true]);
  // An outcome that was not saved is told, and stops everything.
  const unsaved = await openWrites({ change: (k) => k.setBluetoothOutcome('unsaved') });
  assert.equal(unsaved.$('bluetooth-unsaved').hidden, true);
  await unsaved.click('bluetooth-run-B1');
  await unsaved.click('bluetooth-run-confirm');
  assert.match(said(unsaved, 'bluetooth-unsaved'), /^Không lưu được kết quả/);
  assert.match(said(unsaved, 'bluetooth-refusal-B1'), /Chưa lưu được kết quả mới nhất/);
  // B2 that did not take, and game mode.
  const b2 = await openWrites({ change: (k) => k.setBluetoothOutcome('ignores') });
  await b2.click('bluetooth-run-B1');
  await b2.click('bluetooth-run-confirm');
  assert.match(said(b2, 'bluetooth-result-B1'), /Không thấy tín hiệu 07/);
  toReceiver(b2.keyboard);
  toBluetooth(b2.keyboard);
  readMany(b2.keyboard);
  await b2.poll();
  await b2.click('bluetooth-run-B2');
  await b2.click('bluetooth-run-confirm');
  assert.match(said(b2, 'bluetooth-result-B2'), /^Bàn phím xác nhận cả mười gói nhưng không áp dụng/);
  toReceiver(b2.keyboard);
  await b2.poll();
  assert.match(said(b2, 'bluetooth-result-B2'), /cả mười gói vẫn như trước khi ghi, nên lần ghi này không có tác dụng/);
  assert.equal(b2.$('bluetooth-locked').hidden, true);
  return `${Object.keys(ends).length + 2} ends`;
});

await check('bluetooth writes: every reason why there is no block yet is told, with the way to one', async () => {
  const lines = new Set();
  for (const kind of Object.keys(App.BLUETOOTH_PROBLEMS)) {
    const packets = ['missing', 'unsteady', 'differs', 'link_flag'].includes(kind) ? [2, 6] : [];
    const page = await openPage(altered(readyKeyboard(), { labState: (r) => ({ ...r, bluetooth: { ...r.bluetooth, block: null, problems: [{ kind, packets }] } }) }));
    await page.poll();
    await toLab(page);
    const text = said(page, 'bluetooth-link');
    assert.equal(/2 6/.test(text), packets.length > 0, kind);
    assert.equal(/Gạt sang 2\.4G một lần.*trong vòng 60 phút/.test(text), kind.startsWith('receiver_'), kind);
    lines.add(text);
  }
  assert.equal(lines.size, Object.keys(App.BLUETOOTH_PROBLEMS).length);
  // All ten came by themselves: nothing is taken from the receiver, and the dialog says so.
  const whole = await openWrites({ change: (k) => k.setCensus('whole') });
  await whole.click('bluetooth-run-B1');
  assert.match(said(whole, 'bluetooth-run-carried'), /^Cả mười gói đều đã về qua Bluetooth, trong 40 lần đọc/);
  return `${lines.size} reasons`;
});

/* ---------- The lighting over Bluetooth ---------- */

// On Bluetooth, after a whole read over the receiver. isOn: changing the lighting is allowed.
function airKeyboard({ isOn = true, isRead = true, effectId, change = () => {} } = {}) {
  const keyboard = calibrated(effectId);
  keyboard.setConnected(false);
  keyboard.setReceiver(true);
  if (isRead) toReceiver(keyboard);
  toBluetooth(keyboard);
  if (isOn) keyboard.handle('labSetBluetoothLighting', { isOn });
  change(keyboard);
  return keyboard;
}
async function openAir(options, changes = {}) {
  const keyboard = airKeyboard(options);
  const calls = [];
  const page = await openPage(altered({ ...keyboard, handle: (method, params) => { calls.push([method, params]); return keyboard.handle(method, params); } }, changes));
  await page.poll();
  return { ...page, keyboard, asked: () => calls.filter(([method]) => method === 'bluetoothLighting').map(([, params]) => JSON.parse(JSON.stringify(params))) };
}
const pressable = (page, tab) => page.$(`panel-${tab}`).all().filter((el) => el.tag === 'button' && !el.disabled);

await check('air: the states, outcomes and replies are those of the driver', () => {
  const text = read(`${SOURCES}Hi75AppSupport/BluetoothLighting.swift`);
  const between = (from, to) => { const start = text.indexOf(from); assert.ok(start >= 0, from); return text.slice(start, text.indexOf(to, start)); };
  const keys = (part, indent) => [...part.matchAll(new RegExp(`^ {${indent}}(?:@Nullable )?public (?:let|var) (\\w+):`, 'gm'))].map((m) => m[1]).sort();
  const outcomes = [...between('enum BluetoothLightingOutcome', '\n    /// Whether').matchAll(/^ {4}case (\w+)$/gm)].map((m) => m[1]);
  assert.equal(outcomes.length, 7);
  assert.deepEqual(Object.keys(App.AIR_OUTCOMES), outcomes);
  const states = between('enum State', '\n    }').match(/case .*/g).flatMap((line) => line.slice(5).split(', ')).map((one) => (one.match(/"(\w+)"/) || [, one])[1]);
  assert.deepEqual(Object.keys(App.AIR_STATES).sort(), states.sort());
  const reply = between('struct BluetoothLightingReply', '/// When there is no reader');
  const { bluetoothLighting } = airKeyboard({ change: (k) => k.handle('bluetoothLighting', { effectId: 5 }) }).handle('wirelessState');
  assert.deepEqual(Object.keys(bluetoothLighting).sort(), keys(reply, 4));
  assert.deepEqual(Object.keys(bluetoothLighting.known).sort(), keys(reply, 8));
  assert.deepEqual(Object.keys(bluetoothLighting.last).sort(), keys(between('struct BluetoothLightingRun', '\n}'), 4));
  const known = read(`${SOURCES}Hi75AppSupport/BluetoothKnown.swift`);
  assert.ok(known.includes('Set([3, 9, 10, BluetoothBlock.linkFlagOffset, 24, 26, 27]).union(56...93)'), 'as EXPECTED_OFFSETS of the mock');
  return `${states.length} states, ${outcomes.length} outcomes`;
});

await check('air: each method has one place on the page, and the switch goes on only from the dialog', () => {
  assert.deepEqual(['labSetBluetoothLighting', 'bluetoothLightingReview', 'bluetoothLighting'].flatMap((method) => appLines(`'${method}'`)), [
    "const setBluetoothLighting = (isOn) => askReceiver('airSwitch', () => call('labSetBluetoothLighting', { isOn }));",
    "const goOnFromRead = () => askReceiver('airSwitch', () => call('bluetoothLightingReview'));",
    "const failure = await askReceiver('air', async () => { answer = await call('bluetoothLighting', wanted); }, wanted);",
  ]);
  assert.deepEqual(appLines('setBluetoothLighting('), ['if (lighting.isOn) setBluetoothLighting(false);', 'allowingAir.error = await setBluetoothLighting(true);']);
  assert.deepEqual(appLines('confirmAir'), ['async function confirmAir() {', "$('air-confirm').addEventListener('click', confirmAir);"]);
  assert.deepEqual(appLines('writeOverBluetooth('), ['if (!isRefused()) writeOverBluetooth(patch);', 'async function writeOverBluetooth(first) {']);
  assert.deepEqual(appLines('goOnFromRead').slice(1), ["const goOn = button(`air-go-on-${place}`, [icon('check'), t('air.review.goOn')], goOnFromRead);"]);
  return '3 methods';
});

await check('air: the switch asks first and says plainly what may happen, in both languages', async () => {
  const page = await openAir({ isOn: false });
  assert.match(said(page, 'wireless-what'), /Đang nối Bluetooth, chỉ xem được.*bật đổi đèn qua Bluetooth ở mục Không dây của thẻ Bàn phím/);
  assert.equal(pressable(page, 'light').length, 0);
  await page.click('tab-keyboard');
  await page.click('air-switch');
  assert.equal(page.$('air-dialog').open, true);
  const text = said(page, 'air-dialog-text');
  for (const part of [/trọn mười gói/, /trên một chiếc bàn phím, của tác giả.*lần nào cũng được xác nhận.*chưa biết ai khác.*từ máy Mac/, /nạp lại firmware.*chỉ chạy trên Windows/, /phím Fn.*đưa cài đặt đó về giá trị/, /cắm dây USB-C và khôi phục/]) assert.match(text, part);
  const { en } = Object.fromEntries(['en'].map((l) => [l, ['sent', 'measured', 'worst', 'fn', 'recover'].map((k) => T.t(`air.dialog.${k}`)[l]).join(' ')]));
  for (const part of [/all ten packets/, /used on one keyboard only, the author’s, where every change so far was confirmed/, /nobody else.*this model or from a Mac/, /only on Windows/, /Fn shortcut/, /restore a backup/]) assert.match(en, part);
  await page.click('air-cancel');
  assert.equal(page.$('air-switch').getAttribute('aria-checked'), 'false');
  await page.click('air-switch');
  await page.click('air-confirm');
  assert.deepEqual([page.$('air-dialog').open, page.$('air-switch').getAttribute('aria-checked'), page.keyboard.handle('labState', {}).bluetooth.isOn], [false, 'true', false]);
  assert.match(said(page, 'air-known'), /đọc trọn qua 2\.4G lúc/);
  await page.click('air-switch');
  assert.equal(page.$('air-switch').getAttribute('aria-checked'), 'false', 'off without a question');
  const unsaved = await openAir({ isOn: false }, { labSetBluetoothLighting: failing('file_error', T.t('mock.languageNotSaved')) });
  await unsaved.click('tab-keyboard');
  await unsaved.click('air-switch');
  await unsaved.click('air-confirm');
  assert.match(said(unsaved, 'air-dialog-error'), /Không ghi được tệp cài đặt/);
  // The experiments' switch does not open this one.
  const other = await openPage(readyKeyboard());
  await other.poll();
  assert.equal(pressable(other, 'light').length, 0);
  return '1 question';
});

await check('air: the four controls work from the settings the app knows, and nothing else on the page does', async () => {
  // The last read brought neither the effect nor its slot; the known settings have both.
  const page = await openAir({ change: (k) => { k.setWireless({ packets: [1, 9] }); k.typeKey(); } });
  assert.match(said(page, 'wireless-what'), /Đổi đèn qua Bluetooth mất vài giây.*Chế độ game.*cần dây USB-C/);
  assert.match(said(page, 'air-source'), /đọc trọn qua 2\.4G lúc/);
  assert.equal(page.$('effectId-8').getAttribute('aria-checked'), 'true');
  assert.equal(page.$('effectId-18').disabled, true);
  page.$('effectId-18').click();
  await settled();
  assert.deepEqual(page.asked(), []);
  await page.click('effectId-7');
  await page.click('brightness-2');
  await page.click('speed-1');
  await page.click('color-3');
  assert.deepEqual(page.asked(), [{ effectId: 7 }, { effectId: 7, brightness: 2 }, { effectId: 7, speed: 1 }, { effectId: 7, color: 3 }]);
  assert.deepEqual([page.keyboard.bytes()[10], page.keyboard.bytes()[70], page.keyboard.bytes()[71]], [7, 2, 0x13]);
  assert.match(said(page, 'air-outcome'), /^Đã đổi lúc .*đọc lại đúng/);
  assert.match(said(page, 'air-source'), /chính ứng dụng ghi qua Bluetooth lúc/);
  assert.equal(page.$('air-outcome').classes.has('is-ok'), true);
  assert.deepEqual([page.keyboard.writes(), page.keyboard.receiverWrites(), page.keyboard.lightingWrites()], [0, 0, 4]);
  await page.click('color-3');
  assert.equal(page.keyboard.lightingWrites(), 4, 'what is there already is not asked for');
  await page.click('tab-keyboard');
  assert.deepEqual(pressable(page, 'keyboard').map((el) => el.id), ['air-switch', 'app-menuBar', 'backups-toggle', 'lab-toggle'], 'and to switch it off');
  // Over the receiver its own switch counts.
  toReceiver(page.keyboard);
  await page.poll();
  await page.click('tab-light');
  assert.equal(pressable(page, 'light').length, 0);
  return '4 controls';
});

await check('air: what is picked during a write waits, the newest wins, and it is dropped when the write did not take', async () => {
  const page = await openAir();
  for (const id of [5, 6, 7]) page.$(`effectId-${id}`).click(); // all before the first answer
  assert.equal(page.$('effectId-7').getAttribute('aria-checked'), 'true', 'shown at once');
  assert.equal(page.$('effectId-7').disabled, false);
  assert.equal(page.asked().length, 1, 'never two at once');
  await settled();
  await settled();
  assert.deepEqual(page.asked(), [{ effectId: 5 }, { effectId: 7 }]);
  assert.equal(page.keyboard.bytes()[10], 7);
  for (const [field, value] of [['brightness', 1], ['speed', 0], ['color', 2], ['brightness', 3]]) page.$(`${field}-${value}`).click();
  await settled();
  await settled();
  assert.deepEqual(page.asked().slice(2), [{ effectId: 7, brightness: 1 }, { effectId: 7, speed: 0, color: 2, brightness: 3 }], 'put together for one effect');
  for (const outcome of ['ignores', 'vanishes', 'unheard']) {
    const one = await openAir({ change: (k) => k.setBluetoothOutcome(outcome) });
    for (const id of [5, 6]) one.$(`effectId-${id}`).click();
    await settled();
    await settled();
    assert.deepEqual(one.asked(), [{ effectId: 5 }], outcome);
    assert.equal(one.$('effectId-8').getAttribute('aria-checked'), 'true', `${outcome}: the page goes back`);
  }
  return 'one at a time';
});

await check('air: every outcome has its words, and holds and locks take the controls away', async () => {
  const ends = {
    applies: [/^Đã đổi lúc/, true], unread: [/^Đã gửi lúc .*ứng dụng chưa đọc lại được phần vừa đổi/, true], turned: [/^Lúc .*trong khi ứng dụng đọc lại.*đổi ngay trên bàn phím/, false], ignores: [/^Không đổi được lúc .*vẫn giữ cài đặt cũ/, true],
    unheard: [/^Không đổi được lúc .*dừng trước gói cuối/, true], vanishes: [/chưa rõ bàn phím đã nhận cài đặt nào/, false], corrupts: [/không giống trước khi ghi.*đã khóa/, false],
    unsaved: [/^Đã đổi lúc/, false],
  };
  for (const [outcome, [words, isFree]] of Object.entries(ends)) {
    const page = await openAir({ change: (k) => k.setBluetoothOutcome(outcome) });
    await page.click('effectId-5');
    assert.match(said(page, 'air-outcome'), words, outcome);
    assert.equal(pressable(page, 'light').length > 0, isFree, outcome);
    assert.equal(seenIn(page, 'light', 'air-source'), isFree, outcome);
    await page.click('tab-keyboard');
    assert.match(said(page, 'air-last'), words, outcome);
    assert.equal(/2\.4G|Bluetooth/.test(said(page, 'air-state')), true, outcome);
    if (outcome === 'vanishes') {
      assert.match(said(page, 'air-state'), /tạm dừng ghi\. Gạt bàn phím sang 2\.4G một lần/);
      toReceiver(page.keyboard);
      toBluetooth(page.keyboard);
      await page.poll();
      await page.click('tab-light');
      assert.ok(pressable(page, 'light').length > 0, 'the whole read released it');
      assert.equal(page.$('air-outcome').hidden, true, 'and has said more');
    }
  }
  // An unclear end, and then a byte nothing explains.
  const bad = await openAir({ change: (k) => k.setBluetoothOutcome('vanishes') });
  await bad.click('effectId-5');
  bad.keyboard.poke(100, 0x77);
  toReceiver(bad.keyboard);
  await bad.poll();
  await bad.click('tab-keyboard');
  assert.match(said(bad, 'air-strays'), /^Lần đọc trọn sau đó: 1 byte khác: byte số 100/);
  return `${Object.keys(ends).length} ends`;
});

await check('air: a new effect has its own brightness, speed and colour at once when its write has ended', async () => {
  const fields = ['brightness', 'speed', 'color'];
  const buttons = (page) => fields.flatMap((id) => page.$(id).all().filter((el) => el.tag === 'button'));
  for (const outcome of ['applies', 'unread']) {
    const page = await openAir({ change: (k) => { k.setBluetoothOutcome(outcome); k.poke(68, 2); k.poke(69, 0x13); toReceiver(k); toBluetooth(k); } });
    const before = fields.map((id) => buttons(page).filter((b) => b.id.startsWith(id) && b.getAttribute('aria-checked') === 'true').map((b) => b.id).join());
    page.$('effectId-6').click();
    assert.deepEqual(fields.map((id) => seenIn(page, 'light', id)), [true, true, true], `${outcome}: they stay while it is written`);
    assert.ok(buttons(page).every((b) => b.disabled && b.getAttribute('aria-checked') === 'false'), `${outcome}: and wait, with nobody's values`);
    for (const b of buttons(page)) b.click();
    await settled();
    assert.equal(page.asked().length, 1);
    assert.deepEqual(['brightness-2', 'speed-1', 'color-3'].map((id) => page.$(id).getAttribute('aria-checked')), ['true', 'true', 'true'], `${outcome}: ${before}`);
    assert.ok(buttons(page).every((b) => !b.disabled), outcome);
    assert.ok(seenIn(page, 'light', 'brightness'));
  }
  return '2 ends';
});

await check('air: when the keyboard has these settings already, nothing earlier is told as the result', async () => {
  const answer = read(`${SOURCES}Hi75AppSupport/BluetoothLighting.swift`).match(/struct BluetoothLightingAnswer[^{]*\{([\s\S]*?)\n\}/)[1];
  const keyboard = airKeyboard();
  const reply = keyboard.handle('bluetoothLighting', { effectId: 8 });
  assert.deepEqual(Object.keys(reply).sort(), [...answer.matchAll(/public let (\w+):/g)].map((m) => m[1]).sort());
  assert.deepEqual([reply.isUnchanged, keyboard.handle('bluetoothLighting', { effectId: 5 }).isUnchanged, keyboard.lightingWrites()], [true, false, 1]);
  // The page is behind: it shows 8, and the app knows 5 already, from a change that then failed to become 6.
  const page = await openAir({ change: (k) => { k.setBluetoothOutcome('ignores'); k.handle('bluetoothLighting', { effectId: 6 }); k.setBluetoothOutcome('applies'); } });
  assert.match(said(page, 'air-outcome'), /^Không đổi được/);
  page.keyboard.handle('bluetoothLighting', { effectId: 5 });
  page.keyboard.setBluetoothOutcome('ignores');
  page.keyboard.handle('bluetoothLighting', { effectId: 6 });
  page.keyboard.setBluetoothOutcome('applies');
  page.$('effectId-5').click();
  page.$('effectId-7').click(); // waits, and is not dropped for what became of the 6
  await settled();
  await settled();
  assert.deepEqual(page.asked(), [{ effectId: 5 }, { effectId: 7 }]);
  assert.match(said(page, 'air-outcome'), /^Đã đổi lúc/);
  const alone = await openAir({ change: (k) => { k.setBluetoothOutcome('ignores'); k.handle('bluetoothLighting', { effectId: 6 }); } });
  alone.keyboard.setBluetoothOutcome('applies');
  alone.keyboard.handle('bluetoothLighting', { effectId: 5 });
  alone.keyboard.setBluetoothOutcome('ignores');
  alone.keyboard.handle('bluetoothLighting', { effectId: 6 });
  await alone.click('effectId-5');
  assert.equal(alone.$('air-outcome').hidden, true);
  assert.equal(alone.$('effectId-5').getAttribute('aria-checked'), 'true');
  alone.keyboard.setBluetoothOutcome('applies');
  await alone.click('effectId-7');
  assert.match(said(alone, 'air-outcome'), /^Đã đổi lúc/, 'the next change is told again');
  return '1 answer';
});

await check('air: the cable ends a hold and not a lock', async () => {
  for (const [outcome, state] of [['vanishes', 'ready'], ['corruptsUnseen', 'ready'], ['corrupts', 'locked']]) {
    const keyboard = airKeyboard({ change: (k) => { k.setBluetoothOutcome(outcome); k.handle('bluetoothLighting', { effectId: 5 }); if (outcome === 'corruptsUnseen') { toReceiver(k); toBluetooth(k); } } });
    const stateNow = () => keyboard.handle('wirelessState').bluetoothLighting.state;
    assert.equal(stateNow(), { vanishes: 'held', corruptsUnseen: 'review', corrupts: 'locked' }[outcome]);
    keyboard.setConnected(true);
    keyboard.poke(101, 0x55);
    keyboard.setConnected(false);
    toReceiver(keyboard);
    toBluetooth(keyboard);
    assert.equal(stateNow(), state, outcome);
  }
  return '3 ends';
});

await check('air: without settings to write from the controls only show, and one line says what to do', async () => {
  const states = {
    none: [{ isRead: false }, /Chưa biết trọn cài đặt.*Gạt bàn phím sang 2\.4G một lần/],
    stale: [{ change: (k) => { k.poke(10, 5); k.typeKey(); } }, /đổi ngay trên bàn phím.*2\.4G một lần/],
    game_mode: [{ effectId: 18 }, /hiệu ứng 18, chế độ chơi game/],
    'no way to the cable\'s settings': [{ change: (k) => { k.setConnected(true); k.setConnected(false); toBluetooth(k); } }, /Chưa biết trọn cài đặt/],
  };
  for (const [name, [options, words]] of Object.entries(states)) {
    const page = await openAir(options);
    assert.match(said(page, 'wireless-what'), words, name);
    assert.equal(pressable(page, 'light').length, 0, name);
    assert.equal(seenIn(page, 'light', 'air-source'), name === 'game_mode', `${name}: what is not sure to be there is not shown as the settings`);
    for (const el of page.$('panel-light').all().filter((e) => e.tag === 'button')) el.click();
    await settled();
    assert.deepEqual(page.asked(), [], name);
  }
  // A change on the keyboard that shows only when the write looks: nothing is sent, and it is told.
  const page = await openAir();
  page.keyboard.poke(10, 3);
  await page.click('effectId-5');
  assert.match(said(page, 'wireless-error'), /đổi ngay trên bàn phím, hoặc.*Chưa gửi gì/);
  assert.equal(page.keyboard.lightingWrites(), 0);
  return `${Object.keys(states).length} states`;
});

await check('air: a whole read that nothing explains names the bytes on both tabs, without the lab, and one button goes on from it', async () => {
  for (const tab of ['light', 'keyboard']) {
    const page = await openAir({ change: (k) => k.setBluetoothOutcome('corruptsUnseen') });
    await page.click('effectId-5');
    assert.equal(page.$('air-review-light').hidden, true);
    toReceiver(page.keyboard);
    await page.poll();
    assert.equal(page.$('air-review-light').hidden, false, 'told on the receiver already');
    toBluetooth(page.keyboard);
    await page.poll();
    await page.click(`tab-${tab}`);
    assert.match(said(page, `air-changes-${tab}`), /^1 byte khác: byte số 100: \d+ → \d+$/);
    assert.match(said(page, `air-go-on-${tab}`), /đã xem các byte này\. Tiếp tục ghi qua Bluetooth từ cài đặt vừa đọc/);
    assert.deepEqual(pressable(page, 'light').map((el) => el.id).filter((id) => !/^(air-go-on|open-backups)-light$/.test(id)), []);
    await page.click(`air-go-on-${tab}`);
    assert.equal(page.$(`air-review-${tab}`).hidden, true);
    await page.click('tab-light');
    page.keyboard.setBluetoothOutcome('applies');
    await page.click('effectId-7');
    assert.equal(page.keyboard.lightingWrites(), 2);
    assert.equal(page.keyboard.bytes()[10], 7);
  }
  const failed = await openAir({ change: (k) => { k.setBluetoothOutcome('corruptsUnseen'); k.handle('bluetoothLighting', { effectId: 5 }); toReceiver(k); toBluetooth(k); } }, { bluetoothLightingReview: failing('bluetooth_no_journal') });
  await failed.click('air-go-on-light');
  assert.notEqual(said(failed, 'air-review-error-light'), '');
  return '2 tabs';
});

/* ---------- The tab bar, and what is not in it ---------- */

const tabBar = (page) => ['light', 'keyboard', 'shortcuts', 'lab'].filter((tab) => !page.$(`tab-${tab}`).hidden);
const settingsOf = (keyboard) => { const s = keyboard.handle('labState', {}); return { receiver: s.isOn, bluetooth: s.bluetooth.isOn, lighting: s.bluetooth.lighting.isOn }; };
const sentBy = (keyboard) => [keyboard.writes(), keyboard.receiverWrites(), keyboard.bluetoothWrites(), keyboard.lightingWrites()];
const WAYS = {
  cable: (k) => { k.setReceiver(false); k.setWireless({ isOn: false }); for (const _ of [1, 2]) k.handle('wirelessState'); k.setConnected(true); },
  receiver: toReceiver,
  bluetooth: toBluetooth,
};

await check('tabs: three, and the lab only while the one link asks for it, which allows and sends nothing', async () => {
  assert.deepEqual(appLines("'labSetShown'"), ["app.lab = await call('labSetShown', { isOn });"]);
  assert.deepEqual(appLines('showLabTab('), ['async function showLabTab(isOn) {', "$('lab-toggle').addEventListener('click', () => { if (app.lab && !isWriting()) showLabTab(!labShown()); });"]);
  for (const [way, go] of Object.entries(WAYS)) {
    const keyboard = airKeyboard({ isOn: false });
    go(keyboard);
    const page = await openPage(keyboard);
    await page.poll();
    assert.deepEqual(tabBar(page), ['light', 'keyboard', 'shortcuts'], way);
    for (const tab of ['light', 'keyboard', 'shortcuts']) {
      await page.click(`tab-${tab}`);
      const traces = page.$(`panel-${tab}`).all().filter((el) => !el.firstElementChild && /Thử nghiệm|\bLab\b/.test(el.textContent)).map((el) => el.id || el.parentElement.id);
      assert.deepEqual(traces, tab === 'keyboard' ? ['lab-toggle'] : [], `${way}, ${tab}: no other trace`);
    }
    // The arrow keys go round the three.
    const right = () => page.$('tab-shortcuts').parentElement.listeners.keydown({ key: 'ArrowRight', preventDefault() {} });
    right();
    await settled();
    assert.equal(page.$('tab-light').getAttribute('aria-selected'), 'true', way);
    const before = [settingsOf(keyboard), sentBy(keyboard), keyboard.bytes()];
    await page.click('tab-keyboard');
    const last = page.$('panel-keyboard').all().filter((el) => el.tag === 'button').at(-1);
    assert.deepEqual([last.id, page.$('lab-toggle').textContent], ['lab-toggle', 'Hiện thẻ Thử nghiệm'], `${way}: at the very end`);
    await page.click('lab-toggle');
    assert.deepEqual([tabBar(page).length, page.$('lab-toggle').textContent], [4, 'Ẩn thẻ Thử nghiệm'], way);
    await page.click('tab-lab');
    assert.notEqual(page.$('panel-lab').textContent, '', way);
    await page.click('tab-keyboard');
    await page.click('lab-toggle');
    assert.equal(tabBar(page).length, 3, way);
    assert.deepEqual([settingsOf(keyboard), sentBy(keyboard), keyboard.bytes()], before, `${way}: nothing else changed`);
  }
  const inner = calibrated(); // which hears nothing of it, unlike with `altered`
  const failed = await openPage({ ...inner, handle: (method, params) => (method === 'labSetShown' ? failing('file_error', T.t('mock.languageNotSaved'))() : inner.handle(method, params)) });
  await failed.click('tab-keyboard');
  await failed.click('lab-toggle');
  assert.deepEqual([/Không ghi được tệp cài đặt/.test(said(failed, 'lab-toggle-error')), tabBar(failed).length], [true, 3]);
  return `${Object.keys(WAYS).length} ways`;
});

await check('tabs: the experiments that write are refused while the lab is hidden, and their switch is kept', () => {
  const keyboard = readyKeyboard();
  const { block } = keyboard.handle('labState', {}).bluetooth;
  const run = () => keyboard.handle('labBluetoothRun', { experiment: 'B1', block });
  keyboard.handle('labSetShown', { isOn: false });
  assert.equal(rejection(run).code, 'bluetooth_writes_off');
  assert.equal(keyboard.bluetoothWrites(), 0);
  keyboard.handle('labSetShown', { isOn: true });
  assert.equal(settingsOf(keyboard).bluetooth, true);
  run();
  assert.equal(keyboard.bluetoothWrites(), 1, 'control');
  const other = readyKeyboard({ isOn: false });
  other.handle('labSetShown', { isOn: true });
  assert.equal(rejection(() => other.handle('labBluetoothRun', { experiment: 'B1', block })).code, 'bluetooth_writes_off', 'shown is not allowed');
  for (const params of [{}, { isOn: 1 }, { isOn: true, x: 1 }]) assert.equal(rejection(() => other.handle('labSetShown', params)).code, 'invalid_params');
  return '2 ways to be refused';
});

await check('wireless: both switches are on the keyboard tab on every way, and each asks in its own dialog', async () => {
  for (const [way, go] of Object.entries(WAYS)) {
    const keyboard = airKeyboard({ isOn: false });
    go(keyboard);
    const page = await openPage(keyboard);
    await page.poll();
    await page.click('tab-keyboard');
    assert.equal(page.$('wireless-section').hidden, false, way);
    assert.deepEqual(['lab-switch', 'air-switch'].map((id) => seenIn(page, 'keyboard', id)), [true, true], way);
    assert.deepEqual(['lab-switch', 'air-switch'].map((id) => page.$(id).disabled), [way !== 'receiver', way !== 'bluetooth'], `${way}: on only where it is used`);
    for (const id of ['lab-link', 'air-state']) assert.notEqual(said(page, id), '', `${way}: ${id}`);
    for (const [id, dialog] of [['lab-switch', 'lab-dialog'], ['air-switch', 'air-dialog']]) {
      if (page.$(id).disabled) continue;
      await page.click(id);
      assert.deepEqual([page.$(dialog).open, Object.values(settingsOf(keyboard))], [true, [false, false, false]], `${way}: asks`);
      await page.click(dialog.replace('dialog', 'confirm'));
      assert.deepEqual(settingsOf(keyboard), { receiver: way === 'receiver', bluetooth: false, lighting: way === 'bluetooth' }, `${way}: that one only`);
    }
    assert.deepEqual(sentBy(keyboard), [0, 0, 0, 0], way);
  }
  return `2 switches, ${Object.keys(WAYS).length} ways`;
});

await check('wireless: the lighting tab offers the switch only where nothing but the switch is missing, in the same dialog', async () => {
  const cases = {
    receiver: ['receiver', {}, true], bluetooth: ['bluetooth', {}, true],
    'receiver, on': ['receiver', { change: (k) => k.handle('labSetWrites', { isOn: true }) }, false],
    'bluetooth, on': ['bluetooth', { isOn: true }, false],
    'receiver, no permission': ['receiver', { change: (k) => k.setWireless({ access: 'denied' }) }, false],
    'bluetooth, no permission': ['bluetooth', { change: (k) => k.setWireless({ access: 'denied' }) }, false],
    'receiver, not calibrated': ['receiver', { change: (k) => k.setCalibrated(false) }, false],
    'bluetooth, not calibrated': ['bluetooth', { change: (k) => k.setCalibrated(false) }, false],
    'bluetooth, locked': ['bluetooth', { change: (k) => { k.handle('labSetBluetoothLighting', { isOn: true }); k.setBluetoothOutcome('corrupts'); k.handle('bluetoothLighting', { effectId: 5 }); k.handle('labSetBluetoothLighting', { isOn: false }); } }, false],
    cable: ['cable', {}, false],
  };
  for (const [name, [way, options, isOffered]] of Object.entries(cases)) {
    const keyboard = airKeyboard({ isOn: false });
    WAYS[way](keyboard);
    if (options.isOn) keyboard.handle('labSetBluetoothLighting', { isOn: true });
    if (options.change) options.change(keyboard);
    const page = await openPage(keyboard);
    await page.poll();
    const isShown = () => !page.$('wireless-bar').hidden && !page.$('wireless-allow').hidden;
    assert.equal(isShown(), isOffered, name);
    if (!isOffered) {
      const before = settingsOf(keyboard);
      page.$('wireless-allow').click(); // a stray one
      await settled();
      assert.deepEqual([page.$('lab-dialog').open || false, page.$('air-dialog').open || false, settingsOf(keyboard)], [false, false, before], name);
      continue;
    }
    assert.match(said(page, 'wireless-what'), /chỉ xem được.*hoặc bật .*mục Không dây của thẻ Bàn phím/, name);
    assert.equal(pressable(page, 'light').length, 0, name);
    const [dialog, key] = way === 'receiver' ? ['lab', 'receiver'] : ['air', 'lighting'];
    await page.click('wireless-allow');
    assert.deepEqual([page.$(`${dialog}-dialog`).open, settingsOf(keyboard)[key]], [true, false], `${name}: asks first`);
    await page.click(`${dialog}-cancel`);
    assert.equal(settingsOf(keyboard)[key], false, name);
    await page.click('wireless-allow');
    await page.click(`${dialog}-confirm`);
    await page.poll();
    assert.deepEqual([page.$(`${dialog}-dialog`).open, settingsOf(keyboard)[key], isShown()], [false, true, false], name);
    assert.ok(pressable(page, 'light').length > 0, `${name}: and the lighting can be changed`);
    assert.deepEqual(sentBy(keyboard), [0, 0, 0, 0], name);
    await page.click('tab-keyboard');
    assert.equal(isShown(), false, name);
  }
  // On the other tabs there is no such button, on or off.
  const other = await openPage(airKeyboard({ isOn: false }));
  await other.poll();
  await other.click('tab-keyboard');
  assert.deepEqual([other.$('wireless-bar').hidden, other.$('wireless-allow').hidden], [false, true]);
  return `${Object.keys(cases).length} cases`;
});

await check('backups: folded at the end of the keyboard tab, two clicks away, and open where the owner is sent there', async () => {
  for (const [way, go] of Object.entries(WAYS)) {
    const keyboard = airKeyboard();
    go(keyboard);
    const calls = [];
    const page = await openPage({ ...keyboard, handle: (method, params) => { calls.push(method); return keyboard.handle(method, params); } });
    await page.poll();
    await page.click('tab-keyboard');
    assert.deepEqual([page.$('backups-section').hidden, page.$('backups-view').hidden, page.$('backups-toggle').getAttribute('aria-expanded'), calls.includes('listBackups')], [false, true, 'false', false], way);
    await page.click('backups-toggle');
    assert.deepEqual([page.$('backups-view').hidden, page.$('backups-toggle').getAttribute('aria-expanded'), page.$('backup-list').children.length], [false, 'true', 2], `${way}: two clicks`);
    for (const id of ['backup-now', 'backup-original', 'h-colours', 'remeasure', 'raw-dump']) assert.ok(seenIn(page, 'backups', id), `${way}: ${id} is still there`);
    await page.poll();
    assert.equal(page.$('backups-view').hidden, false, `${way}: a poll does not fold it`);
    await page.click('backups-toggle');
    assert.equal(page.$('backups-view').hidden, true, way);
  }
  // Locked, and held for the owner to look at: linked from the lighting tab, and open by itself.
  for (const [outcome, state, link] of [['corrupts', 'locked', 'wireless-backups'], ['corruptsUnseen', 'review', 'open-backups-light']]) {
    const page = await openAir({ change: (k) => { k.setBluetoothOutcome(outcome); k.handle('bluetoothLighting', { effectId: 5 }); toReceiver(k); toBluetooth(k); } });
    assert.equal(page.keyboard.handle('wirelessState').bluetoothLighting.state, state, 'control');
    assert.equal(tabBar(page).length, 3, `${state}: without the lab`);
    assert.equal(page.$(link).hidden || false, false, state);
    if (state === 'review') assert.equal(page.$('air-review-light').hidden, false);
    await page.click(link);
    assert.deepEqual([page.$('tab-keyboard').getAttribute('aria-selected'), page.$('backups-view').hidden, page.document.activeElement.id], ['true', false, 'backups-toggle'], state);
    await page.click('backups-toggle');
    assert.equal(page.$('backups-view').hidden, true, `${state}: it can be closed`);
    const second = state === 'locked' ? 'open-backups-locked' : 'open-backups-keyboard';
    await page.click(second);
    assert.equal(page.$('backups-view').hidden, false, `${state}: ${second}`);
    // With the cable, as told, it is one click: the tab.
    page.keyboard.setConnected(true);
    await page.click('tab-light');
    await page.poll();
    await page.click('tab-keyboard');
    if (state === 'locked') {
      assert.equal(page.$('backups-view').hidden, false, 'on the cable, too');
      assert.equal(page.$(`restore-${listed(page.keyboard)[0].id}`).disabled, false);
    }
  }
  const fine = await openAir();
  assert.equal(fine.$('wireless-backups').hidden, true, 'control: not without a lock');
  return `${Object.keys(WAYS).length} ways, 2 states`;
});

const NEEDS_CABLE = 'Không có dây vẫn xem được danh sách. Muốn sao lưu hay khôi phục thì cắm dây USB-C.';
await check('bluetooth: the backups stay visible with the reason, a lost cable is still said, and the cable brings everything back', async () => {
  const page = await openWireless({});
  await toBackups(page);
  assert.deepEqual([page.$('backup-list').children.length, page.$('backup-original-row').children.length], [2, 1]);
  assert.equal(page.$('backup-locked').textContent, NEEDS_CABLE);
  assert.equal(page.$('colours-reason').textContent, 'Chỉ đổi được màu khi nối dây USB-C.');
  assert.match(page.$('raw-dump').textContent, /Qua Bluetooth chỉ về được một phần/);
  await page.click('tab-shortcuts');
  assert.equal(page.$('wireless-bar').hidden, true, 'the shortcuts need no keyboard');
  await toBackups(page);
  page.keyboard.setConnected(true);
  await page.poll();
  assert.deepEqual([page.$('wireless-bar').hidden, pills(page), page.$('backup-locked').hidden], [true, ['Đã nối dây', '', 'Chế độ Mac', ''], true]);
  assert.match(page.$('raw-dump').textContent, /5A A5/);
  const { id } = listed(page.keyboard)[0];
  assert.equal(page.$(`restore-${id}`).disabled, false);
  const before = page.calls.length;
  await page.poll();
  assert.ok(!page.calls.slice(before).includes('wirelessState'), 'and the wireless side is not asked while wired');

  // Pulled during a write, with Bluetooth taking over at once; and with a dialog open.
  const wired = calibrated();
  wired.setWireless({ isOn: true });
  const other = await openPage(wired);
  wired.cutCableDuring('write');
  await other.click('color-1');
  assert.equal(pills(other)[0], 'Bluetooth');
  assert.match(other.$('wireless-error').textContent, /Dây vừa rút trong lúc đang lưu/);
  const dialog = calibrated();
  dialog.setWireless({ isOn: true });
  const third = await openPage(dialog);
  await toBackups(third);
  await third.click(`restore-${listed(dialog)[0].id}`);
  assert.equal(third.$('restore-confirm').disabled, false, 'control');
  dialog.setConnected(false);
  await third.poll();
  assert.equal(third.$('restore-confirm').disabled, true);
  // Neither cable nor Bluetooth: the page from before.
  const nowhere = await openWireless({ wireless: { isOn: false } });
  assert.deepEqual([pills(nowhere)[0], nowhere.$('wireless-bar').hidden], ['Chưa nối dây', true]);
  assert.match(nowhere.$('panel-light').textContent, /Cắm dây USB-C và gạt công tắc/);
  return '3 ways between cable and Bluetooth';
});

/* ---------- The version of the app ---------- */

await check('version: its place is in the top bar, outside every tab panel, and empty until the driver answers', () => {
  const html = read('index.html');
  const place = '<p class="app-version" id="app-version"></p>';
  const [start, end] = ['<header class="topbar">', '</header>'].map((tag) => html.indexOf(tag));
  const topbar = html.slice(start, end);
  assert.ok(start > 0 && end > start && topbar.includes('<h1><span class="wordmark">LEOBOG</span> Hi75C Pro</h1>'), 'control: the top bar is found');
  assert.ok(topbar.includes(place), 'not in the top bar');
  const panels = html.split('role="tabpanel"').length - 1;
  assert.equal(panels, html.split('role="tab"').length - 1, 'control: a panel for each tab');
  assert.ok(!topbar.includes('role="tabpanel"'), 'a panel is in the top bar');
  assert.equal(html.split('app-version"').length - 1, 2, 'one element: its class and its id');
  // The page has no second place that says it: app.js writes to this one only.
  assert.deepEqual(appLines('version'), ["setText($('app-version'), app.status ? t('version', { version: app.status.version }) : '');"]);
  assert.deepEqual(Object.entries(T.TABLE).filter(([, text]) => /\bversion\b/i.test(text.en)).map(([key]) => key), ['version', 'wireless.access.updated'], 'and no other text speaks of it');
  return `1 place, ${panels} panels`;
});

await check('page: the version is that of the latest status, on every tab and in every state, and in no panel', async () => {
  const tabs = [...read('index.html').matchAll(/ id="tab-(\w+)"/g)].map((m) => m[1]);
  assert.equal(tabs.length, 4, 'control: the tabs are found');
  const reporting = (inner, version) => {
    const keyboard = {
      ...inner,
      version,
      handle(method, params) {
        if (keyboard.failing) throw { code: 'usb_error', message: 'x' };
        const reply = inner.handle(method, params);
        return method === 'status' ? { ...reply, version: keyboard.version } : reply;
      },
    };
    return keyboard;
  };
  const shows = (page, version, place) => {
    assert.equal(page.$('app-version').textContent, version && `${version} · Không chính thức`, place);
    assert.equal(page.$('app-version').hidden, false, place);
    for (const tab of tabs) assert.ok(!version || !page.$(`panel-${tab}`).textContent.includes(version), `${place}: also in ${tab}`);
  };

  // As the mock itself reports it, then two others.
  shows(await openPage(calibrated()), createMockKeyboard().handle('status').version.vi, 'the mock');
  for (const tab of tabs) {
    const keyboard = reporting(calibrated(), '7.8.9');
    const page = await openPage(keyboard);
    await toPlace(page, tab);
    shows(page, '7.8.9', tab);
    keyboard.version = '7.8.10';
    await page.poll();
    shows(page, '7.8.10', `${tab}, after a change`);
  }

  const states = {
    unplugged: (keyboard, page) => { keyboard.setConnected(false); return page.poll(); },
    'another keyboard': (keyboard, page) => { keyboard.setModel('B7'); return page.poll(); },
    busy: (keyboard, page) => { keyboard.setBusy(true); return page.poll(); },
    'status fails': (keyboard, page) => { keyboard.failing = true; return page.poll(); },
    writing: (keyboard, page) => {
      page.$('color-1').click();
      assert.equal(page.$('save-state').textContent, 'Đang lưu…', 'control: a write is on its way');
      page.look();
    },
  };
  for (const [name, act] of Object.entries(states)) {
    const keyboard = reporting(calibrated(), '7.8.9');
    const page = await openPage(keyboard);
    await act(keyboard, page);
    shows(page, '7.8.9', name);
  }
  const wizard = await openPage(reporting(createMockKeyboard(), '7.8.9'));
  assert.match(wizard.$('panel-light').textContent, /Đo bàn phím một lần/, 'control: the wizard is open');
  shows(wizard, '7.8.9', 'wizard');

  const silent = reporting(calibrated(), '7.8.9');
  silent.failing = true;
  const page = await openPage(silent);
  shows(page, '', 'no status yet');
  silent.failing = false;
  await page.poll();
  shows(page, '7.8.9', 'the first status');
  return `${tabs.length} tabs, ${Object.keys(states).length + 2} states`;
});

await check('version: no file of the page has a version number written in it', () => {
  const VERSION = /\b\d+\.\d+\.\d+\b|(?:\bv|bản|version)[\s:='"`.]{0,4}\d+\.\d+/i;
  const [line] = read(`${SOURCES}Hi75Core/Storage.swift`).match(/^ *static let version = .*$/m) || assert.fail('the version of the driver is not found');
  assert.match(line, VERSION, 'control: the pattern finds the one in the driver');
  for (const text of ['bản 0.6', "version: '0.6'", 'v0.6']) assert.match(text, VERSION, 'control');
  // The files copy-ui.sh puts in the app, by listing the folders, so that a new one is read too.
  const files = [['./', 'check.mjs'], ['../hi75c-pro/', 'check-data.mjs']].flatMap(([folder, left]) => {
    return shippedFiles(file(folder), left).map((name) => folder + name);
  });
  const found = files.flatMap((name) => read(name).replace(name.endsWith('/icons.js') ? /"d":"[^"]*"/g : /$^/, '').split('\n').flatMap((text, i) => (VERSION.test(text) ? [`${name}:${i + 1}: ${text.trim().slice(0, 80)}`] : [])));
  assert.deepEqual(found, []);
  return `${files.length} files`;
});

/* ---------- Icons ---------- */

const { ICONS } = require('./icons.js');
const PRO = file('../hi75c-pro/');

await check('icons: every one that is named is in icons.js, and none is there for nothing', () => iconsInUse(file('./'), 'check.mjs', ICONS));

await check('icons: the shortcuts page draws them the same way, and the same icon is the same drawing', () => {
  if (!existsSync(PRO)) return 'cheat sheet not present, comparison skipped';
  assert.equal(read('icon.js'), readFileSync(`${PRO}icon.js`, 'utf8'), 'the two copies of icon.js');
  const theirs = require('../hi75c-pro/icons.js').ICONS;
  const shared = Object.keys(theirs).filter((name) => Object.hasOwn(ICONS, name));
  for (const name of shared) assert.deepEqual(theirs[name], ICONS[name], name);
  const licenceOf = (text) => text.slice(0, text.indexOf('*/'));
  const licence = licenceOf(read('icons.js'));
  assert.equal(licence, licenceOf(readFileSync(`${PRO}icons.js`, 'utf8')));
  for (const part of ['ISC License', 'Lucide Contributors', 'The MIT License (MIT)', 'Cole Bemis']) assert.ok(licence.includes(part), part);
  return `${shared.length} shared of ${Object.keys(theirs).length}`;
});

await check('icons: no picture that is a character, in the pages, the texts of the driver and the guides', () => {
  const swift = readdirSync(file(SOURCES), { recursive: true }).filter((name) => name.endsWith('.swift')).map((name) => file(SOURCES + name));
  const guides = readdirSync(file('../hi75c-driver/Guides/')).map((name) => file(`../hi75c-driver/Guides/${name}`));
  assert.ok(swift.length > 10 && guides.length > 1, 'control: the files are found');
  const pages = [[file('./'), 'check.mjs'], [PRO, 'check-data.mjs']].flatMap(([folder, left]) => shippedFiles(folder, left).map((name) => folder + name));
  return pictographs([...pages, ...swift, ...guides]);
});

await check('icons: a different one for each effect, one for each level of the battery and each state of the lighting over Bluetooth', () => {
  const icons = FX.EFFECTS.map((e) => e.icon);
  assert.deepEqual(icons.filter((name, i) => !name || icons.indexOf(name) !== i), [], 'none, or one that two effects share');
  const level = (percent, isOnUSBPower = false) => App.batteryLevel({ percent, isOnUSBPower }).icon;
  assert.deepEqual([100, 70, 69, 35, 34, 15, 14, 0].map((p) => level(p)), ['full', 'full', 'medium', 'medium', 'low', 'low', 'warning', 'warning'].map((l) => `battery-${l}`));
  assert.deepEqual([level(0, true), level(100, true), level(101), level(255, true)], ['battery-charging', 'battery-charging', 'battery-warning', 'battery-warning']);
  assert.deepEqual(Object.keys(App.AIR_LEVELS).sort(), Object.keys(App.AIR_STATES).sort());
  // Written out again: which state is only told, which asks for something, and which stops writing.
  assert.deepEqual(App.AIR_LEVELS, {
    ready: 'info', none: 'attention', stale: 'attention', game_mode: 'attention', unsaved: 'attention', locked: 'stopped', held: 'stopped', review: 'stopped',
  });
  return `${icons.length} effects`;
});

await check('icons: the strip under the top bar is as loud as the state it tells, over both links', async () => {
  const LEVELS = ['info', 'attention', 'stopped'];
  const ICON_OF = { info: 'info', attention: 'triangle-alert', stopped: 'lock' };
  const levelOn = (page) => {
    const bar = page.$('wireless-bar');
    const on = LEVELS.filter((level) => bar.classes.has(`is-${level}`));
    assert.equal(on.length, 1, 'one at a time');
    assert.equal(bar.firstElementChild.getAttribute('data-name'), ICON_OF[on[0]]);
    assert.equal(bar.children.filter((el) => el.tag === 'svg').length, 1, 'one icon');
    return on[0];
  };
  for (const [state, level] of Object.entries(App.AIR_LEVELS)) {
    const inner = airKeyboard();
    const keyboard = altered(inner, { wirelessState: (r) => ({ ...r, bluetoothLighting: { ...r.bluetoothLighting, isOn: true, state } }) });
    const page = await openPage(keyboard);
    assert.equal(page.$('wireless-what').textContent, App.AIR_STATES[state].vi, 'control: the state is told');
    assert.equal(levelOn(page), level, state);
  }
  const off = await openPage(airKeyboard({ isOn: false }));
  assert.equal(levelOn(off), 'info', 'a switch that is off');
  const receiver = (change) => { const k = calibrated(); k.setConnected(false); k.setReceiver(true); return altered(k, { wirelessState: (r) => ({ ...r, ...change }) }); };
  for (const [change, level] of [[{ isWriteOn: false, isWritable: false }, 'info'], [{ isWriteOn: true, isWritable: true }, 'info'], [{ isWriteOn: true, isWritable: false }, 'attention']]) {
    assert.equal(levelOn(await openPage(receiver(change))), level, JSON.stringify(change));
  }
  return `${Object.keys(App.AIR_LEVELS).length + 4} states`;
});

/* ---------- Two languages ---------- */

const FOLDER = file('./');

// The names that are the same in both languages; a new text goes here only if it is a name, too.
const SAME_IN_BOTH = ['language.vi', 'language.en', 'connection.bluetooth', 'connection.receiver'];

await check('languages: Vietnamese is only in strings.js, whatever file of the page it is', () => strayVietnamese(FOLDER, 'check.mjs'));

await check('languages: both have the same keys and values, and no English text is Vietnamese or left as it was', () => {
  assert.equal(readFileSync(file('i18n.js'), 'utf8'), readFileSync(file('../hi75c-pro/i18n.js'), 'utf8'), 'the two copies of i18n.js');
  return parallelTable(T.TABLE, SAME_IN_BOTH);
});

await check('languages: every key the page asks for is in the table, and none is there for nothing', () => keysInUse(FOLDER, 'check.mjs', T.TABLE));

await check('languages: a key or a value that is missing fails at once, in both languages', () => failsLoudly(T));

const BUSY = failing('busy', T.t('mock.busy'));

/* ---------- The backups tab ---------- */

const KEEPER = read(`${SOURCES}Hi75Core/BackupKeeper.swift`);
const automaticLimit = () => Number((KEEPER.match(/static let automaticLimit = (\d+)/) || assert.fail('automaticLimit not found'))[1]);

await check('mock backups: kept and deleted by the rules of the driver', () => {
  const limit = automaticLimit();
  assert.equal(createMockKeyboard().handle('listBackups').automaticLimit, limit);
  // The reply has the keys of the driver's.
  const types = read(`${SOURCES}Hi75Core/ControllerTypes.swift`);
  const keysOf = (name) => {
    const [, body] = types.match(new RegExp(`public struct ${name}: [^{]*\\{([\\s\\S]*?)\\n\\}`)) || assert.fail(`${name} not found`);
    return [...body.matchAll(/^ {4}(?:@Nullable )?public (?:let|var) (\w+):/gm)].map((m) => m[1]).sort();
  };
  const reply = createMockKeyboard().handle('listBackups');
  assert.ok(keysOf('BackupReply').includes('createdAt'), 'control');
  assert.deepEqual([reply, reply.original, reply.backups[0]].map((r) => Object.keys(r).sort()), ['BackupListReply', 'OriginalBackupReply', 'BackupReply'].map(keysOf));

  const automatic = (list) => list.filter((b) => !b.isManual);
  for (const way of ['well', 'badly', 'lost']) {
    const keyboard = calibrated();
    keyboard.setBackups(true, 200);
    const { original, backups } = keyboard.handle('listBackups');
    assert.equal(original.id, backups.at(-1).id, 'the oldest');
    assert.ok(automatic(backups).length > limit + 50 && backups.length - automatic(backups).length === 5, 'control');
    // Looking, making one by hand, and a write that is refused delete nothing.
    keyboard.handle('backUpNow');
    rejection(() => keyboard.handle('setLighting', { effectId: 99 }));
    assert.equal(listed(keyboard).length, backups.length + 1);
    if (way === 'badly') keyboard.setFailVerification(true);
    if (way === 'lost') keyboard.loseOriginal();
    const before = listed(keyboard);
    const work = () => keyboard.handle('setSleepTimer', { value: 9 });
    if (way === 'badly') rejection(work); else work();
    const after = listed(keyboard);
    if (way === 'lost') {
      assert.equal(after.length, before.length + 1, 'without the original nothing is deleted');
      assert.deepEqual(keyboard.handle('listBackups').original, { ...original, state: 'missing' });
      continue;
    }
    const kept = new Set([after[0].id, ...automatic(before).slice(0, limit - 1).map((b) => b.id), ...before.filter((b) => b.isManual).map((b) => b.id), original.id]);
    assert.deepEqual(after.map((b) => b.id), [after[0], ...before].map((b) => b.id).filter((id) => kept.has(id)));
    assert.deepEqual(keyboard.handle('listBackups').original, original);
  }
  return `the newest ${limit}, 3 ways`;
});

await check('page: the original stands on top with what it is, by hand is marked, older ones unfold, and each can be restored', async () => {
  const keyboard = calibrated();
  keyboard.setBackups(true, 110);
  const { backups, original } = keyboard.handle('listBackups');
  const page = await openPage(keyboard);
  await toBackups(page);
  const rowsOf = (id) => page.$(id).children;
  const idsIn = (id) => rowsOf(id).flatMap((row) => row.all().map((el) => el.id).filter((i) => /^restore-/.test(i || '')));
  const others = backups.filter((b) => b.id !== original.id);
  const buttonsFor = (list) => list.filter((b) => !b.selfTestState).map((b) => `restore-${b.id}`);

  assert.equal(page.$('backup-original').hidden, false);
  assert.match(page.$('backup-original').textContent, /^Bản gốc.*trước khi ứng dụng ghi lần đầu, không phải cài đặt lúc xuất xưởng/);
  assert.deepEqual(idsIn('backup-original-row'), [`restore-${original.id}`]);
  assert.ok(!idsIn('backup-list').includes(`restore-${original.id}`), 'and only there');
  const panel = page.$('backups-view').textContent;
  assert.ok(panel.indexOf('Bản gốc') < panel.indexOf(rowsOf('backup-list')[0].textContent), 'above the others');
  assert.match(page.$('backup-rule').textContent, new RegExp(`luôn giữ bản gốc.*giữ ${automaticLimit()} bản mới nhất`));

  assert.equal(rowsOf('backup-list').length, 20);
  assert.deepEqual(idsIn('backup-list'), buttonsFor(others.slice(0, 20)));
  const toggle = page.$('backup-older');
  const shown = () => [page.$('backup-older-list').hidden, toggle.getAttribute('aria-expanded'), toggle.textContent];
  assert.deepEqual(shown(), [true, 'false', `Xem ${others.length - 20} bản cũ hơn`]);
  await page.click('backup-older');
  assert.deepEqual(shown(), [false, 'true', 'Ẩn các bản cũ hơn']);
  assert.deepEqual(idsIn('backup-older-list'), buttonsFor(others.slice(20)), 'every one');
  await page.poll();
  assert.equal(page.$('backup-older-list').hidden, false, 'a poll does not fold them again');

  const rows = [...rowsOf('backup-original-row'), ...rowsOf('backup-list'), ...rowsOf('backup-older-list')];
  const byHand = [backups.find((b) => b.id === original.id), ...others].map((b) => b.isManual);
  assert.deepEqual(rows.map((row) => row.textContent.includes('Luôn giữ')), byHand);
  assert.ok(byHand.filter(Boolean).length === 3, 'control: some are');

  // An old one, and the original, by the usual dialog.
  for (const id of [others.at(-2).id, original.id]) {
    await page.click(`restore-${id}`);
    assert.equal(page.$('restore-dialog').open, true);
    await page.click('restore-confirm');
    assert.equal(page.$('restore-dialog').open, false);
    assert.match(page.$('restore-state').textContent, /^Đã khôi phục bản lúc/);
  }
  assert.deepEqual(idsIn('backup-original-row'), [`restore-${original.id}`], 'the same one after two writes');
  await page.click('backup-older');
  assert.equal(shown()[0], true);
  return `${rows.length} rows, ${byHand.filter(Boolean).length} by hand`;
});

await check('page: a backup by the button: said while it runs, when it is there and when it failed; never without the cable', async () => {
  const keyboard = counting(calibrated());
  const page = await openPage(keyboard);
  await toBackups(page);
  const before = listed(keyboard).length;
  page.$('backup-now').click();
  page.look();
  assert.equal(page.$('restore-state').textContent, 'Đang đọc bàn phím và lưu lại…');
  const isLocked = () => page.$('backups-view').all().filter((el) => /^restore-mock|^backup-now$/.test(el.id || '')).map((el) => el.disabled);
  assert.ok(isLocked().length === 3 && isLocked().every(Boolean));
  page.$('backup-now').click(); // twice is once
  await settled();
  assert.match(page.$('restore-state').textContent, /^Đã sao lưu, lúc/);
  assert.equal(listed(keyboard).length, before + 1);
  assert.ok(isLocked().length === 4 && !isLocked().some(Boolean));
  assert.match(page.$('backup-list').children[0].textContent, /Sao lưu thủ công.*Luôn giữ/);
  assert.equal(keyboard.writes(), 0);

  keyboard.setFailBackup(true);
  await page.click('backup-now');
  assert.equal(page.$('backup-error').textContent, 'Chưa sao lưu được. Không ghi được bản sao lưu.');
  assert.equal(page.$('restore-state').textContent, '');
  await page.click('tab-light');
  await toBackups(page);
  assert.equal(page.$('backup-error').hidden, true, 'it has been read');
  keyboard.setFailBackup(false);
  await page.click('backup-now');
  await page.click(`restore-${listed(keyboard)[1].id}`);
  await page.click('restore-confirm');
  assert.match(page.$('restore-state').textContent, /^Đã khôi phục/, 'the later of the two');
  return '1 saved, 1 failed';
});

await check('page: without a keyboard the backups can be read and nothing can be done, and the cable brings it all back', async () => {
  for (const receiver of [false, true]) {
    const inner = calibrated();
    inner.setBackups(true, 40);
    inner.setConnected(false);
    inner.setReceiver(receiver);
    const calls = [];
    const page = await openPage({ ...inner, handle: (method, params) => { calls.push(method); return inner.handle(method, params); } });
    await toBackups(page);
    assert.equal(page.$('connection').textContent, receiver ? '2.4G' : 'Chưa nối dây', 'control');
    assert.equal(page.$('backup-list').children.length, 20);
    assert.equal(page.$('backup-original').hidden, false);
    assert.equal(page.$('backup-locked').textContent, NEEDS_CABLE);
    assert.equal(page.$('raw-dump').textContent, 'Cắm dây USB-C để đọc.');
    await page.click('backup-older');
    assert.equal(page.$('backup-older-list').children.length, 22);
    const controls = page.$('backups-view').all().filter((el) => el.tag === 'button');
    for (const el of controls) {
      assert.equal(el.disabled, !['backup-older', 'backups-setup'].includes(el.id), el.id);
      if (el.id === 'backup-now') el.click(); // a stray one
    }
    assert.ok(controls.filter((el) => /^restore-mock/.test(el.id)).length > 40, 'control: the older ones, too');
    assert.deepEqual([...new Set(calls)].sort(), ['appState', 'labState', 'listBackups', 'status', 'wirelessState'], 'nothing else is asked');
    inner.setConnected(true);
    await page.poll();
    assert.deepEqual([page.$('backup-now').disabled, page.$('backup-locked').hidden, page.$('backup-older-list').hidden], [false, true, false]);
    assert.match(page.$('raw-dump').textContent, /5A A5/);
  }
  // Another model on the cable: its settings are not those in the list.
  const other = calibrated();
  other.setModel('B7');
  const page = await openPage(other);
  await toBackups(page);
  assert.equal(seenIn(page, 'backups', 'backup-list'), false);
  return '2 ways, 1 other model';
});

await check('page: every state the original can be in is said, and nothing is shown in its place', async () => {
  const [, cases] = read(`${SOURCES}Hi75Core/ControllerTypes.swift`).match(/struct OriginalBackupReply[\s\S]*?enum State: [^{]*\{ case ([\w, ]+) \}/) || assert.fail('State not found');
  const ways = {
    none: [(k) => k.setBackups(false), ''],
    saved: [() => {}, ''],
    missing: [(k) => k.loseOriginal(), /^Không còn thấy bản gốc, lưu lúc .*\d.*không lấy bản khác thay vào, và tạm thời không xóa/],
    damaged: [(k) => k.setOriginalDamaged(true), /^Bản gốc bị hỏng.*không lấy bản khác thay vào, và tạm thời không xóa/],
  };
  assert.deepEqual(Object.keys(ways), cases.split(', '));
  for (const [state, [prepare, words]] of Object.entries(ways)) {
    const keyboard = calibrated();
    prepare(keyboard);
    const page = await openPage(keyboard);
    await toBackups(page);
    assert.equal(keyboard.handle('listBackups').original.state, state, 'control');
    assert.equal(page.$('backup-original').hidden, state !== 'saved', state);
    assert.match(page.$('backup-original-error').textContent, words || /^$/, state);
    assert.equal(page.$('backup-original-error').hidden, !words, state);
    assert.equal(page.$('backup-list').children.length, { none: 0, damaged: 3 }[state] ?? 2, state);
  }
  return `${Object.keys(ways).length} states`;
});

await check('languages: the states no other check opens', async () => {
  let count = 0;
  const open = async (keyboard, tab, options) => {
    count += 1;
    const page = await openPage(keyboard, options);
    if (tab) await toPlace(page, tab);
    return page;
  };
  const says = (page, tab, pattern) => assert.match(page.$(tab === 'backups' ? 'backups-view' : `panel-${tab}`).textContent, pattern);

  // Before the first reply, and replies that lack something
  says(await open(altered(calibrated(), { status: BUSY })), 'light', /Đang tìm bàn phím/);
  for (const [tab, waits, fails] of [['light', /Đang đọc cài đặt đèn/, /Chưa đọc được cài đặt đèn/], ['keyboard', /Đang đọc cài đặt bàn phím/, /Chưa đọc được cài đặt bàn phím/]]) {
    says(await open(altered(calibrated(), { readState: BUSY }), tab), tab, waits);
    says(await open(altered(calibrated(), { readState: failing('usb_error') }), tab), tab, fails);
  }
  says(await open(altered(calibrated(), { readState: (r) => ({ ...r, slots: null }) })), 'light', /cài đặt của từng hiệu ứng/);
  says(await open(altered(calibrated(), { status: (r) => ({ ...r, model: null }) })), 'light', /Chưa nhận ra bàn phím này/);
  says(await open(altered(calibrated(), { status: (r) => ({ ...r, connection: 'none', dongle: true }), wirelessState: (r) => r })), 'light', /Đầu thu 2\.4G đang cắm/);
  for (const answer of ['boom', undefined, '{"code":1}']) {
    const native = createNativeBridge({ postMessage: async () => { throw new Error(answer); } });
    const error = await native.call('status').catch((e) => e);
    says(await open(altered(calibrated(), { status: () => { throw error; } })), 'light', /lỗi không rõ/);
  }
  const garbled = await createNativeBridge({ postMessage: async () => 'not json' }).call('status').catch((e) => e);
  says(await open(altered(calibrated(), { status: () => { throw garbled; } })), 'light', /dữ liệu không đọc được/);

  // Lighting: which end is faster, and a level above the calibrated one
  for (const [to, faster] of [[0x37, /Chậm.*Nhanh/], [0x17, /Nhanh.*Chậm/]]) {
    const keyboard = createMockKeyboard();
    keyboard.handle('calibrationSave', { ...evidenceFor(58), ...speedFor(58, to) });
    const page = await open(keyboard);
    says(page, 'light', faster);
    await toBackups(page);
    assert.match(page.$('calibration-facts').textContent, /chạy nhanh hơn/);
  }
  const bright = calibrated();
  bright.poke(72, 7);
  says(await open(bright), 'light', /sáng hơn mức cao nhất đã đo/);

  // Backups: none, not loaded yet, many, from a time and an effect that make no sense, and one with a reason of an older version
  const replying = (backups) => ({ listBackups: (reply) => ({ ...reply, backups, original: { state: 'none', id: null, createdAt: null } }) });
  says(await open(altered(calibrated(), replying([])), 'backups'), 'backups', /Chưa có bản sao lưu nào/);
  says(await open(altered(calibrated(), { listBackups: BUSY }), 'backups'), 'backups', /Đang tải danh sách/);
  const one = listed(calibrated())[0];
  const many = Array.from({ length: 25 }, (_, i) => ({ ...one, id: `b${i}` }));
  says(await open(altered(calibrated(), replying(many)), 'backups'), 'backups', /Xem 5 bản cũ hơn/);
  const mine = 'Một lý do tự ghi';
  const strange = { ...one, createdAt: 'x', effectId: 99, reason: { vi: mine, en: mine } };
  const odd = await open(altered(calibrated(), { ...replying([strange]), readState: failing('usb_error') }), 'backups', { ours: [mine] });
  says(odd, 'backups', /Không rõ ngày.*Một lý do tự ghi.*99 · Không có trong danh sách/);
  await odd.click(`restore-${strange.id}`);
  assert.match(odd.$('restore-text').textContent, /đang có trong bàn phím sẽ bị ghi đè/, 'without the effect of now');
  odd.$('restore-confirm').click();
  assert.equal(odd.$('restore-confirm').textContent, 'Đang ghi…');
  odd.look();

  // Bluetooth: what the strip can say
  const strips = [
    [{ lastRead: 'none', isReading: false }, /Sẽ đọc khi bạn ngừng gõ/], [{ lastRead: 'failed' }, /Chưa mở được bàn phím/],
    [{ battery: null, config: null }, /Vừa đọc/], [{ battery: null }, /pin không về tới máy/], [{ isReading: true }, /Đang đọc…/],
  ];
  for (const [change, said] of strips) {
    count += 1;
    assert.match((await openWireless({ reply: (r) => ({ ...r, ...change }) })).$('wireless-read').textContent, said);
  }
  for (const [percent, said] of [[50, 'Pin 50%, có nguồn USB'], [200, 'Pin không rõ (số 200)']]) {
    count += 1;
    assert.equal((await openWireless({ wireless: { percent, flags: 0x11 } })).$('battery').textContent, said);
  }

  // The shortcuts tab without its page, as in the simulation
  const alone = await open(calibrated(), null, { mock: { mountPanel() {} } });
  await alone.click('tab-shortcuts');
  says(alone, 'shortcuts', /Đang mở bảng phím tắt/);
  alone.window.document.head.children[0].listeners.error();
  await new Promise((resolve) => { setTimeout(resolve, 5); });
  says(alone, 'shortcuts', /Bản mô phỏng không kèm trang này/);
  alone.look();
  return `${count} pages`;
});

await check('languages: the calibration wizard, every step and every thing it can say', async () => {
  const keyboard = createMockKeyboard();
  let change = {};
  const page = await openPage({ ...keyboard, handle: (method, params) => { const reply = keyboard.handle(method, params); return change[method] ? change[method](reply) : reply; } });
  const error = () => page.$('wizard-error').textContent;
  const press = async (arrow) => { keyboard.pressFn(arrow); await page.poll(500); };
  const step = (id) => assert.match(page.$(`step-${id}`).className, /is-current/, id);
  await page.poll(500);
  step('brightness');
  change = { calibrationAnalyze: (r) => ({ ...r, ok: false, message: null }) };
  await press('up');
  assert.match(error(), /Chưa nhận ra thay đổi/);
  change = { calibrationAnalyze: (r) => ({ ...r, slotBase: null }) };
  await press('up');
  assert.match(error(), /Chưa đủ rõ/);
  change = {};
  await press('up');
  step('max');
  const [effect, level] = [keyboard.bytes()[FX.EFFECT_OFFSET], 72];
  for (const [value, said] of [[12, /cao hơn mức/], [0, /đang ở mức 0/], [1, /lúc nãy đã có mức 3/]]) {
    keyboard.poke(level, value);
    await page.poll(500);
    await page.click('wizard-done');
    assert.match(error(), said);
  }
  keyboard.poke(level, 4);
  await page.click('wizard-done');
  step('speed');
  await page.poll(500);
  change = { calibrationAnalyze: (r) => ({ ...r, slotBase: 64 }) };
  await press('right');
  assert.match(error(), /không khớp với bước 1/);
  change = { calibrationSave: BUSY };
  page.$('wizard-skip').click();
  page.look();
  assert.match(page.$('wizard-progress').textContent, /Đang lưu kết quả đo/);
  await new Promise((resolve) => { setTimeout(resolve, 5); });
  page.look();
  assert.match(page.$('wizard-progress').textContent, /Chưa lưu được kết quả đo/);
  assert.equal(page.$('wizard-retry-save').hidden, false);
  change = {};
  await page.click('wizard-retry-save');
  assert.match(page.$('panel-light').textContent, /Sao lấp lánh/, 'control: calibrated');

  // Again, by choice; the effect changes on the way.
  await toBackups(page);
  await page.click('remeasure');
  assert.equal(page.$('wizard-cancel').textContent, 'Thôi, giữ kết quả cũ');
  await page.poll(500);
  await press('down');
  step('max');
  keyboard.poke(FX.EFFECT_OFFSET, effect + 2);
  await page.click('wizard-done');
  step('brightness');
  assert.match(error(), /Hiệu ứng đèn vừa đổi nên phải đo lại/);
  return '3 steps, 2 rounds';
});

await check('languages: a switch changes what is on screen at once, is handed on and keeps what the user was doing', async () => {
  const keyboard = counting(calibrated(2));
  const page = await openPage(keyboard, { isWalked: false });
  const pressed = () => T.LANGUAGES.filter((l) => page.$(`lang-${l}`).attributes['aria-pressed'] === 'true');
  assert.deepEqual([page.shown(), pressed(), page.$('lang-vi').textContent, page.$('lang-en').textContent], ['vi', ['vi'], 'Tiếng Việt', 'English']);
  await page.click('color-0');
  drag(page, '#123456');
  await page.click('lang-vi'); // already
  assert.deepEqual(keyboard.calls.filter(([m]) => m === 'setLanguage'), []);
  const before = page.texts().filter(([, text]) => hasVietnamese(text)).length;
  assert.ok(before > 50, `control: ${before} texts in Vietnamese`);
  page.$('lang-en').click(); // and no waiting for the reply
  assert.deepEqual([page.shown(), pressed(), page.$('tab-light').textContent, page.$('effect-title').textContent], ['en', ['en'], 'Lighting', 'Breathe']);
  assert.deepEqual(page.texts().filter(([where, text]) => where !== '#lang-vi' && hasVietnamese(text)), []);
  assert.equal(page.$('colour-input').value, '#123456', 'the color that is not saved yet');
  assert.equal(page.$('colour-save').disabled, false);
  await page.poll();
  assert.deepEqual(keyboard.calls.filter(([m]) => m === 'setLanguage'), [['setLanguage', { language: 'en' }]]);
  assert.equal(keyboard.savedLanguage(), 'en');

  // An error from before the switch, a dialog, and a choice that cannot be saved
  keyboard.setFailVerification(true);
  await page.click('color-1');
  assert.match(page.$('error-color').textContent, /^Not saved\. The keyboard did not keep/);
  await page.click('lang-vi');
  assert.match(page.$('error-color').textContent, /^Chưa lưu\. Bàn phím không giữ đúng/);
  await toBackups(page);
  await page.click(`restore-${listed(keyboard)[0].id}`);
  await page.click('restore-confirm');
  assert.match(page.$('restore-error').textContent, /^Chưa khôi phục\. /);
  keyboard.setFailLanguage(true);
  await page.click('lang-en');
  assert.match(page.$('restore-error').textContent, /^Not restored\. /);
  assert.match(page.$('restore-text').textContent, /^All settings now in the keyboard \(currently effect 2 · Breathe\)/);
  assert.match(page.$('backup-list').textContent, /Before changing the brightness/);
  assert.match(page.$('busy-note').textContent, /^The language could not be saved for next time\. /);
  assert.equal(page.shown(), 'en', 'it is used all the same');
  await page.click('lang-vi');
  assert.match(page.$('busy-note').textContent, /^Chưa nhớ được ngôn ngữ/);
  await page.click('tab-keyboard');
  assert.equal(page.$('busy-note').hidden, true, 'and it goes away');

  const code = (params) => rejection(() => keyboard.handle('setLanguage', params)).code;
  for (const params of [{}, { language: 'fr' }, { language: 'vi', x: 1 }]) assert.equal(code(params), 'invalid_params');
  return `${before} texts, 6 switches`;
});

await check('languages: the first one is that of the address, and the shortcuts page is opened and kept in the same one', async () => {
  const page = await openPage(calibrated(), { language: 'en', isWalked: false });
  assert.deepEqual([page.shown(), page.$('backups-toggle').textContent], ['en', 'Backups and restore']);
  await page.click('tab-shortcuts');
  const frame = page.$('shortcuts-frame');
  assert.deepEqual([frame.attributes.src, frame.attributes.title], ['shortcuts/index.html?lang=en', 'Fn shortcuts of the Hi75C Pro']);
  await page.click('lang-vi'); // before it has loaded
  const told = [];
  frame.contentWindow = { HI75Shortcuts: { setLanguage: (l) => told.push(l) } };
  frame.listeners.load();
  await page.click('lang-en');
  assert.deepEqual(told, ['vi', 'en']);
  assert.equal(page.$('shortcuts-frame'), frame, 'the same frame, with what was selected in it');
  assert.equal(frame.attributes.title, 'Fn shortcuts of the Hi75C Pro');
  assert.match(read('../hi75c-pro/app.js'), /window\.HI75Shortcuts = \{\n\s*setLanguage\(language\)/, 'the other side');
  const html = read('index.html');
  const topbar = html.slice(html.indexOf('<header'), html.indexOf('</header>'));
  for (const l of T.LANGUAGES) assert.match(topbar, new RegExp(`id="lang-${l}" lang="${l}"`), 'in the top bar, so on every tab');
  return '2 languages';
});

/* ---------- Setup guide ---------- */

// The address the app would open the page with; the other side is AppOrigin.start(in:setup:).
const searchFor = ({ step, isComplete } = { step: null, isComplete: false }) => (step || !isComplete ? `&${isComplete ? 'setupAgain' : 'setup'}=${step || 'welcome'}` : '');

/* A page with the guide open at a step. `change` alters the mock before the page opens, `after` once
   it is open. All calls are recorded. */
async function openSetup(step, { isNew = true, isComplete = false, change = () => {}, changes = {}, after = () => {}, ...options } = {}) {
  const inner = createMockKeyboard({ isNew });
  change(inner);
  const keyboard = altered(counting(inner), changes);
  const page = await openPage(keyboard, { search: searchFor({ step, isComplete }), ...options });
  const shown = { ...page, calls: keyboard.calls, keyboard: inner };
  await after(shown);
  return shown;
}
const stateShown = (page) => `${page.$('setup').getAttribute('data-step')}.${page.$('setup').getAttribute('data-state')}`;
const marks = (page) => Object.fromEntries(Setup.STEPS.map((step) => [step, page.$(`setup-go-${step}`).parentElement.className.match(/is-(\w+)/)[1]]));
const buttonsOf = (page) => page.$('setup').all().filter((el) => el.tag === 'button');
const called = (page, method) => page.calls.filter(([m]) => m === method).length;
const onBluetooth = (access) => (keyboard) => { keyboard.setConnected(false); keyboard.setWireless({ isOn: true, access }); };

// How to get into every state of every step. A state without a line here fails the check below.
const SETUP_WAYS = {
  welcome: { intro: {} },
  connect: {
    looking: { changes: { status: BUSY } },
    failed: { changes: { status: failing('usb_error') } },
    missing: { change: (k) => k.setConnected(false) },
    receiver: { change: (k) => { k.setConnected(false); k.setReceiver(true); } },
    bluetooth: { change: onBluetooth('granted'), after: (page) => page.poll() },
    unknown: { changes: { status: (r) => ({ ...r, model: null }) } },
    other: { change: (k) => k.setModel('B7') },
    found: {},
  },
  calibrate: {
    looking: { changes: { status: BUSY } },
    cable: { change: (k) => k.setConnected(false) },
    intro: {},
    running: { after: (page) => page.click('setup-measure') },
    done: { change: (k) => k.setCalibrated(true) },
  },
  backup: {
    looking: { changes: { status: BUSY } },
    cable: { change: (k) => k.setConnected(false) },
    none: {},
    saving: { after: (page) => { page.$('setup-backup').click(); page.look(); }, isMoment: true },
    failed: { change: (k) => k.setFailBackup(true), after: (page) => page.click('setup-backup') },
    saved: { after: (page) => page.click('setup-backup') },
    existing: { isNew: false },
  },
  bluetooth: {
    looking: { changes: { status: BUSY } },
    cable: {},
    waiting: { change: (k) => k.setConnected(false) },
    ask: { change: onBluetooth('not_determined') },
    denied: { change: onBluetooth('denied') },
    granted: { change: onBluetooth('granted') },
  },
  ready: {
    looking: { changes: { status: BUSY } },
    partial: {},
    complete: { isNew: false, change: (k) => { k.setCalibrated(true); onBluetooth('granted')(k); } },
  },
};
const allSetupStates = Object.entries(Setup.STATES).flatMap(([step, states]) => states.map((state) => [step, state]));

await check('setup: the steps are those of the driver, in the same order, and nothing is there for only some of them', () => {
  const source = read(`${SOURCES}Hi75Core/Preferences.swift`);
  const [, cases] = source.match(/enum SetupStep: [^{]*\{ case ([\w, ]+) \}/) || assert.fail('SetupStep not found');
  assert.deepEqual(Setup.STEPS, cases.split(', '));
  assert.deepEqual(Object.keys(Setup.STATES), Setup.STEPS);
  assert.deepEqual(Object.keys(SETUP_WAYS), Setup.STEPS);
  for (const step of Setup.STEPS) assert.deepEqual(Object.keys(SETUP_WAYS[step]), Setup.STATES[step], `${step}: every state is opened below`);
  // Every state is reachable by facts, and no others are: all combinations of them.
  const names = ['hasFailed', 'hasStatus', 'isUsable', 'isWired', 'isReceiverIn', 'isOnBluetooth', 'hasAccess', 'wasConnected', 'isMeasuring', 'isCalibrated'];
  const reached = Object.fromEntries(Setup.STEPS.map((step) => [step, new Set()]));
  for (let bits = 0; bits < 2 ** names.length; bits += 1) {
    const flags = Object.fromEntries(names.map((name, i) => [name, Boolean(bits & (1 << i))]));
    for (const [model, access, backup, backups] of [[null, 'not_determined', null, 0], ['B7', 'denied', 'saving', 0], ['A3', 'granted', 'saved', 1], ['A3', null, 'failed', 0], ['A3', null, null, 2]]) {
      const facts = { ...flags, model, access, backup, backups };
      for (const step of Setup.STEPS) reached[step].add(Setup.stateOf(step, facts));
    }
  }
  for (const step of Setup.STEPS) assert.deepEqual([...reached[step]].sort(), Setup.STATES[step].slice().sort(), step);
  return `${Setup.STEPS.length} steps, ${allSetupStates.length} states`;
});

await check('setup: every step in every state, in both languages: one place in the list, a title, a status and a way on', async () => {
  for (const [step, state] of allSetupStates) {
    const where = `${step}.${state}`;
    const { isMoment, ...way } = SETUP_WAYS[step][state];
    const page = await openSetup(step, way);
    if (isMoment) await settled();
    else assert.equal(stateShown(page), where);
    assert.deepEqual([page.$('setup').hidden, page.$('panels').hidden, page.$('tabs').hidden, page.$('wireless-bar').hidden, page.$('os-mode').textContent], [false, true, true, true, ''], where);
    const current = Setup.STEPS.filter((s) => page.$(`setup-go-${s}`).getAttribute('aria-current') === 'step');
    assert.deepEqual(current, [step], `${where}: aria-current`);
    assert.ok(page.$('setup-title').textContent, `${where}: a title`);
    if (step !== 'welcome' && state !== 'running') assert.ok(page.$('setup-status').textContent, `${where}: a status`);
    const buttons = buttonsOf(page);
    assert.ok(buttons.some((b) => b.id === 'setup-later' && !b.disabled), `${where}: it can be put off`);
    assert.equal(buttons.some((b) => b.id === 'setup-back'), step !== 'welcome', `${where}: back`);
    // Nobody is stuck: something other than the list leads on.
    assert.ok(buttons.some((b) => !b.disabled && /^setup-(next|skip|finish|keep)$/.test(b.id)) || ['looking', 'saving'].includes(state), `${where}: a way on`);
    assert.ok(buttons.filter((b) => b.className.includes('btn-main') && b.id !== 'wizard-done').length <= 1, `${where}: one main action`);
    assert.equal(new Set(buttons.map((b) => b.id)).size, buttons.length, `${where}: no id twice`);
  }
  return `${allSetupStates.length} states`;
});

await check('setup: the moment of saving a backup is shown', async () => {
  const page = await openSetup('backup');
  page.$('setup-backup').click();
  assert.equal(stateShown(page), 'backup.saving');
  assert.equal(page.$('setup-waiting').disabled, true);
  page.look();
  await settled();
});

/* The enumeration: whatever button anybody adds to a state is pressed here, and it must not reach
   the keyboard, nor ask for the permission, unless it is the one button that is for it. */
await check('setup: no button of any state writes to the keyboard, and each request to the app has its own button', async () => {
  const purpose = { wirelessAskForAccess: ['setup-ask'], wirelessOpenSettings: ['setup-settings'], reopenApp: ['setup-reopen'], backUpNow: ['setup-backup'], setLanguage: ['setup-lang-vi', 'setup-lang-en'] };
  const harmless = ['status', 'wirelessState', 'saveSetup', 'snapshot', 'calibrationAnalyze', 'calibrationSave', 'listBackups', 'readState', 'pageBusy', 'appState'];
  const seen = new Set();
  let pressed = 0;
  for (const [step, state] of allSetupStates) {
    const { isMoment, ...way } = SETUP_WAYS[step][state];
    const open = async () => { const page = await openSetup(step, { ...way, isWalked: false }); if (isMoment) await settled(); return page; };
    for (const { id, disabled } of buttonsOf(await open()).map((b) => ({ id: b.id, disabled: b.disabled }))) {
      if (disabled) continue;
      const page = await open();
      const before = [page.keyboard.bytes(), page.keyboard.paletteBytes(), page.calls.length];
      await page.click(id);
      if (page.$('setup').hidden === false) await page.poll();
      pressed += 1;
      const made = [...new Set(page.calls.slice(before[2]).map(([method]) => method))];
      for (const method of made.filter((m) => !harmless.includes(m))) {
        assert.ok(purpose[method] && purpose[method].includes(id), `${step}.${state}: ${id} calls ${method}`);
        seen.add(method);
      }
      assert.deepEqual([page.keyboard.writes(), page.keyboard.bytes(), page.keyboard.paletteBytes()], [0, before[0], before[1]], `${step}.${state}: ${id} wrote`);
    }
  }
  assert.deepEqual([...seen].sort(), Object.keys(purpose).sort(), 'control: each of these was made by its button');
  assert.ok(pressed > allSetupStates.length * 6, `control: ${pressed}`);
  return `${pressed} presses in ${allSetupStates.length} states`;
});

// From the first launch to the end by the cable, every step done.
async function walkThrough(page) {
  const { keyboard } = page;
  await page.click('setup-next');
  assert.equal(stateShown(page), 'connect.found');
  await page.click('setup-next');
  await page.click('setup-measure');
  await page.poll(500);
  for (const press of ['up', null, 'right']) {
    if (press) { keyboard.pressFn(press); await page.poll(500); } else {
      for (let i = 0; i < 5; i += 1) keyboard.pressFn('up');
      await page.click('wizard-done');
      await page.poll(500);
    }
  }
  assert.equal(stateShown(page), 'calibrate.done');
  await page.click('setup-next');
  await page.click('setup-backup');
  assert.equal(stateShown(page), 'backup.saved');
  await page.click('setup-next');
}

await check('setup: a complete walk, with every branch, writes nothing to the keyboard and asks once, when asked to', async () => {
  const page = await openSetup('welcome');
  const { keyboard } = page;
  await walkThrough(page);
  assert.equal(stateShown(page), 'bluetooth.cable');
  onBluetooth('not_determined')(keyboard);
  await page.poll();
  assert.equal(stateShown(page), 'bluetooth.ask');
  assert.deepEqual([keyboard.accessAsked(), called(page, 'wirelessAskForAccess')], [0, 0], 'going there and waiting there asks nothing');
  await page.poll();
  await page.click('setup-ask');
  await page.poll();
  assert.deepEqual([keyboard.accessAsked(), called(page, 'wirelessAskForAccess')], [1, 1]);
  assert.equal(stateShown(page), 'bluetooth.denied');
  await page.click('setup-settings');
  await page.click('setup-reopen');
  assert.deepEqual([keyboard.settingsOpened(), keyboard.reopened()], [1, 1]);
  keyboard.setWireless({ access: 'granted' }); // while the app is running, as it may be for a first permission
  await page.poll();
  assert.equal(stateShown(page), 'bluetooth.granted');
  await page.click('setup-next');
  assert.equal(stateShown(page), 'ready.complete');
  assert.deepEqual(marks(page), { welcome: 'done', connect: 'done', calibrate: 'done', backup: 'done', bluetooth: 'done', ready: 'current' });
  await page.click('setup-finish');
  assert.deepEqual([page.$('setup').hidden, page.$('panels').hidden, page.document.activeElement.id], [true, false, 'tab-light']);

  // The other branches: skip everything, put it off, come back, calibrate again, and keep the old result.
  await toBackups(page);
  await page.click('backups-setup');
  keyboard.setConnected(true);
  await page.poll();
  for (const id of ['setup-go-calibrate', 'setup-measure', 'setup-keep', 'setup-measure', 'setup-back', 'setup-go-ready', 'setup-later']) await page.click(id);
  const other = await openSetup('welcome', { change: (k) => k.setConnected(false) });
  for (const id of ['setup-next', 'setup-skip', 'setup-back', 'setup-skip', 'setup-skip', 'setup-later']) await other.click(id);
  assert.deepEqual([keyboard.writes(), other.keyboard.writes(), other.keyboard.accessAsked()], [0, 0, 0]);

  await page.click('tab-light');
  await page.click('color-1');
  assert.equal(keyboard.writes(), 1, 'control: a change of the lighting is counted');
  return `${page.calls.length + other.calls.length} calls, 0 writes`;
});

await check('setup: the current step and the completion are handed on, and the next launch starts there', async () => {
  const relaunch = (keyboard) => openPage(counting(keyboard), { search: searchFor(keyboard.savedSetup() || undefined) });
  const origin = read(`${SOURCES}Hi75AppSupport/AppOrigin.swift`);
  assert.ok(origin.includes('setup.isComplete ? "setupAgain" : "setup"'), 'the other side names them so');

  const page = await openSetup('welcome');
  const { keyboard } = page;
  assert.equal(keyboard.savedSetup(), null);
  for (const step of Setup.STEPS.slice(1)) {
    await page.click(`setup-go-${step}`);
    assert.deepEqual(keyboard.savedSetup(), { step, isComplete: false });
    assert.equal(stateShown(await relaunch(keyboard)).split('.')[0], step, 'quit there');
  }
  // Put off: usable as ever, not recorded as finished, there again at the next launch.
  await page.click('setup-go-backup');
  await page.click('setup-later');
  assert.deepEqual(keyboard.savedSetup(), { step: 'backup', isComplete: false });
  assert.deepEqual([page.$('setup').hidden, page.$('panels').hidden, page.document.activeElement.id], [true, false, 'tab-light']);
  assert.match(page.$('panel-light').textContent, /Đo bàn phím một lần/, 'calibration starts by itself, as without the guide');
  assert.equal(stateShown(await relaunch(keyboard)), 'backup.none');
  page.window.hi75Event({ type: 'setup' });
  await settled();
  assert.equal(stateShown(page), 'backup.none', 'and the menu item goes back to it');

  // Finished: gone at the next launch. Opened again and closed: still finished.
  await page.click('setup-go-ready');
  await page.click('setup-finish');
  assert.deepEqual(keyboard.savedSetup(), { step: null, isComplete: true });
  const next = await relaunch(keyboard);
  assert.deepEqual([next.$('setup').hidden, next.$('panels').hidden], [true, false]);
  next.window.hi75Event({ type: 'setup' });
  await settled();
  assert.equal(stateShown(next), 'welcome.intro');
  assert.equal(next.$('setup-later').textContent, 'Đóng hướng dẫn');
  await next.click('setup-next');
  assert.deepEqual(keyboard.savedSetup(), { step: 'connect', isComplete: true });
  assert.equal(stateShown(await relaunch(keyboard)), 'connect.found', 'quit in the middle of looking at it again');
  await next.click('setup-later');
  assert.deepEqual(keyboard.savedSetup(), { step: null, isComplete: true });

  // An address nobody makes, and one that cannot be saved
  assert.equal(stateShown(await openPage(counting(createMockKeyboard()), { search: '&setup=nonsense' })), 'welcome.intro');
  const unsaved = await openSetup('welcome', { changes: { saveSetup: failing('file_error', T.t('mock.languageNotSaved')) } });
  await unsaved.click('setup-next');
  assert.match(unsaved.$('setup-note').textContent, /^Chưa nhớ được bước này cho lần mở sau\. Không ghi được/);
  assert.equal(stateShown(unsaved), 'connect.found', 'it goes on all the same');
  return `${Setup.STEPS.length} steps`;
});

await check('setup: what was done before shows as done, and what is skipped never does', async () => {
  const known = await openSetup('welcome', { isNew: false, change: (k) => k.setCalibrated(true) });
  assert.deepEqual(marks(known), { welcome: 'current', connect: 'done', calibrate: 'done', backup: 'done', bluetooth: 'next', ready: 'next' });
  let clicks = 0;
  for (; stateShown(known) !== 'bluetooth.cable'; clicks += 1) await known.click('setup-next');
  assert.equal(clicks, 4, 'one click per step');
  await known.click('setup-skip');
  assert.deepEqual([stateShown(known), marks(known).bluetooth], ['ready.partial', 'skipped']);

  // Bluetooth only: no cable was ever in.
  const wireless = await openSetup('welcome', { change: onBluetooth('granted'), after: (page) => page.poll() });
  await wireless.click('setup-next');
  assert.equal(stateShown(wireless), 'connect.bluetooth');
  await wireless.click('setup-skip');
  assert.equal(stateShown(wireless), 'bluetooth.granted');
  await wireless.click('setup-next');
  assert.deepEqual(marks(wireless), { welcome: 'done', connect: 'skipped', calibrate: 'skipped', backup: 'skipped', bluetooth: 'done', ready: 'current' });
  assert.deepEqual(Setup.TASKS.map((step) => wireless.$(`setup-sum-${step}`).className), ['is-skipped', 'is-skipped', 'is-skipped', 'is-done']);
  assert.equal(stateShown(wireless), 'ready.partial');
  await wireless.click('setup-finish');
  assert.deepEqual(wireless.keyboard.savedSetup(), { step: null, isComplete: true });
  // Who has not used the cable is not asked to say that they use nothing else.
  const label = async (change) => (await openSetup('bluetooth', { change })).$('setup-skip').textContent;
  assert.deepEqual([await label(onBluetooth('denied')), await label(() => {})], ['Để sau', 'Tôi chỉ dùng dây']);
  return `${clicks} clicks for a known keyboard`;
});

await check('setup: live, without losing the focus: it moves with the step, stays through a poll, and is not lost with a button', async () => {
  const page = await openSetup('welcome', { change: (k) => k.setConnected(false), isWalked: false });
  const focus = () => page.document.activeElement && page.document.activeElement.id;
  await page.click('setup-next');
  assert.equal(focus(), 'setup-title');
  assert.equal(stateShown(page), 'connect.missing');
  page.$('setup-skip').focus();
  const held = page.$('setup-skip');
  await page.poll();
  assert.deepEqual([focus(), page.$('setup-skip') === held], ['setup-skip', true], 'a poll rebuilds nothing');
  page.$('setup-back').focus();
  page.keyboard.setConnected(true);
  await page.poll();
  assert.deepEqual([stateShown(page), focus()], ['connect.found', 'setup-back'], 'a change elsewhere takes no focus');
  page.$('setup-next').focus();
  page.keyboard.setModel('B7');
  await page.poll();
  assert.deepEqual([stateShown(page), focus()], ['connect.other', 'setup-title'], 'the button is gone, so back to the title');
  await page.click('setup-go-welcome');
  page.$('setup-lang-en').focus();
  await page.click('setup-lang-en');
  assert.deepEqual([page.shown(), focus(), page.$('setup-title').textContent, page.$('languages').hidden], ['en', 'setup-lang-en', 'Welcome to Hi75C Pro', true]);

  // Calibration that is left halfway saved nothing, and is not going on out of sight.
  page.keyboard.setModel(FX.SUPPORTED_MODEL);
  await page.poll();
  await page.click('setup-go-calibrate');
  assert.equal(called(page, 'snapshot'), 0, 'it does not start by itself');
  await page.click('setup-measure');
  assert.ok(called(page, 'snapshot') > 0, 'control');
  await page.click('setup-skip');
  const before = called(page, 'snapshot');
  await page.poll(500);
  assert.deepEqual([called(page, 'snapshot'), stateShown(page)], [before, 'backup.none']);
  return '6 moves';
});

await check('setup: the menu item opens it over any tab, but not over a dialog that is writing; it is in the menu in both languages', async () => {
  const strings = read(`${SOURCES}Hi75AppSupport/AppStrings.swift`);
  assert.match(strings, /case \.setup: return LocalizedText\(vi: "Hướng dẫn cài đặt…", en: "Setup Guide…"\)/);
  assert.match(read(`${SOURCES}Hi75App/WebWindow.swift`), /window\.hi75Event\(\{ type: 'setup' \}\)/, 'the other side');
  for (const tab of ['light', 'keyboard', 'shortcuts', 'backups']) {
    const page = await openPage(calibrated());
    await toPlace(page, tab);
    if (tab === 'backups') await page.click('restore-mock-1');
    page.window.hi75Event({ type: 'setup' });
    await settled();
    page.look();
    assert.deepEqual([stateShown(page), page.$('setup').hidden, page.$('restore-dialog').open], ['welcome.intro', false, false], tab);
    page.window.hi75Event({ type: 'setup' });
    assert.equal(stateShown(page), 'welcome.intro', 'twice is once');
    await page.click('setup-later');
    assert.equal(page.document.activeElement.id, `tab-${tab === 'backups' ? 'keyboard' : tab}`, 'back to where the user was');
  }
  const page = await openPage(calibrated());
  await toBackups(page);
  await page.click('restore-mock-1');
  page.$('restore-confirm').click();
  page.window.hi75Event({ type: 'setup' });
  assert.deepEqual([page.$('setup').hidden, page.$('restore-dialog').open], [true, true]);
  await settled();
  // And from a page without a keyboard, where a new person would look for help.
  const lost = await openPage(altered(calibrated(), { status: (r) => ({ ...r, connection: 'none' }) }));
  await lost.click('open-setup');
  assert.equal(lost.$('setup').hidden, false);
  return '3 tabs, 1 section';
});

/* ---------- What the page does while nothing happens ----------
   node check.mjs --idle runs these alone, and prints the table. */

const MINUTE = 60e3;
const LINKS = {
  cable: () => calibrated(),
  'Bluetooth, granted': () => airKeyboard(),
  'no keyboard': () => { const keyboard = calibrated(); keyboard.setConnected(false); return keyboard; },
};
// Open, and past what the first replies change.
const openIdle = async (keyboard, options) => { const page = await openPage(keyboard, { isWalked: false, ...options }); await page.pass(4000); return page; };
const total = (calls) => Object.values(calls).reduce((sum, n) => sum + n, 0);
const inWords = ({ mutations, timers, calls }) => `${mutations.length} mutations, ${timers} timers, ${total(calls)} calls (${Object.entries(calls).map(([name, n]) => `${name} ${n}`).join(', ')})`;
// What was written, the most frequent first.
const tally = (mutations) => Object.entries(mutations.reduce((n, m) => ({ ...n, [m]: (n[m] || 0) + 1 }), {})).sort((a, b) => b[1] - a[1]).slice(0, 5).map(([m, n]) => `${n} × ${m}`).join(', ');
const quiet = (seen, where) => assert.equal(seen.mutations.length, 0, `${where}: the page was written to while nothing changed: ${tally(seen.mutations)}`);

await check('idle: a visible minute asks as often as ever and writes nothing to the page; a hidden one starts no timer and asks nothing', async () => {
  const seen = {};
  for (const [link, keyboard] of Object.entries(LINKS)) {
    const page = await openIdle(keyboard());
    const visible = await page.count(MINUTE);
    await page.setHidden(true);
    const waiting = page.waiting();
    const hidden = await page.count(MINUTE);
    if (onlyIdle) console.log(`${link}\n  visible: ${inWords(visible)}\n    ${tally(visible.mutations)}\n  hidden:  ${inWords(hidden)}, ${waiting} timers were waiting`);
    seen[link] = { page, visible, waiting, hidden };
  }
  // The tab stop of a group is written down even where 0 is the default: WebKit may skip a button without it.
  const groups = seen.cable.page.$('panel-light').all().filter((el) => el.getAttribute('role') === 'radiogroup');
  assert.ok(groups.length > 3, `control: ${groups.length} groups`);
  for (const group of groups) assert.equal(group.descendants().filter((el) => el.getAttribute('tabindex') === '0').length, 1, group.id);
  for (const [link, { page, visible, waiting, hidden }] of Object.entries(seen)) {
    quiet(visible, link);
    assert.equal(visible.calls.status, MINUTE / 2000, `${link}: control: the page asks every 2 s`);
    assert.equal(visible.timers, MINUTE / 2000, `${link}: one timer for each`);
    assert.deepEqual([waiting, hidden.timers, hidden.calls, hidden.mutations], [0, 0, {}, []], `${link}: hidden`);
    // Back: one look at once, not two, and then as before.
    const { status, ...rest } = (await page.count(0, () => page.setHidden(false))).calls;
    assert.deepEqual([status, total(rest)], [1, 1], `${link}: seen again`);
    assert.deepEqual((await page.count(1999)).calls, {}, `${link}: and not again before the next poll`);
    const after = await page.count(MINUTE);
    assert.deepEqual([after.calls, after.timers, after.mutations], [visible.calls, visible.timers, []], `${link}: a minute later`);
    // Hidden and seen many times over, as when windows are moved: never more than one round.
    for (let i = 0; i < 5; i += 1) { await page.setHidden(true); await page.setHidden(false); }
    assert.equal(page.waiting(), 1, `${link}: one timer after five times`);
  }
  // Hidden while a round of the poll is on its way: it ends, and nothing starts after it.
  let hide = null;
  const page = await openIdle(altered(calibrated(), { status: (r) => { if (hide) hide(); return r; } }));
  let times = 0;
  hide = () => { times += 1; page.document.hidden = true; page.document.dispatch('visibilitychange'); };
  await page.pass(2000);
  assert.deepEqual([times, page.waiting(), (await page.count(MINUTE)).calls], [1, 0, {}], 'hidden in the middle of a round');
  return Object.entries(seen).map(([link, { visible }]) => `${link}: ${total(visible.calls)} calls`).join(', ');
});

/* The enumeration: every tab over every link and with every kind of trouble, and every state of the
   guide. A new part of the page that draws itself again at every poll, or a new loop, is named here. */
const TROUBLES = {
  'not measured, so the calibration is open': () => createMockKeyboard(),
  'another keyboard': () => { const keyboard = calibrated(); keyboard.setModel('B7'); return keyboard; },
  busy: () => { const keyboard = calibrated(); keyboard.setBusy(true); return keyboard; },
  'the status fails': () => altered(calibrated(), { status: failing('usb_error') }),
  'config not readable': () => altered(calibrated(), { readState: failing('usb_error') }),
  'an effect with its own colors': () => calibrated(2),
  'a level above the measured one': () => { const keyboard = calibrated(); keyboard.poke(72, 9); return keyboard; },
  'Bluetooth, to be asked': () => { const keyboard = calibrated(); onBluetooth('not_determined')(keyboard); return keyboard; },
  'Bluetooth, refused': () => { const keyboard = calibrated(); onBluetooth('denied')(keyboard); return keyboard; },
  'Bluetooth, viewing only': () => airKeyboard({ isOn: false }),
  'Bluetooth, experiments': () => readyKeyboard(),
  receiver: () => { const keyboard = calibrated(); keyboard.setConnected(false); keyboard.setReceiver(true); return keyboard; },
};
await check('idle: no tab over any link, in no trouble, and no state of the guide writes to the page while nothing changes, or keeps a timer when it is hidden', async () => {
  const look = async (page, where) => {
    const seen = await page.count(6000);
    assert.ok(seen.timers >= 3, `${where}: control: ${seen.timers} timers`);
    quiet(seen, where);
    await page.setHidden(true);
    const waiting = page.waiting();
    const hidden = await page.count(6000);
    assert.deepEqual([waiting, hidden.timers, hidden.calls, hidden.mutations], [0, 0, {}, []], `${where}: hidden`);
    await page.setHidden(false);
  };
  let pages = 0;
  for (const [name, keyboard] of Object.entries({ ...LINKS, ...TROUBLES })) {
    const page = await openIdle(keyboard());
    for (const place of ['light', 'keyboard', 'backups', 'shortcuts', 'lab']) {
      if (place === 'lab' && page.$('lab-toggle').hidden && page.$('tab-lab').hidden) continue; // it could not be asked for
      await toPlace(page, place);
      await page.pass(4000);
      await look(page, `${name}, ${place}`);
      pages += 1;
    }
  }
  assert.ok(pages > 70, `control: ${pages} pages`);
  for (const [step, state] of allSetupStates) {
    const { isMoment, ...way } = SETUP_WAYS[step][state];
    if (isMoment) continue; // it is over at once
    const page = await openSetup(step, { ...way, isWalked: false });
    await page.pass(4000);
    assert.equal(stateShown(page), `${step}.${state}`, 'control');
    await look(page, `the guide, ${step}.${state}`);
    pages += 1;
  }
  return `${pages} pages`;
});

await check('idle: the snapshots of the calibration are taken twice a second while it is on screen, and wait for nothing but that otherwise', async () => {
  const snapshots = async (page, ms = 10e3) => { const { calls, timers } = await page.count(ms); return [calls.snapshot || 0, timers]; };
  const page = await openIdle(createMockKeyboard());
  assert.deepEqual(await snapshots(page), [20, 25], 'on screen: one every 500 ms, beside the poll');
  await page.click('tab-keyboard');
  await page.pass(500); // the last nap
  assert.deepEqual(await snapshots(page), [0, 5], 'another tab: only the poll');
  assert.equal((await page.count(0, () => page.click('tab-light'))).calls.snapshot, 1, 'back: at once');
  assert.deepEqual(await snapshots(page), [20, 25]);
  await page.setHidden(true);
  assert.deepEqual([page.waiting(), await snapshots(page)], [0, [0, 0]]);
  assert.equal((await page.count(0, () => page.setHidden(false))).calls.snapshot, 1);
  assert.deepEqual(await snapshots(page), [20, 25], 'and no second loop beside it');
  await page.window.hi75Event({ type: 'setup' });
  await page.pass(500);
  assert.deepEqual(await snapshots(page), [0, 5], 'the guide over it');
  return '2 tabs, the guide, 1 hidden page';
});

await check('idle: a read that was asked for is followed closely, and let go when the page is hidden', async () => {
  let isReading = false;
  const inner = airKeyboard();
  const page = await openIdle(altered(inner, { wirelessState: (r) => ({ ...r, isReading }), wirelessRefresh: (r) => { isReading = true; return r; } }));
  await page.click('wireless-refresh');
  const near = await page.count(2000);
  assert.ok(near.calls.wirelessState >= 5, `control: every 400 ms: ${inWords(near)}`);
  await page.setHidden(true);
  assert.deepEqual([page.waiting(), total((await page.count(6000)).calls)], [0, 0]);
  await page.setHidden(false);
  isReading = false;
  assert.deepEqual((await page.count(MINUTE)).calls.status, MINUTE / 2000, 'only the poll is left');
  return inWords(near);
});

await check('idle: the page has one way to wait for the clock, and one way to write each kind of thing it draws again', () => {
  const uses = (pattern) => withoutComments(read('app.js')).split('\n').map((line) => line.trim()).filter((line) => pattern.test(line));
  assert.deepEqual(uses(/\b(setTimeout|setInterval|requestAnimationFrame|requestIdleCallback)\b/), ['const timer = setTimeout(() => end(true), ms);']);
  assert.deepEqual(uses(/\.(hidden|disabled|tabIndex|className|title) = |\.setAttribute\(|\.style\.setProperty\(/), [
    // h(), which makes the elements
    "if (name === 'class') el.className = value;",
    "else if (name === 'style') for (const [p, v] of Object.entries(value)) el.style.setProperty(p, v);",
    "else el.setAttribute(name, value === true ? '' : isText(value) ? say(value) : value);",
    'const setAttr = (el, name, value) => { if (el.getAttribute(name) !== String(value)) el.setAttribute(name, value); };',
    'const setStyle = (el, name, value) => { if (el.style.getPropertyValue(name) !== value) el.style.setProperty(name, value); };',
  ]);
  // The app tells the page that nobody is at the Mac in the same way as the browser does.
  const other = read(`${SOURCES}Hi75AppSupport/PageVisibility.swift`);
  for (const part of ['hidden', 'visibilityState', 'visibilitychange']) assert.ok(other.includes(part), part);
  assert.deepEqual(uses(/addEventListener\('visibilitychange'/).length, 2);
  return '1 timer, 3 writers';
});

await check('guides: every label they quote is one that the app, or macOS, really shows, each in its own language', () => {
  const folder = '../hi75c-driver/Guides/';
  const guides = readdirSync(file(folder)).filter((name) => name.endsWith('.txt')).sort();
  assert.equal(guides.length, 2);
  // macOS's own words, from its tables of texts; and the name of the app.
  const system = { vi: ['Xong', 'Vẫn mở', 'Giám sát đầu vào', 'Hi75C Pro'], en: ['Done', 'Open Anyway', 'Input Monitoring', 'Hi75C Pro'] };
  const menus = [...read(`${SOURCES}Hi75AppSupport/AppStrings.swift`).matchAll(/LocalizedText\(vi: "([^"]+)", en: "([^"]+)"\)/g)];
  let quotes = 0;
  for (const name of guides) {
    const text = read(folder + name);
    const language = hasVietnamese(text) ? 'vi' : 'en';
    const known = [...system[language], ...Object.values(T.TABLE).map((entry) => entry[language]), ...menus.map((m) => m[language === 'vi' ? 1 : 2])];
    const quoted = [...text.matchAll(/["“]([^"”]+)["”]/g)].map((m) => m[1].replace(/\s+/g, ' '));
    assert.ok(quoted.length > 8, `control: ${quoted.length} quotes in ${name}`);
    for (const label of quoted) assert.ok(known.includes(label), `${name}: “${label}” is shown nowhere`);
    // The steps are named as in the guide of the app.
    for (const step of ['connect', 'calibrate', 'backup']) assert.match(text, new RegExp(`^\\d\\. ${T.TABLE[`setup.step.${step}`][language]}:`, 'm'), `${name}: ${step}`);
    assert.match(text, /\{version\}/);
    assert.match(text, new RegExp(`\\b${automaticLimit()}\\s+(bản mới nhất|and deletes)`), `${name}: how many backups are kept`);
    quotes += quoted.length;
  }
  return `${guides.length} guides, ${quotes} quotes`;
});

/* The app itself: the item in the menu bar, and what the menu does to the page. */

const ownSwitches = (page) => ['app-menuBar', 'app-login'].map((id) => [page.$(id).getAttribute('aria-checked') === 'true', !page.$(id).disabled]);

await check('app: the reply of the mock has the keys and the states of the driver’s, and each method has one place on the page', () => {
  const swift = read(`${SOURCES}Hi75AppSupport/MenuBarSetting.swift`);
  const reply = swift.slice(swift.indexOf('public struct AppStateReply'), swift.indexOf('public final class MenuBarSetting'));
  const keys = [...reply.matchAll(/public let (\w+):/g)].map((m) => m[1]).sort();
  assert.deepEqual(Object.keys(createMockKeyboard().handle('appState', {})).sort(), keys);
  const states = swift.slice(swift.indexOf('enum LoginItemStatus'), swift.indexOf('public protocol LoginItem'));
  assert.deepEqual(['on, off', 'needsApproval = "needs_approval"', 'notFound = "not_found"', 'unavailable'].map((s) => states.includes(`case ${s}`)), [true, true, true, true]);
  const app = read('app.js');
  for (const method of ['appState', 'appSetMenuBar', 'appSetOpenAtLogin']) assert.equal(app.split(`'${method}'`).length - 1, 1, method);
  for (const method of ['appSetMenuBar', 'appSetOpenAtLogin']) {
    for (const params of [{}, { isOn: 1 }, { isOn: true, x: 1 }]) assert.equal(rejection(() => createMockKeyboard().handle(method, params)).code, 'invalid_params');
  }
  assert.equal(rejection(() => createMockKeyboard().handle('appSetOpenAtLogin', { isOn: true })).code, 'login_needs_menu_bar');
  return `${keys.length} keys, 3 methods`;
});

await check('app: both switches are off at first and on every way, the second only with the first, and they show what the app says', async () => {
  let ways = 0;
  for (const make of [createMockKeyboard, calibrated, () => { const k = calibrated(); k.setConnected(false); return k; }, airKeyboard, () => { const k = calibrated(); k.setModel('B7'); return k; }]) {
    const keyboard = make();
    const page = await openPage(keyboard);
    await page.click('tab-keyboard');
    await page.poll();
    assert.equal(seenIn(page, 'keyboard', 'app-section'), true);
    assert.deepEqual(ownSwitches(page), [[false, true], [false, false]]);
    assert.match(said(page, 'app-login-note'), /Cần bật Giữ trên thanh menu trước/);
    page.$('app-login').click(); // a stray one
    await settled();
    assert.deepEqual(keyboard.handle('appState', {}), { keepInMenuBar: false, openAtLogin: 'off', isOpenAtLoginWanted: false });
    const before = [keyboard.writes(), keyboard.receiverWrites(), keyboard.lightingWrites()];
    await page.click('app-menuBar');
    assert.deepEqual([ownSwitches(page), said(page, 'app-login-note')], [[[true, true], [false, true]], '']);
    await page.click('app-login');
    assert.deepEqual(ownSwitches(page), [[true, true], [true, true]]);
    keyboard.forgetLogin(); // in System Settings
    await page.poll();
    assert.deepEqual(ownSwitches(page), [[true, true], [true, true]], 'macOS is not asked by the clock');
    page.window.hi75Event({ type: 'active' });
    await settled();
    page.look();
    assert.deepEqual(ownSwitches(page), [[true, true], [false, true]]);
    assert.match(said(page, 'app-login-note'), /macOS không còn mở/);
    keyboard.setLoginAnswer('needs_approval');
    await page.click('app-login');
    assert.deepEqual(ownSwitches(page), [[true, true], [false, true]], 'as macOS has it, not as it was asked for');
    assert.match(said(page, 'app-login-note'), /macOS đang tắt mục này.*Cài đặt hệ thống/);
    keyboard.setLoginAnswer('refused');
    await page.click('app-login');
    assert.deepEqual([ownSwitches(page)[1], /không cho mở/.test(said(page, 'app-login-error'))], [[false, true], true]);
    keyboard.setLoginAnswer('on');
    await page.click('app-login');
    assert.equal(said(page, 'app-login-error'), '');
    await page.click('app-menuBar');
    assert.deepEqual(ownSwitches(page), [[false, true], [false, false]], 'both go');
    keyboard.leaveLoginOn(); // macOS did not let go of it, or the preferences were deleted
    page.window.hi75Event({ type: 'active' });
    await settled();
    page.look();
    assert.deepEqual(ownSwitches(page), [[false, true], [true, true]], 'as macOS has it, and it can be ended');
    assert.match(said(page, 'app-login-note'), /mở cả cửa sổ/);
    await page.click('app-login');
    assert.deepEqual([ownSwitches(page), keyboard.handle('appState', {}).openAtLogin], [[[false, true], [false, false]], 'off'], 'without the first switch');
    assert.deepEqual([keyboard.writes(), keyboard.receiverWrites(), keyboard.lightingWrites()], before);
    ways += 1;
  }
  return `${ways} ways`;
});

// A page on each link that can write, with the calls it makes and a call that can be held.
const WRITING = { cable: () => calibrated(), Bluetooth: () => airKeyboard(), receiver: () => { const k = airKeyboard(); k.handle('labSetWrites', { isOn: true }); toReceiver(k); return k; } };
const WRITERS = ['setLighting', 'receiverLighting', 'bluetoothLighting', 'setSleepTimer', 'setKnobMode'];

await check('app: while the menu writes the page asks for no write and says so, and right after it shows what is there now', async () => {
  for (const [link, make] of Object.entries(WRITING)) {
    const inner = make();
    if (link === 'receiver') inner.handle('labSetWrites', { isOn: true });
    const calls = [];
    const page = await openPage({ ...inner, handle: (method, params) => { calls.push(method); return inner.handle(method, params); } });
    await page.poll();
    const method = { cable: 'setLighting', Bluetooth: 'bluetoothLighting', receiver: 'receiverLighting' }[link];
    const isOn = (id) => page.$(id).getAttribute('aria-checked') === 'true';
    assert.equal(isOn('effectId-8'), true, `${link}: control`);
    page.window.hi75Event({ type: 'writing', isOn: true });
    await settled();
    assert.match(said(page, 'busy-note'), /thanh menu/, link);
    page.look();
    inner.handle(method, { effectId: 7 }); // what the menu wrote; the page still shows 8
    calls.length = 0;
    for (const id of ['brightness-2', 'effectId-5', 'speed-1']) { page.$(id).click(); await settled(); }
    assert.deepEqual(calls.filter((name) => WRITERS.includes(name)), [], `${link}: nothing is written from what is out of date`);
    page.window.hi75Event({ type: 'writing', isOn: false });
    await settled();
    await settled();
    assert.equal(isOn('effectId-7'), true, `${link}: at once, without a poll`);
    assert.match(said(page, 'busy-note'), /Lựa chọn vừa rồi chưa được gửi/, `${link}: what was dropped is told, also afterwards`);
    assert.deepEqual(calls.filter((name) => WRITERS.includes(name)), [], `${link}: and not written back`);
    await page.click('brightness-2');
    assert.deepEqual(calls.filter((name) => WRITERS.includes(name)), [method], `${link}: control: the page writes again`);
    assert.equal(inner.bytes()[10], 7, link);
    assert.equal(page.$('busy-note').hidden || said(page, 'busy-note') === '', true, `${link}: until the next choice`);
  }
  return `${Object.keys(WRITING).length} links`;
});

await check('app: the page says it is settled only when nothing is being written and no choice waits', async () => {
  for (const [link, make] of Object.entries({ cable: WRITING.cable, Bluetooth: WRITING.Bluetooth })) {
    const inner = make();
    const held = [];
    let isHeld = false;
    const asked = [];
    const page = await openPage({ ...inner,
      handle: (method, params) => {
        if (WRITERS.includes(method)) asked.push({ ...params }); // the page's own object is of another realm
        return inner.handle(method, params);
      } }, { hold: (method) => (isHeld && WRITERS.includes(method) ? new Promise((resolve) => { held.push(resolve); }) : null) });
    await page.poll();
    assert.equal(await page.window.hi75Settled(), true, 'control: at once when nothing is going on');
    isHeld = true;
    page.$('effectId-7').click();
    await settled();
    page.$('effectId-5').click(); // waits for the first one
    let isSettled = false;
    await page.setHidden(true); // as when the window is closed
    page.window.hi75Settled().then(() => { isSettled = true; });
    await settled();
    assert.deepEqual([held.length, isSettled], [1, false], link);
    held.shift()();
    await settled();
    await settled();
    assert.deepEqual([held.length, isSettled], [1, false], `${link}: the second choice is still to be written`);
    held.shift()();
    await settled();
    await settled();
    assert.deepEqual([asked, isSettled], [[{ effectId: 7 }, { effectId: 5 }], true], link);
  }
  return '2 links, 2 choices each';
});

await check('app: macOS is asked about the login when the section comes into view, after a switch and when the user is back, and not by the clock', async () => {
  const page = await openPage(calibrated());
  const count = () => page.made.calls.filter((name) => name === 'appState').length;
  const during = async (act) => { const before = count(); await act(); await settled(); return count() - before; };
  const active = () => page.window.hi75Event({ type: 'active' });
  assert.equal(count(), 0, 'the start');
  assert.equal(await during(active), 0, 'back, with the section out of view');
  assert.equal(await during(() => page.click('tab-keyboard')), 1);
  assert.equal(await during(async () => { for (let i = 0; i < 30; i += 1) await page.poll(); }), 0, 'a minute of polls');
  assert.equal(await during(active), 1, 'back');
  assert.equal(await during(() => page.click('app-menuBar')), 0, 'the reply of the switch says it');
  for (const tab of ['tab-light', 'tab-shortcuts']) { assert.equal(await during(() => page.click(tab)), 0, tab); }
  assert.equal(await during(() => page.click('tab-keyboard')), 1, 'again in view');
  return '9 ways';
});

await check('app: every writer obeys the menu, and says in its place that the choice was not sent', async () => {
  // The population: whatever asks for a write in app.js goes through isFree or isRefused.
  const app = read('app.js');
  const guards = app.split('\n').filter((line) => /\b(isFree|isRefused)\(\)/.test(line)).length;
  assert.equal(guards, 12, `${guards} places ask`);
  const page = await openPage(calibrated(2));
  const elsewhere = async (isOn) => { page.window.hi75Event({ type: 'writing', isOn }); await settled(); };
  const asked = () => page.made.calls.filter((name) => ['setLighting', 'restoreBackup', 'restorePalette', 'setSleepTimer', 'setKnobMode'].includes(name)).length;
  await toBackups(page);
  await page.click('restore-mock-1');
  await elsewhere(true);
  await page.click('restore-confirm');
  assert.deepEqual([page.$('restore-dialog').open, asked()], [true, 0]);
  assert.match(said(page, 'restore-error'), /menu trên thanh menu đang ghi/);
  await elsewhere(false);
  await page.click('restore-confirm');
  assert.deepEqual([page.$('restore-dialog').open, asked()], [false, 1], 'control: afterwards it does');
  await page.click('restore-colours');
  await elsewhere(true);
  await page.click('colours-confirm');
  assert.deepEqual([page.$('colours-dialog').open, asked()], [true, 1]);
  assert.match(said(page, 'colours-error'), /menu trên thanh menu đang ghi/);
  await elsewhere(false);
  await page.click('colours-cancel');
  await elsewhere(true);
  page.$(FX.SLEEP_PRESETS.map((id) => `sleepTimer-${id}`).find((id) => page.$(id).getAttribute('aria-checked') !== 'true')).click();
  await settled();
  assert.deepEqual([asked(), /chưa được gửi/.test(said(page, 'busy-note'))], [1, true]);
  await elsewhere(false);
  return `${guards} guards, 3 shown`;
});

await check('app: the item cannot be switched off while a write is under way', async () => {
  const held = [];
  let isHeld = false;
  const page = await openPage(calibrated(), { hold: (method) => (isHeld && method === 'setSleepTimer' ? new Promise((resolve) => { held.push(resolve); }) : null) });
  await page.click('tab-keyboard');
  await page.click('app-menuBar');
  assert.equal(page.$('app-menuBar').disabled, false, 'control');
  isHeld = true;
  const other = FX.SLEEP_PRESETS.map((id) => page.$(`sleepTimer-${id}`)).find((el) => el && el.getAttribute('aria-checked') !== 'true');
  other.click();
  await settled();
  assert.deepEqual([held.length, page.$('app-menuBar').disabled, said(page, 'app-menuBar-note')], [1, true, 'Đang ghi…']);
  held.shift()();
  await settled();
  await settled();
  assert.equal(page.$('app-menuBar').disabled, false);
  return '1 write';
});

await check('app: the page says that it is busy while a choice waits, a dialog asks or it calibrates, and not before the choice is sent', async () => {
  const make = (inner, isHeld) => {
    const log = [], held = [];
    const spy = { ...inner, handle: (method, params) => inner.handle(method, params) };
    return { log, held, open: () => openPage(spy, { hold: (method) => {
      log.push(method);
      return isHeld(method) ? new Promise((resolve) => { held.push(resolve); }) : null;
    } }) };
  };
  let ways = 0;
  for (const [link, writer, first, second] of [['cable', 'setLighting', 'effectId-7', 'effectId-5'], ['Bluetooth', 'bluetoothLighting', 'effectId-7', 'effectId-5'], ['cable', 'setSleepTimer', null, null]]) {
    const inner = WRITING[link]();
    const { log, held, open } = make(inner, (method) => method === writer);
    const page = await open();
    await page.poll();
    let ids = [first, second];
    if (!first) {
      await page.click('tab-keyboard');
      ids = FX.SLEEP_PRESETS.map((id) => `sleepTimer-${id}`).filter((id) => page.$(id) && page.$(id).getAttribute('aria-checked') !== 'true').slice(0, 2);
    }
    page.$(ids[0]).click();
    await settled();
    assert.equal(inner.isPageBusy(), false, `${link} ${writer}: what is being written is the app's to know`);
    page.$(ids[1]).click();
    await settled();
    assert.deepEqual([inner.isPageBusy(), inner.hasPageChoices()], [true, true], `${link} ${writer}: one waits`);
    log.length = 0;
    held.shift()();
    await settled();
    await settled();
    const [sent, told] = [log.indexOf(writer), log.indexOf('pageBusy')];
    assert.ok(sent >= 0 && told > sent, `${link} ${writer}: sent first (${sent}), then told (${told})`);
    assert.equal(inner.isPageBusy(), false);
    held.shift()();
    await settled();
    ways += 1;
  }
  const keyboard = calibrated(2);
  const page = await openPage(keyboard);
  await toBackups(page);
  for (const [opener, closer] of [['restore-mock-1', 'restore-cancel'], ['restore-colours', 'colours-cancel']]) {
    await page.click(opener);
    assert.deepEqual([keyboard.isPageBusy(), keyboard.hasPageChoices()], [true, false], `${opener}: busy, but nothing was chosen`);
    await page.click(closer);
    await settled();
    assert.equal(keyboard.isPageBusy(), false, closer);
    ways += 1;
  }
  await page.click('remeasure');
  assert.deepEqual([keyboard.isPageBusy(), keyboard.hasPageChoices()], [true, false], 'the calibration');
  return `${ways + 1} ways`;
});

await check('app: what the app could not be told about the page is told again, both ways', async () => {
  const inner = calibrated(2);
  let isDeaf = false, asked = 0;
  const spy = { ...inner, handle: (method, params) => {
    if (method === 'pageBusy') { asked += 1; if (isDeaf) throw Object.assign(new Error('x'), { code: 'closing' }); }
    return inner.handle(method, params);
  } };
  const page = await openPage(spy);
  await toBackups(page);
  for (const [button, isBusy] of [['restore-mock-1', true], ['restore-cancel', false]]) {
    isDeaf = true;
    const before = asked;
    await page.click(button);
    await settled();
    assert.ok(asked > before && asked < before + 20, `${button}: tried, and not over and over (${asked - before})`);
    assert.equal(inner.isPageBusy(), !isBusy, 'control: it did not hear');
    isDeaf = false;
    await page.poll();
    await settled();
    assert.equal(inner.isPageBusy(), isBusy, button);
  }
});

await check('app: a restore waits its turn behind a write of the page itself, and is refused only while the menu writes', async () => {
  const inner = calibrated(2), held = [], log = [];
  let isHeld = false;
  const page = await openPage(inner, { hold: (method) => {
    log.push(method);
    return isHeld && method === 'setLighting' ? new Promise((resolve) => { held.push(resolve); }) : null;
  } });
  await page.poll();
  isHeld = true;
  page.$('effectId-7').click();
  await settled();
  assert.equal(held.length, 1, 'control: it is being written');
  await toBackups(page);
  await page.click('restore-mock-1');
  page.$('restore-confirm').click();
  await settled();
  assert.equal(log.filter((method) => method === 'restoreBackup').length, 1, 'handed over at once');
  held.shift()();
  await settled();
  await settled();
  assert.equal(page.$('restore-dialog').open, false);
  await page.click('restore-mock-1');
  page.window.hi75Event({ type: 'writing', isOn: true });
  page.$('restore-confirm').click();
  await settled();
  assert.equal(log.filter((method) => method === 'restoreBackup').length, 1, 'not over what the menu writes');
  assert.equal(page.$('restore-dialog').open, true);
  assert.notEqual(page.$('restore-error').textContent, '');
});

/* Last, as it is about every page opened above. */
await check('languages: every page above, in English, is English, and the same as before after the way back', () => {
  assert.deepEqual([...walk.problems].slice(0, 5), []);
  const accented = [...walk.said.vi].filter(hasVietnamese).length;
  assert.ok(walk.controls.withIcon > 1000, `control: ${walk.controls.withIcon} controls with an icon were looked at`);
  assert.ok(walk.states.size > 450 && accented > 400, `control: ${walk.states.size} states, ${accented} Vietnamese texts`);
  // Every text of the table was on a page: a new one that no check reaches is named here.
  // No effect of today is without both; and a choice that was not saved is seen in the check of the switch.
  const unreachable = ['language.notSaved', 'light.noColourOrSpeed'];
  const unseen = walk.unseen(T.TABLE).filter((key) => !key.startsWith('mock.'));
  assert.deepEqual(unseen, unreachable, `texts that no page showed: ${unseen}`);
  return `${walk.states.size} states, ${walk.said.en.size} English texts, ${accented} Vietnamese ones`;
});

console.log(`\n${passed} passed, ${failures} failed`);
process.exit(failures === 0 ? 0 : 1);
