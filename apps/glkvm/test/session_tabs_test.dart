// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'package:flutter_test/flutter_test.dart';
import 'package:glkvm/src/session/session_controller.dart';
import 'package:glkvm/src/session_page.dart';
import 'package:glkvm/src/session_tabs.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

void main() {
  setUp(() => configurePeerFactory(FakePeer.new));

  testWidgets('a session opens in a tab and more tabs can be added', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: SessionTabsPage(
          baseUri: Uri.parse('https://192.168.8.50'),
          user: 'admin',
          password: 'secret',
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(SessionPage, skipOffstage: false), findsOneWidget);
    expect(find.byKey(const Key('session-tab-0')), findsOneWidget);
    expect(find.text('192.168.8.50'), findsWidgets);

    await tester.tap(find.byKey(const Key('add-tab-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(find.byKey(const Key('tab-host')), '10.0.0.9');
    await tester.enterText(find.byKey(const Key('tab-password')), 'secret');
    await tester.tap(find.byKey(const Key('tab-open-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('session-tab-1')), findsOneWidget);
    expect(find.byType(SessionPage, skipOffstage: false), findsNWidgets(2));
    expect(find.text('10.0.0.9'), findsWidgets);

    await tester.tap(find.byKey(const Key('close-tab-1')));
    await tester.pump();
    expect(find.byKey(const Key('session-tab-1')), findsNothing);
    expect(find.byType(SessionPage, skipOffstage: false), findsOneWidget);
  });
}
