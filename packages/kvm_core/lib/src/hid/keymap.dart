// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

/// Physical key -> `KeyboardEvent.code` mapping.
///
/// kvmd accepts the same key identifiers a browser sends from
/// `KeyboardEvent.code` ("KeyA", "ControlLeft", ...) and translates them to USB
/// HID usages server-side, so a native client must speak that vocabulary rather
/// than raw HID usage IDs. Flutter exposes the USB HID usage of a physical key
/// (`PhysicalKeyboardKey.usbHidUsage`), so a static table is enough and stays
/// independent of the user's layout.
library;

/// USB HID keyboard/keypad page (0x07) usage -> web key code.
const Map<int, String> _usages = {
  0x04: 'KeyA',
  0x05: 'KeyB',
  0x06: 'KeyC',
  0x07: 'KeyD',
  0x08: 'KeyE',
  0x09: 'KeyF',
  0x0a: 'KeyG',
  0x0b: 'KeyH',
  0x0c: 'KeyI',
  0x0d: 'KeyJ',
  0x0e: 'KeyK',
  0x0f: 'KeyL',
  0x10: 'KeyM',
  0x11: 'KeyN',
  0x12: 'KeyO',
  0x13: 'KeyP',
  0x14: 'KeyQ',
  0x15: 'KeyR',
  0x16: 'KeyS',
  0x17: 'KeyT',
  0x18: 'KeyU',
  0x19: 'KeyV',
  0x1a: 'KeyW',
  0x1b: 'KeyX',
  0x1c: 'KeyY',
  0x1d: 'KeyZ',
  0x1e: 'Digit1',
  0x1f: 'Digit2',
  0x20: 'Digit3',
  0x21: 'Digit4',
  0x22: 'Digit5',
  0x23: 'Digit6',
  0x24: 'Digit7',
  0x25: 'Digit8',
  0x26: 'Digit9',
  0x27: 'Digit0',
  0x28: 'Enter',
  0x29: 'Escape',
  0x2a: 'Backspace',
  0x2b: 'Tab',
  0x2c: 'Space',
  0x2d: 'Minus',
  0x2e: 'Equal',
  0x2f: 'BracketLeft',
  0x30: 'BracketRight',
  0x31: 'Backslash',
  0x32: 'NonUSHash',
  0x33: 'Semicolon',
  0x34: 'Quote',
  0x35: 'Backquote',
  0x36: 'Comma',
  0x37: 'Period',
  0x38: 'Slash',
  0x39: 'CapsLock',
  0x3a: 'F1',
  0x3b: 'F2',
  0x3c: 'F3',
  0x3d: 'F4',
  0x3e: 'F5',
  0x3f: 'F6',
  0x40: 'F7',
  0x41: 'F8',
  0x42: 'F9',
  0x43: 'F10',
  0x44: 'F11',
  0x45: 'F12',
  0x46: 'PrintScreen',
  0x47: 'ScrollLock',
  0x48: 'Pause',
  0x49: 'Insert',
  0x4a: 'Home',
  0x4b: 'PageUp',
  0x4c: 'Delete',
  0x4d: 'End',
  0x4e: 'PageDown',
  0x4f: 'ArrowRight',
  0x50: 'ArrowLeft',
  0x51: 'ArrowDown',
  0x52: 'ArrowUp',
  0x53: 'NumLock',
  0x54: 'NumpadDivide',
  0x55: 'NumpadMultiply',
  0x56: 'NumpadSubtract',
  0x57: 'NumpadAdd',
  0x58: 'NumpadEnter',
  0x59: 'Numpad1',
  0x5a: 'Numpad2',
  0x5b: 'Numpad3',
  0x5c: 'Numpad4',
  0x5d: 'Numpad5',
  0x5e: 'Numpad6',
  0x5f: 'Numpad7',
  0x60: 'Numpad8',
  0x61: 'Numpad9',
  0x62: 'Numpad0',
  0x63: 'NumpadDecimal',
  0x64: 'IntlBackslash',
  0x65: 'ContextMenu',
  0x67: 'NumpadEqual',
  0xe0: 'ControlLeft',
  0xe1: 'ShiftLeft',
  0xe2: 'AltLeft',
  0xe3: 'MetaLeft',
  0xe4: 'ControlRight',
  0xe5: 'ShiftRight',
  0xe6: 'AltRight',
  0xe7: 'MetaRight',
};

/// Returns the web key code for a USB HID usage, or null when the device has no
/// equivalent (media keys, vendor keys).
///
/// Flutter reports `PhysicalKeyboardKey.usbHidUsage` with the HID usage page in
/// the high bits (`0x00070004` for the A key), so the page is stripped before
/// the table lookup. Bare usage IDs (`0x04`) are accepted as well.
String? webCodeForUsbHidUsage(int? usage) {
  if (usage == null) return null;
  final page = (usage >> 16) & 0xffff;
  if (page != 0x00 && page != 0x07) return null;
  return _usages[usage & 0xff];
}

/// All codes this client can send, sorted; useful for shortcut validation and
/// tests.
List<String> get supportedWebCodes => _usages.values.toList()..sort();

/// Reverse lookup, used when persisting user-defined shortcuts. Returns a full
/// HID usage value (page 0x07 in the high bits) like Flutter reports.
int? usbHidUsageForWebCode(String code) {
  for (final entry in _usages.entries) {
    if (entry.value == code) return 0x00070000 | entry.key;
  }
  return null;
}
