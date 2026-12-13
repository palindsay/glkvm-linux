// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'src/connect_page.dart';
import 'src/session/session_controller.dart';
import 'src/session_page.dart';
import 'src/session/webrtc_video_peer.dart';
import 'src/settings.dart';

void main() {
  configurePeerFactory(WebRtcVideoPeer.new);
  applyThemePreference(ConnectionSettings.load().themeMode);
  runApp(GlkvmApp(target: _autoconnectTarget()));
}

/// `GLKVM_AUTOCONNECT=user:pass@host[:port]` skips the connect page and opens
/// the session directly. Used by CI, kiosks and remote launches where there is
/// no one to type credentials.
class ConnectTarget {
  const ConnectTarget({
    required this.baseUri,
    required this.user,
    required this.password,
  });

  final Uri baseUri;
  final String user;
  final String password;

  static ConnectTarget? parse(String? value) {
    if (value == null || value.trim().isEmpty) return null;
    final at = value.lastIndexOf('@');
    if (at <= 0 || at == value.length - 1) return null;
    final credentials = value.substring(0, at);
    final host = value.substring(at + 1);
    final colon = credentials.indexOf(':');
    if (colon <= 0) return null;
    final user = credentials.substring(0, colon);
    final password = credentials.substring(colon + 1);
    final hasScheme = host.contains('://');
    final uri = Uri.parse(
      hasScheme ? host : 'http://$host${host.contains(':') ? '' : ':80'}',
    );
    return ConnectTarget(baseUri: uri, user: user, password: password);
  }
}

ConnectTarget? _autoconnectTarget() =>
    ConnectTarget.parse(Platform.environment['GLKVM_AUTOCONNECT']);

class GlkvmApp extends StatelessWidget {
  const GlkvmApp({super.key, this.target});

  /// When set, the app opens straight into a session.
  final ConnectTarget? target;

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF4C8DFF);
    final dark = ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: seed,
        brightness: Brightness.dark,
      ),
      useMaterial3: true,
      scaffoldBackgroundColor: const Color(0xFF101215),
    );
    final light = ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: seed,
        brightness: Brightness.light,
      ),
      useMaterial3: true,
    );
    final target = this.target;
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: appThemeMode,
      builder: (context, mode, _) => MaterialApp(
        title: 'GLKVM',
        debugShowCheckedModeBanner: false,
        theme: light,
        darkTheme: dark,
        themeMode: mode,
        home: target == null
            ? const ConnectPage()
            : SessionPage(
                baseUri: target.baseUri,
                user: target.user,
                password: target.password,
              ),
      ),
    );
  }
}
