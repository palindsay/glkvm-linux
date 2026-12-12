// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'dart:convert';
import 'dart:io';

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
  });

  final String host;
  final String user;
  final List<SavedMacro> macros;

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
      return ConnectionSettings(
        host: json['host'] as String? ?? '',
        user: json['user'] as String? ?? 'admin',
        macros: List.unmodifiable(macros),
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
  }) {
    return ConnectionSettings(
      host: host ?? this.host,
      user: user ?? this.user,
      macros: macros ?? this.macros,
    );
  }
}
