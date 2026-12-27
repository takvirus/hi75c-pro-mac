# Writing settings to the LEOBOG Hi75C Pro over its wireless channel — reading study

Date: 2026-12-26. Reading only: nothing was sent to any keyboard, nothing was cloned, run,
downloaded or installed. Sources were read through `gh api` (raw file contents, issues, PRs,
commits) and a few web searches.

This file goes deeper than `protocol-survey.md` (§5, §6, §9) and `leobog-one-study.md`; it does
not repeat them. Where it corrects them, it says so.

## 0. How to read this file

Marks on every claim:

- **SEEN** — I read the code or text at the cited place.
- **SAID** — someone claims it (a README, a comment, an issue); I read the claim, not a proof.
- **INFERENCE** — my own reasoning from the SEEN/SAID items next to it.

Line numbers refer to the file at the commit named in the table below.

| Tag | Repo @ commit | Device it targets | What it is |
|---|---|---|---|
| OL | `ddolls/OpenLeobog` @ 9c9bc8f | Hi75C Pro | WebHID app, wired + 2.4G |
| CK | `ckieking/leobog-hi75c-pro-webhid` @ c307007 | Hi75C Pro | WebHID app, 2.4G only; OL's wireless code is copied from it (OL commits 14acb9e, 8361d78, f6af9b8 say "aligned with ckieking") |
| KR | `gbetokuon-stack/keyrgb-web` @ e20d0a1 | Hi75C Pro / F75 | web app; source of the bricking warning we started from |
| KL | `SibteProf/keylux` @ f2411f9 | AULA F75 | Rust driver; **origin of the bricking report** |
| AH | `bakiakyol/aula-f75-hub` @ f398da6 (`main`) | AULA F75 | Python driver; only project that configures over **Bluetooth 3554:FA07** |
| AH-mac | same repo @ c084e89 (`port-macos`) | AULA F75 on macOS | macOS port with measured BLE loss |
| CG | `cloudglides/aula-f75-linux` @ 3387dcc | AULA F75 | Ghidra notes on the vendor's `OemDrv.exe` (`docs/PERKEY-AND-DONGLE-NOTES.md`) |
| TB | `trenbolone1122/aula-f75-linux` @ 4f7cebe | AULA F75 | second, independent Ghidra reading of `OemDrv.exe` (`docs/PROTOCOL.md`) |
| F99 | `xx12ek/aula-f99-pro-hub` @ d66ece8 | AULA F99 Pro | hardware-tested 2.4G config writes |
| HB | `tranlong-mechatronics/hi75-battery` @ 913e671 | Hi75C Pro | battery tray tool; only sender of `0xCA` |
| NU | `nuotu/leobog-one-webui` @ 27ca73c | LEOBOG ONE / Hi8 family | web driver with captured vendor traffic |
| FW | `ddolls/Leobog-Hi75C-Pro-Firmware` @ f2ad5fa | Hi75C Pro | static analysis of the vendor firmware updater |

All of these keyboards share one vendor driver family (`OemDrv.exe`, wired `258A:010C`, dongle
`3554:FA09`) — SEEN CG L95-131, TB `docs/PROTOCOL.md` L7-27, and `vitormoreiradesenvolvedor/dragonize`
issue #6 ("18 keyboard entries have a second id and 17 of them share 3554:fa09"). The class that
speaks report `0x13` is `CDev3632`. So AULA F75 findings are evidence about the same protocol, but
**not** proof about Hi75C Pro firmware behaviour. Each section says which device a fact was seen on.

## 1. Short answers

1. **Reads.** One request, then the keyboard sends the whole reply as a burst. No client and not the
   vendor driver ever asks for a single packet; the keyboard ignores the index, count, length and
   sub fields of a `0x44` request. There is no known way to fetch packet N alone.
2. **Writes over the dongle.** Ten 14-byte packets under cmd `0x04`, each echoed back by the keyboard
   as its acknowledgement; bit 7 of byte 2 in the reply means "refused, resend". No commit or save
   command exists. `0x05` is an identity query; `0xCA` is undocumented.
3. **The bricking report** is one incident, on an AULA F75 (not a Hi75C Pro), over the 2.4G dongle:
   a 128-byte block that had **not** been read from that keyboard on that link was written with cmd
   `0x04`. Recovery needed a firmware reflash. It was not caused by packet loss.
4. **Persistence.** Everything that was actually tested on hardware says wireless config writes are
   stored (flash). The "volatile RAM" claim in OpenLeobog has no evidence behind it.
5. **`13 0A …` idle frame** is the keyboard's event channel: payload `[type, a, b, c]`. Type `02` =
   link state, `07` = sent about 1 s after a config write, `05` = battery push (inference from our
   own capture). Battery flags: bit 4 = USB power present, bit 0 = running on battery.
6. **Bluetooth.** The vendor driver deliberately skips the Bluetooth id. One project (AH) used the
   same frames over Bluetooth; its macOS port measured the same loss pattern we see and concluded a
   full read can never complete on macOS.
7. **Recovery paths**: Fn+Esc 3 s, wired restore of a backup, vendor firmware updater (wired),
   third-party ISP tool. Details and sources in §8.

Verdict (full text in §10): **over Bluetooth on macOS a verified read → modify → write → read-back
cycle is not possible today.** Over the cable it is; over the 2.4G dongle it is conditionally.

## 2. Q1 — How multi-packet reads are driven

| # | Claim | Source | Mark |
|---|---|---|---|
| 2.1 | Vendor read (`OemDrv.exe` 0x486500 / 0x4865d0): send `13 cmd 01 00 (sub<<4) 00… sum` **once**, then copy reply data in arrival order until `idx == total-1`; duplicates ignored. | CG L306-309; TB `docs/PROTOCOL.md` L59-63 | SEEN (two independent decompilations) |
| 2.2 | Vendor retry = resend the whole request; "gives up after 2 attempts; there is no speed, interval or offset field". | AH-mac `docs/protocol.md` L61-65; CG L308-309 | SEEN |
| 2.3 | The vendor copies in **arrival order** and never checks the inbound checksum, so a lost packet silently shifts data unless the caller checks `5A A5` at bytes 126-127 (which `GetLED` callers do, up to 5 tries). | CG L191, L306-309 | SEEN |
| 2.4 | CK / OL: one request `encodePacket(cmd, sub, 0)` (count 1, index 0, length 0); replies are stored **by index**; the array survives across 3 attempts (union of retries); idle timeout 350 ms. No per-packet request. | CK `src/protocol/hidClient.ts` L201-311; OL `src/services/wirelessProtocol.ts` L144-195, L281-354 | SEEN |
| 2.5 | AH: same single request; parts merged across attempts (4 on dongle, 15 on Bluetooth), burst end after 0.25 s of silence, waits until all keys are released. | AH `aula/device.py` L115-162 | SEEN |
| 2.6 | NU: "dongle returns the whole block as a burst"; on gaps waits 250 ms, re-requests, keeps only missing indexes; strict mode throws on gaps. | NU `protocol.js` L315-435 | SEEN |
| 2.7 | F99: single request, collect 1.8 s, return what arrived, then check `5A A5`. | F99 `core/aula.py` L604-689 | SEEN |
| 2.8 | The vendor's **web** driver (hub.aulacn.com) sends a zero-filled read request `13 <cmd> 00…00` with count 0 and **no checksum**; the keyboard answers it the same way. | KL PR #22 `dongle/mod.rs` L191-271 (comment: "AULA HUB sends zero-filled read requests, without a checksum") | SEEN (code), SAID (that the web driver does it) |
| 2.9 | "The keyboard ignores the index field of a read request and always resends the whole reply." Also tried and ignored on macOS: other values in total, length, sub and payload ("the keyboard ignores them all for 0x44, and the reply data stays the same"). | AH `docs/protocol.md` L40-41; AH-mac `docs/protocol.md` L52-57 | SAID (measured by that author on an F75 over Bluetooth) |
| 2.10 | Read requests are not checksum-validated by the keyboard (2.8 works without one), and none of byte 2/3/4 selects a packet (2.9). So **no request can fetch packet N alone**. | from 2.1, 2.8, 2.9 | INFERENCE |
| 2.11 | Timeouts in use: 350 ms idle (CK/OL), 250 ms (AH, NU), 1.8 s total (F99), 3 s × 3 (KL PR #22). No source describes a resume. | rows above | SEEN |

Nothing found: a per-packet read, an offset field, or a "continue" command. Searched: the nine
read implementations above (all rows), plus the two decompilation notes' command tables (CG L59-87,
TB L65-78). Positive control: the same reading found the sub nibble selecting a *layer* for
`0x41` (TB L69 "Key matrix, sub = layer"; NU `protocol.js` L863 writes page via the nibble), so a
selector would have been visible if one existed for packets.

## 3. Q2 — The write sequence over the dongle

### 3.1 Vendor algorithm (`CDev3632::AccessData`, 0x486260 / 0x4862f0)

| # | Claim | Source | Mark |
|---|---|---|---|
| 3.1 | Data is split into 14-byte packets: `13 cmd total idx (sub<<4 \| len) data[14] sum`. For the config block: cmd `0x04`, total `0x0A`, nine packets with len `0x0E` and a last one with len `0x02` carrying `5A A5`. | CG L296-297; TB L50-52; KL `docs/PROTOCOL.md` L205-215 (vendor capture `13 04 0a 00 0e 00 03 03 01 …`, `13 04 0a 09 02 5a a5`) | SEEN |
| 3.2 | Before each packet: busy-wait 15 ms (10 ms for live data `0x88`). | CG L298; TB L53 | SEEN |
| 3.3 | Ack: unless `cmd & 0x80` or `cmd == 0x06`, wait for an input report. Up to 20 frames at 1000 ms each: `[0]==FF` → abort; `[2] & 0x80` → NAK ("CRC error"); `[1]==cmd` → OK; TB adds "byte 3 must equal the packet index". | CG L301-304; TB L54-57 | SEEN |
| 3.4 | The ack is the keyboard **echoing the packet back**. | AH `docs/protocol.md` L29-31; CK `tests/protocol.test.ts` L205-217 ("Echo ACK"); NU `protocol.js` L468-478 | SEEN |
| 3.5 | On NAK or timeout: resend the **same packet**, up to 5 times. | CG L305-306; TB L56 | SEEN |
| 3.6 | `ApplySetting` over the dongle refuses when the online flag is 0, sleeps 200 ms before and 50 ms after. Order: read block (`0x44`), check `5A A5`, edit a few fields, write block (`0x04`). | CG L95-131, L191; TB L82-83 | SEEN |
| 3.7 | **No commit / save / flash command exists on either transport.** "Persistence must come from the firmware itself; the research log observed auto-commit about 600 ms after a record write." | CG L272-274 | SEEN (absence in decompiled vtable), SAID (the 600 ms) |
| 3.8 | The frame some apps call "Save", `13 0a 01 00 04 07 …`, is the vendor's `SetOnBoard` (on-board profile select), "which the F75 path never sends". | CG L85-87, L372, L520-521 | SEEN |

### 3.2 What the open-source clients do differently

| Client | Spacing | Ack handling | After last packet | Source | Mark |
|---|---|---|---|---|---|
| CK / OL (Hi75C Pro) | 15 ms | wait echo (`cmd` and index match) 350 ms × 3, then throw `DeviceAsleepError` — **aborts mid-block, no rollback** | 400 ms settle; config is **not** read back (only RGB and keymaps are) | CK `hidClient.ts` L201-311, `useKeyboardDevice.ts` L543-604; OL `wirelessProtocol.ts` L356-398 | SEEN |
| NU (LEOBOG ONE) | 50 ms ("ample margin, prevents MCU mailbox overflow") | collects byte-exact echoes; up to 5 rounds, resending only packets not echoed | 200 ms, then full read-back up to 3 times (300/600 ms apart); a diff in byte 14 alone counts as pass ("device-managed") | NU `protocol.js` L460-517, L875-910 | SEEN |
| AH (F75, removed 2026-11-14 in commit 8271620) | 15 ms | echo wait 1 s, 3 retries, error "not acknowledged (packet N)" | reads wait 0.5 s after a write | AH-mac `aula/device.py` L144-170; AH `docs/protocol.md` L43-45 | SEEN |
| KL PR #22 (F75, withdrawn) | **200 ms** ("official application's conservative configuration queue") | none | 400 ms, read back, "no automatic retry or rollback" | KL PR #22 `dongle/mod.rs` | SEEN |
| F99 (F99 Pro) | 20 ms | none | 50 ms, read back and compare | F99 `core/aula.py` L604-689, L1419-1448 | SEEN |

Conflict to note: F99 writes with sub nibble 1 (`(1<<4)|len`); the vendor capture and both
decompilations use nibble 0 for `0x04`. KL L213-215 says a wrong length byte makes "the firmware
ignore the frame without complaint". Unresolved which firmwares accept which; use nibble 0.

### 3.3 `PSD 0x05` and `0xCA`

| # | Claim | Source | Mark |
|---|---|---|---|
| 3.9 | `0x05` over the dongle is a query that returns a 6-byte identity `03 00 00 00 SS XX`, compared with `Psd=` in the vendor's `KB.ini` to name the product. The vendor calls it the password. Sent once at start-up, after status `0x07` and a 200 ms sleep, up to 5 tries. | CG L82, L334-339; dragonize issue #6 ("the password is the same six bytes the cable answers"); NU `protocol.js` L594-609 | SEEN |
| 3.10 | Request frame is the plain zero-length one: `13 05 01 00 00 … 00 19`. F99 Pro answers `03 00 00 00 01 58`. | CG L322; F99 `docs/PROTOCOL.md` L71-105 | SEEN |
| 3.11 | CK sends it on every sync of a Hi75C Pro on the dongle (`readPsd()` = `readRaw(0x05, 0)`); OL defines it but never calls it. | CK `hidClient.ts` L313-315, `useKeyboardDevice.ts` L192-211; OL `wirelessProtocol.ts` L18, L27 only | SEEN |
| 3.12 | `0x05` is **not** a write-enable or unlock step: no write path in any client or in the vendor code depends on its result. | CG L334-339 (result only feeds `OnNewDongle`) | SEEN |
| 3.13 | `0xCA` appears in exactly one place: HB sends `13 CA 00 00 … sum` (count 0) and accepts a reply whose `[1] & 0x7F == 0x4A`. So it is `0x4A \| 0x80`, a battery read with bit 7 set. | HB `src/hid.rs` L384-416 | SEEN |
| 3.14 | In the vendor protocol bit 7 of a *command* means "no ack expected" (live data), and bit 7 of a *reply* `[1]` means "device rejected the checksum". Why a request with bit 7 still gets a battery reply is not documented anywhere. | CG L301-312; dragonize issue #6 | SEEN (the two meanings), **not found** (the reason) |

### 3.4 Partial writes and packets lost mid-write

| # | Claim | Source | Mark |
|---|---|---|---|
| 3.15 | Every source writes all 128 bytes. No source documents a partial write (fewer than 10 packets, or one packet alone) or what firmware does with one. | all write paths in §3.2 | SEEN (absence) |
| 3.16 | Whether the firmware stores each packet as it arrives or only after packet 9 is **unknown**. The only hint: persistence happens by itself ~600 ms after a write (3.7), and NU resends single packets in later rounds and still gets a consistent read-back. | CG L272-274; NU `protocol.js` L486-507 | INFERENCE: packets land in a RAM copy by index, flash commit follows later |
| 3.17 | If an ack is missing, the vendor resends that packet up to 5 times and then fails; CK/OL throw after 3 tries. In both cases the block is left **half-updated in the keyboard**, with no rollback in any client. | CG L305-306; CK `hidClient.ts` | SEEN |
| 3.18 | CK has a message for writes that were acked but did not stick: `2.4G firmware ignored "<target>" write (wired USB mode may be required)`; it is raised when a keymap read-back differs. So on a Hi75C Pro some tables can be silently ignored over 2.4G. | CK `src/i18n/messages.ts` L268-269, `useKeyboardDevice.ts` L587-601 | SEEN (code), SAID (that it happens) |
| 3.19 | While the keyboard handles config traffic it can drop a key **release** report (the key then auto-repeats until another key is pressed). | AH `docs/protocol.md` L47-57; KL `docs/PROTOCOL.md` L405-418 | SAID (measured on F75) |

## 4. Q3 — Where the bricking report comes from

Chain, read end to end:

1. KR README L112-122 warns that a 2.4G config write "made a keyboard stop accepting keys until
   reflash", without a link. Its reference list (L186-195) names KL and AH. — SEEN
2. AH `aula/device.py` L26-28: "a radio write is known to have left another F75 unable to type
   until its firmware was reflashed". "Another" = not the author's own. — SEEN
3. **Origin: KL `docs/PROTOCOL.md` L225-232, L257-267, L497-500**, first appearing in commit
   ed11865 (2026-09-09). — SEEN

What KL says happened:

| Field | Value | Mark |
|---|---|---|
| Keyboard | AULA F75 (the KL author's own) | SEEN |
| Transport | 2.4G dongle `3554:fa09`, report `0x13` | SEEN |
| Command | `0x04`, whole 128-byte block | SEEN |
| What was written | KL's **wired** constant `PER_KEY_CONFIG`, "to force per-key mode". Not read from the keyboard on that link ("there is no known readback on this link" at that time). Byte 14 was `00`. | SEEN |
| Symptom | "stopped the keyboard typing" | SAID |
| Recovery | "took a firmware reflash". The tool is not named; whether Fn+Esc or a power cycle was tried first is not stated. | SAID |
| KL's explanation | Byte 14 = `00` over the radio "looks a great deal like telling a keyboard on 2.4 GHz that it is plugged in". KL itself adds: "The lesson is not 'use byte 14 = 01 instead'" — the other 114 bytes were never validated either. | SAID (the author's guess, not a proven cause) |

Second incident, soft (KL PR #22 by RWayne93, merged 2026-11-03, withdrawn in PR #24): a correct
same-link read → modify (mode and effect bytes only) → write → read-back cycle, on the KL author's
F75. Result: "several effects didn't match the selected mode, and typing became noticeably
unresponsive … with both wireless and USB. Switching to Keylux static brought responsiveness back"
(PR #22 comment 2026-11-04, issuecomment-6624711326). No reflash needed. KL's conclusion: "Matching
readback bytes do not establish safe field meanings." — SEEN

**Count: 1 hard incident (reflash needed) + 1 soft incident (recovered by changing mode). Both on an
AULA F75, both over the 2.4G dongle, both the same author's keyboard. Zero reports on a Hi75C Pro.
Zero reports over Bluetooth. Neither was caused by lost packets.**

How the zero was established (population and positive control):

- Population: every issue, PR, issue comment and PR review comment of 25 repositories —
  **107 threads + 72 issue comments + 7 review comments = 186 posts**. Produced by dumping
  `gh api --paginate repos/<r>/issues?state=all`, `.../issues/comments` and `.../pulls/comments`
  for each repo into one text file per kind, then
  `cat *.issues.txt | grep -c '^### https://github.com/[^ ]* \['` → 107,
  `cat *.comments.txt | grep -c '#issuecomment'` → 72,
  `cat *.prcomments.txt | grep -c '^### https://github.com'` → 7. (The dump lived in a temporary
  directory and is not kept.)
- Repos: Dahuum/aula-studio, JeremyChooCK/Leobog-Hi75-software, NollieL/SignalRgb_CN_Key,
  Sharky-shark-Blue/openaula-hi75 (issues disabled), SibteProf/keylux, Steiner2/hi75-konfigurator,
  VanKhoiIT/LEOBOG, Zetsukae/leobog-hi75c-pro-patch, bakiakyol/aula-f75-hub,
  charleshuang13/leobog-hi75c-mac, ckieking/leobog-hi75c-pro-webhid, cloudglides/aula-f75-linux,
  ddolls/Leobog-Hi75C-Pro-Firmware, ddolls/OpenLeobog, ddolls/Peripheral-Wireless-Battery,
  gbetokuon-stack/keyrgb-web, khaivn1996/Hi75CProArtemisNativeRGB, lalitmeena04/AULA-F75-Studio,
  not-ayan/openaula, nuotu/leobog-one-webui, scwfyahu/hi75c-pro,
  shybruh/FightingControlCenter-FCC, tranlong-mechatronics/hi75-battery,
  trenbolone1122/aula-f75-linux, x0sman/better-hi75c-pro-driver. GitHub Discussions are off in all.
- Search: `grep -l -i -E 'brick|reflash|re-flash|flash(ed|ing)? (the )?firmware|stopped (typing|working|accepting)|not typing|unresponsive|变砖|刷机|救砖'`
  → hits in 2 files, both `SibteProf_keylux.*` (PR #22 comment and PR #24 body).
- **Positive control**: `grep -l 'typing became noticeably unresponsive'` on the same dump returns
  `SibteProf_keylux.comments.txt` — the search finds the one incident it must find.
- GitHub-wide: `gh search issues` for 16 phrases (`Hi75C brick`, `Hi75 reflash firmware`,
  `Hi75C Pro firmware`, `leobog brick`, `leobog reflash`, `AULA F75 reflash`, `AULA F75 brick`,
  `3554:fa09`, `fa07 keyboard 0x13`, `Hi75C 变砖`, `Hi75C 刷机`, `leobog 固件 无线`,
  `F75 stopped typing dongle`, `SH68F073`, `CDev3632`, `leobog không nhận phím`). Brick phrases: 0
  hits each. Positive control: the same command with `CDev3632` returns 3 issues and `3554:fa09`
  returns 30, so the search works.
- Web: three searches (Leobog Hi75C Pro bricked / AULA F75 bricked after software over 2.4G /
  Hi75 keys not working after driver). No Hi75C Pro report. For the F75 the results describe a
  different failure: boards left unresponsive by a **failed or wrong firmware update**, recovered by
  running the vendor's `Update` file over the cable (r/Epomaker threads, tuxforums). I could not
  open those pages (reddit.com is blocked for the fetch tool, the redlib mirror did not resolve), so
  this is SAID at second hand from search-result summaries only.

Limit of this zero: it covers GitHub and three English web searches. Chinese forums (Bilibili,
Tieba, QQ groups), Discord servers and Facebook groups were not searched.

## 5. Q4 — Flash or volatile over wireless?

| # | Claim | Device, link | Source | Mark |
|---|---|---|---|---|
| 5.1 | "2.4GHz … volatile memory": settings written over the dongle are lost on power-off. Added in one commit (4134cdb, 2026-11-18, "feat(modal): add 2.4GHz wireless volatile memory notice popup") that touches only UI files; no test, capture or measurement accompanies it. | Hi75C Pro, 2.4G | OL `src/components/WirelessWarningModal.tsx` L76-84 | SAID, no evidence |
| 5.2 | The same app logs "successfully saved to keyboard memory via 2.4G" after a wireless config write. | Hi75C Pro, 2.4G | OL `src/services/hardwareSettingsService.ts` L181-189 | SEEN (contradicts 5.1 inside one repo) |
| 5.3 | "Persistence is confirmed. After writing the per-key colours … and power-cycling the keyboard, the custom lighting was still there. The `0x0A` save command was not sent." | F75, 2.4G, Linux hidraw | CG issue #5, comment by murilosalviati 2026-12-15 | SAID (hardware test with power cycle) |
| 5.4 | "Settings made over the cable or 2.4G stay on the keyboard and keep working over Bluetooth." | F75 | TB `README.md` L146-147 | SAID |
| 5.5 | Sleep timer written and then timed on hardware (lights off after 1 and 2 minutes); "right after a write the keyboard is busy saving". | F75, dongle/Bluetooth | AH `docs/protocol.md` L43-44, L102 | SAID |
| 5.6 | 2.4G config write verified by read-back; 9 sleep steps accepted. | F99 Pro, 2.4G | F99 `docs/PROTOCOL.md` L71-105, L133-140 | SAID (hardware) |
| 5.7 | App text treats wireless writes as "actual Flash writes, do not disconnect"; verifies them by read-back. | LEOBOG ONE, 2.4G | NU `app.js` L3994, L4018, L5092 | SAID |
| 5.8 | The one hard incident needed a reflash, i.e. the bad block survived power cycles. | F75, 2.4G | KL L225-232 | INFERENCE from SAID |
| 5.9 | No commit command exists, on any link (3.7). | all | CG L272-274 | SEEN |

Conclusion (INFERENCE): the wireless config write lands in the same non-volatile block as the wired
one. Five independent hardware reports say so; the single opposite claim cites nothing. **For the
Hi75C Pro itself nobody has published a power-cycle test over wireless** — a read-only-from-the-host
way to check it is experiment E6 in §11.

## 6. Q5 — The unsolicited `13 0A …` frame and the battery flags

Frame seen idle on our keyboard over Bluetooth: `13 0A 01 00 04 05 64 01 00 … 8C`
→ cmd `0A`, 1 packet, index 0, length 4, payload `05 64 01 00`.

| # | Claim | Source | Mark |
|---|---|---|---|
| 6.1 | The vendor's `ServiceThread_3632` reads input reports continuously; a frame `13 0A .. .. .. 02 <v>` sets the online flag to `v`; every other frame goes to the ack queue. | CG L341-346 | SEEN |
| 6.2 | The dongle watcher waits for `[1]==0A && [6]==01` when the keyboard is not linked. | CG L334-336 | SEEN |
| 6.3 | LEOBOG ONE: cmd `0x0a` pushes arrive on sleep, wake and connect (type `02`: next byte 0 = asleep, 1 = awake), and about 1 s after a settings write a frame `0a 01 00 04 07 00…` arrives. | NU `protocol.js` L160-214 | SEEN (comments citing captures) |
| 6.4 | The wired side has the same thing: "about a second after a write the keyboard sends an 8-byte input report `06 0a 07 00 …` (meaning unknown)". | AH `docs/protocol.md` L266-267 | SAID |
| 6.5 | So the payload is `[type, a, b, c]` with type `02` = link state and type `07` = "config was just stored" (it follows writes by ~1 s on both links, and 3.7 puts the auto-commit at ~600 ms). | from 6.1-6.4 | INFERENCE |
| 6.6 | Type `05` with `64 01` is a battery push: the two bytes are identical to the `0x4A` read reply on the same keyboard (`13 4A 01 00 02 64 01 … C5`). No source documents type `05`. | our capture + CK `tests/protocol.test.ts` L24-28 (same reply bytes on another Hi75C Pro) | INFERENCE |
| 6.7 | As a *command*, `0x0A` is `SetOnBoard` (1 byte) and `0x4A` is `GetOnBoard`; the open-source world reuses `0x4A` as the battery read because its 2-byte reply is `percent, flags`. | CG L59-87; TB L76; AH L70 | SEEN |
| 6.8 | Battery flags byte: bit 4 (`0x10`) = USB power present / charging; bit 0 (`0x01`) set when running on battery alone. | F99 `docs/PROTOCOL.md` L58-67 (hardware-tested); HB `src/hid.rs` L384-416 (`resp[6] & 0x10`) | SEEN (code), SAID (the meaning) |
| 6.9 | So `64 01` = 100 %, on battery, not charging. | from 6.8 | INFERENCE |
| 6.10 | Caveats: over the dongle the `0x4A` answer "may be cached by the dongle (unreliable)"; on wired USB the Hi75C Pro "returns 0 for pct while charging"; with the cable plugged in the dongle stops answering. | NU `app.js` L803-804; HB `src/hid.rs` L183-184, L356-366; F99 `docs/PROTOCOL.md` L21 | SAID |

Not found: any document for event types other than `02` and `07`; the meaning of the third and
fourth payload bytes; bits other than 0 and 4 of the flags byte. Searched: CG, TB, AH, KL, NU, F99,
HB, CK, OL (the files in the table of §0). Positive control: the same files do document type `02`
(CG L341-346) and type `07` (NU L160-214).

## 7. Q6 — Bluetooth specifically

### 7.1 Who has ever used report `0x13` over Bluetooth

| # | Claim | Source | Mark |
|---|---|---|---|
| 7.1 | The vendor driver **skips** Bluetooth: device paths containing `pid&fa07` are skipped by the dongle classifier; its device files list only `258A:010C` and `3554:FA09`. | CG L103; AH-mac `docs/protocol.md` L61-63 | SEEN |
| 7.2 | AH is the only project that configured a keyboard over Bluetooth `3554:FA07`, from Linux through uhid: "Bluetooth verified: effects, per-key colors, remapping, status" (release 0.2.0). So config **writes over BLE have worked on an AULA F75 from Linux**. | AH `docs/protocol.md` L14; AH `CHANGELOG.md` L92 | SAID |
| 7.3 | AH later removed all wireless writes (commit 8271620, 2026-11-14), citing packet loss and the KL incident — not an incident of its own. Its three issues contain no brick report. | AH `aula/device.py` L26-32; issues #1-#3 | SEEN |
| 7.4 | TB (F75, Bluetooth id `3554:fa08`): "On hardware only one packet of each multi-packet reply arrives and config traffic disrupts typing … so f75-studio treats Bluetooth as view-only." | TB `docs/PROTOCOL.md` L18-22 | SAID |
| 7.5 | HB opens `0xFA07` as well as `0xFA09` and sends its `13 CA …` battery request there. | HB `src/hid.rs` L222-228 | SEEN |
| 7.6 | The Hi75C Pro firmware advertises as `LB Hi75C Pro 3.0` / `LB Hi75C Pro 5.0`. No analysis of the radio module's firmware exists; the module type "0x3632" is only the driver's name for it. | FW `README.md` L16, L119-121; CG L103 | SEEN |
| 7.7 | No vendor document for configuration over Bluetooth was found. Searched: CG and TB (both list everything `OemDrv.exe` does), FW, the 25 repos of §4, `gh search issues "fa07 keyboard 0x13"` (0 hits; control `3554:fa09` → 30 hits). | — | SEEN (absence) |

This corrects `protocol-survey.md` §6 ("No repo contains any BLE command"): AH does.

### 7.2 The packet loss — measurements

| Who | Host | 10-packet `0x44` reply: what arrives | Source | Mark |
|---|---|---|---|---|
| us | macOS, Hi75C Pro | {0,1,5,8}, {0,1,5,9}, {0,1,4,8}; ~15 ms apart; 2, 3, 6, 7 never | local probe logs | SEEN |
| AH-mac | macOS 27.0.1, Apple silicon, F75 | "the first two packets arrive, then about one in four, roughly 15 ms apart (the Bluetooth connection interval). Packets 0, 1, 5 and 9 arrive nearly every time; over hundreds of attempts 4 and 7 came a few times (about 1 %) and 3 never did" | AH-mac `docs/protocol.md` L47-51 | SAID |
| AH | Linux uhid, F75 | "the first three arrive, then roughly every other one is dropped, depending on timing (the keyboard sends faster than the radio link carries)"; random 0-50 ms delay per attempt spreads the losses, so up to 15 merged attempts complete a read | AH `docs/protocol.md` L36-45 | SAID |
| TB | Linux, F75 | "only one packet of each multi-packet reply arrives" | TB `docs/PROTOCOL.md` L19-20 | SAID |

What AH-mac tried on macOS without moving the losses (L52-58): a random delay; a fixed delay of
0-10 ms after a single-packet reply; a second request 0-80 ms after the first ("both get answered,
with the same losses"); other values in the request's total, length, sub and payload fields; and
polling `get_input_report` ("only returns the latest packet"). The Bluetooth report descriptor has
no Feature reports. Single-packet replies such as `0x4A` arrive "with an occasional loss". — SAID

### 7.3 Why ten become four — a model that fits all four measurements (INFERENCE)

Assume the keyboard's radio module has a **two-deep outgoing queue that drops new packets when
full**, the MCU pushes the ten packets about 3.75 ms apart, and the link delivers **one
notification per connection event**:

| Connection interval | Predicted arrivals | Observed |
|---|---|---|
| 15 ms (macOS) | 0 and 1 enter the queue; 2 and 3 are dropped; each event frees one slot for whichever packet comes next → 0, 1, {4 or 5}, {8 or 9} | us and AH-mac: exactly this |
| 7.5-11.25 ms (typical Linux HID) | 0, 1, then about every second packet | AH: "first three arrive, then roughly every other one" |

Consequences, if the model holds:

- The losses happen **inside the keyboard** before anything is sent, so nothing the host does to
  one request can recover packets 2 and 3 on a 15 ms interval. This agrees with every negative
  result in §7.2.
- Bluetooth LE itself does not lose data on the air (link-layer CRC and retransmission), so
  host → keyboard packets are not affected by this mechanism. AH says the same from measurement:
  "Writes are unaffected: each packet is acknowledged before the next one is sent" (L44-45, SAID).
- Over many reads the reachable set on macOS is packets {0, 1, 4, 5, 8, 9} = bytes 0-27, 56-83,
  112-127 = **72 of 128 bytes**; packets 2, 3, 6, 7 = bytes 28-55 and 84-111 = **56 bytes are
  unreadable** (14 bytes per packet; `for p in 0 1 4 5 8 9: bytes p*14 … min(p*14+13, 127)`).
- The connection interval is requested by the keyboard and granted by macOS; an app cannot set it.

The model is untested. Experiment E2 (index census) and E7 (air capture) in §11 would confirm or
kill it. Web search for a general macOS explanation found only related reports (Apple Developer
Forums threads 845711 "macOS grants half the connection-event airtime that iOS does" and 796428;
Nordic DevZone 77748 "on macOS it only receives 1 per interval"); the pages returned HTTP 429 / 403
to the fetch tool, so they were not read — SAID at second hand, from search summaries only.

### 7.4 What Bluetooth can read today

Packet → config byte mapping (14 bytes per packet): pkt 0 = cfg[0..13], pkt 1 = cfg[14..27],
pkt 4 = cfg[56..69], pkt 5 = cfg[70..83], pkt 8 = cfg[112..125], pkt 9 = cfg[126..127] (`5A A5`).

- Packets 0 and 1 always arrive. They hold debounce (cfg[3]), effect (cfg[10]), the link flag
  (cfg[14]), Win lock (cfg[15]), sleep timer (cfg[24]), knob mode (cfg[26]) and OS mode (cfg[27]).
  So the settings that matter are **readable** over Bluetooth right now. — SEEN in our logs
- The link flag cfg[14] reads `02` in our Bluetooth capture (packet 1 starts `02`). It is `00` on
  the cable and `01` on the dongle (KL L250-256; AH L249; NU `protocol.js` L642). So `02` =
  Bluetooth. — INFERENCE (three values on three links)
- The effect table lives at cfg[58 + 2·(id−1)]: effects 1-13 are in packets 4-5 (sometimes
  readable), effects 14 and up are in packets 6-7 (never readable).

## 8. Q7 — Recovery paths

| # | Path | What it restores | Source | Mark |
|---|---|---|---|---|
| R1 | Hold **Fn+Esc** 3 s (key code `07 00 00 04` on the Fn layer). Works without a host. | Factory settings from the firmware's own image | vendor manual (see `leobog-one-study.md` S2); Zetsukae README L81; AH `docs/protocol.md` L212, README L340; NU `app.js` L286 | SAID — nobody states it rescues a keyboard that "stopped typing"; KL does not say whether it was tried |
| R2 | Change mode / reselect an effect | Fixed the soft incident (sluggish typing after PR #22 write) | KL PR #22 comment 2026-11-04 | SAID |
| R3 | Wired restore of a saved 128-byte block (cmd `0x04` feature report; read back with `0x84`) | The config block | KR `restore-config.py`; AH `aula restore`; wired writes verified by read-back after ~0.4 s (AH L261-262) | SEEN (code) — needs the keyboard to still enumerate on USB |
| R4 | App-level "restore factory" over the cable: firmware factory image for config + keymap pages; byte 14 and byte 25 kept from the live device | Config + four keymap pages | NU `app.js` L460-462, L5023-5046 | SEEN (LEOBOG ONE; not Hi75C Pro) |
| R5 | Vendor firmware updater `LB Hi75C Pro 3.0-20250523.exe`: wired only (`258A:010C`), enters the ISP bootloader (`0603:1020`), erases, writes 30 × 2048 bytes, verifies by read-back, reboots. Block 0's first byte is masked until the end so an interrupted flash stays in the bootloader. Bootloader reports a remaining flash-cycle count of 8 at most. | Whole firmware | FW `README.md` L74-104, `analysis/updater_hid_protocol.txt` L44-70 | SEEN (static analysis by a third party) — Windows program; warranty excludes flashing (`leobog-one-study.md`) |
| R6 | For the F75: run the vendor `Update` file over the cable, radio off, switch in the middle | Whole firmware | web search summaries of r/Epomaker threads (pages not readable, §4) | SAID at second hand |
| R7 | Third-party ISP tool (`sinowealth-kb-tool`): a user reports full read **and write** of a Hi75C Pro's firmware on Windows and posted dumps | Whole firmware, from a dump | `karstx/sinowisp` issue #130 (2026-06-12) | SAID |
| R8 | Wireless reset cmd `0x06` (1 byte, no ack) / wired reset `0x11` | Unknown extent | CG L59-87; TB L73, L162; AH L67 "Factory reset (untested)"; TB PR #7 "No settings writes or resets were tested on a physical keyboard" | SEEN in the vendor code, **never tested by anyone in the open** — not a recovery path to rely on, and on the never-send list |

Conflict: FW says the MCU is SinoWealth `SH68F073` (from the updater's string); sinowisp #130 says
`SH68F90A`, IC label `BYK916`, for the same USB id. Both SAID. It matters only for R7.

What recovery needs to work (INFERENCE): R3-R7 all need the **cable**. The KL incident is exactly
the case where the cable path survived (a reflash over USB worked) while typing did not. So the
real safety net is: a wired backup of the config block and the keymap pages taken **before** any
write, plus access to a Windows machine for R5.

## 9. Things this study could not find

| Not found | Searched | Positive control |
|---|---|---|
| Any report of a bricked Hi75C Pro | §4 (186 posts in 25 repos, 16 GitHub searches, 3 web searches) | the KL incident and `CDev3632` (3 hits) are found by the same searches |
| Any documentation of config over Bluetooth by the vendor | CG, TB (complete `OemDrv.exe` command tables), FW | both document the dongle path in detail |
| A per-packet read or a resume | §2 | sub-nibble layer selection is found |
| What firmware does with a partial 10-packet write | every write path in §3.2 | — (nobody documents it; absence only) |
| The meaning of `0xCA` | HB (only sender), CG, TB, AH, KL, NU, F99 | `0x4A` is documented in all of them |
| Event types other than `02` and `07` on `0x0A` | §6 | types `02`, `07` are found |
| A power-cycle persistence test on a Hi75C Pro over wireless | CK, OL, HB, 25-repo dump | the F75 test (CG issue #5) is found |
| The radio module's own behaviour (queue depth, connection parameters) | FW (MCU firmware only) | — |

Walls met and not bypassed: reddit.com (blocked for the fetch tool), a redlib mirror (DNS failure),
developer.apple.com forums (HTTP 429), devzone.nordicsemi.com (HTTP 403).

## 10. (a) Verdict

**Is a verified read → modify → write → read-back cycle possible over this channel?**

**Over Bluetooth on macOS: no, not today.**

1. A verified cycle needs the complete 128-byte block twice: once to build the block to write, once
   to check it. On macOS only 72 of the 128 bytes can ever be read (§7.3); bytes 28-55 and 84-111
   never arrive, and no request can ask for them (§2).
2. Filling the 56 missing bytes from a wired read is precisely the construction behind the one
   known hard failure: a block that did not come from that link (§4). Byte 14 already differs
   across the three links (`00` / `01` / `02`), and nobody has shown that it is the only byte.
3. The write half would probably go through — each packet is echoed, single-packet replies arrive,
   and AH did it on an F75 from Linux (§7.1) — but "probably" is the whole problem: a lost echo
   leaves a half-updated block with no rollback (3.17), and the read-back cannot prove the result.
4. The vendor never does this. Its driver skips the Bluetooth id (7.1).

**Conditions under which it becomes possible:**

| Link | Verdict | Conditions |
|---|---|---|
| USB cable | Yes | Already the vendor's main path. Read `0x84`, check `5A A5`, change only bytes with known meaning, write `0x04`, read back after ≥0.4 s. |
| 2.4G dongle | Conditionally yes | (1) a complete same-link read with `5A A5` and all ten indexes, twice, identical; (2) change only known bytes, keep byte 14 and everything else as read; (3) nibble 0, raw length, 15 ms or more between packets; (4) wait for the echo of each packet, resend that packet on NAK or timeout, stop on a second failure; (5) all keys released, 0.4 s idle before; (6) full read-back after ≥0.5 s; (7) a wired backup of config and keymaps taken first. This is what the vendor driver does and what CK/OL do on Hi75C Pro hardware, minus their gaps (CK/OL do not read the config back). The soft incident (§4) shows that even then a *wrong value in a known-looking byte* can misbehave, so the first write should change exactly one well-understood byte. |
| Bluetooth, Linux host | Conditionally | Same as dongle; AH completed reads with up to 15 jittered attempts. Not our platform. |
| Bluetooth, macOS | No | Would need either a complete read (a different connection interval — not under an app's control) or proof, from experiments E2, E5 and E6 below, that (a) wired and Bluetooth blocks differ **only** in byte 14 on this keyboard and (b) the firmware stores packets by index so that unread bytes can be trusted from the wired read. Even then the read-back covers 72 of 128 bytes; that is a *partially* verified cycle, never a verified one. |

**Practical consequence.** The three settings in question — sleep timer cfg[24], debounce cfg[3],
knob mode cfg[26] — sit in packets 0-1, so they can be *shown* over Bluetooth today. *Changing* them
belongs on the cable, where a full read-back exists; they are stored in the keyboard and apply on
every link afterwards (5.4, SAID for the F75; to be confirmed for the Hi75C Pro by E6).

## 11. (b) Read-only experiments, in order

Rules for all of them: one request at a time; send only when all keys are up and nothing was typed
for 0.4 s (3.19); at least 0.5 s between requests; stop at the first frame that does not match the
expectation. If a key starts repeating, press any other key (3.19).

Every frame below has zero payload length. Checksums are `sum(bytes 0..18) & 0xFF`; reproduce with
`python3 -c "f=[0x13,CMD,1,0,0]+[0]*14; print(' '.join('%02X'%b for b in f+[sum(f)&255]))"`.

| # | What | Frame sent | Settles | Why it is believed harmless |
|---|---|---|---|---|
| E1 | Passive listen, 10 minutes: idle, press keys, let it sleep, wake it, plug and unplug USB power, change effect and brightness with the Fn shortcuts | **none** | Event types on `13 0A` (§6): which actions produce `02`, `05`, `07`; whether flags bit 4 turns on with USB power | Nothing is sent. |
| E2 | Index census: the config read, 200 times, logging index and arrival time of every reply | `13 44 01 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 58` | The queue model of §7.3 (prediction: only indexes 0, 1, 4, 5, 8, 9 ever; four arrivals 15 ms apart); stability of cfg[14] = `02` and of packets 0-1 | Already sent to this keyboard several times with normal replies. It is the vendor's own `GetLED` frame (CG L323); the keyboard ignores every field of it except the command (2.9). |
| E3 | Battery read with and without USB power attached | `13 4A 01 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 5E` | Flags bits (6.8) on this keyboard; whether type-`05` pushes carry the same two bytes | Already sent to this keyboard (reply `64 01`). Vendor `GetOnBoard` read frame (CG L521: "read it only"). |
| E4 | Three-link comparison of the config block, same keyboard, same settings, within a minute: cable read (`0x84`, the path the app already uses), dongle read (frame of E2 on `3554:FA09`), Bluetooth read (E2) | cable: the existing wired read; dongle and Bluetooth: frame of E2 | Whether byte 14 is the **only** byte that differs between links (the key question behind the bricking report), and whether a complete 128-byte read works on the dongle under macOS | All three are reads that existing tools perform routinely: wired `0x84` (already done on this keyboard), dongle `0x44` (CK/OL on Hi75C Pro at every sync). Note: with the cable plugged in the dongle does not answer (6.10), so do the links one after another. |
| E5 | Longer bursts: palette read, then keymap layer 0 read, 20 times each | `13 49 01 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 5D` then `13 41 01 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 55` | Second test of the queue model on 35- and 37-packet replies (prediction: 0, 1, then every 4th); which keymap bytes are visible over Bluetooth | Vendor read frames `GetLedRgbTab` and `GetMatrix` (CG L59-87, L317-330); CK sends both to a Hi75C Pro on every sync. More traffic than E2, so more chance of a dropped key release — keep hands off the keys. |
| E6 | Persistence without any host write: on Bluetooth, read (E2); change brightness or effect with the keyboard's own Fn shortcut; wait for a `13 0A 01 00 04 07 …` event; read (E2); switch the keyboard off and on; read (E2) | frame of E2 only | Whether a config change made while on Bluetooth is stored across power-off on a Hi75C Pro (§5), and whether event type `07` means "stored" (6.5) | The change is made by the keyboard's own firmware shortcut, not by the host. The host only repeats E2. Brightness and effects 1-13 are in packets 0 and 4-5, which arrive. |
| E7 | Air capture of one E2 exchange with Apple's PacketLogger (Additional Tools for Xcode): record the LE connection interval and count the notifications actually transmitted | frame of E2 | Whether packets 2, 3, 6, 7 are never transmitted (dropped in the keyboard, model of §7.3) or transmitted and dropped by macOS | A passive host-side log of the Bluetooth controller; the only frame sent is E2. |
| E8 (optional) | Status, then identity | `13 07 01 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 1B` then `13 05 01 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 19` | Whether this firmware answers the vendor's start-up queries over Bluetooth; the 6-byte identity (expect `03 00 00 00 SS A3`) | Both are the exact frames the vendor sends at every start on the dongle (CG L321-322, L334-339); `0x05` is also sent to Hi75C Pro by CK at every sync. **Caveats**: neither has ever been reported over Bluetooth by anyone; `0x05` has no `0x40` read bit, so its harmlessness rests on the vendor code and CK, not on the numbering; AH puts `0x07` on its refuse list as "not needed". Nothing in the write decision depends on them — skip unless the identity is needed. |

Order of value: E4 (does only byte 14 differ?) and E2 + E7 (is the loss fixed and where?) decide the
verdict of §10. E6 decides §5 for this model. E1, E3 complete §6.

## 12. (c) What must never be sent

Over the wireless report `0x13`, on Bluetooth or the dongle:

| Never | Why | Source |
|---|---|---|
| `13 06 …` (cmd `0x06`) | Vendor `ResetDevice`: 1 byte, **no ack**, never tested by anyone in the open. Note the trap: wired `0x06` is per-key colours, wireless `0x06` is reset. | CG L59-87; TB L73; AH L67, L268-269 |
| `13 0A …` as a host frame (incl. `13 0a 01 00 04 07 …`) | It is `SetOnBoard`, not "save"; the vendor never sends it on this family. Only the keyboard sends `0A` frames. | CG L85-87, L520-521 |
| `13 04 …` (config write) over Bluetooth | §10 | — |
| `13 01`, `13 02`, `13 03`, `13 09` (keymap, per-key, macro, palette writes) over Bluetooth | Same loss on read-back; a broken keymap is the "stops typing" case. CK reports some of these are silently ignored on Hi75C Pro even over 2.4G (3.18). | §3, §7 |
| Any config block that was not read, complete and `5A A5`-checked, from the **same keyboard on the same link** — in particular a wired block, a block from another keyboard, a default from a file, a zero-filled block, a block assembled from partial reads | The one hard incident. OL even falls back to `new Uint8Array(128)` when its read fails (OL `hardwareSettingsService.ts` L165-170) — do not copy that. | KL L225-267 |
| A changed cfg[14] (link flag) or cfg[25] | Device-managed link flag; cfg[25] is a firmware tag on the LEOBOG ONE family | KL L250-260; NU `protocol.js` L894-897, `app.js` L462, L5038-5039 |
| Sleep value 0 ("never") or a value outside 2, 3, 4, 6, 8, 10, 20, 30, 40 | "the old keyboard ran like this for ~39 h"; firmware "only recognises these 9 steps" (F99 Pro) | AH `aula/device.py` L293-296; F99 `docs/PROTOCOL.md` L133-140; TB L164-168 |
| `13 0B …`, `13 8E …`, `13 88 …` | Screen parameters, light-bar music, live frames: not needed, not acked, starve the key scan | CG L59-87; AH `aula/device.py` L18-20, L33 |
| `13 CA …` and any command not in the vendor table; any sweep over command numbers | `0xCA` is undocumented (3.13-3.14). Firmware code is readable at several commands, so a sweep can hit something destructive. | HB L384-416; KL L488-512 |
| A write with sub nibble ≠ 0 or a biased length byte | Conflicting conventions between firmwares (§3.2) | KL L213-215; F99 `core/aula.py` L604-689 |
| Anything while a key is held, or a second request before the first burst ended | Dropped key releases; corrupt or truncated reads while busy | AH L47-57; KL L405-418 |

Over the cable (already in `protocol-survey.md` §9, repeated because recovery depends on the cable
staying healthy): feature report `05 75 00 00 00 00` (jumps into the ISP bootloader — FW README
L76-86); wired reset `0x11`; wired `0x88`, `0x8b`, `0x8e`, `0x91` and writes in `0x81`, `0x89`,
`0x9d-0xa2` (firmware area — AH L268-269, KL L488-512); the vendor "Upgrade" button.
