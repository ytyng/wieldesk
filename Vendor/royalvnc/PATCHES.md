# RoyalVNCKit, vendored

Source: https://github.com/royalapplications/royalvnc at revision
`090b96eddeee183e9fec293c5cd881d302a4349d` (after 1.1.0), MIT license, see `LICENSE`.

Only `Sources/RoyalVNCKit`, `d3des` and `Z` are here. The demos, the C interface with the language
bindings (`SDK/CSDK`, `RoyalVNCKitC`) and the Windows copy of zlib are not.

## Why it is vendored

- SwiftPM refuses upstream's manifest as a versioned or revision dependency: the target has
  `unsafeFlags`. Its CryptoSwift dependency follows a branch of a fork, so builds are not repeatable.
- It needs the fixes below.

## Differences

`Package.swift` is Wieldesk's own: macOS only, a static library without library evolution, and upstream
CryptoSwift 1.9.0 instead of the fork, which only exists for platforms without Foundation.

`@_implementationOnly import` is a plain `import` everywhere, because it is only sound with library
evolution.

Every other change to a source file is marked `Wieldesk patch`:

- `ARDDiffieHellmanKeyAgreement.swift`: keys and the shared secret are padded to the key length.
  Upstream fails to sign in to a Mac whenever one of them starts with a zero byte.
- `ARDAuthentication.swift`: a modulus below 1024 bits is refused.
- `ARDAuthenticationImpl.swift`: capping a long user name or password no longer crashes on multibyte text.
- `VNCFramebuffer.ColorMap.swift`, `ServerCutText.swift`: two messages of a broken or hostile server no
  longer crash the app.
- `VNCConnection+Handshake.swift`: UltraVNC's MS-Logon II, with its 31-bit key, is never chosen.
- `Queue.swift`, `VNCConnection+Send.swift`: a lock, because input is queued on one thread and sent on
  another, and a note of the message being written.
- `VNCConnection+API.swift`: a wheel step is pressed and released; `isAppleRemoteDesktop`,
  `hasPendingMessages` and `sendCutText(_:)` are public.
- `VNCConnection.swift`: CoRRE rectangles get the CoRRE decoder, not the one for RRE.
- `VNCConnection.swift`, `VNCConnection+Receive.swift`: `onServerCutText` hands over the server's
  clipboard without writing to the general pasteboard.
- `VNCConnection+ForeignMessages.swift` (a new file), `VNCConnection.swift`, `VNCConnection+Receive.swift`:
  `foreignMessageHandler` reads server messages the library does not know, and `sendForeignMessage(_:)`
  sends some. What Apple's messages mean is in `Sources/WieldeskVNC`, not here.
- `FileDescriptorConnection.swift` (a new file), `NetworkConnection.swift`, `VNCConnection.swift`:
  `fileDescriptor` takes a connection that exists already, which an SSH tunnel has made.

## Updating

Copy the three source folders of the new revision over these, apply the patches again, compare the
manifests, and run the tests of `WieldeskVNCTests`.
