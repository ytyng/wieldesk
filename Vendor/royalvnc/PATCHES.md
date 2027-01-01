# RoyalVNCKit, vendored

Source: https://github.com/royalapplications/royalvnc at revision
`090b96eddeee183e9fec293c5cd881d302a4349d` (after 1.1.0), MIT license, see `LICENSE`.

Only `Sources/RoyalVNCKit`, `RoyalVNCKitC`, `d3des` and `Z` are here. The demos, the language
bindings and the Windows copy of zlib are not.

## Why it is vendored

- SwiftPM refuses upstream's manifest as a versioned or revision dependency: the target has
  `unsafeFlags`. Its CryptoSwift dependency follows a branch of a fork, so builds are not repeatable.
- It needs the fixes below.

## Differences

`Package.swift` is Wieldesk's own: macOS only, a static library, and upstream CryptoSwift 1.9.0
instead of the fork, which only exists for platforms without Foundation.

Every change to a source file is marked `Wieldesk patch`:

- `ARDDiffieHellmanKeyAgreement.swift`: keys and the shared secret are padded to the key length.
  Upstream fails to sign in to a Mac whenever one of them starts with a zero byte.
- `ARDAuthenticationImpl.swift`: capping a long user name or password no longer crashes on multibyte text.
- `Queue.swift`: a lock. Input is queued on one thread and sent on another.
- `VNCConnection+API.swift`: a wheel step is pressed and released; `isAppleRemoteDesktop`,
  `hasPendingMessages` and `sendCutText(_:)` are public.
- `VNCConnection.swift`, `VNCConnection+Receive.swift`: `onServerCutText` hands over the server's
  clipboard without writing to the general pasteboard.

## Updating

Copy the four source folders of the new revision over these, apply the patches again, compare the
manifests, and run the tests of `WieldeskVNCTests`.
