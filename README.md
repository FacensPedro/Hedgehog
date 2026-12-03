# Hedgehog

Hedgehog is a lightweight iOS JIT enabler. It uses the StikJIT runtime and implements the public StikDebug URL and on-device pairing interfaces so compatible apps can continue requesting JIT without adding Hedgehog-specific integration code.

## Features

- StikDebug-compatible `stikdebug://enable-jit`, `stikdebug://launch-app`, and `stikdebug://kill-process` URL handlers, with `stikjit://` and native `hedgehog://` aliases.
- On-device iDevice pairing on iOS/iPadOS 27 and later, using the same Remote Pairing FFI flow and Bonjour service type as StikDebug.
- Import support for `.mobiledevicepairing`, `.mobiledevicepair`, and plist pairing files on earlier supported systems.
- StikJIT universal and legacy scripts, plus custom base64 scripts passed by compatible callers.
- DDI files cached on disk and memory-mapped by StikJIT rather than copied into long-lived application buffers.
- Bounded JIT page-command batches: at most 128 pages (2,432 bytes) are buffered at once, instead of allocating a command array for the entire JIT region.
- A single serial JIT work queue. RSD, process-control, pairing, and debug handles are released when their operations finish.

## JIT memory

Hedgehog is the JIT enabler. The JIT pool and executable-memory allocator belong to the target app or emulator, not to Hedgehog. Hedgehog minimizes its own transient memory use and invokes the StikJIT protocol. Reducing another app's actual JIT pool requires that app's allocator to implement the iOS 26+ universal JIT region protocol.

## Compatibility

Hedgehog keeps its own bundle identifier, `com.hedgehog.app`, while registering the StikDebug URL schemes and the pairing Bonjour service contract. It does not claim StikDebug's bundle identifier or application group.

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

Hedgehog asks for confirmation before executing an external JIT request.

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
