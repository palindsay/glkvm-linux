# Contributing

Thanks for taking a look. This project is a native Linux client for GLKVM
hardware, built from observation of the vendor apps and firmware. Contributions
that keep the protocol facts honest and the tests real are the most valuable.

## Ground rules

- Be civil. `CODE_OF_CONDUCT.md` applies to issues, reviews and discussions.
- Protocol claims need evidence. If you add or change a request, header, frame
  layout or timing, cite the file and symbol you observed it in (vendor bundle,
  firmware path) in `docs/PROTOCOL.md` and link it from the code comment.
- Never commit secrets, device passwords or captured tokens. Test fixtures
  (`admin`/`secret`, `nobody@example.com`) are fine.

## Development setup

Requirements: Flutter 3.50.2 or newer, Dart 3.14.2 or newer, GTK 3 development
headers, Mesa and `libpulse-dev`.

```bash
cd packages/kvm_core && dart pub get
cd apps/glkvm && flutter pub get
```

## Before opening a pull request

Run the full gate:

```bash
make verify        # same as ./tool/verify.sh
```

Individual gates: `make format`, `make analyze`, `make test`, `make
discovery-smoke`, `make integration`, `make build`.

It must pass: formatting, both analyzers at zero findings, kernel tests with
coverage, app tests, the release build and a headless launch. For UI or WebRTC
changes also run the integration test:

```bash
cd apps/glkvm
Xvfb :98 -screen 0 1280x800x24 &
DISPLAY=:98 flutter test integration_test/hid_channel_test.dart -d linux
```

## What a good change looks like

- **Protocol kernel changes** (`packages/kvm_core`) come with a socket-level test
  that exercises the real code path: a local `HttpServer` or `WebSocket` server
  serving the observed payload, not a mocked HTTP client.
- **UI changes** come with a widget test that asserts behaviour, not pixels, and
  an injected fake for anything that would touch the network.
- **Performance-sensitive code** (input path, metrics, rendering) is measured,
  not asserted. `dart run tool/bench.dart` covers the input hot path; frame
  timings are reported by the session diagnostics log.
- Keep the layering: no Flutter imports in `kvm_core`, no protocol logic in
  widgets.

## Commit messages

Imperative subject line under ~72 characters, then a body explaining why. If a
change alters protocol behaviour, say which endpoint or frame and link the doc
section.

## License of contributions

By submitting a pull request you agree that your contribution is licensed under
the Apache License 2.0 (see `LICENSE`), and you confirm you have the right to
submit it. Add `// SPDX-License-Identifier: Apache-2.0` to new source files.
