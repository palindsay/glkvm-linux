// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'dart:async';

import 'package:multicast_dns/multicast_dns.dart';

/// A service announcement found over mDNS.
class MdnsService {
  const MdnsService({
    required this.serviceType,
    required this.instance,
    required this.host,
    required this.port,
    this.txt = const {},
  });

  final String serviceType;
  final String instance;
  final String host;
  final int port;
  final Map<String, String> txt;

  @override
  String toString() => 'MdnsService($serviceType, $host:$port)';
}

/// Parses a DNS-SD TXT record payload (`key=value` pairs, newline separated).
Map<String, String> parseTxtRecord(String text) {
  final entries = <String, String>{};
  for (final line in text.split('\n')) {
    final index = line.indexOf('=');
    if (index <= 0) continue;
    entries[line.substring(0, index)] = line.substring(index + 1);
  }
  return entries;
}

/// Transport used by [MdnsBrowser].
///
/// The production implementation wraps `MDnsClient`; tests inject a fake so the
/// browse logic (PTR -> SRV -> A -> TXT, timeouts, partial failures) is covered
/// without multicast.
abstract class MdnsTransport {
  Future<void> start();

  Future<List<ResourceRecord>> lookup(ResourceRecordQuery query);

  void stop();
}

/// Real multicast transport.
class MulticastMdnsTransport implements MdnsTransport {
  final MDnsClient _client = MDnsClient();

  @override
  Future<void> start() => _client.start();

  @override
  Future<List<ResourceRecord>> lookup(ResourceRecordQuery query) =>
      _client.lookup(query).toList();

  @override
  void stop() => _client.stop();
}

/// Browses Bonjour/mDNS for kvmd-style services.
///
/// The device firmware ships Apple's `mdnsd` and answers for its hostname
/// (`glkvm.local` by default). It may or may not register an HTTP service, so
/// the browser looks for the generic `_http._tcp`/`_https._tcp` services plus
/// vendor and upstream-PiKVM specific names, and resolves each SRV target to an
/// address. Anything that resolves is then confirmed with `KvmdProbe` before it
/// is shown to the user.
class MdnsBrowser {
  MdnsBrowser({
    this.serviceTypes = const [
      '_https._tcp.local',
      '_http._tcp.local',
      '_glkvm._tcp.local',
      '_pikvm._tcp.local',
    ],
    this.hostnames = const ['glkvm.local', 'pikvm.local'],
    this.timeout = const Duration(seconds: 4),
    MdnsTransport Function()? transportFactory,
  }) : _transportFactory = transportFactory ?? MulticastMdnsTransport.new;

  final List<String> serviceTypes;
  final List<String> hostnames;
  final Duration timeout;
  final MdnsTransport Function() _transportFactory;

  /// Returns every service that resolved within [timeout]. Never throws: if
  /// multicast is unavailable (container, no route) the result is empty.
  Future<List<MdnsService>> browse() async {
    final transport = _transportFactory();
    final services = <MdnsService>[];
    final seen = <String>{};
    try {
      await transport.start();
    } on Exception {
      transport.stop();
      return const [];
    }
    try {
      final deadline = DateTime.now().add(timeout);
      for (final type in serviceTypes) {
        final remaining = deadline.difference(DateTime.now());
        if (remaining <= Duration.zero) break;
        try {
          final ptrs = await transport
              .lookup(ResourceRecordQuery.serverPointer(type))
              .timeout(remaining);
          for (final ptr in ptrs) {
            final afterPtr = deadline.difference(DateTime.now());
            if (afterPtr <= Duration.zero) break;
            // A PTR record names the service type and points at the instance
            // in `domainName`; SRV/TXT are looked up by instance.
            if (ptr is! PtrResourceRecord) continue;
            final instance = ptr.domainName;
            if (instance.isEmpty) continue;
            final srv = await transport
                .lookup(ResourceRecordQuery.service(instance))
                .timeout(afterPtr);
            if (srv.isEmpty) continue;
            final record = srv.first;
            if (record is! SrvResourceRecord) continue;
            final address = await _addressFor(
              transport,
              record.target,
              timeout: _remaining(deadline, const Duration(seconds: 2)),
            );
            if (address == null) continue;
            final txt = await _txtFor(
              transport,
              instance,
              timeout: _remaining(deadline, const Duration(seconds: 1)),
            );
            if (!seen.add('$address|${record.port}')) continue;
            services.add(
              MdnsService(
                serviceType: type,
                instance: instance,
                host: address,
                port: record.port,
                txt: txt,
              ),
            );
          }
        } on Exception {
          continue;
        }
      }
      // Hostnames are resolved even when no service is registered.
      for (final hostname in hostnames) {
        final remaining = deadline.difference(DateTime.now());
        if (remaining <= Duration.zero) break;
        try {
          final address = await _addressFor(
            transport,
            hostname,
            timeout: remaining,
          );
          if (address == null) continue;
          if (!seen.add('_host|$address')) continue;
          services.add(
            MdnsService(
              serviceType: '_host',
              instance: hostname,
              host: address,
              port: 443,
            ),
          );
        } on Exception {
          continue;
        }
      }
    } finally {
      transport.stop();
    }
    return services;
  }

  static Duration _remaining(DateTime deadline, Duration cap) {
    final left = deadline.difference(DateTime.now());
    return left < cap ? left : cap;
  }

  Future<String?> _addressFor(
    MdnsTransport transport,
    String host, {
    Duration timeout = const Duration(seconds: 2),
  }) async {
    if (host.isEmpty || timeout <= Duration.zero) return null;
    final records = await transport
        .lookup(ResourceRecordQuery.addressIPv4(host))
        .timeout(timeout);
    for (final record in records) {
      if (record is IPAddressResourceRecord) return record.address.address;
    }
    return null;
  }

  Future<Map<String, String>> _txtFor(
    MdnsTransport transport,
    String name, {
    Duration timeout = const Duration(seconds: 1),
  }) async {
    if (timeout <= Duration.zero) return const {};
    try {
      final records = await transport
          .lookup(ResourceRecordQuery.text(name))
          .timeout(timeout);
      for (final record in records) {
        if (record is TxtResourceRecord) return parseTxtRecord(record.text);
      }
      return const {};
    } on Exception {
      return const {};
    }
  }
}
