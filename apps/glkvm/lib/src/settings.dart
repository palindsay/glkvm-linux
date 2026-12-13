// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

/// A named key chord the user can send with one click, e.g. "BIOS setup" ->
/// `ctrl+alt+f2`.
class SavedMacro {
  const SavedMacro({required this.name, required this.combo});

  final String name;
  final String combo;

  Map<String, dynamic> toJson() => {'name': name, 'combo': combo};

  static SavedMacro? fromJson(Object? json) {
    if (json is! Map) return null;
    final name = json['name'];
    final combo = json['combo'];
    if (name is! String || combo is! String) return null;
    if (name.trim().isEmpty || combo.trim().isEmpty) return null;
    return SavedMacro(name: name.trim(), combo: combo.trim());
  }
}

/// User-facing connection settings, persisted under `~/.config/glkvm-linux`.
///
/// The password is deliberately not stored; only the host and user name are
/// remembered so reconnecting is a single click. Saved macros live here too.
class ConnectionSettings {
  const ConnectionSettings({
    this.host = '',
    this.user = 'admin',
    this.macros = const [],
    this.releaseKeysImmediately = false,
    this.swapCtrlCmd = false,
    this.recentHosts = const [],
    this.keyboardLayout = 'us',
    this.showHud = false,
    this.themeMode = 'dark',
  });

  final String host;
  final String user;
  final List<SavedMacro> macros;

  /// Bad-link mode: every key press is sent as an immediate press-release pair.
  final bool releaseKeysImmediately;

  /// Swap Ctrl and Meta for macOS targets.
  final bool swapCtrlCmd;

  /// Recently used hosts, newest first, capped at five.
  final List<String> recentHosts;

  /// Target keyboard layout id for typed text.
  final String keyboardLayout;

  /// Whether the live latency/quality overlay is shown.
  final bool showHud;

  /// Appearance preference: `dark`, `light` or `system`.
  final String themeMode;

  /// Directory holding `settings.json`. Defaults to `$HOME/.config/glkvm-linux`;
  /// tests pass a temporary directory.
  static Directory defaultDir() {
    final home = Platform.environment['HOME'] ?? '.';
    return Directory('$home/.config/glkvm-linux');
  }

  static File _fileIn(Directory dir) {
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return File('${dir.path}/settings.json');
  }

  static ConnectionSettings load({Directory? dir}) {
    try {
      final raw = _fileIn(dir ?? defaultDir()).readAsStringSync();
      final json = jsonDecode(raw) as Map<String, dynamic>;
      final macros = <SavedMacro>[];
      final stored = json['macros'];
      if (stored is List) {
        for (final entry in stored) {
          final macro = SavedMacro.fromJson(entry);
          if (macro != null) macros.add(macro);
        }
      }
      final recent = <String>[];
      final storedRecent = json['recentHosts'];
      if (storedRecent is List) {
        for (final entry in storedRecent) {
          if (entry is String && entry.isNotEmpty && !recent.contains(entry)) {
            recent.add(entry);
          }
        }
      }
      return ConnectionSettings(
        host: json['host'] as String? ?? '',
        user: json['user'] as String? ?? 'admin',
        macros: List.unmodifiable(macros),
        releaseKeysImmediately: json['releaseKeysImmediately'] == true,
        swapCtrlCmd: json['swapCtrlCmd'] == true,
        recentHosts: List.unmodifiable(recent.take(5)),
        keyboardLayout: json['keyboardLayout'] as String? ?? 'us',
        showHud: json['showHud'] == true,
        themeMode: themeModeFromName(json['themeMode'] as String?),
      );
    } catch (_) {
      return const ConnectionSettings();
    }
  }

  void save({Directory? dir}) {
    try {
      _fileIn(dir ?? defaultDir()).writeAsStringSync(
        jsonEncode({
          'host': host,
          'user': user,
          'macros': [for (final macro in macros) macro.toJson()],
          'releaseKeysImmediately': releaseKeysImmediately,
          'swapCtrlCmd': swapCtrlCmd,
          'recentHosts': recentHosts,
          'keyboardLayout': keyboardLayout,
          'showHud': showHud,
          'themeMode': themeMode,
        }),
      );
    } catch (_) {
      // Settings are a convenience; failing to persist is not fatal.
    }
  }

  ConnectionSettings copyWith({
    String? host,
    String? user,
    List<SavedMacro>? macros,
    bool? releaseKeysImmediately,
    bool? swapCtrlCmd,
    List<String>? recentHosts,
    String? keyboardLayout,
    bool? showHud,
    String? themeMode,
  }) {
    return ConnectionSettings(
      host: host ?? this.host,
      user: user ?? this.user,
      macros: macros ?? this.macros,
      releaseKeysImmediately:
          releaseKeysImmediately ?? this.releaseKeysImmediately,
      swapCtrlCmd: swapCtrlCmd ?? this.swapCtrlCmd,
      recentHosts: recentHosts ?? this.recentHosts,
      keyboardLayout: keyboardLayout ?? this.keyboardLayout,
      showHud: showHud ?? this.showHud,
      themeMode: themeMode ?? this.themeMode,
    );
  }

  /// The appearance mode as a Flutter [ThemeMode].
  ThemeMode get theme => themeModeValue(themeMode);

  /// Returns a copy with [host] moved to the front of [recentHosts].
  ConnectionSettings withRecentHost(String host) {
    final next = [
      host,
      for (final existing in recentHosts)
        if (existing != host) existing,
    ].take(5).toList();
    return copyWith(recentHosts: List.unmodifiable(next));
  }
}

/// Validates a stored theme preference, defaulting to dark.
String themeModeFromName(String? name) => switch (name) {
  'light' => 'light',
  'system' => 'system',
  _ => 'dark',
};

/// Maps a stored preference to a [ThemeMode], defaulting to dark.
ThemeMode themeModeValue(String? name) => switch (themeModeFromName(name)) {
  'light' => ThemeMode.light,
  'system' => ThemeMode.system,
  _ => ThemeMode.dark,
};

/// The app-wide appearance preference. Kept outside widget state so the
/// appearance dialog can repaint every surface immediately.
final ValueNotifier<ThemeMode> appThemeMode = ValueNotifier(ThemeMode.dark);

/// Applies a persisted preference at startup and after a change.
void applyThemePreference(String name) {
  appThemeMode.value = themeModeValue(name);
}
