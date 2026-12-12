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

/// Browses Bonjour/mDNS for kvmd-style services.
///
/// The device firmware ships Apple's `mdnsd` and answers for its hostname
/// (`glkvm.local` by default). It may or may not register an HTTP service, so
/// the browser looks for the generic `_http._tcp`/`_https._tcp` services plus
/// vendor and upstream-PiKVM specific names, and resolves each SRV target to an
/// address. Anything that resolves is then confirmed with [KvmdProbe] before it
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
  });

  final List<String> serviceTypes;
  final List<String> hostnames;
  final Duration timeout;

  /// Returns every service that resolved within [timeout]. Never throws: if
  /// multicast is unavailable (container, no route) the result is empty.
  Future<List<MdnsService>> browse() async {
    final client = MDnsClient();
    final services = <MdnsService>[];
    try {
      await client.start();
    } on Exception {
      return const [];
    }
    try {
      final deadline = DateTime.now().add(timeout);
      for (final type in serviceTypes) {
        final remaining = deadline.difference(DateTime.now());
        if (remaining <= Duration.zero) break;
        try {
          final ptrs = await client
              .lookup(ResourceRecordQuery.serverPointer(type))
              .toList()
              .timeout(remaining);
          for (final ptr in ptrs) {
            final srv = await client
                .lookup(ResourceRecordQuery.service(ptr.name))
                .toList()
                .timeout(const Duration(seconds: 2));
            if (srv.isEmpty) continue;
            final record = srv.first as SrvResourceRecord;
            final address = await _addressFor(client, record.target);
            if (address == null) continue;
            final txt = await _txtFor(client, ptr.name);
            services.add(
              MdnsService(
                serviceType: type,
                instance: ptr.name,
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
            client,
            hostname,
            timeout: remaining,
          );
          if (address == null) continue;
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
      client.stop();
    }
    return services;
  }

  Future<String?> _addressFor(
    MDnsClient client,
    String host, {
    Duration timeout = const Duration(seconds: 2),
  }) async {
    if (host.isEmpty) return null;
    final records = await client
        .lookup(ResourceRecordQuery.addressIPv4(host))
        .toList()
        .timeout(timeout);
    if (records.isEmpty) return null;
    final address = records.first as IPAddressResourceRecord;
    return address.address.address;
  }

  Future<Map<String, String>> _txtFor(MDnsClient client, String name) async {
    try {
      final records = await client
          .lookup(ResourceRecordQuery.text(name))
          .toList()
          .timeout(const Duration(seconds: 1));
      if (records.isEmpty) return const {};
      final txt = records.first as TxtResourceRecord;
      return parseTxtRecord(txt.text);
    } on Exception {
      return const {};
    }
  }
}
