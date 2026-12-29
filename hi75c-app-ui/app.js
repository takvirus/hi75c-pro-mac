/*
 * Hi75C Pro control panel.
 * Part 1 is pure logic (write queue, calibration wizard) and is exported for check.mjs.
 * Part 2 is the page and runs only in a browser.
 */
(function () {
  'use strict';

  const inNode = typeof module !== 'undefined';
  const FX = inNode ? require('./effects.js') : window.HI75FX;
  // Texts are { vi, en } until they are put on the page; see i18n.js.
  const SETUP = inNode ? require('./setup.js') : window.HI75Setup;
  const T = inNode ? require('./strings.js') : window.HI75TEXT;
  const { t, say, both, map, join, isText } = T;

  /* ==================== Part 1: pure logic ==================== */

  const SLOT_FIELDS = ['brightness', 'speed', 'color'];

  /* A "reading" is what readState returns: { effectId, slots, settings, palette, rawHex, trailerOK }.
     An "intent" is one choice on the page: { field, value }.
     A "patch" is what setLighting takes. It always names its effect, the one on screen when the
     choice was made, so a write cannot land in an effect the user is not looking at. */

  const intentPatch = (reading, { field, value }) => ({ effectId: reading.effectId, [field]: value });

  // The settings of the current effect. null when it has none to change: the light is off, or the
  // number is no effect at all, even though the reading lists a slot for it.
  const slotOf = (reading) => (FX.isAdjustable(reading.effectId) && reading.slots.find((s) => s.effect === reading.effectId)) || null;

  function applyPatch(reading, patch) {
    const { effectId } = patch;
    const changes = Object.fromEntries(SLOT_FIELDS.filter((f) => patch[f] !== undefined).map((f) => [f, patch[f]]));
    const slots = reading.slots.map((s) => (s.effect === effectId ? { ...s, ...changes } : s));
    return { ...reading, effectId, slots };
  }

  function isNoop(reading, patch) {
    const slot = slotOf(reading) || {};
    return Object.keys(patch).every((f) => (f === 'effectId' ? reading.effectId : slot[f]) === patch[f]);
  }

  /* ---------- Write queue ----------
     At most one write in flight. Intents that arrive meanwhile are coalesced, latest wins. */

  const createQueue = (reading) => ({ confirmed: reading, inflight: null, pending: [], error: null, saved: false });

  // What the controls show: the confirmed state plus everything the user has asked for since.
  const queueView = (q) => [q.inflight, ...q.pending].filter(Boolean).reduce(applyPatch, q.confirmed);

  function coalesce(pending, patch) {
    const last = pending[pending.length - 1];
    if (!last) return [patch];
    // Settings for two effects are never merged. Passing through an effect without changing
    // anything there needs no write of its own.
    const isPassedThrough = !SLOT_FIELDS.some((f) => last[f] !== undefined);
    if (last.effectId === patch.effectId || isPassedThrough) return [...pending.slice(0, -1), { ...last, ...patch }];
    return [...pending, patch];
  }

  // Start the next write if none is running, skipping intents the keyboard already satisfies.
  function advance(q) {
    if (q.inflight) return q;
    const pending = q.pending.slice();
    while (pending.length > 0 && isNoop(q.confirmed, pending[0])) pending.shift();
    const inflight = pending.shift() || null;
    return { ...q, inflight, pending };
  }

  function queueReduce(q, event) {
    switch (event.type) {
      case 'intent': {
        const view = queueView(q);
        const patch = intentPatch(view, event);
        if (isNoop(view, patch)) return { ...q, error: null };
        return advance({ ...q, pending: coalesce(q.pending, patch), error: null, saved: false });
      }
      case 'written': {
        const next = advance({ ...q, confirmed: event.reading, inflight: null });
        return { ...next, saved: !next.inflight };
      }
      case 'failed': {
        // Dropping the pending intents too: they were chosen on top of a change that never happened.
        const field = SLOT_FIELDS.find((f) => q.inflight && q.inflight[f] !== undefined) || 'effectId';
        return { ...q, inflight: null, pending: [], error: { field, code: event.code, message: event.message }, saved: false };
      }
      case 'synced': // an independent read; ignored while a write is running
        return q.inflight ? q : { ...q, confirmed: event.reading };
      default:
        return q;
    }
  }

  /* ---------- Calibration wizard ----------
     brightness -> max -> speed (skippable) -> save -> done
     The conclusions here only guide the user. What gets saved is the evidence, the dumps
     themselves, and the bridge draws its own conclusion from them. */

  const wizardInitial = () => ({
    step: 'brightness', detection: null, brightnessMax: null, evidence: {}, message: null,
  });

  function maxProblem(state, value) {
    const seen = Math.max(state.detection.from, state.detection.to);
    if (!Number.isInteger(value) || value > 9) return t('wizard.maxTooHigh', { level: String(value) });
    if (value < 1) return t('wizard.maxIsZero');
    if (value < seen) return t('wizard.maxTooLow', { level: value, seen });
    return null;
  }

  function wizardReduce(state, event) {
    const retry = (message) => ({ ...state, message });
    switch (event.type) {
      case 'analyzed': {
        const r = event.result;
        if (state.step !== 'brightness' && state.step !== 'speed') return state;
        if (!r.ok) return retry(r.message || t('wizard.noChange'));
        if (state.step === 'brightness') {
          if (!FX.SLOT_BASES.includes(r.slotBase) || !Number.isInteger(r.offset)) return retry(t('wizard.unclear'));
          return { ...state, step: 'max', detection: r, evidence: { before: event.before, after: event.after }, message: null };
        }
        if (r.slotBase !== state.detection.slotBase) return retry(t('wizard.mismatch'));
        return {
          ...state, step: 'save', message: null,
          evidence: { ...state.evidence, speedBefore: event.before, speedAfter: event.after },
        };
      }
      case 'maxRead': {
        if (state.step !== 'max') return state;
        const bytes = FX.hexToBytes(event.rawHex);
        if (bytes[FX.EFFECT_OFFSET] !== state.detection.effectId) {
          return { ...wizardInitial(), message: t('wizard.effectChanged') };
        }
        const value = bytes[state.detection.offset];
        const problem = maxProblem(state, value);
        if (problem) return retry(problem);
        return { ...state, step: 'speed', brightnessMax: value, evidence: { ...state.evidence, maxSnapshot: event.rawHex }, message: null };
      }
      case 'skip':
        return state.step === 'speed' ? { ...state, step: 'save', message: null } : state;
      case 'saveFailed':
        if (state.step !== 'save') return state;
        // Sending the same evidence again cannot help, so measure again.
        if (event.code === 'calibration_inconclusive') return { ...wizardInitial(), message: event.message };
        return retry(event.message || t('wizard.notSaved'));
      case 'retrySave':
        return state.step === 'save' ? retry(null) : state;
      case 'saved':
        return state.step === 'save' ? { ...state, step: 'done', message: null } : state;
      default:
        return state;
    }
  }

  /* ---------- Small decisions ---------- */

  // Another window or command has the keyboard for a moment. What is on screen stays, with a
  // note, and the next poll tries again.
  const isBusy = (error) => Boolean(error) && error.code === 'busy';

  // What a write can fail with when the cable goes away: before it, during the reads it starts
  // with, or once it was sent. The last has other causes too, so this only says "maybe"; the page
  // mentions it only if the keyboard then turns out to be gone.
  const LOST_CABLE_CODES = ['device_not_found', 'usb_error', 'write_verification_failed', 'palette_verification_failed', 'colour_not_selected'];
  const mayHaveLostCable = (error) => LOST_CABLE_CODES.includes(error.code);

  // Two writes put a colour to use. With this code the first one stands, so "not saved" would be wrong.
  const colourProblem = (error) => (error.code === 'colour_not_selected' ? error.message : t('notSaved', { reason: error.message }));

  // What to call the colour of a slot: the factory's by name, any other by its number.
  const colourName = (colours, id) => {
    const own = colours && colours[id];
    if (own && !own.isFactory) return `#${own.rgb.toUpperCase()}`;
    return (FX.COLORS.find((c) => c.id === id) || { name: t('number', { value: id }) }).name;
  };

  const lowerCase = (name) => (isText(name) ? map(name, (s) => s.toLowerCase()) : name.toLowerCase());

  /* ---------- Over Bluetooth and the 2.4G receiver ----------
     `wirelessState` gives raw numbers, and null for what did not arrive in the last read. */

  const unknownNumber = (value) => t('unknown.value', { value });

  // What the pill says about the battery. On USB power the keyboard may report 0 whatever it holds.
  function batteryText({ percent, isOnUSBPower }) {
    if (percent > 100) return t('battery.unknown', { value: percent });
    if (!isOnUSBPower) return t('battery.percent', { percent });
    return percent === 0 ? t('battery.onPower') : t('battery.percentOnPower', { percent });
  }

  // By how full it is, from the fullest. A number that cannot be true gets the last one.
  const BATTERY_LEVELS = [
    { from: 70, icon: 'battery-full' },
    { from: 35, icon: 'battery-medium' },
    { from: 15, icon: 'battery-low' },
    { from: 0, icon: 'battery-warning' },
  ];
  const ON_POWER = { icon: 'battery-charging' };

  function batteryLevel({ percent, isOnUSBPower }) {
    if (percent > 100) return BATTERY_LEVELS.at(-1);
    return isOnUSBPower ? ON_POWER : BATTERY_LEVELS.find(({ from }) => percent >= from);
  }

  // The effect the keyboard is on, or null when the numbers do not say: none arrived, it is no
  // effect, or the game mode's number and its flag contradict each other.
  function wirelessEffect({ effectId, gameFlag }) {
    const effect = effectId === null ? null : FX.effectById(effectId);
    return effect && gameFlag === (effectId === FX.CUSTOM_FLAG_EFFECT ? 1 : 0) ? effect : null;
  }

  // Brightness, speed and colour of that effect as text: null when they did not arrive, else a list
  // of those it uses.
  function wirelessSlot(config, brightnessMax) {
    const effect = wirelessEffect(config);
    const { slot } = config;
    if (!effect || !FX.isAdjustable(effect.id) || !slot) return null;
    const { brightness, speed, color } = slot;
    const known = FX.COLORS.find((c) => c.id === color);
    return [
      { name: t('brightness'), text: brightness === 0 ? t('off') : brightness > brightnessMax ? unknownNumber(brightness) : `${brightness} / ${brightnessMax}` },
      effect.takesSpeed && { name: t('speed'), text: speed > FX.SPEED_MAX ? unknownNumber(speed) : `${speed} (0–${FX.SPEED_MAX})` },
      effect.takesColor && { name: t('colourSlot'), text: known ? known.name : unknownNumber(color) },
    ].filter(Boolean);
  }

  const settingText = {
    sleepTimer: (value) => (FX.SLEEP_PRESETS.includes(value) ? FX.sleepText(value) : t('sleep.notAPreset', { time: FX.sleepText(value), value })),
    knobMode: (value) => (FX.KNOB_MODES.find((m) => m.id === value) || { name: t('unknown.valueAlone', { value }) }).name,
    debounce: (value) => t('number', { value }),
  };

  function wirelessSetting(config, name) {
    const value = config[name];
    if (value === null) return t('wireless.valueMissing');
    return name === 'sleepTimer' && value > FX.SLEEP_MAX ? t('unknown.valueAlone', { value }) : settingText[name](value);
  }

  /* ---------- The lab ---------- */

  // Round 1, which is over. Round 2 has no buttons: the app does not open it.
  const LAB_CONCLUDED = { X1: t('lab.X1.name'), X2: t('lab.X2.name'), X3: t('lab.X3.name'), X4: t('lab.X4.name') };

  const LAB_GAPS = {
    no_reply: t('lab.gap.no_reply'),
    incomplete: t('lab.gap.incomplete'),
    contradicted: t('lab.gap.contradicted'),
    error_bit: t('lab.gap.error_bit'),
    bad_trailer: t('lab.gap.bad_trailer'),
    keys_in_use: t('lab.gap.keys_in_use'),
  };

  function changesText(changes) {
    if (changes.length === 0) return t('lab.noChange');
    return t('lab.count', { count: changes.length, changes: join(changes.map((c) => t('lab.change', c)), ', ') });
  }

  // What one experiment showed, as sentences. The first is the verdict.
  function labResultText({ intended, sends, isEchoed, isRefused, early, late, events, verdict, undo }) {
    const look = ({ changes, gap }) => (changes ? changesText(changes) : LAB_GAPS[gap]);
    const said = {
      asExpected: intended.length === 0 ? t('lab.verdict.same') : t('lab.verdict.changed'),
      ignored: t('lab.verdict.ignored'),
      unconfirmed: t('lab.verdict.unconfirmed'),
      unexpected: undo === 'undone' ? t('lab.verdict.undone') : t('lab.verdict.unknown'),
    }[verdict];
    return [
      said,
      verdict === 'unexpected' && undo === 'undone' && t('lab.verdict.check'),
      isEchoed ? t('lab.echo.same', { sends }) : isRefused ? t('lab.echo.refused', { sends }) : t('lab.echo.none', { sends }),
      t('lab.look.early', { changes: look(early) }),
      t('lab.look.late', { changes: look(late) }),
      events.length > 0 && t('lab.events', { events: events.join('; ') }),
    ].filter(Boolean);
  }

  const CENSUS_ENDS = {
    finished: ({ wanted }) => t('lab.census.end.finished', { wanted }),
    stopped: (count) => t('lab.census.end.stopped', count),
    timeout: (count) => t('lab.census.end.timeout', count),
    silence: (count) => t('lab.census.end.silence', count),
    not_on_bluetooth: (count) => t('lab.census.end.not_on_bluetooth', count),
    no_access: (count) => t('lab.census.end.no_access', count),
    not_opened: () => t('lab.census.end.not_opened'),
  };

  function ageText(seconds) {
    const minutes = Math.round(seconds / 60);
    if (minutes < 60) return t('lab.age.minutes', { count: minutes });
    return minutes < 48 * 60 ? t('lab.age.hours', { count: Math.round(minutes / 60) }) : t('lab.age.days', { count: Math.round(minutes / 1440) });
  }

  // What the many reads over Bluetooth showed, as sentences. The first says how they ended.
  // `time` gives the text of a date.
  function censusText({ wanted, end, reads, indexes, groups, isWhole, receiver }, time) {
    const ended = CENSUS_ENDS[end]({ done: reads.length, wanted });
    if (reads.length === 0) return [ended];
    const rare = indexes.filter((i) => i.seen < 2).map((i) => i.index);
    const unsteady = indexes.filter((i) => i.payloads.length > 1).map((i) => i.index);
    const packets = (list) => (list.length > 0 ? list.join(' ') : t('lab.compare.noPackets'));
    return [
      ended,
      isWhole ? t('lab.census.whole') : t('lab.census.notWhole'),
      rare.length > 0 && t('lab.census.rare', { packets: packets(rare) }),
      unsteady.length > 0 && t('lab.census.unsteady', { packets: packets(unsteady) }),
      !isWhole && rare.length === 0 && unsteady.length === 0 && t('lab.census.badEnd'),
      t('lab.census.seen', { list: join(indexes.map(({ index, seen }) => t('lab.census.seenOne', { index, seen })), ', ') }),
      t('lab.census.groups', { list: join(groups.map((g) => t('lab.census.group', { packets: packets(g.packets), count: g.count })), '; ') }),
      receiver
        ? t('lab.census.against', { time: time(receiver.readAt), age: ageText(receiver.ageSeconds), packets: packets(receiver.packets), changes: changesText(receiver.changes) })
        : t('lab.census.noReceiver'),
    ].filter(Boolean);
  }

  // Why there is nothing to write over Bluetooth yet; the driver's side is BluetoothProblem.Kind.
  const BLUETOOTH_PROBLEMS = {
    no_reads: () => t('lab.bt.problem.no_reads'),
    keys_used: () => t('lab.bt.problem.keys_used'),
    reconnected: () => t('lab.bt.problem.reconnected'),
    missing: (packets) => t('lab.bt.problem.missing', { packets }),
    unsteady: (packets) => t('lab.bt.problem.unsteady', { packets }),
    differs: (packets) => t('lab.bt.problem.differs', { packets }),
    link_flag: (packets) => t('lab.bt.problem.link_flag', { packets }),
    receiver_never: () => t('lab.bt.problem.receiver_never'),
    receiver_old: () => t('lab.bt.problem.receiver_old'),
    receiver_cable: () => t('lab.bt.problem.receiver_cable'),
    receiver_unwatched: () => t('lab.bt.problem.receiver_unwatched'),
    receiver_written: () => t('lab.bt.problem.receiver_written'),
  };

  function bluetoothProblemsText(problems) {
    const lines = problems.map(({ kind, packets }) => BLUETOOTH_PROBLEMS[kind](packets.join(' ')));
    return problems.some(({ kind }) => kind.startsWith('receiver_')) ? [...lines, t('lab.bt.receiverAgain')] : lines;
  }

  // The driver's side is BluetoothVerdict. After the last two nothing is written over Bluetooth any more.
  const BLUETOOTH_VERDICTS = {
    nothingWrongSeen: t('lab.bt.verdict.nothingWrongSeen'),
    applied: t('lab.bt.verdict.applied'),
    notApplied: t('lab.bt.verdict.notApplied'),
    notConfirmed: t('lab.bt.verdict.notConfirmed'),
    unclear: t('lab.bt.verdict.unclear'),
    silentEarly: t('lab.bt.verdict.silentEarly'),
    unknown: t('lab.bt.verdict.unknown'),
    unexpected: t('lab.bt.verdict.unexpected'),
  };
  const BLUETOOTH_BAD = ['unknown', 'unexpected'];

  // The driver's side is BluetoothRun.Check.Kind: what the first whole read over 2.4G after a run found.
  const BLUETOOTH_CHECKS = {
    as_intended: ({ time }) => t('lab.bt.check.as_intended', { time }),
    as_before: ({ time }) => t('lab.bt.check.as_before', { time }),
    other: ({ time, changes }) => t('lab.bt.check.other', { time, changes }),
  };

  // What one experiment over Bluetooth showed, as sentences. The first is the verdict.
  function bluetoothRunText({ intended, packets, reads, events, isStoredSeen, verdict, check }, time) {
    const echoed = packets.filter((p) => p.isEchoed);
    const refused = packets.find((p) => p.isRefused);
    const unsent = packets.find((p) => p.sendStatus !== 0);
    const arrived = [...new Set(reads.flatMap((r) => r.packets.map((p) => p.index)))].sort();
    const isLastSent = packets.length === 10;
    return [
      BLUETOOTH_VERDICTS[verdict],
      BLUETOOTH_BAD.includes(verdict) && t('lab.bt.verdict.cable'),
      intended.length > 0 && t('lab.bt.result.intended', { changes: changesText(intended) }),
      t('lab.bt.result.sent', { sent: packets.length, echoed: echoed.length }),
      unsent && t('lab.bt.result.unsent', { packet: unsent.index, status: unsent.sendStatus }),
      refused && t('lab.bt.result.refused', { packet: refused.index }),
      echoed.length > 0 && t('lab.bt.result.slowest', { ms: Math.max(...echoed.map((p) => p.echoMs)) }),
      t('lab.bt.result.reads', { reads: reads.length, packets: arrived.length > 0 ? arrived.join(' ') : t('lab.compare.noPackets') }),
      events.length > 0 && t('lab.events', { events: join(events.map((e) => t('lab.bt.result.event', { event: e.text, ms: e.afterMs })), '; ') }),
      isLastSent && (isStoredSeen ? t('lab.bt.result.stored') : t('lab.bt.result.notStored')),
      check ? BLUETOOTH_CHECKS[check.kind]({ time: time(check.readAt), changes: changesText(check.changes) })
        : !BLUETOOTH_BAD.includes(verdict) && t('lab.bt.check.none'),
    ].filter(Boolean);
  }

  // The driver's side is BluetoothLightingReply.State: what stands in the way of the lighting over Bluetooth.
  const AIR_STATES = {
    ready: t('air.state.ready'),
    locked: t('air.state.locked'),
    unsaved: t('lab.bt.unsaved'),
    held: t('air.state.held'),
    review: t('air.state.review'),
    none: t('air.state.none'),
    stale: t('air.state.stale'),
    game_mode: t('air.state.game_mode'),
  };

  // How much each of them matters: nothing to do, something to do first, or writing has stopped.
  const AIR_LEVELS = {
    ready: 'info',
    locked: 'stopped',
    unsaved: 'attention',
    held: 'stopped',
    review: 'stopped',
    none: 'attention',
    stale: 'attention',
    game_mode: 'attention',
  };

  // The driver's side is BluetoothLightingOutcome.
  const AIR_OUTCOMES = {
    applied: (time) => t('air.outcome.applied', { time }),
    sent: (time) => t('air.outcome.sent', { time }),
    notApplied: (time) => t('air.outcome.notApplied', { time }),
    notConfirmed: (time) => t('air.outcome.notConfirmed', { time }),
    changed: (time) => t('air.outcome.changed', { time }),
    held: (time) => t('air.outcome.held', { time }),
    unexpected: (time) => t('air.outcome.unexpected', { time }),
  };

  // Where the settings the app writes from come from.
  const airSourceText = ({ source, at }, time) => (source === 'receiver' ? t('air.source.receiver', { time: time(at) }) : t('air.source.bluetooth', { time: time(at) }));

  // How the last change went; null once a whole read has said more. The two times are of the same second, or in order.
  const airOutcomeText = ({ last, known }, time) => (last && (!known || known.source === 'bluetooth' || last.time >= known.at) ? AIR_OUTCOMES[last.outcome](time(last.time)) : null);

  // Whether the many reads can start, or how far they are. `wireless` is null while the cable is in.
  function censusLinkText({ running }, wireless) {
    if (running) return t('lab.census.running', running);
    if (!wireless || wireless.link !== 'bluetooth') return t('lab.census.other');
    return wireless.access === 'granted' ? t('lab.census.ready') : t('lab.census.noAccess');
  }

  // Where the lab stands with the keyboard. `wireless` is null while the cable is in.
  function labLinkText(lab, wireless) {
    if (!lab.isOnReceiver || !wireless) return t('lab.link.other');
    if (wireless.access !== 'granted') return t('lab.link.noAccess');
    if (wireless.lastRead === 'no_answer') return t('lab.link.silent');
    if (!lab.read) return t('lab.link.waiting');
    return lab.read.isComplete ? t('lab.link.whole') : t('lab.link.partial');
  }

  const BACKUPS_SHOWN = 20;

  // Takes the reply of listBackups, which has the newest first. The original stands apart.
  function splitBackups({ backups, original }) {
    const pinned = (original.state === 'saved' && backups.find((b) => b.id === original.id)) || null;
    const others = backups.filter((b) => b !== pinned);
    return { original: pinned, shown: others.slice(0, BACKUPS_SHOWN), older: others.slice(BACKUPS_SHOWN) };
  }

  if (inNode) {
    module.exports = {
      SLOT_FIELDS, slotOf, createQueue, queueView, queueReduce,
      wizardInitial, wizardReduce, isBusy, mayHaveLostCable, colourProblem, colourName, splitBackups,
      batteryText, batteryLevel, wirelessEffect, wirelessSlot, wirelessSetting,
      LAB_CONCLUDED, LAB_GAPS, labResultText, labLinkText, CENSUS_ENDS,
      AIR_STATES, AIR_LEVELS, AIR_OUTCOMES, airSourceText, airOutcomeText,
      BLUETOOTH_PROBLEMS, BLUETOOTH_VERDICTS, BLUETOOTH_BAD, BLUETOOTH_CHECKS, bluetoothProblemsText, bluetoothRunText,
    };
    return;
  }

  /* ==================== Part 2: the page ==================== */

  const SHORTCUTS_URL = 'shortcuts/index.html';
  const TICK_MS = 2000; // status poll, and re-reading the lighting while its tab is open
  const SNAPSHOT_MS = 500;
  const WIRELESS_READ_MS = 400; // between two looks at whether a read that was asked for has ended

  const { draw, icon, setIcon, fillIcons } = window.HI75Icon;
  const bridge = window.HI75Bridge;
  const call = bridge.call;
  const TABS = ['light', 'keyboard', 'shortcuts', 'lab']; // the last one is hidden until asked for; see labShown
  // What a tab consists of, and where each part goes.
  const PARTS = { light: ['light'], keyboard: ['keyboard', 'wireless', 'app', 'backups'], shortcuts: [], lab: ['lab'] };
  const PLACES = { light: 'panel-light', keyboard: 'keyboard-view', wireless: 'wireless-view', app: 'app-view', backups: 'backups-view', lab: 'panel-lab' };

  const $ = (id) => document.getElementById(id);

  const app = {
    tab: 'light',
    status: null,
    statusError: null,
    wireless: null, // last wirelessState result; null while the cable is in
    wirelessError: null, // the last button without the cable that failed, or the last write over the receiver
    lab: null, // last labState result; asked for at the start, and while the lab or the keyboard tab is open
    labTabError: null, // the lab could not be shown or hidden
    labError: null, // the switch for writing over the receiver that failed
    bluetoothError: null, // the other switch, or an experiment over Bluetooth that was not run
    airError: null, // the switch for the lighting over Bluetooth, or the button that lets it go on
    nextAir: null, // the newest change picked while one is being written over Bluetooth
    airSeen: null, // the time of the last change once something was picked after it that needed no write
    censusError: null, // the last button of the many reads that failed
    own: null, // last appState result: the choices about the app itself; see refreshOwn
    choosing: null, // the switch of these that is being set: 'menuBar' or 'login'
    ownError: null, // { of, text }: the one of them that failed
    isWrittenElsewhere: false, // a change chosen in the menu bar is being written
    isChoiceDropped: false, // something was chosen meanwhile, and is not sent; until the next choice
    // What the page has asked for without the cable: `busy` is a key of ERROR_PLACES.
    receiver: { busy: null, wanted: null, saved: false },
    busyNote: null, // set while another program is using the keyboard
    reading: null, // last readState result
    readError: null,
    queue: null, // exists once the keyboard is calibrated and read
    wizard: null,
    setting: null, // the write of the keyboard tab that is running or ran last; see sendSettings
    colours: null, // the write of a colour that is running or ran last: { busy, saved, error }
    backups: null, // last listBackups result
    areBackupsOpen: null, // whether the owner opened or closed the section; null: the app decides
    areBackupsLoaded: false, // the list was asked for since the section was opened
    areOlderShown: false, // the backups beyond the newest are unfolded
    backupsError: null,
    backupsAreStale: false, // the last attempt met a busy keyboard; the next poll tries again
    restored: null,
    coloursRestored: null,
    draft: null, // the colour in the editor: { effectId, slot, held, value }; see colourEditor
    isRawOpen: false,
    languageError: null, // the last choice of a language could not be saved
    setup: { // the guide; see setup.js
      ...SETUP.fromAddress(window.location.search), // step: the open one, null while the guide is closed
      last: null, // where it was put off
      wasConnected: false, // a Hi75C Pro was on the cable since the app started
      hasAccess: false, // the permission was there when the keyboard was last seen over Bluetooth
      backup: null, // the backup made here or on the page: { state, error, saved }
    },
    setupError: null, // the place in the guide could not be saved
    interrupted: false, // the cable may have gone away during a write; shown only while unplugged
    epoch: 0, // bumped when the keyboard behind the data changes; older replies are dropped
    statusSeq: 0, // bumped by cable events; a status reply already on its way is then dropped
    writes: 0, // bumped around every write; a read that overlapped one is dropped
  };

  /* ---------- Waiting ----------
     A page that nobody sees holds no timer at all: each one wakes the Mac, only to find that there is
     nothing to do. So nap() is the only way here to wait for the clock, and until() to wait for
     anything else. document.hidden is also what the app sets while nobody is at the Mac; see
     PageVisibility.swift. */

  const naps = new Set(); // how to end each one that is running
  let watches = []; // { isTrue, resolve }

  // Whether the time went by. It ends at once, with false, when the page is hidden.
  function nap(ms) {
    if (document.hidden) return Promise.resolve(false);
    return new Promise((resolve) => {
      const end = (isOver) => {
        clearTimeout(timer);
        naps.delete(end);
        resolve(isOver);
      };
      const timer = setTimeout(() => end(true), ms);
      naps.add(end);
    });
  }

  // Looked at whenever the page is drawn, and when it is seen again.
  const until = (isTrue) => new Promise((resolve) => {
    if (isTrue()) resolve();
    else watches.push({ isTrue, resolve });
  });

  function lookAgain() {
    const due = watches.filter(({ isTrue }) => isTrue());
    watches = watches.filter((watch) => !due.includes(watch));
    for (const { resolve } of due) resolve();
  }

  /* ---------- DOM helpers ---------- */

  function h(tag, props, ...children) {
    const el = document.createElement(tag);
    for (const [name, value] of Object.entries(props || {})) {
      if (value === undefined || value === null || value === false) continue;
      if (name === 'class') el.className = value;
      else if (name === 'style') for (const [p, v] of Object.entries(value)) el.style.setProperty(p, v);
      else if (name.startsWith('on')) el.addEventListener(name.slice(2), value);
      else el.setAttribute(name, value === true ? '' : isText(value) ? say(value) : value);
    }
    el.append(...children.flat().filter((c) => c !== undefined && c !== null && c !== false).map((c) => (isText(c) ? say(c) : c)));
    return el;
  }

  /* The page is gone over every two seconds, and mostly nothing has changed. A write costs the
     browser a look at the whole page even when it writes what is there already, so everything that
     is drawn again goes through these. check.mjs counts what an idle page writes: nothing. */
  const setProp = (el, name, value) => { if (el[name] !== value) el[name] = value; }; // a property; a yes or no is a Boolean
  const setAttr = (el, name, value) => { if (el.getAttribute(name) !== String(value)) el.setAttribute(name, value); };
  const setStyle = (el, name, value) => { if (el.style.getPropertyValue(name) !== value) el.style.setProperty(name, value); };

  // Write only real changes, so live regions do not repeat themselves.
  function setText(el, text) {
    if (el.textContent !== say(text)) el.textContent = say(text);
  }

  const words = (text) => h('span', { class: 'words' }, text);
  // The text of something that has an icon in front, which stays.
  const setWords = (el, text) => setText(el.querySelector('.words'), text);

  // A text with an icon in front of it, or nothing at all.
  function setSigned(el, sign, text) {
    if (!text) {
      setText(el, '');
      return;
    }
    if (!el.querySelector('.words')) el.replaceChildren(words(''));
    setIcon(el, sign);
    setWords(el, text);
  }

  // Everything that went wrong looks the same, wherever it is told.
  const isError = (el) => el.className.split(' ').includes('error');

  function setMessage(el, text, sign = isError(el) ? icon('triangle-alert') : null) {
    if (sign) setSigned(el, sign, text);
    else setText(el, text || '');
    setProp(el, 'hidden', !text);
  }

  const savingSign = () => icon('loader-circle');
  const savedSign = () => icon('circle-check');

  // What a strip over the page is told with.
  const LEVELS = { info: { icon: 'info' }, attention: { icon: 'triangle-alert' }, stopped: { icon: 'lock' } };

  const setLabel = (el, text) => setAttr(el, 'aria-label', say(text));

  const button = (id, label, onclick, extra) => h('button', { type: 'button', class: 'btn', id, onclick, ...extra }, label);

  // In English with the name of the month: 1/2 is not the same day for every reader.
  const DATE = { vi: ['vi-VN', { dateStyle: 'short', timeStyle: 'short' }], en: ['en-US', { dateStyle: 'medium', timeStyle: 'short' }] };
  const TIME = { vi: ['vi-VN', { hour: '2-digit', minute: '2-digit', hour12: false }], en: ['en-US', { hour: 'numeric', minute: '2-digit' }] };
  const inWords = (date, styles) => both((l) => new Intl.DateTimeFormat(...styles[l]).format(date));

  function formatDate(iso) {
    const date = new Date(iso);
    return Number.isNaN(date.getTime()) ? t('unknown.date') : inWords(date, DATE);
  }

  // Hours and minutes, with the date when that is not today.
  function formatTime(iso) {
    const date = new Date(iso);
    if (date.toDateString() !== new Date().toDateString()) return formatDate(iso);
    return inWords(date, TIME);
  }

  function effectLabel(id) {
    const effect = FX.effectById(id);
    return join([id, effect ? effect.name : t('effect.notListed')], ' · ');
  }

  /* ---------- Keyboard drawing ---------- */

  function drawKey(key, props) {
    const legend = key.symbol || key.label; // the word "Command" is wider than its key at this size
    const isWord = /[a-z0-9]{2}/i.test(legend);
    return h(
      'span',
      { class: 'key', style: { '--x': key.x, '--row': key.row, '--w': key.w, ...props } },
      h('span', { class: 'cap' }, h('span', { class: 'top' }, h('span', { class: isWord ? 'main word' : 'main' }, legend))),
    );
  }

  function drawBoard(id) {
    const { keys, knob, width } = FX.LAYOUT;
    return h(
      'div',
      { class: 'board-wrap' },
      h(
        'div',
        { class: 'board', id, role: 'img', 'aria-label': t('board.off') },
        h('span', { class: 'well' }),
        keys.map((k) => drawKey(k, { '--hue': FX.tintFor(FX.MULTICOLOR, 1, 1, (k.x + k.w / 2) / width).hue })),
        h('span', { class: 'knob', style: { '--cx': knob.cx, '--d': knob.d } }, h('span', { class: 'knob-face' })),
      ),
    );
  }

  // own: the colour the keyboard holds for it, when that is known.
  const ledColour = (token, own) => (own ? `#${own.rgb}` : `var(${token})`);

  function tintBoard(board, slot, max, own) {
    const tint = FX.tintFor(slot.color, slot.brightness, max, 0);
    board.classList.toggle('is-multi', tint.hue !== null);
    if (tint.token) setStyle(board, '--led', ledColour(tint.token, own));
    else board.style.removeProperty('--led');
    // The top face takes less of the light than the skirt and the gaps, which keeps the legends readable.
    setStyle(board, '--lit', `${Math.round(tint.strength * 100)}%`);
    setStyle(board, '--lit-top', `${Math.round(tint.strength * 30)}%`);
  }

  /* ---------- Option groups: brightness, speed, colour, effect ----------
     A radio group with one tab stop. upStep: what the Up arrow does (+1 on a level, -1 in a list). */

  function optionGroup({ id, labelledby, className, options, upStep, onPick }) {
    const buttons = options.map((o) =>
      h(
        'button',
        { type: 'button', role: 'radio', id: `${id}-${o.value}`, class: o.className, 'aria-label': o.label, 'aria-checked': 'false', tabindex: '-1' },
        o.content,
      ),
    );
    buttons.forEach((b, i) => b.addEventListener('click', () => {
      b.focus({ preventScroll: true }); // WebKit does not focus a clicked button; the arrow keys need it
      onPick(options[i].value);
    }));
    const el = h('div', { class: className, id, role: 'radiogroup', 'aria-labelledby': labelledby }, buttons);

    el.addEventListener('keydown', (e) => {
      const steps = { ArrowRight: 1, ArrowLeft: -1, ArrowUp: upStep, ArrowDown: -upStep };
      const from = buttons.indexOf(document.activeElement);
      if (from < 0 || e.metaKey || e.ctrlKey || e.altKey) return;
      let to;
      if (e.key in steps) to = Math.min(Math.max(from + steps[e.key], 0), buttons.length - 1);
      else if (e.key === 'Home') to = 0;
      else if (e.key === 'End') to = buttons.length - 1;
      else return;
      e.preventDefault();
      if (to === from || buttons[to].disabled) return;
      buttons[to].focus();
      onPick(options[to].value);
    });

    return {
      el,
      // `missing`: the one value that cannot be picked here.
      update({ value, busy, disabled, missing }) {
        const current = options.findIndex((o) => o.value === value);
        buttons.forEach((b, i) => {
          setAttr(b, 'aria-checked', String(i === current));
          b.classList.toggle('is-below', i < current);
          setAttr(b, 'tabindex', i === Math.max(current, 0) ? 0 : -1); // also the 0: without it, WebKit may skip a button on Tab
          setProp(b, 'disabled', Boolean(disabled) || (missing !== undefined && options[i].value === missing));
        });
        setAttr(el, 'aria-busy', String(Boolean(busy)));
      },
    };
  }

  /* ---------- Data flow ---------- */

  const isWired = () => Boolean(app.status) && app.status.connection === 'wired';
  // With the cable out, and either the keyboard on Bluetooth or the 2.4G receiver plugged in.
  const isWireless = () => !isWired() && Boolean(app.wireless) && app.wireless.isSeen;
  // The page can show things then, and change the lighting once the owner has allowed it.
  const isBluetooth = () => isWireless() && app.wireless.link === 'bluetooth';
  // The same, with a switch of its own.
  const isReceiver = () => isWireless() && app.wireless.link === 'receiver';
  // The receiver is there whether or not the keyboard uses it.
  const isSilent = () => isReceiver() && app.wireless.lastRead === 'no_answer';
  const labShown = () => Boolean(app.lab) && app.lab.isShown;
  // Of the lighting over Bluetooth, whichever reply is the newer one.
  const airState = () => (isWireless() ? app.wireless.bluetoothLighting.state : app.lab ? app.lab.bluetooth.lighting.state : 'none');
  // The page tells the owner to restore a backup in these.
  const isSentToBackups = () => ['locked', 'review'].includes(airState());
  const areBackupsOpen = () => (app.areBackupsOpen === null ? isSentToBackups() : app.areBackupsOpen);
  const isUsable = () => isWired() && app.status.model === FX.SUPPORTED_MODEL;
  const isSetupOpen = () => app.setup.step !== null;
  const isWriting = () => Boolean((app.queue && app.queue.inflight) || (app.setting && app.setting.busy) || (app.colours && app.colours.busy) || app.receiver.busy || app.isWrittenElsewhere);

  // Built field by field: native JSON does not promise a stable key order.
  const calibrationKey = (c) => (c ? [c.slotBase, c.brightnessMax, c.speedFasterIsHigher, c.measuredAt].join('|') : 'none');
  const keyboardIdentity = (s) => (s ? [s.connection, s.model, calibrationKey(s.calibration)].join('|') : '');

  function setStatus(next) {
    const changed = keyboardIdentity(next) !== keyboardIdentity(app.status);
    const cableLost = isWired() && next.connection !== 'wired';
    if (cableLost && isWriting()) app.interrupted = true;
    app.status = next;
    app.statusError = null;
    if (changed) forgetKeyboard();
    if (isUsable()) app.setup.wasConnected = true;
    if (isBluetooth()) app.setup.hasAccess = app.wireless.access === 'granted';
    startWizardIfNeeded();
  }

  // The guide has a button for it instead.
  function startWizardIfNeeded() {
    if (!isSetupOpen() && isUsable() && !app.status.calibration && !app.wizard) startWizard(false);
  }

  function forgetKeyboard() {
    app.epoch += 1;
    app.queue = null;
    app.reading = null;
    app.readError = null;
    app.wizard = null;
    app.setting = null;
    app.colours = null;
    app.draft = null;
    app.restored = null;
    app.coloursRestored = null;
  }

  // Returns whether the error only means "try again shortly", and if so puts it on the page.
  function noteBusy(error) {
    app.busyNote = isBusy(error) ? error.message : null;
    return isBusy(error);
  }

  async function refresh() {
    const { epoch, statusSeq } = app;
    const isStale = () => epoch !== app.epoch || statusSeq !== app.statusSeq;
    try {
      const status = await call('status');
      const wireless = status.connection === 'wired' ? null : await call('wirelessState');
      const lab = !isSetupOpen() && (!app.lab || ['keyboard', 'lab'].includes(app.tab)) ? await call('labState') : app.lab;
      if (isStale()) return;
      app.busyNote = null;
      app.wireless = wireless;
      app.lab = lab;
      setStatus(status);
    } catch (error) {
      if (isStale()) return;
      if (noteBusy(error)) {
        render();
        return;
      }
      app.statusError = error.message;
    }
    render();
    if (!isSetupOpen() && app.tab === 'keyboard' && areBackupsOpen() && app.backupsAreStale) await loadBackups();
    await refreshReading();
  }

  async function refreshReading() {
    const wanted = !isSetupOpen() && isUsable() && !['shortcuts', 'lab'].includes(app.tab) && !(app.wizard && app.tab === 'light');
    if (!wanted || isWriting()) return;
    const { epoch, writes } = app;
    const isStale = () => epoch !== app.epoch || writes !== app.writes;
    try {
      const reading = await call('readState');
      if (isStale()) return;
      app.busyNote = null;
      acceptReading(reading);
    } catch (error) {
      if (isStale()) return;
      if (!noteBusy(error) && !app.reading) app.readError = error.message;
    }
    render();
  }

  /* ---------- What the page can ask the app for, each by a click and each in one place ---------- */

  async function askWireless(ask) {
    app.wirelessError = null;
    try {
      await ask();
    } catch (error) {
      app.wirelessError = error.message;
    }
    await refresh();
  }

  const requestAccess = () => askWireless(() => call('wirelessAskForAccess'));
  const openAccessSettings = () => askWireless(() => call('wirelessOpenSettings'));
  const reopenApp = () => askWireless(() => call('reopenApp'));

  async function rereadWireless() {
    await askWireless(() => call('wirelessRefresh'));
    // The usual poll would show the result up to two seconds late.
    while (isWireless() && app.wireless.isReading && await nap(WIRELESS_READ_MS)) await refresh();
  }

  // Where the error of each is told.
  const ERROR_PLACES = { lighting: 'wirelessError', switch: 'labError', bluetooth: 'bluetoothError', air: 'wirelessError', airSwitch: 'airError' };

  /* Asked with every choice. While the menu writes, what the page shows may be out of date: the choice is
     dropped, and the page says so. */
  function isFree() {
    app.isChoiceDropped = app.isWrittenElsewhere;
    if (app.isChoiceDropped) render();
    return !app.isWrittenElsewhere;
  }
  const isRefused = () => !isFree() || isWriting();

  /* Everything that is written without the cable, or allows it, goes through here: one at a time.
     `ask` makes the call. Returns the message of the error, or null. The app says itself what the
     keyboard holds after a failure, so only the numbers are read again. */
  async function askReceiver(busy, ask, wanted = null) {
    if (isRefused()) return null;
    let failure = null;
    app.receiver = { busy, wanted, saved: false };
    for (const place of Object.values(ERROR_PLACES)) app[place] = null;
    render();
    try {
      await ask();
    } catch (error) {
      failure = error.message;
    }
    app.receiver = { busy: null, wanted: null, saved: busy === 'lighting' && !failure };
    app[ERROR_PLACES[busy]] = failure;
    await refresh();
    return failure;
  }

  const setReceiverWrites = (isOn) => askReceiver('switch', () => call('labSetWrites', { isOn }));

  const setBluetoothWrites = (isOn) => askReceiver('bluetooth', () => call('labSetBluetoothWrites', { isOn }));
  // `block`: what the table showed. The app compares it with what it would send, and sends its own.
  const runOverBluetooth = (experiment, block) => askReceiver('bluetooth', () => call('labBluetoothRun', { experiment, block }));

  // Only whether the tab is there. What may be written has switches of its own.
  async function showLabTab(isOn) {
    app.labTabError = null;
    try {
      app.lab = await call('labSetShown', { isOn });
    } catch (error) {
      app.labTabError = error.message;
    }
    await refresh();
  }

  // Reads only. The usual poll shows how far it is.
  async function askCensus(ask) {
    app.censusError = null;
    try {
      app.lab = await ask();
    } catch (error) {
      app.censusError = error.message;
    }
    await refresh();
  }

  const startCensus = () => askCensus(() => call('labCensusStart'));
  const stopCensus = () => askCensus(() => call('labCensusStop'));

  // One change at a time, each checked by the app, so there is no queue: the controls wait.
  const pickReceiver = (field) => (value) => {
    if (!isReceiver() || !app.wireless.isWritable) return;
    const { effectId, slot } = app.wireless.config;
    if ((field === 'effectId' ? effectId : slot && slot[field]) === value) return;
    const patch = field === 'effectId' ? { effectId: value } : { effectId, [field]: value };
    askReceiver('lighting', () => call('receiverLighting', patch), patch);
  };

  const setBluetoothLighting = (isOn) => askReceiver('airSwitch', () => call('labSetBluetoothLighting', { isOn }));
  // The owner has seen the bytes. The app goes on from what it read.
  const goOnFromRead = () => askReceiver('airSwitch', () => call('bluetoothLightingReview'));

  // What the Lighting tab shows and changes over Bluetooth: the settings the app knows, not the few
  // that came with the last read.
  const airConfig = () => {
    if (!isBluetooth()) return null;
    const { isOn, state, known } = app.wireless.bluetoothLighting;
    return isOn && known && ['ready', 'game_mode', 'review'].includes(state) ? known.config : null;
  };

  // With a change that is not read back yet. Another effect has settings of its own, not known here yet.
  function withWanted(config, { effectId, ...change }) {
    if (effectId === config.effectId) return { ...config, slot: { ...config.slot, ...change } };
    return { ...config, effectId, gameFlag: effectId === FX.CUSTOM_FLAG_EFFECT ? 1 : 0, slot: null };
  }

  const wantedOverBluetooth = () => [app.receiver.busy === 'air' && app.receiver.wanted, app.nextAir].filter(Boolean).reduce(withWanted, airConfig());

  /* One write at a time, a few seconds each. What is picked meanwhile waits here, and only the newest
     is written; it is dropped when the write before it did not do what it was to do. */
  const pickBluetooth = (field) => (value) => {
    if (!airConfig() || !app.wireless.bluetoothLighting.isWritable) return;
    if (field === 'effectId' && value === FX.CUSTOM_FLAG_EFFECT) return; // the app refuses it, too
    const { effectId, slot } = wantedOverBluetooth();
    if (field !== 'effectId' && !slot) return; // the write of a new effect is under way
    if ((field === 'effectId' ? effectId : slot[field]) === value) return;
    const patch = field === 'effectId' ? { effectId: value } : { effectId, [field]: value };
    if (app.receiver.busy !== 'air') {
      if (!isRefused()) writeOverBluetooth(patch);
      return;
    }
    app.nextAir = app.nextAir && app.nextAir.effectId === patch.effectId ? { ...app.nextAir, ...patch } : patch;
    render();
  };

  // The keyboard may have what was picked already. Then nothing was sent, and `last` is about an earlier change.
  async function writeOverBluetooth(first) {
    for (let patch = first; patch;) {
      const wanted = patch;
      let answer = {};
      const failure = await askReceiver('air', async () => { answer = await call('bluetoothLighting', wanted); }, wanted);
      const { isWritable, last } = isBluetooth() ? app.wireless.bluetoothLighting : {};
      const { isUnchanged } = answer;
      if (isUnchanged) app.airSeen = last && last.time;
      patch = !failure && isWritable && (isUnchanged || (last && ['applied', 'sent'].includes(last.outcome))) ? app.nextAir : null;
      app.nextAir = null;
      render();
    }
  }

  function acceptReading(reading) {
    app.reading = reading;
    app.interrupted = false;
    app.readError = null;
    if (!reading.trailerOK) {
      app.queue = null;
      app.readError = t('state.incomplete');
    } else if (!reading.slots) {
      app.queue = null;
      if (app.status.calibration) app.readError = t('state.noSlots');
    } else {
      app.queue = app.queue ? queueReduce(app.queue, { type: 'synced', reading }) : createQueue(reading);
    }
  }

  function dispatch(event) {
    if (!app.queue) return;
    if (event.type === 'intent' && app.colours && !app.colours.busy) app.colours = null; // its message has been read
    const before = app.queue.inflight;
    app.queue = queueReduce(app.queue, event);
    const { inflight } = app.queue;
    if (inflight && inflight !== before) send(inflight);
    render();
  }

  async function send(patch) {
    const { epoch } = app;
    app.writes += 1;
    try {
      const reading = await call('setLighting', patch);
      app.writes += 1;
      if (epoch !== app.epoch) return;
      app.reading = reading;
      dispatch({ type: 'written', reading });
    } catch (error) {
      app.writes += 1;
      if (epoch !== app.epoch) return;
      dispatch({ type: 'failed', code: error.code, message: error.message });
      if (mayHaveLostCable(error)) app.interrupted = true;
      // Show what the keyboard really holds now, not what we assume it holds.
      refresh();
    }
  }

  const pick = (field) => (value) => { if (isFree()) dispatch({ type: 'intent', field, value }); };

  /* Every write of a colour goes through here: one at a time, and none while another write runs.
     `write` makes the call. Returns the error, or null when it went well or no longer matters. */
  async function writeColours(write) {
    if (isRefused()) return null;
    const { epoch } = app;
    let failure = null;
    app.colours = { busy: true, saved: false, error: null };
    app.writes += 1;
    render();
    try {
      const reading = await write();
      app.writes += 1;
      if (epoch !== app.epoch) return null;
      app.colours = { busy: false, saved: true, error: null };
      acceptReading(reading);
    } catch (error) {
      app.writes += 1;
      if (epoch !== app.epoch) return error;
      failure = error;
      app.colours = { busy: false, saved: false, error };
      if (mayHaveLostCable(error)) app.interrupted = true;
      refresh(); // show what the keyboard really holds now
    }
    render();
    return failure;
  }

  /* The settings of the keyboard itself. One write at a time; a choice made meanwhile waits, and
     only the last one for each setting is sent. */

  const SETTING_METHODS = { sleepTimer: 'setSleepTimer', knobMode: 'setKnobMode' };

  const pickSetting = (name) => (value) => {
    if (!isFree()) return;
    const waiting = { ...(app.setting && app.setting.waiting), [name]: value };
    const isBusy = Boolean(app.setting && app.setting.busy);
    app.setting = isBusy ? { ...app.setting, waiting } : { waiting, busy: null, saved: null, error: null };
    if (isBusy) render(); else sendSettings();
  };

  // What the controls show: what the user has asked for, else what the keyboard holds.
  function settingShown(name) {
    const { busy, waiting = {} } = app.setting || {};
    if (name in waiting) return waiting[name];
    return busy && busy.name === name ? busy.value : app.reading.settings[name];
  }

  async function sendSettings() {
    const { epoch } = app;
    for (;;) {
      const [name] = Object.keys(app.setting.waiting);
      if (!name) break;
      const { [name]: value, ...waiting } = app.setting.waiting;
      if (value === app.reading.settings[name]) {
        app.setting = { ...app.setting, waiting };
        continue;
      }
      app.setting = { waiting, busy: { name, value }, saved: null, error: null };
      render();
      app.writes += 1;
      try {
        const reading = await call(SETTING_METHODS[name], { value });
        app.writes += 1;
        if (epoch !== app.epoch) return;
        acceptReading(reading);
        app.setting = { ...app.setting, busy: null, saved: name };
        if (!reading.settings) {
          app.setting = null; // the block came back damaged: drop what was still waiting
          break;
        }
      } catch (error) {
        app.writes += 1;
        if (epoch !== app.epoch) return;
        app.setting = { waiting: {}, busy: null, saved: null, error: { name, message: error.message } };
        if (mayHaveLostCable(error)) app.interrupted = true;
        refresh(); // show what the keyboard really holds now
        break;
      }
    }
    render();
  }

  window.hi75Event = (event) => {
    if (event && event.type === 'setup') openSetup();
    if (event && event.type === 'writing') setWrittenElsewhere(event.isOn);
    if (event && event.type === 'active') refreshOwn(); // perhaps from System Settings
    if (!event || event.type !== 'connection') return;
    if (event.connection !== 'wired' && app.status) {
      setStatus({ ...app.status, connection: 'none' });
      render();
    }
    app.statusSeq += 1;
    refresh();
  };

  // The menu of the item in the menu bar writes, or is done. Then what it wrote is asked for at once.
  function setWrittenElsewhere(isOn) {
    if (app.isWrittenElsewhere === isOn) return;
    app.isWrittenElsewhere = isOn;
    app.writes += 1; // a read that is on its way may be from before
    render();
    if (!isOn) refresh();
  }

  /* What the menu must not write into: a choice that is not sent yet, the calibration, and a dialog that
     asks about what the keyboard holds. The app is told when that begins and when it ends. */
  const HOLDING_DIALOGS = ['restore-dialog', 'colours-dialog', 'bluetooth-run-dialog'];
  const hasChoices = () => Boolean((app.queue && app.queue.pending.length > 0) || app.nextAir
    || (app.setting && Object.keys(app.setting.waiting).length > 0));
  const isHolding = () => hasChoices() || Boolean(app.wizard) || HOLDING_DIALOGS.some((id) => $(id).open);
  const told = { isOn: false, hasChoices: false }; // what the app knows
  let isTelling = false;
  const isTold = () => told.isOn === isHolding() && told.hasChoices === hasChoices();

  // After what is running now: a choice that has waited is sent before the app hears that none waits.
  async function tellHolding() {
    if (isTelling || isTold()) return;
    isTelling = true;
    await null;
    try {
      while (!isTold()) {
        const now = { isOn: isHolding(), hasChoices: hasChoices() };
        await call('pageBusy', now);
        Object.assign(told, now);
      }
    } catch {
      // Told again with the next look at the keyboard, or before.
    }
    isTelling = false;
  }

  /* The app asks this before it lets go of the page: a choice made during a write is still here, and
     nowhere else. Looked at once more afterwards, because what ends one write may begin the next. */
  window.hi75Settled = async () => {
    const isSettled = () => !isWriting() && !app.nextAir;
    while (!isSettled()) await until(isSettled);
    return true;
  };

  // When the page is seen again, the listener at the end of this file asks at once; this goes on from there.
  async function tickForever() {
    if (!document.hidden) await refresh();
    for (;;) {
      tellHolding();
      if (!(await nap(TICK_MS))) await until(() => !document.hidden);
      else if (!isWriting()) await refresh();
    }
  }

  /* ---------- Wizard ---------- */

  const WIZARD_STEPS = [
    { id: 'brightness', title: t('wizard.brightness.title'), text: t('wizard.brightness.text'), keys: ['up'] },
    { id: 'max', title: t('wizard.max.title'), text: t('wizard.max.text'), keys: ['up'] },
    { id: 'speed', title: t('wizard.speed.title'), text: t('wizard.speed.text'), keys: ['right'] },
  ];

  let wizardCount = 0;

  function startWizard(isRemeasure) {
    wizardCount += 1;
    app.wizard = { id: wizardCount, isRemeasure, state: wizardInitial(), baseline: null, live: null, readError: null, busy: false };
    runWizard(app.wizard);
  }

  // Whether a key pressed now would matter to it, and be seen to.
  function isWatching(run) {
    const isOnScreen = isSetupOpen() ? app.setup.step === 'calibrate' : app.tab === 'light';
    return isOnScreen && !document.hidden && !run.busy && run.state.step !== 'save';
  }

  async function runWizard(run) {
    const isOver = () => app.wizard !== run;
    for (;;) {
      await until(() => isOver() || isWatching(run));
      if (isOver()) return;
      await pollSnapshot(run);
      if (isOver()) return;
      render();
      await nap(SNAPSHOT_MS);
    }
  }

  async function pollSnapshot(run) {
    const { step } = run.state;
    const isCurrent = () => app.wizard === run && run.state.step === step;
    try {
      const { rawHex } = await call('snapshot');
      if (!isCurrent()) return;
      app.busyNote = null;
      run.readError = null;
      if (step === 'max') {
        run.live = FX.hexToBytes(rawHex)[run.state.detection.offset];
      } else if (run.baseline === null) {
        run.baseline = rawHex;
      } else if (rawHex !== run.baseline) {
        const before = run.baseline;
        const result = await call('calibrationAnalyze', { before, after: rawHex, kind: step });
        if (!isCurrent()) return;
        run.baseline = rawHex; // a retry starts from here; not sooner, or a failed call would lose the key press
        advanceWizard(run, { type: 'analyzed', result, before, after: rawHex });
      }
    } catch (error) {
      if (isCurrent()) run.readError = noteBusy(error) ? null : error.message;
    }
  }

  function advanceWizard(run, event) {
    const before = run.state.step;
    run.state = wizardReduce(run.state, event);
    if (run.state.step !== before) {
      run.baseline = null;
      run.live = null;
    }
    if (run.state.step === 'save' && !run.state.message) saveCalibration(run);
    render();
  }

  async function finishMax(run) {
    if (run.busy) return;
    run.busy = true;
    render();
    try {
      const { rawHex } = await call('snapshot');
      app.busyNote = null;
      run.readError = null;
      run.busy = false;
      if (app.wizard === run && run.state.step === 'max') {
        advanceWizard(run, { type: 'maxRead', rawHex });
      }
    } catch (error) {
      run.busy = false;
      run.readError = noteBusy(error) ? null : error.message;
      render();
    }
  }

  async function saveCalibration(run) {
    if (run.busy) return;
    run.busy = true;
    try {
      const calibration = await call('calibrationSave', run.state.evidence);
      run.busy = false;
      if (app.wizard !== run) return;
      run.state = wizardReduce(run.state, { type: 'saved' });
      app.status = { ...app.status, calibration };
      forgetKeyboard();
      render();
      refreshReading();
    } catch (error) {
      run.busy = false;
      if (app.wizard === run) advanceWizard(run, { type: 'saveFailed', code: error.code, message: error.message });
    }
  }

  function wizardKeys(ids) {
    const parts = ['fn', ...ids].map((id) => FX.LAYOUT.keys.find((k) => k.id === id));
    // The sentence above says the same thing in words.
    return h('div', { class: 'combo', 'aria-hidden': 'true' }, parts.flatMap((k, i) => [i > 0 && h('span', { class: 'plus' }, '+'), drawKey(k)]));
  }

  // isInSetup: in the guide, which has the title, the introduction and the way out around it.
  function wizardView(run, isInSetup) {
    const items = WIZARD_STEPS.map((s, i) => ({
      ...s,
      title: h('h3', { tabindex: '-1' }, t('wizard.step', { number: i + 1, title: s.title })),
      result: h('p', { class: 'step-result' }),
      body: h('div', { class: 'step-body' }),
    }));
    const progress = h('p', { class: isInSetup ? 'setup-status is-wait' : 'muted', id: 'wizard-progress', role: 'status' });
    const live = h('p', { class: 'live', id: 'wizard-live', role: 'status' });
    const error = h('p', { class: 'error', id: 'wizard-error', role: 'alert', hidden: true });
    const done = button('wizard-done', [icon('check'), t('wizard.done')], () => finishMax(run), { class: 'btn btn-main' });
    const saving = h('div', { class: 'step-body' });
    let builtStep = null;

    const el = h(
      'div',
      { class: isInSetup ? 'wizard is-in-setup' : 'wizard' },
      h(
        'div',
        { class: 'wizard-intro' },
        !isInSetup && [h('h2', {}, icon('crosshair', { size: 20 }), t('wizard.title')), h('p', {}, t('wizard.intro'))],
        progress,
        run.isRemeasure && !isInSetup && button('wizard-cancel', [icon('x'), t('wizard.keepOld')], () => { app.wizard = null; render(); refreshReading(); }),
      ),
      h('ol', { class: 'steps' }, items.map((s) => h('li', { id: `step-${s.id}` }, s.title, s.result, s.body))),
      saving,
    );

    function buildBody(item) {
      if (item.id === 'max') return [h('p', {}, item.text), wizardKeys(item.keys), live, error, h('div', { class: 'actions' }, done)];
      if (item.id === 'speed') {
        return [
          h('p', {}, item.text), wizardKeys(item.keys), live, error,
          h('p', { class: 'muted' }, t('wizard.speed.hint')),
          h('div', { class: 'actions' }, button('wizard-skip', [t('wizard.skip'), icon('arrow-right')], () => advanceWizard(run, { type: 'skip' }))),
        ];
      }
      return [h('p', {}, item.text), wizardKeys(item.keys), live, error];
    }

    function resultText(id, state) {
      if (id === 'brightness' && state.detection) return t('wizard.foundBrightness', { from: state.detection.from, to: state.detection.to });
      if (id === 'max' && state.brightnessMax !== null) return t('wizard.foundMax', { level: state.brightnessMax });
      return '';
    }

    function liveText(state) {
      if (state.step === 'max') return run.live === null ? t('wizard.reading') : t('wizard.levelNow', { level: run.live });
      return run.baseline === null ? t('wizard.reading') : t('wizard.waiting');
    }

    function update() {
      const { state } = run;
      let toScrollTo = null;
      const index = WIZARD_STEPS.findIndex((s) => s.id === state.step);
      if (builtStep !== state.step) {
        for (const [i, item] of items.entries()) {
          const position = index < 0 || i < index ? 'done' : i === index ? 'current' : 'next';
          const li = item.title.parentElement;
          setProp(li, 'className', `step is-${position}`);
          if (position === 'current') setAttr(li, 'aria-current', 'step');
          else li.removeAttribute('aria-current');
          item.body.replaceChildren(...(position === 'current' ? buildBody(item) : []));
          setProp(item.body, 'hidden', position !== 'current');
        }
        saving.replaceChildren(...(index < 0 ? [h('p', {}, t('wizard.save')), error, h('div', { class: 'actions' }, button('wizard-retry-save', [icon('refresh-cw'), t('wizard.saveAgain')], () => advanceWizard(run, { type: 'retrySave' })))] : []));
        if (builtStep !== null && index >= 0) items[index].title.focus({ preventScroll: true });
        builtStep = state.step;
        toScrollTo = index > 0 ? items[index] : null;
      }
      for (const item of items) setMessage(item.result, item.id === state.step ? '' : resultText(item.id, state), savedSign());
      setSigned(progress, state.message ? icon('triangle-alert') : savingSign(), index < 0 ? (state.message ? t('wizard.notSaved') : t('wizard.saving')) : t('wizard.progress', { number: index + 1, count: WIZARD_STEPS.length }));
      setText(live, liveText(state));
      setMessage(error, run.readError || state.message);
      setProp(done, 'disabled', run.busy);
      const retrySave = $('wizard-retry-save');
      if (retrySave) setProp(retrySave, 'hidden', !state.message);
      // The current step can be below the fold in the smallest window. Now that it has all its text.
      if (toScrollTo) toScrollTo.title.parentElement.scrollIntoView({ block: 'nearest' });
    }

    return { el, update };
  }

  /* ---------- Lighting ---------- */

  // sign: the icon in front of the title.
  function field(id, sign, title, group) {
    const value = h('span', { class: 'field-value', id: `value-${id}` });
    const error = h('p', { class: 'error', id: `error-${id}`, role: 'alert', hidden: true });
    return {
      el: h('div', { class: 'field' }, h('div', { class: 'field-head' }, h('h3', { id: `label-${id}` }, sign, title), value), group.el, group.caption, error),
      group, value, error,
    };
  }

  function levelGroup(id, count, firstLabel, noun, onPick = pick(id)) {
    const options = Array.from({ length: count }, (_, i) => {
      const text = i === 0 && firstLabel ? firstLabel : String(i);
      return { value: i, className: 'step-btn', label: join([noun, text], ' '), content: text };
    });
    return optionGroup({ id, labelledby: `label-${id}`, className: `levels levels-${id}`, options, upStep: 1, onPick });
  }

  const speedGroup = (onPick) => levelGroup('speed', FX.SPEED_MAX + 1, null, t('speed'), onPick);

  const colourGroup = (swatches, onPick) => optionGroup({
    id: 'color',
    labelledby: 'label-color',
    className: 'swatches',
    upStep: -1,
    onPick,
    options: FX.COLORS.map((c, i) => ({ value: c.id, className: 'swatch', label: c.name, content: swatches[i] })),
  });

  /* Changes what the chosen slot holds. Every write wears the keyboard's flash and makes a backup,
     so only the button writes. The input cannot say when the user is done: WebKit sends `change`
     along with every `input` while a colour is still being dragged (measured in a WKWebView). */
  function colourEditor() {
    let target = null; // { effectId, slot }
    let current = null; // what that slot holds: { rgb, isFactory }
    const draft = () => input.value.slice(1).toLowerCase();
    const input = h('input', { type: 'color', id: 'colour-input', oninput: () => update(), 'aria-describedby': 'colour-note' });
    const save = button('colour-save', [icon('check'), t('colour.save')], () => {
      const params = { ...target, rgb: draft() };
      writeColours(() => call('setPaletteColour', params));
    });
    const reset = button('colour-reset', [icon('rotate-ccw'), t('colour.reset')], () => {
      const params = { ...target };
      writeColours(() => call('resetPaletteColour', params));
    });
    const hint = h('p', { class: 'muted', id: 'colour-hint' });
    const controls = h('div', { class: 'colour-controls' }, h('label', { for: 'colour-input' }, t('colour.change')), input, save, reset);
    const note = h('p', { class: 'muted', id: 'colour-note' }, t('colour.note'));
    const el = h('div', { class: 'colour-editor', id: 'colour-editor' }, hint, controls, note);

    function show(effectId, slot, colours) {
      const next = (colours && colours[slot]) || null;
      const { draft: kept } = app;
      const isSame = kept && next && kept.effectId === effectId && kept.slot === slot && kept.held === next.rgb;
      target = { effectId, slot };
      current = next;
      // Neither a poll nor a new language may take away a colour that is chosen and not saved yet.
      if (!next) app.draft = null;
      else if (!isSame) app.draft = { effectId, slot, held: next.rgb, value: `#${next.rgb}` };
      if (next && input.value !== app.draft.value) input.value = app.draft.value;
      setProp(el, 'hidden', !FX.hasOwnColours(effectId));
      setMessage(hint, next ? '' : colours ? t('colour.pickSlot') : t('colour.notRead'));
      setProp(controls, 'hidden', !next);
      setProp(note, 'hidden', !next);
      update();
    }

    function update() {
      const isLocked = isWriting();
      if (app.draft) app.draft.value = input.value;
      setProp(input, 'disabled', isLocked);
      setProp(save, 'disabled', isLocked || !current || draft() === current.rgb);
      setProp(reset, 'disabled', isLocked);
      setProp(reset, 'hidden', !current || current.isFactory);
    }

    return { el, show };
  }

  // pips: a dot for each effect that has one.
  const effectGroup = (onPick, pips) => optionGroup({
    id: 'effectId',
    labelledby: 'label-effectId',
    className: 'effects',
    upStep: -1,
    onPick,
    options: FX.EFFECTS.map((e) => ({
      value: e.id,
      className: 'effect',
      label: join([e.id, e.name], ', '),
      content: [icon(e.icon, { size: 18 }), h('span', { class: 'effect-name' }, e.name), h('span', { class: 'effect-id' }, String(e.id)), pips.get(e.id)].filter(Boolean),
    })),
  });

  const effectSection = (...content) => h(
    'section',
    { class: 'effect-section', 'aria-labelledby': 'label-effectId' },
    h('div', { class: 'section-head' }, h('h2', { id: 'label-effectId' }, icon('layers', { size: 20 }), t('light.effects')), h('p', { class: 'muted' }, t('light.vendorNames'))),
    content,
  );

  function lightView({ brightnessMax, speedFasterIsHigher }) {
    const brightness = levelGroup('brightness', brightnessMax + 1, t('off'), t('brightness'));
    const speed = speedGroup(pick('speed'));
    const ends = { true: [t('light.slow'), t('light.fast')], false: [t('light.fast'), t('light.slow')] }[String(speedFasterIsHigher)];
    speed.caption = ends && h('p', { class: 'level-ends' }, h('span', {}, ends[0]), h('span', {}, ends[1]));

    const swatches = FX.COLORS.map((c) => ledDot(c.id));
    const color = colourGroup(swatches, pick('color'));
    const editor = colourEditor();
    color.caption = editor.el;

    const pips = new Map(FX.EFFECTS.map((e) => [e.id, ledDot(FX.MULTICOLOR)]));
    paintDot(pips.get(FX.OFF_EFFECT), FX.MULTICOLOR, false);
    const effect = effectGroup(pick('effectId'), pips);

    const fields = {
      brightness: field('brightness', icon('sun'), t('brightness'), brightness),
      speed: field('speed', icon('gauge'), t('speed'), speed),
      color: field('color', icon('palette'), t('colour'), color),
    };
    const effectError = h('p', { class: 'error', id: 'error-effectId', role: 'alert', hidden: true });
    const errors = { effectId: effectError, ...Object.fromEntries(SLOT_FIELDS.map((f) => [f, fields[f].error])) };

    const preview = drawBoard('preview');
    const caption = h('p', { class: 'muted', id: 'preview-caption' });
    const name = h('h2', { id: 'effect-title' });
    const saveState = h('p', { class: 'save-state', id: 'save-state', role: 'status' });
    const noSlot = h('p', { class: 'muted', id: 'no-slot', hidden: true });
    const unused = h('p', { class: 'muted', id: 'unused-controls', hidden: true });

    const el = h(
      'div',
      { class: 'light' },
      h('div', { class: 'stage' }, preview, caption),
      h(
        'div',
        { class: 'console' },
        h('div', { class: 'console-head' }, name, saveState),
        noSlot,
        SLOT_FIELDS.map((f) => fields[f].el),
        unused,
      ),
      effectSection(effectError, effect.el),
    );

    function showSwatches(colours) {
      FX.COLORS.forEach((c, i) => {
        const own = colours && colours[c.id];
        const isChanged = Boolean(own) && !own.isFactory;
        const swatch = color.el.children[i];
        paintDot(swatches[i], c.id, true, own);
        swatch.classList.toggle('is-changed', isChanged);
        setLabel(swatch, isChanged ? t('light.changedColour', { colour: colourName(colours, c.id), factory: lowerCase(c.name) }) : c.name);
      });
    }

    function unusedText({ color, speed }) {
      if (color) return speed ? t('light.noColourOrSpeed') : t('light.noColour');
      return speed ? t('light.noSpeed') : '';
    }

    function captionFor(slot) {
      if (slot && slot.brightness === 0) return t('light.zeroBrightness');
      // Happens when "Done" was pressed too early in step 2 of the wizard.
      if (slot && slot.brightness > brightnessMax) return t('light.aboveMax');
      return t('light.pictureOnly');
    }

    function update() {
      const { queue } = app;
      const view = queueView(queue);
      const slot = slotOf(view);
      const colours = FX.ownColours(view, view.effectId);
      const busy = Boolean(queue.inflight || (app.colours && app.colours.busy));
      const isSaved = !busy && (app.colours ? app.colours.saved : queue.saved);
      const known = FX.effectById(view.effectId);

      setText(name, known ? known.name : t('light.unknownEffect', { id: view.effectId }));
      setSigned(saveState, busy ? savingSign() : savedSign(), busy ? t('saving') : isSaved ? t('saved') : '');
      saveState.classList.toggle('is-saved', isSaved);
      setProp(noSlot, 'hidden', Boolean(slot));
      setText(noSlot, view.effectId === FX.OFF_EFFECT
        ? t('light.isOff')
        : t('light.noSuchEffect', { id: view.effectId }));

      // A control that does nothing on this effect is not shown.
      const isUnused = { color: Boolean(slot) && !known.takesColor, speed: Boolean(slot) && !known.takesSpeed };
      for (const f of Object.keys(isUnused)) setProp(fields[f].el, 'hidden', isUnused[f]);
      setMessage(unused, unusedText(isUnused));

      const board = preview.firstElementChild;
      const shown = isUnused.color ? { ...slot, color: FX.MULTICOLOR } : slot || { brightness: 0, color: 6, speed: null };
      tintBoard(board, shown, brightnessMax, colours && colours[shown.color]);
      const colorName = colourName(colours, shown.color);
      const lit = { colour: lowerCase(colorName), level: shown.brightness, max: brightnessMax };
      setLabel(board, shown.brightness === 0 ? t('board.off') : shown.color === FX.MULTICOLOR ? t('board.multicolour', lit) : t('board.lit', lit));
      setText(caption, captionFor(slot));

      const values = slot
        ? { brightness: slot.brightness === 0 ? t('off') : `${slot.brightness} / ${brightnessMax}`, speed: ends ? String(slot.speed) : `${slot.speed} (0–4)`, color: colorName }
        : { brightness: '', speed: '', color: '' };
      for (const f of SLOT_FIELDS) {
        fields[f].group.update({ value: slot ? slot[f] : null, busy, disabled: !slot });
        setText(fields[f].value, values[f]);
      }
      showSwatches(colours);
      editor.show(view.effectId, slot && slot.color, colours);
      effect.update({ value: view.effectId, busy });
      for (const s of view.slots) {
        const dot = pips.get(s.effect); // none for a slot whose number is no effect
        const own = FX.ownColours(view, s.effect);
        if (dot) paintDot(dot, FX.effectById(s.effect).takesColor ? s.color : FX.MULTICOLOR, s.brightness > 0, own && own[s.color]);
      }

      for (const [f, node] of Object.entries(errors)) {
        setMessage(node, queue.error && queue.error.field === f ? t('notSaved', { reason: queue.error.message }) : '');
      }
      if (app.colours && app.colours.error) setMessage(errors.color, colourProblem(app.colours.error));
    }

    return { el, update };
  }

  function ledDot(color) {
    const dot = h('span', { class: 'led', 'aria-hidden': 'true' });
    paintDot(dot, color, true);
    return dot;
  }

  function paintDot(dot, color, isOn, own) {
    dot.classList.toggle('is-multi', color === FX.MULTICOLOR);
    dot.classList.toggle('is-off', !isOn);
    setStyle(dot, '--led', ledColour(FX.tintFor(color, 1, 1, 0).token || '--led-6', own));
  }

  /* ---------- Settings of the keyboard itself ---------- */

  const SETTINGS = {
    sleepTimer: { name: t('sleepTimer'), icon: 'timer' },
    knobMode: { name: t('knob'), icon: 'disc-3' },
    debounce: { name: t('debounce'), icon: 'activity' },
  };
  const settingSign = (name) => icon(SETTINGS[name].icon);

  function keyboardView() {
    const choice = (id, options) => optionGroup({ id, labelledby: `label-${id}`, className: `levels levels-${id}`, upStep: -1, onPick: pickSetting(id), options });
    const fields = {
      sleepTimer: field('sleepTimer', settingSign('sleepTimer'), SETTINGS.sleepTimer.name, choice('sleepTimer', FX.SLEEP_PRESETS.map((v) => (
        { value: v, className: 'step-btn', label: FX.sleepText(v), content: FX.sleepText(v) })))),
      knobMode: field('knobMode', settingSign('knobMode'), SETTINGS.knobMode.name, choice('knobMode', FX.KNOB_MODES.map((m) => (
        { value: m.id, className: 'step-btn', label: m.name, content: m.name })))),
    };
    const texts = {
      sleepTimer: [
        t('settings.sleep.where'),
        t('settings.sleep.unconfirmed'),
      ],
      knobMode: [
        t('settings.knob.what'),
        t('settings.knob.unconfirmed'),
      ],
    };
    const saveState = h('p', { class: 'save-state', id: 'setting-state', role: 'status' });
    const debounce = h('span', { class: 'field-value', id: 'value-debounce' });
    const el = h(
      'div',
      { class: 'settings' },
      h('div', { class: 'section-head' }, h('h2', {}, icon('keyboard', { size: 20 }), t('settings.title')), saveState),
      Object.keys(SETTING_METHODS).map((name) => {
        fields[name].el.append(...texts[name].map((text) => h('p', { class: 'muted' }, text)));
        return fields[name].el;
      }),
      h(
        'div',
        { class: 'field' },
        h('div', { class: 'field-head' }, h('h3', {}, settingSign('debounce'), SETTINGS.debounce.name), debounce),
        h('p', { class: 'muted' }, t('settings.debounce.viewOnly')),
      ),
    );

    function update() {
      const { busy = null, saved = null, error = null } = app.setting || {};
      setSigned(saveState, busy ? savingSign() : savedSign(), busy ? t('saving') : saved ? t('saved') : '');
      saveState.classList.toggle('is-saved', !busy && Boolean(saved));
      for (const [name, f] of Object.entries(fields)) {
        const value = settingShown(name);
        f.group.update({ value, busy: Boolean(busy) && busy.name === name });
        setText(f.value, settingText[name](value));
        setMessage(f.error, error && error.name === name ? t('notSaved', { reason: error.message }) : '');
      }
      setText(debounce, settingText.debounce(app.reading.settings.debounce));
    }

    return { el, update };
  }

  /* ---------- Without the cable ----------
     Shows, and changes nothing: every control is disabled or not there at all, and none is given a
     way to write. The one exception is the lighting, over each link where the owner allowed it. */

  const oldNote = () => h('p', { class: 'save-state', id: 'wireless-old' });
  const showOld = (el, config) => setSigned(el, icon('history'), config.isOld ? t('wireless.old', { time: formatTime(config.readAt) }) : '');

  function wirelessAccessView() {
    return notice(
      t('wireless.access.title'),
      [
        t('wireless.access.why'),
        t('wireless.access.privacy'),
        t('wireless.access.updated'),
        t('wireless.access.restart'),
      ],
      h(
        'div',
        { class: 'actions' },
        button('wireless-ask', [icon('shield-check'), t('wireless.access.ask')], requestAccess, { class: 'btn btn-main' }),
        button('wireless-settings', [icon('settings'), t('wireless.access.settings')], openAccessSettings),
      ),
      icon('shield-check', { size: 20 }),
    );
  }

  // To the section that a text next to it speaks of.
  const backupsLink = (place) => button(`open-backups-${place}`, [icon('archive'), t('backups.open')], openBackups, { class: 'link-btn' });

  // A whole read that nothing explains: the bytes, and the one button that lets the lighting go on.
  function reviewBox(place) {
    const what = h('p', { id: `air-changes-${place}` });
    const error = h('p', { class: 'error', role: 'alert', id: `air-review-error-${place}`, hidden: true });
    const goOn = button(`air-go-on-${place}`, [icon('check'), t('air.review.goOn')], goOnFromRead);
    const el = h('div', { class: 'air-review', id: `air-review-${place}`, hidden: true }, h('p', {}, t('air.review.what')), what, h('p', {}, t('air.review.cable')), backupsLink(place), h('div', { class: 'lab-actions' }, goOn), error);
    return {
      el,
      update({ state, changes }) {
        setProp(el, 'hidden', state !== 'review');
        setText(what, el.hidden ? '' : changesText(changes));
        setProp(goOn, 'disabled', el.hidden || isWriting());
        setMessage(error, app.airError);
      },
    };
  }

  // By how the last change went. What is not here did not take effect, or was changed by hand meanwhile.
  const OUTCOMES = { applied: { icon: 'circle-check' }, sent: { icon: 'send' }, held: { icon: 'lock' }, unexpected: { icon: 'triangle-alert' } };
  function outcomeSign(last) {
    const known = OUTCOMES[last && last.outcome];
    return known ? icon(known.icon) : icon('info');
  }

  // isWritable: with controls for what the effect uses, in place of its values as text. isAir: over
  // Bluetooth, from the settings the app knows.
  function wirelessLightView(calibration, isWritable, isAir) {
    const pickOne = isAir ? pickBluetooth : pickReceiver;
    const review = reviewBox('light');
    const source = h('p', { class: 'muted', id: 'air-source', hidden: true });
    const outcome = h('p', { class: 'lab-result', id: 'air-outcome', role: 'status', hidden: true });
    const board = drawBoard('preview');
    const caption = h('p', { class: 'muted', id: 'preview-caption' });
    const name = h('h2', { id: 'effect-title' });
    const old = oldNote();
    const slotFacts = h('dl', { class: 'facts wireless-facts', id: 'wireless-slot' });
    const slotNote = h('p', { class: 'muted', id: 'wireless-slot-note' });
    const effect = effectGroup(isWritable ? pickOne('effectId') : () => {}, new Map());
    const fields = !isWritable ? {} : {
      brightness: field('brightness', icon('sun'), t('brightness'), levelGroup('brightness', calibration.brightnessMax + 1, t('off'), t('brightness'), pickOne('brightness'))),
      speed: field('speed', icon('gauge'), t('speed'), speedGroup(pickOne('speed'))),
      color: field('color', icon('palette'), t('colourSlot'), colourGroup(FX.COLORS.map((c) => ledDot(c.id)), pickOne('color'))),
    };
    const el = h(
      'div',
      { class: 'light' },
      h('div', { class: 'stage' }, board, caption),
      h('div', { class: 'console' }, h('div', { class: 'console-head' }, name, old), review.el, slotFacts, Object.values(fields).map((f) => f.el), slotNote, source, outcome),
      effectSection(effect.el),
    );

    function noteFor(shown, facts) {
      if (!shown) return '';
      if (shown.id === FX.OFF_EFFECT) return t('wireless.isOff');
      if (!calibration) return t('wireless.notCalibrated');
      if (!facts) return t('wireless.slotMissing');
      return FX.hasOwnColours(shown.id) ? t('wireless.factoryNames') : '';
    }

    function update() {
      const { busy: running, wanted, saved: isSaved } = app.receiver;
      const isSaving = running === 'lighting' || running === 'air';
      const busy = running === 'air' ? null : running; // over Bluetooth the controls do not wait
      const config = isAir ? wantedOverBluetooth() : isSaving ? withWanted(app.wireless.config, wanted) : app.wireless.config;
      const { bluetoothLighting: air } = app.wireless;
      const isTold = isBluetooth() && air.isOn;
      review.update(air);
      setMessage(source, isAir && air.known ? airSourceText(air.known, formatDate) : '');
      const isOver = Boolean(air.last) && air.last.time === app.airSeen; // something was picked since, and needed no write
      const end = isTold && !isSaving && !isOver ? airOutcomeText(air, formatDate) : null;
      setMessage(outcome, end, outcomeSign(air.last));
      outcome.classList.toggle('is-ok', Boolean(end) && air.last.outcome === 'applied');
      outcome.classList.toggle('is-bad', Boolean(end) && ['held', 'unexpected'].includes(air.last.outcome));
      const shown = wirelessEffect(config);
      const facts = calibration && wirelessSlot(config, calibration.brightnessMax);
      setText(name, shown ? shown.name : config.effectId === null ? t('wireless.effectMissing') : t('wireless.unknownEffect', { value: config.effectId }));
      if (isSaving || isSaved) setSigned(old, isSaving ? savingSign() : savedSign(), isSaving ? t('saving') : t('saved'));
      else showOld(old, config);
      old.classList.toggle('is-saved', !isSaving && isSaved);
      const rows = facts ? facts.map(({ name: term, text }) => h('div', {}, h('dt', {}, term), h('dd', {}, text))) : [];
      if (slotFacts.textContent !== rows.map((r) => r.textContent).join('')) slotFacts.replaceChildren(...rows);
      setProp(slotFacts, 'hidden', !facts || isWritable);
      setMessage(slotNote, isSaving ? '' : noteFor(shown, facts));
      // Over Bluetooth a new effect's own settings are there as soon as its write has ended.
      const isComing = isAir && isSaving && !config.slot && Boolean(shown) && FX.isAdjustable(shown.id);
      for (const [name, f] of Object.entries(fields)) {
        const isUsed = Boolean(facts || isComing) && { brightness: true, speed: shown.takesSpeed, color: shown.takesColor }[name];
        setProp(f.el, 'hidden', !isUsed);
        if (!isUsed) continue;
        if (isComing) {
          f.group.update({ value: null, busy: true, disabled: true });
          setText(f.value, '');
          continue;
        }
        const { [name]: value } = config.slot;
        f.group.update({ value, busy: Boolean(busy) });
        setText(f.value, name === 'color' ? colourName(null, value) : name === 'speed' ? `${value} (0–${FX.SPEED_MAX})` : value === 0 ? t('off') : `${value} / ${calibration.brightnessMax}`);
      }

      const isOff = Boolean(shown) && shown.id === FX.OFF_EFFECT;
      const isDrawn = Boolean(facts) && config.slot.brightness <= calibration.brightnessMax && config.slot.color <= FX.MULTICOLOR;
      const slot = isDrawn ? { ...config.slot, color: shown.takesColor ? config.slot.color : FX.MULTICOLOR } : { brightness: 0, color: 6 };
      tintBoard(board.firstElementChild, slot, calibration ? calibration.brightnessMax : 1);
      const text = isDrawn ? t('wireless.picture.drawn') : isOff ? t('wireless.isOff') : t('wireless.picture.blank');
      setText(caption, text);
      setLabel(board.firstElementChild, t('wireless.picture.label', { text }));
      effect.update({ value: shown ? shown.id : null, busy: Boolean(busy), disabled: !isWritable, missing: isAir ? FX.CUSTOM_FLAG_EFFECT : undefined });
    }

    return { el, update };
  }

  function wirelessKeyboardView() {
    const values = Object.fromEntries(Object.keys(SETTINGS).map((name) => [name, h('span', { class: 'field-value', id: `value-${name}` })]));
    const old = oldNote();
    const el = h(
      'div',
      { class: 'settings' },
      h('div', { class: 'section-head' }, h('h2', {}, icon('keyboard', { size: 20 }), t('settings.title')), old),
      Object.entries(SETTINGS).map(([name, setting]) => h('div', { class: 'field' }, h('div', { class: 'field-head' }, h('h3', {}, settingSign(name), setting.name), values[name]))),
    );
    return {
      el,
      update() {
        const { config } = app.wireless;
        showOld(old, config);
        for (const [name, value] of Object.entries(values)) setText(value, wirelessSetting(config, name));
      },
    };
  }

  function chooseWirelessView(tab) {
    const { access, config, lastRead, isReading } = app.wireless;
    if (access !== 'granted') return ['wireless-access', wirelessAccessView];
    const isAir = tab === 'light' && Boolean(airConfig());
    if (!config && !isAir) {
      const isWaiting = isReading || lastRead === 'none';
      return isWaiting
        ? ['wireless-reading', () => looking(t('wireless.reading'))]
        : ['wireless-nothing', () => notice(t('wireless.nothing.title'), [t('wireless.nothing.text')], null, icon('info', { size: 20 }))];
    }
    if (tab === 'keyboard') return ['wireless-keyboard', wirelessKeyboardView];
    const { calibration } = app.status;
    const canWrite = Boolean(calibration) && (isAir ? app.wireless.bluetoothLighting.isWritable : isReceiver() && app.wireless.isWritable);
    return [`wireless-light:${calibrationKey(calibration)}:${canWrite}:${isAir}`, () => wirelessLightView(calibration, canWrite, isAir)];
  }

  // The strip under the top bar.
  function renderWireless() {
    setProp($('wireless-bar'), 'hidden', !isWireless() || app.tab === 'shortcuts' || isSetupOpen());
    if (!isWireless()) return;
    const { access, isReading } = app.wireless;
    setText($('wireless-what'), wirelessWhatText(app.wireless));
    const level = wirelessLevel(app.wireless);
    for (const name of Object.keys(LEVELS)) $('wireless-bar').classList.toggle(`is-${name}`, name === level);
    setIcon($('wireless-bar'), icon(LEVELS[level].icon, { size: 20 }));
    setMessage($('wireless-read'), access === 'granted' ? wirelessReadText(app.wireless) : '');
    setProp($('wireless-refresh'), 'hidden', access !== 'granted');
    setProp($('wireless-refresh'), 'disabled', isReading || Boolean(app.receiver.busy));
    const ask = askToAllow(app.wireless);
    setProp($('wireless-allow'), 'hidden', !ask);
    if (ask) setWords($('wireless-allow'), ask.label);
    setProp($('wireless-allow'), 'disabled', isWriting());
    setProp($('wireless-backups'), 'hidden', !(isBluetooth() && app.wireless.bluetoothLighting.isOn && airState() === 'locked'));
    setMessage($('wireless-error'), app.interrupted ? t('state.interrupted') : app.wirelessError);
    // A dialog may still be open from before the cable came out.
    for (const id of ['restore-confirm', 'colours-confirm']) setProp($(id), 'disabled', true);
  }

  // What can be done over this link.
  function wirelessWhatText({ link, isWriteOn, isWritable, bluetoothLighting }) {
    if (link !== 'receiver') return bluetoothLighting.isOn ? AIR_STATES[bluetoothLighting.state] : t('wireless.viewOnly');
    if (!isWriteOn) return t('receiver.viewOnly');
    return isWritable ? t('receiver.lightingOnly') : t('receiver.notWhole');
  }

  // How much that matters. The same cases as above: a switch that is off is as it should be.
  function wirelessLevel({ link, isWriteOn, isWritable, bluetoothLighting }) {
    if (link !== 'receiver') return bluetoothLighting.isOn ? AIR_LEVELS[bluetoothLighting.state] : 'info';
    return isWriteOn && !isWritable ? 'attention' : 'info';
  }

  // Where the lighting could be changed, were it not for a switch: that switch. The dialog is the one
  // of the Wireless section, and nothing is allowed before it is confirmed.
  function askToAllow({ link, access, lastRead, isWriteOn, bluetoothLighting }) {
    if (app.tab !== 'light' || access !== 'granted' || !app.status.calibration) return null;
    if (link === 'bluetooth') return bluetoothLighting.isOn || airState() === 'locked' ? null : { label: t('air.switch'), open: openAirDialog };
    return isWriteOn || lastRead === 'no_answer' ? null : { label: t('lab.switch'), open: openLabDialog };
  }

  function wirelessReadText({ link, isReading, lastRead, battery, config }) {
    if (app.receiver.busy) return t('writing');
    if (isReading) return t('wireless.read.now');
    if (lastRead === 'none') return t('wireless.read.waiting');
    const parts = [battery, config].filter(Boolean);
    const latest = (list) => formatTime(list.map((p) => p.readAt).sort().pop());
    const old = parts.filter((p) => p.isOld);
    const sentences = (...list) => join(list.concat(old.length > 0 && t('wireless.read.showingOld', { time: latest(old) })).filter(Boolean), ' ');
    if (lastRead === 'failed') return sentences(t('wireless.read.failed'));
    if (lastRead === 'no_answer') return sentences(link === 'receiver' ? t('wireless.read.receiverNoAnswer') : t('wireless.read.noAnswer'));
    const fresh = parts.filter((p) => !p.isOld);
    return sentences(
      fresh.length > 0 ? t('wireless.read.at', { time: latest(fresh) }) : t('wireless.read.justNow'),
      !config || config.isOld ? t('wireless.read.settingsMissing') : (!battery || battery.isOld) && t('wireless.read.batteryMissing'),
    );
  }

  /* ---------- The lab, and the Wireless section of the keyboard tab ----------
     The section has the two switches for the lighting: over the receiver, and over Bluetooth.
     The lab is a tab that is hidden until asked for. The experiments over the receiver are in it, of
     which none can be run, many reads in a row over Bluetooth, and two experiments that write over
     Bluetooth, with a switch of their own. */

  // The ten packets, where they come from, and with `hasBytes` what is in them.
  function packetTable(packets, hasBytes) {
    const head = [t('lab.bt.col.packet'), t('lab.bt.col.origin'), t('lab.bt.col.seen'), hasBytes && t('lab.bt.col.bytes')].filter(Boolean);
    const from = { bluetooth: t('connection.bluetooth'), carried: t('lab.bt.from.carried') };
    return h(
      'table',
      { class: 'packets', 'aria-label': t('lab.bt.run.table') },
      h('thead', {}, h('tr', {}, head.map((text) => h('th', { scope: 'col' }, text)))),
      h('tbody', {}, packets.map(({ index, origin, seen, payload }) => h(
        'tr',
        { class: origin === 'carried' ? 'is-carried' : '' },
        h('th', { scope: 'row' }, String(index)),
        h('td', {}, from[origin] || (seen > 0 ? from.bluetooth : t('lab.bt.from.nothing'))),
        h('td', {}, String(seen)),
        hasBytes && h('td', {}, h('samp', {}, payload.match(/../g).join(' '))),
      ))),
    );
  }

  function bluetoothPart() {
    const link = h('p', { class: 'lab-link', id: 'bluetooth-link', role: 'status' });
    const gathered = h('div', { class: 'lab-part', id: 'bluetooth-gathered', hidden: true });
    const isAllowed = h('span', { class: 'switch-state', id: 'bluetooth-switch-state' });
    const toggle = button('bluetooth-switch', [h('span', { class: 'switch-mark', 'aria-hidden': 'true' }), h('span', {}, t('lab.bt.switch')), isAllowed], () => {
      if (app.lab.bluetooth.isOn) setBluetoothWrites(false);
      else if (app.lab.bluetooth.isOnBluetooth) openBluetoothDialog();
    }, { class: 'btn switch', role: 'switch', 'aria-checked': 'false' });
    const error = h('p', { class: 'error', id: 'bluetooth-error', role: 'alert', hidden: true });
    const locked = h('p', { class: 'error', id: 'bluetooth-locked', hidden: true });
    const unsaved = h('p', { class: 'error', id: 'bluetooth-unsaved', hidden: true });
    const steps = [
      { id: 'B1', name: t('lab.bt.B1.name'), what: t('lab.bt.B1.what'), run: t('lab.bt.B1.run') },
      { id: 'B2', name: t('lab.bt.B2.name'), what: t('lab.bt.B2.what'), run: t('lab.bt.B2.run') },
    ].map(({ id, name, what, run }) => ({
      id,
      name,
      what,
      start: button(`bluetooth-run-${id}`, [icon('send'), run], () => openRunDialog(id)),
      refusal: h('p', { class: 'muted', id: `bluetooth-refusal-${id}` }),
      result: h('div', { class: 'lab-result', id: `bluetooth-result-${id}`, hidden: true }),
    }));
    const el = h(
      'section',
      { class: 'lab-part' },
      h('h3', {}, icon('bluetooth'), t('lab.bt')),
      h('p', {}, t('lab.bt.what')),
      h('p', {}, t('lab.bt.known')),
      h('p', {}, t('lab.bt.worst')),
      link,
      gathered,
      toggle,
      error,
      locked,
      unsaved,
      h('div', { class: 'lab-steps' }, steps.map((s) => h('div', { class: 'lab-step' }, h('h4', {}, s.name), h('p', {}, s.what), h('div', { class: 'lab-actions' }, s.start), s.refusal, s.result))),
    );
    let shownState;

    function update() {
      const { bluetooth, isBusy } = app.lab;
      const { isOnBluetooth, isOn, isLocked, isUnsaved, reads, packets, problems, block } = bluetooth;
      const isRunning = app.receiver.busy === 'bluetooth';
      const isFree = !isWriting() && !isBusy;
      setSigned(link, isRunning ? savingSign() : icon('info'), isRunning ? t('lab.bt.running') : !isOnBluetooth ? t('lab.bt.other') : block ? t('lab.bt.ready') : join(bluetoothProblemsText(problems), ' '));
      setProp(gathered, 'hidden', !isOnBluetooth);
      setAttr(toggle, 'aria-checked', String(isOn));
      setProp(toggle, 'disabled', !isFree || !(isOn || isOnBluetooth)); // off is possible anywhere
      setText(isAllowed, isOn ? t('lab.switch.on') : t('lab.switch.off'));
      setMessage(error, app.bluetoothError);
      setMessage(locked, isLocked ? t('lab.bt.locked') : '');
      setMessage(unsaved, isUnsaved ? t('lab.bt.unsaved') : '');
      for (const { id, start, refusal } of steps) {
        const step = bluetooth.steps.find((s) => s.id === id);
        setProp(start, 'disabled', !isFree || !step.isEnabled);
        setMessage(refusal, step.refusal ? step.refusal.message : '');
      }
      const state = JSON.stringify(bluetooth);
      if (state === shownState) return;
      shownState = state;
      gathered.replaceChildren(
        h('h4', {}, t('lab.bt.gathered')), h('p', {}, t('lab.bt.reads', { reads })), packetTable(packets, false), h('p', { class: 'muted' }, t('lab.bt.fresh')));
      for (const { id, result } of steps) {
        const { last } = bluetooth.steps.find((s) => s.id === id);
        const lines = last ? [...bluetoothRunText(last, formatDate), t('lab.when', { time: formatDate(last.time) })] : [];
        result.replaceChildren(...lines.map((line) => h('p', {}, line)));
        setProp(result, 'hidden', !last);
        const isBad = Boolean(last) && (BLUETOOTH_BAD.includes(last.verdict) || Boolean(last.check && last.check.kind === 'other'));
        const isRefuted = Boolean(last && last.check && last.check.kind !== 'as_intended');
        result.classList.toggle('is-ok', Boolean(last) && !isRefuted && ['nothingWrongSeen', 'applied'].includes(last.verdict));
        result.classList.toggle('is-bad', isBad);
      }
    }

    return { el, update };
  }

  // The lighting itself is on its own tab; here is the switch, and what the app knows.
  function airPart() {
    const state = h('p', { class: 'lab-link', id: 'air-state', role: 'status' });
    const known = h('p', { class: 'muted', id: 'air-known', hidden: true });
    const outcome = h('p', { class: 'muted', id: 'air-last', hidden: true });
    const strays = h('p', { class: 'error', id: 'air-strays', hidden: true });
    const isAllowed = h('span', { class: 'switch-state', id: 'air-switch-state' });
    const toggle = button('air-switch', [h('span', { class: 'switch-mark', 'aria-hidden': 'true' }), h('span', {}, t('air.switch')), isAllowed], () => {
      const { isOnBluetooth, lighting } = app.lab.bluetooth;
      if (lighting.isOn) setBluetoothLighting(false);
      else if (isOnBluetooth) openAirDialog();
    }, { class: 'btn switch', role: 'switch', 'aria-checked': 'false' });
    const error = h('p', { class: 'error', id: 'air-error', role: 'alert', hidden: true });
    const review = reviewBox('keyboard');
    const toBackups = backupsLink('locked');
    const el = h('section', { class: 'lab-part' }, h('h3', {}, icon('bluetooth'), t('air.title')), h('p', {}, t('air.what')), toggle, error, state, known, outcome, strays, toBackups, review.el);

    function update() {
      const { isOnBluetooth, lighting } = app.lab.bluetooth;
      setAttr(toggle, 'aria-checked', String(lighting.isOn));
      setProp(toggle, 'disabled', isWriting() || app.lab.isBusy || !(lighting.isOn || isOnBluetooth)); // off is possible anywhere
      setText(isAllowed, lighting.isOn ? t('lab.switch.on') : t('lab.switch.off'));
      setMessage(error, lighting.state === 'review' ? '' : app.airError); // the box tells it then
      const isElsewhere = !lighting.isOn && !isOnBluetooth && !['locked', 'held', 'review'].includes(lighting.state);
      const level = isElsewhere ? 'info' : AIR_LEVELS[lighting.state];
      setSigned(state, icon(LEVELS[level].icon), isElsewhere ? t('air.state.other') : AIR_STATES[lighting.state]);
      setProp(toBackups, 'hidden', lighting.state !== 'locked');
      setMessage(known, lighting.known ? airSourceText(lighting.known, formatDate) : '');
      setMessage(outcome, airOutcomeText(lighting, formatDate), outcomeSign(lighting.last));
      setMessage(strays, lighting.state === 'locked' && lighting.changes.length > 0 ? t('air.lockedFor', { changes: changesText(lighting.changes) }) : '');
      review.update(lighting);
    }

    return { el, update };
  }

  function receiverPart() {
    const link = h('p', { class: 'lab-link', id: 'lab-link', role: 'status' });
    const isAllowed = h('span', { class: 'switch-state', id: 'lab-switch-state' });
    const toggle = button('lab-switch', [h('span', { class: 'switch-mark', 'aria-hidden': 'true' }), h('span', {}, t('lab.switch')), isAllowed], () => {
      if (app.lab.isOn) setReceiverWrites(false);
      else if (app.lab.isOnReceiver) openLabDialog();
    }, { class: 'btn switch', role: 'switch', 'aria-checked': 'false' });
    const error = h('p', { class: 'error', id: 'lab-error', role: 'alert', hidden: true });
    const el = h('section', { class: 'lab-part' }, h('h3', {}, icon('radio'), t('receiver.title')), h('p', {}, t('lab.switch.what')), toggle, error, link);

    function update() {
      const { lab } = app;
      setSigned(link, icon('info'), labLinkText(lab, isWired() ? null : app.wireless));
      setAttr(toggle, 'aria-checked', String(lab.isOn));
      setProp(toggle, 'disabled', isWriting() || lab.isBusy || !(lab.isOn || lab.isOnReceiver)); // off is possible anywhere
      setText(isAllowed, lab.isOn ? t('lab.switch.on') : t('lab.switch.off'));
      setMessage(error, app.labError);
    }

    return { el, update };
  }

  function wirelessSection() {
    const parts = [receiverPart(), airPart()];
    return { el: h('div', { class: 'lab' }, parts.map((part) => part.el)), update() { for (const part of parts) part.update(); } };
  }

  /* The app itself: an item in the menu bar, and opening at login, which is there only with it. The
     switches show what the app and macOS say, not what was asked for. */
  const OWN_SWITCHES = { menuBar: 'appSetMenuBar', login: 'appSetOpenAtLogin' };

  /* macOS is asked about the login each time: when the section comes into view, when the user comes back
     to the app with it in view, and after a switch. Not by the clock. */
  async function refreshOwn() {
    if (isSetupOpen() || app.tab !== 'keyboard' || app.choosing) return;
    try {
      const own = await call('appState');
      if (app.choosing) return;
      app.own = own;
    } catch {
      return; // the next time
    }
    render();
  }

  async function setOwn(name, isOn) {
    if (app.choosing) return;
    app.choosing = name;
    app.ownError = null;
    render();
    let own = null;
    try {
      own = await call(OWN_SWITCHES[name], { isOn });
    } catch (error) {
      app.ownError = { of: name, text: error.message };
    }
    app.choosing = null;
    if (own) app.own = own;
    render();
    if (!own) await refreshOwn(); // what it is now
  }

  const isLoginOn = () => app.own.openAtLogin === 'on'; // waiting for the user, macOS does not open it

  function loginText({ keepInMenuBar, openAtLogin, isOpenAtLoginWanted }) {
    if (!keepInMenuBar) return openAtLogin === 'on' ? t('app.login.alone') : t('app.login.needsMenuBar');
    if (openAtLogin === 'needs_approval') return t('app.login.needsApproval');
    return ['off', 'not_found'].includes(openAtLogin) && isOpenAtLoginWanted ? t('app.login.gone') : '';
  }

  function appView() {
    const part = (name, title, what, isOn) => {
      const isAllowed = h('span', { class: 'switch-state', id: `app-${name}-state` });
      const toggle = button(`app-${name}`, [h('span', { class: 'switch-mark', 'aria-hidden': 'true' }), h('span', {}, title), isAllowed], () => setOwn(name, !isOn()), { class: 'btn switch', role: 'switch', 'aria-checked': 'false' });
      const error = h('p', { class: 'error', id: `app-${name}-error`, role: 'alert', hidden: true });
      const note = h('p', { class: 'lab-link', id: `app-${name}-note`, role: 'status', hidden: true });
      return {
        el: h('section', { class: 'lab-part' }, h('p', {}, what), toggle, error, note),
        update(isDisabled, text = '') {
          setAttr(toggle, 'aria-checked', String(isOn()));
          setProp(toggle, 'disabled', Boolean(app.choosing) || isDisabled);
          setText(isAllowed, isOn() ? t('lab.switch.on') : t('lab.switch.off'));
          setMessage(error, app.ownError && app.ownError.of === name ? app.ownError.text : '');
          setMessage(note, text, icon('info'));
        },
      };
    };
    const menuBar = part('menuBar', t('app.menuBar'), t('app.menuBar.what'), () => app.own.keepInMenuBar);
    const login = part('login', t('app.login'), t('app.login.what'), isLoginOn);
    return {
      el: h('div', { class: 'lab' }, menuBar.el, login.el),
      update() {
        // The item is where a change made in the menu is followed.
        const isHeld = app.own.keepInMenuBar && isWriting();
        menuBar.update(isHeld, isHeld ? t('writing') : '');
        // macOS may open the app all the same. That can always be ended here.
        login.update((!app.own.keepInMenuBar && !isLoginOn()) || app.own.openAtLogin === 'unavailable', loginText(app.own));
      },
    };
  }

  function labView() {
    const bluetooth = bluetoothPart();
    const locked = h('p', { class: 'error', id: 'lab-locked', hidden: true });
    const concluded = h('div', { class: 'lab-steps', id: 'lab-concluded' });
    const conclusion = h('p', { id: 'lab-conclusion' });
    const censusLink = h('p', { class: 'lab-link', id: 'census-link', role: 'status' });
    const censusError = h('p', { class: 'error', id: 'census-error', role: 'alert', hidden: true });
    const censusResult = h('div', { class: 'lab-result', id: 'census-result', hidden: true });
    const start = button('census-start', [icon('play'), t('lab.census.start')], startCensus);
    const stop = button('census-stop', [icon('square'), t('lab.census.stop')], stopCensus);
    const comparisons = {
      read: h('dd', { id: 'lab-read' }),
      backup: h('dd', { id: 'lab-backup' }),
      intended: h('dd', { id: 'lab-intended' }),
    };
    const row = (name, value) => h('div', {}, h('dt', {}, name), value);
    const el = h(
      'div',
      { class: 'lab' },
      h(
        'section',
        { class: 'lab-part' },
        h('h2', {}, icon('flask-conical', { size: 20 }), t('lab.title')),
        h('p', {}, t('lab.what')),
        h('p', {}, t('lab.risk')),
        h('p', {}, t('lab.recover')),
        h('p', {}, t('lab.switches')),
      ),
      h(
        'section',
        { class: 'lab-part' },
        h('h3', {}, icon('list-checks'), t('lab.census')),
        h('p', { class: 'muted' }, t('lab.census.what')),
        censusLink,
        h('div', { class: 'lab-actions' }, start, stop),
        censusError,
        censusResult,
      ),
      bluetooth.el,
      h('section', { class: 'lab-part' }, h('h3', {}, icon('history'), t('lab.round1')), h('p', { class: 'muted' }, t('lab.round1.why')), conclusion, concluded),
      h('section', { class: 'lab-part' }, h('h3', {}, icon('lock'), t('lab.round2')), h('p', { id: 'lab-round2' }, t('lab.round2.closed')), locked),
      h(
        'section',
        { class: 'lab-part' },
        h('h3', {}, icon('git-compare'), t('lab.compare')),
        h('dl', { class: 'lab-facts' }, row(t('lab.compare.read'), comparisons.read), row(t('lab.compare.backup'), comparisons.backup), row(t('lab.compare.intended'), comparisons.intended)),
      ),
    );

    const linesOf = (lines) => lines.map((line) => h('p', {}, line));
    const isShown = (node, lines) => node.textContent === lines.map(say).join('');

    function showConcluded(results) {
      const isNotApplied = results.some((r) => r.verdict === 'ignored');
      setMessage(conclusion, results.length === 0 ? t('lab.round1.none') : isNotApplied ? t('lab.round1.notApplied') : '');
      const rows = results.map((r) => [LAB_CONCLUDED[r.experiment], [...labResultText(r), t('lab.when', { time: formatDate(r.time) })], r]);
      if (isShown(concluded, rows.flatMap(([name, lines]) => [name, ...lines]))) return;
      concluded.replaceChildren(...rows.map(([name, lines, { experiment, verdict }]) => {
        const result = h('div', { class: 'lab-result', id: `lab-result-${experiment}` }, linesOf(lines));
        result.classList.toggle('is-ok', verdict === 'asExpected');
        result.classList.toggle('is-bad', verdict === 'unexpected');
        return h('div', { class: 'lab-step' }, h('h4', {}, name), result);
      }));
    }

    function showCensus(census) {
      const { isEnabled, running, last } = census;
      setSigned(censusLink, running ? savingSign() : icon('info'), censusLinkText(census, isWired() ? null : app.wireless));
      setProp(start, 'disabled', !isEnabled);
      setProp(stop, 'disabled', !running);
      setProp(stop, 'hidden', !running);
      setMessage(censusError, app.censusError);
      const lines = last ? [...censusText(last, formatDate), t('lab.when', { time: formatDate(last.time) })] : [];
      if (!isShown(censusResult, lines)) censusResult.replaceChildren(...linesOf(lines));
      setProp(censusResult, 'hidden', !last);
      censusResult.classList.toggle('is-ok', Boolean(last) && last.isWhole);
    }

    function update() {
      const { lab } = app;
      setMessage(locked, lab.isLocked ? t('lab.locked') : '');
      showConcluded(lab.concluded);
      showCensus(lab.census);
      bluetooth.update();
      const packets = (list) => (list.length > 0 ? list.join(' ') : t('lab.compare.noPackets'));
      setText(comparisons.read, lab.read
        ? join(lab.read.attempts.map((list, i) => t('lab.compare.attempt', { number: i + 1, packets: packets(list) })), '; ')
        : t('lab.compare.none'));
      setText(comparisons.backup, lab.backup ? changesText(lab.backup.changes) : t('lab.compare.none'));
      setText(comparisons.intended, lab.intended ? join([lab.intended.with, changesText(lab.intended.changes)], ': ') : t('lab.compare.none'));
    }

    return { el, update };
  }

  const allowing = { busy: false, error: null };

  function showLab() {
    setMessage($('lab-dialog-error'), allowing.error);
    for (const id of ['lab-confirm', 'lab-cancel']) setProp($(id), 'disabled', allowing.busy);
  }

  function openLabDialog() {
    allowing.error = null;
    showLab();
    $('lab-dialog').showModal();
  }

  async function confirmLab() {
    if (isRefused()) {
      allowing.error = droppedText();
      showLab();
      return;
    }
    allowing.busy = true;
    showLab();
    allowing.error = await setReceiverWrites(true);
    allowing.busy = false;
    app.labError = null; // told here, not on the page behind
    showLab();
    if (!allowing.error) $('lab-dialog').close();
    render();
  }

  function bindLabDialog() {
    $('lab-confirm').addEventListener('click', confirmLab);
    $('lab-cancel').addEventListener('click', () => $('lab-dialog').close());
    $('lab-dialog').addEventListener('cancel', (e) => {
      if ($('lab-confirm').disabled) e.preventDefault();
    });
  }

  // In a dialog, which is in front of the page.
  const droppedText = () => (app.isWrittenElsewhere ? t('writing.dropped') : t('writing'));

  const allowingBluetooth = { busy: false, error: null };

  function showBluetoothDialog() {
    setMessage($('bluetooth-dialog-error'), allowingBluetooth.error);
    for (const id of ['bluetooth-confirm', 'bluetooth-cancel']) setProp($(id), 'disabled', allowingBluetooth.busy);
  }

  function openBluetoothDialog() {
    allowingBluetooth.error = null;
    showBluetoothDialog();
    $('bluetooth-dialog').showModal();
  }

  async function confirmBluetooth() {
    if (isRefused()) {
      allowingBluetooth.error = droppedText();
      showBluetoothDialog();
      return;
    }
    allowingBluetooth.busy = true;
    showBluetoothDialog();
    allowingBluetooth.error = await setBluetoothWrites(true);
    allowingBluetooth.busy = false;
    app.bluetoothError = null; // told here, not on the page behind
    showBluetoothDialog();
    if (!allowingBluetooth.error) $('bluetooth-dialog').close();
    render();
  }

  const allowingAir = { busy: false, error: null };

  function showAirDialog() {
    setMessage($('air-dialog-error'), allowingAir.error);
    for (const id of ['air-confirm', 'air-cancel']) setProp($(id), 'disabled', allowingAir.busy);
  }

  function openAirDialog() {
    allowingAir.error = null;
    showAirDialog();
    $('air-dialog').showModal();
  }

  async function confirmAir() {
    if (isRefused()) {
      allowingAir.error = droppedText();
      showAirDialog();
      return;
    }
    allowingAir.busy = true;
    showAirDialog();
    allowingAir.error = await setBluetoothLighting(true);
    allowingAir.busy = false;
    app.airError = null; // told here, not on the page behind
    showAirDialog();
    if (!allowingAir.error) $('air-dialog').close();
    render();
  }

  // What the dialog asks, or asked last: the experiment, the block as it will be sent, how that differs
  // from what was read, and what the table shows.
  let asked = null;

  const effectText = (id) => t('lab.bt.run.effect', { id, name: (FX.effectById(id) || { name: t('effect.notListed') }).name });

  function showRunDialog() {
    if (!asked) return;
    const { experiment, intended, packets, reads } = asked;
    const carried = packets.filter((p) => p.origin === 'carried').map((p) => p.index);
    setWords($('bluetooth-run-title'), { B1: t('lab.bt.run.B1.title'), B2: t('lab.bt.run.B2.title') }[experiment]);
    const [change] = intended;
    setText($('bluetooth-run-text'), change
      ? t('lab.bt.run.B2.text', { offset: change.offset, before: effectText(change.before), after: effectText(change.after) })
      : t('lab.bt.run.B1.text'));
    $('bluetooth-run-table').replaceChildren(packetTable(packets, true));
    setText($('bluetooth-run-carried'), carried.length > 0
      ? t('lab.bt.run.carried', { reads, packets: carried.join(' ') })
      : t('lab.bt.run.whole', { reads }));
  }

  function openRunDialog(experiment) {
    const { steps, packets, reads } = app.lab.bluetooth;
    const { isEnabled, block, intended } = steps.find((s) => s.id === experiment);
    if (!isEnabled || !block || isWriting()) return;
    const sent = packets.map((p) => ({ ...p, payload: block.slice(p.index * 28, p.index * 28 + 28) }));
    asked = { experiment, block, intended, packets: sent, reads };
    showRunDialog();
    $('bluetooth-run-dialog').showModal();
    tellHolding();
  }

  // The dialog closes first: what comes of it is told on the page.
  async function confirmRun() {
    if (!$('bluetooth-run-dialog').open) return;
    const { experiment, block } = asked;
    $('bluetooth-run-dialog').close();
    await runOverBluetooth(experiment, block);
  }

  function bindBluetoothDialogs() {
    $('air-confirm').addEventListener('click', confirmAir);
    $('air-cancel').addEventListener('click', () => $('air-dialog').close());
    $('air-dialog').addEventListener('cancel', (e) => {
      if ($('air-confirm').disabled) e.preventDefault();
    });
    $('bluetooth-confirm').addEventListener('click', confirmBluetooth);
    $('bluetooth-cancel').addEventListener('click', () => $('bluetooth-dialog').close());
    $('bluetooth-dialog').addEventListener('cancel', (e) => {
      if ($('bluetooth-confirm').disabled) e.preventDefault();
    });
    $('bluetooth-run-confirm').addEventListener('click', confirmRun);
    $('bluetooth-run-cancel').addEventListener('click', () => $('bluetooth-run-dialog').close());
  }

  /* ---------- Backups ----------
     A section of the keyboard tab, folded unless the page has just sent the owner there. */

  function toggleBackups() {
    app.areBackupsOpen = !areBackupsOpen();
    render();
  }

  // From anywhere on the page.
  function openBackups() {
    selectTab('keyboard', false);
    app.areBackupsOpen = true;
    render();
    $('backups-toggle').focus();
    $('backups-toggle').scrollIntoView({ block: 'start' });
  }

  // Each time the section is opened: what was told there before has been read.
  function loadOpenedBackups() {
    const isOpen = areBackupsOpen();
    if (isOpen === app.areBackupsLoaded) return;
    app.areBackupsLoaded = isOpen;
    if (!isOpen) return;
    app.restored = null;
    app.coloursRestored = null;
    app.areOlderShown = false;
    if (app.setup.backup && app.setup.backup.state !== 'saving') app.setup.backup = null;
    loadBackups();
  }

  async function loadBackups() {
    try {
      app.backups = await call('listBackups');
      app.backupsError = null;
      app.backupsAreStale = false;
    } catch (error) {
      app.backupsAreStale = noteBusy(error);
      app.backupsError = app.backupsAreStale ? null : error.message;
    }
    render();
  }

  // A state the self-test wrote is listed, so that nothing is hidden, but cannot be restored:
  // that would put the test byte back.
  function backupRow(backup) {
    const when = formatDate(backup.createdAt);
    return h(
      'li',
      { class: backup.selfTestState ? 'backup is-self-test' : 'backup' },
      h('span', { class: 'backup-when' }, when),
      h('span', { class: 'backup-what' }, h('span', {}, backup.reason, backup.isManual && h('span', { class: 'kept' }, icon('pin'), t('backups.kept'))), h('span', { class: 'muted' }, t('backups.effect', { effect: effectLabel(backup.effectId) }))),
      !backup.selfTestState && button(`restore-${backup.id}`, [icon('history'), t('backups.restore')], () => openRestore(backup), { 'aria-label': t('backups.restoreThis', { when }), 'data-restore': true }),
    );
  }

  // By the state of the file that keeps them; the driver's side is OriginalPaletteState.
  const ORIGINAL_COLOURS = {
    saved: t('colours.canRestore'),
    none: t('colours.nothingKept'),
    damaged: t('colours.fileDamaged'),
  };

  // What is said when the original cannot be shown; the driver's side is OriginalBackupReply.State.
  const ORIGINAL_BACKUP = {
    none: () => '',
    saved: () => '',
    missing: ({ createdAt }) => t('backups.original.missing', { when: formatDate(createdAt) }),
    damaged: () => t('backups.original.damaged'),
  };

  // Told once, in one place: a backup that was just made, or one that was just restored.
  function backupNews() {
    const { backup } = app.setup;
    if (backup && backup.state === 'saving') return t('setup.backup.saving');
    if (backup && backup.state === 'saved') return t('setup.backup.saved', { when: formatDate(backup.saved.createdAt) });
    return app.restored || '';
  }

  function backupsView() {
    const now = button('backup-now', [icon('save'), t('setup.backup.now')], backUpNow);
    const rule = h('p', { class: 'muted', id: 'backup-rule', hidden: true });
    const originalRow = h('ul', { class: 'backups', id: 'backup-original-row' });
    const original = h(
      'section',
      { class: 'original', id: 'backup-original', 'aria-labelledby': 'h-original', hidden: true },
      h('h4', { id: 'h-original' }, icon('pin'), t('backups.original.title')),
      h('p', { class: 'muted' }, t('backups.original.text')),
      originalRow,
    );
    const originalError = h('p', { class: 'error', id: 'backup-original-error', hidden: true });
    const list = h('ul', { class: 'backups', id: 'backup-list' });
    const olderList = h('ul', { class: 'backups', id: 'backup-older-list', hidden: true });
    const older = button('backup-older', [icon('chevron-right'), words('')], () => {
      app.areOlderShown = !app.areOlderShown;
      render();
    }, { class: 'link-btn', 'aria-controls': 'backup-older-list' });
    const note = h('p', { class: 'muted', id: 'backup-note' });
    const locked = h('p', { class: 'muted locked-note', id: 'backup-locked' });
    const interrupted = h('p', { class: 'error', id: 'backup-interrupted', hidden: true });
    const error = h('p', { class: 'error', id: 'backup-error', role: 'alert', hidden: true });
    const news = h('p', { class: 'save-state is-saved', id: 'restore-state', role: 'status' });
    const facts = h('dl', { class: 'facts', id: 'calibration-facts' });
    const measure = button('remeasure', [icon('crosshair'), words('')], () => {
      if (!app.wizard) startWizard(true);
      selectTab('light', true);
    }, { class: 'link-btn' });
    const coloursText = h('p', { class: 'muted', id: 'colours-reason' });
    const coloursButton = button('restore-colours', [icon('rotate-ccw'), t('colours.restoreAll')], openColours);
    const coloursState = h('p', { class: 'save-state is-saved', id: 'colours-state', role: 'status' });
    const dump = h('pre', { class: 'dump', id: 'raw-dump', tabindex: '0', 'aria-label': t('raw.label') });
    let shownBackups;
    let olderCount = 0;
    let shownHex;
    let shownFacts;

    const el = h(
      'div',
      { class: 'backups-page' },
      h(
        'section',
        { 'aria-labelledby': 'h-backups' },
        h('div', { class: 'section-head' }, h('h3', { id: 'h-backups' }, icon('save'), t('backups.title')), news, now),
        rule, locked, interrupted, error, note, originalError, original, list, olderList, older,
      ),
      h(
        'div',
        { class: 'side' },
        h('section', { class: 'colours', 'aria-labelledby': 'h-colours' }, h('h3', { id: 'h-colours' }, icon('palette'), t('colours.title')), coloursText, coloursButton, coloursState),
        h('section', { 'aria-labelledby': 'h-calibration' }, h('h3', { id: 'h-calibration' }, icon('crosshair'), t('calibration.title')), facts, h('div', { class: 'links' }, measure, openSetupButton('backups-setup'))),
        h(
          'details',
          { class: 'raw', id: 'raw', open: app.isRawOpen, ontoggle: (e) => { app.isRawOpen = e.target.open; } },
          h('summary', {}, t('raw.title')),
          h('p', { class: 'muted' }, t('raw.text')),
          dump,
        ),
      ),
    );

    function calibrationFacts(calibration) {
      if (!calibration) return [h('div', {}, h('dt', {}, t('calibration.state')), h('dd', {}, t('calibration.none')))];
      const direction = { true: t('calibration.higherIsFaster'), false: t('calibration.lowerIsFaster') }[String(calibration.speedFasterIsHigher)] || t('calibration.none');
      const rows = [
        [t('calibration.firstSlot'), `Byte ${calibration.slotBase}`],
        [t('calibration.max'), String(calibration.brightnessMax)],
        [t('speed'), direction],
        [t('calibration.when'), formatDate(calibration.measuredAt)],
      ];
      return rows.map(([term, text]) => h('div', {}, h('dt', {}, term), h('dd', {}, text)));
    }

    function dumpLines(hex) {
      const bytes = hex.match(/../g);
      const lines = [];
      for (let start = 0; start < bytes.length; start += 16) {
        const cells = bytes.slice(start, start + 16).flatMap((b, i) => [
          ' ',
          start + i === FX.EFFECT_OFFSET ? h('mark', { title: t('raw.effect') }, b.toUpperCase()) : b.toUpperCase(),
        ]);
        lines.push(h('span', { class: 'dump-offset' }, String(start).padStart(3, '0')), ' ', ...cells, '\n');
      }
      return lines;
    }

    function update() {
      if (app.backups !== shownBackups) {
        shownBackups = app.backups;
        const parts = app.backups ? splitBackups(app.backups) : { original: null, shown: [], older: [] };
        originalRow.replaceChildren(...[parts.original].filter(Boolean).map(backupRow));
        setProp(original, 'hidden', !parts.original);
        list.replaceChildren(...parts.shown.map(backupRow));
        olderList.replaceChildren(...parts.older.map(backupRow));
        olderCount = parts.older.length;
        setMessage(originalError, app.backups ? ORIGINAL_BACKUP[app.backups.original.state](app.backups.original) : '');
        setMessage(rule, app.backups ? t('backups.rule', { count: app.backups.automaticLimit }) : '');
      }
      setProp(olderList, 'hidden', !app.areOlderShown || olderCount === 0);
      setProp(older, 'hidden', olderCount === 0);
      setWords(older, app.areOlderShown ? t('backups.fewer') : t('backups.older', { count: olderCount }));
      setAttr(older, 'aria-expanded', String(app.areOlderShown));

      const { backup } = app.setup;
      const isLocked = isWriting() || !isUsable() || Boolean(backup && backup.state === 'saving');
      for (const rows of [originalRow, list, olderList]) {
        for (const b of rows.querySelectorAll('[data-restore]')) setProp(b, 'disabled', isLocked);
      }
      setProp(now, 'disabled', isLocked);
      setMessage(locked, isUsable() ? '' : t('backups.needCable'));
      // Over Bluetooth the strip under the top bar says it.
      setMessage(interrupted, app.interrupted && !isWired() && !isWireless() ? t('state.interrupted') : '');
      const isEmpty = app.backups && app.backups.backups.length === 0;
      setMessage(note, isEmpty ? t('backups.none') : !app.backups && !app.backupsError ? t('backups.loading') : '');
      const failure = backup && backup.state === 'failed' ? join([t('setup.backup.failed'), backup.error], ' ') : null;
      setMessage(error, app.backupsError || failure);
      setSigned(news, backup && backup.state === 'saving' ? savingSign() : savedSign(), backupNews());

      const { calibration, originalPalette } = app.status;
      setText(coloursText, !isUsable() ? t('colours.needCable') : ORIGINAL_COLOURS[originalPalette]);
      setProp(coloursButton, 'disabled', originalPalette !== 'saved' || isLocked);
      setSigned(coloursState, savedSign(), app.coloursRestored);

      const factsKey = calibrationKey(calibration);
      if (factsKey !== shownFacts) {
        shownFacts = factsKey;
        facts.replaceChildren(...calibrationFacts(calibration));
      }
      setWords(measure, calibration ? t('calibration.again') : t('calibration.now'));
      setProp(measure, 'disabled', !isUsable());

      const hex = isUsable() && app.reading ? app.reading.rawHex : null;
      const dumpText = say(isBluetooth() ? t('raw.overBluetooth') : isUsable() ? t('wizard.reading') : t('raw.needCable'));
      if ((hex || dumpText) !== shownHex) {
        shownHex = hex || dumpText;
        dump.replaceChildren(...(hex ? dumpLines(hex) : [dumpText]));
      }
    }

    return { el, update };
  }

  /* ---------- Restore dialog ---------- */

  let restoring = null; // { backup, now: the effect the keyboard was on, busy, error }

  function openRestore(backup) {
    restoring = { backup, now: app.reading && app.reading.effectId, busy: false, error: null };
    showRestore();
    setRestoreBusy(false);
    $('restore-dialog').showModal();
    tellHolding();
  }

  // The words of the dialog. Which buttons can be pressed is up to setRestoreBusy.
  function showRestore() {
    setWords($('restore-confirm'), restoring && restoring.busy ? t('writing') : t('backups.restore'));
    if (!restoring) return;
    const { backup, now, error } = restoring;
    const values = { when: formatDate(backup.createdAt), effect: effectLabel(backup.effectId) };
    setText($('restore-text'), now === null ? t('restore.text', values) : t('restore.textNow', { ...values, now: effectLabel(now) }));
    setMessage($('restore-error'), error && t('restore.failed', { reason: error }));
  }

  function setRestoreBusy(busy) {
    restoring.busy = busy;
    setProp($('restore-confirm'), 'disabled', busy);
    setProp($('restore-cancel'), 'disabled', busy);
    showRestore();
  }

  // A write of the page's own that is under way is no reason to refuse: the app takes one after the other.
  async function confirmRestore() {
    if (!isFree()) {
      restoring.error = droppedText();
      showRestore();
      return;
    }
    const { epoch } = app;
    const { backup } = restoring;
    restoring.error = null;
    setRestoreBusy(true);
    app.writes += 1;
    try {
      const reading = await call('restoreBackup', { id: backup.id });
      app.writes += 1;
      if (epoch === app.epoch) {
        acceptReading(reading);
        app.setup.backup = null; // the newer news
        app.restored = t('backups.restored', { when: formatDate(backup.createdAt) });
      }
      setRestoreBusy(false);
      $('restore-dialog').close();
    } catch (error) {
      app.writes += 1;
      if (mayHaveLostCable(error)) app.interrupted = true;
      restoring.error = error.message;
      setRestoreBusy(false);
      refresh();
    }
    loadBackups();
  }

  /* ---------- Dialog: all colours back ---------- */

  const returning = { busy: false, error: null };

  function openColours() {
    returning.error = null;
    setColoursBusy(false);
    $('colours-dialog').showModal();
    tellHolding();
  }

  function showColours() {
    setMessage($('colours-error'), returning.error && t('colours.failed', { reason: returning.error }));
    setWords($('colours-confirm'), returning.busy ? t('writing') : t('colours.dialog.confirm'));
  }

  function setColoursBusy(busy) {
    returning.busy = busy;
    setProp($('colours-confirm'), 'disabled', busy);
    setProp($('colours-cancel'), 'disabled', busy);
    showColours();
  }

  async function confirmColours() {
    if (isRefused()) {
      returning.error = droppedText();
      showColours();
      return;
    }
    returning.error = null;
    app.coloursRestored = null;
    setColoursBusy(true);
    const error = await writeColours(() => call('restorePalette'));
    app.colours = null; // told here, not beside the swatches
    returning.error = error && error.message;
    setColoursBusy(false);
    if (!error) {
      app.coloursRestored = t('colours.restored');
      $('colours-dialog').close();
    }
    render();
    loadBackups();
  }

  function bindColoursDialog() {
    $('colours-confirm').addEventListener('click', confirmColours);
    $('colours-cancel').addEventListener('click', () => $('colours-dialog').close());
    $('colours-dialog').addEventListener('cancel', (e) => {
      if ($('colours-confirm').disabled) e.preventDefault();
    });
  }

  function bindRestoreDialog() {
    $('restore-confirm').addEventListener('click', confirmRestore);
    $('restore-cancel').addEventListener('click', () => $('restore-dialog').close());
    $('restore-dialog').addEventListener('cancel', (e) => {
      if (restoring && restoring.busy) e.preventDefault();
    });
  }

  /* ---------- Setup guide ----------
     Takes the place of the tabs while it is open. What the steps are and which state each is in is
     in setup.js; here is what each state shows. Nothing in it writes to the keyboard. */

  const STEPS = {
    welcome: { name: t('setup.step.welcome'), icon: 'hand' },
    connect: { name: t('setup.step.connect'), icon: 'cable' },
    calibrate: { name: t('setup.step.calibrate'), icon: 'crosshair' },
    backup: { name: t('setup.step.backup'), icon: 'save' },
    bluetooth: { name: t('connection.bluetooth'), icon: 'bluetooth' },
    ready: { name: t('setup.step.ready'), icon: 'circle-check' },
  };

  function setupFacts() {
    const { status, setup, wireless } = app;
    const hasFailed = Boolean(app.statusError);
    return {
      hasStatus: Boolean(status),
      hasFailed,
      isWired: !hasFailed && isWired(),
      isUsable: !hasFailed && isUsable(),
      isReceiverIn: Boolean(status && status.dongle),
      model: status && status.model,
      isOnBluetooth: !hasFailed && isBluetooth(),
      access: isBluetooth() ? wireless.access : null,
      hasAccess: setup.hasAccess,
      wasConnected: setup.wasConnected,
      isMeasuring: Boolean(app.wizard),
      isCalibrated: Boolean(status && status.calibration),
      backups: status ? status.backups : 0,
      backup: setup.backup && setup.backup.state,
    };
  }

  async function saveSetup(step, isComplete) {
    app.setupError = null;
    try {
      await call('saveSetup', { step, isComplete });
    } catch (error) {
      app.setupError = t('setup.notSaved', { reason: error.message });
      render();
    }
  }

  function goTo(step) {
    if (app.setup.step !== step) app.wizard = null; // calibration that was left halfway has saved nothing
    app.setup.step = step;
    app.wirelessError = null;
    app.languageError = null;
    if (app.setup.backup && app.setup.backup.state === 'failed') app.setup.backup = null;
    saveSetup(step, app.setup.isComplete);
    render();
    setupView.page.scrollTop = 0;
    setupView.title.focus({ preventScroll: true });
  }

  // From the menu, or from a button on the page. Not over a dialog that is writing.
  function openSetup() {
    if (isSetupOpen()) return;
    if ((restoring && restoring.busy) || returning.busy) return;
    for (const id of ['restore-dialog', 'colours-dialog']) if ($(id).open) $(id).close();
    dropViews();
    app.wizard = null;
    goTo((!app.setup.isComplete && app.setup.last) || SETUP.STEPS[0]);
  }

  // isFinished: gone through to the end. Putting it off is not recorded as that, so that the guide
  // is there again at the next launch, at the same step.
  function closeSetup(isFinished) {
    const { step } = app.setup;
    app.setup.isComplete = app.setup.isComplete || isFinished;
    app.setup.last = step;
    app.setup.step = null;
    app.wizard = null;
    saveSetup(app.setup.isComplete ? null : step, app.setup.isComplete);
    startWizardIfNeeded();
    render(); // the tabs are there again, so that one of them can take the focus
    selectTab(isFinished ? 'light' : app.tab, true);
  }

  // Reads the keyboard and saves a file on the Mac. For the guide and the backups section.
  async function backUpNow() {
    if (!isUsable() || isWriting() || (app.setup.backup && app.setup.backup.state === 'saving')) return;
    app.setup.backup = { state: 'saving' };
    render();
    try {
      app.setup.backup = { state: 'saved', saved: await call('backUpNow') };
    } catch (error) {
      app.setup.backup = { state: 'failed', error: error.message };
    }
    if (!isSetupOpen()) await loadBackups();
    await refresh();
  }

  // The words beside a drawing say the same, so it is not read out.
  function drawing(name, className) {
    const { box, shapes } = SETUP.DRAWINGS[name];
    return draw(['svg', { viewBox: box, class: `drawing ${className}`, 'aria-hidden': 'true' }, null, shapes]);
  }

  const para = (text, className) => h('p', { class: className }, text);
  const problem = (text) => h('p', { class: 'error' }, icon('triangle-alert'), words(text));
  const pointList = (points) => h('ul', { class: 'points' }, points.map(([sign, title, text]) => h('li', {}, sign, h('div', {}, title && h('h3', {}, title), h('p', {}, text)))));
  // What to do by hand, in order; each with its drawing, if there is one.
  const handList = (items) => h('ol', { class: 'hands' }, items.map(([text, picture, extra]) => h('li', {}, picture && drawing(picture, 'scene'), h('p', {}, text), extra)));

  const nextStep = (step) => SETUP.STEPS[SETUP.STEPS.indexOf(step) + 1];
  const goOn = (label) => button('setup-next', [label || t('setup.next'), icon('arrow-right')], () => goTo(nextStep(app.setup.step)), { class: 'btn btn-main' });
  const skipTo = (step, label, extra) => button('setup-skip', label, () => goTo(step), extra);
  const waiting = (label) => button('setup-waiting', label, () => {}, { class: 'btn btn-main', disabled: true });

  const languageButton = (l, name) => button(`setup-lang-${l}`, name, () => switchLanguage(l), { class: 'btn', lang: l, 'aria-pressed': String(T.language() === l) });

  const measureButton = (label, isRemeasure, className) => button('setup-measure', [icon('crosshair'), label], () => {
    startWizard(isRemeasure);
    render();
  }, { class: className });

  const connectBody = () => [
    handList([[t('setup.connect.plug'), 'plugIn'], [t('setup.connect.switch'), 'switchToCable']]),
    para(t('setup.connect.hint'), 'muted'),
  ];
  const connectFoot = () => [skipTo('bluetooth', t('setup.connect.skip')), waiting(t('setup.next'))];

  // Someone who has not used the cable cannot say that they use nothing else.
  const skipBluetooth = (facts, extra) => skipTo('ready', SETUP.isDone('connect', facts) ? t('setup.bluetooth.onlyCable') : t('setup.bluetooth.skip'), extra);

  const toBluetoothBody = (isCableIn) => [
    handList([isCableIn && [t('setup.bluetooth.unplug'), 'unplug'], [t('setup.bluetooth.switch'), 'switchToBluetooth']].filter(Boolean)),
    para(t('setup.bluetooth.pair'), 'muted'),
  ];

  const backupBody = () => [para(t('setup.backup.automatic')), para(t('setup.backup.where'))];

  const summary = (facts) => {
    const lines = {
      connect: [t('setup.ready.connect'), t('setup.ready.connectLater')],
      calibrate: [t('setup.ready.calibrate'), t('setup.ready.calibrateLater')],
      backup: [t('setup.ready.backup'), t('setup.ready.backupLater')],
      bluetooth: [t('setup.ready.bluetooth'), t('setup.ready.bluetoothLater')],
    };
    return h('ul', { class: 'summary' }, SETUP.TASKS.map((step) => {
      const isDone = SETUP.isDone(step, facts);
      return h('li', { id: `setup-sum-${step}`, class: isDone ? 'is-done' : 'is-skipped' }, isDone ? icon('check') : icon('minus'), h('p', {}, lines[step][isDone ? 0 : 1]));
    }));
  };

  const tour = () => h('section', { class: 'tour' }, h('h3', {}, t('setup.ready.tabs')), h('dl', {}, [
    [icon('lightbulb'), t('tab.light'), t('setup.ready.light')],
    [icon('keyboard'), t('tab.keyboard'), t('setup.ready.keyboard')],
    [icon('command'), t('tab.shortcuts'), t('setup.ready.shortcuts')],
  ].map(([sign, name, text]) => h('div', {}, h('dt', {}, sign, name), h('dd', {}, text)))));

  const SETUP_TITLES = {
    welcome: [t('setup.welcome.title'), t('setup.welcome.lead')],
    connect: [t('setup.connect.title'), t('setup.connect.lead')],
    calibrate: [t('wizard.title'), t('wizard.intro')],
    backup: [t('setup.backup.title'), t('setup.backup.lead')],
    bluetooth: [t('setup.bluetooth.title'), t('setup.bluetooth.lead')],
    ready: [t('setup.ready.title')],
  };

  /* Per step and state: { status: [tone, text], body, foot, view }.
     tone: 'wait', 'ok', 'todo' or 'warn'. foot: at the right end, the main action last.
     view: something that keeps itself up to date, such as the calibration, which also has a status of its own. */
  const lookingStep = () => ({ status: ['wait', t('notice.looking')], foot: [waiting(t('setup.next'))] });
  const TONES = { wait: { icon: 'loader-circle' }, ok: { icon: 'circle-check' }, todo: { icon: 'circle-arrow-right' }, warn: { icon: 'triangle-alert' } };
  const SCREENS = {
    welcome: {
      intro: () => ({
        body: [
          h('div', { class: 'choose-language', role: 'group', 'aria-label': t('language.label') }, languageButton('vi', t('language.vi')), languageButton('en', t('language.en'))),
          pointList([
            [icon('cable', { size: 20 }), t('setup.welcome.cable'), t('setup.welcome.cableText')],
            [icon('bluetooth', { size: 20 }), t('setup.welcome.bluetooth'), t('setup.welcome.bluetoothText')],
            [icon('save', { size: 20 }), t('setup.welcome.backup'), t('setup.welcome.backupText')],
            [icon('info', { size: 20 }), t('setup.welcome.independent'), t('setup.welcome.independentText')],
          ]),
        ],
        foot: [goOn(t('setup.welcome.start'))],
      }),
    },
    connect: {
      looking: () => ({ status: ['wait', t('notice.looking')], body: connectBody(), foot: connectFoot() }),
      failed: () => ({
        status: ['warn', t('notice.statusFailed')],
        body: [problem(app.statusError)],
        foot: [skipTo('bluetooth', t('setup.connect.skip')), button('setup-retry', [icon('refresh-cw'), t('retry')], () => refresh(), { class: 'btn btn-main' })],
      }),
      missing: () => ({ status: ['wait', t('setup.connect.missing')], body: connectBody(), foot: connectFoot() }),
      receiver: () => ({ status: ['wait', t('setup.connect.receiver')], body: connectBody(), foot: connectFoot() }),
      bluetooth: () => ({ status: ['wait', t('setup.connect.bluetooth')], body: connectBody(), foot: connectFoot() }),
      unknown: () => ({ status: ['warn', t('model.unknown')], body: [para(t('model.noId')), para(t('setup.connect.replug'))], foot: connectFoot() }),
      other: (facts) => ({
        status: ['warn', t('model.other')],
        body: [para(t('model.otherId', { model: facts.model })), para(t('model.onlyThis')), para(t('setup.connect.swap'))],
        foot: connectFoot(),
      }),
      found: () => ({ status: ['ok', t('setup.connect.found')], body: [para(t('setup.connect.keep'))], foot: [goOn()] }),
    },
    calibrate: {
      looking: lookingStep,
      cable: () => ({ status: ['wait', t('setup.calibrate.needCable')], foot: [skipTo('backup', t('setup.calibrate.skip')), waiting(t('setup.calibrate.start'))] }),
      intro: () => ({
        status: ['todo', t('setup.calibrate.ready')],
        body: [h('ul', { class: 'plain' }, [t('setup.calibrate.time'), t('setup.calibrate.reads'), t('setup.calibrate.changes')].map((text) => h('li', {}, text)))],
        foot: [skipTo('backup', t('setup.calibrate.skip')), measureButton(t('setup.calibrate.start'), false, 'btn btn-main')],
      }),
      running: () => ({
        isLeadHidden: true,
        view: wizardView(app.wizard, true),
        foot: [app.wizard.isRemeasure
          ? button('setup-keep', [icon('x'), t('wizard.keepOld')], () => { app.wizard = null; render(); setupView.title.focus({ preventScroll: true }); })
          : skipTo('backup', t('setup.calibrate.skip'))],
      }),
      done: (facts) => {
        const { brightnessMax, measuredAt } = app.status.calibration;
        return {
          status: ['ok', t('setup.calibrate.done', { when: formatDate(measuredAt) })],
          body: [para(t('wizard.foundMax', { level: brightnessMax })), para(t('setup.calibrate.doneText')), facts.isUsable && measureButton(t('calibration.again'), true, 'link-btn')],
          foot: [goOn()],
        };
      },
    },
    backup: {
      looking: lookingStep,
      cable: () => ({ status: ['wait', t('setup.backup.needCable')], body: backupBody(), foot: [skipTo('bluetooth', t('setup.backup.skip')), waiting(t('setup.backup.now'))] }),
      none: () => ({
        status: ['todo', t('backups.none')],
        body: backupBody(),
        foot: [skipTo('bluetooth', t('setup.backup.skip')), button('setup-backup', [icon('save'), t('setup.backup.now')], backUpNow, { class: 'btn btn-main' })],
      }),
      saving: () => ({ status: ['wait', t('setup.backup.saving')], body: backupBody(), foot: [waiting(t('setup.backup.now'))] }),
      failed: () => ({
        status: ['warn', t('setup.backup.failed')],
        body: [problem(app.setup.backup.error), ...backupBody()],
        foot: [skipTo('bluetooth', t('setup.backup.skip')), button('setup-backup', [icon('refresh-cw'), t('retry')], backUpNow, { class: 'btn btn-main' })],
      }),
      saved: () => ({ status: ['ok', t('setup.backup.saved', { when: formatDate(app.setup.backup.saved.createdAt) })], body: backupBody(), foot: [goOn()] }),
      existing: (facts) => ({ status: ['ok', t('setup.backup.existing', { count: facts.backups })], body: backupBody(), foot: [goOn()] }),
    },
    bluetooth: {
      looking: lookingStep,
      cable: (facts) => ({ status: ['todo', t('setup.bluetooth.cable')], body: toBluetoothBody(true), foot: [skipBluetooth(facts, { class: 'btn btn-main' })] }),
      waiting: (facts) => ({ status: ['wait', t('setup.bluetooth.waiting')], body: toBluetoothBody(false), foot: [skipBluetooth(facts)] }),
      ask: (facts) => ({
        status: ['todo', t('setup.bluetooth.ask')],
        body: [para(t('wireless.access.why')), para(t('wireless.access.privacy')), para(t('setup.bluetooth.askNext'))],
        foot: [skipBluetooth(facts), button('setup-ask', [icon('shield-check'), t('wireless.access.ask')], requestAccess, { class: 'btn btn-main' })],
      }),
      denied: (facts) => ({
        isLeadHidden: true,
        status: ['warn', t('setup.bluetooth.denied')],
        body: [
          handList([
            [t('setup.bluetooth.path')],
            [t('setup.bluetooth.turnOn'), null, drawing('allow', 'row')],
            [t('setup.bluetooth.restart'), null, button('setup-reopen', [icon('refresh-cw'), t('setup.bluetooth.reopen')], reopenApp)],
          ]),
          para(t('setup.bluetooth.reopenSelf'), 'muted'),
          para(t('wireless.access.updated'), 'muted'),
        ],
        foot: [skipBluetooth(facts), button('setup-settings', [icon('settings'), t('wireless.access.settings')], openAccessSettings, { class: 'btn btn-main' })],
      }),
      granted: () => ({ status: ['ok', t('setup.bluetooth.granted')], body: [para(t('setup.bluetooth.grantedText'))], foot: [goOn()] }),
    },
    ready: {
      looking: lookingStep,
      partial: (facts) => ({ status: ['ok', t('setup.ready.partial')], ...readyRest(facts) }),
      complete: (facts) => ({ status: ['ok', t('setup.ready.complete')], ...readyRest(facts) }),
    },
  };

  const readyRest = (facts) => ({
    body: [summary(facts), tour(), para(t('setup.ready.again'), 'muted')],
    foot: [button('setup-finish', [icon('check'), t('setup.ready.finish')], () => closeSetup(true), { class: 'btn btn-main' })],
  });

  let setupView = null; // { step, key, screen, items, … }: what is built now

  function buildSetup() {
    const items = SETUP.STEPS.map((step) => {
      const mark = h('span', { class: 'setup-mark' });
      const word = h('span', { class: 'setup-word' });
      const link = button(`setup-go-${step}`, [icon(STEPS[step].icon), h('span', { class: 'setup-step-name' }, STEPS[step].name)], () => goTo(step), { class: 'setup-go' });
      link.append(word);
      return { step, mark, word, link, el: h('li', {}, mark, link) };
    });
    const later = button('setup-later', [icon('clock'), words('')], () => closeSetup(false), { class: 'link-btn' });
    const [title, lead, status, body, note, foot] = [
      h('h2', { id: 'setup-title', tabindex: '-1' }), h('p', { class: 'setup-lead', id: 'setup-lead' }),
      h('p', { class: 'setup-status', id: 'setup-status', role: 'status' }), h('div', { class: 'setup-body', id: 'setup-body' }),
      h('p', { class: 'error', id: 'setup-note', role: 'alert', hidden: true }), h('div', { class: 'actions' }),
    ];
    const back = button('setup-back', [icon('arrow-left'), t('setup.back')], () => goTo(SETUP.STEPS[SETUP.STEPS.indexOf(app.setup.step) - 1]));
    const page = h('div', { class: 'setup-page' }, h('div', { class: 'setup-sheet' }, title, lead, status, body));
    $('setup').replaceChildren(
      h('nav', { class: 'setup-rail', 'aria-labelledby': 'setup-name' }, h('p', { class: 'setup-name', id: 'setup-name' }, t('setup.name')), h('ol', { id: 'setup-steps' }, items.map((i) => i.el)), later),
      page,
      h('div', { class: 'setup-foot' }, note, h('div', { class: 'setup-buttons' }, back, foot)),
    );
    return { step: null, key: null, screen: null, items, later, page, title, lead, status, body, note, foot, back };
  }

  function renderSetup() {
    const { step, isComplete, backup } = app.setup;
    const isOpen = isSetupOpen();
    setProp($('setup'), 'hidden', !isOpen);
    setProp($('panels'), 'hidden', isOpen);
    setProp($('tabs'), 'hidden', isOpen);
    setProp($('languages'), 'hidden', step === SETUP.STEPS[0]); // two large buttons there instead
    if (!isOpen) return;
    setupView = setupView || buildSetup();
    const v = setupView;
    const facts = setupFacts();
    const state = SETUP.stateOf(step, facts);

    for (const { step: s, mark, word, link, el } of v.items) {
      const progress = SETUP.progressOf(s, step, facts);
      if (el.className !== `setup-step is-${progress}`) {
        setProp(el, 'className', `setup-step is-${progress}`);
        mark.replaceChildren(...(progress === 'done' ? [icon('check')] : progress === 'skipped' ? [icon('minus')] : []));
      }
      const isOptional = s === 'bluetooth' && progress === 'next';
      setText(word, progress === 'done' ? t('setup.isDone') : progress === 'skipped' ? t('setup.isSkipped') : isOptional ? t('setup.isOptional') : '');
      if (s === step) setAttr(link, 'aria-current', 'step');
      else link.removeAttribute('aria-current');
    }
    setIcon(v.later, isComplete ? icon('x') : icon('clock'));
    setWords(v.later, isComplete ? t('setup.close') : t('setup.later'));
    setProp(v.back, 'hidden', step === SETUP.STEPS[0]);

    // Built anew only when what is on it changes, so that a poll moves nothing and keeps the focus.
    const summaryKey = step === 'ready' ? SETUP.TASKS.map((s) => SETUP.isDone(s, facts)).join() : '';
    const words = [app.statusError, backup && backup.error].map((text) => (text ? say(text) : ''));
    const key = [step, state, facts.isUsable, facts.model, facts.backups, app.wizard && app.wizard.id, SETUP.isDone('connect', facts), summaryKey, ...words].join('|');
    if (key !== v.key) {
      const isHeld = v.step === step && document.activeElement && [v.body, v.foot].some((part) => part.contains(document.activeElement));
      const [title, lead] = SETUP_TITLES[step];
      const screen = SCREENS[step][state](facts);
      setAttr($('setup'), 'data-step', step);
      setAttr($('setup'), 'data-state', state);
      setText(v.title, title);
      setMessage(v.lead, screen.isLeadHidden ? '' : lead);
      const [tone, text] = screen.status || [null, ''];
      setProp(v.status, 'className', `setup-status is-${tone}`);
      setSigned(v.status, tone && icon(TONES[tone].icon), text);
      v.body.replaceChildren(...(screen.view ? [screen.view.el] : screen.body || []).filter(Boolean));
      v.foot.replaceChildren(...screen.foot);
      Object.assign(v, { step, key, screen });
      // The button that was pressed is gone.
      if (isHeld && !(document.activeElement && v.body.contains(document.activeElement))) v.title.focus({ preventScroll: true });
    }
    if (v.screen.view) v.screen.view.update();
    setMessage(v.note, (step === 'bluetooth' && app.wirelessError) || (step !== 'connect' && app.statusError) || app.busyNote || app.languageError || app.setupError);
  }

  /* ---------- Full-panel states ---------- */

  const isStatic = { update() {} };

  // sign: the icon in front of the title.
  function notice(title, lines, extra, sign = icon('triangle-alert', { size: 20 })) {
    return { el: h('div', { class: 'notice' }, h('h2', {}, sign, title), lines.filter(Boolean).map((text) => h('p', {}, text)), extra), ...isStatic };
  }

  const looking = (title) => notice(title, [], null, icon('loader-circle', { size: 20 }));

  const openSetupButton = (id) => button(id, [icon('book-open'), t('setup.open')], () => openSetup(), { class: 'link-btn' });
  const retryButton = () => button('retry', [icon('refresh-cw'), t('retry')], () => refresh());

  function unpluggedView(dongle, interrupted) {
    return {
      el: h(
        'div',
        { class: 'unplugged' },
        h('div', { class: 'stage' }, drawBoard('unplugged-board')),
        h(
          'div',
          { class: 'notice' },
          h('h2', {}, icon('unplug', { size: 20 }), t('unplugged.title')),
          h('p', {}, t('unplugged.text')),
          dongle && h('p', {}, t('unplugged.receiver')),
          interrupted && problem(t('state.interrupted')),
          openSetupButton('open-setup'),
        ),
      ),
      ...isStatic,
    };
  }

  function wrongModelView(model) {
    return notice(
      model ? t('model.other') : t('model.unknown'),
      [
        model ? t('model.otherId', { model }) : t('model.noId'),
        t('model.onlyThis'),
      ],
    );
  }

  /* ---------- Rendering ----------
     Each part of a tab holds one view at a time. A view is rebuilt only when its key changes; otherwise
     it is updated in place, so focus survives the 2 s poll. A new language rebuilds them all. */

  // Null: the part is not there. The first of a tab always is.
  function choosePart(part) {
    if (part === 'app') return app.own && ['app', appView]; // whatever the keyboard is doing
    if (!['wireless', 'backups'].includes(part)) return chooseView(part);
    if (app.statusError || !app.status) return null;
    if (part === 'wireless') return app.lab && ['wireless', wirelessSection];
    // What was saved can be read without the keyboard. Only with another one on the cable it cannot.
    return isUsable() || !isWired() ? ['backups', backupsView] : null;
  }

  function chooseView(tab) {
    const { status } = app;
    if (app.statusError) return [`status-error:${say(app.statusError)}`, () => notice(t('notice.statusFailed'), [app.statusError], retryButton())];
    if (!status) return ['loading', () => looking(t('notice.looking'))];
    if (tab === 'lab') return app.lab ? ['lab', labView] : ['loading', () => looking(t('notice.looking'))];
    if (isWireless()) return chooseWirelessView(tab);
    if (status.connection !== 'wired') return [`unplugged:${status.dongle}:${app.interrupted}`, () => unpluggedView(status.dongle, app.interrupted)];
    if (!isUsable()) return [`model:${status.model}`, () => wrongModelView(status.model)];
    if (tab === 'keyboard') {
      if (app.reading && app.reading.settings) return ['keyboard', keyboardView];
      if (app.readError) return [`read-error:${say(app.readError)}`, () => notice(t('notice.settingsFailed'), [app.readError], retryButton())];
      return ['reading', () => looking(t('notice.readingSettings'))];
    }
    if (app.wizard) return [`wizard:${app.wizard.id}`, () => wizardView(app.wizard)];
    if (app.queue) return [`light:${calibrationKey(status.calibration)}`, () => lightView(status.calibration)];
    if (app.readError) return [`read-error:${say(app.readError)}`, () => notice(t('notice.lightingFailed'), [app.readError], retryButton())];
    return ['reading', () => looking(t('notice.readingLighting'))];
  }

  const mounted = {};

  function dropView(part) {
    $(PLACES[part]).replaceChildren();
    delete mounted[part];
  }

  function dropViews() {
    for (const part of Object.keys(mounted)) dropView(part);
    setupView = null;
  }

  function render() {
    drawPage();
    lookAgain();
    tellHolding();
  }

  function drawPage() {
    renderVersion();
    renderConnection();
    renderBattery();
    renderOsMode();
    renderWireless();
    renderSetup();
    const note = app.isChoiceDropped ? t('writing.dropped') : app.isWrittenElsewhere ? t('writing.menu') : app.busyNote || app.languageError || app.setupError;
    setMessage($('busy-note'), isSetupOpen() ? '' : note, icon(LEVELS.attention.icon));
    if (isSetupOpen()) return;
    if (app.tab === 'keyboard') loadOpenedBackups();
    renderLabTab();
    for (const part of PARTS[app.tab]) renderPart(part);
  }

  function renderPart(part) {
    const chosen = choosePart(part);
    if (part === 'backups') {
      setAttr($('backups-toggle'), 'aria-expanded', String(areBackupsOpen()));
      setProp($('backups-view'), 'hidden', !areBackupsOpen());
    }
    if (part !== app.tab) setProp($(`${part}-section`), 'hidden', !chosen);
    if (!chosen) {
      if (mounted[part]) dropView(part);
      return;
    }
    const [key, build] = chosen;
    if (!mounted[part] || mounted[part].key !== key) {
      const view = build();
      $(PLACES[part]).replaceChildren(view.el);
      mounted[part] = { key, view };
    }
    mounted[part].view.update();
  }

  // The tab, and the one link that shows or hides it, at the very end of the keyboard tab.
  function renderLabTab() {
    setProp($('tab-lab'), 'hidden', !labShown());
    const link = $('lab-toggle');
    setProp(link, 'hidden', !app.lab);
    setProp(link, 'disabled', isWriting() || Boolean(app.lab) && app.lab.isBusy);
    if (app.lab) setWords(link, labShown() ? t('lab.hide') : t('lab.show'));
    setMessage($('lab-toggle-error'), app.labTabError);
  }

  // The version of the running driver, whatever the keyboard is doing. Unknown until it answers.
  function renderVersion() {
    setText($('app-version'), app.status ? t('version', { version: app.status.version }) : '');
  }

  function renderConnection() {
    const pill = $('connection');
    const wireless = () => (isBluetooth() ? t('connection.bluetooth') : isSilent() ? t('connection.receiverSilent') : t('connection.receiver'));
    pill.classList.toggle('is-wired', isWired() || (isWireless() && !isSilent()));
    const sign = () => (isBluetooth() ? icon('bluetooth') : icon('radio'));
    setSigned(
      pill,
      !app.status ? savingSign() : isWired() ? icon('cable') : isWireless() ? sign() : icon('unplug'),
      !app.status ? t('connection.looking') : isWired() ? t('connection.wired') : isWireless() ? wireless() : t('connection.none'),
    );
  }

  // The strip below says from when; with that here as well, the smallest window has no room.
  const markOld = (part, text) => (part.isOld ? t('pill.old', { text }) : text);

  // Only without the cable: how to ask for it over the cable is not known.
  function renderBattery() {
    const battery = isWireless() && !app.statusError ? app.wireless.battery : null;
    setSigned($('battery'), battery && icon(batteryLevel(battery).icon), battery ? markOld(battery, batteryText(battery)) : '');
  }

  // Shown only when the latest status brought it. Unlike the rest of the page, it does not stay
  // while the keyboard is busy: the user may change the mode meanwhile, or pull the cable.
  function renderOsMode() {
    const wireless = isWireless() && app.wireless.config; // may be old, and is marked then
    const mode = app.statusError || app.busyNote || isSetupOpen() ? null : wireless ? wireless.osMode : isUsable() ? app.status.osMode : null;
    const isRead = Number.isInteger(mode);
    const isMac = mode === FX.MAC_MODE;
    const known = FX.OS_MODES.find((m) => m.id === mode);
    const name = () => (known ? known.name : wireless ? unknownNumber(mode) : t('osMode.number', { value: mode }));
    const label = () => (known ? t('osMode.pill', { name: name() }) : wireless ? t('osMode.pillUnknown', { value: mode }) : t('osMode.pillNumber', { value: mode }));
    const pill = $('os-mode');
    pill.classList.toggle('is-mac', isMac);
    pill.classList.toggle('is-not-mac', isRead && !isMac);
    setSigned(pill, known ? icon(known.icon) : icon('circle-question-mark'), !isRead ? '' : wireless ? markOld(wireless, label()) : label());
    setText($('os-mode-hint'), isRead && !isMac && !(wireless && wireless.isOld) ? t('osMode.toMac') : '');
    // In the restore dialog. Set here so that it stays right if the mode changes while that is open.
    setText($('restore-os-mode'), isRead ? t('restore.osModeNow', { name: name() }) : t('restore.osMode'));
  }

  /* ---------- Tabs ---------- */

  function selectTab(tab, moveFocus) {
    if (tab !== app.tab) app.areBackupsOpen = null;
    app.areBackupsLoaded = false;
    app.tab = tab;
    app.languageError = null; // it has been read
    app.isChoiceDropped = false;
    app.receiver.saved = false;
    for (const t of TABS) {
      const isCurrent = t === tab;
      setAttr($(`tab-${t}`), 'aria-selected', String(isCurrent));
      setAttr($(`tab-${t}`), 'tabindex', isCurrent ? 0 : -1);
      setProp($(`panel-${t}`), 'hidden', !isCurrent);
    }
    if (moveFocus) $(`tab-${tab}`).focus();
    if (tab === 'shortcuts') openShortcuts();
    if (tab === 'keyboard' && !(app.setting && app.setting.busy)) app.setting = null;
    render();
    if (tab === 'lab' || tab === 'keyboard') refresh(); // what the parts show is only asked for there
    else refreshReading();
    refreshOwn();
  }

  function bindTabs() {
    for (const t of TABS) $(`tab-${t}`).addEventListener('click', () => selectTab(t, false));
    $('tabs').addEventListener('keydown', (e) => {
      const step = { ArrowRight: 1, ArrowLeft: -1 }[e.key];
      if (!step) return;
      e.preventDefault();
      const tabs = TABS.filter((t) => !$(`tab-${t}`).hidden);
      selectTab(tabs[(tabs.indexOf(app.tab) + step + tabs.length) % tabs.length], true);
    });
  }

  let shortcuts = null; // null until the tab is opened, then 'opening', then 'missing' or the frame

  async function openShortcuts() {
    if (shortcuts) return;
    shortcuts = 'opening';
    showShortcuts();
    // Only the mock runs without the bundled page; an iframe cannot report a missing file itself.
    if (bridge.mock && !(await shortcutsExist())) {
      shortcuts = 'missing';
    } else {
      shortcuts = h('iframe', { class: 'shortcuts', id: 'shortcuts-frame', src: `${SHORTCUTS_URL}?lang=${T.language()}` });
      shortcuts.addEventListener('load', tellShortcuts); // the language may have changed while it was loading
      $('panel-shortcuts').replaceChildren(shortcuts);
    }
    showShortcuts();
  }

  // In the current language. The frame stays the same one, so what the user selected there does too.
  function showShortcuts() {
    if (!shortcuts) return;
    if (shortcuts === 'opening') $('panel-shortcuts').replaceChildren(looking(t('shortcuts.opening')).el);
    else if (shortcuts === 'missing') $('panel-shortcuts').replaceChildren(notice(t('shortcuts.missing.title'), [t('shortcuts.missing.text')]).el);
    else tellShortcuts();
  }

  function tellShortcuts() {
    setAttr(shortcuts, 'title', say(t('shortcuts.frame')));
    const page = shortcuts.contentWindow && shortcuts.contentWindow.HI75Shortcuts; // not there while it loads
    if (page) page.setLanguage(T.language());
  }

  // A stylesheet link reports load and error even from file://; media="not all" keeps it unapplied.
  function shortcutsExist() {
    return new Promise((resolve) => {
      const probe = h('link', { rel: 'stylesheet', media: 'not all', href: new URL('style.css', new URL(SHORTCUTS_URL, document.baseURI)).href });
      const finish = (found) => () => { probe.remove(); resolve(found); };
      probe.addEventListener('load', finish(true));
      probe.addEventListener('error', finish(false));
      document.head.append(probe);
    });
  }

  /* ---------- Language ----------
     The first one is in the address of the page. */

  function showLanguage(language) {
    T.setLanguage(language);
    setAttr(document.documentElement, 'lang', language);
    T.fillStatic(document, T);
    for (const l of T.LANGUAGES) setAttr($(`lang-${l}`), 'aria-pressed', String(l === language));
  }

  // The page changes at once. The native side then changes the menus and remembers the choice.
  async function switchLanguage(language) {
    if (language === T.language()) return;
    const held = document.activeElement && document.activeElement.id;
    showLanguage(language);
    dropViews(); // render() builds the open tab anew; the others are built when they are opened
    showRestore();
    showColours();
    showLab();
    showBluetoothDialog();
    showAirDialog();
    showRunDialog();
    showShortcuts();
    app.languageError = null;
    render();
    const again = held && $(held);
    if (again && again !== document.activeElement) again.focus({ preventScroll: true });
    try {
      await call('setLanguage', { language });
    } catch (error) {
      app.languageError = t('language.notSaved', { reason: error.message });
      render();
    }
  }

  /* ---------- Start ---------- */

  if (bridge.mock) {
    setProp($('mock-bar'), 'hidden', false);
    bridge.mock.mountPanel($('mock-bar'));
  }
  fillIcons(document);
  showLanguage(T.languageOf(window.location, window.navigator.language));
  showRestore();
  for (const l of T.LANGUAGES) $(`lang-${l}`).addEventListener('click', () => switchLanguage(l));
  showColours();
  bindTabs();
  bindRestoreDialog();
  bindColoursDialog();
  bindLabDialog();
  bindBluetoothDialogs();
  for (const id of HOLDING_DIALOGS) $(id).addEventListener('close', tellHolding);
  $('wireless-refresh').addEventListener('click', rereadWireless);
  $('wireless-allow').addEventListener('click', () => { const ask = isWireless() && askToAllow(app.wireless); if (ask) ask.open(); });
  $('wireless-backups').addEventListener('click', openBackups);
  $('backups-toggle').addEventListener('click', toggleBackups);
  $('lab-toggle').addEventListener('click', () => { if (app.lab && !isWriting()) showLabTab(!labShown()); });
  document.addEventListener('visibilitychange', () => { if (!document.hidden && !isWriting()) refresh(); });
  document.addEventListener('visibilitychange', () => { if (document.hidden) for (const end of [...naps]) end(false); else lookAgain(); });
  render();
  tickForever();
})();
