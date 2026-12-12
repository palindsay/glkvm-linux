import 'package:flutter/material.dart';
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
}
