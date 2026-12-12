// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glkvm/src/input_surface.dart';
import 'package:glkvm/src/session/session_controller.dart';
import 'package:glkvm/src/session_page.dart';

import 'fakes.dart';

void main() {
  testWidgets('session page renders toolbar and status without overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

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

    expect(find.byTooltip('Power on'), findsOneWidget);
    expect(find.byTooltip('Power off'), findsOneWidget);
    expect(find.byTooltip('Reset'), findsOneWidget);
    expect(find.byTooltip('Immersive'), findsOneWidget);
    expect(find.textContaining('streaming'), findsOneWidget);

    // The toolbar must stay on screen at a narrower width too.
    tester.view.physicalSize = const Size(900, 700);
    await tester.pump();
    expect(find.byTooltip('Reset'), findsOneWidget);

    // Immersive mode must keep an exit affordance.
    await tester.tap(find.byTooltip('Immersive'));
    await tester.pump();
    expect(find.byTooltip('Power on'), findsNothing);
    expect(find.byKey(const Key('exit-immersive-button')), findsOneWidget);
    await tester.tap(find.byKey(const Key('exit-immersive-button')));
    await tester.pump();
    expect(find.byTooltip('Power on'), findsOneWidget);

    // Clicking the video surface focuses it, then keys must reach the device.
    await tester.tap(find.byType(RemoteInputSurface));
    await tester.pump();
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'remote-input',
      reason: 'video surface should take keyboard focus on click',
    );
    await tester.sendKeyDownEvent(
      LogicalKeyboardKey.keyA,
      physicalKey: PhysicalKeyboardKey.keyA,
      platform: 'linux',
    );
    await tester.sendKeyUpEvent(
      LogicalKeyboardKey.keyA,
      physicalKey: PhysicalKeyboardKey.keyA,
      platform: 'linux',
    );
    await tester.pump();
    final events = controller.events as FakeEvents;
    final keys = events.sent.where((e) => e['event_type'] == 'key').toList();
    expect(keys, hasLength(2));
    expect(keys.first['event'], {'key': 'KeyA', 'state': true});
    expect(keys.last['event']['state'], false);
  });

  testWidgets('held keys are released when the surface goes away', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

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
    await tester.tap(find.byType(RemoteInputSurface));
    await tester.pump();

    await tester.sendKeyDownEvent(
      LogicalKeyboardKey.controlLeft,
      physicalKey: PhysicalKeyboardKey.controlLeft,
      platform: 'linux',
    );
    await tester.pump();
    final events = controller.events as FakeEvents;
    expect(events.sent.where((e) => e['event_type'] == 'key'), hasLength(1));

    // Unmounting the page must not leave Control held on the device.
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    final keys = events.sent.where((e) => e['event_type'] == 'key').toList();
    expect(keys, hasLength(2));
    expect(keys.last['event'], {'key': 'ControlLeft', 'state': false});
  });

  testWidgets('live stream metrics are shown in the status bar', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final peer = FakePeer();
    final controller = SessionController(
      client: FakeClient(),
      events: FakeEvents(),
      janus: FakeJanus(),
      peer: peer,
    );
    await controller.connect('admin', 'secret');
    peer.statsReports = [
      {
        'id': 'in',
        'type': 'inbound-rtp',
        'values': {
          'kind': 'video',
          'framesReceived': 0,
          'framesDecoded': 0,
          'bytesReceived': 0,
          'frameWidth': 1920,
          'frameHeight': 1080,
        },
      },
      {
        'id': 'pair',
        'type': 'candidate-pair',
        'values': {'state': 'succeeded', 'currentRoundTripTime': 0.021},
      },
    ];
    await controller.pollMetrics();
    peer.statsReports = [
      {
        'id': 'in',
        'type': 'inbound-rtp',
        'values': {
          'kind': 'video',
          'framesReceived': 120,
          'framesDecoded': 120,
          'bytesReceived': 900000,
          'totalDecodeTime': 0.36,
          'frameWidth': 1920,
          'frameHeight': 1080,
        },
      },
      {
        'id': 'pair',
        'type': 'candidate-pair',
        'values': {'state': 'succeeded', 'currentRoundTripTime': 0.021},
      },
    ];
    await controller.pollMetrics();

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

    expect(find.textContaining('Mbps'), findsOneWidget);
    expect(find.textContaining('rtt'), findsOneWidget);
    expect(find.textContaining('dec'), findsOneWidget);
  });

  testWidgets('reconnect builds a fresh session with the same credentials', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final failingClient = FakeClient()..failLogin = true;
    final failed = SessionController(
      client: failingClient,
      events: FakeEvents(),
      janus: FakeJanus(),
      peer: FakePeer(),
    );
    await failed.connect('admin', 'secret');
    expect(failed.phase, SessionPhase.error);

    final retryClient = FakeClient();
    final retry = SessionController(
      client: retryClient,
      events: FakeEvents(),
      janus: FakeJanus(),
      peer: FakePeer(),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: SessionPage(
          baseUri: Uri.parse('https://device.local'),
          user: 'admin',
          password: 'secret',
          controller: failed,
          rebuild: () => retry,
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(const Key('reconnect-button')), findsOneWidget);
    await tester.tap(find.byKey(const Key('reconnect-button')));
    await tester.pump();

    expect(retryClient.calls, contains('login:admin'));
    expect(retry.phase, isNot(SessionPhase.error));
  });

  testWidgets('mute, mouse mode and virtual media controls work', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final client = FakeClient();
    final peer = FakePeer();
    final controller = SessionController(
      client: client,
      events: FakeEvents(),
      janus: FakeJanus(),
      peer: peer,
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

    await tester.tap(find.byKey(const Key('mute-button')));
    await tester.pump();
    expect(controller.audioMuted, isTrue);
    expect(peer.audioMuted, isTrue);

    await tester.tap(find.byKey(const Key('mouse-mode-button')));
    await tester.pump();
    expect(controller.relativeMouse, isTrue);
    expect(client.calls, contains('hid:{mouse_output: usb_rel}'));

    await tester.tap(find.byKey(const Key('msd-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Virtual media'), findsOneWidget);
    expect(find.text('debian.iso'), findsOneWidget);
    expect(find.text('Attached: debian.iso'), findsOneWidget);

    await tester.tap(find.byKey(const Key('msd-detach')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(client.calls, contains('msdConnected:false'));

    await tester.tap(find.byKey(const Key('msd-close')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Virtual media'), findsNothing);
  });
}
