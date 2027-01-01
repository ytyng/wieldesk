# Wieldesk

Native macOS remote desktop client (Swift, AppKit, SwiftPM).

- Everything in this repository is written in English: code, comments, UI, commits, pull requests.
- Protocol code stays behind a protocol-neutral session interface. The UI and the keyboard capture must not depend on VNC types, because RDP and others will be added.
- Settings live in `~/.config/wieldesk/config.yaml`. Passwords never go there; they belong in the Keychain.
