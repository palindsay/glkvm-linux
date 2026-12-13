// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glkvm/src/session/session_controller.dart';
import 'package:glkvm/src/session_page.dart';
import 'package:glkvm/src/recording_dialogs.dart';
import 'package:glkvm/src/settings.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

void main() {
  group('controller capabilities', () {
    late SessionController controller;

    setUp(() async {
      controller = SessionController(
        client: FakeClient(),
        events: FakeEvents(),
        janus: FakeJanus(),
        peer: FakePeer(),
      );
      controller.typingInterval = Duration.zero;
      await controller.connect('admin', 'secret');
      (controller.events as FakeEvents).sent.clear();
    });

    tearDown(() => controller.dispose());

    test('typing follows the selected target layout', () async {
      controller.setKeyboardLayout('fr');
      await controller.typeText('a1');
      final keys = [
        for (final event in (controller.events as FakeEvents).sent)
          if ((event['event'] as Map)['state'] == true)
            (event['event'] as Map)['key'] as String,
      ];
      expect(keys, ['KeyQ', 'ShiftLeft', 'Digit1']);
    });

    test('releaseAllKeys sends key-up for everything held', () {
      controller.sendKey('ControlLeft', state: true);
      controller.sendKey('KeyA', state: true);
      (controller.events as FakeEvents).sent.clear();
      controller.releaseAllKeys();
      final released = [
        for (final event in (controller.events as FakeEvents).sent)
          (event['event'] as Map)['key'] as String,
      ];
      expect(released, containsAll(['ControlLeft', 'KeyA']));
      expect(
        (controller.events as FakeEvents).sent.every(
          (e) => (e['event'] as Map)['state'] == false,
        ),
        isTrue,
      );
    });

    test('OCR returns text and reports it', () async {
      final text = await controller.ocrText(langs: 'deu');
      expect(text, 'BIOS Setup Utility');
      expect((controller.client as FakeClient).calls, contains('ocr:deu'));
    });

    test('downloadMsdImage writes the image to disk', () async {
      final dir = Directory.systemTemp.createTempSync('glkvm-dl-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = await controller.downloadMsdImage('debian.iso', dir.path);
      expect(File(path).readAsBytesSync(), [1, 2, 3]);
    });

    test('mountMsdUrl asks the device to fetch a remote image', () async {
      await controller.mountMsdUrl('https://example.org/x.iso');
      expect(
        (controller.client as FakeClient).calls,
        contains('msdWriteRemote:https://example.org/x.iso'),
      );
    });

    test('uploadMsdImage reports progress and stores bytes', () async {
      final dir = Directory.systemTemp.createTempSync('glkvm-up-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/tools.iso')..writeAsBytesSync([1, 2, 3]);
      final progress = <int>[];
      await controller.uploadMsdImage(
        file.path,
        onProgress: (sent, total) => progress.add(sent),
      );
      expect(progress.last, 3);
      expect((controller.client as FakeClient).uploaded['tools.iso'], [
        1,
        2,
        3,
      ]);
    });
  });

  group('professional dialogs', () {
    late Directory tempDir;

    Future<SessionController> pumpSession(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      tempDir = Directory.systemTemp.createTempSync('glkvm-pro-');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final controller = SessionController(
        client: FakeClient(),
        events: FakeEvents(),
        janus: FakeJanus(),
        peer: FakePeer(),
      );
      controller.typingInterval = Duration.zero;
      await controller.connect('admin', 'secret');
      await tester.pumpWidget(
        MaterialApp(
          home: SessionPage(
            baseUri: Uri.parse('https://device.local'),
            user: 'admin',
            password: 'secret',
            controller: controller,
            settingsDir: tempDir,
            clipboardWriter: (text) async {},
          ),
        ),
      );
      await tester.pump();
      return controller;
    }

    Future<void> openTools(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('tools-menu')));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
    }

    testWidgets('the layout picker persists the target layout', (tester) async {
      final controller = await pumpSession(tester);
      await openTools(tester);
      await tester.tap(find.text('Keyboard options'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byKey(const Key('layout-dropdown')));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('German QWERTZ').last);
      await tester.pump(const Duration(milliseconds: 400));
      expect(controller.keyboardLayout.id, 'de');
      expect(ConnectionSettings.load(dir: tempDir).keyboardLayout, 'de');
    });

    testWidgets('OCR shows recognized text and copies it', (tester) async {
      final controller = await pumpSession(tester);
      await openTools(tester);
      await tester.tap(find.text('Recognize text (OCR)'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byKey(const Key('ocr-run-button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('BIOS Setup Utility'), findsOneWidget);
      await tester.tap(find.byKey(const Key('ocr-copy-button')));
      await tester.pump();
      expect(find.text('Recognized text copied'), findsOneWidget);
      expect((controller.client as FakeClient).calls, contains('ocr:eng'));
    });

    testWidgets('device settings apply streamer parameters', (tester) async {
      final controller = await pumpSession(tester);
      await openTools(tester);
      await tester.tap(find.text('Device settings'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('RM1'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('device-fps')), '30');
      await tester.tap(find.byKey(const Key('device-apply-button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        (controller.client as FakeClient).calls,
        contains('streamer:{resolution: 1920x1080, desired_fps: 30}'),
      );
    });

    testWidgets('virtual media can attach a URL and download an image', (
      tester,
    ) async {
      final controller = await pumpSession(tester);
      await tester.tap(find.byKey(const Key('msd-button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.enterText(
        find.byKey(const Key('msd-remote-url')),
        'https://example.org/x.iso',
      );
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const Key('msd-remote-button')));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pump();
      expect(
        (controller.client as FakeClient).calls,
        contains('msdWriteRemote:https://example.org/x.iso'),
      );
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const Key('msd-download-debian.iso')));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pump();
      final downloads = Directory(
        '${Platform.environment['HOME']}/glkvm-downloads',
      );
      expect(File('${downloads.path}/debian.iso').existsSync(), isTrue);
    });

    testWidgets('macros can be edited, exported and imported', (tester) async {
      final controller = await pumpSession(tester);
      controller.sendCombo(const []);
      await openTools(tester);
      await tester.tap(find.text('Macros'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.enterText(
        find.byKey(const Key('new-macro-name')),
        'Boot menu',
      );
      await tester.enterText(
        find.byKey(const Key('new-macro-combo')),
        'ctrl+alt+f2',
      );
      await tester.tap(find.byKey(const Key('add-macro-button')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('macro-edit-Boot menu')));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.enterText(
        find.byKey(const Key('edit-macro-name')),
        'Boot menu 2',
      );
      await tester.tap(find.byKey(const Key('save-macro-edit')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Boot menu 2'), findsWidgets);
      await tester.tap(find.byKey(const Key('export-macros-button')));
      await tester.pump();
      final file = File('${Platform.environment['HOME']}/glkvm-macros.json');
      expect(file.existsSync(), isTrue);
      await tester.tap(find.byKey(const Key('import-macros-button')));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.enterText(
        find.byKey(const Key('macro-import-path')),
        file.path,
      );
      await tester.tap(find.byKey(const Key('macro-import-confirm')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(ConnectionSettings.load(dir: tempDir).macros, isNotEmpty);
    });

    testWidgets('the HUD and scaling controls change the view', (tester) async {
      await pumpSession(tester);
      await openTools(tester);
      await tester.tap(find.text('Show stream HUD'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const Key('stream-hud')), findsOneWidget);
      await openTools(tester);
      await tester.tap(find.text('Scaling: fit'));
      await tester.pump(const Duration(milliseconds: 400));
      await openTools(tester);
      expect(find.text('Scaling: fill'), findsOneWidget);
    });

    testWidgets('Ctrl+Alt+Shift+R releases keys globally', (tester) async {
      final controller = await pumpSession(tester);
      controller.sendKey('ControlLeft', state: true);
      (controller.events as FakeEvents).sent.clear();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyR);
      await tester.pump();
      final sent = (controller.events as FakeEvents).sent;
      expect(sent, isNotEmpty);
      expect(
        sent.map((e) => (e['event'] as Map)['key']),
        contains('ControlLeft'),
      );
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyR);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    });

    testWidgets('recordings can be played back', (tester) async {
      final root = Directory.systemTemp.createTempSync('glkvm-rec-');
      addTearDown(() => root.deleteSync(recursive: true));
      final dir = Directory('${root.path}/20260101-120000')..createSync();
      const png = [
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
        0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
        0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
        0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
        0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
        0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
        0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
        0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
        0x42, 0x60, 0x82,
      ];
      for (final name in ['frame-0001.jpg', 'frame-0002.jpg']) {
        File('${dir.path}/$name').writeAsBytesSync(png);
      }
      await tester.pumpWidget(
        MaterialApp(home: RecordingPlaybackDialog(root: root)),
      );
      await tester.pump();
      expect(find.text('1 / 2'), findsOneWidget);
      await tester.tap(find.byKey(const Key('recording-play')));
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('2 / 2'), findsOneWidget);
    });

    testWidgets('panic releases held keys', (tester) async {
      final controller = await pumpSession(tester);
      controller.sendKey('ShiftLeft', state: true);
      (controller.events as FakeEvents).sent.clear();
      await openTools(tester);
      await tester.tap(find.text('Release all keys'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        (controller.events as FakeEvents).sent,
        isNotEmpty,
        reason: 'key-up events are sent',
      );
    });
  });
}
