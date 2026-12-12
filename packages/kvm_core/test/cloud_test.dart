// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:kvm_core/kvm_core.dart';
import 'package:test/test.dart';

class _Recorded {
  _Recorded(this.method, this.path, this.query, this.headers, this.body);
  final String method;
  final String path;
  final Map<String, String> query;
  final HttpHeaders headers;
  final String body;
}

class FakeCloud {
  FakeCloud._(this._server, this.baseUri);
  final HttpServer _server;
  final Uri baseUri;
  final requests = <_Recorded>[];

  Map<String, dynamic> loginResponse = {
    'code': 0,
    'msg': 'ok',
    'info': 'account-token',
  };
  Map<String, dynamic> devicesResponse = {
    'code': 0,
    'msg': 'ok',
    'info': {
      'list': [
        {
          'id': 1,
          'mac': 'AA:BB:CC:DD:EE:FF',
          'ddns': 'abcd1234',
          'name': 'Office PC',
          'model': 'RM1',
          'version': '1.10.3',
          'online': true,
        },
      ],
    },
  };
  Map<String, dynamic> checkResponse = {
    'code': 0,
    'msg': 'ok',
    'info': 'final-token',
  };
  Map<String, dynamic> accessResponse = {
    'code': 0,
    'msg': 'ok',
    'info': {'url': 'https://abcd1234.relay.example/connect'},
  };

  /// When true, every response is plain text instead of JSON.
  bool breakJson = false;

  static Future<FakeCloud> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final fake = FakeCloud._(
      server,
      Uri.parse('http://127.0.0.1:${server.port}'),
    );
    server.listen((request) async {
      final body = await utf8.decoder.bind(request).join();
      fake.requests.add(
        _Recorded(
          request.method,
          request.uri.path,
          request.uri.queryParameters,
          request.headers,
          body,
        ),
      );
      Map<String, dynamic> payload;
      if (request.uri.path.endsWith('/auth/login')) {
        payload = fake.loginResponse;
      } else if (request.uri.path.contains('/v4/device')) {
        payload = fake.devicesResponse;
      } else if (request.uri.path.endsWith('/user/check')) {
        payload = fake.checkResponse;
      } else if (request.uri.path.endsWith('/device/access')) {
        payload = fake.accessResponse;
      } else {
        payload = {'code': -1, 'msg': 'unknown path', 'info': {}};
      }
      request.response.headers.contentType = ContentType.json;
      request.response.write(fake.breakJson ? 'not json' : jsonEncode(payload));
      await request.response.close();
    });
    return fake;
  }

  Future<void> close() => _server.close(force: true);
}

/// Extracts multipart fields from a recorded body.
Map<String, String> parseMultipart(String body, String contentType) {
  final boundary = RegExp(
    r'boundary=([^;]+)',
  ).firstMatch(contentType)!.group(1)!;
  final fields = <String, String>{};
  for (final part in body.split('--$boundary')) {
    final match = RegExp(
      r'name="([^"]+)"\r\n\r\n([\s\S]*?)\r\n$',
    ).firstMatch(part);
    if (match != null) fields[match.group(1)!] = match.group(2)!;
  }
  return fields;
}

void main() {
  late FakeCloud cloud;
  late GlCloudClient client;

  setUp(() async {
    cloud = await FakeCloud.start();
    client = GlCloudClient(baseUri: cloud.baseUri, deviceId: 'f' * 64);
  });

  tearDown(() async {
    client.close();
    await cloud.close();
  });

  test('login posts multipart fields with an RSA-encrypted password', () async {
    final token = await client.login('phil@example.com', 'hunter2');
    expect(token, 'account-token');
    final request = cloud.requests.single;
    expect(request.method, 'POST');
    expect(request.path, '/cloud-basic/cloud/v2/auth/login');
    final fields = parseMultipart(
      request.body,
      request.headers.value(HttpHeaders.contentTypeHeader)!,
    );
    expect(fields['name'], 'phil@example.com');
    expect(fields['loginType'], 'kvmDesktop');
    expect(fields['deviceId'], 'f' * 64);
    // 512-bit RSA ciphertext, base64-encoded by the vendor client too.
    expect(base64Decode(fields['password']!).length, 64);
    expect(fields['password'], isNot('hunter2'));
  });

  test('login errors surface the cloud code and message', () async {
    cloud.loginResponse = {
      'code': -2001,
      'msg': ' Incorrect Username Or Password.',
      'info': {},
    };
    await expectLater(
      client.login('phil@example.com', 'wrong'),
      throwsA(
        isA<GlCloudException>()
            .having((e) => e.code, 'code', -2001)
            .having(
              (e) => e.message,
              'message',
              contains('Incorrect Username Or Password'),
            ),
      ),
    );
    expect(client.token, isNull);
  });

  test('two-factor accounts surface a pending token and identity', () async {
    cloud.loginResponse = {
      'code': -2010,
      'msg': '{"email":"phil@example.com","username":"phil"}',
      'info': 'pending-token',
    };
    await expectLater(
      client.login('phil@example.com', 'pw'),
      throwsA(
        isA<CloudTwoFactorRequired>()
            .having((e) => e.pendingToken, 'pendingToken', 'pending-token')
            .having((e) => e.email, 'email', 'phil@example.com')
            .having((e) => e.username, 'username', 'phil'),
      ),
    );
  });

  test('two-factor with a non-JSON msg still carries the token', () async {
    cloud.loginResponse = {
      'code': -2010,
      'msg': 'verify required',
      'info': 'pending-token',
    };
    await expectLater(
      client.login('phil@example.com', 'pw'),
      throwsA(
        isA<CloudTwoFactorRequired>()
            .having((e) => e.pendingToken, 'pendingToken', 'pending-token')
            .having((e) => e.email, 'email', isNull),
      ),
    );
  });

  test('verifyTwoFactor posts the check body and stores the token', () async {
    cloud.checkResponse = {'code': 0, 'msg': 'ok', 'info': 'final-token'};
    final token = await client.verifyTwoFactor(
      pendingToken: 'pending-token',
      code: '123456',
      email: 'phil@example.com',
      username: 'phil',
    );
    expect(token, 'final-token');
    expect(client.token, 'final-token');
    final request = cloud.requests.last;
    expect(request.path, '/cloud-basic/cloud/v2/user/check');
    final body = jsonDecode(request.body) as Map<String, dynamic>;
    expect(body['token'], 'pending-token');
    expect(body['code'], '123456');
    expect(body['email'], 'phil@example.com');
    expect(body['phone'], '');
    expect(body['flag'], isTrue);
    expect(body['loginDevice'], 'app');
    expect((body['deviceInfo'] as Map)['name'], isNotEmpty);
  });

  test(
    'verifyTwoFactor rejects a non-six-digit code without a request',
    () async {
      final before = cloud.requests.length;
      await expectLater(
        client.verifyTwoFactor(
          pendingToken: 'pending-token',
          code: '12',
          email: 'phil@example.com',
        ),
        throwsA(isA<GlCloudException>()),
      );
      expect(cloud.requests.length, before);
    },
  );

  test('verifyTwoFactor fails when no token is returned', () async {
    cloud.checkResponse = {'code': 0, 'msg': 'ok', 'info': {}};
    await expectLater(
      client.verifyTwoFactor(
        pendingToken: 'pending-token',
        code: '123456',
        email: 'phil@example.com',
      ),
      throwsA(isA<GlCloudException>()),
    );
  });

  test(
    'device list is parsed and authenticated with the token header',
    () async {
      await client.login('phil@example.com', 'pw');
      final devices = await client.devices();
      expect(devices, hasLength(1));
      final device = devices.single;
      expect(device.mac, 'AA:BB:CC:DD:EE:FF');
      expect(device.ddns, 'abcd1234');
      expect(device.name, 'Office PC');
      expect(device.model, 'RM1');
      expect(device.online, isTrue);
      final request = cloud.requests.last;
      expect(request.path, '/sdwan/m-kvm/v4/device');
      expect(request.headers.value('token'), 'account-token');
    },
  );

  test('device list tolerates alternative envelope shapes', () async {
    await client.login('phil@example.com', 'pw');
    cloud.devicesResponse = {
      'code': 0,
      'info': {
        'data': {
          'records': [
            {'deviceId': 'x', 'macAddress': '11:22', 'deviceName': 'Lab'},
          ],
        },
      },
    };
    final devices = await client.devices();
    expect(devices.single.id, 'x');
    expect(devices.single.mac, '11:22');
    expect(devices.single.name, 'Lab');
  });

  test('empty or unexpected list shapes yield an empty list', () async {
    await client.login('phil@example.com', 'pw');
    cloud.devicesResponse = {'code': 0, 'info': {}};
    expect(await client.devices(), isEmpty);
  });

  test('remote URL resolves from the access endpoint', () async {
    await client.login('phil@example.com', 'pw');
    final uri = await client.remoteUrl(mac: 'AA:BB', ddns: 'abcd1234');
    expect(uri.toString(), 'https://abcd1234.relay.example/connect');
    final request = cloud.requests.last;
    expect(request.path, '/sdwan/m-kvm/device/access');
    expect(request.query['mac'], 'AA:BB');
    expect(request.query['ddns'], 'abcd1234');
  });

  test('missing relay URL is an error', () async {
    await client.login('phil@example.com', 'pw');
    cloud.accessResponse = {'code': 0, 'info': {}};
    await expectLater(
      client.remoteUrl(mac: 'AA', ddns: 'x'),
      throwsA(isA<GlCloudException>()),
    );
  });

  test('non-JSON responses are reported as cloud errors', () async {
    cloud.breakJson = true;
    await expectLater(client.login('a', 'b'), throwsA(isA<GlCloudException>()));
  });
}
