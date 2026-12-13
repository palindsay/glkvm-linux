// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

/// Target keyboard layouts for the type-text feature.
///
/// Physical key events are always sent as `KeyboardEvent.code`, so the target
/// operating system applies its own layout for shortcuts. Typing *text* is the
/// exception: a string has characters, not key codes, so the client must know
/// which physical key produces each character on the target's layout.
library;

/// One character-to-key mapping. [altGr] selects the AltGr layer used by
/// European layouts for characters such as `@` on a German keyboard.
typedef KeyStroke = ({String code, bool shift, bool altGr});

/// A keyboard layout the type-text panel can target.
class KeyboardLayout {
  const KeyboardLayout({
    required this.id,
    required this.label,
    this.letters = const {},
    this.chars = const {},
  });

  /// Stable identifier persisted in settings.
  final String id;

  /// Human-readable name shown in the picker.
  final String label;

  /// Lower-case letter overrides; anything absent maps to `Key<UPPER>`.
  final Map<String, String> letters;

  /// Punctuation and symbol overrides.
  final Map<String, KeyStroke> chars;

  /// Resolves one character, or null when the layout cannot type it.
  KeyStroke? strokeFor(String char) {
    final lower = char.toLowerCase();
    final mapped = letters[lower];
    if (mapped != null) {
      return (code: mapped, shift: char != lower, altGr: false);
    }
    if (RegExp(r'^[a-z]$').hasMatch(lower)) {
      return (
        code: 'Key${lower.toUpperCase()}',
        shift: char != lower,
        altGr: false,
      );
    }
    return chars[char];
  }
}

const KeyStroke _plain = (code: '', shift: false, altGr: false);

/// US QWERTY, the default and the base every other layout overrides.
const KeyboardLayout usLayout = KeyboardLayout(
  id: 'us',
  label: 'US QWERTY',
  chars: {' ': _plain, '\n': _plain},
);

/// UK QWERTY differs from US in the quote and at-sign positions.
const KeyboardLayout ukLayout = KeyboardLayout(
  id: 'uk',
  label: 'UK QWERTY',
  chars: {
    '"': (code: 'Digit2', shift: true, altGr: false),
    '@': (code: 'Quote', shift: true, altGr: false),
    '~': (code: 'Backquote', shift: false, altGr: false),
    '\\': (code: 'Backslash', shift: false, altGr: false),
    '|': (code: 'Backslash', shift: false, altGr: true),
  },
);

/// German QWERTZ: y/z swapped, umlauts on the bracket keys.
const KeyboardLayout deLayout = KeyboardLayout(
  id: 'de',
  label: 'German QWERTZ',
  letters: {'y': 'KeyZ', 'z': 'KeyY'},
  chars: {
    'ß': (code: 'Minus', shift: false, altGr: false),
    '?': (code: 'Minus', shift: true, altGr: false),
    'ä': (code: 'Quote', shift: false, altGr: false),
    'Ä': (code: 'Quote', shift: true, altGr: false),
    'ö': (code: 'Semicolon', shift: false, altGr: false),
    'Ö': (code: 'Semicolon', shift: true, altGr: false),
    'ü': (code: 'BracketLeft', shift: false, altGr: false),
    'Ü': (code: 'BracketLeft', shift: true, altGr: false),
    '+': (code: 'BracketRight', shift: false, altGr: false),
    '*': (code: 'BracketRight', shift: true, altGr: false),
    '@': (code: 'KeyQ', shift: false, altGr: true),
    '€': (code: 'KeyE', shift: false, altGr: true),
    '|': (code: 'Backslash', shift: false, altGr: true),
    '~': (code: 'Backslash', shift: false, altGr: true),
    '{': (code: 'Digit7', shift: false, altGr: true),
    '[': (code: 'Digit8', shift: false, altGr: true),
    ']': (code: 'Digit9', shift: false, altGr: true),
    '}': (code: 'Digit0', shift: false, altGr: true),
    '\\': (code: 'Digit0', shift: false, altGr: true),
  },
);

/// French AZERTY: letters and digits sit on different physical keys.
const KeyboardLayout frLayout = KeyboardLayout(
  id: 'fr',
  label: 'French AZERTY',
  letters: {
    'a': 'KeyQ',
    'q': 'KeyA',
    'z': 'KeyW',
    'w': 'KeyZ',
    'm': 'Semicolon',
  },
  chars: {
    '&': (code: 'Digit1', shift: false, altGr: false),
    '1': (code: 'Digit1', shift: true, altGr: false),
    'é': (code: 'Digit2', shift: false, altGr: false),
    '2': (code: 'Digit2', shift: true, altGr: false),
    '"': (code: 'Digit3', shift: false, altGr: false),
    '3': (code: 'Digit3', shift: true, altGr: false),
    "'": (code: 'Digit4', shift: false, altGr: false),
    '4': (code: 'Digit4', shift: true, altGr: false),
    '(': (code: 'Digit5', shift: false, altGr: false),
    '5': (code: 'Digit5', shift: true, altGr: false),
    '-': (code: 'Digit6', shift: false, altGr: false),
    '6': (code: 'Digit6', shift: true, altGr: false),
    'è': (code: 'Digit7', shift: false, altGr: false),
    '7': (code: 'Digit7', shift: true, altGr: false),
    '_': (code: 'Digit8', shift: false, altGr: false),
    '8': (code: 'Digit8', shift: true, altGr: false),
    'ç': (code: 'Digit9', shift: false, altGr: false),
    '9': (code: 'Digit9', shift: true, altGr: false),
    'à': (code: 'Digit0', shift: false, altGr: false),
    '0': (code: 'Digit0', shift: true, altGr: false),
    ')': (code: 'Minus', shift: false, altGr: false),
    '=': (code: 'Minus', shift: true, altGr: false),
    '^': (code: 'BracketLeft', shift: false, altGr: false),
    r'$': (code: 'BracketRight', shift: false, altGr: false),
    '£': (code: 'BracketRight', shift: true, altGr: false),
    'ù': (code: 'Quote', shift: false, altGr: false),
    '%': (code: 'Quote', shift: true, altGr: false),
    '*': (code: 'Backslash', shift: false, altGr: false),
    'µ': (code: 'Backslash', shift: true, altGr: false),
    '<': (code: 'Backslash', shift: false, altGr: true),
    '>': (code: 'Backslash', shift: true, altGr: true),
    ',': (code: 'KeyM', shift: false, altGr: false),
    '?': (code: 'KeyM', shift: true, altGr: false),
    ';': (code: 'Comma', shift: false, altGr: false),
    '.': (code: 'Comma', shift: true, altGr: false),
    ':': (code: 'Period', shift: false, altGr: false),
    '/': (code: 'Period', shift: true, altGr: false),
    '!': (code: 'Slash', shift: false, altGr: false),
    '§': (code: 'Slash', shift: true, altGr: false),
    '@': (code: 'Digit0', shift: false, altGr: true),
    '#': (code: 'Digit3', shift: false, altGr: true),
    '{': (code: 'Digit4', shift: false, altGr: true),
    '}': (code: 'Digit4', shift: true, altGr: true),
    '[': (code: 'Digit5', shift: false, altGr: true),
    ']': (code: 'Digit5', shift: true, altGr: true),
    '|': (code: 'Digit6', shift: false, altGr: true),
    '\\': (code: 'Digit8', shift: false, altGr: true),
    '~': (code: 'Digit2', shift: false, altGr: true),
    '€': (code: 'KeyE', shift: false, altGr: true),
  },
);

/// Spanish QWERTY: ñ and the inverted punctuation marks.
const KeyboardLayout esLayout = KeyboardLayout(
  id: 'es',
  label: 'Spanish',
  chars: {
    'ñ': (code: 'Semicolon', shift: false, altGr: false),
    'Ñ': (code: 'Semicolon', shift: true, altGr: false),
    '´': (code: 'Quote', shift: false, altGr: false),
    '¨': (code: 'Quote', shift: true, altGr: false),
    '¡': (code: 'Equal', shift: false, altGr: false),
    '¿': (code: 'Equal', shift: true, altGr: false),
    '@': (code: 'Digit2', shift: false, altGr: true),
    '€': (code: 'KeyE', shift: false, altGr: true),
    '|': (code: 'Digit1', shift: false, altGr: true),
    '{': (code: 'Quote', shift: false, altGr: true),
    '}': (code: 'Quote', shift: true, altGr: true),
    '[': (code: 'BracketLeft', shift: false, altGr: true),
    ']': (code: 'BracketRight', shift: false, altGr: true),
    '\\': (code: 'Backslash', shift: false, altGr: true),
    '~': (code: 'Digit4', shift: false, altGr: true),
  },
);

/// Italian QWERTY: accented vowels on the punctuation keys.
const KeyboardLayout itLayout = KeyboardLayout(
  id: 'it',
  label: 'Italian',
  chars: {
    'à': (code: 'Quote', shift: false, altGr: false),
    '°': (code: 'Quote', shift: true, altGr: false),
    'è': (code: 'BracketLeft', shift: false, altGr: false),
    'é': (code: 'BracketLeft', shift: true, altGr: false),
    'ì': (code: 'Equal', shift: false, altGr: false),
    'ò': (code: 'Semicolon', shift: false, altGr: false),
    'ç': (code: 'Semicolon', shift: true, altGr: false),
    'ù': (code: 'Backslash', shift: false, altGr: false),
    '§': (code: 'Backslash', shift: true, altGr: false),
    '@': (code: 'Semicolon', shift: false, altGr: true),
    '#': (code: 'Quote', shift: false, altGr: true),
    '€': (code: 'KeyE', shift: false, altGr: true),
    '[': (code: 'BracketLeft', shift: false, altGr: true),
    ']': (code: 'BracketRight', shift: false, altGr: true),
    '{': (code: 'BracketLeft', shift: true, altGr: true),
    '}': (code: 'BracketRight', shift: true, altGr: true),
  },
);

/// Russian ЙЦУКЕН: Cyrillic letters on their physical keys.
const KeyboardLayout ruLayout = KeyboardLayout(
  id: 'ru',
  label: 'Russian ЙЦУКЕН',
  letters: {
    'й': 'KeyQ',
    'ц': 'KeyW',
    'у': 'KeyE',
    'к': 'KeyR',
    'е': 'KeyT',
    'н': 'KeyY',
    'г': 'KeyU',
    'ш': 'KeyI',
    'щ': 'KeyO',
    'з': 'KeyP',
    'х': 'BracketLeft',
    'ъ': 'BracketRight',
    'ф': 'KeyA',
    'ы': 'KeyS',
    'в': 'KeyD',
    'а': 'KeyF',
    'п': 'KeyG',
    'р': 'KeyH',
    'о': 'KeyJ',
    'л': 'KeyK',
    'д': 'KeyL',
    'ж': 'Semicolon',
    'э': 'Quote',
    'я': 'KeyZ',
    'ч': 'KeyX',
    'с': 'KeyC',
    'м': 'KeyV',
    'и': 'KeyB',
    'т': 'KeyN',
    'ь': 'KeyM',
    'б': 'Comma',
    'ю': 'Period',
    '.': 'Slash',
  },
  chars: {
    'ё': (code: 'Backquote', shift: false, altGr: false),
    'Ё': (code: 'Backquote', shift: true, altGr: false),
    '№': (code: 'Digit3', shift: true, altGr: false),
    '«': (code: 'Digit9', shift: true, altGr: false),
    '»': (code: 'Digit0', shift: true, altGr: false),
    ',': (code: 'Slash', shift: false, altGr: false),
    '?': (code: 'Digit7', shift: true, altGr: false),
    ';': (code: 'Digit4', shift: true, altGr: false),
    ':': (code: 'Digit6', shift: true, altGr: false),
  },
);

/// Every layout the client offers, keyed by [KeyboardLayout.id].
const Map<String, KeyboardLayout> keyboardLayouts = {
  'us': usLayout,
  'uk': ukLayout,
  'de': deLayout,
  'fr': frLayout,
  'es': esLayout,
  'it': itLayout,
  'ru': ruLayout,
};

/// Looks up a layout by id, falling back to US.
KeyboardLayout layoutById(String? id) => keyboardLayouts[id] ?? usLayout;
