// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'dart:io';

import 'package:kvm_core/kvm_core.dart';
import 'package:multicast_dns/multicast_dns.dart';
import 'package:test/test.dart';

/// In-memory mDNS responder: maps a query kind to canned records.
class FakeTransport implements MdnsTransport {
  FakeTransport({
    this.ptr = const {},
    this.srv = const {},
    this.address = const {},
    this.txt = const {},
    this.failStart = false,
  });

  final Map<String, List<PtrResourceRecord>> ptr;
  final Map<String, List<ResourceRecord>> srv;
  final Map<String, List<ResourceRecord>> address;
  final Map<String, List<ResourceRecord>> txt;
  final bool failStart;

  bool started = false;
  bool stopped = false;
  int lookups = 0;

  @override
  Future<void> start() async {
    if (failStart) throw const SocketException('no multicast');
    started = true;
  }

  @override
  Future<List<ResourceRecord>> lookup(ResourceRecordQuery query) async {
    lookups++;
    switch (query.resourceRecordType) {
      case ResourceRecordType.serverPointer:
        return ptr[query.fullyQualifiedName] ?? const [];
      case ResourceRecordType.service:
        return srv[query.fullyQualifiedName] ?? const [];
      case ResourceRecordType.addressIPv4:
        return address[query.fullyQualifiedName] ?? const [];
      case ResourceRecordType.text:
        return txt[query.fullyQualifiedName] ?? const [];
      default:
        return const [];
    }
  }

  @override
  void stop() => stopped = true;
}

PtrResourceRecord _ptr(String service, String instance) =>
    PtrResourceRecord(service, 0, domainName: instance);

SrvResourceRecord _srv(String instance, String target, int port) =>
    SrvResourceRecord(
      instance,
      0,
      target: target,
      port: port,
      priority: 0,
      weight: 0,
    );

IPAddressResourceRecord _a(String host, String ip) =>
    IPAddressResourceRecord(host, 0, address: InternetAddress(ip));

TxtResourceRecord _txt(String name, String text) =>
    TxtResourceRecord(name, 0, text: text);

void main() {
  group('parseTxtRecord', () {
    test('parses key/value lines and ignores junk', () {
      final txt = parseTxtRecord('model=RM1\nfw=1.10.3\n\njunk\n=x');
      expect(txt, {'model': 'RM1', 'fw': '1.10.3'});
      expect(parseTxtRecord(''), isEmpty);
    });
  });

  group('MdnsBrowser', () {
    test('resolves service PTR, SRV, address and TXT', () async {
      final transport = FakeTransport(
        ptr: {
          '_https._tcp.local': [
            _ptr('_https._tcp.local', 'GLKVM._https._tcp.local'),
          ],
        },
        srv: {
          'GLKVM._https._tcp.local': [
            _srv('GLKVM._https._tcp.local', 'glkvm.local', 443),
          ],
        },
        address: {
          'glkvm.local': [_a('glkvm.local', '192.168.8.50')],
        },
        txt: {
          'GLKVM._https._tcp.local': [
            _txt('GLKVM._https._tcp.local', 'model=RM1\nfw=1.10.3'),
          ],
        },
      );
      final services = await MdnsBrowser(
        serviceTypes: const ['_https._tcp.local'],
        hostnames: const [],
        timeout: const Duration(seconds: 2),
        transportFactory: () => transport,
      ).browse();

      expect(services, hasLength(1));
      expect(services.single.host, '192.168.8.50');
      expect(services.single.port, 443);
      expect(services.single.serviceType, '_https._tcp.local');
      expect(services.single.txt['model'], 'RM1');
      expect(transport.stopped, isTrue);
    });

    test('resolves bare hostnames when no service is registered', () async {
      final transport = FakeTransport(
        address: {
          'glkvm.local': [_a('glkvm.local', '10.0.0.9')],
        },
      );
      final services = await MdnsBrowser(
        serviceTypes: const [],
        timeout: const Duration(seconds: 2),
        transportFactory: () => transport,
      ).browse();
      expect(services, hasLength(1));
      expect(services.single.serviceType, '_host');
      expect(services.single.host, '10.0.0.9');
      expect(services.single.port, 443);
    });

    test('returns empty when multicast cannot start', () async {
      final transport = FakeTransport(failStart: true);
      final services = await MdnsBrowser(
        transportFactory: () => transport,
      ).browse();
      expect(services, isEmpty);
      expect(transport.stopped, isTrue);
    });

    test('skips services whose SRV record is missing', () async {
      final transport = FakeTransport(
        ptr: {
          '_https._tcp.local': [
            _ptr('_https._tcp.local', 'A._https._tcp.local'),
            _ptr('_https._tcp.local', 'B._https._tcp.local'),
          ],
        },
        srv: {
          'B._https._tcp.local': [_srv('B._https._tcp.local', 'b.local', 8443)],
        },
        address: {
          'b.local': [_a('b.local', '10.0.0.2')],
        },
      );
      final services = await MdnsBrowser(
        serviceTypes: const ['_https._tcp.local'],
        hostnames: const [],
        transportFactory: () => transport,
      ).browse();
      expect(services, hasLength(1));
      expect(services.single.port, 8443);
    });

    test('skips a service whose target does not resolve', () async {
      final transport = FakeTransport(
        ptr: {
          '_https._tcp.local': [
            _ptr('_https._tcp.local', 'C._https._tcp.local'),
          ],
        },
        srv: {
          'C._https._tcp.local': [
            _srv('C._https._tcp.local', 'missing.local', 443),
          ],
        },
      );
      final services = await MdnsBrowser(
        serviceTypes: const ['_https._tcp.local'],
        hostnames: const [],
        transportFactory: () => transport,
      ).browse();
      expect(services, isEmpty);
    });

    test('deduplicates the same host and port across service types', () async {
      final transport = FakeTransport(
        ptr: {
          '_https._tcp.local': [
            _ptr('_https._tcp.local', 'GLKVM._https._tcp.local'),
          ],
          '_glkvm._tcp.local': [
            _ptr('_glkvm._tcp.local', 'GLKVM._glkvm._tcp.local'),
          ],
        },
        srv: {
          'GLKVM._https._tcp.local': [
            _srv('GLKVM._https._tcp.local', 'glkvm.local', 443),
          ],
          'GLKVM._glkvm._tcp.local': [
            _srv('GLKVM._glkvm._tcp.local', 'glkvm.local', 443),
          ],
        },
        address: {
          'glkvm.local': [_a('glkvm.local', '10.0.0.5')],
        },
      );
      final services = await MdnsBrowser(
        serviceTypes: const ['_https._tcp.local', '_glkvm._tcp.local'],
        hostnames: const [],
        transportFactory: () => transport,
      ).browse();
      expect(services, hasLength(1));
    });

    test('ignores a non-SRV record and a non-address record', () async {
      final transport = FakeTransport(
        ptr: {
          '_https._tcp.local': [
            _ptr('_https._tcp.local', 'GLKVM._https._tcp.local'),
          ],
        },
        srv: {
          'GLKVM._https._tcp.local': [
            _txt('GLKVM._https._tcp.local', 'not-srv'),
          ],
        },
      );
      final services = await MdnsBrowser(
        serviceTypes: const ['_https._tcp.local'],
        hostnames: const [],
        transportFactory: () => transport,
      ).browse();
      expect(services, isEmpty);
    });

    test('survives a lookup that throws', () async {
      final transport = _ThrowingTransport();
      final services = await MdnsBrowser(
        serviceTypes: const ['_https._tcp.local'],
        hostnames: const ['glkvm.local'],
        transportFactory: () => transport,
      ).browse();
      expect(services, isEmpty);
      expect(transport.stopped, isTrue);
    });
  });
}

/// Fails every lookup after a successful start.
class _ThrowingTransport extends FakeTransport {
  _ThrowingTransport() : super();

  @override
  Future<List<ResourceRecord>> lookup(ResourceRecordQuery query) async {
    throw const SocketException('lookup failed');
  }
}
