/*
 * window.HI75Bridge.call(method, params) -> Promise. Rejects with { code, message }.
 * Messages, and the reasons of backups, are texts: { vi, en }; see i18n.js.
 * Inside the Mac app it talks to native code; in a plain browser it uses the mock keyboard below.
 * The mock and its panel can be deleted without touching app.js: bridge.mock is then null.
 */
(function () {
  'use strict';

  const inNode = typeof module !== 'undefined';
  const FX = inNode ? require('./effects.js') : window.HI75FX;
  const SETUP = inNode ? require('./setup.js') : window.HI75Setup;
  const T = inNode ? require('./strings.js') : window.HI75TEXT;
  const { t, join } = T;

  /* ---------- Real transport ---------- */

  const bridgeError = (code, message) => ({ code, message });

  // A native rejection carries '{"code":..,"message":{"vi":..,"en":..}}' in error.message.
  function parseRejection(error) {
    const raw = error && error.message !== undefined ? error.message : error;
    let value = raw;
    if (typeof raw === 'string') {
      try {
        value = JSON.parse(raw);
      } catch (e) {
        value = null;
      }
    }
    if (value && T.isText(value.message)) {
      return bridgeError(String(value.code || 'unknown'), value.message);
    }
    return bridgeError('unknown', typeof raw === 'string' && raw ? t('bridge.unknownDetail', { detail: raw }) : t('bridge.unknown'));
  }

  function parseReply(reply) {
    if (typeof reply !== 'string') return reply;
    try {
      return JSON.parse(reply);
    } catch (e) {
      throw bridgeError('bad_reply', t('bridge.badReply'));
    }
  }

  function createNativeBridge(handler) {
    return {
      mock: null,
      async call(method, params) {
        let reply;
        try {
          reply = await handler.postMessage({ method, params: params || {} });
        } catch (error) {
          throw parseRejection(error);
        }
        return parseReply(reply);
      },
    };
  }

  /* ---------- Mock keyboard ----------
   * Synchronous and DOM-free, so check.mjs can drive it. */

  const MOCK_LATENCY_MS = 150;
  const MOCK_BRIGHTNESS_MAX = 4;
  const SELF_TEST_OFFSET = 94; // the byte `hi75ctl selftest-write` changes and puts back

  // A real dump of the user's keyboard.
  const MOCK_CONFIG_HEX = [
    '00 03 03 02 00 00 04 04 07 00 08 20 03 00 00 00',
    '00 00 01 00 02 01 00 FF 02 00 00 03 01 00 03 01',
    '00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00',
    '00 00 00 00 00 00 00 00 82 FF 04 37 04 37 04 37',
    '04 37 04 37 04 37 04 37 00 37 04 37 04 37 04 37',
    '04 27 04 17 04 37 04 37 04 27 04 37 04 37 04 37',
    '04 37 07 47 07 47 07 44 07 44 07 44 07 44 07 44',
    '07 44 07 44 04 00 04 04 04 04 04 04 04 04 5A A5',
  ].join(' ').replace(/\s+/g, '').toLowerCase();

  // The palette: per effect number 21 bytes, seven colours of three; the driver's side is PaletteLayout.
  const PALETTE_ROWS = 23;
  const FACTORY_ROW = FX.COLORS.filter((c) => c.rgb).flatMap((c) => FX.hexToBytes(c.rgb));
  const colourAt = (effect, slot) => effect * FACTORY_ROW.length + slot * 3;

  const FIELD_NAMES = { effectId: t('mock.name.effect'), brightness: t('mock.name.brightness'), speed: t('mock.name.speed'), color: t('mock.name.colour') };

  // effectId: what the keyboard is on at the start; may be a number that is no effect.
  // osMode: likewise; the dump itself was taken in another mode.
  /* The app's side of Bluetooth and of the 2.4G receiver, as WirelessMonitor has it, apart from the
     driver's methods. Reads only; the writes over the receiver are in createMockLab. `bytes` gives
     the config the keyboard holds. A read that is due happens at the second look, so that the page
     can be seen waiting for it. */
  function createMockWireless(bytes, isCableOut, isReceiverIn, isWriteOn, lighting) {
    const PACKET = 14;
    const LOSSY = [0, 1, 4, 5, 8, 9]; // what arrives over Bluetooth on macOS
    const SLOT_BASE = 58;
    const world = { isOn: false, access: 'granted', isAsleep: false, packets: [0, 1, 5, 8], percent: 87, flags: 0x01, isPartial: false };
    const ALL = Array.from({ length: 10 }, (_, i) => i);
    const nothing = { isDue: false, lastRead: 'none', battery: null, config: null, attempts: null, readBlock: null, readAt: null };
    let state = { isSeen: false, link: null, ...nothing };
    let settingsOpened = 0;
    let accessAsked = 0;
    let lastWhole = null; // the newest whole read over the receiver: { bytes, readAt }; the app keeps it in a file

    const old = (part) => part && { ...part, isOld: true };

    function readNow() {
      const readAt = new Date().toISOString();
      const isReceiver = state.link === 'receiver';
      const packets = !isReceiver ? world.packets : world.isPartial ? LOSSY : ALL;
      state.isDue = false;
      if (isReceiver) {
        const attempts = world.isAsleep ? [[]] : world.isPartial ? [LOSSY, LOSSY, LOSSY] : [ALL];
        state = { ...state, attempts, readBlock: world.isAsleep || world.isPartial ? null : bytes().slice(), readAt };
        if (state.readBlock) lastWhole = { bytes: state.readBlock, readAt };
      }
      if (world.isAsleep) {
        state = { ...state, lastRead: 'no_answer', battery: old(state.battery), config: old(state.config) };
        return;
      }
      const held = bytes();
      const byte = (offset) => (packets.includes(Math.floor(offset / PACKET)) ? held[offset] : null);
      const effectId = byte(FX.EFFECT_OFFSET);
      const at = FX.slotOffset(SLOT_BASE, effectId);
      const hasSlot = effectId >= 1 && effectId <= FX.SLOT_COUNT && byte(at) !== null && byte(at + 1) !== null;
      const config = {
        effectId,
        gameFlag: byte(FX.CUSTOM_FLAG_OFFSET),
        osMode: byte(FX.OS_MODE_OFFSET),
        sleepTimer: byte(FX.SLEEP_OFFSET),
        knobMode: byte(FX.KNOB_OFFSET),
        debounce: byte(FX.DEBOUNCE_OFFSET),
        slot: hasSlot ? { brightness: held[at], speed: held[at + 1] >> 4, color: held[at + 1] & 0x0f } : null,
        readAt,
        isOld: false,
      };
      if (!isReceiver) lighting().compare(packets);
      const holdsSettings = packets.includes(0) || packets.includes(1);
      const isOnUSBPower = (world.flags & 0x10) !== 0;
      state = {
        ...state, lastRead: 'answered',
        battery: { percent: world.percent, isOnUSBPower, readAt, isOld: false },
        config: holdsSettings ? config : old(state.config),
      };
    }

    function snapshot() {
      const { isDue, attempts, readBlock, readAt, ...shown } = state;
      const isWritable = isWriteOn() && state.link === 'receiver' && Boolean(readBlock);
      return { ...shown, isWriteOn: isWriteOn(), isWritable, access: world.access, isReading: isDue && world.access === 'granted', bluetoothLighting: lighting().reply() };
    }

    function look() {
      const link = !isCableOut() ? null : world.isOn ? 'bluetooth' : isReceiverIn() ? 'receiver' : null;
      const isSeen = link !== null;
      if (link !== state.link) state = { isSeen, link, ...nothing, isDue: isSeen };
      else if (isSeen && world.access !== 'granted') state = { ...state, battery: old(state.battery), config: old(state.config), readBlock: null };
      else if (isSeen && state.isDue) readNow();
      return snapshot();
    }

    const methods = {
      wirelessState: look,
      wirelessRefresh() {
        if (state.isSeen && world.access === 'granted') state.isDue = true;
        return snapshot();
      },
      // macOS answers "no" at once and shows its own dialog; the user then decides in System Settings.
      // Like the app, does nothing unless the keyboard is seen over Bluetooth.
      wirelessAskForAccess() {
        if (!state.isSeen || world.access === 'granted') return look();
        accessAsked += 1;
        if (world.access === 'not_determined') world.access = 'denied';
        return look();
      },
      wirelessOpenSettings() {
        settingsOpened += 1;
        return look();
      },
    };
    return {
      methods,
      set: (changes) => Object.assign(world, changes),
      typeKey() {
        world.isAsleep = false;
        if (state.isSeen) state.isDue = true;
      },
      settingsOpened: () => settingsOpened,
      accessAsked: () => accessAsked,
      access: () => world.access,
      // For createMockLab.
      look,
      readNow,
      latest: () => state,
      lastWhole: () => lastWhole,
      isAsleep: () => world.isAsleep,
    };
  }

  /* Writing over the receiver, as ReceiverDesk and ReceiverWriter have it.
     firmware: what the keyboard does with written packets. */
  const MOCK_FIRMWARE = [
    ['index', 'mock.panel.firmware.index'], ['ignores', 'mock.panel.firmware.ignores'], ['refuses', 'mock.panel.firmware.refuses'],
    ['unheard', 'mock.panel.firmware.unheard'], ['corrupts', 'mock.panel.firmware.corrupts'], ['vanishes', 'mock.panel.firmware.vanishes'],
  ];
  const LAB_STEPS = ['Y1', 'Y2', 'Y3']; // round 2, which the app does not open
  const MOCK_CENSUS = [['whole', 'mock.panel.census.whole'], ['measured', 'mock.panel.census.measured'], ['holes', 'mock.panel.census.holes'], ['unsteady', 'mock.panel.census.unsteady']];
  // Which packets arrive together in the many reads over Bluetooth, over and over.
  const CENSUS_WHOLE = [[0, 1, 5, 9], [0, 1, 5, 8], [0, 1, 2, 5, 6, 9], [0, 3, 4, 7]];
  const CENSUS_MEASURED = [[0, 1, 5, 9], [0, 1, 5, 8], [0, 1, 2, 5, 6, 9], [0, 1, 4, 9]]; // as on the real keyboard, but the rare ones more often
  const CENSUS_HOLES = [[0, 1, 5, 9], [0, 1, 5, 8], [0, 1, 2, 5, 9], [0, 1, 2, 5, 6, 9]];
  const CENSUS_CHANGING = 5; // the packet whose contents vary, if any does
  const CENSUS_READS = 40;
  const CENSUS_PER_LOOK = 14; // how many of them are done each time the page looks
  const LINK_OFFSET = 14; // the byte that differs from what the cable reads

  // What becomes of a write over Bluetooth; nobody knows which of them the real keyboard is.
  const MOCK_BLUETOOTH = [
    ['applies', 'mock.panel.bluetoothWrite.applies'],
    ['ignores', 'mock.panel.bluetoothWrite.ignores'],
    ['unheard', 'mock.panel.bluetoothWrite.unheard'],
    ['refuses', 'mock.panel.bluetoothWrite.refuses'],
    ['unsent', 'mock.panel.bluetoothWrite.unsent'],
    ['silentEarly', 'mock.panel.bluetoothWrite.silentEarly'],
    ['lastUnheard', 'mock.panel.bluetoothWrite.lastUnheard'],
    ['vanishes', 'mock.panel.bluetoothWrite.vanishes'],
    ['corrupts', 'mock.panel.bluetoothWrite.corrupts'],
    ['corruptsUnseen', 'mock.panel.bluetoothWrite.corruptsUnseen'],
    ['unread', 'mock.panel.bluetoothWrite.unread'],
    ['turned', 'mock.panel.bluetoothWrite.turned'],
    ['unsaved', 'mock.panel.bluetoothWrite.unsaved'],
  ];

  const differing = (before, after) => before.flatMap((byte, offset) => (byte === after[offset] ? [] : [{ offset, before: byte, after: after[offset] }]));

  const hex = (list) => list.map((byte) => byte.toString(16).toUpperCase().padStart(2, '0')).join('');

  // What the owner or the app may have changed since; elsewhere a difference is a question. See BluetoothKnown.swift.
  const EXPECTED_OFFSETS = [3, 9, 10, LINK_OFFSET, 24, 26, 27, ...Array.from({ length: 38 }, (_, i) => 56 + i)];

  /* What writes over Bluetooth, as BluetoothDesk and BluetoothWriter have it, without the times: two
     experiments, and the lighting. `bytes` gives the config as it is read over Bluetooth. */
  function createMockBluetooth({ wireless, bytes, setBytes, edit, hasWayBack, isLabShown }) {
    let isAllowed = false; // counts only while the lab is shown
    let isLocked = false;
    let isUnsaved = false;
    let outcome = 'applies';
    let writes = 0; // runs that sent something
    let sent = []; // the packets of the newest one
    const last = { B1: null, B2: null };
    let newest = null;
    // Either what there is, or why there is nothing.
    let gathered = null;
    let whyNotGathered = 'no_reads';
    let carrier = null;
    let whyNoCarrier = 'receiver_never';
    let knownWhole = null;
    // Of the lighting:
    const air = { isOn: false, known: null, last: null, unclear: null, review: null, lockedFor: [], writes: 0 };

    const packetOf = (list, index) => list.slice(index * 14, index * 14 + 14);
    const ALL = Array.from({ length: 10 }, (_, i) => i);

    const loseGathered = (why) => { if (gathered) [gathered, whyNotGathered] = [null, why]; };
    const loseCarrier = (why) => { if (carrier) [carrier, whyNoCarrier] = [null, why]; };

    function look() {
      if (wireless.latest().link !== 'bluetooth') loseGathered('reconnected');
      const whole = wireless.lastWhole();
      if (!whole || whole === knownWhole) return;
      knownWhole = whole;
      carrier = whole.bytes;
      adopt(whole);
      if (!newest || newest.check) return;
      const against = (block) => differing(block, whole.bytes).filter((c) => c.offset !== LINK_OFFSET);
      const kind = against(newest.block).length === 0 ? 'as_intended' : against(newest.before).length === 0 ? 'as_before' : 'other';
      newest.check = { readAt: whole.readAt, kind, changes: against(newest.block) };
      if (kind === 'other') isLocked = true;
    }

    // A whole read is what the lighting goes on from; what it says of the changes before it comes first.
    function adopt({ bytes: read, readAt }) {
      const straysFrom = (block) => differing(block, read).filter((c) => !EXPECTED_OFFSETS.includes(c.offset));
      if (air.unclear) {
        const strays = straysFrom(air.unclear);
        if (strays.length > 0) [isLocked, air.lockedFor] = [true, strays];
        else air.unclear = null;
      } else if (air.known && air.known.writes > 0) {
        const strays = straysFrom(air.known.bytes);
        if (strays.length > 0) air.review = strays;
      }
      air.known = { bytes: read.map((byte, i) => (i === LINK_OFFSET ? 2 : byte)), source: 'receiver', at: readAt, writes: 0, isStale: false };
    }

    const airState = () => (isLocked ? 'locked' : isUnsaved ? 'unsaved' : air.unclear ? 'held' : air.review ? 'review' : !air.known ? 'none' : air.known.isStale ? 'stale'
      : air.known.bytes[FX.EFFECT_OFFSET] === 18 ? 'game_mode' : 'ready');

    const lighting = {
      // Whether the packets of a read are what is known.
      compare(packets) {
        const { known } = air;
        if (known && packets.some((i) => differing(packetOf(known.bytes, i), packetOf(bytes(), i)).length > 0)) known.isStale = true;
      },
      reply() {
        look();
        const { isOn: isAllowed, known, last: run } = air;
        const state = airState();
        const held = known && known.bytes;
        const at = held && FX.slotOffset(58, held[FX.EFFECT_OFFSET]);
        const hasSlot = held && held[FX.EFFECT_OFFSET] >= 1 && held[FX.EFFECT_OFFSET] <= FX.SLOT_COUNT;
        return {
          isOn: isAllowed,
          isWritable: isAllowed && state === 'ready' && wireless.latest().link === 'bluetooth' && wireless.access() === 'granted',
          state,
          known: known && {
            source: known.source,
            at: known.at,
            config: {
              effectId: held[FX.EFFECT_OFFSET], gameFlag: held[FX.CUSTOM_FLAG_OFFSET], osMode: held[FX.OS_MODE_OFFSET], sleepTimer: held[FX.SLEEP_OFFSET],
              knobMode: held[FX.KNOB_OFFSET], debounce: held[FX.DEBOUNCE_OFFSET],
              slot: hasSlot ? { brightness: held[at], speed: held[at + 1] >> 4, color: held[at + 1] & 0x0f } : null, readAt: known.at, isOld: known.isStale,
            },
          },
          last: run,
          changes: state === 'review' ? air.review : state === 'locked' ? air.lockedFor : [],
        };
      },
      allow(value) {
        if (value && wireless.latest().link !== 'bluetooth') throw bridgeError('not_on_bluetooth', t('mock.bluetooth.notOn'));
        air.isOn = value;
      },
      goOn() {
        if (!air.review) throw bridgeError('bluetooth_lighting_nothing_to_review', t('mock.air.nothingToReview'));
        air.review = null;
      },
      change(patch) {
        look();
        if (wireless.latest().link !== 'bluetooth') throw bridgeError('not_on_bluetooth', t('mock.bluetooth.notOn'));
        if (wireless.access() !== 'granted') throw bridgeError('bluetooth_no_access', t('mock.bluetooth.noAccess'));
        if (!air.isOn) throw bridgeError('bluetooth_lighting_off', t('mock.air.off'));
        const state = airState();
        if (state === 'locked') throw bridgeError('bluetooth_locked', t('mock.bluetooth.locked'));
        if (state === 'unsaved') throw bridgeError('bluetooth_not_saved', t('mock.bluetooth.notSaved'));
        if (state === 'game_mode' || patch.effectId === 18) throw bridgeError('bluetooth_lighting_game_mode', t('mock.air.gameMode'));
        if (state === 'none') throw bridgeError('bluetooth_lighting_nothing_known', t('mock.air.notReady'));
        if (state === 'held') throw bridgeError('bluetooth_lighting_held', t('mock.air.notReady'));
        if (state === 'review') throw bridgeError('bluetooth_lighting_review', t('mock.air.notReady'));
        if (state === 'stale') throw bridgeError('bluetooth_lighting_stale', t('mock.air.stale'));
        if (!hasWayBack()) throw bridgeError('bluetooth_no_backup', t('mock.bluetooth.noBackup'));
        const { known } = air;
        const target = edit(patch, known.bytes);
        const intended = differing(known.bytes, target);
        if (intended.length === 0) return true;
        if (wireless.isAsleep()) throw bridgeError('bluetooth_lighting_not_answering', t('mock.bluetooth.notAnswering'));
        lighting.compare([0, 1]);
        if (known.isStale) throw bridgeError('bluetooth_lighting_stale', t('mock.air.stale'));
        const result = {
          ignores: 'notApplied', unsent: 'notConfirmed', unheard: 'notConfirmed', refuses: 'notConfirmed', silentEarly: 'held', lastUnheard: 'held', vanishes: 'held',
          corrupts: 'unexpected', unread: 'sent', turned: 'changed',
        }[outcome] || 'applied';
        const isWhole = !['ignores', 'unsent', 'unheard', 'refuses', 'silentEarly'].includes(outcome);
        if (isWhole) setBytes(target.map((byte, i) => (i === { corrupts: 120, corruptsUnseen: 100 }[outcome] ? byte ^ 0x10 : outcome === 'turned' && i === FX.EFFECT_OFFSET ? 9 : byte)));
        air.writes += 1;
        air.last = { time: new Date().toISOString(), intended, outcome: result };
        known.writes += 1;
        if (['applied', 'sent'].includes(result)) air.known = { ...known, bytes: target, source: 'bluetooth', at: air.last.time };
        if (result === 'changed') known.isStale = true;
        if (result === 'held') air.unclear = target;
        if (result === 'unexpected') isLocked = true;
        if (outcome === 'unsaved') isUnsaved = true;
        loseGathered('no_reads');
        loseCarrier('receiver_written');
        return false;
      },
    };

    function gather(sets, changing) {
      if (wireless.latest().link !== 'bluetooth') return;
      const held = bytes();
      gathered = gathered || { reads: 0, seen: ALL.map(() => 0), contents: ALL.map(() => new Set()) };
      for (const set of sets) {
        gathered.reads += 1;
        for (const index of set) {
          gathered.seen[index] += 1;
          gathered.contents[index].add(hex(packetOf(held, index).map((byte, i) => (index === changing && i === 0 && gathered.seen[index] > 1 ? byte ^ 1 : byte))));
        }
      }
    }

    function made() {
      const problems = [];
      const note = (kind, packets) => { if (packets.length > 0) problems.push({ kind, packets }); };
      const contents = ALL.map((i) => (gathered ? [...gathered.contents[i]] : []));
      if (!gathered) problems.push({ kind: whyNotGathered, packets: [] });
      else note('missing', ALL.filter((i) => contents[i].length === 0 && ![3, 7].includes(i)));
      note('unsteady', ALL.filter((i) => contents[i].length > 1));
      if (!carrier) problems.push({ kind: whyNoCarrier, packets: [] });
      else {
        const expected = carrier.map((byte, i) => (i === LINK_OFFSET ? 2 : byte));
        note('differs', ALL.filter((i) => contents[i].some((c) => c !== hex(packetOf(expected, i)))));
      }
      if (problems.length > 0) return { problems, block: null };
      return { problems, block: ALL.map((i) => contents[i][0] || hex(packetOf(carrier, i))) };
    }

    // In the order the app looks. Throws what is in the way.
    function check(experiment, block) {
      if (wireless.latest().link !== 'bluetooth') throw bridgeError('not_on_bluetooth', t('mock.bluetooth.notOn'));
      if (wireless.access() !== 'granted') throw bridgeError('bluetooth_no_access', t('mock.bluetooth.noAccess'));
      if (!(isAllowed && isLabShown())) throw bridgeError('bluetooth_writes_off', t('mock.bluetooth.off'));
      if (isLocked) throw bridgeError('bluetooth_locked', t('mock.bluetooth.locked'));
      if (isUnsaved) throw bridgeError('bluetooth_not_saved', t('mock.bluetooth.notSaved'));
      const { B1 } = last;
      const isB1Good = B1 && B1.verdict === 'nothingWrongSeen' && B1.check && B1.check.kind === 'as_intended';
      if (experiment === 'B2' && !isB1Good) throw bridgeError('bluetooth_not_yet', t('mock.bluetooth.notYet'));
      if (!block) throw bridgeError('bluetooth_not_gathered', t('mock.bluetooth.notGathered'));
      if (experiment === 'B2' && bytes()[FX.EFFECT_OFFSET] === 18) throw bridgeError('bluetooth_game_mode', t('mock.bluetooth.gameMode'));
      if (!hasWayBack()) throw bridgeError('bluetooth_no_backup', t('mock.bluetooth.noBackup'));
    }

    // The block an experiment sends, from the one that was read.
    function targetOf(experiment, read) {
      const target = read.slice();
      if (experiment === 'B2') target[FX.EFFECT_OFFSET] = read[FX.EFFECT_OFFSET] === 1 ? 2 : 1;
      return target;
    }

    const parsed = (block) => block.join('').match(/../g).map((two) => parseInt(two, 16));

    function refusal(experiment, block) {
      try {
        check(experiment, block);
        return null;
      } catch (error) {
        return error;
      }
    }

    function state(isReading) {
      const { problems, block } = made();
      return {
        isOnBluetooth: wireless.latest().link === 'bluetooth',
        isOn: isAllowed && isLabShown(),
        isLocked,
        isUnsaved,
        reads: gathered ? gathered.reads : 0,
        packets: ALL.map((index) => ({
          index,
          seen: gathered ? gathered.seen[index] : 0,
          origin: block && (gathered.seen[index] > 0 ? 'bluetooth' : 'carried'),
          payload: block && block[index],
        })),
        problems,
        block: block && block.join(''),
        steps: ['B1', 'B2'].map((id) => {
          const why = refusal(id, block);
          const { block: _, before: __, ...shown } = last[id] || {};
          const target = why ? null : targetOf(id, parsed(block));
          return {
            id, isEnabled: !why && !isReading, refusal: why, block: target && hex(target), intended: target ? differing(parsed(block), target) : [],
            last: last[id] && shown,
          };
        }),
        lighting: lighting.reply(),
      };
    }

    function allow(value) {
      if (value && wireless.latest().link !== 'bluetooth') throw bridgeError('not_on_bluetooth', t('mock.bluetooth.notOn'));
      isAllowed = value;
    }

    function run(experiment, shown) {
      const { block } = made();
      check(experiment, block);
      if (hex(targetOf(experiment, parsed(block))) !== shown) throw bridgeError('bluetooth_not_as_shown', t('mock.bluetooth.notAsShown'));
      if (wireless.isAsleep()) throw bridgeError('bluetooth_not_answering', t('mock.bluetooth.notAnswering'));
      const before = bytes().slice();
      const target = targetOf(experiment, before);
      const bad = { unsent: 0, unheard: 4, refuses: 4, silentEarly: 4, lastUnheard: 9 }[outcome];
      sent = bad === undefined ? ALL : ALL.slice(0, bad + 1);
      writes += 1;
      const isLastSent = sent.length === 10;
      if (isLastSent && outcome !== 'ignores') setBytes(target.map((byte, i) => (i === { corrupts: 77, corruptsUnseen: 100 }[outcome] ? byte ^ 0x10 : byte)));
      const isSilent = outcome === 'vanishes' || outcome === 'silentEarly';
      const after = bytes();
      const arrived = isSilent ? [] : [0, 1, 2, 4, 5, 6, 8, 9];
      const isChanged = isLastSent && target[FX.EFFECT_OFFSET] !== before[FX.EFFECT_OFFSET];
      const verdict = {
        ignores: isChanged ? 'notApplied' : 'nothingWrongSeen', unsent: 'notConfirmed', unheard: 'notConfirmed', refuses: 'notConfirmed', silentEarly: 'silentEarly',
        lastUnheard: 'unclear', vanishes: 'unknown', corrupts: 'unexpected',
      }[outcome] || (experiment === 'B2' ? 'applied' : 'nothingWrongSeen');
      newest = {
        experiment,
        time: new Date().toISOString(),
        block: target,
        before,
        intended: differing(before, target),
        carried: ALL.filter((i) => gathered.seen[i] === 0),
        packets: sent.map((index) => ({ index, isEchoed: index !== bad, isRefused: index === bad && outcome === 'refuses', sendStatus: outcome === 'unsent' ? -536870212 : 0, echoMs: index === bad ? null : index === 9 ? 45 : 30 })),
        reads: Array.from({ length: 10 }, (_, n) => ({ afterMs: 600 + 1100 * n, packets: arrived.map((index) => ({ index, payload: hex(packetOf(after, index)) })) })),
        events: isLastSent && !isSilent && outcome !== 'ignores' ? [{ text: '07 00 00 00', afterMs: 900 }] : [],
        isStoredSeen: isLastSent && !isSilent && outcome !== 'ignores',
        verdict,
        check: null,
      };
      last[experiment] = newest;
      if (['unknown', 'unexpected'].includes(verdict)) isLocked = true;
      if (outcome === 'unsaved') isUnsaved = true;
      air.known = null; // its first whole read is held against this run alone
      loseGathered('no_reads');
      loseCarrier('receiver_written');
    }

    return {
      look,
      state,
      gather,
      allow,
      run,
      setOutcome: (value) => { outcome = value; },
      lighting,
      lightingWrites: () => air.writes,
      noteCable: () => {
        loseCarrier('receiver_cable');
        if (!isLocked) [air.unclear, air.review] = [null, null];
        air.known = null;
      },
      noteKey: () => loseGathered('keys_used'),
      writes: () => writes,
      sent: () => sent,
    };
  }

  function createMockLab({ wireless, bytes, setBytes, edit, newestBackup, hasWayBack, bluetoothBytes }) {
    let isOn = false;
    let isShown = false; // the tab
    let firmware = 'index';
    let writes = 0;
    const bluetooth = createMockBluetooth({ wireless, setBytes, edit, hasWayBack, bytes: bluetoothBytes, isLabShown: () => isShown });
    let census = { kind: 'whole', done: null, isStopAsked: false, last: null }; // done: null when none is running

    // Round 1 as it went on the real keyboard.
    const nothing = { changes: [], gap: null };
    const concluded = [
      { experiment: 'X1', time: '2026-12-27T01:10:00Z', intended: [], verdict: 'asExpected' },
      { experiment: 'X2', time: '2026-12-27T01:12:00Z', intended: [{ offset: FX.EFFECT_OFFSET, before: 8, after: 1 }], verdict: 'ignored' },
    ].map((result) => ({ ...result, sends: 1, isEchoed: true, isRefused: false, early: nothing, late: nothing, events: [], undo: null }));

    function state() {
      const { link, readBlock, attempts, readAt } = wireless.latest();
      bluetooth.look();
      const backup = newestBackup();
      return {
        isShown,
        isOnReceiver: link === 'receiver',
        isOn,
        isLocked: false,
        isBusy: false,
        steps: LAB_STEPS.map((id) => ({ id, isEnabled: false, needsRestart: id === 'Y3', last: null })),
        concluded,
        census: {
          isEnabled: link === 'bluetooth' && wireless.access() === 'granted' && census.done === null,
          running: census.done === null ? null : { done: census.done, wanted: CENSUS_READS },
          last: census.last,
        },
        bluetooth: bluetooth.state(census.done !== null),
        read: attempts && { attempts, isComplete: Boolean(readBlock), readAt },
        backup: readBlock && backup ? { with: backup.id, changes: differing(backup.bytes, readBlock) } : null,
        intended: readBlock && { with: 'X2', changes: differing(readBlock.map((byte, i) => (i === FX.EFFECT_OFFSET ? 1 : byte)), readBlock) },
      };
    }

    /* ---- The many reads over Bluetooth: BluetoothCensus and CensusReport of the app. */

    function censusReport(done, end) {
      const sets = { holes: CENSUS_HOLES, measured: CENSUS_MEASURED }[census.kind] || CENSUS_WHOLE;
      const changing = census.kind === 'unsteady' ? CENSUS_CHANGING : null;
      const held = bluetoothBytes();
      const part = (index) => held.slice(index * 14, index * 14 + 14);
      const other = (index) => part(index).map((byte, i) => (i === 0 ? byte ^ 1 : byte));
      const arrived = Array.from({ length: done }, (_, n) => (end === 'silence' ? [] : sets[n % sets.length]));
      bluetooth.gather(arrived, changing);
      const indexes = Array.from({ length: 10 }, (_, index) => {
        const seen = arrived.filter((set) => set.includes(index)).length;
        const payloads = seen === 0 ? [] : index === changing && seen > 1 ? [hex(part(index)), hex(other(index))] : [hex(part(index))];
        return { index, seen, payloads, isSteady: payloads.length === 1 };
      });
      const groups = [...new Set(arrived.map((set) => set.join()))].map((name) => {
        const same = arrived.filter((set) => set.join() === name);
        return { packets: same[0], count: same.length };
      });
      const known = wireless.lastWhole();
      const steady = indexes.filter((i) => i.isSteady).map((i) => i.index);
      return {
        time: new Date().toISOString(),
        wanted: CENSUS_READS,
        end,
        reads: arrived.map((set) => ({ packets: set.map((index, i) => ({ index, ms: 15 * (i + 1) })) })),
        indexes,
        groups: groups.sort((a, b) => b.count - a.count),
        isWhole: indexes.every((i) => i.seen >= 2 && i.isSteady),
        receiver: known && {
          readAt: known.readAt,
          ageSeconds: Math.round((Date.now() - new Date(known.readAt)) / 1000),
          packets: steady,
          changes: differing(known.bytes, held).filter((c) => steady.includes(Math.floor(c.offset / 14))),
        },
      };
    }

    // Goes on a little each time the page looks.
    function goOn() {
      if (census.done === null) return;
      wireless.look();
      const done = Math.min(census.done + (wireless.isAsleep() ? 3 : CENSUS_PER_LOOK), CENSUS_READS);
      const end = census.isStopAsked ? 'stopped' : wireless.latest().link !== 'bluetooth' ? 'not_on_bluetooth' : wireless.access() !== 'granted' ? 'no_access'
        : wireless.isAsleep() ? 'silence' : done === CENSUS_READS ? 'finished' : null;
      const count = ['finished', 'silence', null].includes(end) ? done : census.done;
      census = end ? { ...census, done: null, last: censusReport(count, end) } : { ...census, done: count };
    }

    function startCensus() {
      wireless.look();
      if (wireless.latest().link !== 'bluetooth') throw bridgeError('census_not_on_bluetooth', t('mock.census.notOn'));
      if (wireless.access() !== 'granted') throw bridgeError('census_no_access', t('mock.census.noAccess'));
      if (census.done !== null) throw bridgeError('census_running', t('mock.census.isRunning'));
      census = { ...census, done: 0, isStopAsked: false };
      return state();
    }

    function stopCensus() {
      if (census.done !== null) census.isStopAsked = true;
      return state();
    }

    /* ---- Writes. */

    // In the order the app looks: nothing is sent when any of this is missing.
    function requireReceiver() {
      wireless.look();
      if (!isOn) throw bridgeError('receiver_writes_off', t('mock.receiver.off'));
      if (wireless.latest().link !== 'receiver') throw bridgeError('not_on_receiver', t('mock.receiver.notOn'));
      if (!hasWayBack()) throw bridgeError('receiver_no_backup', t('mock.receiver.noBackup'));
      if (wireless.access() !== 'granted') throw bridgeError('receiver_no_access', t('mock.receiver.noAccess'));
      wireless.readNow();
      if (wireless.isAsleep()) throw bridgeError('receiver_not_answering', t('mock.receiver.silent'));
      if (!wireless.latest().readBlock) throw bridgeError('receiver_read_incomplete', t('mock.receiver.incomplete'));
    }

    function setLighting(patch) {
      requireReceiver();
      const next = edit(patch);
      if (differing(bytes(), next).length === 0) return wireless.look();
      writes += 1;
      if (firmware === 'vanishes') {
        wireless.set({ isAsleep: true });
        wireless.readNow();
        throw bridgeError('receiver_write_unknown', t('mock.receiver.unknown'));
      }
      if (firmware === 'corrupts') throw bridgeError('receiver_write_undone', t('mock.receiver.undone'));
      if (firmware !== 'index') throw bridgeError('receiver_write_unchanged', t('mock.receiver.unchanged'));
      setBytes(next);
      wireless.readNow();
      return wireless.look();
    }

    const bare = (method, act) => (params) => {
      if (Object.keys(params).length > 0) throw invalidParams(t('mock.takesNoKeys', { method }));
      return act();
    };

    return {
      methods: {
        labState: bare('labState', () => { goOn(); return state(); }),
        labCensusStart: bare('labCensusStart', startCensus),
        labCensusStop: bare('labCensusStop', stopCensus),
        labSetShown(params) {
          if (Object.keys(params).join() !== 'isOn' || typeof params.isOn !== 'boolean') throw invalidParams(t('mock.needsSwitch'));
          isShown = params.isOn;
          return state();
        },
        labSetWrites(params) {
          if (Object.keys(params).join() !== 'isOn' || typeof params.isOn !== 'boolean') throw invalidParams(t('mock.needsSwitch'));
          ({ isOn } = params);
          return state();
        },
        labSetBluetoothWrites(params) {
          if (Object.keys(params).join() !== 'isOn' || typeof params.isOn !== 'boolean') throw invalidParams(t('mock.needsSwitch'));
          wireless.look();
          bluetooth.allow(params.isOn);
          return state();
        },
        labBluetoothRun(params) {
          const { experiment, block } = params;
          if (Object.keys(params).length !== 2 || !['B1', 'B2'].includes(experiment) || typeof block !== 'string') throw invalidParams(t('mock.needsBluetoothExperiment'));
          wireless.look();
          bluetooth.look();
          bluetooth.run(experiment, block);
          return state();
        },
        labSetBluetoothLighting(params) {
          if (Object.keys(params).join() !== 'isOn' || typeof params.isOn !== 'boolean') throw invalidParams(t('mock.needsSwitch'));
          wireless.look();
          bluetooth.lighting.allow(params.isOn);
          return state();
        },
        bluetoothLightingReview: bare('bluetoothLightingReview', () => { bluetooth.lighting.goOn(); return wireless.look(); }),
        bluetoothLighting(params) {
          wireless.look();
          const isUnchanged = bluetooth.lighting.change(params);
          return { isUnchanged, wireless: wireless.look() };
        },
        labRun({ experiment, isRestarted = false, ...rest }) {
          if (!LAB_STEPS.includes(experiment) || typeof isRestarted !== 'boolean' || Object.keys(rest).length > 0) throw invalidParams(t('mock.needsExperiment'));
          throw bridgeError('lab_closed', t('mock.labClosed'));
        },
        receiverLighting: setLighting,
      },
      isOn: () => isOn,
      setFirmware: (value) => { firmware = value; },
      setCensus: (kind) => { census.kind = kind; },
      writes: () => writes,
      bluetooth,
    };
  }

  // How many backups made before a write are kept, as in BackupKeeper.swift.
  const AUTOMATIC_LIMIT = 100;

  const invalidParams = (detail) => bridgeError('invalid_params', t('mock.invalid', { detail }));

  // isNew: on a Mac that has never seen the app, so without backups and without the permission.
  function createMockKeyboard({ effectId: startEffect, osMode = FX.MAC_MODE, isNew = false } = {}) {
    let config = FX.hexToBytes(MOCK_CONFIG_HEX);
    if (startEffect !== undefined) config[FX.EFFECT_OFFSET] = startEffect;
    config[FX.OS_MODE_OFFSET] = osMode;
    let palette = Array.from({ length: PALETTE_ROWS }, () => FACTORY_ROW).flat();
    let originalPalette = null; // kept before the first write of a colour
    let base = 58;
    let connected = true;
    let model = FX.SUPPORTED_MODEL;
    let failVerification = false; // true: of every write; 'config': only of those that are no colours
    let busy = false;
    let cutAt = null; // 'read' or 'write': the transfer during which the cable goes away
    let calibration = null;
    let nextBackup = 1;
    let language = null; // the choice that was saved
    let failLanguage = false;
    let setup = null; // the last progress of the setup guide that was saved
    let failBackup = false;
    let reopened = 0;
    let writes = 0; // how often anything was sent to the keyboard
    let isReceiverIn = false;
    const backups = []; // newest first
    let original = null; // { id, createdAt } of the first backup, noted once; see keepOriginal
    let isOriginalDamaged = false;

    function addBackup(reason, bytes, { createdAt, selfTestState = false, isManual = false } = {}) {
      backups.unshift({
        id: `mock-${nextBackup++}`,
        createdAt: (createdAt || new Date()).toISOString(),
        reason,
        effectId: bytes[FX.EFFECT_OFFSET],
        selfTestState,
        isManual,
        bytes: bytes.slice(),
      });
    }

    // As BackupKeeper.swift does it.
    function keepOriginal() {
      const first = backups.filter((b) => !b.selfTestState).pop();
      if (!original && first) original = { id: first.id, createdAt: first.createdAt };
    }

    function originalReply() {
      keepOriginal();
      if (!original) return { state: 'none', id: null, createdAt: null };
      const isThere = backups.some((b) => b.id === original.id);
      return { state: !isThere ? 'missing' : isOriginalDamaged ? 'damaged' : 'saved', ...original };
    }

    // `before`: the backups from before the write that has just ended.
    function cleanUp(before) {
      if (originalReply().state !== 'saved') return;
      const surplus = backups.filter((b) => !b.isManual).slice(AUTOMATIC_LIMIT).filter((b) => b.id !== original.id && before.has(b.id));
      for (const backup of surplus) backups.splice(backups.indexOf(backup), 1);
    }

    function addOldBackups(more = 0) {
      const older = config.slice();
      older[FX.EFFECT_OFFSET] = 1;
      addBackup(t('mock.reason.effect'), older, { createdAt: new Date(Date.now() - 26 * 3600e3) });
      const toggled = config.slice();
      toggled[SELF_TEST_OFFSET] = 3;
      addBackup(t('mock.reason.selfTest'), toggled, { createdAt: new Date(Date.now() - 25 * 3600e3), selfTestState: true });
      for (let i = 0; i < more; i += 1) {
        const isManual = i % 40 === 5;
        addBackup(isManual ? t('mock.reason.manual') : t('mock.reason.effect'), i % 2 ? config : older, { createdAt: new Date(Date.now() - 24 * 3600e3 + i * 600e3), isManual });
      }
      addBackup(t('mock.reason.change', { names: FIELD_NAMES.brightness }), config, { createdAt: new Date(Date.now() - 2 * 3600e3) });
    }
    if (!isNew) addOldBackups();

    function cableGoesDuring(transfer) {
      if (cutAt !== transfer) return false;
      cutAt = null;
      connected = false;
      return true;
    }

    // Every call that needs the keyboard starts by reading its model.
    function requireKeyboard() {
      if (!connected) throw bridgeError('device_not_found', t('mock.notFound'));
      if (cableGoesDuring('read')) throw bridgeError('usb_error', t('mock.usbError'));
      if (model !== FX.SUPPORTED_MODEL) throw bridgeError('wrong_model', t('mock.wrongModel'));
    }

    function readState() {
      return {
        effectId: config[FX.EFFECT_OFFSET],
        rawHex: FX.bytesToHex(config),
        trailerOK: FX.trailerOK(config),
        settings: FX.trailerOK(config)
          ? { sleepTimer: config[FX.SLEEP_OFFSET], knobMode: config[FX.KNOB_OFFSET], debounce: config[FX.DEBOUNCE_OFFSET] }
          : null,
        slots: calibration ? FX.decodeSlots(config, calibration.slotBase) : null,
        palette: FX.EFFECTS.filter((e) => FX.hasOwnColours(e.id)).map(({ id }) => ({
          effect: id,
          colours: FX.COLORS.filter((c) => c.rgb).map((c) => {
            const rgb = FX.bytesToHex(palette.slice(colourAt(id, c.id), colourAt(id, c.id) + 3));
            return { rgb, isFactory: rgb === c.rgb };
          }),
        })),
      };
    }

    function write(next, reason) {
      writes += 1;
      addBackup(reason, config);
      // Once a write was sent, the driver reports a lost cable as a write it could not verify.
      if (cableGoesDuring('write')) {
        throw bridgeError('write_verification_failed', t('mock.writeNotConfirmed'));
      }
      if (failVerification) {
        throw bridgeError('write_verification_failed', t('mock.writeUndone'));
      }
      config = next;
      return readState();
    }

    function writePalette(next, reason) {
      if (next.every((byte, i) => byte === palette[i])) return readState();
      writes += 1;
      originalPalette = originalPalette || palette;
      addBackup(reason, config);
      if (cableGoesDuring('write')) {
        throw bridgeError('palette_verification_failed', t('mock.paletteNotConfirmed'));
      }
      if (failVerification === true) {
        throw bridgeError('palette_verification_failed', t('mock.paletteUndone'));
      }
      palette = next;
      return readState();
    }

    function withColour({ effectId, slot }, rgb) {
      if (!FX.hasOwnColours(effectId)) throw bridgeError('out_of_range', t('mock.notAllowed', { name: t('mock.name.effectWithColours'), value: effectId }));
      if (!Number.isInteger(slot) || slot < 0 || slot >= FX.MULTICOLOR) throw bridgeError('out_of_range', t('mock.outOfRange', { name: t('mock.name.colourSlot'), value: slot, max: 6 }));
      const next = palette.slice();
      next.splice(colourAt(effectId, slot), 3, ...FX.hexToBytes(rgb));
      return next;
    }

    function requireKeys(params, keys) {
      const isExact = Object.keys(params).sort().join() === keys.slice().sort().join();
      if (!isExact) throw invalidParams(t('mock.needsKeys', { keys: keys.join(', ') }));
    }

    // One byte of the keyboard's own settings. Needs no calibration.
    function setByte(params, offset, name, max) {
      const unknown = Object.keys(params).filter((key) => key !== 'value');
      if (unknown.length > 0) throw bridgeError('invalid_params', t('mock.invalid', { detail: t('mock.unknownKeys', { keys: unknown.join(', ') }) }));
      const { value } = params;
      if (!Number.isInteger(value)) throw bridgeError('invalid_params', t('mock.invalid', { detail: t('mock.badValue') }));
      requireKeyboard();
      if (value < 0 || value > max) throw bridgeError('out_of_range', t('mock.outOfRange', { name, value, max }));
      const next = config.slice();
      next[offset] = value;
      return config[offset] === value ? readState() : write(next, t('mock.reason.change', { names: name }));
    }

    // Over the receiver one byte differs from what the cable reads.
    const overReceiver = () => config.map((byte, i) => (i === LINK_OFFSET ? 1 : byte));
    const wireless = createMockWireless(overReceiver, () => !connected, () => isReceiverIn, () => lab.isOn(), () => lab.bluetooth.lighting);
    const lab = createMockLab({
      wireless,
      bytes: overReceiver,
      setBytes: (next) => { config = next.map((byte, i) => (i === LINK_OFFSET ? config[i] : byte)); },
      edit: (patch, from = overReceiver()) => withLighting(patch, from),
      newestBackup: () => backups.find((b) => !b.selfTestState),
      bluetoothBytes: () => config.map((byte, i) => (i === LINK_OFFSET ? 2 : byte)),
      hasWayBack: () => originalReply().state === 'saved' && backups.some((b) => !b.selfTestState),
    });
    if (isNew) wireless.set({ access: 'not_determined' });

    // The item in the menu bar and opening at login, as MenuBarSetting.swift has them.
    const own = { keepInMenuBar: false, openAtLogin: 'off', isOpenAtLoginWanted: false };
    let page = { isOn: false, hasChoices: false }; // what the page last said of itself
    let loginAnswer = 'on'; // what macOS says to the login item: on, needs_approval or refused

    function readSwitch(params) {
      requireKeys(params, ['isOn']);
      if (typeof params.isOn !== 'boolean') throw invalidParams(t('mock.needsSwitch'));
      return params.isOn;
    }

    // What the app does itself, besides Bluetooth.
    const ownMethods = {
      ...lab.methods,
      appState(params) {
        requireKeys(params, []);
        return { ...own };
      },
      appSetMenuBar(params) {
        own.keepInMenuBar = readSwitch(params);
        if (!own.keepInMenuBar) Object.assign(own, { openAtLogin: 'off', isOpenAtLoginWanted: false });
        return { ...own };
      },
      appSetOpenAtLogin(params) {
        const isOn = readSwitch(params);
        if (isOn && !own.keepInMenuBar) throw bridgeError('login_needs_menu_bar', t('mock.loginNeedsMenuBar'));
        if (isOn && loginAnswer === 'refused') throw bridgeError('login_refused', t('mock.loginRefused'));
        Object.assign(own, { openAtLogin: isOn ? loginAnswer : 'off', isOpenAtLoginWanted: isOn });
        return { ...own };
      },
      pageBusy(params) {
        requireKeys(params, ['isOn', 'hasChoices']);
        if (typeof params.isOn !== 'boolean' || typeof params.hasChoices !== 'boolean') throw invalidParams(t('mock.needsSwitch'));
        page = { ...params };
        return {};
      },
      setLanguage,
      saveSetup(params) {
        requireKeys(params, ['step', 'isComplete']);
        const { step, isComplete } = params;
        if ((step !== null && !SETUP.STEPS.includes(step)) || typeof isComplete !== 'boolean') throw invalidParams(t('mock.needsSetup'));
        setup = { step, isComplete };
        return {};
      },
      reopenApp(params) {
        requireKeys(params, []);
        reopened += 1;
        return {};
      },
    };

    function setLanguage(params) {
      requireKeys(params, ['language']);
      if (!T.LANGUAGES.includes(params.language)) throw invalidParams(t('mock.needsLanguage'));
      if (failLanguage) throw bridgeError('file_error', t('mock.languageNotSaved'));
      language = params.language;
      return { language };
    }

    // What setLighting, receiverLighting and bluetoothLighting make of a config.
    function withLighting(patch, from = config) {
      if (!calibration) throw bridgeError('not_calibrated', t('mock.notCalibrated'));
      if (patch.effectId !== undefined && !FX.effectById(patch.effectId)) {
        throw bridgeError('out_of_range', t('mock.onlyThese', { name: FIELD_NAMES.effectId, value: patch.effectId, allowed: FX.EFFECTS.map((e) => e.id).join(', ') }));
      }
      const limits = {
        brightness: [0, calibration.brightnessMax],
        speed: [0, FX.SPEED_MAX],
        color: [0, FX.MULTICOLOR],
      };
      const fields = Object.keys(FIELD_NAMES).filter((f) => patch[f] !== undefined);
      for (const field of fields.filter((f) => f !== 'effectId')) {
        const [low, high] = limits[field];
        if (!Number.isInteger(patch[field]) || patch[field] < low || patch[field] > high) {
          throw bridgeError('out_of_range', t('mock.mustBeFrom', { name: FIELD_NAMES[field], low, high }));
        }
      }
      const next = from.slice();
      if (patch.effectId !== undefined) next[FX.EFFECT_OFFSET] = patch.effectId;
      const effectId = next[FX.EFFECT_OFFSET];
      if (!FX.isAdjustable(effectId) && fields.some((f) => f !== 'effectId')) {
        throw bridgeError('effect_not_adjustable', t('mock.notAdjustable', { id: effectId }));
      }
      next[FX.CUSTOM_FLAG_OFFSET] = effectId === FX.CUSTOM_FLAG_EFFECT ? 1 : 0;
      const at = FX.slotOffset(calibration.slotBase, effectId);
      if (patch.brightness !== undefined) next[at] = patch.brightness;
      if (patch.speed !== undefined) next[at + 1] = (patch.speed << 4) | (next[at + 1] & 0x0f);
      if (patch.color !== undefined) next[at + 1] = (next[at + 1] & 0xf0) | patch.color;
      return next;
    }

    const methods = {
      status: () => ({
        connection: connected ? 'wired' : 'none',
        dongle: !connected && isReceiverIn,
        model: connected ? model : null,
        osMode: connected && model === FX.SUPPORTED_MODEL ? config[FX.OS_MODE_OFFSET] : null,
        calibration: calibration && { ...calibration },
        backups: backups.length,
        originalPalette: originalPalette ? 'saved' : 'none',
        version: t('mock.version'),
      }),

      readState() {
        requireKeyboard();
        return readState();
      },

      snapshot() {
        requireKeyboard();
        return { rawHex: FX.bytesToHex(config) };
      },

      calibrationAnalyze: ({ before, after, kind }) => analyze(FX.hexToBytes(before), FX.hexToBytes(after), kind),

      calibrationSave(evidence) {
        calibration = { ...deriveCalibration(evidence), measuredAt: new Date().toISOString() };
        return { ...calibration };
      },

      setLighting(patch) {
        requireKeyboard();
        const fields = Object.keys(FIELD_NAMES).filter((f) => patch[f] !== undefined);
        return write(withLighting(patch), t('mock.reason.change', { names: join(fields.map((f) => FIELD_NAMES[f]), ', ') }));
      },

      setSleepTimer: (params) => setByte(params, FX.SLEEP_OFFSET, t('mock.name.sleepTimer'), FX.SLEEP_MAX),

      setKnobMode: (params) => setByte(params, FX.KNOB_OFFSET, t('mock.name.knobMode'), 1),

      setPaletteColour(params) {
        requireKeys(params, ['effectId', 'slot', 'rgb']);
        const { effectId, slot, rgb } = params;
        if (!/^[0-9a-f]{6}$/i.test(rgb)) throw invalidParams(t('mock.needsHex', { name: 'rgb', count: 6 }));
        requireKeyboard();
        if (!calibration) throw bridgeError('not_calibrated', t('mock.notCalibrated'));
        writePalette(withColour(params, rgb), t('mock.reason.palette'));
        try {
          return methods.setLighting({ effectId, color: slot });
        } catch (error) {
          throw bridgeError('colour_not_selected', t('mock.colourNotSelected', { reason: error.message }));
        }
      },

      resetPaletteColour(params) {
        requireKeys(params, ['effectId', 'slot']);
        requireKeyboard();
        const factory = FX.COLORS.find((c) => c.id === params.slot && c.rgb);
        return writePalette(withColour(params, factory ? factory.rgb : ''), t('mock.reason.palette'));
      },

      restorePalette(params) {
        requireKeys(params, []);
        requireKeyboard();
        if (!originalPalette) throw bridgeError('backup_not_found', t('mock.noOriginal'));
        return writePalette(originalPalette, t('mock.reason.paletteRestore'));
      },

      listBackups: () => ({ backups: backups.map(({ bytes, ...rest }) => rest), original: originalReply(), automaticLimit: AUTOMATIC_LIMIT }),

      backUpNow(params) {
        requireKeys(params, []);
        requireKeyboard();
        if (failBackup) throw bridgeError('file_error', t('mock.backupFailed'));
        addBackup(t('mock.reason.manual'), config, { isManual: true });
        return methods.listBackups().backups[0];
      },

      restoreBackup({ id }) {
        requireKeyboard();
        const backup = backups.find((b) => b.id === id);
        if (!backup) throw bridgeError('backup_not_found', t('mock.noBackup'));
        const next = backup.bytes.slice();
        next[FX.OS_MODE_OFFSET] = config[FX.OS_MODE_OFFSET];
        next[FX.CUSTOM_FLAG_OFFSET] = next[FX.EFFECT_OFFSET] === FX.CUSTOM_FLAG_EFFECT ? 1 : 0;
        return write(next, t('mock.reason.restore'));
      },
    };

    // What the firmware does when the user presses Fn + arrow on the keyboard itself.
    function pressFn(arrow) {
      if (!FX.isAdjustable(config[FX.EFFECT_OFFSET])) return;
      const at = FX.slotOffset(base, config[FX.EFFECT_OFFSET]);
      const speed = config[at + 1] >> 4;
      const color = config[at + 1] & 0x0f;
      if (arrow === 'up') config[at] = Math.min(config[at] + 1, MOCK_BRIGHTNESS_MAX);
      if (arrow === 'down') config[at] = Math.max(config[at] - 1, 0);
      if (arrow === 'right') config[at + 1] = (Math.min(speed + 1, FX.SPEED_MAX) << 4) | color;
      if (arrow === 'left') config[at + 1] = (Math.max(speed - 1, 0) << 4) | color;
    }

    // Moves the whole slot table so the same settings sit at the other base: the dump's byte 78
    // is already at full brightness, so reinterpreting it in place would leave nothing to press.
    function setBase(next) {
      if (next === base) return;
      const region = config.slice(58, 100);
      const shifted = next === 64 ? [...region.slice(36), ...region.slice(0, 36)] : [...region.slice(6), ...region.slice(0, 6)];
      config.splice(58, 42, ...shifted);
      base = next;
      calibration = null; // it is a different keyboard now
    }

    return {
      handle(method, params) {
        if (Object.hasOwn(ownMethods, method)) return ownMethods[method](params || {});
        if (Object.hasOwn(wireless.methods, method)) {
          if (Object.keys(params || {}).length > 0) throw bridgeError('invalid_params', t('mock.invalid', { detail: t('mock.takesNoKeys', { method }) }));
          return wireless.methods[method]();
        }
        if (!Object.hasOwn(methods, method)) throw bridgeError('unknown_method', t('mock.noMethod', { method }));
        if (busy) throw bridgeError('busy', t('mock.busy'));
        const before = { ids: new Set(backups.map((b) => b.id)), writes };
        try {
          return methods[method](params || {});
        } finally {
          if (writes > before.writes) cleanUp(before.ids); // well or badly, but over
        }
      },
      pressFn,
      setBase,
      setOsMode: (value) => { config[FX.OS_MODE_OFFSET] = value; }, // as Fn + Q, W, E or R does
      holdKnob: () => { config[FX.KNOB_OFFSET] = config[FX.KNOB_OFFSET] === 1 ? 0 : 1; }, // a long press on the knob
      poke: (offset, value) => { config[offset] = value; },
      methods: () => Object.keys(methods),
      appMethods: () => [...Object.keys(wireless.methods), ...Object.keys(ownMethods)],
      savedSetup: () => setup,
      setLoginAnswer: (value) => { loginAnswer = value; },
      forgetLogin: () => { own.openAtLogin = 'off'; }, // as when it is taken off the list in System Settings
      leaveLoginOn: () => { Object.assign(own, { keepInMenuBar: false, openAtLogin: 'on', isOpenAtLoginWanted: false }); }, // it could not be taken off
      isPageBusy: () => page.isOn,
      hasPageChoices: () => page.hasChoices,
      reopened: () => reopened,
      writes: () => writes,
      receiverWrites: lab.writes,
      setFirmware: lab.setFirmware,
      setCensus: lab.setCensus,
      setBluetoothOutcome: lab.bluetooth.setOutcome,
      bluetoothWrites: lab.bluetooth.writes,
      bluetoothPackets: lab.bluetooth.sent,
      lightingWrites: lab.bluetooth.lightingWrites,
      setFailBackup: (value) => { failBackup = value; },
      setReceiver: (value) => { isReceiverIn = value; },
      setCalibrated: (value) => { calibration = value ? { slotBase: base, brightnessMax: MOCK_BRIGHTNESS_MAX, speedFasterIsHigher: true, measuredAt: new Date().toISOString() } : null; },
      setBackups: (value, more) => { backups.length = 0; original = null; if (value) addOldBackups(more); },
      loseOriginal: () => { keepOriginal(); backups.splice(backups.findIndex((b) => b.id === original.id), 1); },
      setOriginalDamaged: (value) => { isOriginalDamaged = value; },
      hasBackups: () => backups.length > 0,
      savedLanguage: () => language,
      setFailLanguage: (value) => { failLanguage = value; },
      setWireless: wireless.set,
      typeKey() {
        wireless.typeKey();
        lab.bluetooth.noteKey();
      },
      settingsOpened: wireless.settingsOpened,
      accessAsked: wireless.accessAsked,
      access: wireless.access,
      setConnected(value) {
        connected = value;
        if (value) lab.bluetooth.noteCable();
      },
      setModel: (value) => { model = value; },
      setFailVerification: (value) => { failVerification = value; },
      setBusy: (value) => { busy = value; },
      cutCableDuring: (transfer) => { cutAt = transfer; },
      isConnected: () => connected,
      bytes: () => config.slice(),
      paletteBytes: () => palette.slice(),
    };
  }

  function analyze(before, after, kind) {
    const effectId = before[FX.EFFECT_OFFSET];
    const fail = (message) => ({
      ok: false, slotBase: null, offset: null, from: null, to: null, effectId, speedFasterIsHigher: null, message,
    });
    if (effectId < 1 || effectId > FX.SLOT_COUNT) return fail(t('mock.analyze.noSlot'));
    const changed = before.map((_, i) => i).filter((i) => before[i] !== after[i]);
    if (changed.includes(FX.EFFECT_OFFSET)) return fail(t('mock.analyze.effectChanged'));
    if (changed.length === 0) return fail(t('mock.analyze.noChange'));
    if (changed.length !== 1) return fail(t('mock.analyze.manyChanges'));
    const [offset] = changed;
    const inSlot = kind === 'speed' ? 1 : 0;
    const slotBase = FX.SLOT_BASES.find((b) => FX.slotOffset(b, effectId) + inSlot === offset);
    const sameColor = (before[offset] & 0x0f) === (after[offset] & 0x0f);
    if (slotBase === undefined || (kind === 'speed' && !sameColor)) {
      return fail(kind === 'speed' ? t('mock.analyze.notSpeed') : t('mock.analyze.notBrightness'));
    }
    const value = (bytes) => (kind === 'speed' ? bytes[offset] >> 4 : bytes[offset]);
    const from = value(before);
    const to = value(after);
    if (Math.abs(to - from) !== 1) return fail(t('mock.analyze.notOneStep'));
    return {
      ok: true, slotBase, offset, from, to, effectId,
      speedFasterIsHigher: kind === 'speed' ? to > from : null,
      message: kind === 'speed' ? t('mock.analyze.speed', { from, to }) : t('mock.analyze.brightness', { from, to }),
    };
  }

  /* The same conclusions and refusals as the native side: nothing is saved on the page's word. */
  function deriveCalibration(evidence) {
    const names = ['before', 'after', 'maxSnapshot', 'speedBefore', 'speedAfter'];
    const inconclusive = (reason) => bridgeError('calibration_inconclusive', t('mock.inconclusive', { reason }));
    const unknown = Object.keys(evidence).filter((name) => !names.includes(name));
    if (unknown.length > 0) throw invalidParams(t('mock.unknownKeys', { keys: unknown.join(', ') }));
    const dump = (name) => {
      if (!/^[0-9a-f]{256}$/i.test(evidence[name] || '')) throw invalidParams(t('mock.needsHex', { name, count: 256 }));
      const bytes = FX.hexToBytes(evidence[name]);
      if (!FX.trailerOK(bytes)) throw bridgeError('bad_trailer', t('mock.badTrailer'));
      return bytes;
    };

    const before = dump('before');
    const after = dump('after');
    const brightest = dump('maxSnapshot');
    const light = analyze(before, after, 'brightness');
    if (!light.ok) throw inconclusive(light.message);
    if (brightest[FX.EFFECT_OFFSET] !== light.effectId) throw inconclusive(t('mock.effectChangedBetween'));
    const brightnessMax = brightest[light.offset];
    if (brightnessMax < 1 || brightnessMax > 9) throw inconclusive(t('mock.maxOutOfRange', { level: brightnessMax }));
    const seen = Math.max(light.from, light.to);
    if (brightnessMax < seen) throw inconclusive(t('mock.maxBelowSeen', { level: brightnessMax, seen }));

    let speedFasterIsHigher = null;
    if (evidence.speedBefore !== undefined || evidence.speedAfter !== undefined) {
      const speed = analyze(dump('speedBefore'), dump('speedAfter'), 'speed');
      if (!speed.ok) throw inconclusive(t('mock.speedStep', { reason: speed.message }));
      if (speed.slotBase !== light.slotBase) throw inconclusive(t('mock.speedElsewhere'));
      speedFasterIsHigher = speed.speedFasterIsHigher;
    }
    return { slotBase: light.slotBase, brightnessMax, speedFasterIsHigher };
  }

  function createMockBridge() {
    const start = SETUP.fromAddress(window.location.search);
    const keyboard = createMockKeyboard({ isNew: Boolean(start.step) && !start.isComplete });
    return {
      mock: { keyboard, mountPanel: (host) => mountMockPanel(host, keyboard) },
      async call(method, params) {
        await new Promise((resolve) => setTimeout(resolve, MOCK_LATENCY_MS));
        // Copy, like a trip through JSON would.
        return JSON.parse(JSON.stringify(keyboard.handle(method, params)));
      },
    };
  }

  /* ---------- Mock panel (browser only) ---------- */

  const MOCK_LOGIN = [['on', 'mock.panel.login.on'], ['needs_approval', 'mock.panel.login.needs_approval'], ['refused', 'mock.panel.login.refused']];
  const MOCK_ACCESS = [['granted', 'mock.panel.granted'], ['denied', 'mock.panel.denied'], ['not_determined', 'mock.panel.notAsked']];
  // By packet number. The current effect's slot is in 5 for effect 8, the one of the dump.
  const MOCK_PACKETS = [['0,1,5,8', 'mock.panel.withSlot'], ['0,1,9', 'mock.panel.withoutSlot'], ['1,5', 'mock.panel.withoutStart'], ['', 'mock.panel.nothing']];

  function mountMockPanel(host, keyboard) {
    const announce = () => {
      if (window.hi75Event) window.hi75Event({ type: 'connection', connection: keyboard.isConnected() ? 'wired' : 'none' });
    };

    host.innerHTML = `
      <p class="mock-badge" id="mock-badge" data-i18n="mock.panel.badge"></p>
      <details class="mock-panel" id="mock-panel">
        <summary id="mock-toggle" data-i18n="mock.panel.title"></summary>
        <div class="mock-controls">
          <div class="mock-row" role="group" data-i18n-aria-label="mock.panel.keys">
            <button type="button" class="btn" id="mock-fn-up" data-fn="up">Fn + ↑</button>
            <button type="button" class="btn" id="mock-fn-down" data-fn="down">Fn + ↓</button>
            <button type="button" class="btn" id="mock-fn-left" data-fn="left">Fn + ←</button>
            <button type="button" class="btn" id="mock-fn-right" data-fn="right">Fn + →</button>
            <button type="button" class="btn" id="mock-knob" data-i18n="mock.panel.holdKnob"></button>
          </div>
          <button type="button" class="btn" id="mock-cable" data-i18n="mock.panel.unplug"></button>
          <fieldset class="mock-row">
            <legend>Bluetooth</legend>
            <label class="mock-check"><input type="checkbox" id="mock-bluetooth"> <span data-i18n="mock.panel.bluetooth"></span></label>
            <label class="mock-check"><input type="checkbox" id="mock-asleep"> <span data-i18n="mock.panel.asleep"></span></label>
            <button type="button" class="btn" id="mock-type" data-i18n="mock.panel.type"></button>
            <label class="mock-check"><input type="checkbox" id="mock-usb-power"> <span data-i18n="mock.panel.usbPower"></span></label>
          </fieldset>
          <fieldset class="mock-row">
            <legend data-i18n="mock.panel.setup"></legend>
            <button type="button" class="btn" id="mock-first-run" data-i18n="mock.panel.firstRun"></button>
            <label class="mock-check"><input type="checkbox" id="mock-calibrated"> <span data-i18n="mock.panel.isCalibrated"></span></label>
            <label class="mock-check"><input type="checkbox" id="mock-backups"${keyboard.hasBackups() ? ' checked' : ''}> <span data-i18n="mock.panel.hasBackups"></span></label>
            <button type="button" class="btn" id="mock-many-backups" data-i18n="mock.panel.manyBackups"></button>
            <button type="button" class="btn" id="mock-lost-original" data-i18n="mock.panel.lostOriginal"></button>
            <label class="mock-check"><input type="checkbox" id="mock-fail-backup"> <span data-i18n="mock.panel.failBackup"></span></label>
          </fieldset>
          <fieldset class="mock-row">
            <legend data-i18n="mock.panel.receiverLegend"></legend>
            <label class="mock-check"><input type="checkbox" id="mock-receiver"> <span data-i18n="mock.panel.receiverIn"></span></label>
            <label class="mock-check"><input type="checkbox" id="mock-partial"> <span data-i18n="mock.panel.partial"></span></label>
          </fieldset>
          <fieldset class="mock-row">
            <legend data-i18n="mock.panel.firmware"></legend>
            ${MOCK_FIRMWARE.map(([value, key], i) => `<label class="mock-check"><input type="radio" name="mock-firmware" id="mock-firmware-${value}" value="${value}"${i === 0 ? ' checked' : ''}> <span data-i18n="${key}"></span></label>`).join('\n            ')}
          </fieldset>
          <fieldset class="mock-row">
            <legend data-i18n="mock.panel.census"></legend>
            ${MOCK_CENSUS.map(([value, key], i) => `<label class="mock-check"><input type="radio" name="mock-census" id="mock-census-${value}" value="${value}"${i === 0 ? ' checked' : ''}> <span data-i18n="${key}"></span></label>`).join('\n            ')}
          </fieldset>
          <fieldset class="mock-row">
            <legend data-i18n="mock.panel.bluetoothWrite"></legend>
            ${MOCK_BLUETOOTH.map(([value, key], i) => `<label class="mock-check"><input type="radio" name="mock-bluetooth-write" id="mock-bluetooth-write-${value}" value="${value}"${i === 0 ? ' checked' : ''}> <span data-i18n="${key}"></span></label>`).join('\n            ')}
          </fieldset>
          <fieldset class="mock-row">
            <legend data-i18n="mock.panel.access"></legend>
            ${MOCK_ACCESS.map(([value, key]) => `<label class="mock-check"><input type="radio" name="mock-access" id="mock-access-${value}" value="${value}"${value === keyboard.access() ? ' checked' : ''}> <span data-i18n="${key}"></span></label>`).join('\n            ')}
          </fieldset>
          <fieldset class="mock-row">
            <legend data-i18n="mock.panel.login"></legend>
            ${MOCK_LOGIN.map(([value, key], i) => `<label class="mock-check"><input type="radio" name="mock-login" id="mock-login-${value}" value="${value}"${i === 0 ? ' checked' : ''}> <span data-i18n="${key}"></span></label>`).join('\n            ')}
          </fieldset>
          <fieldset class="mock-row">
            <legend data-i18n="mock.panel.packets"></legend>
            ${MOCK_PACKETS.map(([value, key], i) => `<label class="mock-check"><input type="radio" name="mock-packets" id="mock-packets-${i}" value="${value}"${i === 0 ? ' checked' : ''}> <span data-i18n="${key}"></span></label>`).join('\n            ')}
          </fieldset>
          <label class="mock-check"><input type="checkbox" id="mock-fail"> <span data-i18n="mock.panel.fail"></span></label>
          <label class="mock-check"><input type="checkbox" id="mock-model"> <span data-i18n="mock.panel.otherModel"></span></label>
          <label class="mock-check"><input type="checkbox" id="mock-busy"> <span data-i18n="mock.panel.busy"></span></label>
          <fieldset class="mock-row">
            <legend data-i18n="mock.panel.slots"></legend>
            <label class="mock-check"><input type="radio" name="mock-base" id="mock-base-58" value="58" checked> 58</label>
            <label class="mock-check"><input type="radio" name="mock-base" id="mock-base-64" value="64"> 64</label>
          </fieldset>
          <fieldset class="mock-row">
            <legend data-i18n="mock.panel.osMode"></legend>
            ${[...FX.OS_MODES, { id: 9 }].map(({ id, name }) => `<label class="mock-check"><input type="radio" name="mock-os" id="mock-os-${id}" value="${id}"${id === FX.MAC_MODE ? ' checked' : ''}> ${id} ${name || '<span data-i18n="mock.panel.strangeMode"></span>'}</label>`).join('\n            ')}
          </fieldset>
        </div>
      </details>`;

    T.fillStatic(host, T);
    for (const button of host.querySelectorAll('[data-fn]')) {
      button.addEventListener('click', () => keyboard.pressFn(button.dataset.fn));
    }
    host.querySelector('#mock-knob').addEventListener('click', () => keyboard.holdKnob());
    const cable = host.querySelector('#mock-cable');
    cable.addEventListener('click', () => {
      keyboard.setConnected(!keyboard.isConnected());
      cable.setAttribute('data-i18n', keyboard.isConnected() ? 'mock.panel.unplug' : 'mock.panel.plug');
      T.fillStatic(host, T);
      announce();
    });
    host.querySelector('#mock-first-run').addEventListener('click', () => {
      window.location.search = `?lang=${T.language()}&setup=${SETUP.STEPS[0]}`;
    });
    host.querySelector('#mock-calibrated').addEventListener('change', (e) => { keyboard.setCalibrated(e.target.checked); announce(); });
    host.querySelector('#mock-backups').addEventListener('change', (e) => { keyboard.setBackups(e.target.checked); announce(); });
    host.querySelector('#mock-many-backups').addEventListener('click', () => { keyboard.setBackups(true, 110); announce(); });
    host.querySelector('#mock-lost-original').addEventListener('click', () => { if (keyboard.hasBackups()) keyboard.loseOriginal(); announce(); });
    host.querySelector('#mock-fail-backup').addEventListener('change', (e) => keyboard.setFailBackup(e.target.checked));
    host.querySelector('#mock-receiver').addEventListener('change', (e) => { keyboard.setReceiver(e.target.checked); announce(); });
    host.querySelector('#mock-partial').addEventListener('change', (e) => keyboard.setWireless({ isPartial: e.target.checked }));
    for (const radio of host.querySelectorAll('[name="mock-firmware"]')) {
      radio.addEventListener('change', () => keyboard.setFirmware(radio.value));
    }
    for (const radio of host.querySelectorAll('[name="mock-bluetooth-write"]')) {
      radio.addEventListener('change', () => keyboard.setBluetoothOutcome(radio.value));
    }
    for (const radio of host.querySelectorAll('[name="mock-census"]')) {
      radio.addEventListener('change', () => keyboard.setCensus(radio.value));
    }
    // Not announced either: the app finds out by looking.
    const asleep = host.querySelector('#mock-asleep');
    host.querySelector('#mock-bluetooth').addEventListener('change', (e) => keyboard.setWireless({ isOn: e.target.checked }));
    asleep.addEventListener('change', () => keyboard.setWireless({ isAsleep: asleep.checked }));
    host.querySelector('#mock-type').addEventListener('click', () => {
      asleep.checked = false;
      keyboard.typeKey();
    });
    host.querySelector('#mock-usb-power').addEventListener('change', (e) => keyboard.setWireless(e.target.checked ? { percent: 0, flags: 0x11 } : { percent: 87, flags: 0x01 }));
    for (const radio of host.querySelectorAll('[name="mock-access"]')) {
      radio.addEventListener('change', () => keyboard.setWireless({ access: radio.value }));
    }
    for (const radio of host.querySelectorAll('[name="mock-login"]')) {
      radio.addEventListener('change', () => keyboard.setLoginAnswer(radio.value));
    }
    for (const radio of host.querySelectorAll('[name="mock-packets"]')) {
      radio.addEventListener('change', () => keyboard.setWireless({ packets: radio.value.split(',').filter(Boolean).map(Number) }));
    }
    host.querySelector('#mock-fail').addEventListener('change', (e) => keyboard.setFailVerification(e.target.checked));
    host.querySelector('#mock-model').addEventListener('change', (e) => {
      keyboard.setModel(e.target.checked ? 'B7' : FX.SUPPORTED_MODEL);
      announce();
    });
    host.querySelector('#mock-busy').addEventListener('change', (e) => keyboard.setBusy(e.target.checked));
    // Not announced, like the Fn keys above: the page has to notice by itself.
    for (const radio of host.querySelectorAll('[name="mock-os"]')) {
      radio.addEventListener('change', () => keyboard.setOsMode(Number(radio.value)));
    }
    for (const radio of host.querySelectorAll('[name="mock-base"]')) {
      radio.addEventListener('change', () => {
        keyboard.setBase(Number(radio.value));
        announce();
      });
    }
  }

  /* ---------- Pick one ---------- */

  if (inNode) {
    module.exports = { MOCK_CONFIG_HEX, MOCK_FIRMWARE, MOCK_CENSUS, MOCK_BLUETOOTH, LAB_STEPS, createMockKeyboard, createNativeBridge, parseRejection };
  } else {
    const handlers = window.webkit && window.webkit.messageHandlers;
    const handler = handlers && handlers.hi75;
    window.HI75Bridge = handler ? createNativeBridge(handler) : createMockBridge();
  }
})();
