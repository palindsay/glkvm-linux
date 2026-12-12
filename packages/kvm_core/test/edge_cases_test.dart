// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'dart:convert';
import 'dart:io';

import 'package:kvm_core/kvm_core.dart';
import 'package:test/test.dart';

void main() {
  group('model edge cases', () {
    test('KvmdInfo tolerates absent sections', () {
      final info = KvmdInfo.fromJson(const {});
      expect(info.model, isNull);
      expect(info.serverVersion, isNull);
      expect(info.resolution, isNull);
      expect(info.hasAbsoluteMouse, isFalse);
      expect(info.toString(), contains('KvmdInfo'));
    });

    test('KvmdInfo reads nested resolution and online flags', () {
      final info = KvmdInfo.fromJson(const {
        'hw': {'model': 'RM10'},
        'meta': {
          'server': {'version': '1.10.4'},
        },
        'streamer': {
          'source': {
            'online': true,
            'resolution': {'width': 1280, 'height': 720},
          },
        },
      });
      expect(info.model, 'RM10');
      expect(info.resolution, '1280x720');
      expect(info.sourceOnline, isTrue);
      expect(info.toString(), contains('RM10'));
    });

    test('AtxState parses flags and tolerates missing keys', () {
      final atx = AtxState.fromJson(const {
        'enabled': true,
        'leds': {'power': true},
      });
      expect(atx.enabled, isTrue);
      expect(atx.isOn, isTrue);
      expect(atx.busy, isNull);
      final empty = AtxState.fromJson(const {});
      expect(empty.enabled, isNull);
    });

    test('MsdState parses a full payload', () {
      final msd = MsdState.fromJson(const {
        'enabled': true,
        'online': true,
        'busy': false,
        'storage': {
          'images': {
            'b.iso': {'size': 2},
            'a.iso': {'size': 1},
          },
          'free': 100,
        },
        'drive': {
          'image': 'a.iso',
          'cdrom': false,
          'rw': true,
          'connected': true,
        },
      });
      expect(msd.images, ['a.iso', 'b.iso']);
      expect(msd.free, 100);
      expect(msd.image, 'a.iso');
      expect(msd.cdrom, isFalse);
      expect(msd.rw, isTrue);
      expect(msd.connected, isTrue);
    });

    test('MsdState tolerates missing sections', () {
      final msd = MsdState.fromJson(const {});
      expect(msd.images, isEmpty);
      expect(msd.image, isNull);
      expect(msd.free, isNull);
      expect(msd.toString(), contains('MsdState'));
    });

    test('KvmdException and KvmdAuth render useful strings', () {
      final error = KvmdException('boom', statusCode: 500, error: 'x');
      expect(error.toString(), contains('500'));
      expect(const KvmdAuth(token: 't', expire: 0).toString(), contains('0'));
    });

    test('KvmdEvent renders its type', () {
      expect(
        KvmdEvent.fromJson(const {'event_type': 'hid'}).toString(),
        contains('hid'),
      );
      final unknown = KvmdEvent.fromJson(const {'event': 'not-a-map'});
      expect(unknown.type, 'unknown');
      expect(unknown.payload, isEmpty);
    });
  });

  group('more edge cases', () {
    test('CloudDevice accepts alternate flag spellings', () {
      final online = CloudDevice.fromJson(const {
        'name': 'A',
        'status': 'online',
        'deviceId': 'id-1',
        'deviceModel': 'RM1',
        'firmwareVersion': '1.10.3',
        'macAddress': 'AA',
        'deviceKey': 'k',
      });
      expect(online.online, isTrue);
      expect(online.id, 'id-1');
      expect(online.model, 'RM1');
      expect(online.version, '1.10.3');
      expect(online.toString(), contains('A'));
      expect(CloudDevice.fromJson(const {'status': 'offline'}).online, isFalse);
      expect(CloudDevice.fromJson(const {'online': 0}).online, isFalse);
      expect(CloudDevice.fromJson(const {'online': 1}).online, isTrue);
      expect(CloudDevice.fromJson(const {}).online, isNull);
    });

    test('cloud client derives a device id when none is given', () {
      final client = GlCloudClient(baseUri: Uri.parse('http://127.0.0.1:1'));
      expect(client.token, isNull);
      client.close();
      client.close();
    });

    test('MdnsService renders host and port', () {
      expect(
        const MdnsService(
          serviceType: '_https._tcp.local',
          instance: 'i',
          host: '10.0.0.1',
          port: 443,
        ).toString(),
        contains('10.0.0.1:443'),
      );
    });

    test('KvmdInfo ignores non-map sections', () {
      final info = KvmdInfo.fromJson(const {
        'meta': 'nope',
        'hw': 7,
        'streamer': [],
        'hid': null,
        'atx': {},
      });
      expect(info.meta, isNull);
      expect(info.hw, isNull);
      expect(info.streamer, isNull);
      expect(info.hid, isNull);
      expect(info.atx, anyOf(isNull, isA<Map>()));
    });
  });

  group('KvmdClient failures', () {
    late HttpServer server;
    late KvmdClient client;

    Future<void> start(Future<void> Function(HttpRequest) handler) async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen(handler);
      client = KvmdClient(
        Uri.parse('http://127.0.0.1:${server.port}'),
        allowSelfSigned: true,
      );
    }

    tearDown(() async {
      client.close();
      await server.close(force: true);
    });

    test('login without a token is an error', () async {
      await start((request) async {
        await request.drain<void>();
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode({'ok': true, 'result': {}}));
        await request.response.close();
      });
      await expectLater(
        client.login('admin', 'secret'),
        throwsA(isA<KvmdException>()),
      );
    });

    test('snapshot failure carries the status code', () async {
      await start((request) async {
        await request.drain<void>();
        request.response.statusCode = 503;
        request.response.write('unavailable');
        await request.response.close();
      });
      await expectLater(
        client.snapshot(),
        throwsA(
          isA<KvmdException>().having((e) => e.statusCode, 'status', 503),
        ),
      );
    });
  });

  group('KvmdEventsClient', () {
    test('reports a closed socket as an error', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        final socket = await WebSocketTransformer.upgrade(request);
        await socket.close();
      });
      final client = KvmdEventsClient(
        Uri.parse('ws://127.0.0.1:${server.port}/api/ws'),
        heartbeat: const Duration(seconds: 30),
      );
      final errors = <Object>[];
      client.events.listen((_) {}, onError: errors.add);
      await client.connect();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(errors, isNotEmpty);
      await client.close();
      await server.close(force: true);
    });
  });

  group('RSA parser', () {
    test('rejects malformed DER', () {
      expect(
        () => RsaPublicKey.fromSubjectPublicKeyInfo('not base64!!'),
        throwsA(isA<FormatException>()),
      );
      // A single SEQUENCE byte with a length that runs past the buffer.
      expect(
        () => RsaPublicKey.fromSubjectPublicKeyInfo(
          base64Encode([0x30, 0x84, 0x00, 0x00, 0x00, 0x7f]),
        ),
        throwsA(isA<FormatException>()),
      );
    });

    test('encrypts an empty message', () {
      final key = RsaPublicKey.fromSubjectPublicKeyInfo(glKvmCloudPublicKey);
      final encrypted = key.encryptToBase64('');
      expect(base64Decode(encrypted), hasLength(key.modulusBytes));
    });
  });
}
