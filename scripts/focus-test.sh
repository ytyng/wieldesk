#!/usr/bin/env bash
# Who has the keyboard: dist/Wieldesk.app and a window of another app on a
# second display, with real clicks and keys. For the test workflow, like
# scripts/smoke-test.sh.
#
#   scripts/focus-test.sh OUTPUT_FOLDER
set -euo pipefail

cd "$(dirname "$0")/.."
source scripts/smoke-test/helpers.sh
swiftc -O -o "$OUT/other-app" scripts/smoke-test/other-app.swift
add_display
read -r other_x other_y _ other_height < <(tail -n 1 "$OUT/displays.txt")
"$OUT/other-app" 1 >> "$OUT/other.log" &
started+=($!)

start() { # arguments...
  # Windows open on the display that was used last.
  "$OUT/pointer" click $((main_x + 100)) $((main_y + main_height - 150))
  sleep 1
  dist/Wieldesk.app/Contents/MacOS/wieldesk "$@" 2>> "$OUT/focus.log" &
  app=$!
  started+=("$app")
  sleep 4
}

stop() {
  kill "$app"
  wait "$app" 2>/dev/null || true
  sleep 1
}

# At the edge that the connection list leaves free.
click_other_app() {
  "$OUT/pointer" click $((other_x + 225)) $((other_y + other_height - 300))
  sleep 1.5
}

click_title() { # window title
  local x y
  read -r _ x y < <("$OUT/pointer" title "$app" "$1" || true)
  [ -n "${y:-}" ] || { echo "Error: there is no window \"$1\"." >&2; failed=1; return; }
  "$OUT/pointer" click "$x" "$y"
  sleep 1
}

click_screen() { click_remote_screen; sleep 1; }
other_keys() { grep -c "^key$" "$OUT/other.log" || true; }
remote_keys() { grep -c "^key 0x0061 down" "$OUT/server.log" || true; }
other_state() { grep -E "^(in)?active" "$OUT/other.log" | tail -n 1; }
# What the app asked macOS for, which must not change behind another app.
options() { app_log | sed -n 's/.*presentation:.*app \([0-9]*\),.*/\1/p' | tail -n 1; }

expect_other_app_has_the_keys() { # name options
  local before remote
  before=$(other_keys)
  remote=$(remote_keys)
  press 0
  sleep 0.5
  expect "$1: keys" "$(capture_state)" inactive
  expect "$1: the other app" "$(other_state)" active
  expect "$1: letters for the other app" "$(other_keys)" $((before + 1))
  expect "$1: letters for the remote computer" "$(remote_keys)" "$remote"
  expect "$1: options left alone" "$(options)" "$2"
}

# --- A normal window
start --connect "fake server"
click_title "fake server"
expect "window, after a click on the title bar" "$(capture_state)" released
remote=$(remote_keys)
press 0
expect "window, letters without a click on the screen" "$(remote_keys)" "$remote"
screencapture -x "$OUT/focus-released.png"
click_screen
if [ "$(capture_state)" != captured ]; then
  echo "state: $(capture_state)"
  echo "::warning::No permission here: nothing was tried while the keys are captured."
  exit "$failed"
fi
press 0
sleep 0.5
expect "window, letters after a click on the screen" "$(remote_keys)" $((remote + 1))
click_title "fake server"
expect "window, a click on the title bar while captured" "$(capture_state)" released
click_screen
expect "window, captured again" "$(capture_state)" captured
click_other_app
expect_other_app_has_the_keys "window, another app" 2
clicks=$(grep -c "^pointer 0x01" "$OUT/server.log" || true)
click_screen
expect "window, the first click from another app" "$(capture_state)" captured
expect "window, that click on the remote computer" "$(grep -c '^pointer 0x01' "$OUT/server.log" || true)" "$clicks"
click_other_app
click_title "fake server"
expect "window, back by the title bar" "$(capture_state)" released
expect "window, options after that" "$(options)" 0
click_other_app
"$OUT/pointer" right-click $((main_x + main_width / 2)) $((main_y + main_height / 2))
sleep 1
expect "window, a right click from another app" "$(other_state)" active
"$OUT/pointer" front "$app" || { echo "Error: the app did not come to the front." >&2; failed=1; }
sleep 1
expect "window, back without a click after that" "$(capture_state)" released
click_screen
press_release_shortcut
sleep 1
expect "window, after the release shortcut" "$(capture_state)" released
stop

# --- Full screen
start --connect "fake server" --full-screen
click_screen
expect "full screen" "$(capture_state)" captured
expect "full screen, covers the display" "$(covers_display)" true
for round in 1 2 3; do
  click_other_app
  expect_other_app_has_the_keys "full screen, another app, round $round" 10
  click_screen
  expect "full screen, back, round $round" "$(capture_state)" captured
done
screencapture -x "$OUT/focus-full-screen-0.png" "$OUT/focus-full-screen-1.png"
open -a Calculator
sleep 3
expect "full screen, after open -a" "$(capture_state)" inactive
expect "full screen, options after open -a" "$(options)" 10
pkill -x Calculator || true
click_screen
expect "full screen, back from open -a" "$(capture_state)" captured
click_title Wieldesk
expect "full screen, a click on the list" "$(capture_state)" inactive
expect "full screen, options with the list" "$(options)" 0
click_screen
expect "full screen, back from the list" "$(capture_state)" captured
stop

# --- A session that ends behind another app
python3 scripts/fake-server.py 5997 > "$OUT/ending.log" &
ending=$!
started+=("$ending")
sleep 1
start --connect localhost:5997 --full-screen
click_screen
click_other_app
kill "$ending"
sleep 2
expect "the end behind another app: full screen" "$(covers_display)" false
expect "the end behind another app: the other app" "$(other_state)" active
before=$(other_keys)
press 0
sleep 0.5
expect "the end behind another app: letters" "$(other_keys)" $((before + 1))
click_title "localhost:5997"
screencapture -x "$OUT/focus-ended-0.png" "$OUT/focus-ended-1.png"
expect "options back in the app" "$(app_log | grep -c 'presentation:.*active true, asked 0, app 0, system 0' | sed 's/^[1-9][0-9]*$/some/')" some
stop
app_log | sed 's/^[^ ]* //; s/wieldesk.*app\]//' | tail -n 60 > "$OUT/focus-app.log"
exit "$failed"
