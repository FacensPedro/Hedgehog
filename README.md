# Hedgehog

Hedgehog is a lightweight iOS JIT enabler. It uses the StikJIT runtime and implements the public StikDebug URL and on-device pairing interfaces so compatible apps can continue requesting JIT without adding Hedgehog-specific integration code.

## Features

- StikDebug-compatible `stikdebug://enable-jit`, `stikdebug://launch-app`, and `stikdebug://kill-process` URL handlers, with `stikjit://` and native `hedgehog://` aliases.
- On-device iDevice pairing on iOS/iPadOS 27 and later, including Local Network permission preflight, PIN notifications, cancellation, connection timeouts, and remote-device pairing verification.
- Remote pairing files are exported separately and can be shared; they do not overwrite the pairing file used by Hedgehog itself.
- Pairing files are validated through iDevice FFI, migrated from legacy file names, mirrored to Documents for Finder/Files access, and protected with restrictive file permissions.
- Configurable iDevice IPv4 address and Remote Pairing port, with Bonjour discovery when the port is not specified.
- The silent-audio keep-alive is started only for a user-initiated pairing operation and stopped on success, failure, or cancellation; it does not request location access.
- Import support for `.mobiledevicepairing`, `.mobiledevicepair`, and plist pairing files on earlier supported systems.
- Built-in `universal.js` and `legacy.js` scripts from StikJIT, plus bundled `Geode.js` and `maciOS.js` scripts. All four are visible in the Scripts library and can be selected by filename through compatible StikDebug requests.
- Custom base64 scripts passed by compatible callers and an importable script library with size and UTF-8 validation.
- DDI files cached on disk and memory-mapped by StikJIT rather than copied into long-lived application buffers.
- Bounded JIT page-command batches: at most 128 pages (2,432 bytes) are buffered at once, instead of allocating a command array for the entire JIT region.
- A single serial JIT work queue. RSD, process-control, pairing, and debug handles are released when their operations finish.

## JIT memory

Hedgehog is the JIT enabler. The JIT pool and executable-memory allocator belong to the target app or emulator, not to Hedgehog. Hedgehog minimizes its own transient memory use and invokes the StikJIT protocol. Reducing another app's actual JIT pool requires that app's allocator to implement the iOS 26+ universal JIT region protocol.

## Compatibility

Hedgehog keeps its own bundle identifier, `com.hedgehog.app`, and exposes the StikDebug-compatible URL contract plus the dedicated `hedgehog://` scheme. It does not claim StikDebug's bundle identifier or application group.

iDeck integrates directly through `hedgehog://enable-jit`. When Hedgehog is installed, iDeck prefers this dedicated scheme, sends its running PID and bundled universal JIT script, and Hedgehog starts the JIT operation automatically without an approval dialog. The existing `stikdebug://` and `stikjit://` paths remain available for other compatible apps. The automatic path applies only to JIT requests; launch and process-termination requests still require confirmation.

When both StikDebug and Hedgehog are installed, iOS does not provide a reliable way for two apps to own the same custom URL scheme. For deterministic routing, use one handler for `stikdebug://` at a time. The caller's URL format remains unchanged.

Supported request shapes:

```text
stikdebug://enable-jit?bundle-id=<bundle identifier>
stikdebug://enable-jit?pid=<process id>
stikdebug://enable-jit?bundle-id=<bundle identifier>&script-name=legacy.js
stikdebug://enable-jit?bundle-id=<bundle identifier>&script-data=<base64url script>
stikdebug://launch-app?bundle-id=<bundle identifier>
stikdebug://kill-process?pid=<process id>
stikdebug://kill-process?name=<process executable name>
```

Hedgehog automatically accepts the dedicated `hedgehog://enable-jit` handoff from iDeck. Once the debugger is attached it returns to iDeck (`callback=ideck`) and stays running in the background, with silent audio, until the JIT session ends. Requests received through the StikDebug aliases, and all external launch or process-termination requests, still require confirmation.

Custom scripts can be imported from the Scripts toolbar action. They are stored under `Documents/Scripts`, limited to 1 MB, and can be requested by filename through the StikDebug `script-name` parameter.

## Pairing and connection

The app uses the same Bonjour service type and iDevice Remote Pairing APIs as StikDebug. Pairing with the current iPhone or iPad stores the local pairing file. Pairing a different device exports a separate file and keeps the current local pairing intact. The RSD IPv4 address and port can be configured in Connection Settings; leaving the port blank enables Bonjour discovery.

## Build

The GitHub Actions workflow checks out the StikJIT 2.0.1 source at a pinned commit, generates the Xcode project with XcodeGen, builds an unsigned iOS archive, and packages the IPA.

For local builds, first clone StikJIT at commit `b3e01a30ded4cd0b27cf1b6bd42f123bbdf49c3a` into `StikJITDependency`, then run:

```sh
brew install xcodegen
xcodegen generate
xcodebuild -project Hedgehog.xcodeproj -scheme Hedgehog -configuration Release -sdk iphoneos -archivePath build/Hedgehog.xcarchive CODE_SIGN_IDENTITY="" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO archive
```

The resulting archive is unsigned and must be signed by the user's sideloading workflow before installation.

## Third-party code

StikJIT 2.0.1 and its bundled iDevice FFI are used from the pinned upstream source. StikJIT is licensed under MPL-2.0. See [the upstream license](https://github.com/StikDebug/StikJIT/blob/b3e01a30ded4cd0b27cf1b6bd42f123bbdf49c3a/LICENSE) and [the upstream source](https://github.com/StikDebug/StikJIT/tree/b3e01a30ded4cd0b27cf1b6bd42f123bbdf49c3a).
