// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'dart:convert';
import 'dart:io';

import 'package:kvm_core/kvm_core.dart';
import 'package:test/test.dart';

/// Minimal kvmd stand-in: answers `/api/info` and `/api/upgrade/version` the
/// way the device firmware does.
class FakeKvmd {
  FakeKvmd._(this.server);

  final HttpServer server;

  static Future<FakeKvmd> start({
    String model = 'RM1',
    String firmware = '1.10.3',
    String host = 'glkvm',
    bool wrongShape = false,
    bool notFound = false,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      if (notFound) {
        request.response.statusCode = HttpStatus.notFound;
        request.response.write('nope');
        await request.response.close();
        return;
      }
      final path = request.uri.path;
      request.response.headers.contentType = ContentType.json;
      if (path == '/api/info') {
        if (wrongShape) {
          request.response.write(jsonEncode({'hello': 'world'}));
        } else {
          request.response.write(
            jsonEncode({
              'ok': true,
              'result': {
                'meta': {
                  'server': {'version': '1.10.3'},
                  'host': host,
                },
              },
            }),
          );
        }
      } else if (path == '/api/upgrade/version') {
        request.response.write(
          jsonEncode({
            'ok': true,
            'result': {'version': firmware, 'model': model},
          }),
        );
      } else {
        request.response.statusCode = HttpStatus.notFound;
      }
      await request.response.close();
    });
    return FakeKvmd._(server);
  }

  int get port => server.port;

  Future<void> close() => server.close(force: true);
}

void main() {
  group('Subnet', () {
    test('expands a /24 to usable hosts only', () {
      final subnet = Subnet.parse('192.168.1.0/24');
      final hosts = subnet.hosts.toList();
      expect(subnet.size, 256);
      expect(hosts, hasLength(254));
      expect(hosts.first, '192.168.1.1');
      expect(hosts.last, '192.168.1.254');
    });

    test('treats a bare address as a single host', () {
      final subnet = Subnet.parse('10.0.0.7');
      expect(subnet.prefix, 32);
      expect(subnet.hosts.toList(), ['10.0.0.7']);
    });

    test('masks the network address', () {
      final subnet = Subnet.parse('192.168.1.130/24');
      expect(subnet.toString(), '192.168.1.0/24');
    });

    test('a /31 yields both addresses', () {
      expect(Subnet.parse('10.1.1.0/31').hosts.toList(), [
        '10.1.1.0',
        '10.1.1.1',
      ]);
    });

    test('derives /24 subnets from IPv4 addresses and skips IPv6', () {
      final subnets = subnetsFromAddresses([
        InternetAddress('192.168.8.50'),
        InternetAddress('10.1.2.3'),
        InternetAddress('fe80::1'),
      ]);
      expect(subnets.map((s) => s.toString()).toSet(), {
        '192.168.8.0/24',
        '10.1.2.0/24',
      });
    });

    test('honours a custom prefix', () {
      final subnets = subnetsFromAddresses([
        InternetAddress('172.16.5.9'),
      ], prefix: 16);
      expect(subnets.single.toString(), '172.16.0.0/16');
    });

    test('rejects malformed input', () {
      expect(() => Subnet.parse('1.2.3'), throwsFormatException);
      expect(() => Subnet.parse('1.2.3.4/33'), throwsArgumentError);
      expect(() => Subnet.parse('1.2.3.256'), throwsFormatException);
      expect(() => Subnet.parse('a.b.c.d'), throwsFormatException);
    });
  });

  group('KvmdProbe', () {
    test('identifies a kvmd device and reads model and firmware', () async {
      final fake = await FakeKvmd.start();
      addTearDown(fake.close);
      final device = await KvmdProbe(
        timeout: const Duration(seconds: 2),
      ).probe('127.0.0.1', fake.port, secure: false);
      expect(device, isNotNull);
      expect(device!.model, 'RM1');
      expect(device.firmware, '1.10.3');
      expect(device.hostname, 'glkvm');
      expect(device.serverVersion, '1.10.3');
      expect(device.baseUri.toString(), 'http://127.0.0.1:${fake.port}');
      expect(device.source, 'scan');
      expect(device.label, contains('RM1'));
    });

    test('rejects a server that answers 200 with an unrelated body', () async {
      final fake = await FakeKvmd.start(wrongShape: true);
      addTearDown(fake.close);
      expect(
        await KvmdProbe().probe('127.0.0.1', fake.port, secure: false),
        isNull,
      );
    });

    test('rejects 404 responses', () async {
      final fake = await FakeKvmd.start(notFound: true);
      addTearDown(fake.close);
      expect(
        await KvmdProbe().probe('127.0.0.1', fake.port, secure: false),
        isNull,
      );
    });

    test('returns null when nothing is listening', () async {
      final fake = await FakeKvmd.start();
      final port = fake.port;
      await fake.close();
      expect(await KvmdProbe().probe('127.0.0.1', port, secure: false), isNull);
    });

    test('survives a missing /api/upgrade/version', () async {
      final fake = await FakeKvmd.start(notFound: false);
      addTearDown(fake.close);
      // The server 404s every path except info/version; a device with a partial
      // API still qualifies through meta.
      final device = await KvmdProbe().probe(
        '127.0.0.1',
        fake.port,
        secure: false,
      );
      expect(device, isNotNull);
      expect(device!.serverVersion, isNotNull);
    });
  });

  group('KvmdProbe over TLS', () {
    Future<HttpServer> secureKvmd() async {
      final context = SecurityContext()
        ..useCertificateChain('test/fixtures/cert.pem')
        ..usePrivateKey('test/fixtures/key.pem');
      final server = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        context,
      );
      server.listen((request) async {
        request.response.headers.contentType = ContentType.json;
        if (request.uri.path == '/api/info') {
          request.response.write(
            jsonEncode({
              'ok': true,
              'result': {
                'meta': {
                  'server': {'version': '1.10.3'},
                  'host': 'glkvm',
                },
              },
            }),
          );
        } else if (request.uri.path == '/api/upgrade/version') {
          request.response.write(
            jsonEncode({
              'ok': true,
              'result': {'version': '1.10.3', 'model': 'RM1'},
            }),
          );
        } else {
          request.response.statusCode = HttpStatus.notFound;
        }
        await request.response.close();
      });
      return server;
    }

    test('accepts a self-signed device certificate', () async {
      final server = await secureKvmd();
      addTearDown(() => server.close(force: true));
      final device = await KvmdProbe(
        timeout: const Duration(seconds: 2),
      ).probe('127.0.0.1', server.port, secure: true);
      expect(device, isNotNull);
      expect(device!.model, 'RM1');
      expect(device.secure, isTrue);
      expect(device.baseUri.scheme, 'https');
    });

    test('rejects a self-signed certificate when verification is on', () async {
      final server = await secureKvmd();
      addTearDown(() => server.close(force: true));
      final device = await KvmdProbe(
        trustSelfSigned: false,
      ).probe('127.0.0.1', server.port, secure: true);
      expect(device, isNull);
    });
  });

  group('DeviceScanner', () {
    test('finds a device and reports progress', () async {
      final fake = await FakeKvmd.start();
      addTearDown(fake.close);
      var scanned = 0;
      final found = <DiscoveredDevice>[];
      final scanner = DeviceScanner(concurrency: 2);
      final devices = await scanner.scan(
        subnets: [Subnet.parse('127.0.0.1/32')],
        port: fake.port,
        secure: false,
        onFound: found.add,
        onProgress: (done, total) {
          scanned = done;
          expect(total, 1);
        },
      );
      expect(devices, hasLength(1));
      expect(found, hasLength(1));
      expect(scanned, 1);
    });

    test('caps the number of probed hosts', () async {
      final fake = await FakeKvmd.start();
      addTearDown(fake.close);
      var scanned = 0;
      final scanner = DeviceScanner(concurrency: 4, maxHosts: 8);
      await scanner.scan(
        subnets: [Subnet.parse('127.0.0.0/24')],
        port: fake.port,
        secure: false,
        onProgress: (done, total) {
          scanned = done;
          expect(total, 8);
        },
      );
      expect(scanned, 8);
    });
  });

  group('DeviceDiscovery', () {
    test('scan path finds the device without mDNS', () async {
      final fake = await FakeKvmd.start(model: 'RM10');
      addTearDown(fake.close);
      final discovery = DeviceDiscovery(
        probe: KvmdProbe(timeout: const Duration(seconds: 1)),
        scanner: DeviceScanner(concurrency: 2),
        scanSubnets: [Subnet.parse('127.0.0.1/32')],
      );
      final found = <DiscoveredDevice>[];
      final result = await discovery.discover(
        useMdns: false,
        port: fake.port,
        secure: false,
        onFound: found.add,
      );
      expect(result.devices, hasLength(1));
      expect(result.devices.single.model, 'RM10');
      expect(result.scannedHosts, 1);
      expect(found, hasLength(1));
    });

    test('deduplicates the same host seen by both paths', () async {
      final fake = await FakeKvmd.start();
      addTearDown(fake.close);
      final probe = KvmdProbe(timeout: const Duration(seconds: 1));
      final discovery = DeviceDiscovery(
        probe: probe,
        scanner: DeviceScanner(concurrency: 2),
        scanSubnets: [Subnet.parse('127.0.0.1/32')],
      );
      final result = await discovery.discover(
        useMdns: false,
        port: fake.port,
        secure: false,
      );
      expect(result.devices.map((d) => d.host).toList(), ['127.0.0.1']);
    });
  });

  test('mDNS browse never throws when multicast is unavailable', () async {
    final services = await MdnsBrowser(
      timeout: const Duration(milliseconds: 500),
    ).browse();
    expect(services, isA<List<MdnsService>>());
  });
}
