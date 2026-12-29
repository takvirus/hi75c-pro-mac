# Hi75C Pro for Mac

**A native macOS app for the LEOBOG Hi75C Pro mechanical keyboard.** Change the lighting, see the
battery and the OS mode, and adjust the keyboard's settings from a window, without memorising a
single Fn shortcut.

![macOS 26](https://img.shields.io/badge/macOS-26-black) ![Swift 6.2](https://img.shields.io/badge/Swift-6.2-orange) ![Version 0.16.0](https://img.shields.io/badge/version-0.16.0-blue) ![MIT licence](https://img.shields.io/badge/licence-MIT-green) ![Unofficial](https://img.shields.io/badge/LEOBOG-unofficial-lightgrey)

**English** · [Tiếng Việt](README.vi.md)

![The Lighting tab: a picture of the keyboard in the chosen colours, with brightness, colour and the list of effects](docs/screenshots/lighting-en.png)

> Unofficial and independent. LEOBOG does not make or support this app. It was worked out by
> measurement on one keyboard; read [Safety](#safety) before using it on yours.

## Why

The Hi75C Pro is configured entirely with Fn shortcuts: 17 lighting effects on one key, brightness
and speed on the arrows, colours on another key, modes for Mac, Windows, Android and iOS, three
Bluetooth slots. The manufacturer's desktop software is for Windows. On a Mac, every change meant
looking up the manual again.

This app puts all of it in one window, in English and Vietnamese.

## What it does

| | |
| --- | --- |
| **Lighting** | All 17 effects by name, brightness, speed and eight colour slots, shown on a picture of the keyboard. Each colour slot can be given a colour of your own (over the cable). |
| **Works without the cable** | Lighting can be changed over the 2.4G receiver and over Bluetooth. |
| **Status at a glance** | The link in use, the battery level, and whether the keyboard is in Mac, Windows, Android or iOS mode. |
| **Keyboard settings** | Sleep timer and what the knob controls. Key debounce is shown, not yet changed. |
| **Backups** | Before every change over the cable the old settings are saved on the Mac. The original is kept for good; any backup can be restored. |
| **Menu bar, if you want it** | Off by default. With it on, closing the window leaves an icon with the battery, the effects and the brightness; the app can also ask macOS to open it at login. |
| **Shortcut reference** | A searchable map of every Fn shortcut: pick a task and the keys light up, or press a key to see what it does. |
| **Setup guide** | A first-run guide for connecting, calibrating, backing up and granting the one macOS permission the app needs. |

### Lighting over Bluetooth

![The Lighting tab over Bluetooth, with the battery level and a note that the keyboard confirmed all ten packets](docs/screenshots/bluetooth-en.png)

### Keyboard settings, wireless switches and backups

| | |
| --- | --- |
| ![Sleep timer, knob and key debounce](docs/screenshots/keyboard-en.png) | ![The Wireless section and the list of backups](docs/screenshots/wireless-backups-en.png) |

### Shortcut reference and setup guide

| | |
| --- | --- |
| ![A map of the keyboard with the Fn function of every key, and a list of tasks](docs/screenshots/shortcuts-en.png) | ![The setup guide at the calibration step](docs/screenshots/setup-en.png) |

Screenshots show the app's page in its built-in browser simulation, which is why the header reads
"simulation" where the app shows its version.

## What works over which link

| Link | Read | Change |
| --- | --- | --- |
| USB-C cable | everything | lighting, your own colours, sleep timer, knob; backup and restore |
| 2.4G receiver | everything, battery | lighting: effect, brightness, speed, colour slot |
| Bluetooth | battery, part of the settings | lighting: effect, brightness, speed, colour slot |

Not supported: per-key colours, key remapping, macros, firmware updates. Effect 18 (game mode) can
be chosen only over the cable.

## Safety

A wrong write to this keyboard family can leave a keyboard that no longer types until its firmware
is flashed again with the manufacturer's Windows tool. The app is built around not getting there.

- **Wireless changes are opt-in.** Each wireless link has its own switch, off by default, behind a
  dialog that says what is sent and what the worst case is.
- **Only whole, known settings are written.** Over Bluetooth the keyboard never returns its
  settings complete, so the app writes only from a block it read completely over the 2.4G receiver
  or wrote itself, and checks what it can read against that block before every write.
- **Every packet is confirmed.** The keyboard echoes each of the ten packets of a write. At the
  first missing or different echo the app stops and does not try again.
- **It stops when it cannot explain something.** A read-back with a byte nothing accounts for locks
  writing over Bluetooth. The lock does not lift by itself; from there the cable and a backup are
  the way back.
- **Certain commands are never sent.** The list, and the reasons, are in
  [`research/wireless-write-study.md`](research/wireless-write-study.md), section 12.

![The dialog shown before lighting changes over Bluetooth are allowed](docs/screenshots/bluetooth-consent-en.png)

On the author's keyboard, 16 writes over the 2.4G receiver and 24 over Bluetooth have been made so
far; every packet was confirmed, and complete reads afterwards matched what was sent. That is one
keyboard and one firmware. Yours may differ.

## Install

### Download

Get the `.dmg` from the [latest release](https://github.com/takvirus/hi75c-pro-mac/releases/latest),
open it and drag **Hi75C Pro** onto Applications. It needs an Apple Silicon Mac with macOS 26;
nothing else has to be installed.

The app is signed ad hoc, not notarised, so macOS will not open it the first time. Click **Done**,
then open System Settings → Privacy & Security and click **Open Anyway**. The image also holds the
guide named at the end of this section; read it first.

### Build from source

Requirements: an Apple Silicon Mac with macOS 26, Xcode's command-line tools (Swift 6.2), and
`libusb` from [Homebrew](https://brew.sh).

```bash
brew install libusb
```

```bash
git clone https://github.com/takvirus/hi75c-pro-mac.git
```

```bash
cd hi75c-pro-mac/hi75c-driver && Scripts/make-app.sh
```

The script writes `dist/build.noindex/Hi75C Pro.app`. Move it to Applications and open it; the setup guide takes
it from there.

For the 2.4G receiver and Bluetooth the app needs **Input Monitoring** (System Settings → Privacy &
Security). macOS ties that permission to the exact build, so after installing or building a new
version remove the app from the list and add it again. The app reads only the keyboard's own vendor report; it
does not read or store what you type.

Before the first use, read [`Read before installing.txt`](hi75c-driver/Guides/Read%20before%20installing.txt).

## Project layout

| Folder | What it is |
| --- | --- |
| [`hi75c-driver/`](hi75c-driver) | Swift package. `Hi75Core`: protocol, editing, backups. `Hi75USB`: the cable. `Hi75AppSupport`: every decision the app makes, testable without hardware. `Hi75App`: the window. `hi75ctl`: a command-line tool. |
| [`hi75c-app-ui/`](hi75c-app-ui) | The page the app shows: plain HTML, CSS and JavaScript, with a browser simulation of the keyboard and its own checks. |
| [`hi75c-pro/`](hi75c-pro) | The shortcut reference, usable on its own in any browser. |
| [`research/`](research) | Measurements and studies that the safety rules in the code refer to. |

Some comments cite `research/protocol-survey.md`. That file quotes other projects at length and is
not part of this repository.

## Development

```bash
cd hi75c-driver && swift test
```

```bash
cd hi75c-app-ui && node check.mjs
```

```bash
cd hi75c-pro && node check-data.mjs
```

To work on the interface without a keyboard, serve this folder, the one that holds `fonts/`, with
any static file server and open `/hi75c-app-ui/` in a browser. A panel at the bottom simulates the cable, the receiver, Bluetooth, and the
ways a write can end.

Things worth knowing before changing how the app talks to the keyboard:

- Every frame to a wireless link goes through three `IOHIDDeviceSetReport` call sites in
  `Sources/Hi75App/WirelessHID.swift`. `SafetyTests` pins who may reach them and fails when a new
  path appears.
- The types make an unchecked write hard to express: a block has to pass from "read" to "target"
  to "ready" before a packet can be made from it.
- `node check.mjs --places` fails when a text sends the owner to a tab or section that does not
  exist.

## Known limits

- Measured on one Hi75C Pro, the edition sold in Vietnam as "Phi Hành Gia" (Astronaut). Other
  editions, units, firmware versions and LEOBOG models are untested.
- Apple Silicon and macOS 26 only. The app is signed ad hoc, not notarised.
- Brightness and speed changes over Bluetooth are implemented and tested in simulation, but have not
  yet been tried on the keyboard.
- The sleep timer and knob settings read back correctly; whether the keyboard then behaves
  accordingly is for the owner to observe.

## Acknowledgements

The protocol was measured on the keyboard, and cross-checked against what the community has
published about this keyboard family, among others
[ddolls/OpenLeobog](https://github.com/ddolls/OpenLeobog),
[Steiner2/hi75-konfigurator](https://github.com/Steiner2/hi75-konfigurator),
[charleshuang13/leobog-hi75c-mac](https://github.com/charleshuang13/leobog-hi75c-mac),
[nuotu/leobog-one-webui](https://github.com/nuotu/leobog-one-webui) and
[not-ayan/openaula](https://github.com/not-ayan/openaula). Thank you to their authors.

## Disclaimer and licence

LEOBOG and Hi75C Pro are names of their owner; this project is not affiliated with or endorsed by
LEOBOG. You use the app at your own risk.

Released under the [MIT licence](LICENSE).

The app that `make-app.sh` builds contains a copy of [libusb](https://libusb.info), which is under
the LGPL 2.1; its licence is inside the app. The icons are from [Lucide](https://lucide.dev) (ISC).
The font is [Be Vietnam Pro](https://github.com/bettergui/BeVietnamPro) (SIL Open Font License 1.1); its
files are in `fonts/` and inside the app, which loads nothing from the network.
See [`THIRD-PARTY-NOTICES.md`](THIRD-PARTY-NOTICES.md).
