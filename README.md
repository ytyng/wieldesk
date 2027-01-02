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

`scripts/local-deploy.sh` signs the app with Developer ID, notarizes it and installs it in
`/Applications`. It needs the signing certificate and a notarization profile in the Keychain.

## Use

Add a connection in the first window and double-click it. Wieldesk asks for the user name and
password when the server does, and stores them in the Keychain only if you choose so.

The line above the remote screen always says where your keys go:

| State | Meaning |
|---|---|
| All keys go to … | The local Mac gets no keys at all, not even Command-Q. |
| Click the remote screen … | Keys stay on this Mac until you click the remote screen. |
| Keys stay on this Mac … | The window is not active. |
| Keys are not captured | A permission is missing, or another app uses secure input. Normal typing still reaches the remote computer, but the local Mac reacts to its shortcuts too. |

**In a normal window, a click on the remote screen sends the keys**, and nothing else does: you can move
the window or come back to it and still use the shortcuts of your Mac. A click on the title bar, on another
window or on another app gives the keys back to your Mac. If that click also made the window active, the
remote computer gets only the next one.

**Control-Option-Command-Escape releases the keys** too, and leaves full screen.
Held keys are let go on the remote computer when you release them or leave the window.

Text on the clipboard is shared in both directions while your keys go to the remote computer, in any language
if the remote computer is a Mac. Text that a password manager marks as concealed is not sent, and not
taken from a Mac either.

If your Dock hides automatically, it stays away while all keys go to the remote computer, so that the
pointer reaches the remote Dock at the edge. It comes back when you release the keys or leave the window.
This holds for the Dock on every display. A Dock that is always visible is left alone, except in full
screen.

### Managing sessions from the connection list

The list shows the state of each connection. For the selected one, the buttons and the context menu show its
window, enter or leave full screen, and disconnect. A session that ended keeps its window until you close it,
and can be connected again. Return and the double click bring an open session to the front; there is only one
session for each connection. A session from the command line or a link that is not saved is in the list
while its window is open.

Click the Dock icon, or press Command-0, to bring up the list.

### Command line

*Wieldesk > Install Command Line Tool…* makes the command `wieldesk`, a link at `/usr/local/bin/wieldesk` to the
app. It stays right when the app is updated in its place. macOS may ask for an administrator's password.

```sh
wieldesk casper --full-screen                        # a saved connection
wieldesk vnc://user@192.168.1.10:5900 --maximized    # a computer that is not saved
wieldesk localhost:5900 --ssh user@bastion           # through an SSH server
wieldesk                                             # the connection list
```

| Option | Meaning |
|---|---|
| `--ssh [USER@]SERVER[:PORT]` | Connect through an SSH server. The host is then as seen from that server. |
| `--full-screen` | Show the remote screen on the whole display. |
| `--maximized` | Make the normal window as large as the menu bar and the Dock leave room for. |
| `--help`, `--version` | |

The command starts Wieldesk, or hands the request to the running app, and returns without waiting for the
connection. What is wrong with the command is on standard error, with an exit status other than 0; a
connection that fails later says so in its window. A connection that is open already comes to the front, and
gets the window you asked for. A name wins over an address. A connection named `open` or `connection`
needs the word `open` before it: `wieldesk open connection`.

Passwords are refused on the command line, where other programs could read them. Wieldesk asks for them.

### Keys for another kind of computer

A connection can have a key map, for example to keep the feel of a Mac on a Windows computer. Without one, and
for keys it does not name, every key is sent as it is. Press *Keys…* in the connection list, or use the command:

```sh
wieldesk connection keys preset "My PC" windows          # replaces the whole map
wieldesk connection keys set "My PC" control+a=home control+e=end
wieldesk connection keys remove "My PC" control+a
wieldesk connection keys show "My PC"
wieldesk connection keys clear "My PC"
wieldesk connection keys names                           # all names of keys
```

The preset `windows`:

| On the Mac | On the PC |
|---|---|
| Left and right Command | Left and right Control |
| Control, left Option | Windows key |
| Right Option | Right Alt |
| Command-Tab | Alt-Tab. Hold Command and press Tab, with Shift to go back. The arrows and Escape work too. |
| 英数, かな | 無変換, 変換 |

With it Control is the Windows key, so habits such as Control-A would open panels of Windows. Map the ones you
use, as in the second line above.

- An entry is a key, or modifiers and a key: `left_command`, `command+tab`. Without `left_` or `right_` it stands for
  both sides. Letters are found by what they type, in every keyboard layout. A more exact entry goes first, and
  Shift may always be held besides.
- A modifier goes to the remote computer with the next key, click or scroll, or as a tap when you let go of it alone.
  So a combination such as `control+a=home` does not open the Start menu.
- A change counts at once, also for an open session.
- The release shortcut is taken before the map and always works.
- `windows` is also the Command key, and `alt` the Option key, if the remote computer is a Mac.
- **変換** is `henkan_ultravnc` for UltraVNC, which ignores the usual symbol, and `henkan` for other servers. TightVNC and
  TigerVNC on Windows take neither 変換 nor 無変換. There, map to other keys, such as `eisu=left_alt` and `kana=right_alt`,
  and let a program on the PC turn a tap of them into what you need.

Not possible: Windows-L, because Windows does not take it from programs, and media keys. Control-Alt-Delete
(Forward Delete on a Mac) depends on the server: UltraVNC can pass it on if it runs as a service.

### Links

```sh
open 'wieldesk://connect/casper'
open 'wieldesk://connect/My%20Mac?window=full-screen'
open 'wieldesk://connect?host=localhost&port=5900&user=me&ssh=user@bastion&window=maximized'
```

The first form opens a saved connection, by its percent-encoded name. The second takes `host`, and optionally
`port`, `user`, `ssh`, `protocol` (`vnc`) and `window` (`full-screen` or `maximized`).
Host and user name are ASCII without spaces.

Any web page can open such a link. So Wieldesk asks before it connects to a computer that you did not save in
exactly this way, and names the computer and the SSH server. A link with a password is refused, and so is one
that names a saved connection together with another host or SSH server.

### SSH tunnels

With an SSH server, in the connection's form or with `--ssh`, Wieldesk runs `/usr/bin/ssh` and talks to the remote
computer through it. Your `~/.ssh/config`, known hosts and keys apply, so a `Host` name from there works too. No
port is opened on your Mac, and ssh ends with the session.

- ssh cannot ask anything. A key with a passphrase has to be in an agent, and the server's host key has to be known:
  connect once with `ssh user@bastion` in Terminal first. If ssh fails, the window shows its message.
- The agent of macOS works. An agent that only your shell's profile sets in `SSH_AUTH_SOCK` is not seen by apps; name
  it with `IdentityAgent` in `~/.ssh/config`.
- Forwardings in `~/.ssh/config` are not opened, and a shared connection (`ControlMaster`) is not used.
- A password is stored for the computer together with its SSH server. Another way to the same address asks again.

### Full screen

Control-Command-F, or the green button, shows the remote screen on the whole display, without the
local menu bar and Dock, even with the pointer at the edge. Your keys go there as long as it is the active
window. Other displays stay usable: a click there leaves the session, and brings the menu bar and the Dock
back until you return. On macOS 27 the display of the session keeps its menu bar hidden.

This is a window over the whole display, not a Space of its own as in other apps: in macOS's own full
screen an app cannot keep the Dock away. So Mission Control shows it among the other windows.

**To leave, press Control-Option-Command-Escape**, or the `release_shortcut` you configured. You get the normal
window back, and the keys stay on your Mac. A line over the remote screen says so at the start, and
another one appears while keys are not captured. Control-Command-F goes to the remote computer like every
other key. Wieldesk leaves full screen by itself when the connection ends.

With a second display you can leave with the mouse too: when a session would cover the connection list, the
list moves to a display that is free, and has a *Leave Full Screen* button. If you closed the list, click
anything on the other display, and then the Dock icon.

If the remote screen has as many pixels as the display, or as the window, each remote pixel is exactly
one pixel of your Mac. Otherwise the picture is scaled to fit. On a display with a camera housing, the
remote screen starts below it.

### Permissions

- **Control of the Mac** is needed to take keys before other apps see them. Press *Allow…* above the
  remote screen, which opens the page in System Settings > Privacy & Security:
  - **macOS 27.3 or later: System & App Protection Override.** Add Wieldesk with *+* and allow it to
    override the system protections for the entire Mac, not only for chosen apps. The page called
    Accessibility is for screen readers and similar tools there, and is not the right one. See
    [Apple's description](https://support.apple.com/en-us/149699).
  - **Before macOS 27.3: Accessibility.** Turn Wieldesk on, or add it with *+*.

  Wieldesk notices the permission within a second. An app that was built and signed ad hoc loses it with
  every build.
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
  - name: Office
    protocol: vnc
    host: localhost
    ssh: me@bastion.example.com:22
```

`port`, `username`, `ssh` and `keys` are optional. `ssh` is the server to [connect through](#ssh-tunnels).
`keys` is the [key map](#keys-for-another-kind-of-computer):

```yaml
    keys:
      left_command: left_control
      command+tab: alt+tab
      control+a: home
```

`release_shortcut` is one key with at least one of `control`, `option` and `command`, and optionally
`shift`. The keys are the letters and digits (as positions on a US keyboard), `f1` to `f12`, `escape`,
`return`, `space`, `tab`, `delete`, `left`, `right`, `up` and `down`. A changed shortcut applies to the
next session.

### Keeping the connections and passwords in 1Password

Two commands in `config.yaml` move the connection list, with its passwords, to a place of your choice.
With a 1Password Document item and the [1Password CLI](https://developer.1password.com/docs/cli/):

1. Turn on *Integrate with 1Password CLI* in the developer settings of the 1Password app, and make the item:

   ```sh
   echo 'connections: []' | op document create - --title wieldesk-config --file-name config.yaml --vault Private
   ```

2. Put both commands in `~/.config/wieldesk/config.yaml`:

   ```yaml
   config_override_command: op document get wieldesk-config --vault Private
   config_override_write_command: op document edit wieldesk-config --vault Private -
   ```

3. Start Wieldesk and add your connections, now with a field for the password. The stored YAML looks like this:

   ```yaml
   connections:
     - name: Studio
       protocol: vnc
       host: studio.local
       port: 5900
       username: me
       password: secret
   ```

How it works:

- `config_override_command` prints YAML. Its `connections` and its `settings` > `release_shortcut` replace those
  of the file. It runs once at the start, and again when you press *Reload*.
- `config_override_write_command` gets the changed YAML on its standard input. Without it the list is
  read-only. Before saving, Wieldesk reads the YAML again and stops if it was changed somewhere else;
  afterwards it verifies that the change is there. So 1Password may ask more than once.
- Saving keeps other keys of the YAML, but not its comments.
- The commands run without a shell: no pipes, variables or `~`. They have 60 seconds.
- Only the local file can name the commands. The passwords stay in memory and are not copied to the
  Keychain. A connection without a password still asks, and can use the Keychain.
- For a server that asks only for a password, leave the user name empty.

Wieldesk never writes a file it cannot read, and says what is wrong with it. Saving a connection in
the app writes the file again, which drops its comments. Passwords never belong in this file; it is
refused if it has one.

## Limits

- **Karabiner-Elements** changes keys below the level where Wieldesk can take them. Its rules still
  apply on the local Mac before the key is sent.
- **Secure input**: while another app has it on, usually for a password field, macOS gives the keys
  to no one else. Wieldesk shows a warning.
- **Media keys** (volume, brightness, playback) are held back from the local Mac, but VNC has no way
  to send them. The same is true of the fn/Globe key.
- While a session is in full screen, or has the keys in a normal window, the local Dock is hidden on all
  displays; in full screen the menu bar is too. macOS cannot hide them on a single display.
- macOS handles a few things itself, such as the power button and Touch ID.
- **Clipboard**: text only, no files or images, and up to 4 MB. With a Mac it goes through Apple's own
  messages, which Apple does not document: a macOS update can break it. A text copied on the Mac takes up to
  two seconds to arrive, because the Mac looks at its clipboard only every 1.5 seconds. Other VNC servers
  take only Western European characters. Wieldesk says so when it could not send a text.
- VNC encrypts at most the password, not the screen, the keys or the clipboard, and does not prove which
  computer answers. Across networks you do not trust, use an [SSH tunnel](#ssh-tunnels) or a VPN. A tunnel
  protects the way to the SSH server, not the one from there to the remote computer.
- UltraVNC's MS-Logon is not supported, because its encryption is too weak for an account's password.
- VNC servers that only speak version 3.3 of the protocol are not supported.
- No sound, no choice of display, no file transfer.

## Development

```sh
swift test -c release -Xswiftc -enable-testing
scripts/fake-server.py 5999              # a VNC server with a test picture
scripts/fake-server.py 5999 1920x1080    # one with a checkerboard of single pixels
```

Tests run optimized because a debug build takes minutes for the 4096-bit key exchange of a Mac.

## License

MIT, see [LICENSE](LICENSE). The libraries it uses are listed in
[THIRD-PARTY-NOTICES.txt](THIRD-PARTY-NOTICES.txt).

This product includes software developed by the "Marcin Krzyzanowski" (http://krzyzanowskim.com/).
