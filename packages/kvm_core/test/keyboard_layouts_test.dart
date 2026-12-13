// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'package:kvm_core/kvm_core.dart';
import 'package:test/test.dart';

void main() {
  List<String> codesFor(String text, KeyboardLayout layout) => [
    for (final event in textKeyEvents(text, layout: layout))
      if (event.state) event.code,
  ];

  test('US typing maps letters and shifted symbols', () {
    expect(codesFor('aA!', usLayout), [
      'KeyA',
      'ShiftLeft',
      'KeyA',
      'ShiftLeft',
      'Digit1',
    ]);
  });

  test('German layout swaps y and z', () {
    expect(codesFor('yz', deLayout), ['KeyZ', 'KeyY']);
    expect(codesFor('@', deLayout), ['AltRight', 'KeyQ']);
  });

  test('French layout moves letters and requires Shift for digits', () {
    expect(codesFor('a', frLayout), ['KeyQ']);
    expect(codesFor('q', frLayout), ['KeyA']);
    expect(codesFor('1', frLayout), ['ShiftLeft', 'Digit1']);
    expect(codesFor('&', frLayout), ['Digit1']);
    expect(codesFor('m', frLayout), ['Semicolon']);
  });

  test('Russian layout maps Cyrillic letters to their keys', () {
    expect(codesFor('йфя', ruLayout), ['KeyQ', 'KeyA', 'KeyZ']);
    expect(codesFor('Ё', ruLayout), ['ShiftLeft', 'Backquote']);
  });

  test('characters a layout cannot type are reported as skipped', () {
    final skipped = <String>[];
    final events = textKeyEvents('a€😀', layout: itLayout, skipped: skipped);
    expect(skipped, ['😀']);
    expect(events.where((e) => e.state).map((e) => e.code), [
      'KeyA',
      'AltRight',
      'KeyE',
    ]);
  });

  test('an unknown layout id falls back to US', () {
    expect(layoutById('xx').id, 'us');
    expect(layoutById(null).id, 'us');
    expect(layoutById('de').label, 'German QWERTZ');
  });

  test('every advertised layout can type its own letters', () {
    for (final layout in keyboardLayouts.values) {
      final skipped = <String>[];
      textKeyEvents('abcxyz', layout: layout, skipped: skipped);
      expect(skipped, isEmpty, reason: layout.id);
    }
  });
}
