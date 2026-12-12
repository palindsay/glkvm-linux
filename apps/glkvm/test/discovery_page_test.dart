// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:glkvm/src/connect_page.dart';
import 'package:glkvm/src/discovery_page.dart';
import 'package:kvm_core/kvm_core.dart';
import 'package:material_ui/material_ui.dart';

const _rm1 = DiscoveredDevice(
  host: '192.168.8.50',
  port: 443,
  secure: true,
  model: 'RM1',
  firmware: '1.10.3',
  hostname: 'glkvm',
  rtt: Duration(milliseconds: 12),
  source: 'scan',
);

const _rm10 = DiscoveredDevice(
  host: '192.168.8.51',
  port: 443,
  secure: true,
  model: 'RM10',
  source: 'mdns',
);

/// Emits [devices] through onFound, reports progress, then returns.
DiscoveryRunner runnerFor(
  List<DiscoveredDevice> devices, {
  int scanned = 254,
  int total = 254,
}) {
  return ({
    void Function(DiscoveredDevice device)? onFound,
    void Function(int scanned, int total)? onProgress,
  }) async {
    onProgress?.call(scanned, total);
    for (final device in devices) {
      onFound?.call(device);
    }
    return DiscoveryResult(devices: devices, scannedHosts: scanned);
  };
}

void main() {
  testWidgets('discovery page lists confirmed devices with details', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(home: DiscoveryPage(runner: runnerFor([_rm1, _rm10]))),
    );
    await tester.pumpAndSettle();

    expect(find.text('GLKVM RM1 · glkvm · 1.10.3'), findsOneWidget);
    expect(find.text('GLKVM RM10 · 192.168.8.51'), findsOneWidget);
    expect(find.textContaining('192.168.8.50'), findsOneWidget);
    expect(find.textContaining('12 ms'), findsOneWidget);
    expect(find.textContaining('mdns'), findsOneWidget);
    expect(find.textContaining('Scanned 254 addresses'), findsOneWidget);
  });

  testWidgets('tapping a device returns it to the caller', (tester) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    DiscoveredDevice? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  selected = await Navigator.of(context).push<DiscoveredDevice>(
                    MaterialPageRoute(
                      builder: (_) => DiscoveryPage(runner: runnerFor([_rm1])),
                    ),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('device-192.168.8.50')));
    await tester.pumpAndSettle();

    expect(selected, isNotNull);
    expect(selected!.host, '192.168.8.50');
    expect(selected!.model, 'RM1');
  });

  testWidgets('empty result explains what to do next', (tester) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(home: DiscoveryPage(runner: runnerFor(const []))),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('No devices found'), findsOneWidget);
  });

  testWidgets('a failing discovery run shows an error, not a crash', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: DiscoveryPage(
          runner: ({
            void Function(DiscoveredDevice device)? onFound,
            void Function(int scanned, int total)? onProgress,
          }) async => throw const FormatException('no route to host'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Discovery failed'), findsOneWidget);
  });

  testWidgets('connect page scan fills the device address', (tester) async {
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: ConnectPage(
          initialHost: '',
          initialUser: 'admin',
          discoveryRunner: runnerFor([_rm1]),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('scan-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('device-192.168.8.50')));
    await tester.pumpAndSettle();

    final field = tester.widget<TextFormField>(
      find.byKey(const Key('host-field')),
    );
    expect(field.controller?.text, 'https://192.168.8.50');
  });

  testWidgets('refresh re-runs discovery', (tester) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    var runs = 0;
    Future<DiscoveryResult> counting({
      void Function(DiscoveredDevice device)? onFound,
      void Function(int scanned, int total)? onProgress,
    }) async {
      runs++;
      onProgress?.call(1, 1);
      onFound?.call(_rm1);
      return const DiscoveryResult(devices: [], scannedHosts: 1);
    }

    await tester.pumpWidget(MaterialApp(home: DiscoveryPage(runner: counting)));
    await tester.pumpAndSettle();
    expect(runs, 1);
    await tester.tap(find.byKey(const Key('discovery-refresh')));
    await tester.pumpAndSettle();
    expect(runs, 2);
    expect(find.byKey(const Key('device-192.168.8.50')), findsOneWidget);
  });

  testWidgets('progress is shown while scanning', (tester) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final completer = Completer<DiscoveryResult>();
    Future<DiscoveryResult> slow({
      void Function(DiscoveredDevice device)? onFound,
      void Function(int scanned, int total)? onProgress,
    }) {
      onProgress?.call(32, 254);
      return completer.future;
    }

    await tester.pumpWidget(MaterialApp(home: DiscoveryPage(runner: slow)));
    await tester.pump();
    expect(find.textContaining('Scanned 32 of 254'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    completer.complete(const DiscoveryResult(devices: [], scannedHosts: 254));
    await tester.pumpAndSettle();
  });
}
