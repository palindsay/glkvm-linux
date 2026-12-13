// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:glkvm/src/session/session_controller.dart';
import 'package:glkvm/src/session/webrtc_video_peer.dart';
import 'package:glkvm/src/session_page.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

void main() {
  group('WebRTC payload helpers', () {
    test('an ICE candidate maps to the Janus trickle shape', () {
      final payload = iceCandidatePayload(
        RTCIceCandidate('candidate:1 1 udp 1 10.0.0.1 5000 typ host', '0', 0),
      );
      expect(payload, isNotNull);
      expect(payload!['candidate'], contains('typ host'));
      expect(payload['sdpMid'], '0');
      expect(payload['sdpMLineIndex'], 0);
    });

    test('an end-of-candidates entry yields null', () {
      expect(iceCandidatePayload(RTCIceCandidate(null, '0', 0)), isNull);
    });

    test('stats reports are converted to plain maps', () {
      final payloads = statsReportPayloads([
        StatsReport('outbound-rtp', 'outbound-rtp', 0, {'bytesSent': 100}),
      ]);
      expect(payloads, hasLength(1));
      expect(payloads.single['id'], 'outbound-rtp');
      expect(payloads.single['type'], 'outbound-rtp');
      expect((payloads.single['values'] as Map)['bytesSent'], 100);
    });
  });

  group('WebRtcVideoPeer without a connection', () {
    test('reports no stats, no channel and tolerates no-op sends', () async {
      final peer = WebRtcVideoPeer();
      expect(peer.hidChannelOpen, isFalse);
      expect(await peer.stats(), isEmpty);
      expect(peer.videoRenderer, isNotNull);
      // No peer connection yet: these must not throw.
      peer.sendHid(Uint8List(4));
      await peer.setAudioMuted(true);
      await peer.dispose();
    });
  });

  group('SessionPage extras', () {
    Future<SessionController> pumpSession(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1600, 1000);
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
      return controller;
    }

    testWidgets('the log toggle shows the diagnostics panel', (tester) async {
      await pumpSession(tester);
      await tester.tap(find.byTooltip('Logs'));
      await tester.pump();
      await tester.tap(find.byTooltip('Power on'));
      await tester.pump();
      expect(find.textContaining('ATX power on'), findsWidgets);
      await tester.tap(find.byTooltip('Logs'));
      await tester.pump();
      expect(find.textContaining('ATX power on'), findsNothing);
    });

    testWidgets('the screenshot button writes a file and logs it', (
      tester,
    ) async {
      final controller = await pumpSession(tester);
      final captured = <String>[];
      controller.onLog = captured.add;
      await tester.tap(find.byTooltip('Logs'));
      await tester.pump();
      await tester.runAsync(() async {
        await tester.tap(find.byTooltip('Screenshot'));
        // Disk writes on CI can take longer than a frame; poll instead of
        // sleeping a fixed amount.
        for (var i = 0; i < 40; i++) {
          if (captured.any((line) => line.contains('Screenshot saved'))) {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      });
      await tester.pump();
      expect(captured.any((line) => line.contains('Screenshot saved')), isTrue);
    });

    testWidgets('the error phase offers reconnect and back', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final controller = SessionController(
        client: FakeClient()..failLogin = true,
        events: FakeEvents(),
        janus: FakeJanus(),
        peer: FakePeer(),
      );
      await controller.connect('admin', 'wrong');
      await tester.pumpWidget(
        MaterialApp(
          home: SessionPage(
            baseUri: Uri.parse('https://device.local'),
            user: 'admin',
            password: 'wrong',
            controller: controller,
          ),
        ),
      );
      await tester.pump();
      expect(find.byKey(const Key('reconnect-button')), findsOneWidget);
      expect(find.textContaining('bad credentials'), findsWidgets);
    });
  });
}
