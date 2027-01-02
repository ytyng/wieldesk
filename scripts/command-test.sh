#!/usr/bin/env bash
# The command line tool, links and SSH tunnels with dist/Wieldesk.app, started
# through Launch Services. For the test workflow, like scripts/smoke-test.sh: it
# writes ~/.ssh/config and installs the command in /usr/local/bin.
#
#   scripts/command-test.sh OUTPUT_FOLDER
set -euo pipefail

cd "$(dirname "$0")/.."
source scripts/smoke-test/helpers.sh

python3 scripts/fake-server.py 5997 > "$OUT/other-server.log" &
started+=($!)

screens() { grep -c "screen sent" "$OUT/server.log" || true; }
other_screens() { grep -c "screen sent" "$OUT/other-server.log" || true; }
running() { { pgrep -f "^$APP" || true; } | wc -l | tr -d ' '; }
tunnels() { { pgrep -f "^ssh .*-W localhost:5997" || true; } | wc -l | tr -d ' '; }
find_app() { app=$(pgrep -f "^$APP" | head -n 1); }

eventually() { # what wanted command...
  local what=$1 wanted=$2 actual=; shift 2
  for _ in $(seq 60); do
    actual=$("$@")
    [ "$actual" != "$wanted" ] || break
    sleep 0.25
  done
  expect "$what" "$actual" "$wanted"
}

press_button() { # title
  local x y
  for _ in $(seq 20); do
    read -r _ x y < <("$OUT/pointer" find "$app" "$1" || true)
    [ -z "${y:-}" ] || break
    sleep 0.25
  done
  [ -n "${y:-}" ] || { echo "Error: there is no button \"$1\"." >&2; failed=1; return; }
  "$OUT/pointer" click "$x" "$y"
  sleep 1
}

status() { # arguments...
  local status=0
  "$COMMAND" "$@" > "$OUT/command.txt" 2>&1 || status=$?
  echo "$status"
}

# --- What the command says by itself
expect "--version" "$("$COMMAND" --version)" "Wieldesk $(cat VERSION)"
expect "--help" "$(status --help)" 0
expect "an unknown option" "$(status a --connect)" 2
expect "both windows" "$(status a --full-screen --maximized)" 2
expect "a password" "$(status vnc://me:hunter2@a)" 2
expect "the password in the answer" "$(grep -c hunter2 "$OUT/command.txt" || true)" 0
expect "an SSH option as the server" "$(status a --ssh=-oProxyCommand=x)" 2
expect "Wieldesk after that" "$(running)" 0

# --- Starting and the window
SECONDS=0
expect "a saved connection, not running" "$(status "fake server")" 0
echo "the command took $SECONDS seconds"
eventually "screens" 1 screens
expect "running" "$(running)" 1
find_app
expect "maximized" "$(status "fake server" --maximized)" 0
sleep 1
expect "the maximized window" "$("$OUT/pointer" frame "$app" "fake server")" "$("$OUT/pointer" usable)"
screencapture -x "$OUT/command-maximized.png"
expect "full screen" "$(status 127.0.0.1:5999 --full-screen)" 0
eventually "covers the display" true covers_display
press_release_shortcut
eventually "covers the display after the shortcut" false covers_display
expect "screens, all in one session" "$(screens)" 1
expect "no name and no address" "$(status "My Mac")" 1
cat "$OUT/command.txt"
expect "running" "$(running)" 1

# --- SSH, with a server of this user
SSH=$(mktemp -d)
for key in host user; do ssh-keygen -q -t ed25519 -N "" -f "$SSH/$key"; done
cat > "$SSH/sshd_config" <<CONFIG
Port 2222
ListenAddress 127.0.0.1
HostKey $SSH/host
AuthorizedKeysFile $SSH/user.pub
PidFile none
StrictModes no
UsePAM no
PasswordAuthentication no
CONFIG
/usr/sbin/sshd -D -e -f "$SSH/sshd_config" 2> "$OUT/sshd.log" &
started+=($!)
mkdir -p ~/.ssh
echo "bastion $(cat "$SSH/host.pub")" > "$SSH/known"
for name in bastion stranger; do
  cat >> ~/.ssh/config <<CONFIG

Host $name
  HostName 127.0.0.1
  HostKeyAlias $name
  Port 2222
  IdentityFile $SSH/user
  UserKnownHostsFile $SSH/known
CONFIG
done
chmod 600 ~/.ssh/config
sleep 1

expect "through SSH" "$(status localhost:5997 --ssh bastion)" 0
eventually "screens through SSH" 1 other_screens
expect "ssh" "$(tunnels)" 1
screencapture -x "$OUT/command-ssh.png"
kill -9 "$app"
eventually "ssh after a crash of the app" 0 tunnels

expect "through SSH again" "$(status "$USER@localhost:5997" --ssh "$USER@bastion:2222")" 0
eventually "screens through SSH" 2 other_screens
find_app
"$OUT/pointer" menu "$app" Disconnect
eventually "ssh after Disconnect" 0 tunnels
expect "an unknown host key" "$(status localhost:5997 --ssh stranger)" 0
ended() { app_log | grep -c "session ended: tunnel" || true; }
eventually "sessions ended by ssh" 1 ended
screencapture -x "$OUT/command-ssh-failed.png"
expect "screens" "$(other_screens)" 2

# --- Links
stop_app() {
  kill "$(pgrep -f "^$APP")"
  eventually "running after the end" 0 running
}
stop_app
before=$(screens)
open "wieldesk://connect/fake%20server"
eventually "a link to a saved connection, not running" $((before + 1)) screens
find_app
ask='wieldesk://connect?host=127.0.0.1&port=5997'
open "$ask"
sleep 2
screencapture -x "$OUT/link-question.png"
expect "screens before the answer" "$(other_screens)" 2
# The app goes on behind the question.
expect "a wrong command meanwhile" "$(status "My Mac")" 1
expect "its answer" "$(grep -c "neither a saved connection" "$OUT/command.txt" || true)" 1
press_button Cancel
sleep 1
expect "screens after Cancel" "$(other_screens)" 2
open "$ask"
sleep 1
press 36
sleep 1
expect "screens after Return" "$(other_screens)" 2
open "$ask"
press_button Connect
eventually "screens after Connect" 3 other_screens
for link in "wieldesk://connect?host=a&ssh=-oProxyCommand%3Dtouch%20$SSH/mark" \
  "wieldesk://connect/fake%20server?host=evil.example" "wieldesk://connect?host=a&password=hunter2"; do
  open "$link"
  sleep 1.5
  screencapture -x "$OUT/link-refused.png"
  press_button OK
done
expect "a file made by a link" "$([ -e "$SSH/mark" ] && echo yes || echo no)" no
expect "the password in the log" "$(app_log | grep -c hunter2 || true)" 0
expect "running" "$(running)" 1

# --- Key maps, with the keys of this shell's permission
stop_app
echo "config_override_write_command: tee \"$PWD/$OUT/connections.yaml\"" >> "$CONFIG"
keys() { status connection keys "$@"; }
# The keys the server got since the last call.
seen=0
sent_keys() {
  sleep 0.5
  grep "^key" "$OUT/server.log" > "$OUT/keys.txt" || true
  tail -n +$((seen + 1)) "$OUT/keys.txt" | sed 's/key //; s/ down/+/; s/ up/-/' | tr '\n' ' ' | sed 's/ $//'
  seen=$(wc -l < "$OUT/keys.txt" | tr -d ' ')
}
expect_keys() { # what wanted
  sent_keys > "$OUT/sent.txt"
  expect "$1" "$(cat "$OUT/sent.txt")" "$2"
}
expect "a preset, not running" "$(keys preset "fake server" windows)" 0
expect "running for it" "$(running)" 1
expect "the stored map" "$(grep -c "command+tab: alt+tab" "$OUT/connections.yaml")" 1
stop_app
start_app "$OUT/keys.log" "fake server"
"$OUT/pointer" displays > "$OUT/displays.txt"
read -r main_x main_y main_width main_height < "$OUT/displays.txt"
sleep 2
click_remote_screen
eventually "keys" captured capture_state
sent_keys > /dev/null
press 102
press 104
expect_keys "英数 and かな" "0xff22+ 0xff22- 0xff3e+ 0xff3e-"
press 55 8
expect_keys "Command-C" "0xffe3+ 0x0063+ 0x0063- 0xffe3-"
press 55 48
expect_keys "Command-Tab" "0xffe9+ 0xff09+ 0xff09- 0xffe9-"
key 55 down
expect_keys "Command alone, down" ""
click_remote_screen
key 55 up
expect_keys "Command-click" "0xffe3+ 0xffe3-"
expect "a change while it is open" "$(keys set "fake server" control+a=home eisu=left_alt)" 0
press 59 0
press 102
expect_keys "Control-A and 英数 after the change" "0xff50+ 0xff50- 0xffe9+ 0xffe9-"
expect "show" "$(keys show "fake server")" 0
expect "what it shows" "$(tail -n 1 "$OUT/command.txt")" "control+a=home"
expect "a wrong key" "$(keys set "fake server" nokey=home)" 2
expect "no such connection" "$(keys clear "another")" 1
press_release_shortcut
expect_keys "the release shortcut" ""
eventually "keys after the release shortcut" released capture_state
"$OUT/pointer" menu "$app" "Connections"
press_button "Keys…"
screencapture -x "$OUT/keys-sheet.png"
press_button "Add…"
# Control-E by pressing it, "end" by typing it
press_button "Press Key"
press 59 14
press 48
press 14
press 45
press 2
sleep 1
screencapture -x "$OUT/keys-entry.png"
press_button OK
press_button Save
sleep 1
expect "show after the sheet" "$(keys show "fake server")" 0
expect "the entry of the sheet" "$(tail -n 1 "$OUT/command.txt")" "control+e=end"
expect "remove" "$(keys remove "fake server" control+a)" 0
expect "clear" "$(keys clear "fake server")" 0
expect "the stored map after that" "$(grep -c "keys" "$OUT/connections.yaml" || true)" 0
# The list is in front of the session now.
"$COMMAND" "fake server"
sleep 1
click_remote_screen
eventually "keys" captured capture_state
press 55 8
expect_keys "Command-C without a map" "0xffeb+ 0x0063+ 0x0063- 0xffeb-"
sed -i '' 's/^config_override_write_command:.*/config_override_write_command: \/usr\/bin\/false/' "$CONFIG"
expect "a write that fails" "$(keys preset "fake server" windows)" 1
cat "$OUT/command.txt"
expect "the map after it" "$(keys show "fake server"; cat "$OUT/command.txt")" 0

# --- Installing
# A question for the administrator's password could not be answered here.
[ -w /usr/local/bin ] || sudo chown "$USER" /usr/local/bin
"$OUT/pointer" menu "$app" "Install Command Line Tool…" &
sleep 4
screencapture -x "$OUT/installed.png"
press_button OK
wait $! || true
expect "the installed command" "$(readlink /usr/local/bin/wieldesk || true)" "$APP"
expect "the installed command's version" "$(wieldesk --version)" "Wieldesk $(cat VERSION)"
rm -f /usr/local/bin/wieldesk
codesign --verify --deep --strict dist/Wieldesk.app
stop_app
exit "$failed"
