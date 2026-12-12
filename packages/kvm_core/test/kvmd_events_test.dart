// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:kvm_core/kvm_core.dart';
import 'package:test/test.dart';

/// Local `/api/ws` stand-in: records frames and can push events.
class FakeEventSocket {
  FakeEventSocket._(this._server, this.uri);

  final HttpServer _server;
  final Uri uri;
  final List<Map<String, dynamic>> received = [];
  WebSocket? _socket;

  static Future<FakeEventSocket> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final fake = FakeEventSocket._(
      server,
      Uri.parse('ws://127.0.0.1:${server.port}/api/ws'),
    );
    server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      fake._socket = socket;
      socket.listen((data) {
        if (data is String) {
          fake.received.add(jsonDecode(data) as Map<String, dynamic>);
        }
      });
    });
    return fake;
  }

  Future<void> push(Map<String, dynamic> event) async {
    _socket?.add(jsonEncode(event));
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }

  Future<void> close() => _server.close(force: true);
}

void main() {
  late FakeEventSocket server;
  late KvmdEventsClient client;

  setUp(() async {
    server = await FakeEventSocket.start();
    client = KvmdEventsClient(
      server.uri,
      heartbeat: const Duration(milliseconds: 100),
    );
  });

  tearDown(() async {
    await client.close();
    await server.close();
  });

  test('connects, decodes events and reports them on the stream', () async {
    final events = <KvmdEvent>[];
    client.events.listen(events.add);
    await client.connect();
    expect(client.isConnected, isTrue);
    await server.push({
      'event_type': 'hid',
      'event': {
        'online': true,
        'keyboard': {'online': true},
      },
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(events, hasLength(1));
    expect(events.single.type, 'hid');
    expect(events.single.payload['online'], isTrue);
  });

  test('sends heartbeats', () async {
    await client.connect();
    await Future<void>.delayed(const Duration(milliseconds: 250));
    expect(server.received.where((e) => e['event_type'] == 'ping'), isNotEmpty);
  });

  test('HID fallback helpers produce firmware JSON', () async {
    await client.connect();
    client.sendKey('KeyA', state: true);
    client.sendMouseButton('left', state: false);
    client.sendMouseMove(100, 200);
    client.sendMouseRelative([(5, -5)]);
    client.sendMouseWheel([(0, 120)]);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(
      server.received.map((e) => e['event_type']).where((t) => t != 'ping'),
      ['key', 'mouse_button', 'mouse_move', 'mouse_relative', 'mouse_wheel'],
    );
    expect(server.received.first['event'], {'key': 'KeyA', 'state': true});
  });

  test('ignores malformed frames and binary data', () async {
    final events = <KvmdEvent>[];
    client.events.listen(events.add);
    await client.connect();
    server._socket!.add('not json');
    server._socket!.add([1, 2, 3]);
    await server.push({
      'event_type': 'atx',
      'event': {'enabled': true},
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(events, hasLength(1));
    expect(events.single.type, 'atx');
  });

  test('sending before connect is a no-op', () {
    expect(() => client.sendKey('KeyA', state: true), returnsNormally);
  });
}
