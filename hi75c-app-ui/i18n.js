/*
 * Two languages for a page. The same file is in hi75c-app-ui and hi75c-pro; check.mjs compares them.
 * Classic script: sets window.HI75I18N in the browser, module.exports in node.
 *
 * A "text" is { vi, en }: both languages at once. Code hands texts around and keeps them in its
 * state; `say` picks the language when one is put on the page. So a message from before a switch
 * is shown in the new language after it. Messages of the native side have the same shape.
 */
(function () {
  'use strict';

  const LANGUAGES = ['vi', 'en'];

  const isText = (value) => Boolean(value) && LANGUAGES.every((l) => typeof value[l] === 'string');

  // Stops a text from being glued into a string, which would lose one of its languages.
  const refuseString = { value() { throw new Error(`A text was used as a string: ${this.en}`); } };

  // make: gives the string for one language.
  const both = (make) => Object.defineProperty(Object.fromEntries(LANGUAGES.map((l) => [l, make(l)])), 'toString', refuseString);

  // What is the same in every language, such as a number or a text the user wrote.
  const verbatim = (string) => both(() => String(string));

  const map = (text, change) => both((l) => change(text[l]));

  const join = (parts, separator) => both((l) => parts.map((p) => (isText(p) ? p[l] : String(p))).join(separator));

  /* table: { key: { vi, en } }, with {name} where a value goes. A key that is not there, a value
     that is missing and a value nobody asked for all throw, whatever the language. */
  function create(table) {
    let language = LANGUAGES[0];

    function t(key, values = {}) {
      if (!Object.hasOwn(table, key)) throw new Error(`There is no text "${key}"`);
      const missing = LANGUAGES.find((l) => !table[key][l]);
      if (missing) throw new Error(`The text "${key}" is missing in "${missing}"`);
      const used = new Set();
      const text = both((l) => table[key][l].replace(/\{(\w+)\}/g, (_, name) => {
        const value = values[name];
        if (value === undefined || value === null) throw new Error(`The text "${key}" needs a value for {${name}}`);
        used.add(name);
        return isText(value) ? value[l] : String(value);
      }));
      const extra = Object.keys(values).filter((name) => !used.has(name));
      if (extra.length > 0) throw new Error(`The text "${key}" has no place for ${extra.join(', ')}`);
      return text;
    }

    return {
      t,
      say(value) {
        if (typeof value === 'string') return value;
        if (!isText(value)) throw new Error(`Not a text: ${JSON.stringify(value)}`);
        return value[language];
      },
      language: () => language,
      setLanguage(next) {
        if (!LANGUAGES.includes(next)) throw new Error(`There is no language "${next}"`);
        language = next;
      },
    };
  }

  // The language in the address of the page, else that of the browser.
  function languageOf({ search }, preferred) {
    const asked = new URLSearchParams(search).get('lang');
    if (LANGUAGES.includes(asked)) return asked;
    return /^vi\b/i.test(preferred || '') ? 'vi' : 'en';
  }

  /* Fills in what the HTML leaves empty: data-i18n="key" is the content of the element,
     data-i18n-aria-label="key" and data-i18n-placeholder="key" are attributes of it. */
  function fillStatic(root, { t, say }) {
    for (const el of root.querySelectorAll('[data-i18n]')) el.textContent = say(t(el.getAttribute('data-i18n')));
    for (const name of ['aria-label', 'placeholder']) {
      for (const el of root.querySelectorAll(`[data-i18n-${name}]`)) el.setAttribute(name, say(t(el.getAttribute(`data-i18n-${name}`))));
    }
  }

  const API = { LANGUAGES, isText, both, verbatim, map, join, create, languageOf, fillStatic };

  if (typeof window !== 'undefined') window.HI75I18N = API;
  if (typeof module !== 'undefined') module.exports = API;
})();
