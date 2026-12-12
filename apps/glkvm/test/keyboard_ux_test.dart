// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:glkvm/src/session/session_controller.dart';
import 'package:glkvm/src/session_page.dart';
import 'package:glkvm/src/settings.dart';
import 'package:kvm_core/kvm_core.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

void main() {
  group('controller keyboard actions', () {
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

    test('sendCombo presses modifiers before the chord key', () {
      controller.sendCombo(parseCombo('ctrl+alt+del'));
      final keys = [
        for (final event in (controller.events as FakeEvents).sent)
          (event['event'] as Map)['key'] as String,
      ];
      expect(keys, [
        'ControlLeft',
        'AltLeft',
        'Delete',
        'Delete',
        'AltLeft',
        'ControlLeft',
      ]);
    });

    test('typeText sends a press/release pair per character', () async {
      await controller.typeText('aB');
      final sent = (controller.events as FakeEvents).sent;
      expect(sent, hasLength(6));
      expect((sent.first['event'] as Map)['key'], 'KeyA');
      expect((sent.first['event'] as Map)['state'], isTrue);
      expect((sent[2]['event'] as Map)['key'], 'ShiftLeft');
      expect((sent[3]['event'] as Map)['key'], 'KeyB');
    });
  });

  group('professional session controls', () {
    late Directory tempDir;

    Future<SessionController> pumpSession(
      WidgetTester tester, {
      Future<String?> Function()? clipboardReader,
    }) async {
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      tempDir = Directory.systemTemp.createTempSync('glkvm-ux-');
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
            clipboardReader: clipboardReader,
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

    testWidgets('the toolbar collapses and expands again', (tester) async {
      await pumpSession(tester);
      await tester.tap(find.byKey(const Key('collapse-toolbar-button')));
      await tester.pump();
      expect(find.byKey(const Key('expand-toolbar-button')), findsOneWidget);
      expect(find.byKey(const Key('msd-button')), findsNothing);
      await tester.tap(find.byKey(const Key('expand-toolbar-button')));
      await tester.pump();
      expect(find.byKey(const Key('msd-button')), findsOneWidget);
    });

    testWidgets('power off asks for confirmation', (tester) async {
      final controller = await pumpSession(tester);
      final client = controller.client as FakeClient;
      await tester.tap(find.byKey(const Key('power-off-button')));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Power off the target?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('power-cancel')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(client.calls.where((c) => c.startsWith('atxPower')), isEmpty);

      await tester.tap(find.byKey(const Key('power-off-button')));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byKey(const Key('power-confirm')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(client.calls, contains('atxPower:off'));
    });

    testWidgets('the shortcuts panel sends a chord', (tester) async {
      final controller = await pumpSession(tester);
      await openTools(tester);
      await tester.tap(find.text('Send keys'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Send keys'), findsWidgets);
      await tester.tap(find.byKey(const Key('shortcut-ctrl+alt+del')));
      await tester.pump();
      final keys = [
        for (final event in (controller.events as FakeEvents).sent)
          (event['event'] as Map)['key'] as String,
      ];
      expect(keys, [
        'ControlLeft',
        'AltLeft',
        'Delete',
        'Delete',
        'AltLeft',
        'ControlLeft',
      ]);
    });

    testWidgets('a custom chord is validated before sending', (tester) async {
      final controller = await pumpSession(tester);
      await openTools(tester);
      await tester.tap(find.text('Send keys'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.enterText(
        find.byKey(const Key('custom-combo-field')),
        'ctrl+banana',
      );
      await tester.tap(find.byKey(const Key('send-custom-button')));
      await tester.pump();
      expect(find.textContaining('unknown key'), findsOneWidget);
      expect((controller.events as FakeEvents).sent, isEmpty);

      await tester.enterText(
        find.byKey(const Key('custom-combo-field')),
        'ctrl+alt+f2',
      );
      await tester.tap(find.byKey(const Key('send-custom-button')));
      await tester.pump();
      final keys = [
        for (final event in (controller.events as FakeEvents).sent)
          (event['event'] as Map)['key'] as String,
      ];
      expect(keys.take(3), ['ControlLeft', 'AltLeft', 'F2']);
    });

    testWidgets('pasted text is typed on the target', (tester) async {
      final controller = await pumpSession(
        tester,
        clipboardReader: () async => 'hello',
      );
      await openTools(tester);
      await tester.tap(find.text('Type text'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.enterText(find.byKey(const Key('paste-text-field')), 'abc');
      await tester.tap(find.byKey(const Key('paste-send-button')));
      await tester.pump();
      final keys = [
        for (final event in (controller.events as FakeEvents).sent)
          (event['event'] as Map)['key'] as String,
      ];
      expect(keys, ['KeyA', 'KeyA', 'KeyB', 'KeyB', 'KeyC', 'KeyC']);
    });

    testWidgets('macros are added, sent and deleted, and persisted', (
      tester,
    ) async {
      final controller = await pumpSession(tester);
      await openTools(tester);
      await tester.tap(find.text('Macros'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('No macros saved yet'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('new-macro-name')), 'BIOS');
      await tester.enterText(
        find.byKey(const Key('new-macro-combo')),
        'ctrl+alt+f2',
      );
      await tester.tap(find.byKey(const Key('add-macro-button')));
      await tester.pump();
      expect(find.text('BIOS'), findsOneWidget);
      expect(find.text('ctrl+alt+f2'), findsOneWidget);

      await tester.tap(find.byKey(const Key('macro-send-BIOS')));
      await tester.pump();
      final keys = [
        for (final event in (controller.events as FakeEvents).sent)
          (event['event'] as Map)['key'] as String,
      ];
      expect(keys.take(3), ['ControlLeft', 'AltLeft', 'F2']);

      final saved = ConnectionSettings.load(dir: tempDir);
      expect(saved.macros.single.name, 'BIOS');

      await tester.tap(find.byKey(const Key('macro-delete-BIOS')));
      await tester.pump();
      expect(find.text('No macros saved yet'), findsOneWidget);
      expect(ConnectionSettings.load(dir: tempDir).macros, isEmpty);
    });

    testWidgets('invalid macros are rejected', (tester) async {
      await pumpSession(tester);
      await openTools(tester);
      await tester.tap(find.text('Macros'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.enterText(find.byKey(const Key('new-macro-name')), 'Bad');
      await tester.enterText(find.byKey(const Key('new-macro-combo')), 'nope');
      await tester.tap(find.byKey(const Key('add-macro-button')));
      await tester.pump();
      expect(find.textContaining('unknown key'), findsOneWidget);
      expect(find.text('No macros saved yet'), findsOneWidget);
    });

    testWidgets('the microphone button toggles publishing', (tester) async {
      final controller = await pumpSession(tester);
      await tester.tap(find.byKey(const Key('mic-button')));
      await tester.pump();
      expect(controller.microphoneEnabled, isTrue);
      expect((controller.peer as FakePeer).microphoneEnabled, isTrue);
      await tester.tap(find.byKey(const Key('mic-button')));
      await tester.pump();
      expect(controller.microphoneEnabled, isFalse);
    });

    testWidgets('keyboard options change behaviour and persist', (
      tester,
    ) async {
      final controller = await pumpSession(tester);
      await openTools(tester);
      await tester.tap(find.text('Keyboard options'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byKey(const Key('bad-link-switch')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('swap-ctrl-cmd-switch')));
      await tester.pump();
      expect(controller.releaseKeysImmediately, isTrue);
      expect(controller.swapCtrlCmd, isTrue);
      final saved = ConnectionSettings.load(dir: tempDir);
      expect(saved.releaseKeysImmediately, isTrue);
      expect(saved.swapCtrlCmd, isTrue);
    });

    testWidgets('a local image can be uploaded to virtual media', (
      tester,
    ) async {
      final controller = await pumpSession(tester);
      final file = File('${tempDir.path}/tools.iso')..writeAsBytesSync([5, 6]);
      await tester.tap(find.byKey(const Key('msd-button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.enterText(
        find.byKey(const Key('msd-upload-path')),
        file.path,
      );
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const Key('msd-upload-button')));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pump();
      expect((controller.client as FakeClient).uploaded['tools.iso'], [5, 6]);
    });

    testWidgets('pasted text can be loaded from the clipboard', (tester) async {
      final controller = await pumpSession(
        tester,
        clipboardReader: () async => 'hello',
      );
      await openTools(tester);
      await tester.tap(find.text('Type text'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byKey(const Key('paste-from-clipboard')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final field = tester.widget<TextField>(
        find.byKey(const Key('paste-text-field')),
      );
      expect(field.controller?.text, 'hello');
      await tester.tap(find.byKey(const Key('paste-send-button')));
      await tester.pump();
      expect((controller.events as FakeEvents).sent, isNotEmpty);
    });

    testWidgets('frame recording captures snapshots', (tester) async {
      final controller = await pumpSession(tester);
      await openTools(tester);
      await tester.tap(find.text('Record frames'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(seconds: 6));
      expect(
        (controller.client as FakeClient).calls
            .where((c) => c == 'snapshot')
            .length,
        greaterThan(0),
      );
      await openTools(tester);
      await tester.tap(find.text('Stop frame recording'));
      await tester.pump(const Duration(milliseconds: 400));
    });

    testWidgets('session info reports the device and transport', (
      tester,
    ) async {
      await pumpSession(tester);
      await openTools(tester);
      await tester.tap(find.text('Session info'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Session info'), findsWidgets);
      expect(find.textContaining('device.local'), findsWidgets);
      expect(find.text('kvmd websocket'), findsWidgets);
    });

    testWidgets('the mouse jiggler can be started and stopped', (tester) async {
      final controller = await pumpSession(tester);
      await openTools(tester);
      await tester.tap(find.text('Start mouse jiggler'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(seconds: 31));
      final sent = (controller.events as FakeEvents).sent;
      expect(
        sent.where((e) => e['event_type'] == 'mouse_relative'),
        isNotEmpty,
      );
      await openTools(tester);
      await tester.tap(find.text('Stop mouse jiggler'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
    });
  });

  group('session gap fixes', () {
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

    test('swapCtrlCmd maps Control to Meta', () {
      controller.swapCtrlCmd = true;
      controller.sendKey('ControlLeft', state: true);
      controller.sendKey('MetaLeft', state: true);
      final keys = [
        for (final event in (controller.events as FakeEvents).sent)
          (event['event'] as Map)['key'] as String,
      ];
      expect(keys, ['MetaLeft', 'ControlLeft']);
    });

    test('bad-link mode sends a press-release pair per key', () {
      controller.releaseKeysImmediately = true;
      controller.sendKey('KeyA', state: true);
      final states = [
        for (final event in (controller.events as FakeEvents).sent)
          (event['event'] as Map)['state'],
      ];
      expect(states, [true, false]);
    });

    test('the microphone is published through the peer', () async {
      await controller.setMicrophoneEnabled(true);
      expect((controller.peer as FakePeer).microphoneEnabled, isTrue);
      expect(controller.microphoneEnabled, isTrue);
    });

    test('uploadMsdImage reads the file and sends its bytes', () async {
      final dir = Directory.systemTemp.createTempSync('glkvm-upload-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/tools.iso')..writeAsBytesSync([9, 8, 7]);
      await controller.uploadMsdImage(file.path);
      final client = controller.client as FakeClient;
      expect(client.uploaded['tools.iso'], [9, 8, 7]);
    });

    test('a dropped stream reconnects with backoff', () async {
      controller.reconnectBaseDelay = const Duration(milliseconds: 10);
      final client = controller.client as FakeClient;
      final loginsBefore = client.calls
          .where((c) => c.startsWith('login'))
          .length;
      final janus = controller.janus as FakeJanus;
      janus.controller.addError(const SocketException('link lost'));
      await Future<void>.delayed(const Duration(milliseconds: 40));
      final loginsAfter = client.calls
          .where((c) => c.startsWith('login'))
          .length;
      expect(loginsAfter, greaterThan(loginsBefore));
      expect(controller.reconnectAttempt, 1);
    });

    test('reconnect gives up after the attempt budget', () async {
      controller.autoReconnect = false;
      controller.maxReconnectAttempts = 1;
      controller.reconnectBaseDelay = const Duration(milliseconds: 10);
      controller.autoReconnect = true;
      final janus = controller.janus as FakeJanus;
      janus.controller.addError(const SocketException('one'));
      await Future<void>.delayed(const Duration(milliseconds: 30));
      janus.controller.addError(const SocketException('two'));
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(controller.reconnectAttempt, lessThanOrEqualTo(1));
    });
  });
}
