/*
 * Every fact about the LEOBOG Hi75C Pro lives in this file; the words for it are in strings.js.
 * Classic script: sets window.HI75 in the browser, module.exports in node.
 * Run `node check-data.mjs` after any edit.
 */
(function () {
const { t } = typeof module !== 'undefined' ? require('./strings.js') : window.HI75TEXT;

const HI75 = {
  model: 'LEOBOG Hi75C Pro',

  fnNote:
    t('board.fnNote'),

  /* ---------- Layout ----------
   * Unit = 1u. x from the left edge, row 0..5 from the top, w = width.
   * label  : main legend on the cap
   * symbol : glyph shown above the label (Mac modifiers)
   * printed: small legend actually printed on the cap when it differs from the Mac one
   * code   : KeyboardEvent.code in Mac mode. The board swaps the modifiers there,
   *          so the physical Win key arrives as AltLeft and the Alt keys as Meta.
   */
  layout: {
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
  },

  categories: [
    { id: 'connect', icon: 'bluetooth', name: t('cat.connect') },
    { id: 'os', icon: 'laptop', name: t('cat.os') },
    { id: 'light', icon: 'lightbulb', name: t('cat.light') },
    { id: 'knob', icon: 'disc-3', name: t('cat.knob') },
    { id: 'keys', icon: 'keyboard', name: t('cat.keys') },
    { id: 'system', icon: 'settings', name: t('cat.system') },
  ],

  /* ---------- Names of keys ----------
   * For the keys that are not simply called what is printed on them.
   * name   : in combos ("Fn + Win"); defaults to the label
   * spoken : inside a sentence and for screen readers; defaults to the name
   * label  : on the knob, which has no print
   */
  keyNames: {
    knob: { name: t('key.knob'), label: t('key.knob.cap') },
    grave: { name: '`', spoken: t('key.grave') },
    minus: { spoken: t('key.minus') },
    equal: { spoken: t('key.equal') },
    lbracket: { spoken: t('key.lbracket') },
    rbracket: { spoken: t('key.rbracket') },
    backslash: { name: '\\', spoken: t('key.backslash') },
    semicolon: { spoken: t('key.semicolon') },
    quote: { spoken: t('key.quote') },
    pgup: { spoken: 'Page Up' },
    lshift: { spoken: t('key.lshift') },
    comma: { spoken: t('key.comma') },
    period: { spoken: t('key.period') },
    slash: { spoken: t('key.slash') },
    rshift: { spoken: t('key.rshift') },
    up: { spoken: t('key.up') },
    pgdn: { spoken: 'Page Down' },
    lctrl: { spoken: t('key.lctrl') },
    lwin: { name: 'Win', spoken: t('key.lwin') },
    lalt: { name: t('key.lalt.name'), spoken: t('key.lalt') },
    space: { spoken: t('key.space') },
    ralt: { name: t('key.ralt.name'), spoken: t('key.ralt') },
    rctrl: { spoken: t('key.rctrl') },
    left: { spoken: t('key.left') },
    down: { spoken: t('key.down') },
    right: { spoken: t('key.right') },
  },

  /* ---------- Actions ---------- */
  actions: [
    // connect
    {
      id: 'bt-switch-1', cat: 'connect', title: t('bt.switch', { number: 1 }),
      keys: ['fn', '1'], press: 'tap', legend: 'BT 1',
      requires: t('bt.need'),
      feedback: t('bt.switched'),
      note: t('bt.three'),
      keywords: t('words.bt-switch'),
      verified: true,
    },
    {
      id: 'bt-switch-2', cat: 'connect', title: t('bt.switch', { number: 2 }),
      keys: ['fn', '2'], press: 'tap', legend: 'BT 2',
      requires: t('bt.need'),
      feedback: t('bt.switched'),
      note: t('bt.three'),
      keywords: t('words.bt-switch'),
      verified: true,
    },
    {
      id: 'bt-switch-3', cat: 'connect', title: t('bt.switch', { number: 3 }),
      keys: ['fn', '3'], press: 'tap', legend: 'BT 3',
      requires: t('bt.need'),
      feedback: t('bt.switched'),
      note: t('bt.three'),
      keywords: t('words.bt-switch'),
      verified: true,
    },
    {
      id: 'bt-pair-1', cat: 'connect', title: t('bt.pair', { number: 1 }),
      keys: ['fn', '1'], press: 'hold', holdSeconds: 3,
      requires: t('bt.need'),
      feedback: t('bt.pairing'),
      keywords: t('words.bt-pair'),
      verified: true,
    },
    {
      id: 'bt-pair-2', cat: 'connect', title: t('bt.pair', { number: 2 }),
      keys: ['fn', '2'], press: 'hold', holdSeconds: 3,
      requires: t('bt.need'),
      feedback: t('bt.pairing'),
      keywords: t('words.bt-pair'),
      verified: true,
    },
    {
      id: 'bt-pair-3', cat: 'connect', title: t('bt.pair', { number: 3 }),
      keys: ['fn', '3'], press: 'hold', holdSeconds: 3,
      requires: t('bt.need'),
      feedback: t('bt.pairing'),
      keywords: t('words.bt-pair'),
      verified: true,
    },
    {
      id: 'rf-pair', cat: 'connect', title: t('rf.pair'),
      keys: ['fn', 'grave'], press: 'hold', holdSeconds: 3, legend: '2.4G',
      requires: t('rf.need'),
      feedback: t('rf.pairing'),
      keywords: t('words.rf-pair'),
      verified: true,
    },
    {
      id: 'status-check', cat: 'connect', title: t('status.check'),
      keys: ['fn'], press: 'hold',
      indicators: ['grave', '1', '2', '3', 'q', 'w', 'e', 'r'],
      feedback: t('status.lights'),
      keywords: t('words.status-check'),
      verified: true,
    },

    // os
    {
      id: 'os-mac', cat: 'os', title: t('os.mac'),
      keys: ['fn', 'e'], press: 'tap', legend: 'Mac',
      feedback: t('os.blinks', { key: 'E' }),
      note: t('os.mac.note'),
      keywords: t('words.os-mac'),
      verified: true,
    },
    {
      id: 'os-win', cat: 'os', title: t('os.windows'),
      keys: ['fn', 'w'], press: 'tap', legend: 'Win',
      feedback: t('os.blinks', { key: 'W' }),
      keywords: t('words.os-win'),
      verified: true,
    },
    {
      id: 'os-android', cat: 'os', title: t('os.android'),
      keys: ['fn', 'q'], press: 'tap', legend: 'Android',
      feedback: t('os.blinks', { key: 'Q' }),
      keywords: t('words.os-android'),
      verified: true,
    },
    {
      id: 'os-ios', cat: 'os', title: t('os.ios'),
      keys: ['fn', 'r'], press: 'tap', legend: 'iOS',
      feedback: t('os.blinks', { key: 'R' }),
      keywords: t('words.os-ios'),
      verified: true,
    },

    // light
    {
      id: 'light-effect', cat: 'light', title: t('light.effect'),
      keys: ['fn', 'backslash'], press: 'tap', legend: t('cap.effect'),
      note: t('light.effect.note'),
      effects: {
        label: t('light.effect.names'),
        names: [
          'drifting with the flow',
          'following like a shadow',
          'positive dazzling light waves',
          'rotating windmill',
          'rainbow waterfall',
          'blooming wealth',
          'game mode',
          'off',
          'always on',
          'breathing',
          'dreamy rainbow',
          'ready to explode',
          'strolling in the rain',
          'rainbow wheel',
          'button ripples',
          'starry spots',
          'continuous flow',
        ],
      },
      keywords: t('words.light-effect'),
      verified: true,
    },
    {
      id: 'light-color', cat: 'light', title: t('light.colour'),
      keys: ['fn', 'tab'], press: 'tap', legend: t('cap.colour'),
      keywords: t('words.light-color'),
      verified: true,
    },
    {
      id: 'light-up', cat: 'light', title: t('light.up'),
      keys: ['fn', 'up'], press: 'tap', legend: t('cap.brighter'),
      keywords: t('words.light-up'),
      verified: true,
    },
    {
      id: 'light-down', cat: 'light', title: t('light.down'),
      keys: ['fn', 'down'], press: 'tap', legend: t('cap.darker'),
      keywords: t('words.light-down'),
      verified: true,
    },
    {
      id: 'light-slower', cat: 'light', title: t('light.slower'),
      keys: ['fn', 'left'], press: 'tap', legend: t('cap.slower'),
      keywords: t('words.light-slower'),
      verified: true,
    },
    {
      id: 'light-faster', cat: 'light', title: t('light.faster'),
      keys: ['fn', 'right'], press: 'tap', legend: t('cap.faster'),
      keywords: t('words.light-faster'),
      verified: true,
    },
    {
      id: 'knob-light', cat: 'light', title: t('light.knob'),
      keys: ['fn', 'backspace'], press: 'tap', legend: t('cap.knobLight'),
      keywords: t('words.knob-light'),
      verified: false,
      verifyNote: t('light.knob.doubt'),
    },

    // knob
    {
      id: 'knob-mode', cat: 'knob', title: t('knob.mode'),
      keys: ['knob'], press: 'hold',
      feedback: t('knob.mode.lights'),
      keywords: t('words.knob-mode'),
      verified: false,
      verifyNote: t('knob.mode.doubt'),
    },

    // keys
    {
      id: 'key-prtsc', cat: 'keys', title: t('key.press', { key: 'Print Screen' }),
      keys: ['fn', 'u'], press: 'tap', legend: 'PrtSc',
      keywords: t('words.key-prtsc'),
      verified: true,
    },
    {
      id: 'key-scrlk', cat: 'keys', title: t('key.press', { key: 'Scroll Lock' }),
      keys: ['fn', 'i'], press: 'tap', legend: 'ScrLk',
      keywords: t('words.key-scrlk'),
      verified: true,
    },
    {
      id: 'key-pause', cat: 'keys', title: t('key.press', { key: 'Pause' }),
      keys: ['fn', 'o'], press: 'tap', legend: 'Pause',
      keywords: t('words.key-pause'),
      verified: true,
    },
    {
      id: 'key-ins', cat: 'keys', title: t('key.press', { key: 'Insert' }),
      keys: ['fn', 'del'], press: 'tap', legend: 'Ins',
      keywords: t('words.key-ins'),
      verified: true,
    },
    {
      id: 'key-home', cat: 'keys', title: t('key.press', { key: 'Home' }),
      keys: ['fn', 'end'], press: 'tap', legend: 'Home',
      keywords: t('words.key-home'),
      verified: true,
    },
    {
      id: 'win-lock', cat: 'keys', title: t('win.lock'),
      keys: ['fn', 'lwin'], press: 'tap', legend: t('cap.winLock'),
      note: t('win.lock.note'),
      keywords: t('words.win-lock'),
      verified: true,
    },

    // system
    {
      id: 'factory-reset', cat: 'system', title: t('reset'),
      keys: ['fn', 'esc'], press: 'hold', holdSeconds: 3, legend: 'Reset',
      note: t('reset.note'),
      keywords: t('words.factory-reset'),
      verified: true,
    },
  ],

  /* ---------- Knob ---------- */
  knobModes: [
    { id: 'office', name: t('knob.office'), light: t('knob.steady'), right: t('do.volumeUp'), left: t('do.volumeDown'), press: t('do.mute') },
    { id: 'game', name: 'Game', light: t('knob.pulsing'), right: t('do.lightUp'), left: t('do.lightDown'), press: t('do.effect') },
  ],

  /* ---------- F row ----------
   * tap = single press, withFn = Fn + key.
   */
  fRow: {
    macNote: t('fRow.note'),
    mac: [
      { key: 'f1', tap: t('do.screenDown'), withFn: 'F1', verified: true },
      { key: 'f2', tap: t('do.screenUp'), withFn: 'F2', verified: true },
      { key: 'f3', tap: t('do.windows'), withFn: 'F3', manual: 'Conversion window', verified: true },
      { key: 'f4', tap: t('do.desktop'), withFn: 'F4', manual: 'Back to desktop', verified: true },
      { key: 'f5', tap: t('do.keysDown'), withFn: 'F5', verified: false, verifyNote: t('fRow.doubt') },
      { key: 'f6', tap: t('do.keysUp'), withFn: 'F6', verified: false, verifyNote: t('fRow.doubt') },
      { key: 'f7', tap: t('do.previous'), withFn: 'F7', verified: true },
      { key: 'f8', tap: t('do.play'), withFn: 'F8', verified: true },
      { key: 'f9', tap: t('do.next'), withFn: 'F9', verified: true },
      { key: 'f10', tap: t('do.mute'), withFn: 'F10', verified: true },
      { key: 'f11', tap: t('do.volumeDown'), withFn: 'F11', verified: true },
      { key: 'f12', tap: t('do.volumeUp'), withFn: 'F12', verified: true },
    ],
    win: [
      { key: 'f1', tap: 'F1', withFn: t('do.homePage') },
      { key: 'f2', tap: 'F2', withFn: 'Email' },
      { key: 'f3', tap: 'F3', withFn: t('do.switchWindow') },
      { key: 'f4', tap: 'F4', withFn: t('do.explorer') },
      { key: 'f5', tap: 'F5', withFn: t('do.brightness') },
      { key: 'f6', tap: 'F6', withFn: t('do.brightness') },
      { key: 'f7', tap: 'F7', withFn: t('do.previous') },
      { key: 'f8', tap: 'F8', withFn: t('do.play') },
      { key: 'f9', tap: 'F9', withFn: t('do.next') },
      { key: 'f10', tap: 'F10', withFn: t('do.mute') },
      { key: 'f11', tap: 'F11', withFn: t('do.volumeDown') },
      { key: 'f12', tap: 'F12', withFn: t('do.volumeUp') },
    ],
  },

  facts: [
    t('fact.sleep'),
    t('fact.level'),
    t('fact.battery'),
    t('fact.rate'),
    t('fact.firmware'),
    t('fact.software'),
  ],

  troubles: [
    {
      symptom: t('trouble.swapped'),
      fix: t('trouble.swapped.fix'),
      actionId: 'os-mac',
    },
    {
      symptom: t('trouble.dark'),
      fix: t('trouble.dark.fix'),
      actionId: 'light-effect',
    },
    {
      symptom: t('trouble.knob'),
      fix: t('trouble.knob.fix'),
      actionId: 'knob-mode',
    },
    {
      symptom: t('trouble.typing'),
      fix: t('trouble.typing.fix'),
      actionId: 'status-check',
    },
    {
      symptom: t('trouble.win'),
      fix: t('trouble.win.fix'),
      actionId: 'win-lock',
    },
    {
      symptom: t('trouble.lost'),
      fix: t('trouble.lost.fix'),
      actionId: 'factory-reset',
    },
  ],

  sources: [
    { title: t('source.manual1'), url: 'https://manuals.plus/aula/leobog-hi75c-pro-keyboard-manual' },
    { title: t('source.manual2'), url: 'https://manuals.plus/m/450536bfcec5dd7d87cc644509ca63d9a58b13c58fffedd41e36a9edc87cd4d3' },
    { title: t('source.product'), url: 'https://manuals.plus/asin/B0F9PBGWFP' },
  ],
};

if (typeof window !== 'undefined') window.HI75 = HI75;
if (typeof module !== 'undefined') module.exports = HI75;
})();
