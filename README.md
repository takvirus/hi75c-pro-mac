# Hi75C Pro for Mac

An unofficial macOS app for the LEOBOG Hi75C Pro mechanical keyboard. It replaces the Fn shortcuts
with a window: pick a lighting effect, brightness, speed and colour, see which OS mode the keyboard
is in, read the battery, and keep backups of the keyboard's settings.

Current version: 0.15.0. The interface is in Vietnamese and English.

This project is not affiliated with LEOBOG. It talks to the keyboard with commands that were worked
out by measurement on one keyboard. Read `hi75c-driver/Guides/Read before installing.txt` before
using it on yours.

## What works

| Link | Read | Write |
| --- | --- | --- |
| USB-C cable | all settings | lighting, custom colours, sleep timer, knob mode; backup and restore |
| 2.4G receiver | all settings, battery | lighting (effect, brightness, speed, colour) |
| Bluetooth | battery, part of the settings | lighting, from a complete read made over 2.4G first |

Wireless writes are off until switched on in the Keyboard tab, each behind its own consent dialog.
Over Bluetooth the keyboard never returns its settings whole, so the app writes only from a block it
read completely over the 2.4G receiver or wrote itself, checks what it can read before every write,
and stops for good if a read-back shows a byte nothing explains.

## Layout

| Folder | What it is |
| --- | --- |
| `hi75c-driver/` | Swift package: `Hi75Core` (protocol, backups), `Hi75USB`, `Hi75AppSupport` (the app's decisions, testable without hardware), `Hi75App` (the window), `hi75ctl` (command line) |
| `hi75c-app-ui/` | The page the app shows, plain HTML/CSS/JS, with a browser simulation and `check.mjs` |
| `hi75c-pro/` | The first tool: a searchable reference of the Fn shortcuts |
| `research/` | Measurements and studies the safety rules in the code refer to |

Some comments cite `research/protocol-survey.md`. That file quotes other projects at length and is
not in this repository.

## Build and check

Needs macOS 26, Swift 6.2, Node, and `libusb` from Homebrew.

```bash
cd hi75c-driver && swift test
```

```bash
cd hi75c-app-ui && node check.mjs
```

```bash
cd hi75c-pro && node check-data.mjs
```

```bash
cd hi75c-driver && Scripts/make-app.sh
```

`make-app.sh` writes `dist/Hi75C Pro.app`, signed ad hoc. macOS ties the Input Monitoring grant to
that signature, so after every new build the app has to be removed from and added back to
System Settings → Privacy & Security → Input Monitoring.

## Safety rules worth knowing before changing the code

- `research/wireless-write-study.md`, section 12, lists commands that must never be sent. A keyboard
  of this family stopped working after a settings block that was not read from itself was written
  to it over the air.
- All frames to the wireless links go through three `IOHIDDeviceSetReport` call sites in
  `Sources/Hi75App/WirelessHID.swift`; `SafetyTests` pins who may reach them.
- `node check.mjs --places` fails when a text points the owner to a tab or section that does not exist.
