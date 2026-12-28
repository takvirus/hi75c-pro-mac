/*
 * The one way an icon gets on a page. The same file is in hi75c-app-ui and hi75c-pro; check.mjs
 * compares them. The shapes are in icons.js, which tools/make-icons.mjs writes.
 * Classic script: sets window.HI75Icon.
 *
 * To add an icon: name it in the code or the markup, always as a literal, in one of these ways, and
 * run the generator again. `node check.mjs` goes red until both agree.
 *   in code: a call of the function below, or a property of a table called `icon`
 *   in HTML: the attribute data-icon, for the element to begin with; data-icon-size if it is not 16
 */
(function () {
  'use strict';

  const { ICONS } = window.HI75Icons;
  const SVG = 'http://www.w3.org/2000/svg';
  const SIZES = [16, 18, 20];

  // [tag, attributes, text, shapes inside]
  function draw([tag, attributes, text, inside]) {
    const el = document.createElementNS(SVG, tag);
    for (const [name, value] of Object.entries(attributes)) el.setAttribute(name, value);
    el.append(...(text ? [text] : (inside || []).map(draw)));
    return el;
  }

  // Not read out: the words beside it say the same.
  function icon(name, { size = SIZES[0] } = {}) {
    if (!Object.hasOwn(ICONS, name)) throw new Error(`There is no icon "${name}"`);
    if (!SIZES.includes(size)) throw new Error(`There is no size ${size}`);
    return draw(['svg', {
      class: size === SIZES[0] ? 'icon' : `icon is-${size}`,
      'data-name': name,
      viewBox: '0 0 24 24',
      fill: 'none',
      stroke: 'currentColor',
      'stroke-width': size === SIZES[0] ? 2 : 1.75, // at the smallest size the thinner line looks grey
      'stroke-linecap': 'round',
      'stroke-linejoin': 'round',
      'aria-hidden': 'true',
      focusable: 'false',
    }, null, ICONS[name]]);
  }

  // Puts it in front, in place of the one that is there. The same one stays, so that a turning one does not jump.
  function setIcon(el, next) {
    const now = el.firstElementChild;
    const name = now && now.getAttribute('data-name');
    if (name === next.getAttribute('data-name')) return;
    if (name) now.remove();
    el.prepend(next);
  }

  // Once, when the page is loaded. Such an element keeps its text in an element of its own.
  function fillIcons(root) {
    for (const el of root.querySelectorAll('[data-icon]')) {
      el.prepend(icon(el.getAttribute('data-icon'), { size: Number(el.getAttribute('data-icon-size') || SIZES[0]) }));
    }
  }

  window.HI75Icon = { draw, icon, setIcon, fillIcons };
})();
