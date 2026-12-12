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

    Future<SessionController> pumpSession(WidgetTester tester) async {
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
      final controller = await pumpSession(tester);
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
}
