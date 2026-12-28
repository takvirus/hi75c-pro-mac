#!/bin/bash
# Copies the web UI as it ships into the folder $1. The tests use this too, so what they check
# is what the app contains.
set -euo pipefail

[ $# -eq 1 ] || { echo "usage: copy-ui.sh <target folder>" >&2; exit 64; }
repo="$(cd "$(dirname "$0")/../.." && pwd)"

# copy <source folder> <target folder> <development file to leave out>; the folder tools stays out, too
copy() {
    [ -f "$1/index.html" ] || { echo "error: $1/index.html is missing" >&2; exit 1; }
    mkdir -p "$2"
    rsync -a --exclude '.*' --exclude "/$3" --exclude '/tools' "$1/" "$2/"
}

copy "$repo/hi75c-app-ui" "$1" check.mjs
copy "$repo/hi75c-pro" "$1/shortcuts" check-data.mjs
