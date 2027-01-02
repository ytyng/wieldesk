# What the scripts for the test workflow share. Sourced from the root of the
# repository, with the output folder as the first argument.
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

add_display() {
  defaults write com.apple.dock autohide -bool true
  killall Dock
  "$OUT/second-display" &
  second_display=$!
  started+=("$second_display")
  sleep 4
  "$OUT/pointer" displays | tee "$OUT/displays.txt"
  read -r main_x main_y main_width main_height < "$OUT/displays.txt"
}

app_log() {
  log show --last 2m --style compact --predicate 'subsystem == "com.ytyng.wieldesk"'
}

capture_state() {
  app_log | sed -n 's/.*keys: //p' | tail -n 1
}

click_remote_screen() {
  "$OUT/pointer" click $((main_x + main_width / 2)) $((main_y + main_height / 2))
}

covers_display() {
  app_log | sed -n 's/.*presentation:.*full screen \([a-z]*\),.*/\1/p' | tail -n 1
}

expect() { # what actual wanted
  echo "$1: $2"
  [ "$2" = "$3" ] || { echo "Error: $1 should be $3." >&2; failed=1; }
}

