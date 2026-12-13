// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:glkvm/src/cloud_page.dart';
import 'package:glkvm/src/connect_page.dart';
import 'package:glkvm/src/discovery_page.dart';
import 'package:glkvm/src/session/session_controller.dart';
import 'package:glkvm/src/settings.dart';
import 'package:glkvm/src/session_page.dart';
import 'package:kvm_core/kvm_core.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

/// Visual regression coverage for every screen the user sees.
///
/// Goldens are rendered with the test font (Ahem), so they are deterministic
/// across machines; text metrics are stable and icons render as glyph boxes.
/// Regenerate after an intentional UI change with:
///
///   flutter test test/golden_test.dart --update-goldens
void main() {
  Future<void> setSurface(WidgetTester tester, {double width = 1280}) async {
    tester.view.physicalSize = Size(width, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  testWidgets('connect page', (tester) async {
    await setSurface(tester);
    await tester.pumpWidget(
      const MaterialApp(
        home: ConnectPage(initialHost: '', initialUser: ''),
      ),
    );
    await tester.pump();
    await expectLater(
      find.byType(ConnectPage),
      matchesGoldenFile('goldens/connect_page.png'),
    );
  });

  testWidgets('connect page with validation error', (tester) async {
    await setSurface(tester);
    await tester.pumpWidget(
      const MaterialApp(
        home: ConnectPage(initialHost: '', initialUser: ''),
      ),
    );
    await tester.tap(find.byKey(const Key('connect-button')));
    await tester.pump();
    await expectLater(
      find.byType(ConnectPage),
      matchesGoldenFile('goldens/connect_page_error.png'),
    );
  });

  testWidgets('discovery page with devices', (tester) async {
    await setSurface(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: DiscoveryPage(
          runner:
              ({
                void Function(DiscoveredDevice device)? onFound,
                void Function(int scanned, int total)? onProgress,
              }) async {
                onProgress?.call(254, 254);
                onFound?.call(
                  const DiscoveredDevice(
                    host: '192.168.8.50',
                    port: 443,
                    secure: true,
                    model: 'RM1',
                    firmware: '1.10.3',
                    hostname: 'glkvm',
                    rtt: Duration(milliseconds: 12),
                    source: 'scan',
                  ),
                );
                onFound?.call(
                  const DiscoveredDevice(
                    host: '192.168.8.51',
                    port: 443,
                    secure: true,
                    model: 'RM10',
                    firmware: '1.10.4',
                    source: 'mdns',
                  ),
                );
                return const DiscoveryResult(devices: [], scannedHosts: 254);
              },
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await expectLater(
      find.byType(DiscoveryPage),
      matchesGoldenFile('goldens/discovery_page.png'),
    );
  });

  testWidgets('discovery page empty', (tester) async {
    await setSurface(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: DiscoveryPage(
          runner: ({
            void Function(DiscoveredDevice device)? onFound,
            void Function(int scanned, int total)? onProgress,
          }) async => const DiscoveryResult(devices: [], scannedHosts: 254),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await expectLater(
      find.byType(DiscoveryPage),
      matchesGoldenFile('goldens/discovery_page_empty.png'),
    );
  });

  testWidgets('session page toolbar and status', (tester) async {
    await setSurface(tester, width: 1600);
    final controller = SessionController(
      client: FakeClient(),
      events: FakeEvents(),
      janus: FakeJanus(),
      peer: FakePeer(),
    );
    await controller.connect('admin', 'secret');
    await tester.pumpWidget(
      MaterialApp(
        home: SessionPage(
          baseUri: Uri.parse('https://device.local'),
          user: 'admin',
          password: 'secret',
          controller: controller,
        ),
      ),
    );
    await tester.pump();
    await expectLater(
      find.byType(SessionPage),
      matchesGoldenFile('goldens/session_page.png'),
    );
  });

  testWidgets('virtual media dialog', (tester) async {
    await setSurface(tester, width: 1600);
    final controller = SessionController(
      client: FakeClient(),
      events: FakeEvents(),
      janus: FakeJanus(),
      peer: FakePeer(),
    );
    await controller.connect('admin', 'secret');
    await tester.pumpWidget(
      MaterialApp(
        home: SessionPage(
          baseUri: Uri.parse('https://device.local'),
          user: 'admin',
          password: 'secret',
          controller: controller,
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('msd-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await expectLater(
      find.byType(AlertDialog),
      matchesGoldenFile('goldens/msd_dialog.png'),
    );
  });

  testWidgets('cloud two-factor dialog', (tester) async {
    await setSurface(tester);
    final client = FakeCloudClient(requiresTwoFactor: true);
    await tester.pumpWidget(
      MaterialApp(
        home: CloudPage(client: client, initialEmail: 'phil@example.com'),
      ),
    );
    await tester.enterText(
      find.byKey(const Key('cloud-password-field')),
      'hunter2',
    );
    await tester.tap(find.byKey(const Key('cloud-login-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(find.byKey(const Key('cloud-2fa-field')), '123456');
    await tester.pump();
    await expectLater(
      find.byType(AlertDialog),
      matchesGoldenFile('goldens/cloud_2fa_dialog.png'),
    );
  });

  testWidgets('cloud device list', (tester) async {
    await setSurface(tester);
    final client = FakeCloudClient(
      devicesToReturn: [
        CloudDevice.fromJson(const {
          'mac': 'AA:BB:CC:DD:EE:FF',
          'ddns': 'abcd1234',
          'name': 'Office PC',
          'model': 'RM1',
          'version': '1.10.3',
          'online': true,
        }),
        CloudDevice.fromJson(const {
          'mac': 'AA:BB:CC:DD:EE:01',
          'ddns': 'efgh5678',
          'name': 'Lab box',
          'model': 'RM10',
          'online': false,
        }),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: CloudPage(client: client, initialEmail: 'phil@example.com'),
      ),
    );
    await tester.enterText(
      find.byKey(const Key('cloud-password-field')),
      'hunter2',
    );
    await tester.tap(find.byKey(const Key('cloud-login-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await expectLater(
      find.byType(CloudPage),
      matchesGoldenFile('goldens/cloud_devices.png'),
    );
  });

  Future<SessionPage> sessionPage() async {
    final controller = SessionController(
      client: FakeClient(),
      events: FakeEvents(),
      janus: FakeJanus(),
      peer: FakePeer(),
    );
    await controller.connect('admin', 'secret');
    return SessionPage(
      baseUri: Uri.parse('https://device.local'),
      user: 'admin',
      password: 'secret',
      controller: controller,
    );
  }

  Future<void> openTools(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('tools-menu')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('session page with collapsed toolbar', (tester) async {
    await setSurface(tester, width: 1600);
    await tester.pumpWidget(MaterialApp(home: await sessionPage()));
    await tester.pump();
    await tester.tap(find.byKey(const Key('collapse-toolbar-button')));
    await tester.pump();
    await expectLater(
      find.byType(SessionPage),
      matchesGoldenFile('goldens/session_page_collapsed.png'),
    );
  });

  testWidgets('send keys dialog', (tester) async {
    await setSurface(tester, width: 1600);
    await tester.pumpWidget(MaterialApp(home: await sessionPage()));
    await tester.pump();
    await openTools(tester);
    await tester.tap(find.text('Send keys'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    await expectLater(
      find.byType(AlertDialog),
      matchesGoldenFile('goldens/send_keys_dialog.png'),
    );
  });

  testWidgets('macros dialog', (tester) async {
    await setSurface(tester, width: 1600);
    await tester.pumpWidget(MaterialApp(home: await sessionPage()));
    await tester.pump();
    await openTools(tester);
    await tester.tap(find.text('Macros'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(find.byKey(const Key('new-macro-name')), 'BIOS');
    await tester.enterText(
      find.byKey(const Key('new-macro-combo')),
      'ctrl+alt+f2',
    );
    await tester.tap(find.byKey(const Key('add-macro-button')));
    await tester.pump();
    await expectLater(
      find.byType(AlertDialog),
      matchesGoldenFile('goldens/macros_dialog.png'),
    );
  });

  testWidgets('type text dialog', (tester) async {
    await setSurface(tester, width: 1600);
    await tester.pumpWidget(MaterialApp(home: await sessionPage()));
    await tester.pump();
    await openTools(tester);
    await tester.tap(find.text('Type text'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    await expectLater(
      find.byType(AlertDialog),
      matchesGoldenFile('goldens/type_text_dialog.png'),
    );
  });

  testWidgets('session info dialog', (tester) async {
    await setSurface(tester, width: 1600);
    await tester.pumpWidget(MaterialApp(home: await sessionPage()));
    await tester.pump();
    await openTools(tester);
    await tester.tap(find.text('Session info'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    await expectLater(
      find.byType(AlertDialog),
      matchesGoldenFile('goldens/session_info_dialog.png'),
    );
  });

  testWidgets('power confirmation dialog', (tester) async {
    await setSurface(tester, width: 1600);
    await tester.pumpWidget(MaterialApp(home: await sessionPage()));
    await tester.pump();
    await tester.tap(find.byKey(const Key('power-off-button')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    await expectLater(
      find.byType(AlertDialog),
      matchesGoldenFile('goldens/power_confirm_dialog.png'),
    );
  });

  testWidgets('connect page with recent hosts', (tester) async {
    await setSurface(tester);
    final dir = Directory.systemTemp.createTempSync('glkvm-golden-');
    addTearDown(() => dir.deleteSync(recursive: true));
    const ConnectionSettings(recentHosts: ['192.168.8.50', 'glkvm.lan'])
        .save(dir: dir);
    await tester.pumpWidget(MaterialApp(home: ConnectPage(settingsDir: dir)));
    await tester.pump();
    await expectLater(
      find.byType(ConnectPage),
      matchesGoldenFile('goldens/connect_page_recent.png'),
    );
  });

  testWidgets('keyboard options dialog', (tester) async {
    await setSurface(tester, width: 1600);
    await tester.pumpWidget(MaterialApp(home: await sessionPage()));
    await tester.pump();
    await openTools(tester);
    await tester.tap(find.text('Keyboard options'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    await expectLater(
      find.byType(AlertDialog),
      matchesGoldenFile('goldens/keyboard_options_dialog.png'),
    );
  });

  testWidgets('OCR dialog', (tester) async {
    await setSurface(tester, width: 1600);
    await tester.pumpWidget(MaterialApp(home: await sessionPage()));
    await tester.pump();
    await openTools(tester);
    await tester.tap(find.text('Recognize text (OCR)'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    await expectLater(
      find.byType(AlertDialog),
      matchesGoldenFile('goldens/ocr_dialog.png'),
    );
  });

  testWidgets('device settings dialog', (tester) async {
    await setSurface(tester, width: 1600);
    await tester.pumpWidget(MaterialApp(home: await sessionPage()));
    await tester.pump();
    await openTools(tester);
    await tester.tap(find.text('Device settings'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    await expectLater(
      find.byType(AlertDialog),
      matchesGoldenFile('goldens/device_settings_dialog.png'),
    );
  });
}
