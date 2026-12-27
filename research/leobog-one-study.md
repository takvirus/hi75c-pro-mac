# LEOBOG ONE study — what the vendor's Windows program does, and what is worth applying to our macOS Hi75C Pro app

Date: 2026-12-26. Read-only web research. Nothing was installed, run, or sent to a keyboard.
The LEOBOG ONE installer was **not** downloaded or unpacked (by instruction), so the program itself was never seen first-hand.
Everything about its screens comes from (a) the vendor's manual and site, (b) third parties who installed it and published
its string table / device profile / captures, and (c) reviewers.

Marks used on every claim:

- **OFFICIAL** — vendor page or vendor manual.
- **TP-SEEN** — a third party shows it (review with screenshots; a repo that publishes data converted from the vendor's own files).
- **TP-SAID** — a third party states it, no artefact shown.
- **INFERENCE** — mine.

"cfg[n]" = offset n in the 128-byte config block, same convention as `protocol-survey.md`.

---

## 1. What was and was not reachable

### 1.1 Reached and read

| # | Source | What it gave | Mark |
|---|---|---|---|
| S1 | https://www.leobog.com/ and /en/ (nav), https://www.leobog.com/drive/ , https://www.leobog.com/web-driven/ , https://www.leobog.com/en/service-and-support/ | Driver list (16 entries), web-driver list (7 entries), manual list (23 entries) | OFFICIAL |
| S2 | **Hi75C PRO user manual**, 16 pages, Chinese + English. Path: `leobog.com/en/hi75c-pro-manual/` → QR image `wp-content/uploads/2025/07/Hi75C-PRO.jpg` → `https://book.yunzhan365.com/rmqab/uhvx/mobile/index.html`. All 16 page images were viewed (pages 2–6 Chinese, 9–13 English carry the content; 1, 7–8, 14–16 are cover / warranty / back cover) | Features, the 17 effect names, full Fn table, per-OS F-row tables, knob table, hold-Fn indicator | OFFICIAL |
| S3 | `Zetsukae/leobog-hi75c-pro-patch` (README, PROTOCOL.md, installer `.iss`, `tools/add_languages.py`, `installer/Text/de/text.xml`) | The **tag list of LEOBOG ONE's own UI string file** (229 tags, count from `re.findall(r'<(tc_\w+)>…')` on the de file) with translations; how v2.0 treats the Hi75C Pro; app folder layout | TP-SEEN (strings), TP-SAID (behaviour) |
| S4 | `nuotu/leobog-one-webui` (`data/models/hi75c-pro.js`, `data/registry.js`, other model files, `app.js`, `protocol.js`, `index.html`), AGPL-3.0, pushed 2026-11-21 | A WebHID clone of LEOBOG ONE. Its model files are generated from the vendor **KB.ini** device profiles ("由 tools/kbini_to_json.py 生成"), including one named **"Hi75C Pro Keyboard"**: effect table with Chinese names and per-effect capability flags, default Fn layer, key rectangles, profile "gates". Its `app.js` maps settings to cfg bytes and cites captures of the official driver and `OemDrv.exe` offsets. The author's test board appears to be a Hi8 (factory data "从 fw/hi8/hi8_fw_backup.hex 提取") | TP-SEEN (KB.ini data), TP-SAID (byte meanings; **not verified on A3**) |
| S5 | `JeremyChooCK/Leobog-Hi75-software` README (Hi75 / Hi75 RGB, model 0x9B / 0xA2) | Feature list of a second LEOBOG ONE replacement; command table incl. macros `0x05`, keymap pages 0–3, debounce byte | TP-SAID |
| S6 | `RaahilRussell/leobog-hi75c-pro-knob` README (Hi75C Pro only) | "Hi75C Studio" feature list; the Mac-mode remap caveat; knob has four LEDs | TP-SAID |
| S7 | `ddolls/Leobog-Hi75C-Pro-Firmware` README | Official firmware updater name/date, bootloader-entry command, USB descriptors, bcdDevice | TP-SAID (disassembly) |
| S8 | `scwfyahu/hi75c-pro` (README, FEATURES.md, ANALYSIS.md, `app.c` effect table, `board.h`) | Independent effect-id list for the Hi75C Pro; states it was **not** tested on a real keyboard | TP-SAID |
| S9 | `Steiner2/hi75-konfigurator` README + `keycodes.js` (Hi75 0x9B) | Names of keyboard-function codes; states its effect list comes from the LEOBOG ONE device description | TP-SAID |
| S10 | https://custom-drive.nerdy-nest.com/hi75c/ | A shop's free third-party WebHID driver for the Hi75C (non-Pro): tabs, limits it admits | TP-SAID |
| S11 | Reviews of the **Hi75** (non-C) software: https://aphnetworks.com/reviews/leobog-hi75/2 , https://www.slashgear.com/1729985/leobog-hi75-viral-mechanical-keyboard-test , https://www.laptopmag.com/laptops/keyboards-mice/epomaker-x-leobog-hi75-keyboard-review-a-budget-keyboard-never-sounded-so-good | UX praise and complaints | TP-SEEN (SlashGear has a screenshot caption), TP-SAID (others) |
| S12 | https://forum.signalrgb.com/t/leobog-hi75c-pro/8907 , https://www.igeekphone.com/leobog-hi75c-pro-review-… | Hi75C Pro ≠ Hi75 for third-party tools; nothing on LEOBOG ONE | TP-SAID |
| S13 | https://hia.leobog.com/ (landing text only) | An official WebHID driver exists, for the Hi87 Pro | OFFICIAL |
| S14 | Small README greps: `x0sman/better-hi75c-pro-driver`, `tranlong-mechatronics/hi75-battery`, `ddolls/Peripheral-Wireless-Battery` | "close LEOBOG ONE first"; battery telemetry hints | TP-SAID |

### 1.2 Not reached / not done

- **The LEOBOG ONE installer and its files** (`Text\en\text.xml`, `Dev\kb\…\KB.ini`, `OemDrv.exe`). Not downloaded by instruction. Consequence: the *English* UI wording was never seen directly; section 3's "LEOBOG ONE English" column is reconstructed (see there).
- **manuals.plus** pages for the Hi75C Pro: HTTP 403 to the fetcher; not retried another way. A search snippet from it names an installer "LEOBOG ONE Setup v2.0 20250527.exe" and "10 additional music rhythm lighting effects"; both unverified.
- **No screenshot or video of LEOBOG ONE running with a Hi75C Pro** was found. All "screen" descriptions are for the Hi75 or come from the string table.
- **Reddit**: two searches returned no thread; none read.
- **Nerdy Nest's page script** and the **official web-driver scripts** (`hia.leobog.com/assets/index-*.js`, `leobog.driveall.cn`) were not read: those official pages are for other models (see 2.9).
- Process notes: public repo text was read with `gh api` to stdout. One fetched source file (`app.js` of S4) was written to the session scratchpad by mistake and deleted in the next command; nothing else was saved. The manual's QR code was decoded in the browser pane (`BarcodeDetector`), and page images were viewed, not saved.

### 1.3 Searches run (web search tool, 6 queries)

1. `LEOBOG ONE driver software Hi75C Pro download`
2. `LEOBOG web driver WebHID online keyboard configurator`
3. `"LEOBOG ONE" software review macro key remap lighting "Hi75C"`
4. `LEOBOG Hi75C Pro review software driver "LEOBOG ONE" lighting effects macro` (extended)
5. `LEOBOG ONE software Hi75 reddit not detecting keyboard "Please connect your device" OR virus OR Mac OR "doesn't work"`
6. `"Hi75C Pro" LEOBOG driver software download epomaker OR "leobog one" tutorial key remap macro tap layer FN2`

Plus GitHub: `gh search code "LEOBOG ONE"`, `gh search code "OemDrv" "leobog"`, `gh search repos "leobog" --limit 50` (50 repos listed; 9 opened: S3–S9 and the three in S14 count as one row).

---

## 2. Feature inventory

### 2.0 Does LEOBOG ONE support the Hi75C Pro at all? (sources disagree)

| Claim | Source | Mark |
|---|---|---|
| leobog.com lists one "LEOBOG ONE Setup v2.0 Driver" for "Hi75/75C, Hi8, Hi8SE, Hi98, Hi98 pro, A75, Hi86". **Hi75C Pro is not in the list.** | S1 `/drive/` | OFFICIAL |
| v2.0 shows "Please connect your device" with a Hi75C Pro because it lacks model code A3; the patch adds a profile by copying the Hi75 RGB one | S3 README | TP-SAID |
| A KB.ini profile named "Hi75C Pro Keyboard", PSD `3,0,0,0,0,A3`, exists and differs from the Hi75 RGB profile (LedMask `0x22120` vs `0x22100`, ShowTapTip set) | S4 `hi75c-pro.js`, `rgb.js` | TP-SEEN |
| An installer named "…v2.0 20250527.exe" is the one for the Hi75C Pro | manuals.plus via search snippet | TP-SAID, unverified |
| The manual says custom key functions, macros, 16M colours, music lighting, debounce and extra layers all need "the driver" | S2 | OFFICIAL |

INFERENCE: a later LEOBOG ONE build (or a regional download) ships a real Hi75C Pro profile; the zip on the vendor's public driver page may predate it. Which build a buyer gets is unclear, which is itself a UX finding.

### 2.1 Screens

| Screen / tab | Evidence | Mark |
|---|---|---|
| Side panel with pages by function | S11 aphnetworks ("split across several pages"); S3 (launcher pins a button "at the bottom of the side panel") | TP-SAID |
| **Key assignment** (按键指派) — keyboard picture, layer tabs Default / FN1 / FN2 / Tap | S4 `index.html` tab list `按键指派｜键盘灯效｜音乐律动｜宏编辑｜设置`; S3 tags `tc_msg18`, `tc_kb5..kb8`; S11 SlashGear (click a keyboard image; "two function layers and a tab layer") | TP-SEEN |
| **Lighting** (键盘灯效) — effect list left; brightness / speed / multicolour + colour picker right | S4 comment "左=模式表格…右=亮度/速度/多彩 + PS 调色盘"; S3 tags `tc_kb1`, `tc_kb3`, `tc_msg22..25`, `tc_kb_led1..20` | TP-SAID / TP-SEEN (tags) |
| **Music** (音乐律动) | S3 tags `tc_music*`; S2 | TP-SEEN, OFFICIAL |
| **Macro editor** (宏编辑) | S3 tags `tc_macro_msg1..25` | TP-SEEN |
| **Settings**: Device Info, Language, Startup, Exit behaviour, Sleep, Debounce, Reset, Update | S3 tags `tc_msg1..11`, `tc_msg45..51`, `tc_msg54..55` and README ("Settings → Language", "Settings → Device Info") | TP-SEEN |
| Profile selector (rename / import / export / copy) | S3 tags `tc_config`, `tc_msg26..27`, `tc_msg39..42` | TP-SEEN |
| Global buttons **Apply / Restore / Cancel / OK** | S3 tags `tc_apply`, `tc_restore`, `tc_cancel`, `tc_ok` | TP-SEEN |
| Mouse pages (DPI, polling rate, mouse lighting incl. "Direction") | S3 tags `tc_ms1..24` — same program also drives LEOBOG mice | TP-SEEN |

### 2.2 Lighting

| Feature | Values | Source | Mark |
|---|---|---|---|
| Built-in effects on the Hi75C Pro | **17 = 16 effects + off**, names in section 3 | S2 p.2 / p.9 | OFFICIAL |
| Effect list in the app's string table | 20 entries: 18 effects, 19 = custom, 20 = off (two more empty) | S3 `tc_kb_led1..22` | TP-SEEN |
| Effects hidden per model | `LedMask` bitmask in KB.ini. Hi8 / Hi75 / Hi75 RGB `0x22100`; Hi75C Pro / A75 / Hi98 / Hi86 `0x22120`. S4 says the official driver does not list 9, 14, 18 on the Hi8 | S4 | TP-SEEN (mask), TP-SAID (meaning) |
| Brightness | 5 levels `0,1,2,3,4` (`Light` / `LightHW`) | S4 `lightDefaults` | TP-SEEN |
| Speed | 5 levels `0,1,2,3,4` (`Speed` / `SpeedHW`) | S4 | TP-SEEN |
| Colour | 7 presets (red, green, blue, yellow, purple, cyan, white) or "Multicolour"; plus "Custom colour" with "Add" → any RGB ("over 16 million colors") | S3 tags `tc_msg14,15,24,25`, `tc_kb3` "colour group"; S2 | TP-SEEN, OFFICIAL |
| Which effects take which control | KB.ini `LedOpt` = `[hw, preview, speed, brightness, direction, multicolour, colour]` — table in section 3 | S4 | TP-SEEN |
| Direction | Field exists in the profile format; **0 for every Hi75C Pro effect**. The only "Direction" string is in the mouse block (`tc_ms17`) | S4, S3 | TP-SEEN → INFERENCE: no direction control for this board |
| Per-key ("custom") lighting | Select keys on the picture (drag to multi-select), assign colour; stored on the keyboard | S3 tags `tc_kb2`, `tc_kb4`, `tc_kb_led19`; S5; S11 Laptop Mag | TP-SEEN |
| Five custom layouts "FN+1 … FN+5" | Tags only; meaning not confirmed (classic SinoWealth "game" layouts). On this board Fn+1..3 are Bluetooth, so probably unused | S3 `tc_game1..5` | TP-SEEN → INFERENCE |
| Fn shortcuts | Fn+\\ effect, Fn+Tab colour, Fn+↑/↓ brightness, Fn+←/→ speed, Fn+Backspace knob light on/off | S2 | OFFICIAL |
| Music rhythm | On/Off, Effect (10 per manual; 11 names in string table), Gain, Smoothness, Colour / Multicolour. Follows system sound | S2; S3 `tc_music*` | OFFICIAL, TP-SEEN |
| Music runs only while the app runs | "only work while the software is running" (paraphrase of SlashGear) | S11 | TP-SAID |
| Apply sequence on the wire | read cfg `0x84` → write cfg `0x04` → write palette `0x0A` | S3 PROTOCOL.md (capture) | TP-SEEN |

### 2.3 Keys, layers, macros

| Feature | Values | Source | Mark |
|---|---|---|---|
| Layers | 4: Default, FN1, FN2, Tap (`LayerNum=4`) | S2 ("a total of 4 layers"); S4 gate; S3 `tc_kb5..8` | OFFICIAL, TP-SEEN |
| Tap layer | Short press = Tap-layer key, hold past a threshold = default key; "Sensitivity" control | S2; S3 `tc_kb8`, `tc_kb12`; S4 | OFFICIAL, TP-SEEN |
| Assignable categories | Keyboard key · Key combination · Mouse (click, right, middle, forward, back, scroll, double-click) · Multimedia (play, stop, prev, next, vol±, mute, screen brightness±, mail, home, This PC, calculator, favourites, media player) · Commands (close window, lock computer, run, show desktop, zoom ±, task manager, undo, save, Win lock, lock keyboard, reset) · Macro · Disable · "Reset key" | S3 tags `tc_msg28..33`, `tc_cmd1..13`, `tc_click…tc_key_off`, `tc_kb13` | TP-SEEN |
| Works over | Wired and 2.4G (`ChannelMask=3`); not Bluetooth | S2; S4 gate | OFFICIAL, TP-SEEN |
| Tip shown in the app | "Press FN+W to switch the keyboard to Windows mode" (`tc_tap_tips`, gate `ShowTapTip=1` on the Hi75C Pro profile) | S3, S4 | TP-SEEN |
| **Remaps need Windows mode** | "If remapped keys do nothing, press Fn + W to leave Mac mode" (Hi75C Pro) | S6 | TP-SAID. Fits the tip above and S4's "键表 Win 四页" (the Windows key tables are four flash pages) |
| Keys the vendor app refuses to remap | Esc and F1–F11 on the Hi75 | S5 | TP-SAID (other model) |
| Macros | Folders and sub-folders; record / stop; per event: key, start, press duration, end; insert, delete, edit, delay, X/Y mouse move; timeline scale and preview; play N times / until key released / until any key pressed; a maximum count exists | S3 `tc_macro_msg1..25`, `tc_msg19` | TP-SEEN |
| Default Fn layer of the Hi75C Pro (from its KB.ini) | Matches the manual, **plus two the manual does not list**: Fn+B = `0x07000011`, Fn+G = `0x0700000A` | S4 `fn1` | TP-SEEN |
| Fn+B | "hold to show battery" on the number row, red under 30% | S4 `KB_FUNC` (tested on its author's board, not A3) | TP-SAID |

### 2.4 Knob

| Feature | Values | Source | Mark |
|---|---|---|---|
| Two modes, long-press to switch | **Game mode**: indicator breathes; short press cycles the 17 effects; rotate = light brightness ±. **Office mode**: indicator steady; short press = mute; rotate = volume ± | S2 p.5 / p.13 | OFFICIAL |
| Knob in the profile | `KnobIndex=81` (the 82nd key, "wheel", matrix slot 84), `WheelMode=6` | S4 | TP-SEEN |
| Knob light on/off | Fn+Backspace ("Switch roller light"), code `0x0700001C` | S2; S9 | OFFICIAL, TP-SAID |
| Knob press remappable | Yes in third-party tools | S6, S9 | TP-SAID |
| Rotate left/right remappable | Not found in LEOBOG ONE material (S4 does it only with its own modified firmware) | S4 | not found in 4 sources (S2, S3, S4, S6) |

### 2.5 Sleep, debounce, polling, Win-lock, OS mode

| Feature | Values | Source | Mark |
|---|---|---|---|
| Sleep / idle timer | Setting exists; applies "in wireless mode"; units shown as seconds and minutes. Default: power saving after **1 minute** idle in BT / 2.4G; any key wakes. Profile gate `SleepTime=120` | S3 `tc_msg34,36,37,49`; S2; S4 | TP-SEEN, OFFICIAL |
| Debounce ("keyboard response speed") | **5 levels** ("Debounce", "Level") | S2; S3 `tc_msg54,55`; gate `ShowDebounce=0x0201` | OFFICIAL, TP-SEEN |
| Polling rate | Fixed: wired 1000 Hz, 2.4G 1000 Hz, Bluetooth 125 Hz. No keyboard setting in the string table (the only "Polling rate" tag is in the mouse block) | S2; S3 | OFFICIAL; "no setting" = not found in 3 sources (S2, S3, S4) |
| Win-lock | Fn+Left Win toggles; indicator stays lit; Windows mode only. Also assignable as a key function ("Win lock", "Lock keyboard") | S2; S3 `tc_cmd11,12`; S4 | OFFICIAL, TP-SEEN |
| OS mode | Fn+Q Android, Fn+W Windows, Fn+E Mac, Fn+R iOS; the pressed key blinks red 3 s. Mac mode swaps Left Win / Left Alt (→ Option / Command), Right Alt → Right Command. Each mode has its own F-row table (Mac/Android/iOS: media first, Fn for F1–F12; Windows: F1–F12 first) | S2 pp.3–5 / 10–12 | OFFICIAL |
| **Seeing the current mode on the keyboard** | Hold Fn: the keys for the current connection mode, Bluetooth channel and OS mode light white; release restores the effect | S2 p.5 / p.12 | OFFICIAL |
| OS mode as a software setting | Not in the string table; S4's clone adds it (writes cfg[27]) | S3, S4 | not found in LEOBOG ONE strings |
| N-key rollover | All three connection modes | S2 | OFFICIAL |

### 2.6 Connectivity, battery

| Feature | Values | Source | Mark |
|---|---|---|---|
| 2.4G pairing | Switch to 2.4G, hold Fn+` 3 s, plug the receiver | S2 | OFFICIAL |
| Bluetooth | 3 hosts on Fn+1/2/3; names "Hi75C PRO 5.0 KB / 3.0 KB" (manual) vs "LB Hi75C Pro 5.0 / 3.0" (firmware strings) | S2; S7 | OFFICIAL vs TP-SAID |
| Battery | 4000 mAh; ~20 h default lighting, ~333 h lights off; level shown by the OS over Bluetooth. In LEOBOG ONE the battery field exists (`tc_msg5`) but the profile gate is `ShowPower=0` | S2; S3; S4 | OFFICIAL, TP-SEEN |
| Battery over the dongle | S4: command `0x4A` returns a percentage (but "may be cached by the dongle"); charles's notes: A3 does not answer `0x4A`; `hi75-battery`: a 20-byte feature report starting `13 CA` | S4, survey §5, S14 | TP-SAID, **disagree** |

### 2.7 Profiles, memory, import/export

| Feature | Values | Source | Mark |
|---|---|---|---|
| Profiles in the app | Named profiles; rename, copy, import, export | S3 tags | TP-SEEN |
| Where settings live | On the keyboard once applied. But the keyboard does not report everything back: per-key colours, palette and part of the key map are kept host-side by the vendor app and re-sent whole | S5 ("the same way the vendor app does"); S10 (only the first 62 keys per layer read back on the Hi75C) | TP-SAID |
| Factory reset | Fn+Esc held 3 s; also "Restore factory settings" in the app. S4: the app's reset writes values that differ from the firmware's own factory block in 21 bytes | S2; S3 `tc_msg21`; S4 | OFFICIAL, TP-SEEN, TP-SAID |

### 2.8 Firmware and software update

| Feature | Values | Source | Mark |
|---|---|---|---|
| Update button | Firmware update and driver update, optional auto-check; "reconnect the keyboard after updating" | S3 `tc_update1..7`, `tc_msg20,51` | TP-SEEN |
| Firmware version shown | "Firmware version", "Software version", "Model" in Device Info | S3 `tc_msg2..4` | TP-SEEN |
| Stand-alone updater | `LB Hi75C Pro 3.0-20250523.exe`; reads the version from the USB device version (bcdDevice `0x0800`) | S7 | TP-SAID |
| Flashing needs wired mode, then replug and toggle the switch | manual | S2 | OFFICIAL |
| Bootloader entry | Feature report `05 75 00 00 00 00` jumps to the ISP bootloader (device re-enumerates as `0603:1020`) | S7 | TP-SAID — **add to our never-send list** |
| Warranty | Faults from firmware flashing or third-party firmware/drivers are excluded | S1 support page | OFFICIAL |

### 2.9 Web-based vendor driver

| Finding | Source | Mark |
|---|---|---|
| leobog.com has a "Web Driver" page with 7 entries: Hi87 Pro `https://hia.leobog.com/`, A80RT `https://leobog.driveall.cn/#/`, and five mice (`gma/gmb/gmx/gmc/gmd.leobog.com`). **No Hi75 / Hi75C / Hi75C Pro entry.** | S1 | OFFICIAL |
| `hia.leobog.com` landing text: connect, click "add new device", authorise; settings sync to on-board memory live, no background program needed. Canvas UI; refuses small windows | S13 | OFFICIAL |
| Third-party WebHID drivers for this family do exist: Nerdy Nest (Hi75C), S4 (all LEOBOG ONE models incl. Hi75C Pro), S5 (Hi75), S6 (Hi75C Pro), Steiner2 (Hi75) | S4–S6, S9, S10 | TP-SAID |

Positive control for "no Hi75C Pro web driver": the same page fetch did return the Hi87 Pro and six other entries, so the list was not empty or blocked. Population = 7 entries on that page on 2026-12-26.

---

## 3. Effect names against our ids

Three independent name sets, joined on firmware id:

- **Manual** (S2, OFFICIAL): 17 names. The list is printed starting mid-cycle; read as a rotation of the Fn+\\ cycle we measured (`0,1–8,10–13,15–17,18`, from `research/fn-cycle-watch-20261226.log`) it lines up with the KB.ini names on all 16 positions that have a KB.ini name: 14 identical or identical-plus-"模式", 2 near-variants (id 7 按键涟漪 / 涟漪扩散, id 13 正炫光波 / 正弦光波); the 17th, game mode, has no KB.ini name. That alignment is INFERENCE, but it is what fixes id 12 = 如影随形.
- **KB.ini "Hi75C Pro Keyboard"** (S4, TP-SEEN): Chinese name per hardware id, plus capability flags.
- **LEOBOG ONE English string** (`tc_kb_led1..20`): not seen directly. Reconstructed from charles's table (which the survey says is the app's text table) and checked against Zetsukae's translations of the same tags (e.g. tag 9 → "Verblassender Schatten", tag 14 → "Scannen", tag 18 → "Wirbelsturm"). TP-SAID.

| id | Our name | LEOBOG ONE English (string #) | KB.ini Chinese | Manual Chinese → manual English | Speed | Bright | Colour / Multi | Verdict |
|---|---|---|---|---|---|---|---|---|
| 0 | off | Off (#20) | 关闭 | 关闭 → off | – | – | – | ok |
| 1 | fixed_on | Fixed on (#1) | 常亮模式 | 常亮 → always on | no | yes | yes / yes | ok |
| 2 | breathe | Breathe (#2) | 呼吸模式 | 呼吸 → breathing | yes | yes | yes / yes | ok |
| 3 | rainbow | Rainbow (#3) | 梦幻彩虹 | 梦幻彩虹 → dreamy rainbow | yes | yes | **no / no** | ok |
| 4 | flash_away | Flash away (#4) | 一触即发 | 一触即发 → ready to explode | yes | yes | yes / yes | ok |
| 5 | raindrops | Raindrops (#5) | 雨中漫步 | 雨中漫步 → strolling in the rain | yes | yes | yes / yes | ok |
| 6 | rainbow_wheel | Rainbow wheel (#6) | 彩虹轮盘 | 彩虹轮盘 → rainbow wheel | yes | yes | yes / yes | ok (see note a) |
| 7 | ripples_shining | Ripples shining (#7) | 涟漪扩散 | 按键涟漪 → button ripples | yes | yes | yes / yes | ok |
| 8 | stars_twinkle | Stars twinkle (#8) | 繁星点点 | 繁星点点 → starry spots | yes | yes | yes / yes | ok |
| 9 | (removed) | Shadow disappear (#9) | 踏雪无痕 | not in manual | | | | absent, agrees with our measurement |
| 10 | retro_snake | Retro snake (#10) | 川流不息 | 川流不息 → continuous flow | yes | yes | yes / yes | ok |
| 11 | neon_stream | Neon stream (#11) | 随波逐流 | 随波逐流 → drifting with the flow | yes | yes | yes / yes | ok |
| 12 | reaction | Reaction (#12) | 如影随形 | 如影随形 → following like a shadow | yes | yes | yes / yes | ok |
| 13 | sine_wave | Sine wave (#13) | 正弦光波 | 正炫光波 → positive dazzling light waves | yes | yes | yes / yes | ok |
| 14 | (removed) | Retinue scanning (#14) | 左右扫描 | not in manual | | | | absent, agrees |
| 15 | rotating_windmill | Rotating windmill (#15) | 旋转风车 | 旋转风车 → rotating windmill | yes | yes | **no / no** | ok |
| 16 | colorful_waterfall | Colorful waterfall (#16) | 七彩瀑布 | 七彩瀑布 → rainbow waterfall | yes | yes | **no / no** | ok |
| 17 | blossoming | Blossoming (#17) | 花开富贵 | 花开富贵 → blooming wealth | yes | yes | **no / no** | ok |
| 18 | game mode | Rotating storm (#18) in the string table, masked out for this model | 旋转风暴 | **游戏模式 → game mode** | – | – | – | our name matches the manual (note b) |
| – | (not built) | Self-define / Custom (#19) | 自定义模式, **hwId 21** | – | no | no | no | note b |

Capability columns = KB.ini `LedOpt` fields 3, 4, 7 / 6 (S4, TP-SEEN). S4 adds that for colour = 0 the vendor UI hides the palette and neither single colour nor multicolour has any effect.

Notes:

- **(a) LedMask bit 5.** `python3 -c "print([i+1 for i in range(20) if 0x22120>>i&1])"` → `[6, 9, 14, 18]`; for the Hi8/Hi75 mask `0x22100` → `[9, 14, 18]`. If a set bit means "hide list entry i+1" (S4's reading for the Hi8), LEOBOG ONE would also hide effect 6 on the Hi75C Pro, although the manual lists 彩虹轮盘 and our keyboard cycles through id 6. Unresolved; do not remove 6 from our app on this basis.
- **(b) Game mode vs custom.** Manual: the 17th effect is "game mode". We measured id 18 with cfg[9] = 1. The KB.ini uses hwId **21** for the custom/per-key entry, and keyrgb-web (survey) also uses 21 + cfg[9] = 1. INFERENCE: "game mode" *is* the firmware's stored per-key layout slot, shown as 18 when reached with Fn+\\, and the vendor app selects the same thing by writing 21. This also explains two survey conflicts: charles's "19 = self-define, 20 = off" are the app's **string indices** (#19, #20), not firmware ids.
- Our 16 names for ids 1–8, 10–13, 15–17 equal the LEOBOG ONE English strings, so nothing needs renaming. The manual's English is a literal translation and is worse for display.
- The 10 music modes (string table, translated back): audio dance · dazzling · clouds and snow · light field · stream · blossoming · pearls on jade · clouds and moon · mountains and rivers · drizzle (+ an 11th, "gallop"). Host-driven, not firmware ids.

---

## 4. Leads for the config bytes we do not understand

Our unknown list: cfg[1–8], 11, 12, 24, 26, 56–57, 98–125. Observed constants below are from our own `fn-cycle-watch-20261226.log` (values that reappeared after a transient all-zero read).

| cfg | Lead | Value range | Source | Confidence / how to check (read-only first) |
|---|---|---|---|---|
| **3** | **Debounce level** | 0–4, factory 2 (shown as 1–5 in some UIs) | S4 `b[3]`; S5 "`[3]` debounce − 1"; OpenLeobog (survey) says 1–5 | High. Our board reads **2**, the stated factory value. Manual confirms "5 levels" |
| 2 | "Debounce mirror" | same as cfg[3] | OpenLeobog only | Low. Our board reads 3 while cfg[3] reads 2, so it is not a plain mirror here |
| 1, 2 | Unknown. Gate `ShowDebounce=0x0201` might name these two offsets | – | S4 gate (meaning not documented) | Guess only |
| 6, 7, 8 | Read 4, 4, 7. INFERENCE: top brightness level, top speed level, colour count (matches `LightHW 0..4`, `SpeedHW 0..4`, 7 colours) | – | our log + S4 | Low. OpenLeobog's "cfg[8] = tap mirror" does not fit a constant 7 |
| 9 | Custom-mode flag | 0 / 1 | already known | – |
| 11 | Reads `0x20`; OpenLeobog calls it "StartGp" from OemDrv | – | survey | Leave untouched |
| 12 | Reads 3. No lead | – | – | not found in 5 sources (S3–S5, S8, survey) |
| 14 | Wireless-link flag, 00 = wired; S4 preserves the fresh value on every write | – | S4 | Medium. Not on our list but worth knowing: never copy it from a backup taken in another mode |
| 19 | Colour index where the Fn+Tab cycle starts (0–6 = red, green, blue, yellow, purple, cyan, white; 7 = multicolour) | 0–7 | S4 (cites `OemDrv.exe` 0x493378) | Medium. Check: press Fn+Tab while watching |
| **22** | **Tap-layer threshold** | S4: 0 = off, 10–127, × 21 ms. OpenLeobog: 0 = off, 1–10, × 50 ms | S4 vs survey — **disagree** | Medium that the byte is right; unit unknown |
| **24** | **Sleep timer** | units of 30 s, 0 = never; S4's UI offers 1–40 (30 s – 20 min) | S4, OpenLeobog, Steiner2 names the offset | High on offset. Default unclear: manual says 1 minute (= 2); profile gate says `SleepTime=120` (= 4). Read it and see |
| 25 | Firmware tag used by S4 for its own modified firmware (`0xA1` base, `0xB1` knob build) | – | S4 | Irrelevant to stock, do not write |
| **26** | **Knob mode**: 1 = lighting ("game"), 0 = volume ("office") | 0 / 1 | S4 `b[26]`; S2 describes the two modes | High. Our log shows cfg[26] going 0 → 1 once. Check: long-press the knob while watching |
| 27 | OS mode | S4 offers 0 / 1 / 2 only; we measured 3 = iOS as well | S4, ours | Known. S4 writes it from software, so **OS mode is probably settable**, not just readable |
| 56–57 | INFERENCE: the per-effect table is `56 + 2·e`, so 56–57 is the slot of effect 0 (off). S5 documents the table exactly as "`[56+2e]`, `[57+2e]`". OpenLeobog forces `FF FF` there; our log saw cfg[56] go `0x82 → 0xFF` once | – | S5, survey, our log | Medium. Do not write |
| 98–125 | INFERENCE: more 2-byte slots, effects 21–34. S4 clamps the effect index to 28. **98–99 would be the slot of hwId 21 (custom mode)**: its brightness and speed/colour byte | – | S4 `lightParamIdx` | Low–medium. Check: read 98–99 before and after selecting game mode and changing brightness |

Settings with a range but no byte yet:

| Setting | Range | Source |
|---|---|---|
| Per-effect custom colour | Palette block `0x0A`/`0x8A`: 7 RGB slots per effect at `21·e`; S4: single colour = slot 0 of the effect with the low 3 bits of the speed/colour byte set to 0 ("0x47→0x40" seen from the official driver) | S4, S5, Zetsukae capture. charles saw no effect on A3 when he changed the palette **without** clearing the colour nibble — S4's rule may be the missing step |
| Stored per-key colours | write `0x06` (planar, 126 × 3); S4 says a wired **read `0x86`** exists (survey had "none seen") | S4, S5 |
| Macros | write `0x05`, read `0x85`; directory of (offset, length) LE16 pairs, then name + 4-byte events | S4, S5 (not A3) |
| Key map | 4 pages × 128 × 4 bytes: 0 default, 1 FN1, 2 FN2, 3 = Tap (S4) or unused (S5) — **disagree** | S4, S5 |
| Firmware version | USB bcdDevice (`0x0800`), no vendor command needed | S7 |
| Win-lock state | no byte found | not found in 5 sources (S2–S5, survey) |

---

## 5. UX observations

**How it is organised**

- One window, side panel, five work pages (keys, lighting, music, macros, settings), a profile selector and global Apply / Restore buttons (2.1). Reviewers found it easy to get around once open (S11 aphnetworks: navigation "easy", applying settings "works well" — paraphrased).
- The keyboard is a bitmap with clickable rectangles: the KB.ini stores a pixel `rect` per key (S4), and SlashGear describes "a low-resolution image of the keyboard" that looks fuzzy on a 2K monitor.
- **Apply model: staged.** Changes are collected and sent with Apply; the capture shows a full read–write–palette sequence per Apply (S3). Nothing is live while you drag a slider.
- Device knowledge is data, not code: one folder per model with a KB.ini (model code, key rectangles, default Fn layer, effect list with capability flags, feature gates). A missing folder = "Please connect your device".

**What it gets right**

- Per-effect capability flags: the colour picker disappears for the four fixed-rainbow effects, speed disappears for the static one (S4). The user is never offered a control that does nothing.
- Effects the firmware lacks are hidden per model (LedMask) instead of failing silently — the exact problem our user hit with ids 9 and 14.
- Layer tabs (Default / FN1 / FN2 / Tap) on the same keyboard picture; "Default" vs "Current" shown per key; per-key reset (`tc_kb9`, `tc_kb10`, `tc_kb13`).
- Settings survive on the keyboard and work on other computers.
- It tells the user when the device is asleep or disconnected (`tc_msg44`) and when a write failed because the device was busy (`tc_msg53`).

**What it gets wrong (complaints found)**

| Complaint | Source | Mark |
|---|---|---|
| Hard to find: not linked from the product page or manual | S11 aphnetworks, SlashGear | TP-SAID |
| Windows "unknown publisher" warning; one reviewer used a virtual machine | S11 aphnetworks | TP-SAID |
| Windows only (manual lists Windows for wired/2.4G; no Mac build anywhere on the driver page) | S2, S1 | OFFICIAL |
| The public v2.0 download does not recognise the Hi75C Pro | S3, S1 | TP-SAID, OFFICIAL list |
| Ugly, fuzzy, "few UI elements are clearly labeled"; hard for non-technical users | S11 SlashGear | TP-SEEN |
| "Pretty basic"; per-key colour needs two clicks per key (first clears, second sets) | S11 Laptop Mag | TP-SAID |
| An early version made the keyboard forget custom profiles until a reset; later fixed | S11 SlashGear | TP-SAID |
| Only English and Simplified Chinese selectable (Korean shipped but hidden) | S3 | TP-SAID |
| Conflicts with other RGB programs: OpenRGB blanks the keyboard every 1.5 s | S3 | TP-SAID |
| Remaps silently do nothing in Mac mode | S6, tip string in S3 | TP-SAID |
| Host-side state: per-key colours, palette and part of the key map cannot be read back, so a second tool or a second PC overwrites them | S5, S10 | TP-SAID |
| Bluetooth: no configuration at all | S2, gate `ChannelMask=3` | OFFICIAL |
| Reviewers want VIA instead | S11 SlashGear | TP-SAID |

Not found in the sources read (11 web pages + 9 repos): crash reports, antivirus detections (only the SmartScreen warning), lost settings after firmware update.

---

## 6. Recommendations for our macOS app

The user could not remember Fn shortcuts and wants to set the keyboard on screen, on a Mac, wired. Ranked by value to that user per unit of risk. "Have" = already in our protocol layer (config read `0x84`, config write `0x04`, backups).

### 6.1 Worth doing next

| # | What to do | Why it helps this user | Protocol need | Size |
|---|---|---|---|---|
| 1 | **Add a knob-mode badge beside the existing OS-mode pill, then make both switchable.** The app already shows the OS mode and "press Fn+E to return to Mac". Add: (a) **knob mode** — Volume vs Lighting; (b) one line under the OS pill on how to confirm it on the keyboard itself (*hold Fn: E lights white in Mac mode* — the cheat sheet has this, the settings screen does not); (c) after one hardware test each, turn both badges into switches so no shortcut or long-press is needed. | The user asked for a sign of the mode; the knob is the other state that silently changes what a control does (turning it dims the lights instead of changing volume — already a troubleshooting entry in our cheat sheet). A switch on screen removes two things to remember. | Knob display: cfg[26], to be confirmed by watching while long-pressing the knob (our log already saw it flip 0 → 1). Switching: one-byte writes with `0x04`, which we have; S4 writes both bytes, but not on A3, so each needs a verified write + read-back before shipping. Unknown: whether the firmware applies cfg[27] live or only on reconnect | small (badge) + small (each switch) |
| 2 | **"Keyboard" settings: sleep timer and debounce.** Sleep: Off / 30 s … 20 min in 30 s steps (cfg[24]); debounce: 5 levels (cfg[3]). Say plainly that sleep applies to Bluetooth/2.4G. | Two of the only vendor settings that have **no Fn shortcut at all**; without the Windows program a Mac user can never change them. "Keyboard sleeps too fast on Bluetooth" is the classic complaint these solve. | cfg[3] and cfg[24] with `0x04` (have). First read both: expect 2 and (2 or 4). Three sources agree on each offset; none tested on A3 | small |
| 3 | **Per-effect capability gating from the vendor table.** Hide colour for effects 3, 15, 16, 17; hide speed for effect 1; hide everything for off / game mode. Show the vendor's Chinese name as a secondary label so the manual and the app agree. | The user already lost time on two effects that did nothing. Same class of problem: choosing "red" on Rainbow and seeing no change. | None. Data in section 3 | small |
| 4 | **Two cheat-sheet additions the manual does not have: Fn+B (battery display on the number row, per S4) and Fn+G (code `0x0700000A`, function unknown).** Add both as "unconfirmed — try it". Everything else in the manual (hold-Fn indicator, red blink, knob table, F-row tables, Win-lock limits) is already in our sheet. | A battery check is the one thing a wireless user wants and the manual offers only "look at the computer over Bluetooth". | None; the user presses each once to confirm. Evidence they are missing: `grep -o "keys: \['fn', '[a-z0-9]*'\]" hi75c-pro/data.js \| sort \| uniq -c` lists 22 distinct Fn combos (positive control), and `grep -c "keys: \['fn', '[bg]'\]"` on the same file returns 0 | small |
| 5 | **Any-colour picker per effect (palette).** Let the user choose an RGB colour for the current effect instead of one of 7 presets. | "Over 16 million colors" is the headline thing the vendor program does that Fn shortcuts cannot. | New: read `0x8A`, write `0x0A` (512 bytes, slot 0 of effect e at `21·e`), and set the colour nibble to 0. Conflicting reports on A3 (charles: no effect; Zetsukae: the official app does exactly this). New write command ⇒ backup, allow-list, read-back, independent review | medium |
| 6 | **Device info line.** Model code, firmware version (USB bcdDevice, e.g. 8.00), connection, last backup; plus "Reset: hold Fn+Esc 3 s" as text, not a button. | Answers "is this the right keyboard / firmware" before any write; the vendor app has it. | bcdDevice from the USB descriptor (no vendor command) | small |
| 7 | **Add `05 75 …` (report id 5) to the never-send list and to SafetyTests.** | Not a feature: it is the bootloader jump. Our survey had no command id to blacklist; now there is one. | None | small |
| 8 | **Per-key lighting on a drawn keyboard** ("game mode" layout). Paint keys, store on the keyboard. Draw the board from the vendor's key rectangles and slots (S4 `hi75c-pro.js`, 82 keys). | The second headline vendor feature; visual, fits "set it on screen". Do it after 1–5. | New: stored frame `0x06` (and read `0x86` if it exists on A3), plus settling which id selects it (18 + flag vs 21). Flash-backed: write on Apply only, never stream | medium–large |

Design points to take with these: keep our immediate-apply for lighting (it mirrors what the Fn keys do and needs no "Apply" concept), but show **Undo last change** since we already keep the previous block; mark anything unverified on A3 as such in the UI; when a control cannot work in the current state (sleep while wired, Win-lock in Mac mode), say so instead of hiding the reason.

### 6.2 Investigate before deciding

| What | Open question | Cheap test |
|---|---|---|
| **Key remapping / Fn layer editing** | Two sources say remaps only act in Windows mode. A Mac user in Mac mode may get nothing, and switching to Windows mode loses the Mac F-row and Option/Command placement. | Read-only: dump key-map pages with `0x83` in Mac mode and in Windows mode and compare. If identical tables are used in both, remap is worth building (large); if not, tell the user to remap in macOS (System Settings → Keyboard → Modifier Keys) and skip it |
| Battery level in the app | Three incompatible claims (2.6) | Needs the dongle; out of scope while we are wired-only |

### 6.3 Not worth copying

| Feature | Why not |
|---|---|
| Music rhythm lighting | Host-driven: the program must stay running and capture system audio (a macOS permission), streaming frames continuously. Large, and nothing to do with remembering shortcuts |
| Macro editor | Large; command and format known only from non-A3 boards; macOS has better host-side tools |
| Tap layer | Niche; adds a timing setting most users will mis-set |
| Firmware update | The one operation that can kill the board; vendor excludes it from warranty. Never |
| Host-side "profiles" with import/export | The vendor needs them because the keyboard cannot report its own state back; that design caused the "forgot my profile" bug. Our backups of the real 128-byte block are the better model; keep them |
| Staged global Apply with full block rewrite | Their "restore factory" writes a block that differs from the firmware's own. Keep read-modify-write of single bytes with read-back |
| Bitmap keyboard, unlabeled icons, skinning, tray/autostart, mouse pages | Cosmetic or irrelevant |
| Config over 2.4G or Bluetooth | Vendor does not do Bluetooth at all; survey has a report of a board needing a reflash after 2.4G config writes |
