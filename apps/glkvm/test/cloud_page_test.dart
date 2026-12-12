// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glkvm/src/cloud_page.dart';
import 'package:kvm_core/kvm_core.dart';

import 'fakes.dart';

CloudDevice _device({bool online = true}) => CloudDevice.fromJson({
  'id': 1,
  'mac': 'AA:BB:CC:DD:EE:FF',
  'ddns': 'abcd1234',
  'name': 'Office PC',
  'model': 'RM1',
  'version': '1.10.3',
  'online': online,
});

void main() {
  testWidgets('login lists devices and opens a session with the relay URL', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final client = FakeCloudClient(devicesToReturn: [_device()]);
    Uri? opened;
    String? openedUser;
    String? openedPassword;

    await tester.pumpWidget(
      MaterialApp(
        home: CloudPage(
          client: client,
          initialEmail: 'phil@example.com',
          onOpen: (context, baseUri, user, password) {
            opened = baseUri;
            openedUser = user;
            openedPassword = password;
          },
        ),
      ),
    );

    await tester.enterText(
      find.byKey(const Key('cloud-password-field')),
      'hunter2',
    );
    await tester.tap(find.byKey(const Key('cloud-login-button')));
    await tester.pumpAndSettle();

    expect(client.calls, containsAll(['login', 'devices']));
    expect(client.lastEmail, 'phil@example.com');
    expect(client.lastPassword, 'hunter2');
    expect(find.text('Office PC'), findsOneWidget);
    expect(find.textContaining('online'), findsOneWidget);

    await tester.tap(find.text('Office PC'));
    await tester.pumpAndSettle();

    expect(client.calls, contains('remoteUrl:AA:BB:CC:DD:EE:FF/abcd1234'));
    expect(find.text('Device credentials'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('device-password-field')),
      'kvm-secret',
    );
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();

    expect(opened.toString(), 'https://abcd1234.relay.example/connect');
    expect(openedUser, 'admin');
    expect(openedPassword, 'kvm-secret');
  });

  testWidgets('cloud login failure shows the server message', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final client = FakeCloudClient(
      loginError: 'Incorrect Username Or Password.',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: CloudPage(client: client, initialEmail: 'phil@example.com'),
      ),
    );

    await tester.enterText(
      find.byKey(const Key('cloud-password-field')),
      'nope',
    );
    await tester.tap(find.byKey(const Key('cloud-login-button')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('cloud-error')), findsOneWidget);
    expect(find.text('Incorrect Username Or Password.'), findsOneWidget);
    expect(find.text('Sign in'), findsOneWidget);
  });

  testWidgets('offline devices are disabled', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final client = FakeCloudClient(devicesToReturn: [_device(online: false)]);
    await tester.pumpWidget(
      MaterialApp(
        home: CloudPage(client: client, initialEmail: 'phil@example.com'),
      ),
    );
    await tester.enterText(find.byKey(const Key('cloud-password-field')), 'pw');
    await tester.tap(find.byKey(const Key('cloud-login-button')));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Office PC'));
    await tester.pumpAndSettle();
    expect(client.calls, isNot(contains(startsWith('remoteUrl'))));
  });

  testWidgets('two-factor accounts are asked for a code', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final client = FakeCloudClient(
      devicesToReturn: [_device()],
      requiresTwoFactor: true,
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

    expect(find.text('Two-factor code'), findsOneWidget);
    expect(find.textContaining('phil@example.com'), findsWidgets);
    expect(find.byKey(const Key('cloud-2fa-submit')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('cloud-2fa-field')), '123456');
    await tester.pump();
    await tester.tap(find.byKey(const Key('cloud-2fa-submit')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(client.lastTwoFactorCode, '123456');
    expect(client.calls, contains('verifyTwoFactor:123456'));
    expect(find.text('Office PC'), findsOneWidget);
  });

  testWidgets('cancelling the two-factor prompt reports it', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final client = FakeCloudClient(
      devicesToReturn: [_device()],
      requiresTwoFactor: true,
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
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.textContaining('cancelled'), findsOneWidget);
    expect(client.calls, isNot(contains('verifyTwoFactor:123456')));
  });

  testWidgets('a relay failure is reported and keeps the list', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final client = FakeCloudClient(devicesToReturn: [_device()])
      ..relayError = 'device offline';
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
    await tester.tap(find.text('Office PC'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.textContaining('device offline'), findsWidgets);
    expect(find.text('Office PC'), findsOneWidget);
  });

  testWidgets('cancelling the device password dialog opens nothing', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final client = FakeCloudClient(devicesToReturn: [_device()]);
    var opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: CloudPage(
          client: client,
          initialEmail: 'phil@example.com',
          onOpen: (context, baseUri, user, password) => opened++,
        ),
      ),
    );
    await tester.enterText(
      find.byKey(const Key('cloud-password-field')),
      'hunter2',
    );
    await tester.tap(find.byKey(const Key('cloud-login-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('Office PC'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(opened, 0);
  });

  testWidgets('a device without mac/ddns is rejected', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final client = FakeCloudClient(
      devicesToReturn: [
        CloudDevice.fromJson(const {'name': 'Broken', 'online': true}),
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
    await tester.tap(find.text('Broken'));
    await tester.pump();
    expect(find.textContaining('missing mac/ddns'), findsWidgets);
  });

  testWidgets('the device password dialog passes the typed password', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final client = FakeCloudClient(devicesToReturn: [_device()]);
    String? openedPassword;
    await tester.pumpWidget(
      MaterialApp(
        home: CloudPage(
          client: client,
          initialEmail: 'phil@example.com',
          onOpen: (context, baseUri, user, password) {
            openedPassword = password;
          },
        ),
      ),
    );
    await tester.enterText(
      find.byKey(const Key('cloud-password-field')),
      'hunter2',
    );
    await tester.tap(find.byKey(const Key('cloud-login-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('Office PC'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(
      find.widgetWithText(TextField, 'Device password'),
      'device-secret',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Connect'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(openedPassword, 'device-secret');
  });
}
