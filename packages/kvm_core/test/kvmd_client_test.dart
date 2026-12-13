// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'dart:async';

import 'package:kvm_core/kvm_core.dart';
import 'package:test/test.dart';

import 'fake_kvmd_server.dart';

void main() {
  late FakeKvmdServer server;
  late KvmdClient client;

  setUp(() async {
    server = await FakeKvmdServer.start();
    client = KvmdClient(server.baseUri, allowSelfSigned: true);
  });

  tearDown(() async {
    client.close();
    await server.close();
  });

  test('login sends a form body and stores the token', () async {
    final auth = await client.login('admin', 'secret');
    expect(auth.token, 'tok123');
    final request = server.requests.single;
    expect(request.method, 'POST');
    expect(request.path, '/api/auth/login');
    expect(request.body, contains('user=admin'));
    expect(request.body, contains('passwd=secret'));
    expect(request.body, contains('expire=0'));
  });

  test('login failure surfaces the device error', () async {
    await expectLater(
      client.login('admin', 'wrong'),
      throwsA(
        isA<KvmdException>().having(
          (e) => e.message,
          'message',
          contains('Invalid credentials'),
        ),
      ),
    );
    expect(client.token, isNull);
  });

  test('authenticated calls carry cookie, header and query token', () async {
    await client.login('admin', 'secret');
    expect(await client.isAuthenticated(), isTrue);
    final check = server.requests.last;
    expect(check.query['auth_token'], 'tok123');
    expect(check.headers.value('cookie'), 'auth_token=tok123');
    expect(check.headers.value('token'), 'tok123');
  });

  test('parses device info', () async {
    await client.login('admin', 'secret');
    final info = await client.getInfo();
    expect(info.model, 'RM1');
    expect(info.serverVersion, '1.10.3');
    expect(info.resolution, '1920x1080');
    expect(info.sourceOnline, isTrue);
    expect(info.hasAbsoluteMouse, isTrue);
  });

  test('ATX click and power use query parameters', () async {
    await client.login('admin', 'secret');
    await client.atxClick('power_long');
    expect(server.requests.last.query['button'], 'power_long');
    await client.atxPower('off_hard');
    expect(server.requests.last.query['action'], 'off_hard');
    expect(server.requests.last.path, '/api/atx/power');
  });

  test('streamer and HID params are stringified into the query', () async {
    await client.login('admin', 'secret');
    await client.setStreamerParams({'video_format': 1});
    expect(server.requests.last.query['video_format'], '1');
    await client.setHidParams({'keymap': 'en-us', 'mouse_output': 'absolute'});
    expect(server.requests.last.query['keymap'], 'en-us');
    expect(server.requests.last.query['mouse_output'], 'absolute');
  });

  test('MSD helpers build the documented queries', () async {
    await client.login('admin', 'secret');
    await client.setMsdConnected(true);
    expect(server.requests.last.query['connected'], '1');
    await client.msdWriteRemote('https://example.com/x.iso');
    expect(server.requests.last.query['url'], 'https://example.com/x.iso');
  });

  test('MSD state parses images, drive and free space', () async {
    await client.login('admin', 'secret');
    final msd = await client.getMsdState();
    expect(msd.enabled, isTrue);
    expect(msd.online, isTrue);
    expect(msd.image, 'debian.iso');
    expect(msd.cdrom, isTrue);
    expect(msd.rw, isFalse);
    expect(msd.connected, isTrue);
    expect(msd.images, ['debian.iso', 'tools.img']);
    expect(msd.free, 4294967296);
    expect(msd.toString(), contains('debian.iso'));
  });

  test(
    'MSD set_params, enable and remove build the documented queries',
    () async {
      await client.login('admin', 'secret');
      await client.setMsdParams(image: 'debian.iso', cdrom: false, rw: true);
      final params = server.requests.last;
      expect(params.path, '/api/msd/set_params');
      expect(params.query['image'], 'debian.iso');
      expect(params.query['cdrom'], '0');
      expect(params.query['rw'], '1');

      await client.setMsdParams();
      expect(server.requests.last.query.keys, ['auth_token']);

      await client.setMsdEnabled(false);
      expect(server.requests.last.query['enabled'], '0');

      await client.msdRemove('tools.img');
      expect(server.requests.last.path, '/api/msd/remove');
      expect(server.requests.last.query['image'], 'tools.img');
    },
  );

  test('snapshot returns raw JPEG bytes', () async {
    await client.login('admin', 'secret');
    final bytes = await client.snapshot();
    expect(bytes, [0xff, 0xd8, 0xff, 0xe0]);
  });

  test('malformed JSON is reported as a KvmdException', () async {
    server.breakInfo = true;
    await expectLater(client.getInfo(), throwsA(isA<KvmdException>()));
  });

  test('ws URIs derive from the base URI and carry the token', () async {
    await client.login('admin', 'secret');
    expect(client.wsUri.path, '/api/ws');
    expect(client.wsUri.scheme, 'ws');
    expect(client.wsUri.queryParameters['auth_token'], 'tok123');
    expect(client.janusWsUri.path, '/janus/ws');
    expect(client.janusWsUri.queryParameters['auth_token'], 'tok123');
  });

  test('https base maps to wss URIs', () {
    final secure = KvmdClient(Uri.parse('https://192.168.1.50'));
    expect(secure.wsUri.scheme, 'wss');
    expect(secure.janusWsUri.scheme, 'wss');
    expect(secure.wsUri.host, '192.168.1.50');
    secure.close();
  });

  test('info tolerates missing sections', () {
    final info = KvmdInfo.fromJson({'meta': null});
    expect(info.model, isNull);
    expect(info.resolution, isNull);
    expect(info.sourceOnline, isFalse);
    expect(info.hasAbsoluteMouse, isFalse);
  });

  test('model parsing for state payloads', () {
    final atx = AtxState.fromJson({
      'enabled': true,
      'busy': false,
      'leds': {'power': true},
    });
    expect(atx.isOn, isTrue);
    final hid = HidState.fromJson({
      'online': true,
      'busy': false,
      'keyboard': {'online': true, 'connected': true},
      'mouse': {'online': true, 'absolute': true},
    });
    expect(hid.usable, isTrue);
    expect(hid.absoluteMouse, isTrue);
    final streamer = StreamerState.fromJson({
      'source': {
        'online': true,
        'resolution': {'width': 1280, 'height': 720},
      },
      'streamer': {'fps': 30.0},
    });
    expect(streamer.width, 1280);
    expect(streamer.fps, 30.0);
    expect(const HidState(online: true, busy: true).usable, isFalse);
  });

  test('uploadMsdImage streams the bytes and checks the envelope', () async {
    final client = KvmdClient(server.baseUri);
    await client.login('admin', 'secret');
    await client.uploadMsdImage('tools.iso', [0, 1, 2, 255]);
    final request = server.requests.last;
    expect(request.path, '/api/msd/write');
    expect(request.query['image'], 'tools.iso');
    expect(request.bytes, [0, 1, 2, 255]);
  });

  test('snapshotText asks for OCR and returns the recognized text', () async {
    final client = KvmdClient(server.baseUri);
    await client.login('admin', 'secret');
    final text = await client.snapshotText(langs: 'eng', left: 10, top: 20);
    expect(text, 'BIOS Setup Utility');
    final request = server.requests.last;
    expect(request.query['ocr'], '1');
    expect(request.query['ocr_langs'], 'eng');
    expect(request.query['ocr_left'], '10');
  });

  test('readMsdImage downloads the stored image bytes', () async {
    final client = KvmdClient(server.baseUri);
    await client.login('admin', 'secret');
    expect(await client.readMsdImage('debian.iso'), [1, 2, 3, 4]);
    expect(server.requests.last.query['image'], 'debian.iso');
  });

  test('uploadMsdImageStream reports progress', () async {
    final client = KvmdClient(server.baseUri);
    await client.login('admin', 'secret');
    final progress = <int>[];
    await client.uploadMsdImageStream(
      'tools.iso',
      Stream.fromIterable([
        [1, 2, 3],
        [4, 5],
      ]),
      contentLength: 5,
      onProgress: (sent, total) => progress.add(sent),
    );
    expect(progress, [3, 5]);
    expect(server.requests.last.bytes, [1, 2, 3, 4, 5]);
    expect(server.requests.last.query['image'], 'tools.iso');
  });

  test('uploadMsdImageStream stops when cancelled', () async {
    final client = KvmdClient(server.baseUri);
    await client.login('admin', 'secret');
    var cancelled = false;
    final controller = StreamController<List<int>>();
    controller.add([1, 2, 3]);
    Future<void>.delayed(const Duration(milliseconds: 10), () {
      cancelled = true;
      controller.add([4, 5, 6]);
      controller.close();
    }).ignore();
    await expectLater(
      client.uploadMsdImageStream(
        'tools.iso',
        controller.stream,
        isCancelled: () => cancelled,
      ),
      throwsA(isA<MsdUploadCancelled>()),
    );
  });
}
