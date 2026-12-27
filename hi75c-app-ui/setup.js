/*
 * The setup guide: its steps, what each can show, and its drawings. app.js shows it.
 * Classic script: sets window.HI75Setup in the browser, module.exports in node.
 *
 * To add a step: a line in STEPS, STATES, stateOf and isDone, a screen for each of its states in
 * app.js, and the name in SetupStep of the driver. To add a state: STATES, stateOf and a screen.
 * `node check.mjs` goes red until all of them agree and a check has opened it.
 */
(function () {
  'use strict';

  const STEPS = ['welcome', 'connect', 'calibrate', 'backup', 'bluetooth', 'ready'];

  // Every state a step can be in.
  const STATES = {
    welcome: ['intro'],
    connect: ['looking', 'failed', 'missing', 'receiver', 'bluetooth', 'unknown', 'other', 'found'],
    calibrate: ['looking', 'cable', 'intro', 'running', 'done'],
    backup: ['looking', 'cable', 'none', 'saving', 'failed', 'saved', 'existing'],
    bluetooth: ['looking', 'cable', 'waiting', 'ask', 'denied', 'granted'],
    ready: ['looking', 'partial', 'complete'],
  };

  /* facts: what the app knows, see setupFacts in app.js. Nothing here is what the user claims. */

  const DONE = {
    welcome: () => true,
    // A calibration cannot come from anywhere but a keyboard that was on the cable.
    connect: (f) => f.isUsable || f.wasConnected || f.isCalibrated,
    calibrate: (f) => f.isCalibrated,
    backup: (f) => f.backup === 'saved' || f.backups > 0,
    bluetooth: (f) => f.hasAccess,
    ready: () => false,
  };
  const isDone = (step, facts) => Boolean(DONE[step](facts));

  // The steps that ask something of the user, and can be left out.
  const TASKS = STEPS.slice(1, -1);

  const STATE_OF = {
    welcome: () => 'intro',
    connect: (f) => {
      if (f.hasFailed) return 'failed';
      if (f.isUsable) return 'found';
      if (f.isWired) return f.model ? 'other' : 'unknown';
      if (f.isOnBluetooth) return 'bluetooth';
      return f.isReceiverIn ? 'receiver' : 'missing';
    },
    calibrate: (f) => {
      if (f.isMeasuring && f.isUsable) return 'running';
      if (f.isCalibrated) return 'done';
      return f.isUsable ? 'intro' : 'cable';
    },
    backup: (f) => {
      if (f.backup === 'saving' || f.backup === 'saved') return f.backup;
      if (f.backups > 0) return 'existing';
      if (!f.isUsable) return 'cable';
      return f.backup === 'failed' ? 'failed' : 'none';
    },
    bluetooth: (f) => {
      if (f.hasAccess) return 'granted';
      if (f.isWired) return 'cable';
      if (!f.isOnBluetooth) return 'waiting';
      return f.access === 'not_determined' ? 'ask' : 'denied';
    },
    ready: (f) => (TASKS.every((step) => isDone(step, f)) ? 'complete' : 'partial'),
  };
  // Nothing is said about the keyboard before the first answer, whether that is good or bad.
  const stateOf = (step, facts) => (step !== STEPS[0] && !facts.hasStatus && !facts.hasFailed ? 'looking' : STATE_OF[step](facts));

  // What the list of steps says: a step that was passed without being done was skipped.
  function progressOf(step, current, facts) {
    if (step === current) return 'current';
    if (isDone(step, facts)) return 'done';
    if (!facts.hasStatus) return 'next'; // not known yet
    return STEPS.indexOf(step) < STEPS.indexOf(current) ? 'skipped' : 'next';
  }

  /* Where the guide starts, from the address of the page; see AppOrigin.start(in:setup:).
     Without either name there is no guide, as it was completed before. */
  function fromAddress(search) {
    const values = new URLSearchParams(search);
    const [first, again] = [values.get('setup'), values.get('setupAgain')];
    const asked = first || again;
    return { step: asked && (STEPS.includes(asked) ? asked : STEPS[0]), isComplete: !first };
  }

  /* ---------- Drawings ----------
     [tag, attributes, text]. Lines take the colour of the text; `accent` marks what matters. */

  const PLUG = [
    ['rect', { x: 15, y: 5, width: 10, height: 8, rx: 2.5 }],
    ['rect', { x: 11, y: 13, width: 18, height: 13, rx: 3 }],
    ['path', { d: 'M20 26v9' }],
  ];
  const RUNE = [['path', { d: 'M12 13l16 14-8 7V6l8 7-16 14' }]];
  const moved = (x, y, shapes) => ['g', { transform: `translate(${x} ${y})` }, null, shapes];

  // The mode switch, set to the end that has the sign. Which end that is on the case is not claimed.
  const switchTo = (sign) => [
    ['rect', { x: 52, y: 44, width: 104, height: 32, rx: 16 }],
    ['circle', { cx: 69, cy: 60, r: 10, class: 'faint' }],
    ['circle', { cx: 104, cy: 60, r: 10, class: 'faint' }],
    ['circle', { cx: 139, cy: 60, r: 12, class: 'accent-fill' }],
    moved(168, 40, sign),
  ];

  const DRAWINGS = {
    cable: { box: '0 0 40 40', shapes: PLUG },
    bluetooth: { box: '0 0 40 40', shapes: RUNE },
    save: { box: '0 0 40 40', shapes: [['path', { d: 'M20 6v18M12.5 17l7.5 7.5 7.5-7.5M7 26v5a3 3 0 0 0 3 3h20a3 3 0 0 0 3-3v-5' }]] },
    about: { box: '0 0 40 40', shapes: [['circle', { cx: 20, cy: 20, r: 14 }], ['path', { d: 'M20 18.5v8.5M20 13v.2' }]] },
    done: { box: '0 0 16 16', shapes: [['path', { d: 'M3.5 8.5l3 3 6-7' }]] },
    skipped: { box: '0 0 16 16', shapes: [['path', { d: 'M4 8h8' }]] },
    plugIn: {
      box: '0 0 240 120',
      shapes: [
        ['rect', { x: 10, y: 56, width: 112, height: 48, rx: 6 }],
        ['path', { d: 'M20 68h76M20 80h92M20 92h14M42 92h38M88 92h24', class: 'faint' }],
        ['circle', { cx: 108, cy: 68, r: 4 }],
        ['rect', { x: 162, y: 42, width: 58, height: 40, rx: 4 }],
        ['path', { d: 'M154 90h74l-5 8h-64z' }],
        ['path', { d: 'M66 56V36c0-10 6-16 16-16h46c10 0 14 6 14 16v44c0 9 3 14 12 14', class: 'accent' }],
        ['path', { d: 'M61 56v-8h10v8', class: 'accent' }],
      ],
    },
    unplug: {
      box: '0 0 240 120',
      shapes: [
        ['rect', { x: 10, y: 56, width: 112, height: 48, rx: 6 }],
        ['path', { d: 'M20 68h76M20 80h92M20 92h14M42 92h38M88 92h24', class: 'faint' }],
        ['circle', { cx: 108, cy: 68, r: 4 }],
        ['rect', { x: 162, y: 42, width: 58, height: 40, rx: 4 }],
        ['path', { d: 'M154 90h74l-5 8h-64z' }],
        ['path', { d: 'M66 23c0-8 6-13 14-13h48c10 0 14 6 14 16v54c0 9 3 14 12 14', class: 'accent' }],
        ['path', { d: 'M61 23h10v11h-10z', class: 'accent' }],
        ['path', { d: 'M66 42v.5M66 49v.5', class: 'faint' }],
      ],
    },
    switchToCable: { box: '0 0 240 120', shapes: switchTo(PLUG) },
    switchToBluetooth: { box: '0 0 240 120', shapes: switchTo(RUNE) },
    allow: {
      box: '0 0 300 56',
      shapes: [
        ['rect', { x: 1, y: 1, width: 298, height: 54, rx: 8 }],
        ['rect', { x: 14, y: 14, width: 28, height: 28, rx: 7 }],
        ['path', { d: 'M20 24h16M20 31h3M26 31h10', class: 'faint' }],
        ['text', { x: 54, y: 34 }, 'Hi75C Pro'],
        ['rect', { x: 242, y: 16, width: 42, height: 24, rx: 12, class: 'accent-fill' }],
        ['circle', { cx: 272, cy: 28, r: 9, class: 'knob-on' }],
      ],
    },
  };

  const API = { STEPS, STATES, TASKS, isDone, stateOf, progressOf, fromAddress, DRAWINGS };

  if (typeof window !== 'undefined') window.HI75Setup = API;
  if (typeof module !== 'undefined') module.exports = API;
})();
