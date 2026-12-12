// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'package:kvm_core/kvm_core.dart';
import 'package:test/test.dart';

void main() {
  test('maps letters, digits and modifiers', () {
    expect(webCodeForUsbHidUsage(0x04), 'KeyA');
    expect(webCodeForUsbHidUsage(0x1d), 'KeyZ');
    expect(webCodeForUsbHidUsage(0x1e), 'Digit1');
    expect(webCodeForUsbHidUsage(0x27), 'Digit0');
    expect(webCodeForUsbHidUsage(0xe0), 'ControlLeft');
    expect(webCodeForUsbHidUsage(0xe5), 'ShiftRight');
    expect(webCodeForUsbHidUsage(0x28), 'Enter');
    expect(webCodeForUsbHidUsage(0x45), 'F12');
    expect(webCodeForUsbHidUsage(0x62), 'Numpad0');
  });

  test('accepts Flutter-style usages that carry the HID page', () {
    // PhysicalKeyboardKey.keyA.usbHidUsage == 0x00070004 on Flutter desktop.
    expect(webCodeForUsbHidUsage(0x00070004), 'KeyA');
    expect(webCodeForUsbHidUsage(0x00070028), 'Enter');
    expect(webCodeForUsbHidUsage(0x000700e1), 'ShiftLeft');
    expect(webCodeForUsbHidUsage(0x00070029), 'Escape');
  });

  test('returns null for unmapped, foreign-page or null usages', () {
    expect(webCodeForUsbHidUsage(null), isNull);
    expect(webCodeForUsbHidUsage(0x00), isNull);
    expect(webCodeForUsbHidUsage(0x100), isNull);
    // Consumer page (0x0C) media keys are not in the table.
    expect(webCodeForUsbHidUsage(0x000c00e9), isNull);
  });

  test('reverse lookup round-trips with full usage values', () {
    for (final code in ['KeyA', 'F7', 'ControlRight', 'NumpadEnter']) {
      final usage = usbHidUsageForWebCode(code);
      expect(usage, isNotNull);
      expect(usage! >> 16, 0x07);
      expect(webCodeForUsbHidUsage(usage), code);
    }
    expect(usbHidUsageForWebCode('KeyDoesNotExist'), isNull);
  });

  test('every code is a distinct web code', () {
    final codes = supportedWebCodes;
    expect(codes.toSet().length, codes.length);
    expect(codes, containsAll(['KeyA', 'Space', 'ArrowUp']));
  });
}
