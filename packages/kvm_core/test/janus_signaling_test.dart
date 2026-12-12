// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:kvm_core/kvm_core.dart';
import 'package:test/test.dart';

/// Scripted Janus gateway for signaling tests.
class FakeJanus {
  FakeJanus._(this._server, this.uri);

  final HttpServer _server;
  final Uri uri;
  final List<Map<String, dynamic>> received = [];
  WebSocket? _socket;

  static Future<FakeJanus> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final fake = FakeJanus._(
      server,
      Uri.parse('ws://127.0.0.1:${server.port}/janus/ws'),
    );
    server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      fake._socket = socket;
      socket.listen((data) {
        if (data is! String) return;
        final json = jsonDecode(data) as Map<String, dynamic>;
        fake.received.add(json);
        switch (json['janus']) {
          case 'create':
            socket.add(
              jsonEncode({
                'janus': 'success',
                'transaction': json['transaction'],
                'data': {'id': 100},
              }),
            );
          case 'attach':
            socket.add(
              jsonEncode({
                'janus': 'success',
                'transaction': json['transaction'],
                'data': {'id': 200},
              }),
            );
        }
      });
    });
    return fake;
  }

  void push(Map<String, dynamic> payload) => _socket?.add(jsonEncode(payload));

  /// Sends a raw frame, so malformed JSON can be exercised.
  void pushRaw(String frame) => _socket?.add(frame);

  Future<void> close() async {
    await _socket?.close();
    await _server.close(force: true);
  }
}

void main() {
  late FakeJanus gateway;
  late JanusSignaling janus;

  setUp(() async {
    gateway = await FakeJanus.start();
    janus = JanusSignaling(
      gateway.uri,
      keepalive: const Duration(milliseconds: 120),
    );
  });

  tearDown(() async {
    await janus.close();
    await gateway.close();
  });

  test('performs create -> attach handshake', () async {
    await janus.start();
    expect(janus.sessionId, 100);
    expect(janus.handleId, 200);
    expect(gateway.received[0]['janus'], 'create');
    expect(gateway.received[1]['janus'], 'attach');
    expect(gateway.received[1]['plugin'], 'janus.plugin.ustreamer');
  });

  test('watch carries the plugin params recovered from the firmware', () async {
    await janus.start();
    janus.sendFeatures();
    janus.sendWatch(videoFormat: 1, orientation: 90);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final watch = gateway.received.lastWhere(
      (m) => m['body'] is Map && m['body']['request'] == 'watch',
    );
    expect(watch['body']['params'], {
      'orientation': 90,
      'audio': false,
      'video': true,
      'mic': false,
      'camera': false,
      'video_format': 1,
    });
    expect(
      gateway.received.any(
        (m) => m['body'] is Map && m['body']['request'] == 'features',
      ),
      isTrue,
    );
  });

  test('emits an offer and sends the answer', () async {
    final events = <JanusEvent>[];
    janus.events.listen(events.add);
    await janus.start();
    gateway.push({
      'janus': 'event',
      'plugindata': {'plugin': 'janus.plugin.ustreamer', 'data': {}},
      'jsep': {'type': 'offer', 'sdp': 'v=0\r\n'},
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(events.single, isA<JanusOffer>());
    janus.sendAnswer({'type': 'answer', 'sdp': 'v=0 answer'});
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final start = gateway.received.lastWhere((m) => m['jsep'] != null);
    expect(start['body'], {'request': 'start'});
    expect(start['jsep'], {'type': 'answer', 'sdp': 'v=0 answer'});
  });

  test('reports started, stopped and hangup', () async {
    final events = <JanusEvent>[];
    janus.events.listen(events.add);
    await janus.start();
    gateway.push({
      'janus': 'event',
      'plugindata': {
        'data': {
          'result': {'status': 'started'},
        },
      },
    });
    gateway.push({
      'janus': 'event',
      'plugindata': {
        'data': {
          'result': {'status': 'stopped'},
        },
      },
    });
    gateway.push({'janus': 'hangup'});
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(events[0], isA<JanusStarted>());
    expect(events[1], isA<JanusStopped>());
    expect(events[2], isA<JanusHangup>());
  });

  test('plugin and gateway errors are surfaced', () async {
    final events = <JanusEvent>[];
    janus.events.listen(events.add);
    await janus.start();
    gateway.push({
      'janus': 'event',
      'plugindata': {
        'data': {'error_code': 499, 'error': 'bad codec'},
      },
    });
    gateway.push({
      'janus': 'error',
      'error': {'code': 458, 'reason': 'session gone'},
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(events[0], isA<JanusError>());
    expect((events[0] as JanusError).code, 499);
    expect((events[1] as JanusError).message, 'session gone');
  });

  test('trickles candidates and completes', () async {
    await janus.start();
    janus.sendTrickle({
      'candidate': 'candidate:1 1 udp 1 10.0.0.1 5000 typ host',
      'sdpMid': '0',
      'sdpMLineIndex': 0,
    });
    janus.sendTrickleComplete();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final trickles = gateway.received
        .where((m) => m['janus'] == 'trickle')
        .toList();
    expect(trickles, hasLength(2));
    expect(trickles.first['candidate']['sdpMid'], '0');
    expect(trickles.last['candidate'], {'completed': true});
  });

  test('keepalive is emitted for the session', () async {
    await janus.start();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final keepalive = gateway.received
        .where((m) => m['janus'] == 'keepalive')
        .toList();
    expect(keepalive, isNotEmpty);
    expect(keepalive.first['session_id'], 100);
  });

  test('stop sends stop then hangup; close destroys the session', () async {
    await janus.start();
    janus.sendStop();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(
      gateway.received.any(
        (m) => m['body'] is Map && m['body']['request'] == 'stop',
      ),
      isTrue,
    );
    expect(gateway.received.any((m) => m['janus'] == 'hangup'), isTrue);
    await janus.close();
    expect(gateway.received.last['janus'], 'destroy');
  });

  test('malformed frames are ignored and detached maps to hangup', () async {
    final events = <JanusEvent>[];
    janus.events.listen(events.add);
    await janus.start();
    gateway.pushRaw('this is not json');
    gateway.push({'janus': 'detached'});
    gateway.push({'janus': 'slowlink'});
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(events, hasLength(1));
    expect(events.single, isA<JanusHangup>());
    expect(const JanusHangup().toString(), contains('JanusHangup'));
    expect(const JanusStarted().toString(), contains('JanusStarted'));
    expect(const JanusStopped().toString(), contains('JanusStopped'));
  });

  test('closing the gateway socket reports hangup and setup errors', () async {
    final events = <JanusEvent>[];
    janus.events.listen(events.add);
    await janus.start();
    await gateway.close();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(events.whereType<JanusHangup>(), isNotEmpty);
  });

  test('remote trickle candidates are forwarded as events', () async {
    final events = <JanusEvent>[];
    janus.events.listen(events.add);
    await janus.start();
    gateway.push({
      'janus': 'trickle',
      'candidate': {'candidate': 'candidate:2 1 udp 1 10.0.0.2 6000 typ host'},
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(events.single, isA<JanusRemoteCandidate>());
  });
}
