#!/bin/bash
# Launches the debug build (make app-build) as a NEW instance with its own HV_DATA_DIR, waits,
# screenshots its main window, then kills that instance. Never touches /Applications/Hektro.app.
# It relies on `open` activating the new instance for the wait (macOS does not draw terminals of a
# hidden window); it does not bring the window to the front explicitly.
# Whatever happens after the instance is found, an EXIT trap kills that one pid and unregisters the copy.
# Set SHOT_WINDOW=<title substring> to capture that window instead of the largest one.
# Usage: scripts/dev-shot.sh OUT.png SECONDS [KEY=VALUE ...]   (extra args become launch env vars)
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
app="$here/../build/dd/Build/Products/Debug/Hektro.app"
app="$(cd "$app" && pwd)"
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
pid=""
cleanup() {
    # Only the pid this script found; never a name-based kill (the user's Hektro shares the name).
    [ -n "$pid" ] && kill "$pid" 2>/dev/null || true
    # Otherwise Spotlight/Dock may later open this dev copy instead of the user's /Applications one.
    "$lsregister" -u "$app" || true
}
trap cleanup EXIT
out=$1; wait=$2; shift 2
data=$(mktemp -d /tmp/hvshot-XXXX)
# A session inside Hektro has HV_OPEN_PROJECT set; it would open that project over the spike cards.
envargs=(--env "HV_DATA_DIR=$data" --env "HV_OPEN_PROJECT=")
for kv in "$@"; do envargs+=(--env "$kv"); done
open -n -F "${envargs[@]}" "$app"
sleep "$wait"
pid=$(pgrep -n -f "$app/Contents/MacOS/Hektro" || true)
if [ -z "$pid" ]; then
    echo "dev Hektro did not start" >&2
    exit 1
fi
wid=$(swift "$here/window-id.swift" "$pid" ${SHOT_WINDOW:+"$SHOT_WINDOW"})
mkdir -p "$(dirname "$out")"
screencapture -x -o -l "$wid" "$out"
echo "pid=$pid window=$wid data=$data shot=$out"
