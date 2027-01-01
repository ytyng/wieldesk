# Wieldesk

A remote desktop client for macOS that sends every key to the remote computer.

While a Wieldesk window is active, global hotkeys and system shortcuts such as Command-Tab, Mission
Control, Alfred or Hammerspoon go to the remote computer only, not to your local Mac. This works in
a normal window, not only in full screen.

**Status: early development.** VNC comes first, including macOS Screen Sharing. The app is designed
so that other protocols, such as RDP, can be added.

## Requirements

macOS 14 or later. To build it: Xcode with Swift 6.

## Build and start

```sh
scripts/make-app.sh
open dist/Wieldesk.app
```

To connect right away, give the name of a saved connection or an address:

```sh
dist/Wieldesk.app/Contents/MacOS/wieldesk --connect computer.local
```

`scripts/local-deploy.sh` signs the app with Developer ID, notarizes it and installs it in
`/Applications`. It needs the signing certificate and a notarization profile in the Keychain.

## Use

Add a connection in the first window and double-click it. Wieldesk asks for the user name and
password when the server does, and stores them in the Keychain only if you choose so.

The line above the remote screen always says where your keys go:

| State | Meaning |
|---|---|
| All keys go to … | The local Mac gets no keys at all, not even Command-Q. |
| Keys stay on this Mac | You released them, or the window is not active. |
| Keys are not captured | A permission is missing, or another app uses secure input. Normal typing still reaches the remote computer, but the local Mac reacts to its shortcuts too. |

**Control-Option-Command-Escape releases the keys.** Click the remote screen to send them again.
Held keys are let go on the remote computer when you release them or leave the window.

Text on the clipboard is shared in both directions while the session window is active. Text that a
password manager marks as concealed is not sent.

### Permissions

- **Accessibility** is needed to take keys before other apps see them. Press *Allow…* above the
  remote screen, or open System Settings > Privacy & Security > Accessibility. Wieldesk notices the
  permission within a second. An app that was built and signed ad hoc loses it with every build.
- **Local Network** is needed for computers on your network. Without it, connecting fails with "No
  route to host".

## Configuration

`~/.config/wieldesk/config.yaml`

```yaml
settings:
  release_shortcut: control+option+command+escape
connections:
  - name: Studio
    protocol: vnc
    host: studio.local
    port: 5900
    username: me
```

`release_shortcut` is one key with at least one of `control`, `option` and `command`, and optionally
`shift`. The keys are the letters and digits (as positions on a US keyboard), `f1` to `f12`, `escape`,
`return`, `space`, `tab`, `delete`, `left`, `right`, `up` and `down`. A changed shortcut applies to the
next session.

Wieldesk never writes a file it cannot read, and says what is wrong with it. Saving a connection in
the app writes the file again, which drops its comments. Passwords never belong in this file.

## Limits

- **Karabiner-Elements** changes keys below the level where Wieldesk can take them. Its rules still
  apply on the local Mac before the key is sent.
- **Secure input**: while another app has it on, usually for a password field, macOS gives the keys
  to no one else. Wieldesk shows a warning.
- **Media keys** (volume, brightness, playback) are held back from the local Mac, but VNC has no way
  to send them. The same is true of the fn/Globe key.
- macOS handles a few things itself, such as the power button and Touch ID.
- **Clipboard**: text only, and VNC carries only Western European characters. Wieldesk says so when it
  could not send a text. Files and images are not shared.
- VNC encrypts at most the password, not the screen or the keys, and does not prove which computer
  answers. Across networks you do not trust, use a VPN or an SSH tunnel.
- UltraVNC's MS-Logon is not supported, because its encryption is too weak for an account's password.
- VNC servers that only speak version 3.3 of the protocol are not supported.
- No sound, no choice of display, no file transfer.

## Development

```sh
swift test -c release -Xswiftc -enable-testing
scripts/fake-server.py 5999    # a VNC server with a test picture
```

Tests run optimized because a debug build takes minutes for the 4096-bit key exchange of a Mac.

## License

MIT, see [LICENSE](LICENSE). The libraries it uses are listed in
[THIRD-PARTY-NOTICES.txt](THIRD-PARTY-NOTICES.txt).

This product includes software developed by the "Marcin Krzyzanowski" (http://krzyzanowskim.com/).
