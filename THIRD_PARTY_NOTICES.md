# Third-party notices

## StikJIT 2.0.1

Hedgehog builds the StikJIT source and its bundled iDevice FFI from the pinned upstream revision:

- Project: https://github.com/StikDebug/StikJIT
- Revision: `a9ccad90c7a8cb547f77ff338890e6633a65ac43`
- License: Mozilla Public License 2.0
- License text: https://github.com/StikDebug/StikJIT/blob/a9ccad90c7a8cb547f77ff338890e6633a65ac43/LICENSE
- Source: https://github.com/StikDebug/StikJIT/tree/a9ccad90c7a8cb547f77ff338890e6633a65ac43

The build workflow obtains this exact revision into the temporary `StikJITDependency` directory. The upstream code is built into the Hedgehog target with dead-code stripping enabled. No StikDebug application source is copied into Hedgehog.
