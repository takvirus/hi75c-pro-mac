#!/bin/bash
# Packs dist/build.noindex/Hi75C Pro.app into dist/Hi75C-Pro-<version>.dmg, with a link to /Applications, the
# guides of the folder Guides and the notices of the libraries and icons used. Safe to run again: the image is made in a scratch folder, mounted
# read-only and compared, and only then put into dist. Never runs or installs the app.
set -euo pipefail
trap 'echo "error: make-dmg.sh stopped at line $LINENO" >&2' ERR

package="$(cd "$(dirname "$0")/.." && pwd)"
dist="$(cd "$package/.." && pwd)/dist"
name="Hi75C Pro"
app="$dist/build.noindex/$name.app"
notices="THIRD-PARTY-NOTICES.md"

fail() { echo "error: $*" >&2; exit 1; }
source "$package/Scripts/scan-paths.sh"
checkout="$(cd "$package/.." && pwd)"

# An image with wireless writing is given away only with guides that tell the reader about it: over
# Bluetooth and over 2.4G, nothing is written until the reader turns a switch on.
experimental="$(sed -n 's/^ *static let hasExperimentalWirelessWriting = \(.*\)$/\1/p' "$package/Sources/Hi75Core/Storage.swift")"
[[ "$experimental" == "true" || "$experimental" == "false" ]] || fail "hasExperimentalWirelessWriting in Storage.swift is neither a plain true nor a plain false (got '$experimental')"
if [[ "$experimental" == "true" ]]; then
    for guide in "$package"/Guides/*.txt; do
        for word in Bluetooth 2.4G; do
            grep -qF "$word" "$guide" || fail "this build can write without the cable, and $guide does not mention $word"
        done
    done
fi

version="$(sed -n 's/^ *static let version = "\([0-9][0-9.]*\)"$/\1/p' "$package/Sources/Hi75Core/Storage.swift")"
[[ -d "$app" ]] || fail "there is no $app; run make-app.sh first"
built="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")"
[[ -n "$version" && "$built" == "$version" ]] || fail "$app is $built, the sources are $version; run make-app.sh first"
codesign --verify --deep --strict "$app" || fail "the signature of the app does not hold"
require_no_paths "$app" "$checkout"
app_files=$scan_files
image="$dist/Hi75C-Pro-$version.dmg"

work="$package/.build/make-dmg"
stage="$work/stage"
mount="$work/mount"
rm -rf "$work"
mkdir -p "$stage" "$mount"
cleanup() { if mount | grep -qF " on $mount "; then hdiutil detach "$mount" -quiet; fi; }
trap cleanup EXIT

echo "== Collecting $name $version"
ditto "$app" "$stage/$name.app"
ln -s /Applications "$stage/Applications"
guides=0
for guide in "$package"/Guides/*.txt; do
    grep -q '{version}' "$guide" || fail "no {version} in $guide"
    sed "s/{version}/$version/g" "$guide" > "$stage/$(basename "$guide")"
    guides=$((guides + 1))
done
[[ $guides -eq 2 ]] || fail "expected two guides, found $guides"
cp "$package/../$notices" "$stage/$notices"
# All of it again as it goes into the image: the app, the guides and the notices.
require_no_paths "$stage" "$checkout"
[[ $scan_files -eq $((app_files + guides + 1)) ]] || fail "expected $((app_files + guides + 1)) files to go into the image, found $scan_files"

echo "== Making the image"
hdiutil create -quiet -volname "$name $version" -srcfolder "$stage" -fs APFS -format UDZO "$work/image.dmg"

echo "== Checking the image"
hdiutil verify -quiet "$work/image.dmg" || fail "the image is damaged"
hdiutil attach -quiet -readonly -nobrowse -noautoopen -mountpoint "$mount" "$work/image.dmg"
found="$(cd "$mount" && find . -mindepth 1 -maxdepth 1 ! -name '.*' | wc -l | tr -d ' ')"
[[ "$found" == 5 ]] || fail "expected 5 things in the image, found $found"
[[ "$(readlink "$mount/Applications")" == /Applications ]] || fail "the link to /Applications is wrong"
codesign --verify --deep --strict "$mount/$name.app" || fail "the signature does not hold in the image"
diff -r "$app" "$mount/$name.app" || fail "the app in the image is not $app"
for guide in "$stage"/*.txt; do
    cmp "$guide" "$mount/$(basename "$guide")" || fail "a guide differs"
    grep -q "$version" "$mount/$(basename "$guide")" || fail "a guide does not say $version"
done
cmp "$package/../$notices" "$mount/$notices" || fail "the notices differ"
if touch "$mount/x" 2>/dev/null; then fail "the image can be written to"; fi
hdiutil detach "$mount" -quiet

mv -f "$work/image.dmg" "$image"
echo "== Done: $image"
echo "   $app_files files of the app, no paths of this machine, $guides guides, $(du -h "$image" | cut -f1 | tr -d ' ')"
