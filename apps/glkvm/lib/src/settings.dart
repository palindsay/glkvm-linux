// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'dart:convert';
import 'dart:io';

/// User-facing connection settings, persisted under `~/.config/glkvm-linux`.
///
/// The password is deliberately not stored; only the host and user name are
/// remembered so reconnecting is a single click.
class ConnectionSettings {
  const ConnectionSettings({this.host = '', this.user = 'admin'});

  final String host;
  final String user;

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
      return ConnectionSettings(
        host: json['host'] as String? ?? '',
        user: json['user'] as String? ?? 'admin',
      );
    } catch (_) {
      return const ConnectionSettings();
    }
  }

  void save({Directory? dir}) {
    try {
      _fileIn(dir ?? defaultDir())
          .writeAsStringSync(jsonEncode({'host': host, 'user': user}));
    } catch (_) {
      // Settings are a convenience; failing to persist is not fatal.
    }
  }
}
