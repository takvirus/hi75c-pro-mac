// Writes icons.js for both pages: the shapes of the Lucide icons they name, and no others.
// Usage: node hi75c-app-ui/tools/make-icons.mjs <path to lucide-react>
// Which icons those are is read from the pages; see iconsNamed in web-checks.mjs. Run it again after
// naming a new one. Only reads the package, which the pages do not need when they run.
import { existsSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';
import { iconsNamed } from '../../web-checks.mjs';

const PAGES = [['../', 'check.mjs'], ['../../hi75c-pro/', 'check-data.mjs']];

const fail = (message) => { console.error(`error: ${message}`); process.exit(1); };

const source = process.argv[2];
if (!source || process.argv.length !== 3) fail('usage: node make-icons.mjs <path to lucide-react>');
const licenceFile = join(source, 'LICENSE');
if (!existsSync(licenceFile)) fail(`there is no ${licenceFile}`);
const licence = readFileSync(licenceFile, 'utf8').trim();
for (const part of ['ISC License', 'Lucide Contributors', 'The MIT License (MIT)', 'Cole Bemis']) {
  if (!licence.includes(part)) fail(`the licence does not say "${part}"`);
}

function shapesOf(name) {
  const file = join(source, 'dist/esm/icons', `${name}.js`);
  if (!existsSync(file)) fail(`Lucide has no icon "${name}"`);
  const [, list] = readFileSync(file, 'utf8').match(/const __iconNode = (\[[\s\S]*?\n?\]);\n/) || [];
  if (!list) fail(`"${name}" has no shapes of its own; it may be another name of an icon`);
  const shapes = vm.runInNewContext(`(${list})`, {}, { timeout: 1000 });
  return JSON.stringify(shapes.map(([tag, { key, ...attributes }]) => [tag, attributes]));
}

// Everything is read before anything is written.
const written = PAGES.map(([folder, check]) => {
  const path = fileURLToPath(new URL(folder, import.meta.url));
  const names = [...new Set(iconsNamed(path, check).map(({ name }) => name))].sort();
  const lines = names.map((name) => `    ${JSON.stringify(name)}: ${shapesOf(name)},`);
  const text = `/*
 * Written by tools/make-icons.mjs of hi75c-app-ui. Do not edit: name an icon where it is used, and run that again.
 * Classic script: sets window.HI75Icons in the browser, module.exports in node.
 * name: [[tag, attributes], …], on a square of 24.
 *
 * The icons are from Lucide. Its licence:
 *
${licence.split('\n').map((line) => ` * ${line}`.trimEnd()).join('\n')}
 */
(function () {
  'use strict';

  const ICONS = {
${lines.join('\n')}
  };

  if (typeof window !== 'undefined') window.HI75Icons = { ICONS };
  if (typeof module !== 'undefined') module.exports = { ICONS };
})();
`;
  return { file: join(path, 'icons.js'), text, count: names.length };
});
for (const { file, text, count } of written) {
  writeFileSync(file, text);
  console.log(`${count} icons in ${file}`);
}
