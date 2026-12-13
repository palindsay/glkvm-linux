// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:glkvm/main.dart';
import 'package:glkvm/src/connect_page.dart';
import 'package:glkvm/src/session_page.dart';
import 'package:glkvm/src/session/session_controller.dart';
import 'package:glkvm/src/settings.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

void main() {
  group('ConnectionSettings', () {
    late Directory dir;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('glkvm-settings');
    });

    tearDown(() => dir.delete(recursive: true));

    test('defaults when nothing is stored', () {
      final settings = ConnectionSettings.load(dir: dir);
      expect(settings.host, '');
      expect(settings.user, 'admin');
    });

    test('round-trips host and user, never the password', () {
      const ConnectionSettings(
        host: '192.168.8.50',
        user: 'root',
      ).save(dir: dir);
      final loaded = ConnectionSettings.load(dir: dir);
      expect(loaded.host, '192.168.8.50');
      expect(loaded.user, 'root');

      final raw = File('${dir.path}/settings.json').readAsStringSync();
      final json = jsonDecode(raw) as Map<String, dynamic>;
      expect(json.keys.toSet(), {
        'host',
        'user',
        'macros',
        'releaseKeysImmediately',
        'swapCtrlCmd',
        'recentHosts',
        'keyboardLayout',
        'showHud',
        'themeMode',
      });
    });

    test('round-trips the appearance preference and rejects unknown modes', () {
      const ConnectionSettings(themeMode: 'light').save(dir: dir);
      expect(ConnectionSettings.load(dir: dir).themeMode, 'light');
      expect(ConnectionSettings.load(dir: dir).theme, ThemeMode.light);

      const ConnectionSettings(themeMode: 'solar-flare').save(dir: dir);
      expect(ConnectionSettings.load(dir: dir).themeMode, 'dark');
    });

    test('corrupt files fall back to defaults', () {
      File('${dir.path}/settings.json').writeAsStringSync('{not json');
      expect(ConnectionSettings.load(dir: dir).user, 'admin');
    });

    test('creates the directory on save', () {
      final nested = Directory('${dir.path}/a/b');
      const ConnectionSettings(host: 'h').save(dir: nested);
      expect(File('${nested.path}/settings.json').existsSync(), isTrue);
    });
  });

  group('GlkvmApp', () {
    setUp(() => configurePeerFactory(FakePeer.new));

    testWidgets('shows the connect page without a target', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const MaterialApp(home: GlkvmApp()));
      await tester.pump();
      expect(find.byType(ConnectPage), findsOneWidget);
    });

    testWidgets('opens a session directly with a target', (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: GlkvmApp(
            target: ConnectTarget.parse('admin:secret@127.0.0.1:8090'),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byType(SessionPage), findsOneWidget);
    });
  });

  group('ConnectTarget', () {
    test('parses host, port and credentials', () {
      final target = ConnectTarget.parse('admin:se:cret@10.0.0.5:8443');
      expect(target, isNotNull);
      expect(target!.user, 'admin');
      expect(target.password, 'se:cret');
      expect(target.baseUri.toString(), 'http://10.0.0.5:8443');
    });

    test('keeps an explicit scheme', () {
      final target = ConnectTarget.parse('u:p@https://glkvm.local');
      expect(target!.baseUri.scheme, 'https');
    });

    test('rejects malformed values', () {
      expect(ConnectTarget.parse(null), isNull);
      expect(ConnectTarget.parse(''), isNull);
      expect(ConnectTarget.parse('no-at-sign'), isNull);
      expect(ConnectTarget.parse('u:p@'), isNull);
      expect(ConnectTarget.parse('user@host'), isNull);
    });
  });

  test('keyboard preferences and recent hosts round-trip', () {
    final dir = Directory.systemTemp.createTempSync('glkvm-prefs-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final settings = const ConnectionSettings()
        .copyWith(releaseKeysImmediately: true, swapCtrlCmd: true)
        .withRecentHost('a.local')
        .withRecentHost('b.local')
        .withRecentHost('a.local');
    settings.save(dir: dir);
    final loaded = ConnectionSettings.load(dir: dir);
    expect(loaded.releaseKeysImmediately, isTrue);
    expect(loaded.swapCtrlCmd, isTrue);
    expect(loaded.recentHosts, ['a.local', 'b.local']);
  });

  test('recent hosts are capped at five', () {
    var settings = const ConnectionSettings();
    for (var i = 0; i < 8; i++) {
      settings = settings.withRecentHost('host$i');
    }
    expect(settings.recentHosts, hasLength(5));
    expect(settings.recentHosts.first, 'host7');
  });
}
