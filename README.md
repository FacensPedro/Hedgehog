# Hedgehog

Lightweight iOS JIT enabler designed for low RAM overhead and compatibility with existing StikDebug URL schemes.

## Features
- Minimalist dark UI (black background with dark gray controls)
- Instant detach after enabling JIT to reduce background memory pressure
- Built-in support for `stikdebug://` and `hedgehog://` URL schemes
- Pre-configured list of supported apps

## Setup
1. Generate a pairing file by following [pairing.md](pairing.md).
2. Sideload the `.ipa` built via GitHub Actions.
3. Import your `.mobiledevicepairing` file inside Hedgehog.
