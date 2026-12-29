#!/bin/bash
# Builds dist/build.noindex/Hi75C Pro.app. Spotlight looks into no folder with such a name, so the app
# in Applications stays the only one it finds. Safe to run again: the app is put together in a scratch folder and
# replaces the old one only after every check has passed. Never runs the app or hi75ctl.
set -euo pipefail
trap 'echo "error: make-app.sh stopped at line $LINENO" >&2' ERR

package="$(cd "$(dirname "$0")/.." && pwd)"
dist="$(cd "$package/.." && pwd)/dist/build.noindex"
name="Hi75C Pro"
bundle_id="local.hi75c.pro"
libusb="libusb-1.0.0.dylib"
libusb_source="/opt/homebrew/opt/libusb/lib/$libusb"
libusb_licence="/opt/homebrew/opt/libusb/COPYING"
notices="$(cd "$package/.." && pwd)/THIRD-PARTY-NOTICES.md"
font_licence="$(cd "$package/.." && pwd)/fonts/OFL.txt"

fail() { echo "error: $*" >&2; exit 1; }
source "$package/Scripts/scan-paths.sh"
checkout="$(cd "$package/.." && pwd)"

version="$(sed -n 's/^ *static let version = "\([0-9][0-9.]*\)"$/\1/p' "$package/Sources/Hi75Core/Storage.swift")"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "no version found in Storage.swift (got '$version')"

# The app carries a copy of libusb, so it carries the licence too. Checked before the long build.
grep -q "GNU LESSER GENERAL PUBLIC LICENSE" "$libusb_licence" || fail "libusb's licence is not at $libusb_licence"
[[ -s "$notices" ]] || fail "there is no $notices"
grep -q "SIL OPEN FONT LICENSE Version 1.1" "$font_licence" || fail "the font's licence is not at $font_licence"

echo "== Building $name $version"
swift build --package-path "$package" -c release --product Hi75App
swift build --package-path "$package" -c release --product hi75ctl
bin="$(swift build --package-path "$package" -c release --show-bin-path)"

work="$package/.build/make-app"
rm -rf "$work"
app="$work/$name.app"
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Frameworks" "$contents/Resources"

echo "== Assembling"
cp "$bin/Hi75App" "$contents/MacOS/$name"
cp "$bin/hi75ctl" "$contents/MacOS/hi75ctl"
cp -L "$libusb_source" "$contents/Frameworks/$libusb"
chmod 755 "$contents/Frameworks/$libusb"
bash "$package/Scripts/copy-ui.sh" "$contents/Resources/ui"
mkdir -p "$contents/Resources/licenses"
cp "$libusb_licence" "$contents/Resources/licenses/libusb-COPYING.txt"
cp "$notices" "$contents/Resources/licenses/THIRD-PARTY-NOTICES.md"
cp "$font_licence" "$contents/Resources/licenses/Be-Vietnam-Pro-OFL.txt"

cat > "$contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>$bundle_id</string>
    <key>CFBundleName</key><string>$name</string>
    <key>CFBundleDisplayName</key><string>$name</string>
    <key>CFBundleExecutable</key><string>$name</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleShortVersionString</key><string>$version</string>
    <key>CFBundleVersion</key><string>$version</string>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleLocalizations</key><array><string>vi</string><string>en</string></array>
    <key>LSMinimumSystemVersion</key><string>26.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSSupportsAutomaticTermination</key><false/>
    <key>NSSupportsSuddenTermination</key><false/>
</dict>
</plist>
PLIST
plutil -lint -s "$contents/Info.plist"

echo "== Drawing the icon"
swiftc -swift-version 5 -o "$work/make-icon" "$package/Scripts/make-icon.swift"
"$work/make-icon" "$work/AppIcon.iconset"
iconutil --convert icns --output "$contents/Resources/AppIcon.icns" "$work/AppIcon.iconset"

echo "== Pointing the binaries at the bundled libusb"
install_name_tool -id "@rpath/$libusb" "$contents/Frameworks/$libusb"
for binary in "$contents/MacOS/$name" "$contents/MacOS/hi75ctl"; do
    old="$(otool -L "$binary" | awk -v lib="$libusb" 'index($1, lib) { print $1 }')"
    [ -n "$old" ] || fail "$binary does not link $libusb"
    install_name_tool -change "$old" "@rpath/$libusb" -add_rpath "@executable_path/../Frameworks" "$binary"
done

# The debug entries of the symbol table name every source and object file by its full path, and so
# the owner of this Mac. -x removes them and the names of all local symbols, which nothing needs at
# run time and which are over a third of each file. The bundled libusb has no such paths and stays
# as Homebrew built it. Before signing: it changes the files.
echo "== Removing the paths of this machine"
for binary in "$contents/MacOS/$name" "$contents/MacOS/hi75ctl"; do
    strip -x "$binary"
done

echo "== Signing, inside out"
codesign --force --sign - "$contents/Frameworks/$libusb"
codesign --force --sign - --identifier "$bundle_id.hi75ctl" "$contents/MacOS/hi75ctl"
codesign --force --sign - "$app"

echo "== Checking"
codesign --verify --deep --strict --verbose=2 "$app"
for binary in "$contents/MacOS/$name" "$contents/MacOS/hi75ctl" "$contents/Frameworks/$libusb"; do
    links="$(otool -L "$binary")"
    # Positive control first: the listing does show libusb.
    grep -q "@rpath/$libusb" <<< "$links" || fail "$binary does not use the bundled $libusb"
    if grep -q "/opt/homebrew" <<< "$links"; then fail "$binary still links to Homebrew: $links"; fi
    if otool -l "$binary" | grep -q "/opt/homebrew"; then fail "$binary still has a Homebrew path"; fi
    echo "$(basename "$binary"): $(grep -c "" <<< "$links") lines from otool -L, libusb from @rpath, no /opt/homebrew"
done
[ -z "$(find "$contents/Resources" -name '.*' -o -name '*.mjs')" ] || fail "development files in the bundle"
cmp "$libusb_licence" "$contents/Resources/licenses/libusb-COPYING.txt" || fail "libusb's licence is not in the bundle"
cmp "$notices" "$contents/Resources/licenses/THIRD-PARTY-NOTICES.md" || fail "the notices are not in the bundle"
cmp "$font_licence" "$contents/Resources/licenses/Be-Vietnam-Pro-OFL.txt" || fail "the font's licence is not in the bundle"

# As it will be given away, signatures included. First the control: what was built still has them.
require_scan_sees "$bin/Hi75App" "$checkout"
require_no_paths "$app" "$checkout"
echo "Paths of this machine: none in $scan_files files; the scan does find them in the executable before strip"

mkdir -p "$dist"
rm -rf "$dist/$name.app"
mv "$app" "$dist/$name.app"
# Builds before 0.16 put it here, where Spotlight shows it as a second app.
left_over="$(dirname "$dist")/$name.app"
rm -rf "$left_over"
codesign --verify --deep --strict "$dist/$name.app"
echo "== Done: $dist/$name.app"
echo "Files in Resources/ui: $(find "$dist/$name.app/Contents/Resources/ui" -type f | wc -l | tr -d ' ')"
echo "Size: $(du -sh "$dist/$name.app" | cut -f1 | tr -d ' ')"
