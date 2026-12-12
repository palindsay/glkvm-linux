## What this changes

<!-- One or two sentences. Link the issue if there is one. -->

## Why

<!-- The problem this solves, or the protocol fact this implements. -->

## Evidence

<!-- For protocol changes: the firmware path or vendor bundle where the
behaviour was observed, plus a link to the docs section you updated. -->

## Checks

- [ ] `tool/verify.sh` passes (format, analyzers, kernel tests, app tests,
      release build, headless launch)
- [ ] Integration test run for UI/WebRTC changes:
      `DISPLAY=:98 flutter test integration_test/hid_channel_test.dart -d linux`
- [ ] New protocol behaviour has a socket-level test, not a mocked HTTP stack
- [ ] Docs updated (`docs/PROTOCOL.md`, `docs/KVMD_API.md`, or the relevant file)
- [ ] No secrets, passwords or tokens committed
- [ ] New source files carry `// SPDX-License-Identifier: Apache-2.0`

## Screenshots

<!-- For UI changes, before/after. -->
