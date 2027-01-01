#!/usr/bin/env bash
# Starts dist/Wieldesk.app twice, with and without a connection to
# scripts/fake-server.py, and takes a picture of the screen each time. For the
# test workflow: it writes a configuration file, so it refuses to run where
# there is one already.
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
