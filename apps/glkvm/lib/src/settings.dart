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

  static File get _file {
    final home = Platform.environment['HOME'] ?? '.';
    final dir = Directory('$home/.config/glkvm-linux');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return File('${dir.path}/settings.json');
  }

  static ConnectionSettings load() {
    try {
      final raw = _file.readAsStringSync();
      final json = jsonDecode(raw) as Map<String, dynamic>;
      return ConnectionSettings(
        host: json['host'] as String? ?? '',
        user: json['user'] as String? ?? 'admin',
      );
    } catch (_) {
      return const ConnectionSettings();
    }
  }

  void save() {
    try {
      _file.writeAsStringSync(jsonEncode({'host': host, 'user': user}));
    } catch (_) {
      // Settings are a convenience; failing to persist is not fatal.
    }
  }
}
