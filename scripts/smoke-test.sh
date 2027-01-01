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

press() { # key codes of modifiers, then of a key
  osascript -l JavaScript - "$@" <<'JS'
ObjC.import('CoreGraphics')
const flagsOf = { 59: 0x40001, 58: 0x80020, 55: 0x100008 }
function run(codes) {
  const keys = codes.map(code => [+code, flagsOf[code] || 0])
  let flags = 0
  function post(code, isDown) {
    const event = $.CGEventCreateKeyboardEvent(null, code, isDown)
    $.CGEventSetFlags(event, flags)
    $.CGEventPost($.kCGHIDEventTap, event)
    delay(0.03)
  }
  for (const [code, flag] of keys) { flags |= flag; post(code, true) }
  for (const [code, flag] of keys.reverse()) { flags &= ~flag; post(code, false) }
}
JS
}
key() { # code down|up: one half of a key press
  osascript -l JavaScript - "$1" "$2" <<'JS'
ObjC.import('CoreGraphics')
function run([code, half]) {
  $.CGEventPost($.kCGHIDEventTap, $.CGEventCreateKeyboardEvent(null, +code, half === 'down'))
  delay(0.05)
}
JS
}
press_release_shortcut() { press 59 58 55 53; }
press_full_screen() { press 59 55 3; }

swiftc -O -o "$OUT/pointer" scripts/smoke-test/pointer.swift &
compilers=($!)
clang -fobjc-arc -framework Cocoa -o "$OUT/second-display" scripts/smoke-test/second-display.m &
compilers+=($!)
for compiler in "${compilers[@]}"; do wait "$compiler"; done

failed=0

size=$(sips -g pixelWidth -g pixelHeight "$OUT/list.png" | awk '/pixel/ { print $2 }' | paste -sd x -)
width=${size%x*}
height=${size#*x}
echo "display: $size"

# A Dock that hides automatically, as many people have it, and a second display.
defaults write com.apple.dock autohide -bool true
killall Dock
"$OUT/second-display" &
second_display=$!
started+=("$second_display")
sleep 4
"$OUT/pointer" displays | tee "$OUT/displays.txt"

shots() { # name
  local files=() i=0
  while read -r _; do files+=("$OUT/dock-$1-display$i.png"); i=$((i + 1)); done < "$OUT/displays.txt"
  screencapture -x "${files[@]}"
}

# On how many displays the Dock slides out when the pointer pushes against the
# edge. A pointer that only rests there does not bring it out.
dock_displays() { # name
  local count=0 i=0 x y w h place changed
  while read -r x y w h; do
    "$OUT/pointer" push $((x + w / 2)) $((y + h / 2)) 0.1
    sleep 1.5
    shots "$1-away$i"
    "$OUT/pointer" push $((x + w / 2)) $((y + h - 1)) 2
    shots "$1-edge$i"
    for place in away edge; do
      sips -s format bmp "$OUT/dock-$1-$place$i-display$i.png" --out "$OUT/dock-$place.bmp" > /dev/null
    done
    changed=$(python3 scripts/compare-pictures.py "$OUT/dock-away.bmp" "$OUT/dock-edge.bmp" 60)
    echo "Dock, $1, display $i: $changed pixels changed at the bottom" >&2
    [ "$changed" -le 3000 ] || count=$((count + 1))
    i=$((i + 1))
  done < "$OUT/displays.txt"
  echo "$count"
}
displays=$(wc -l < "$OUT/displays.txt" | tr -d ' ')

expect_dock() { # name displays
  local count
  count=$(dock_displays "$1")
  [ "$count" = "$2" ] || { echo "Error: the Dock came out on $count displays instead of $2: $1" >&2; failed=1; }
}

app_log() {
  log show --last 2m --style compact --predicate 'subsystem == "com.ytyng.wieldesk"'
}

capture_state() {
  app_log | sed -n 's/.*keys: //p' | tail -n 1
}

expect_dock without-a-session "$displays"
[ "$failed" = 0 ] || { echo "Error: the Dock does not come out at all, so this proves nothing." >&2; exit 1; }

# Started from here and not through open, the app may use this shell's
# permission to control the Mac, if it has one. A click on the remote screen
# makes it active; open would bring up the connection list.
read -r main_x main_y main_width main_height < "$OUT/displays.txt"
click_remote_screen() {
  "$OUT/pointer" click $((main_x + main_width / 2)) $((main_y + main_height / 2))
}

for mode in window full-screen; do
  arguments=(--connect "fake server")
  [ "$mode" = window ] || arguments+=(--full-screen)
  dist/Wieldesk.app/Contents/MacOS/wieldesk "${arguments[@]}" 2> "$OUT/dock-$mode.log" &
  app=$!
  started+=("$app")
  sleep 3
  click_remote_screen
  sleep 1
  screencapture -x "$OUT/$mode-start.png"
  sleep 1
  state=$(capture_state)
  echo "keys in $mode: $state"
  if [ "$state" = captured ]; then
    expect_dock "$mode-captured" 0
  else
    echo "::warning::No permission here: the Dock was not tried while the keys are captured."
  fi
  press_release_shortcut
  sleep 1
  after=$(capture_state)
  echo "keys after the shortcut: $after"
  [ "$state" != captured ] || [ "$after" = releasedByUser ] || { echo "Error: the keys are not released." >&2; failed=1; }
  expect_dock "$mode-released" "$displays"
  app_log | grep "presentation:" | sed 's/.*presentation/presentation/' | tail -n 8
  kill "$app"
  wait "$app" 2>/dev/null || true
done
# The connection list, with real clicks: the session covers the first display,
# so the list has to be on the second.
covers_display() {
  app_log | sed -n 's/.*presentation:.*full screen \([a-z]*\),.*/\1/p' | tail -n 1
}

expect() { # what actual wanted
  echo "list, $1: $2"
  [ "$2" = "$3" ] || { echo "Error: $1 should be $3." >&2; failed=1; }
}

click_button() { # title
  local display x y
  read -r display x y < <("$OUT/pointer" find "$app" "$1" || true)
  if [ "$display" = none ]; then
    echo "Error: there is no button \"$1\" to press." >&2
    failed=1
    return
  fi
  expect "the display of \"$1\"" "$display" 1
  "$OUT/pointer" click "$x" "$y"
  sleep 1.5
}

list_shots() { screencapture -x "$OUT/manage-$1-0.png" "$OUT/manage-$1-1.png"; }
count() { grep -c "$1" "$OUT/server.log" || true; }

dist/Wieldesk.app/Contents/MacOS/wieldesk --connect localhost:5999 --full-screen 2> "$OUT/manage.log" &
app=$!
started+=("$app")
sleep 4
click_remote_screen
sleep 1
if [ "$(capture_state)" = captured ]; then
  list_shots full-screen
  key 0 down
  # The first click only makes the list the active window.
  click_button "Leave Full Screen"
  key 0 up
  expect "keys after a click on the list" "$(capture_state)" inactive
  expect "held keys let go" "$(count 'key 0x0061 up')" "$(count 'key 0x0061 down')"
  expect "full screen after that click" "$(covers_display)" true
  click_button "Leave Full Screen"
  expect "full screen after leaving" "$(covers_display)" false
  expect "keys after leaving" "$(capture_state)" inactive
  list_shots left
  press 36
  sleep 1.5
  expect "keys after Return, which shows the window" "$(capture_state)" captured

  # To the list through the Dock, as somebody does who cannot see it.
  read -r x y w h < <(tail -n 1 "$OUT/displays.txt")
  "$OUT/pointer" click $((x + 20)) $((y + h / 2))
  sleep 1.5
  "$OUT/pointer" push $((x + w / 2)) $((y + h - 1)) 2
  list_shots dock
  read -r _ x y < <("$OUT/pointer" find "$(pgrep -x Dock)" Wieldesk || true)
  [ -n "${y:-}" ] && "$OUT/pointer" click "$x" "$y" || { echo "Error: no Dock icon." >&2; failed=1; }
  sleep 2
  expect "keys after the Dock icon" "$(capture_state)" inactive
  list_shots dock-clicked
  sent=$(count "screen sent")
  press 36
  sleep 1.5
  expect "keys after Return in the list" "$(capture_state)" captured
  expect "sessions" "$(count 'screen sent')" "$sent"
else
  echo "::warning::No permission here: the connection list was not tried with clicks."
fi
kill "$app"
wait "$app" 2>/dev/null || true

dist/Wieldesk.app/Contents/MacOS/wieldesk --connect localhost:5999 --full-screen 2> "$OUT/manage-end.log" &
app=$!
started+=("$app")
sleep 4
click_remote_screen
sleep 1
if [ "$(capture_state)" = captured ]; then
  left=$(count "client left")
  click_button Disconnect
  expect "sessions ended by the first click" "$(count 'client left')" "$left"
  click_button Disconnect
  expect "sessions ended" "$(count 'client left')" $((left + 1))
  expect "full screen after the end" "$(covers_display)" false
  list_shots disconnected
  sent=$(count "screen sent")
  click_button Reconnect
  sleep 2
  expect "screens after Reconnect" "$(count 'screen sent')" $((sent + 1))
  expect "keys after Reconnect" "$(capture_state)" captured
  click_button "Enter Full Screen"
  click_button "Enter Full Screen"
  expect "full screen again" "$(covers_display)" true
  expect "keys in full screen again" "$(capture_state)" captured
fi
kill "$app"
wait "$app" 2>/dev/null || true
kill "$second_display"
sleep 2
# Where no window comes up, whose tooltip would be in the pictures.
"$OUT/pointer" push $((width - 20)) $((height / 2)) 0.1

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
    middle) "$OUT/pointer" push $((width / 2)) $((height / 2)) 0.1 ;;
    top) "$OUT/pointer" push $((width / 4)) 0 2 ;;
    bottom) "$OUT/pointer" push $((width / 2)) $((height - 1)) 2 ;;
  esac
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

# With the keys released, the menu's shortcut enters full screen again.
start_full_screen
sleep 5
press_release_shortcut
sleep 2
press_full_screen
sleep 7
compare menu || failed=1
press_release_shortcut
sleep 2
must_have_left menu-and-shortcut
stop_app

# The shortcut just before full screen and right after it began.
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
  must_have_left "early-$delay"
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
