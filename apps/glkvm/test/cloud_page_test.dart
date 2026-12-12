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
}
