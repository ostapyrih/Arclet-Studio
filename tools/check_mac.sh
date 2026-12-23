#!/bin/bash
# Install from the disk image like a new user, run a game, check a downloaded update.
set -euo pipefail
dist=$(cd "$(dirname "$0")/../dist" && pwd) work=$(mktemp -d)
app="/Applications/Arclet Studio.app"
studio() {  # what Finder gives a program: no PATH of the terminal
  local program="$1/Contents/MacOS/Arclet Studio"; shift
  env -i HOME="$HOME" USER="$USER" TMPDIR="$work" LANG=en_US.UTF-8 PATH=/usr/bin:/bin:/usr/sbin:/sbin \
    ARCLET_HOME="$work/Дані Arclet" "$program" "$@"
}
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$work/image" "$dist"/ArcletStudio-*.dmg
test "$(readlink "$work/image/Applications")" = /Applications
ditto "$work/image/Arclet Studio.app" "$app"
hdiutil detach -quiet "$work/image"
# Files a browser brought, after the person allowed the app.
spctl --status || true
xattr -r -w com.apple.quarantine "00c3;$(printf %x "$(date +%s)");Safari;" "$app"
lipo -archs "$app/Contents/MacOS/Arclet Studio"
for step in core windows game; do
  echo "$step"; studio "$app" "--smoke-$step"
done
# Nothing may write into the app: its signature would break.
codesign --verify --deep --strict "$app"

mkdir "$work/update"
"$app/Contents/Resources/updater/python/bin/python3" -IB - "$PWD/tools" "$dist"/desktop-*.tar.gz "$work/update" <<'PY'
import sys
from pathlib import Path
sys.path.insert(0, sys.argv[1])
import updater
updater.extract(Path(sys.argv[2]), Path(sys.argv[3]))
PY
codesign --verify --deep --strict "$work/update/Arclet Studio.app"
studio "$work/update/Arclet Studio.app" --smoke-core

# A look at the real window, for people.
xattr -dr com.apple.quarantine "$app"
open "$app"; sleep 12
screencapture -x "$dist/../mac-window.png" || true
pkill -f "$app/Contents/MacOS" || true
rm -rf "$app"
