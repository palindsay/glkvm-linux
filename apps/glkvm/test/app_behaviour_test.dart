// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glkvm/src/input_surface.dart';
import 'package:glkvm/src/session/session_controller.dart';
import 'package:glkvm/src/session/stream_metrics.dart';
import 'package:kvm_core/kvm_core.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

void main() {
  group('device events', () {
    late SessionController controller;

    setUp(() async {
      controller = SessionController(
        client: FakeClient(),
        events: FakeEvents(),
        janus: FakeJanus(),
        peer: FakePeer(),
      );
      await controller.connect('admin', 'secret');
    });

    tearDown(() => controller.dispose());

    void emit(String type, Map<String, dynamic> payload) {
      (controller.events as FakeEvents).controller.add(
        KvmdEvent(type, payload),
      );
    }

    test('HID, ATX and streamer events update state', () async {
      emit('hid', {
        'online': true,
        'mouse': {'absolute': true},
      });
      emit('atx', {
        'enabled': true,
        'leds': {'power': true},
      });
      emit('streamer', {
        'source': {
          'online': true,
          'resolution': {'width': 1920, 'height': 1080},
        },
      });
      emit('unknown', {'x': 1});
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(controller.hidState, isNotNull);
      expect(controller.atxState?.isOn, isTrue);
      expect(controller.streamerState, isNotNull);
    });

    test('an offer is answered through the peer', () async {
      final janus = controller.janus as FakeJanus;
      janus.controller.add(
        const JanusOffer({'type': 'offer', 'sdp': 'remote-sdp'}),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect((controller.peer as FakePeer).answerSdp, 'answer:remote-sdp');
      expect(janus.answers, isNotEmpty);
    });

    test('remote candidates are handed to the peer', () async {
      final janus = controller.janus as FakeJanus;
      janus.controller.add(
        const JanusRemoteCandidate({
          'candidate': 'candidate:1 1 udp 1 10.0.0.1 5000 typ host',
          'sdpMid': '0',
          'sdpMLineIndex': 0,
        }),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(controller.phase, isNot(SessionPhase.error));
    });

    test('started, stopped and hangup update stream state', () async {
      final janus = controller.janus as FakeJanus;
      janus.controller.add(const JanusStarted());
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(controller.isStreaming, isTrue);
      janus.controller.add(const JanusStopped());
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(controller.videoLive, isFalse);
      janus.controller.add(const JanusHangup());
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(controller.videoLive, isFalse);
    });
  });

  group('RemoteInputSurface', () {
    Future<SessionController> pumpSurface(
      WidgetTester tester, {
      bool interactive = true,
    }) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final controller = SessionController(
        client: FakeClient(),
        events: FakeEvents(),
        janus: FakeJanus(),
        peer: FakePeer(),
      );
      await controller.connect('admin', 'secret');
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RemoteInputSurface(
              controller: controller,
              interactive: interactive,
              child: const SizedBox.expand(),
            ),
          ),
        ),
      );
      await tester.pump();
      return controller;
    }

    testWidgets('pointer down, up and scroll reach the controller', (
      tester,
    ) async {
      final controller = await pumpSurface(tester);
      final events = controller.events as FakeEvents;

      await tester.tapAt(const Offset(640, 400));
      await tester.pump();
      expect(events.sent.whereType<Map<String, dynamic>>(), isNotEmpty);

      final scroll = await tester.startGesture(const Offset(640, 400));
      await scroll.moveBy(const Offset(0, -40));
      await scroll.up();
      await tester.pump();
    });

    testWidgets('keys are sent on press and released when focus is lost', (
      tester,
    ) async {
      final controller = await pumpSurface(tester);
      final events = controller.events as FakeEvents;

      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyA);
      await tester.pump();
      expect(events.sent, isNotEmpty);

      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyA);
      await tester.pump();
      expect(events.sent.length, greaterThanOrEqualTo(2));

      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      final before = events.sent.length;
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      expect(events.sent.length, greaterThan(before));
    });

    testWidgets('a non-interactive surface ignores pointer input', (
      tester,
    ) async {
      final controller = await pumpSurface(tester, interactive: false);
      final events = controller.events as FakeEvents;
      final before = events.sent.length;
      await tester.tapAt(const Offset(100, 100));
      await tester.pump();
      expect(events.sent.length, before);
    });
  });

  group('StreamMetrics', () {
    test('health flags reflect fps, decode time and loss', () {
      const healthy = StreamMetrics(
        framesPerSecond: 30,
        decodeMillisPerFrame: 8,
        packetsLostDelta: 0,
      );
      expect(healthy.healthy, isTrue);
      const poor = StreamMetrics(
        framesPerSecond: 5,
        decodeMillisPerFrame: 40,
        packetsLostDelta: 3,
      );
      expect(poor.healthy, isFalse);
      expect(poor.toString(), contains('fps: 5'));
    });
  });
}
