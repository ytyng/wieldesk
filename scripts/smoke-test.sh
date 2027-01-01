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

press_release_shortcut() {
  osascript -l JavaScript <<'JS'
ObjC.import('CoreGraphics')
const keys = [[59, 0x40001], [58, 0x80020], [55, 0x100008], [53, 0]]
let flags = 0
function post(code, isDown) {
  const event = $.CGEventCreateKeyboardEvent(null, code, isDown)
  $.CGEventSetFlags(event, flags)
  $.CGEventPost($.kCGHIDEventTap, event)
  delay(0.03)
}
for (const [code, flag] of keys) { flags |= flag; post(code, true) }
for (const [code, flag] of keys.reverse()) { flags &= ~flag; post(code, false) }
JS
}

failed=0

# A Dock that hides automatically, as many people have it.
defaults write com.apple.dock autohide -bool true
defaults write com.apple.dock autohide-delay -float 0
killall Dock
sleep 3
size=$(sips -g pixelWidth -g pixelHeight "$OUT/list.png" | awk '/pixel/ { print $2 }' | paste -sd x -)
width=${size%x*}
height=${size#*x}
echo "display: $size"

# Whether the Dock slides out when the pointer comes to the edge.
dock_comes_out() { # name
  local place
  for place in away edge; do
    if [ "$place" = away ]; then point $((width / 2)) $((height / 2)); else point $((width / 2)) $((height - 1)); fi
    sleep 2
    screencapture -x "$OUT/dock-$1-$place.png"
    sips -s format bmp "$OUT/dock-$1-$place.png" --out "$OUT/dock-$place.bmp" > /dev/null
  done
  local changed
  changed=$(python3 scripts/compare-pictures.py "$OUT/dock-away.bmp" "$OUT/dock-edge.bmp" 60)
  echo "Dock, $1: $changed pixels changed at the bottom"
  [ "$changed" -gt 3000 ]
}

capture_state() {
  log show --last 1m --style compact --predicate 'subsystem == "com.ytyng.wieldesk"' | sed -n 's/.*keys: //p' | tail -n 1
}

dock_comes_out without-a-session || { echo "Error: the Dock does not come out at all, so this proves nothing." >&2; exit 1; }

# Started from here and not through open, the app may use this shell's
# permission to control the Mac, if it has one. Then open makes it active.
dist/Wieldesk.app/Contents/MacOS/wieldesk --connect "fake server" 2> "$OUT/dock.log" &
app=$!
started+=("$app")
sleep 3
open "$PWD/dist/Wieldesk.app"
sleep 2
state=$(capture_state)
echo "keys in a normal window: $state"
if [ "$state" = captured ]; then
  ! dock_comes_out captured || { echo "Error: the Dock came out while the keys are captured." >&2; failed=1; }
  press_release_shortcut
  sleep 1
  echo "keys after the shortcut: $(capture_state)"
else
  echo "::warning::No permission here: the Dock was not tried while the keys are captured."
fi
dock_comes_out released || { echo "Error: the Dock stays away while the keys are not captured." >&2; failed=1; }
kill "$app"
wait "$app" 2>/dev/null || true

# Full screen with a remote screen of the size of this one: every pixel must
# arrive as it is, also with the pointer at the edges where the local menu bar
# and Dock would come out.
python3 scripts/fake-server.py 5998 "$size" > "$OUT/checkerboard.log" &
server=$!
started+=("$server")
sleep 1

# Through open, so that the app becomes the active one.
start_full_screen() {
  open -n "$PWD/dist/Wieldesk.app" --stderr "$PWD/$OUT/full-screen.log" --args --connect 127.0.0.1:5998 --full-screen
  for _ in $(seq 40); do
    app=$(pgrep -f "$PWD/dist/Wieldesk.app/Contents/MacOS/wieldesk" || true)
    [ -z "$app" ] || break
    sleep 0.1
  done
  started+=("$app")
}

stop_app() {
  kill "$app" || { echo "Error: Wieldesk is not running any more." >&2; exit 1; }
  sleep 1
}

compare() { # name [rows]: whether the screen is the remote one, pixel for pixel
  screencapture -x "$OUT/full-screen-$1.png"
  sips -s format bmp "$OUT/full-screen-$1.png" --out "$OUT/$1.bmp" > /dev/null
  python3 scripts/compare-checkerboard.py "$OUT/$1.bmp" "$@"
}

must_have_left() { # name
  if compare "$1" 10; then
    echo "Error: still in full screen after: $1" >&2
    failed=1
  fi
}

start_full_screen
sleep 4
screencapture -x "$OUT/full-screen-hint.png"
sleep 8
for edge in middle top bottom; do
  case $edge in
    middle) point $((width / 2)) $((height / 2)) ;;
    top) point $((width / 4)) 0 ;;
    bottom) point $((width / 2)) $((height - 1)) ;;
  esac
  sleep 3
  compare "$edge" || failed=1
done

press_release_shortcut
sleep 4
must_have_left shortcut
downs=$(grep -c "^key .* down" "$OUT/checkerboard.log" || true)
ups=$(grep -c "^key .* up" "$OUT/checkerboard.log" || true)
echo "keys: $downs down, $ups up"
[ "$downs" -gt 0 ] && [ "$downs" = "$ups" ] || { echo "Error: a key stayed down, or none came." >&2; failed=1; }
stop_app

# The shortcut before and in the middle of the animation.
for delay in 0 0.3 0.6; do
  screens=$(grep -c "screen sent" "$OUT/checkerboard.log")
  start_full_screen
  for _ in $(seq 100); do
    [ "$(grep -c "screen sent" "$OUT/checkerboard.log")" = "$screens" ] || break
    sleep 0.1
  done
  sleep "$delay"
  press_release_shortcut
  sleep 5
  must_have_left "animation-$delay"
  stop_app
done

start_full_screen
sleep 5
kill "$server"
sleep 4
must_have_left end-of-the-session
stop_app
cat "$OUT/checkerboard.log" | tail -n 40
exit "$failed"
