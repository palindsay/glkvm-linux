// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'dart:typed_data';

import 'package:kvm_core/kvm_core.dart';
import 'package:test/test.dart';

void main() {
  group('key frames', () {
    test('encodes opcode, state and ASCII code', () {
      expect(
        HidCodec.key('KeyA', state: true),
        equals(Uint8List.fromList([0x01, 1, ...'KeyA'.codeUnits])),
      );
      expect(
        HidCodec.key('Enter', state: false),
        equals(Uint8List.fromList([0x01, 0, ...'Enter'.codeUnits])),
      );
    });

    test('rejects non-ASCII codes', () {
      expect(() => HidCodec.key('é', state: true), throwsArgumentError);
    });
  });

  group('mouse buttons', () {
    test('encodes opcode, state and button name', () {
      expect(
        HidCodec.mouseButton('left', state: true),
        equals(Uint8List.fromList([0x02, 1, ...'left'.codeUnits])),
      );
      expect(
        HidCodec.mouseButton('middle', state: false),
        equals(Uint8List.fromList([0x02, 0, ...'middle'.codeUnits])),
      );
    });
  });

  group('absolute mouse', () {
    test('encodes big-endian signed coordinates', () {
      final frame = HidCodec.mouseMove(1000, 2000);
      expect(frame, equals(Uint8List.fromList([3, 0x03, 0xe8, 0x07, 0xd0])));
    });

    test('encodes negative coordinates in two\'s complement', () {
      final frame = HidCodec.mouseMove(-32768, 32767);
      expect(frame, equals(Uint8List.fromList([3, 0x80, 0x00, 0x7f, 0xff])));
      expect(frame[1] & 0x80, 0x80);
    });

    test('clamps out-of-range values', () {
      final frame = HidCodec.mouseMove(-99999, 99999);
      expect(frame.sublist(1), equals([0x80, 0x00, 0x7f, 0xff]));
    });

    test('maps normalized positions into the protocol range', () {
      expect(HidCodec.normalizedToAbsolute(0.0), -32768);
      expect(HidCodec.normalizedToAbsolute(1.0), 32767);
      expect(HidCodec.normalizedToAbsolute(0.5), -1);
      expect(HidCodec.normalizedToAbsolute(-5), -32768);
      expect(HidCodec.normalizedToAbsolute(42), 32767);
    });
  });

  group('relative mouse and wheel', () {
    test('encodes deltas as int8 pairs', () {
      expect(
        HidCodec.mouseRelative([(10, -20)], squash: true),
        equals(Uint8List.fromList([4, 1, 10, 236])),
      );
      expect(
        HidCodec.mouseWheel([(0, 120), (-5, 3)], squash: false),
        equals(Uint8List.fromList([5, 0, 0, 120, 251, 3])),
      );
    });

    test('clamps deltas into int8', () {
      final frame = HidCodec.mouseRelative([(500, -500)]);
      expect(frame[2], 127);
      expect(frame[3], 128);
    });
  });

  group('JSON fallback payloads', () {
    test('key payload matches firmware shape', () {
      expect(HidCodec.keyJson('KeyA', state: true), {
        'event_type': 'key',
        'event': {'key': 'KeyA', 'state': true},
      });
    });

    test('mouse move payload matches firmware shape', () {
      expect(HidCodec.mouseMoveJson(10, -20), {
        'event_type': 'mouse_move',
        'event': {
          'to': {'x': 10, 'y': -20},
        },
      });
    });

    test('relative and wheel payloads carry delta lists', () {
      expect(HidCodec.mouseRelativeJson([(1, 2), (3, 4)]), {
        'event_type': 'mouse_relative',
        'event': {
          'delta': [
            {'x': 1, 'y': 2},
            {'x': 3, 'y': 4},
          ],
          'squash': true,
        },
      });
      expect(
        HidCodec.mouseWheelJson([(0, -120)], squash: false)['event'],
        containsPair('squash', false),
      );
    });
  });
}
