// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

/// Keyboard actions built from `KeyboardEvent.code` identifiers.
///
/// kvmd accepts browser key codes and translates them to USB HID usages
/// server-side, so a shortcut or a pasted string can be expressed as a sequence
/// of press/release events without a client-side layout table.
library;

import 'keyboard_layouts.dart';
import 'keymap.dart';

/// One key state transition.
typedef HidKeyEvent = ({String code, bool state});

/// Presses [codes] in order, then releases them in reverse order. Holding the
/// modifiers down while the final key goes down is what makes `Ctrl+Alt+Del`
/// register as a chord instead of three separate presses.
List<HidKeyEvent> comboEvents(List<String> codes) {
  final events = <HidKeyEvent>[];
  for (final code in codes) {
    events.add((code: code, state: true));
  }
  for (final code in codes.reversed) {
    events.add((code: code, state: false));
  }
  return events;
}

/// Parses a human-readable chord such as `ctrl+alt+del` into web key codes.
///
/// Throws [FormatException] when a token is unknown, so a stored macro that
/// references a key this client cannot send is reported instead of silently
/// sending nothing.
List<String> parseCombo(String combo) {
  final tokens = combo
      .split('+')
      .map((token) => token.trim())
      .where((token) => token.isNotEmpty)
      .toList();
  if (tokens.isEmpty) {
    throw const FormatException('empty shortcut');
  }
  final codes = <String>[];
  for (final token in tokens) {
    final code = _aliases[token.toLowerCase()];
    if (code == null) {
      throw FormatException('unknown key "$token"');
    }
    codes.add(code);
  }
  return codes;
}

/// Renders codes back into the `ctrl+alt+del` form used for display.
String comboLabel(List<String> codes) {
  return codes.map((code) => _labels[code] ?? code).join('+');
}

const Map<String, String> _aliases = {
  'ctrl': 'ControlLeft',
  'control': 'ControlLeft',
  'shift': 'ShiftLeft',
  'alt': 'AltLeft',
  'meta': 'MetaLeft',
  'super': 'MetaLeft',
  'win': 'MetaLeft',
  'cmd': 'MetaLeft',
  'esc': 'Escape',
  'escape': 'Escape',
  'del': 'Delete',
  'delete': 'Delete',
  'enter': 'Enter',
  'return': 'Enter',
  'tab': 'Tab',
  'space': 'Space',
  'backspace': 'Backspace',
  'home': 'Home',
  'end': 'End',
  'pageup': 'PageUp',
  'pagedown': 'PageDown',
  'insert': 'Insert',
  'up': 'ArrowUp',
  'down': 'ArrowDown',
  'left': 'ArrowLeft',
  'right': 'ArrowRight',
  'f1': 'F1',
  'f2': 'F2',
  'f3': 'F3',
  'f4': 'F4',
  'f5': 'F5',
  'f6': 'F6',
  'f7': 'F7',
  'f8': 'F8',
  'f9': 'F9',
  'f10': 'F10',
  'f11': 'F11',
  'f12': 'F12',
};

const Map<String, String> _labels = {
  'ControlLeft': 'ctrl',
  'ShiftLeft': 'shift',
  'AltLeft': 'alt',
  'MetaLeft': 'meta',
  'Escape': 'esc',
  'Delete': 'del',
  'Enter': 'enter',
  'ArrowUp': 'up',
  'ArrowDown': 'down',
  'ArrowLeft': 'left',
  'ArrowRight': 'right',
  'PageUp': 'pageup',
  'PageDown': 'pagedown',
};

/// Character -> key code plus whether Shift must be held.
const Map<String, ({String code, bool shift})> _charMap = {
  ' ': (code: 'Space', shift: false),
  '\n': (code: 'Enter', shift: false),
  '\r': (code: 'Enter', shift: false),
  '\t': (code: 'Tab', shift: false),
  '`': (code: 'Backquote', shift: false),
  '~': (code: 'Backquote', shift: true),
  '-': (code: 'Minus', shift: false),
  '_': (code: 'Minus', shift: true),
  '=': (code: 'Equal', shift: false),
  '+': (code: 'Equal', shift: true),
  '[': (code: 'BracketLeft', shift: false),
  '{': (code: 'BracketLeft', shift: true),
  ']': (code: 'BracketRight', shift: false),
  '}': (code: 'BracketRight', shift: true),
  '\\': (code: 'Backslash', shift: false),
  '|': (code: 'Backslash', shift: true),
  ';': (code: 'Semicolon', shift: false),
  ':': (code: 'Semicolon', shift: true),
  "'": (code: 'Quote', shift: false),
  '"': (code: 'Quote', shift: true),
  ',': (code: 'Comma', shift: false),
  '<': (code: 'Comma', shift: true),
  '.': (code: 'Period', shift: false),
  '>': (code: 'Period', shift: true),
  '/': (code: 'Slash', shift: false),
  '?': (code: 'Slash', shift: true),
  '1': (code: 'Digit1', shift: false),
  '!': (code: 'Digit1', shift: true),
  '2': (code: 'Digit2', shift: false),
  '@': (code: 'Digit2', shift: true),
  '3': (code: 'Digit3', shift: false),
  '#': (code: 'Digit3', shift: true),
  '4': (code: 'Digit4', shift: false),
  '\$': (code: 'Digit4', shift: true),
  '5': (code: 'Digit5', shift: false),
  '%': (code: 'Digit5', shift: true),
  '6': (code: 'Digit6', shift: false),
  '^': (code: 'Digit6', shift: true),
  '7': (code: 'Digit7', shift: false),
  '&': (code: 'Digit7', shift: true),
  '8': (code: 'Digit8', shift: false),
  '*': (code: 'Digit8', shift: true),
  '9': (code: 'Digit9', shift: false),
  '(': (code: 'Digit9', shift: true),
  '0': (code: 'Digit0', shift: false),
  ')': (code: 'Digit0', shift: true),
};

/// Expands [text] into press/release events for every character this client can
/// type on the target layout. Characters the layout cannot produce (emoji,
/// characters on an AltGr layer the client does not model) are skipped and
/// reported in [skipped].
///
/// [layout] defaults to US QWERTY; physical key events are unaffected because
/// they already carry `KeyboardEvent.code` values.
List<HidKeyEvent> textKeyEvents(
  String text, {
  KeyboardLayout layout = usLayout,
  List<String>? skipped,
}) {
  final events = <HidKeyEvent>[];
  for (final rune in text.runes) {
    final char = String.fromCharCode(rune);
    if (char == ' ' || char == '\n' || char == '\r' || char == '\t') {
      final code = char == ' '
          ? 'Space'
          : char == '\t'
          ? 'Tab'
          : 'Enter';
      events.addAll(comboEvents([code]));
      continue;
    }
    final KeyStroke? stroke;
    if (layout.id == 'us') {
      final lower = char.toLowerCase();
      if (RegExp(r'^[a-z]$').hasMatch(lower)) {
        stroke = (
          code: 'Key${lower.toUpperCase()}',
          shift: char != lower,
          altGr: false,
        );
      } else {
        final base = _charMap[char];
        stroke = base == null
            ? null
            : (code: base.code, shift: base.shift, altGr: false);
      }
    } else {
      stroke = layout.strokeFor(char);
    }
    if (stroke == null) {
      skipped?.add(char);
      continue;
    }
    final codes = <String>[
      if (stroke.altGr) 'AltRight',
      if (stroke.shift) 'ShiftLeft',
      stroke.code,
    ];
    events.addAll(comboEvents(codes));
  }
  return events;
}

/// True when every code in [codes] is one the client knows how to send.
bool areSupportedCodes(List<String> codes) {
  final known = supportedWebCodes.toSet();
  return codes.every(known.contains);
}
