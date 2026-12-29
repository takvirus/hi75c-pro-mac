/*
 * What PageLayoutTests.swift runs in the page, in WebKit and with the simulated keyboard: brings the
 * page into every state worth a look, and measures the texts there. Not part of the app.
 * Classic script: sets window.HI75Layout = { STATES, measure }.
 */
(function () {
  'use strict';

  const { keyboard } = window.HI75Bridge.mock;
  const $ = (id) => document.getElementById(id);
  const wait = (ms) => new Promise((resolve) => { setTimeout(resolve, ms); });

  // Until the page has been still for a while; the simulation answers after 150 ms or so.
  async function settle() {
    let last = Date.now();
    const start = last;
    const observer = new MutationObserver(() => { last = Date.now(); });
    observer.observe(document, { subtree: true, childList: true, attributes: true, characterData: true });
    while (Date.now() - last < 350 && Date.now() - start < 6000) await wait(50);
    observer.disconnect();
  }

  const look = (times = 2) => { for (let i = 0; i < times; i += 1) keyboard.handle('wirelessState'); keyboard.handle('labState', {}); };
  const announce = () => window.hi75Event({ type: 'connection', connection: keyboard.isConnected() ? 'wired' : 'none' });
  async function put(change) {
    change();
    announce();
    await settle();
  }
  async function click(id) {
    if (!$(id)) throw new Error(`there is no #${id}`);
    $(id).click();
    await settle();
  }
  const cable = () => put(() => { keyboard.setWireless({ isOn: false }); keyboard.setReceiver(false); keyboard.setConnected(true); keyboard.setCalibrated(true); keyboard.setBackups(true); });
  // On Bluetooth, after a whole read over the receiver, and with the lighting allowed.
  const bluetooth = (isOn = true, access = 'granted') => put(() => {
    keyboard.setCalibrated(true);
    keyboard.setConnected(false);
    keyboard.setReceiver(true);
    keyboard.setWireless({ isOn: false, access: 'granted' });
    look();
    keyboard.setWireless({ isOn: true });
    look();
    if (isOn) keyboard.handle('labSetBluetoothLighting', { isOn });
    keyboard.setWireless({ access });
  });
  async function backups() {
    await click('tab-keyboard');
    if ($('backups-toggle').getAttribute('aria-expanded') !== 'true') await click('backups-toggle');
  }
  async function lab() {
    await click('tab-keyboard');
    if ($('tab-lab').hidden) await click('lab-toggle');
    await click('tab-lab');
  }
  const closeDialogs = () => { for (const dialog of document.querySelectorAll('dialog[open]')) dialog.close(); };
  const frame = () => $('shortcuts-frame').contentWindow;
  async function guide(step) {
    if ($('setup').hidden) { window.hi75Event({ type: 'setup' }); await settle(); }
    await click(`setup-go-${step}`);
  }

  // In this order; each goes on from the one before.
  const STATES = {
    'lighting, cable': async () => { await cable(); await click('tab-light'); },
    'lighting, an effect with its own colors': async () => { await click('effectId-2'); await click('color-1'); },
    'lighting, a long name': () => click('effectId-16'),
    'lighting, off': () => click('effectId-0'),
    'lighting, Windows mode': () => put(() => { $('mock-os-0').click(); }),
    keyboard: async () => { $('mock-os-2').click(); await click('tab-keyboard'); },
    // Every line the section of the app itself can show.
    'keyboard, macOS refuses to open it at login': async () => { await put(() => keyboard.setLoginAnswer('refused')); await click('app-menuBar'); await click('app-login'); },
    'keyboard, switched off in System Settings': async () => { await put(() => keyboard.setLoginAnswer('needs_approval')); await click('app-login'); },
    'keyboard, taken off the list': async () => { await put(() => keyboard.setLoginAnswer('on')); await click('app-login'); await put(() => keyboard.forgetLogin()); window.hi75Event({ type: 'active' }); },
    'keyboard, macOS opens it although the item is off': async () => { await put(() => keyboard.leaveLoginOn()); window.hi75Event({ type: 'active' }); },
    'keyboard, opened at login': () => click('app-login'),
    backups,
    'dialog: restore': () => click(document.querySelector('[data-restore]').id),
    'dialog: colors': async () => { closeDialogs(); await click('restore-colours'); },
    shortcuts: async () => { closeDialogs(); await click('tab-shortcuts'); await wait(600); await frame().document.fonts.ready; },
    'shortcuts, every task, part 1': null, 'shortcuts, every task, part 2': null, 'shortcuts, every task, part 3': null, // below
    'lighting, Bluetooth': async () => { await bluetooth(); await click('tab-light'); },
    'lighting, Bluetooth, viewing only': async () => { keyboard.handle('labSetBluetoothLighting', { isOn: false }); await bluetooth(false); },
    'lighting, Bluetooth, without the permission': () => bluetooth(false, 'denied'),
    'keyboard, Bluetooth': async () => { await bluetooth(false); await click('tab-keyboard'); },
    'dialog: lighting over Bluetooth': () => click('air-switch'),
    lab: async () => { closeDialogs(); await lab(); },
    'dialog: experiments': () => click('bluetooth-switch'),
    'lighting, receiver': async () => { closeDialogs(); await put(() => { keyboard.setWireless({ isOn: false }); }); await click('tab-light'); },
    'keyboard, receiver': () => click('tab-keyboard'),
    'dialog: receiver': () => click('lab-switch'),
    'lighting, no keyboard': async () => { closeDialogs(); await put(() => keyboard.setReceiver(false)); await click('tab-light'); },
    'guide: welcome': async () => { await cable(); await guide('welcome'); },
    ...Object.fromEntries(['connect', 'calibrate', 'backup', 'bluetooth', 'ready'].map((step) => [`guide: ${step}`, () => guide(step)])),
    'guide: calibration': async () => { await put(() => keyboard.setCalibrated(false)); await guide('calibrate'); await click('setup-measure'); },
    calibration: async () => { await click('setup-later'); await click('tab-light'); },
  };
  for (const [i, name] of ['part 1', 'part 2', 'part 3'].entries()) {
    STATES[`shortcuts, every task, ${name}`] = async () => {
      const tasks = [...frame().document.querySelectorAll('.task')];
      const found = [];
      for (const task of tasks.slice(Math.floor((tasks.length * i) / 3), Math.floor((tasks.length * (i + 1)) / 3))) {
        task.click();
        await wait(20);
        found.push(measure());
      }
      return found;
    };
  }

  /* ---------- Measuring ---------- */

  const isInline = (el) => ['inline', 'contents'].includes(el.ownerDocument.defaultView.getComputedStyle(el).display);
  const isSeen = (el) => el.checkVisibility({ visibilityProperty: true }) && !el.closest('.mock-bar, .skip');
  const near = 0.75; // of a pixel

  // The element whose own words these are, and the lines and the box they take.
  function wordsOf(el) {
    const range = el.ownerDocument.createRange();
    const rects = [];
    for (const node of el.childNodes) {
      if (node.nodeType !== 3 || !node.data.trim()) continue;
      range.selectNodeContents(node);
      rects.push(...[...range.getClientRects()].filter((r) => r.width > 0));
    }
    if (rects.length === 0) return null;
    const lines = [];
    for (const r of rects) if (!lines.some((y) => Math.abs(y - r.bottom) < r.height / 2)) lines.push(r.bottom);
    return { lines: lines.length, left: Math.min(...rects.map((r) => r.left)), right: Math.max(...rects.map((r) => r.right)) };
  }

  // What has to stay on one line, whatever the language.
  const ONE_LINE = {
    header: '.topbar h1, .wordmark, .tab span, .pill .words, .language, .app-version, .os-mode-hint',
    headings: 'h1, h1 span, .panels h2, .panels h2 span, .panels h3, .panels h3 span, .field h3, .setup h2, .notice h2',
    buttons: '.btn, .btn span, .link-btn, .step-btn, .chip, .chip span, .press, .task-combo span',
    legends: '.main, .printed, .symbol, .fn-legend, .knob-face span',
  };
  const kindOf = (el) => (Object.entries(ONE_LINE).find(([, selector]) => el.matches(selector)) || ['texts'])[0];

  // [{ kind, text, lines, over }]: over: how many pixels it goes out of what holds it.
  function measureIn(doc) {
    const found = [];
    for (const el of doc.body.querySelectorAll('*')) {
      if (['SCRIPT', 'STYLE', 'TITLE'].includes(el.tagName) || el.ownerSVGElement || !isSeen(el)) continue;
      const words = wordsOf(el);
      if (!words) continue;
      let holder = el;
      while (isInline(holder) || holder.matches('.main, .symbol, .printed, .fn-legend')) holder = holder.parentElement;
      // Texts that scroll sideways by design.
      if (holder.closest('.dump')) continue;
      const box = holder.getBoundingClientRect();
      const over = Math.max(box.left - words.left, words.right - box.right, 0);
      // The words of a dialog are what is in front; what is behind it was measured before.
      found.push({ kind: kindOf(el), text: el.textContent.trim().slice(0, 60), lines: words.lines, over: over > near ? Math.round(over * 10) / 10 : 0, where: `${holder.tagName.toLowerCase()}${holder.id ? `#${holder.id}` : ''}.${holder.className}` });
    }
    return found;
  }

  // A legend and the shape or the sign next to it.
  function touching(doc) {
    const pairs = [...doc.querySelectorAll('.front, .top-modifier')].filter(isSeen).flatMap((el) => {
      const parts = [...el.children].filter((c) => c.checkVisibility() && !c.matches('.top-modifier .main')).map((c) => c.getBoundingClientRect());
      return parts.length === 2 ? [[el, parts.sort((a, b) => a.left - b.left)]] : [];
    });
    const box = (el) => el.getBoundingClientRect();
    return pairs.filter(([el, [a, b]]) => a.right > b.left + near || a.left < box(el).left - near || b.right > box(el).right + near).map(([el]) => el.textContent);
  }

  function measure() {
    const docs = [document, ...($('shortcuts-frame') && isSeen($('shortcuts-frame')) ? [frame().document] : [])];
    const bar = document.querySelector('.topbar');
    const middles = [...bar.querySelectorAll('.brand, .tab, .pill, .os-mode-hint, .languages')]
      .filter((el) => isSeen(el) && el.textContent.trim()).map((el) => el.getBoundingClientRect()).map((r) => (r.top + r.bottom) / 2);
    return {
      header: { height: bar.offsetHeight, isOneLine: Math.max(...middles) - Math.min(...middles) < 4 },
      sideways: docs.filter((doc) => doc.documentElement.scrollWidth > doc.documentElement.clientWidth).length,
      touching: docs.flatMap(touching),
      texts: docs.flatMap(measureIn),
    };
  }

  window.HI75Layout = { STATES, settle, measure };
})();
