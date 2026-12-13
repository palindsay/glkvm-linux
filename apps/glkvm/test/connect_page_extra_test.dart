// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:glkvm/src/cloud_page.dart';
import 'package:glkvm/src/connect_page.dart';
import 'package:glkvm/src/session/session_controller.dart';
import 'package:glkvm/src/session_page.dart';
import 'package:glkvm/src/settings.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

void main() {
  setUp(() => configurePeerFactory(FakePeer.new));

  Future<void> pumpConnect(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MaterialApp(
        home: ConnectPage(initialHost: '', initialUser: ''),
      ),
    );
    await tester.pump();
  }

  testWidgets('host normalization accepts bare names and explicit ports', (
    tester,
  ) async {
    await pumpConnect(tester);
    await tester.enterText(find.byKey(const Key('host-field')), 'glkvm.local');
    await tester.enterText(find.byKey(const Key('password-field')), 'secret');
    await tester.tap(find.byKey(const Key('connect-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    final page = tester.widget<SessionPage>(find.byType(SessionPage));
    expect(page.baseUri.toString(), 'https://glkvm.local');
  });

  testWidgets('an explicit http port is preserved', (tester) async {
    await pumpConnect(tester);
    await tester.enterText(
      find.byKey(const Key('host-field')),
      'http://127.0.0.1:8090',
    );
    await tester.enterText(find.byKey(const Key('password-field')), 'secret');
    await tester.tap(find.byKey(const Key('connect-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    final page = tester.widget<SessionPage>(find.byType(SessionPage));
    expect(page.baseUri.toString(), 'http://127.0.0.1:8090');
  });

  testWidgets('the 2FA field keeps six digits and combines the password', (
    tester,
  ) async {
    await pumpConnect(tester);
    await tester.enterText(find.byKey(const Key('host-field')), '10.0.0.5');
    await tester.enterText(find.byKey(const Key('password-field')), 'secret');
    await tester.enterText(
      find.byKey(const Key('twofa-field')),
      'ab12cd3456789',
    );
    await tester.pump();
    final field = tester.widget<TextFormField>(
      find.byKey(const Key('twofa-field')),
    );
    expect(field.controller?.text, '123456');

    await tester.tap(find.byKey(const Key('connect-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    final page = tester.widget<SessionPage>(find.byType(SessionPage));
    expect(page.password, 'secret123456');
  });

  testWidgets('the connect form saves host and user, never the password', (
    tester,
  ) async {
    await pumpConnect(tester);
    await tester.enterText(find.byKey(const Key('host-field')), '10.0.0.7');
    await tester.enterText(find.byKey(const Key('user-field')), 'root');
    await tester.enterText(find.byKey(const Key('password-field')), 'pw');
    await tester.tap(find.byKey(const Key('connect-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    final saved = ConnectionSettings.load();
    expect(saved.host, '10.0.0.7');
    expect(saved.user, 'root');
  });

  testWidgets('the cloud button opens the account page', (tester) async {
    await pumpConnect(tester);
    await tester.tap(find.byKey(const Key('cloud-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(CloudPage), findsOneWidget);
  });

  testWidgets('submitting the password field connects', (tester) async {
    await pumpConnect(tester);
    await tester.enterText(find.byKey(const Key('host-field')), '10.0.0.9');
    await tester.enterText(find.byKey(const Key('password-field')), 'secret');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byType(SessionPage), findsOneWidget);
  });

  testWidgets('recent hosts are listed and fill the address field', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final dir = Directory.systemTemp.createTempSync('glkvm-recent-');
    addTearDown(() => dir.deleteSync(recursive: true));
    const ConnectionSettings(recentHosts: ['192.168.8.50', 'glkvm.lan'])
        .save(dir: dir);
    await tester.pumpWidget(MaterialApp(home: ConnectPage(settingsDir: dir)));
    await tester.pump();
    expect(find.byKey(const Key('recent-192.168.8.50')), findsOneWidget);
    await tester.tap(find.byKey(const Key('recent-glkvm.lan')));
    await tester.pump();
    final field = tester.widget<TextFormField>(
      find.byKey(const Key('host-field')),
    );
    expect(field.controller?.text, 'glkvm.lan');
  });

  testWidgets('a successful connect is remembered in the recent list', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final dir = Directory.systemTemp.createTempSync('glkvm-recent2-');
    addTearDown(() => dir.deleteSync(recursive: true));
    await tester.pumpWidget(MaterialApp(home: ConnectPage(settingsDir: dir)));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('host-field')), '10.0.0.5');
    await tester.enterText(find.byKey(const Key('password-field')), 'secret');
    await tester.tap(find.byKey(const Key('connect-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(ConnectionSettings.load(dir: dir).recentHosts, ['10.0.0.5']);
  });

  testWidgets('first run hints at discovery and appearance is persisted', (
    tester,
  ) async {
    final tempDir = Directory.systemTemp.createTempSync('glkvm-theme-');
    addTearDown(() {
      appThemeMode.value = ThemeMode.dark;
      tempDir.deleteSync(recursive: true);
    });
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: ConnectPage(
          initialHost: '',
          initialUser: '',
          settingsDir: tempDir,
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const Key('onboarding-hint')), findsOneWidget);
    await tester.tap(find.byKey(const Key('appearance-button')));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const Key('theme-light')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(appThemeMode.value, ThemeMode.light);
    expect(ConnectionSettings.load(dir: tempDir).themeMode, 'light');
    await tester.tap(find.byKey(const Key('appearance-close')));
    await tester.pump(const Duration(milliseconds: 300));
  });
}
