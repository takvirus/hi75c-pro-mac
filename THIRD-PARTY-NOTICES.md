# Third-party notices

Hi75C Pro for Mac is released under the [MIT licence](LICENSE). It uses the work of others, listed
here with their own licences.

## Lucide

The icons in `hi75c-app-ui/icons.js` and `hi75c-pro/icons.js` are from
[Lucide](https://lucide.dev), copied as drawing data by `hi75c-app-ui/tools/make-icons.mjs`. They
are under the ISC licence, and some of them, derived from Feather, under the MIT licence:

```text
ISC License

Copyright (c) for portions of Lucide are held by Cole Bemis 2013-2026 as part of Feather (MIT). All other copyright (c) for Lucide are held by Lucide Contributors 2026.

Permission to use, copy, modify, and/or distribute this software for any
purpose with or without fee is hereby granted, provided that the above
copyright notice and this permission notice appear in all copies.

THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES
WITH REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF
MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR
ANY SPECIAL, DIRECT, INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES
WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN
ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT OF
OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.

---

The MIT License (MIT) (for portions derived from Feather)

Copyright (c) 2013-2026 Cole Bemis

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## libusb

The app talks to the keyboard over the cable through [libusb](https://libusb.info), under the GNU
Lesser General Public License, version 2.1. It is linked dynamically. This repository does not
contain libusb: `make-app.sh` copies the library installed by Homebrew into the app it builds, as
`Contents/Frameworks/libusb-1.0.0.dylib`, where it can be replaced by another build of the same
library, and copies its licence to `Contents/Resources/licenses/libusb-COPYING.txt`. The source
code is at <https://github.com/libusb/libusb>.

## Be Vietnam Pro

The font of both pages is [Be Vietnam Pro](https://github.com/bettergui/BeVietnamPro), copyright 2021
The Be Vietnam Pro Project Authors, under the SIL Open Font License, version 1.1. Six of its files, in
three weights and for the Latin and the Vietnamese letters, are in this repository, in `fonts/`, and in
the app, in `Contents/Resources/ui/fonts/`. They are unchanged from the package
`@fontsource/be-vietnam-pro` 5.3.1. The licence is beside them as [`fonts/OFL.txt`](fonts/OFL.txt), and
in the app as `Contents/Resources/licenses/Be-Vietnam-Pro-OFL.txt`.
