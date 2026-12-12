// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'package:test/test.dart';
import 'package:kvm_core/kvm_core.dart';

void main() {
  group('parseCombo', () {
    test('resolves aliases to web key codes', () {
      expect(parseCombo('ctrl+alt+del'), ['ControlLeft', 'AltLeft', 'Delete']);
      expect(parseCombo('Ctrl + Shift + Esc'), [
        'ControlLeft',
        'ShiftLeft',
        'Escape',
      ]);
      expect(parseCombo('super'), ['MetaLeft']);
      expect(parseCombo('f2'), ['F2']);
    });

    test('rejects empty and unknown tokens', () {
      expect(() => parseCombo(''), throwsFormatException);
      expect(parseCombo('ctrl+'), ['ControlLeft']);
      expect(() => parseCombo('ctrl+banana'), throwsFormatException);
    });

    test('renders a display label', () {
      expect(comboLabel(parseCombo('ctrl+alt+del')), 'ctrl+alt+del');
      expect(comboLabel(['F2']), 'F2');
      expect(comboLabel(['KeyA']), 'KeyA');
    });
  });

  group('comboEvents', () {
    test('presses modifiers first and releases in reverse', () {
      final events = comboEvents(['ControlLeft', 'AltLeft', 'Delete']);
      expect(events.map((e) => (e.code, e.state)).toList(), [
        ('ControlLeft', true),
        ('AltLeft', true),
        ('Delete', true),
        ('Delete', false),
        ('AltLeft', false),
        ('ControlLeft', false),
      ]);
    });
  });

  group('textKeyEvents', () {
    test('types letters with case-sensitive shift', () {
      final events = textKeyEvents('Hi');
      expect(events, [
        (code: 'ShiftLeft', state: true),
        (code: 'KeyH', state: true),
        (code: 'KeyH', state: false),
        (code: 'ShiftLeft', state: false),
        (code: 'KeyI', state: true),
        (code: 'KeyI', state: false),
      ]);
    });

    test('maps punctuation, digits and control characters', () {
      final skipped = <String>[];
      final events = textKeyEvents('a1!?@\n\t', skipped: skipped);
      expect(skipped, isEmpty);
      final codes = events.where((e) => e.state).map((e) => e.code).toList();
      expect(codes, [
        'KeyA',
        'Digit1',
        'ShiftLeft',
        'Digit1',
        'ShiftLeft',
        'Slash',
        'ShiftLeft',
        'Digit2',
        'Enter',
        'Tab',
      ]);
    });

    test('skips characters it cannot type', () {
      final skipped = <String>[];
      final events = textKeyEvents('a€b', skipped: skipped);
      expect(skipped, ['€']);
      expect(events.where((e) => e.state).map((e) => e.code), ['KeyA', 'KeyB']);
    });

    test('every mapped character resolves to a supported code', () {
      const sample =
          "abcXYZ 019 !@#\$%^&*()_-+=[]{}|;:"
          ",.<>/?~`";
      final codes = textKeyEvents(
        sample,
      ).where((e) => e.state).map((e) => e.code).toList();
      expect(areSupportedCodes(codes), isTrue);
    });
  });
}
