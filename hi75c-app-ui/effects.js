/*
 * Data about the keyboard plus the pure functions that read it: hex, slot decoding, preview tint.
 * Classic script: sets window.HI75FX in the browser, module.exports in node.
 * Run `node check.mjs` after any edit.
 */
(function () {
  'use strict';

  const { t, join } = typeof module !== 'undefined' ? require('./strings.js') : window.HI75TEXT;

  const CONFIG_LENGTH = 128;
  const EFFECT_OFFSET = 10;
  const CUSTOM_FLAG_OFFSET = 9; // the firmware keeps 1 here while CUSTOM_FLAG_EFFECT runs, else 0
  const CUSTOM_FLAG_EFFECT = 18;
  const SLOT_BASES = [58, 64];
  const SLOT_COUNT = 18; // the table has a slot for every number up to here, also for 9 and 14
  const SPEED_MAX = 4;
  const SUPPORTED_MODEL = 'A3';

  // name: shown in the app. vendor: from the vendor app's text table, except 0 and 18: those
  // were matched to the printed manual by the order in which Fn + \ goes through the effects.
  // Exactly the effects the firmware has. That text table also names 9 (shadow_disappear) and
  // 14 (retinue_scanning), but on this keyboard the light goes dark there.
  // takesColor, takesSpeed: from the vendor's table (research/leobog-one-study.md, section 3); the
  // page hides a control that does nothing. The table has no word on 18, so nothing is hidden there.
  const OFF_EFFECT = 0;
  // The icon is what the page draws in front of the name, a different one for each.
  const EFFECTS = [
    { id: OFF_EFFECT, icon: 'power-off', name: t('effect.off'), vendor: 'off', takesColor: false, takesSpeed: false },
    { id: 1, icon: 'sun', name: t('effect.fixedOn'), vendor: 'fixed_on', takesColor: true, takesSpeed: false },
    { id: 2, icon: 'wind', name: t('effect.breathe'), vendor: 'breathe', takesColor: true, takesSpeed: true },
    { id: 3, icon: 'rainbow', name: t('effect.rainbow'), vendor: 'rainbow', takesColor: false, takesSpeed: true },
    { id: 4, icon: 'zap', name: t('effect.flashAway'), vendor: 'flash_away', takesColor: true, takesSpeed: true },
    { id: 5, icon: 'cloud-rain', name: t('effect.raindrops'), vendor: 'raindrops', takesColor: true, takesSpeed: true },
    { id: 6, icon: 'loader-pinwheel', name: t('effect.rainbowWheel'), vendor: 'rainbow_wheel', takesColor: true, takesSpeed: true },
    { id: 7, icon: 'waves', name: t('effect.ripples'), vendor: 'ripples_shining', takesColor: true, takesSpeed: true },
    { id: 8, icon: 'sparkles', name: t('effect.stars'), vendor: 'stars_twinkle', takesColor: true, takesSpeed: true },
    { id: 10, icon: 'worm', name: t('effect.snake'), vendor: 'retro_snake', takesColor: true, takesSpeed: true },
    { id: 11, icon: 'audio-lines', name: t('effect.neon'), vendor: 'neon_stream', takesColor: true, takesSpeed: true },
    { id: 12, icon: 'mouse-pointer-click', name: t('effect.reaction'), vendor: 'reaction', takesColor: true, takesSpeed: true },
    { id: 13, icon: 'audio-waveform', name: t('effect.sineWave'), vendor: 'sine_wave', takesColor: true, takesSpeed: true },
    { id: 15, icon: 'fan', name: t('effect.windmill'), vendor: 'rotating_windmill', takesColor: false, takesSpeed: true },
    { id: 16, icon: 'droplets', name: t('effect.waterfall'), vendor: 'colorful_waterfall', takesColor: false, takesSpeed: true },
    { id: 17, icon: 'flower-2', name: t('effect.blossoming'), vendor: 'blossoming', takesColor: false, takesSpeed: true },
    { id: CUSTOM_FLAG_EFFECT, icon: 'gamepad-2', name: t('effect.game'), vendor: 'game_mode', takesColor: true, takesSpeed: true },
  ];

  // A colour number picks one of an effect's seven slots; 7 is a hue sweep across the board. rgb is
  // what the slot holds from the factory; the user can put any other colour there. Where the real
  // colours are not known, the page draws --led-0 .. --led-6 of style.css.
  const MULTICOLOR = 7;
  const COLORS = [
    { id: 0, name: t('led.red'), rgb: 'ff0000' },
    { id: 1, name: t('led.green'), rgb: '00ff00' },
    { id: 2, name: t('led.blue'), rgb: '0000ff' },
    { id: 3, name: t('led.yellow'), rgb: 'ffff00' },
    { id: 4, name: t('led.magenta'), rgb: 'ff00ff' },
    { id: 5, name: t('led.cyan'), rgb: '00ffff' },
    { id: 6, name: t('led.white'), rgb: 'ffffff' },
    { id: MULTICOLOR, name: t('led.many') },
  ];

  // The operating system the keyboard is set to; the firmware's side of this is OSMode.swift.
  const OS_MODE_OFFSET = 27;
  const MAC_MODE = 2; // the one to be in: this app runs on a Mac
  const OS_MODES = [
    { id: 0, icon: 'laptop', name: 'Windows' },
    { id: 1, icon: 'smartphone', name: 'Android' },
    { id: MAC_MODE, icon: 'laptop', name: 'Mac' },
    { id: 3, icon: 'smartphone', name: 'iOS' },
  ];

  // Settings of the keyboard itself, one byte each; the driver's side is ConfigField.
  const SLEEP_OFFSET = 24;
  const SLEEP_MAX = 40; // in units of 30 s; 0 is never
  const SLEEP_PRESETS = [2, 4, 10, 20, 40, 0];
  const KNOB_OFFSET = 26;
  const KNOB_MODES = [
    { id: 1, name: t('knob.light') },
    { id: 0, name: t('knob.volume') },
  ];
  const DEBOUNCE_OFFSET = 3;

  /* Copied from hi75c-pro/data.js; check.mjs compares the two when both are present.
     Unit = 1u. x from the left edge, row 0..5 from the top, w = width. */
  const LAYOUT = {
    width: 16.25,
    rows: 6,
    knob: { id: 'knob', cx: 15.25, d: 1.4 },
    keys: [
      { id: 'esc', label: 'Esc', code: 'Escape', x: 0, row: 0, w: 1 },
      { id: 'f1', label: 'F1', code: 'F1', x: 1.25, row: 0, w: 1 },
      { id: 'f2', label: 'F2', code: 'F2', x: 2.25, row: 0, w: 1 },
      { id: 'f3', label: 'F3', code: 'F3', x: 3.25, row: 0, w: 1 },
      { id: 'f4', label: 'F4', code: 'F4', x: 4.25, row: 0, w: 1 },
      { id: 'f5', label: 'F5', code: 'F5', x: 5.5, row: 0, w: 1 },
      { id: 'f6', label: 'F6', code: 'F6', x: 6.5, row: 0, w: 1 },
      { id: 'f7', label: 'F7', code: 'F7', x: 7.5, row: 0, w: 1 },
      { id: 'f8', label: 'F8', code: 'F8', x: 8.5, row: 0, w: 1 },
      { id: 'f9', label: 'F9', code: 'F9', x: 9.75, row: 0, w: 1 },
      { id: 'f10', label: 'F10', code: 'F10', x: 10.75, row: 0, w: 1 },
      { id: 'f11', label: 'F11', code: 'F11', x: 11.75, row: 0, w: 1 },
      { id: 'f12', label: 'F12', code: 'F12', x: 12.75, row: 0, w: 1 },

      { id: 'grave', label: '~ `', code: 'Backquote', x: 0, row: 1, w: 1 },
      { id: '1', label: '1', code: 'Digit1', x: 1, row: 1, w: 1 },
      { id: '2', label: '2', code: 'Digit2', x: 2, row: 1, w: 1 },
      { id: '3', label: '3', code: 'Digit3', x: 3, row: 1, w: 1 },
      { id: '4', label: '4', code: 'Digit4', x: 4, row: 1, w: 1 },
      { id: '5', label: '5', code: 'Digit5', x: 5, row: 1, w: 1 },
      { id: '6', label: '6', code: 'Digit6', x: 6, row: 1, w: 1 },
      { id: '7', label: '7', code: 'Digit7', x: 7, row: 1, w: 1 },
      { id: '8', label: '8', code: 'Digit8', x: 8, row: 1, w: 1 },
      { id: '9', label: '9', code: 'Digit9', x: 9, row: 1, w: 1 },
      { id: '0', label: '0', code: 'Digit0', x: 10, row: 1, w: 1 },
      { id: 'minus', label: '-', code: 'Minus', x: 11, row: 1, w: 1 },
      { id: 'equal', label: '=', code: 'Equal', x: 12, row: 1, w: 1 },
      { id: 'backspace', label: 'Backspace', code: 'Backspace', x: 13, row: 1, w: 2 },
      { id: 'del', label: 'Del', code: 'Delete', x: 15.25, row: 1, w: 1 },

      { id: 'tab', label: 'Tab', code: 'Tab', x: 0, row: 2, w: 1.5 },
      { id: 'q', label: 'Q', code: 'KeyQ', x: 1.5, row: 2, w: 1 },
      { id: 'w', label: 'W', code: 'KeyW', x: 2.5, row: 2, w: 1 },
      { id: 'e', label: 'E', code: 'KeyE', x: 3.5, row: 2, w: 1 },
      { id: 'r', label: 'R', code: 'KeyR', x: 4.5, row: 2, w: 1 },
      { id: 't', label: 'T', code: 'KeyT', x: 5.5, row: 2, w: 1 },
      { id: 'y', label: 'Y', code: 'KeyY', x: 6.5, row: 2, w: 1 },
      { id: 'u', label: 'U', code: 'KeyU', x: 7.5, row: 2, w: 1 },
      { id: 'i', label: 'I', code: 'KeyI', x: 8.5, row: 2, w: 1 },
      { id: 'o', label: 'O', code: 'KeyO', x: 9.5, row: 2, w: 1 },
      { id: 'p', label: 'P', code: 'KeyP', x: 10.5, row: 2, w: 1 },
      { id: 'lbracket', label: '[', code: 'BracketLeft', x: 11.5, row: 2, w: 1 },
      { id: 'rbracket', label: ']', code: 'BracketRight', x: 12.5, row: 2, w: 1 },
      { id: 'backslash', label: '\\ |', code: 'Backslash', x: 13.5, row: 2, w: 1.5 },
      { id: 'end', label: 'End', code: 'End', x: 15.25, row: 2, w: 1 },

      { id: 'caps', label: 'Caps Lock', code: 'CapsLock', x: 0, row: 3, w: 1.75 },
      { id: 'a', label: 'A', code: 'KeyA', x: 1.75, row: 3, w: 1 },
      { id: 's', label: 'S', code: 'KeyS', x: 2.75, row: 3, w: 1 },
      { id: 'd', label: 'D', code: 'KeyD', x: 3.75, row: 3, w: 1 },
      { id: 'f', label: 'F', code: 'KeyF', x: 4.75, row: 3, w: 1 },
      { id: 'g', label: 'G', code: 'KeyG', x: 5.75, row: 3, w: 1 },
      { id: 'h', label: 'H', code: 'KeyH', x: 6.75, row: 3, w: 1 },
      { id: 'j', label: 'J', code: 'KeyJ', x: 7.75, row: 3, w: 1 },
      { id: 'k', label: 'K', code: 'KeyK', x: 8.75, row: 3, w: 1 },
      { id: 'l', label: 'L', code: 'KeyL', x: 9.75, row: 3, w: 1 },
      { id: 'semicolon', label: ';', code: 'Semicolon', x: 10.75, row: 3, w: 1 },
      { id: 'quote', label: "'", code: 'Quote', x: 11.75, row: 3, w: 1 },
      { id: 'enter', label: 'Enter', code: 'Enter', x: 12.75, row: 3, w: 2.25 },
      { id: 'pgup', label: 'PgUp', code: 'PageUp', x: 15.25, row: 3, w: 1 },

      { id: 'lshift', label: 'Shift', code: 'ShiftLeft', x: 0, row: 4, w: 2.25 },
      { id: 'z', label: 'Z', code: 'KeyZ', x: 2.25, row: 4, w: 1 },
      { id: 'x', label: 'X', code: 'KeyX', x: 3.25, row: 4, w: 1 },
      { id: 'c', label: 'C', code: 'KeyC', x: 4.25, row: 4, w: 1 },
      { id: 'v', label: 'V', code: 'KeyV', x: 5.25, row: 4, w: 1 },
      { id: 'b', label: 'B', code: 'KeyB', x: 6.25, row: 4, w: 1 },
      { id: 'n', label: 'N', code: 'KeyN', x: 7.25, row: 4, w: 1 },
      { id: 'm', label: 'M', code: 'KeyM', x: 8.25, row: 4, w: 1 },
      { id: 'comma', label: ',', code: 'Comma', x: 9.25, row: 4, w: 1 },
      { id: 'period', label: '.', code: 'Period', x: 10.25, row: 4, w: 1 },
      { id: 'slash', label: '/', code: 'Slash', x: 11.25, row: 4, w: 1 },
      { id: 'rshift', label: 'Shift', code: 'ShiftRight', x: 12.25, row: 4, w: 1.75 },
      { id: 'up', label: '↑', code: 'ArrowUp', x: 14.25, row: 4, w: 1 },
      { id: 'pgdn', label: 'PgDn', code: 'PageDown', x: 15.25, row: 4, w: 1 },

      { id: 'lctrl', label: 'Ctrl', code: 'ControlLeft', x: 0, row: 5, w: 1.25 },
      { id: 'lwin', label: 'Option', symbol: '⌥', printed: 'Win', code: 'AltLeft', x: 1.25, row: 5, w: 1.25 },
      { id: 'lalt', label: 'Command', symbol: '⌘', printed: 'Alt', code: 'MetaLeft', x: 2.5, row: 5, w: 1.25 },
      { id: 'space', label: 'Space', code: 'Space', x: 3.75, row: 5, w: 6.25 },
      { id: 'ralt', label: 'Command', symbol: '⌘', printed: 'Alt', code: 'MetaRight', x: 10, row: 5, w: 1 },
      { id: 'fn', label: 'Fn', code: null, x: 11, row: 5, w: 1 },
      { id: 'rctrl', label: 'Ctrl', code: 'ControlRight', x: 12, row: 5, w: 1 },
      { id: 'left', label: '←', code: 'ArrowLeft', x: 13.25, row: 5, w: 1 },
      { id: 'down', label: '↓', code: 'ArrowDown', x: 14.25, row: 5, w: 1 },
      { id: 'right', label: '→', code: 'ArrowRight', x: 15.25, row: 5, w: 1 },
    ],
  };

  /* ---------- Bytes ---------- */

  function hexToBytes(hex) {
    const clean = String(hex).replace(/\s+/g, '');
    if (clean.length % 2 !== 0 || /[^0-9a-f]/i.test(clean)) throw new Error('Not a hex string');
    const bytes = [];
    for (let i = 0; i < clean.length; i += 2) bytes.push(parseInt(clean.slice(i, i + 2), 16));
    return bytes;
  }

  function bytesToHex(bytes) {
    return Array.from(bytes, (b) => b.toString(16).padStart(2, '0')).join('');
  }

  const trailerOK = (bytes) => bytes.length === CONFIG_LENGTH && bytes[126] === 0x5a && bytes[127] === 0xa5;

  // Offset of an effect's brightness byte; the next byte is speed << 4 | colour.
  const slotOffset = (base, effect) => base + 2 * (effect - 1);

  function decodeSlots(bytes, base) {
    return Array.from({ length: SLOT_COUNT }, (_, i) => i + 1).map((id) => {
      const at = slotOffset(base, id);
      return { effect: id, brightness: bytes[at], speed: bytes[at + 1] >> 4, color: bytes[at + 1] & 0x0f };
    });
  }

  // null for a number that is no effect; the keyboard may hold one, and is dark then.
  const effectById = (id) => EFFECTS.find((e) => e.id === id) || null;

  // Whether this is an effect whose brightness, speed and colour can be set.
  const isAdjustable = (id) => id !== OFF_EFFECT && effectById(id) !== null;

  // Whether the seven colours of this effect can be seen and changed. Not those of the game mode.
  const hasOwnColours = (id) => isAdjustable(id) && effectById(id).takesColor && id !== CUSTOM_FLAG_EFFECT;

  // [{ rgb, isFactory }] by colour number, or null when the reading does not say.
  function ownColours(reading, id) {
    const row = hasOwnColours(id) && reading.palette && reading.palette.find((p) => p.effect === id);
    return row ? row.colours : null;
  }

  function sleepText(units) {
    if (units === 0) return t('sleep.never');
    const minutes = Math.floor(units / 2);
    return join([minutes > 0 && t('sleep.minutes', { count: minutes }), units % 2 === 1 && t('sleep.halfMinute')].filter(Boolean), ' ');
  }

  /* ---------- Preview ---------- */

  // position: 0 at the left edge of the board, 1 at the right edge.
  // hue is set only for the multicolour setting; otherwise token names the CSS colour.
  function tintFor(color, brightness, max, position) {
    const level = max > 0 ? Math.min(Math.max(brightness, 0), max) / max : 0;
    // The lowest step still has to read as "on", hence the floor.
    const strength = level === 0 ? 0 : 0.25 + 0.75 * level;
    if (color === MULTICOLOR) return { token: null, hue: Math.round(position * 300), strength };
    const known = COLORS.some((c) => c.id === color);
    return { token: known ? `--led-${color}` : '--led-6', hue: null, strength };
  }

  const API = {
    CONFIG_LENGTH, EFFECT_OFFSET, CUSTOM_FLAG_OFFSET, CUSTOM_FLAG_EFFECT, OFF_EFFECT, SLOT_BASES, SLOT_COUNT, SPEED_MAX, SUPPORTED_MODEL, MULTICOLOR,
    EFFECTS, COLORS, OS_MODE_OFFSET, MAC_MODE, OS_MODES, LAYOUT,
    SLEEP_OFFSET, SLEEP_MAX, SLEEP_PRESETS, KNOB_OFFSET, KNOB_MODES, DEBOUNCE_OFFSET, sleepText,
    hexToBytes, bytesToHex, trailerOK, slotOffset, decodeSlots, effectById, isAdjustable, hasOwnColours, ownColours, tintFor,
  };

  if (typeof window !== 'undefined') window.HI75FX = API;
  if (typeof module !== 'undefined') module.exports = API;
})();
