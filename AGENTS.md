# Wieldesk

Native macOS remote desktop client (Swift, AppKit, SwiftPM).

- Everything in this repository is written in English: code, comments, UI, commits, pull requests.
- Protocol code stays behind a protocol-neutral session interface. The UI and the keyboard capture must not depend on VNC types, because RDP and others will be added.
- Settings live in `~/.config/wieldesk/config.yaml`. Passwords never go there; they belong in the Keychain, or in the YAML of `config_override_command` (1Password), which is only ever held in memory. Errors about that YAML or its commands must not show its text.

## Structure

- `Sources/WieldeskCore`: the session interface and all decision logic (when to capture, which keys are held, geometry, configuration). No AppKit, no protocol library. New logic goes here, with tests.
- `Sources/WieldeskVNC`: the VNC session, the only code that knows RoyalVNCKit. Apple's own messages (`ApplePasteboard.swift`) are here too, and not in the library.
- `Sources/WieldeskApp`: windows, the event tap, the remote view. `Sessions.swift` is the only file that names a protocol's module.
- `Vendor/royalvnc`: RoyalVNCKit with patches. Read `PATCHES.md` before changing it, and mark changes with `Wieldesk patch`.

## Links, the command and SSH

- Anyone can send a link (`OpenRequest(link:)`): it never carries a password, never changes where a saved connection goes, and asks before connecting to anything else. Do not add a way around the question; the command has its own way in, `CommandSocket`, which only this user can reach.
- The executable is the command when it is started through a link to it (`CommandLineTool`). It must not become the app there: macOS would use the terminal's permissions.
- `wieldesk connection …` changes saved connections. Links must never be able to: they only make an `OpenRequest`.
- ssh runs without a shell, with its stream handed to the session and no local port. Every value in its arguments comes from a validated type.
- The Keychain account contains the SSH server: the same address behind another server is another computer.

## Keys

- `KeyCapture` is the only sender of key events. While the tap runs, the window's own key events are ignored; without the tap they are the fallback, through the same `KeyTracker`.
- `KeyTranslator` is `KeyTracker` (the keys as they are here, and the release shortcut) followed by `KeyMapper` (the connection's `KeyMap`). Without a map every event stays exactly as the tracker made it. Pointer events go through `KeyCapture` too, because held-back modifiers have to leave before a click.
- The tap callback runs on its own thread. Nothing in it may wait for the main thread: macOS turns off a slow tap.
- Every path that ends the capture must release the held keys on the remote computer.
- The app never logs keys, clipboard text or credentials. Only `scripts/fake-server.py` prints the keys it gets: that is its purpose.

## Commands

- `scripts/make-app.sh` builds `dist/Wieldesk.app`.
- `swift test -c release -Xswiftc -enable-testing` runs the tests.
- After changing a dependency: pin it exactly, update the lists in `scripts/generate-third-party-notices.sh` and `vendor-licenses/`, and run that script.
- `scripts/smoke-test.sh`, `scripts/focus-test.sh` and `scripts/command-test.sh` are for the test workflow only. They start the app with a configuration file of their own, and change settings of the Mac; the last one also writes `~/.ssh/config` and installs the command.
