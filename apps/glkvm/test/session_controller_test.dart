// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:glkvm/src/session/session_controller.dart';
import 'package:kvm_core/kvm_core.dart';

import 'fakes.dart';

void main() {
  late FakeClient client;
  late FakeEvents events;
  late FakeJanus janus;
  late FakePeer peer;
  late SessionController controller;

  setUp(() {
    client = FakeClient();
    events = FakeEvents();
    janus = FakeJanus();
    peer = FakePeer();
    controller = SessionController(
      client: client,
      events: events,
      janus: janus,
      peer: peer,
    );
  });

  test('connect authenticates, loads info and starts the stream', () async {
    await controller.connect('admin', 'secret');
    expect(client.calls, containsAll(['login:admin', 'getInfo']));
    expect(events.connected, isTrue);
    expect(peer.initialized, isTrue);
    expect(janus.started, isTrue);
    expect(janus.watchParams.single['video_format'], 0);
    expect(janus.watchParams.single['video'], isTrue);
    expect(controller.phase, SessionPhase.streaming);
    expect(controller.info?.model, 'RM1');
  });

  test('login failure moves to error and reports the message', () async {
    client.failLogin = true;
    await controller.connect('admin', 'nope');
    expect(controller.phase, SessionPhase.error);
    expect(controller.errorMessage, contains('bad credentials'));
  });

  test('answers the gateway offer and trickles local candidates', () async {
    await controller.connect('admin', 'secret');
    janus.controller.add(JanusOffer({'type': 'offer', 'sdp': 'v=0 offer'}));
    await Future<void>.delayed(Duration.zero);
    expect(peer.answerSdp, 'answer:v=0 offer');
    expect(janus.answers.single['sdp'], 'answer:v=0 offer');
    peer.localCandidate!({'candidate': 'cand', 'sdpMid': '0'});
    expect(janus.trickles.single['candidate'], 'cand');
  });

  test('remote video flips the session into streaming', () async {
    await controller.connect('admin', 'secret');
    peer.remoteVideo!();
    expect(controller.videoLive, isTrue);
    expect(controller.phase, SessionPhase.streaming);
  });

  test(
    'HID routes over the data channel when it opens, else over ws',
    () async {
      await controller.connect('admin', 'secret');
      controller.sendKey('KeyA', state: true);
      expect(events.sent.last['event_type'], 'key');
      peer.hidOpen = true;
      peer.hidStateCb!(true);
      controller.sendKey('KeyA', state: true);
      expect(peer.hidFrames.single, HidCodec.key('KeyA', state: true));
      controller.sendPointer(0.25, 0.75);
      expect(peer.hidFrames.last.length, 5);
      controller.sendMouseButton('left', state: true);
      expect(peer.hidFrames.last, HidCodec.mouseButton('left', state: true));
      controller.sendWheel(0, -1);
      expect(peer.hidFrames.last[0], 5);
      controller.sendRelative(3, -3);
      expect(peer.hidFrames.last[0], 4);
    },
  );

  test('device state events update the models', () async {
    await controller.connect('admin', 'secret');
    events.controller.add(
      KvmdEvent('hid', {
        'online': true,
        'busy': false,
        'mouse': {'online': true, 'absolute': true},
      }),
    );
    events.controller.add(
      KvmdEvent('atx', {
        'enabled': true,
        'leds': {'power': true},
      }),
    );
    events.controller.add(
      KvmdEvent('streamer', {
        'source': {
          'online': true,
          'resolution': {'width': 1920, 'height': 1080},
        },
        'streamer': {'fps': 30.0},
      }),
    );
    await Future<void>.delayed(Duration.zero);
    expect(controller.hidState?.usable, isTrue);
    expect(controller.atxState?.isOn, isTrue);
    expect(controller.streamerState?.fps, 30.0);
  });

  test('power actions and format switching hit the device API', () async {
    await controller.connect('admin', 'secret');
    await controller.atxPower('on');
    await controller.atxClick('reset');
    await controller.setVideoFormat(1);
    expect(client.calls, containsAll(['atxPower:on', 'atxClick:reset']));
    expect(client.calls.any((c) => c.startsWith('streamer:')), isTrue);
    expect(janus.watchParams.last['video_format'], 1);
  });

  test('gateway errors surface as an error phase', () async {
    await controller.connect('admin', 'secret');
    janus.controller.add(const JanusError('boom'));
    await Future<void>.delayed(Duration.zero);
    expect(controller.phase, SessionPhase.error);
    expect(controller.errorMessage, contains('boom'));
  });

  test('offer failures are reported without throwing', () async {
    await controller.connect('admin', 'secret');
    peer.answerSdp = null;
    janus.controller.add(JanusOffer({'type': 'offer', 'sdp': 'v=0'}));
    await Future<void>.delayed(Duration.zero);
    expect(janus.answers, hasLength(1));
  });

  test('keyframe requests are throttled', () async {
    await controller.connect('admin', 'secret');
    await controller.requestKeyframe();
    await controller.requestKeyframe();
    expect(janus.watchParams, hasLength(2));
  });

  test('disconnect closes every component', () async {
    await controller.connect('admin', 'secret');
    await controller.disconnect();
    expect(controller.phase, SessionPhase.closed);
    expect(janus.sent, contains('stop'));
  });

  test('pollMetrics derives fps and bitrate from peer stats', () async {
    await controller.connect('admin', 'secret');
    final peer = controller.peer as FakePeer;
    peer.statsReports = [
      {
        'id': 'in-1',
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
    ];
    expect(await controller.pollMetrics(), isNotNull);
    // Rates need a non-zero interval; CI can run both polls in one millisecond.
    await Future<void>.delayed(const Duration(milliseconds: 5));
    peer.statsReports = [
      {
        'id': 'in-1',
        'type': 'inbound-rtp',
        'values': {
          'kind': 'video',
          'framesReceived': 120,
          'framesDecoded': 120,
          'bytesReceived': 600000,
          'frameWidth': 1920,
          'frameHeight': 1080,
        },
      },
    ];
    final metrics = await controller.pollMetrics();
    expect(metrics, isNotNull);
    expect(controller.metrics, same(metrics));
    expect(metrics!.framesPerSecond, greaterThan(0));
    expect(metrics.frameWidth, 1920);
  });

  test('pollMetrics is a no-op without a video report', () async {
    await controller.connect('admin', 'secret');
    (controller.peer as FakePeer).statsReports = const [];
    expect(await controller.pollMetrics(), isNull);
    expect(controller.metrics, isNull);
  });

  test('screenshot writes the device JPEG to disk', () async {
    final dir = await Directory.systemTemp.createTemp('glkvm-shot');
    addTearDown(() => dir.delete(recursive: true));
    await controller.connect('admin', 'secret');
    final path = '${dir.path}/shot.jpg';
    await controller.saveScreenshot(path);
    expect(await File(path).readAsBytes(), [1, 2, 3]);
  });

  test('audio mute reaches the peer and is reflected in state', () async {
    await controller.connect('admin', 'secret');
    await controller.setAudioMuted(true);
    expect(controller.audioMuted, isTrue);
    expect((controller.peer as FakePeer).audioMuted, isTrue);
    await controller.setAudioMuted(false);
    expect(controller.audioMuted, isFalse);
    expect((controller.peer as FakePeer).audioMuted, isFalse);
  });

  test('mouse mode switches the HID gadget output', () async {
    await controller.connect('admin', 'secret');
    await controller.setRelativeMouse(true);
    expect(controller.relativeMouse, isTrue);
    expect(
      (controller.client as FakeClient).calls,
      contains('hid:{mouse_output: usb_rel}'),
    );
    await controller.setRelativeMouse(false);
    expect(
      (controller.client as FakeClient).calls,
      contains('hid:{mouse_output: usb}'),
    );
  });

  test('virtual media refresh, mount and unmount use the device API', () async {
    await controller.connect('admin', 'secret');
    final state = await controller.refreshMsd();
    expect(state, isNotNull);
    expect(state!.images, ['debian.iso']);
    expect(controller.msdState, isNotNull);

    await controller.mountMsd('debian.iso', cdrom: true);
    final calls = (controller.client as FakeClient).calls;
    expect(calls, contains('msdParams:debian.iso:true:false'));
    expect(calls, contains('msdConnected:true'));

    await controller.unmountMsd();
    expect(
      (controller.client as FakeClient).calls,
      contains('msdConnected:false'),
    );
  });

  test('virtual media refresh tolerates an unavailable endpoint', () async {
    await controller.connect('admin', 'secret');
    (controller.client as FakeClient).failMsd = true;
    expect(await controller.refreshMsd(), isNull);
    expect(controller.msdState, isNull);
  });

  test('login failure moves the session into the error phase', () async {
    final client = FakeClient()..failLogin = true;
    final failing = SessionController(
      client: client,
      events: FakeEvents(),
      janus: FakeJanus(),
      peer: FakePeer(),
    );
    await failing.connect('admin', 'wrong');
    expect(failing.phase, SessionPhase.error);
    expect(failing.errorMessage, contains('bad credentials'));
    failing.dispose();
  });

  test('a signaling error fails the session', () async {
    await controller.connect('admin', 'secret');
    final janus = controller.janus as FakeJanus;
    janus.controller.addError(const SocketException('gateway gone'));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(controller.phase, SessionPhase.error);
    expect(controller.errorMessage, contains('Signaling error'));
  });

  test('metrics polling survives a peer that cannot report stats', () async {
    await controller.connect('admin', 'secret');
    (controller.peer as FakePeer).failStats = true;
    expect(await controller.pollMetrics(), isNull);
  });

  test('state-channel errors are logged without failing the session', () async {
    await controller.connect('admin', 'secret');
    final logs = <String>[];
    controller.onLog = logs.add;
    (controller.events as FakeEvents).controller.addError(
      const SocketException('state channel lost'),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(logs.any((line) => line.contains('State channel error')), isTrue);
    expect(controller.phase, isNot(SessionPhase.error));
  });

  test('a malformed offer fails the session', () async {
    await controller.connect('admin', 'secret');
    final janus = controller.janus as FakeJanus;
    janus.controller.add(const JanusOffer({'type': 'offer'}));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(controller.phase, SessionPhase.error);
    expect(controller.errorMessage, contains('Failed to answer offer'));
  });

  test('a signaling loss while streaming triggers a reconnect', () async {
    final controller = SessionController(
      client: FakeClient(),
      events: FakeEvents(),
      janus: FakeJanus(),
      peer: FakePeer(),
    );
    addTearDown(controller.dispose);
    controller.typingInterval = Duration.zero;
    controller.reconnectBaseDelay = const Duration(milliseconds: 10);
    await controller.connect('admin', 'secret');
    expect(controller.phase, SessionPhase.streaming);
    final loginsBefore = (controller.client as FakeClient).calls
        .where((c) => c.startsWith('login'))
        .length;
    (controller.janus as FakeJanus).controller.addError(
      const SocketException('mid-stream loss'),
    );
    await Future<void>.delayed(const Duration(milliseconds: 40));
    final loginsAfter = (controller.client as FakeClient).calls
        .where((c) => c.startsWith('login'))
        .length;
    expect(loginsAfter, greaterThan(loginsBefore));
    expect(controller.reconnectAttempt, 1);
    expect(controller.phase, SessionPhase.streaming);
  });
}
