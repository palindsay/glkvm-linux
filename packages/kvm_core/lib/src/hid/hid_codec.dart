// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

/// HID framing for the GLKVM WebRTC data channel.
///
/// Reverse engineered from the firmware web client
/// (`usr/share/kvmd/glweb/assets/index-*.js`, function `Ps(e, {event_type,
/// event})`). The data channel carries a compact binary protocol:
///
/// | byte 0 | meaning            | layout after byte 0                     |
/// |--------|--------------------|-----------------------------------------|
/// | 0x01   | key                | state (1 byte), ASCII key code          |
/// | 0x02   | mouse button       | state (1 byte), ASCII button name       |
/// | 0x03   | absolute mouse     | x int16 BE, y int16 BE (signed, -32768..32767) |
/// | 0x04   | relative mouse     | squash (1 byte), then int8 x,y pairs    |
/// | 0x05   | wheel              | squash (1 byte), then int8 x,y pairs    |
///
/// When the data channel is unavailable the same events are sent as JSON over
/// `/api/ws`; [HidCodec.keyJson] and friends produce those payloads.
library;

import 'dart:typed_data';

/// Encoders for the binary HID channel.
abstract final class HidCodec {
  /// Absolute mouse coordinates are transmitted in a signed 16-bit range where
  /// -32768 is the left/top edge and 32767 the right/bottom edge.
  static const int absMin = -32768;
  static const int absMax = 32767;

  /// Key press/release. [code] must be a `KeyboardEvent.code` value such as
  /// `KeyA`, `Enter` or `ControlLeft`; the device translates those to USB HID
  /// usages server-side (`kvmd/keyboard/mappings`).
  static Uint8List key(String code, {required bool state}) {
    final bytes = _ascii(code);
    final out = Uint8List(2 + bytes.length);
    out[0] = 0x01;
    out[1] = state ? 1 : 0;
    out.setRange(2, out.length, bytes);
    return out;
  }

  /// Mouse button press/release. [button] is `left`, `right` or `middle`.
  static Uint8List mouseButton(String button, {required bool state}) {
    final bytes = _ascii(button);
    final out = Uint8List(2 + bytes.length);
    out[0] = 0x02;
    out[1] = state ? 1 : 0;
    out.setRange(2, out.length, bytes);
    return out;
  }

  /// Absolute pointer position. Coordinates are clamped into the protocol
  /// range; [x] and [y] are already in device space.
  static Uint8List mouseMove(int x, int y) {
    final cx = x.clamp(absMin, absMax);
    final cy = y.clamp(absMin, absMax);
    final out = Uint8List(5);
    out[0] = 0x03;
    out[1] = (cx >> 8) & 0xff;
    out[2] = cx & 0xff;
    out[3] = (cy >> 8) & 0xff;
    out[4] = cy & 0xff;
    return out;
  }

  /// Relative pointer motion. Each pair is an int8 delta in device pixels.
  static Uint8List mouseRelative(
    List<(int, int)> deltas, {
    bool squash = true,
  }) {
    return _deltas(0x04, deltas, squash: squash);
  }

  /// Wheel scroll. Positive y scrolls down, positive x scrolls right.
  static Uint8List mouseWheel(List<(int, int)> deltas, {bool squash = true}) {
    return _deltas(0x05, deltas, squash: squash);
  }

  static Uint8List _deltas(
    int opcode,
    List<(int, int)> deltas, {
    required bool squash,
  }) {
    final out = Uint8List(2 + deltas.length * 2);
    out[0] = opcode;
    out[1] = squash ? 1 : 0;
    for (var i = 0; i < deltas.length; i++) {
      out[2 + i * 2] = deltas[i].$1.clamp(-128, 127) & 0xff;
      out[3 + i * 2] = deltas[i].$2.clamp(-128, 127) & 0xff;
    }
    return out;
  }

  /// Converts a normalized position (0..1 inside the remote screen) into the
  /// signed 16-bit absolute coordinate space. Matches the firmware's
  /// `Ns(e, 0, width, -32768, 32767)` remap.
  static int normalizedToAbsolute(double fraction) {
    final v = (fraction.clamp(0.0, 1.0) * (absMax - absMin) + absMin).round();
    return v.clamp(absMin, absMax);
  }

  /// JSON fallback payloads for `/api/ws`.
  static Map<String, dynamic> keyJson(String code, {required bool state}) => {
    'event_type': 'key',
    'event': {'key': code, 'state': state},
  };

  static Map<String, dynamic> mouseButtonJson(
    String button, {
    required bool state,
  }) => {
    'event_type': 'mouse_button',
    'event': {'button': button, 'state': state},
  };

  static Map<String, dynamic> mouseMoveJson(int x, int y) => {
    'event_type': 'mouse_move',
    'event': {
      'to': {'x': x, 'y': y},
    },
  };

  static Map<String, dynamic> mouseRelativeJson(
    List<(int, int)> deltas, {
    bool squash = true,
  }) => {
    'event_type': 'mouse_relative',
    'event': {
      'delta': [
        for (final d in deltas) {'x': d.$1, 'y': d.$2},
      ],
      'squash': squash,
    },
  };

  static Map<String, dynamic> mouseWheelJson(
    List<(int, int)> deltas, {
    bool squash = true,
  }) => {
    'event_type': 'mouse_wheel',
    'event': {
      'delta': [
        for (final d in deltas) {'x': d.$1, 'y': d.$2},
      ],
      'squash': squash,
    },
  };

  static Uint8List _ascii(String value) {
    final units = value.codeUnits;
    for (final u in units) {
      if (u > 0x7f) {
        throw ArgumentError.value(value, 'value', 'must be ASCII');
      }
    }
    return Uint8List.fromList(units);
  }
}
