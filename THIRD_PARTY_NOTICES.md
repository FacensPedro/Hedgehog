# Third-party notices

## StikJIT 2.0.1

Hedgehog builds the StikJIT source and its bundled iDevice FFI from the pinned upstream revision:

- Project: https://github.com/StikDebug/StikJIT
- Revision: `b3e01a30ded4cd0b27cf1b6bd42f123bbdf49c3a`
- License: Mozilla Public License 2.0
- License text: https://github.com/StikDebug/StikJIT/blob/b3e01a30ded4cd0b27cf1b6bd42f123bbdf49c3a/LICENSE
- Source: https://github.com/StikDebug/StikJIT/tree/b3e01a30ded4cd0b27cf1b6bd42f123bbdf49c3a

The build workflow obtains this exact revision into the temporary `StikJITDependency` directory. The upstream code is built into the Hedgehog target with dead-code stripping enabled. No StikDebug application source is copied into Hedgehog.
