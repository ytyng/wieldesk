#!/usr/bin/env bash
# Starts dist/Wieldesk.app without a connection, with one to
# scripts/fake-server.py, and in full screen, and takes pictures of the screen.
# For the test workflow: it writes a configuration file, so it refuses to run
# where there is one already.
#
#   scripts/smoke-test.sh OUTPUT_FOLDER
set -euo pipefail

cd "$(dirname "$0")/.."
OUT=$1
mkdir -p "$OUT"
CONFIG="$HOME/.config/wieldesk/config.yaml"
[ ! -e "$CONFIG" ] || { echo "Error: $CONFIG exists." >&2; exit 1; }

started=()
trap 'kill "${started[@]}" 2>/dev/null || true; rm -f "$CONFIG"' EXIT
mkdir -p "$(dirname "$CONFIG")"
# The connection comes from a command, as it would from 1Password.
cat > "$OUT/connections.yaml" <<'YAML'
connections:
  - name: fake server
    protocol: vnc
    host: 127.0.0.1
    port: 5999
YAML
cat > "$CONFIG" <<YAML
settings:
  release_shortcut: control+option+command+escape
config_override_command: cat "$PWD/$OUT/connections.yaml"
YAML

python3 scripts/fake-server.py 5999 > "$OUT/server.log" &
started+=($!)

run() { # picture arguments...
  local picture=$1; shift
  dist/Wieldesk.app/Contents/MacOS/wieldesk "$@" 2> "$OUT/$picture.log" &
  local app=$!
  started+=("$app")
  sleep 8
  screencapture -x "$OUT/$picture.png"
  kill -0 "$app" || { echo "Error: Wieldesk is not running any more." >&2; cat "$OUT/$picture.log" >&2; exit 1; }
  kill "$app"
  wait "$app" 2>/dev/null || true
}

run list
run session --connect "fake server"

cat "$OUT/server.log"
grep -q "screen sent" "$OUT/server.log" || { echo "Error: the app never asked for the screen." >&2; exit 1; }

# Full screen with a remote screen of the size of this one: every pixel must
# arrive as it is, also with the pointer at the edges where the local menu bar
# and Dock would come out.
size=$(sips -g pixelWidth -g pixelHeight "$OUT/list.png" | awk '/pixel/ { print $2 }' | paste -sd x -)
echo "display: $size"
python3 scripts/fake-server.py 5998 "$size" > "$OUT/checkerboard.log" &
server=$!
started+=("$server")
sleep 1

# Through open, so that the app becomes the active one.
open -n "$PWD/dist/Wieldesk.app" --stderr "$PWD/$OUT/full-screen.log" --args --connect 127.0.0.1:5998 --full-screen
sleep 4
screencapture -x "$OUT/full-screen-hint.png"
app=$(pgrep -f "$PWD/dist/Wieldesk.app/Contents/MacOS/wieldesk")
started+=("$app")
sleep 10

point() { # x y, in points from the top left
  osascript -l JavaScript - "$1" "$2" <<'JS'
ObjC.import('CoreGraphics')
function run([x, y]) {
  // In steps: the menu bar reacts to a pointer that arrives, not one that is there.
  for (const offset of [60, 30, 10, 3, 0]) {
    const to = { x: +x, y: +y < 100 ? +y + offset : +y - offset }
    $.CGWarpMouseCursorPosition(to)
    $.CGEventPost($.kCGHIDEventTap, $.CGEventCreateMouseEvent(null, $.kCGEventMouseMoved, to, 0))
    delay(0.1)
  }
}
JS
}

failed=0
width=${size%x*}
height=${size#*x}
for edge in middle top bottom; do
  case $edge in
    middle) point $((width / 2)) $((height / 2)) ;;
    top) point $((width / 4)) 0 ;;
    bottom) point $((width / 2)) $((height - 1)) ;;
  esac
  sleep 3
  screencapture -x "$OUT/full-screen-$edge.png"
  sips -s format bmp "$OUT/full-screen-$edge.png" --out "$OUT/$edge.bmp" > /dev/null
  python3 scripts/compare-checkerboard.py "$OUT/$edge.bmp" "$edge" || failed=1
done

# Without a session the app must give the menu bar back.
kill "$server"
sleep 5
screencapture -x "$OUT/full-screen-left.png"
kill -0 "$app" || { echo "Error: Wieldesk did not survive the end of the session." >&2; exit 1; }
tail -n 5 "$OUT/checkerboard.log"
exit "$failed"
