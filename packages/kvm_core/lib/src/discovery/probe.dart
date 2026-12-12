// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'subnet.dart';

/// A kvmd device found on the local network.
class DiscoveredDevice {
  const DiscoveredDevice({
    required this.host,
    required this.port,
    required this.secure,
    this.model,
    this.firmware,
    this.hostname,
    this.serverVersion,
    this.rtt,
    this.source = 'scan',
  });

  final String host;
  final int port;
  final bool secure;

  /// Hardware model reported by `/api/upgrade/version`, e.g. `RM1`.
  final String? model;

  /// Firmware version, when the device reports it.
  final String? firmware;

  /// Device hostname from `/api/info` `meta.host`, when present.
  final String? hostname;

  /// kvmd server version from `meta.server`.
  final String? serverVersion;

  /// Round-trip time of the discovery probe.
  final Duration? rtt;

  /// How the device was found: `mdns` or `scan`.
  final String source;

  Uri get baseUri => Uri.parse('${secure ? 'https' : 'http'}://$host:$port');

  /// Human-readable label for device pickers.
  String get label {
    final name = hostname ?? host;
    final hardware = model == null ? 'GLKVM' : 'GLKVM $model';
    return firmware == null
        ? '$hardware · $name'
        : '$hardware · $name · $firmware';
  }

  @override
  String toString() => 'DiscoveredDevice($label, $baseUri, $source)';
}

/// Probes a host for the kvmd HTTP API.
///
/// The device serves a self-signed certificate, and `/api/info` answers without
/// a token, so a probe is a plain GET plus a shape check. A host that answers
/// with `{"ok": true, "result": {...meta...}}` is a kvmd device; anything else
/// (a router, a NAS, an unrelated web server) is rejected.
class KvmdProbe {
  KvmdProbe({
    this.timeout = const Duration(seconds: 2),
    this.trustSelfSigned = true,
  });

  final Duration timeout;

  /// Device certificates are self-signed; verification is done by the user's
  /// first real login, not by the probe.
  final bool trustSelfSigned;

  HttpClient _client() {
    final client = HttpClient()
      ..connectionTimeout = timeout
      ..idleTimeout = const Duration(seconds: 5);
    if (trustSelfSigned) {
      client.badCertificateCallback = (cert, host, port) => true;
    }
    return client;
  }

  /// Returns a [DiscoveredDevice] when [host]:[port] speaks kvmd, else null.
  Future<DiscoveredDevice?> probe(
    String host,
    int port, {
    bool secure = true,
    String source = 'scan',
  }) async {
    final client = _client();
    final watch = Stopwatch()..start();
    try {
      final info = await _getJson(
        client,
        host,
        port,
        secure,
        '/api/info?fields=meta',
      );
      if (info == null) return null;
      final result = info['result'];
      if (info['ok'] != true || result is! Map) return null;
      final meta = result['meta'];
      if (meta is! Map) return null;
      final server = meta['server'];
      final hostname = meta['host'];
      if (server is! Map && hostname is! String) return null;

      // Model and firmware are best-effort: a 404 here does not disqualify a
      // device, it just means the label is less specific.
      String? model;
      String? firmware;
      try {
        final version = await _getJson(
          client,
          host,
          port,
          secure,
          '/api/upgrade/version',
        );
        final versionResult = version?['result'];
        if (versionResult is Map) {
          model = versionResult['model'] as String?;
          firmware = versionResult['version'] as String?;
        }
      } on Exception {
        // Ignored: optional endpoint.
      }
      watch.stop();
      return DiscoveredDevice(
        host: host,
        port: port,
        secure: secure,
        model: model,
        firmware: firmware,
        hostname: hostname is String ? hostname : null,
        serverVersion: server is Map ? server['version'] as String? : null,
        rtt: watch.elapsed,
        source: source,
      );
    } on Exception {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  Future<Map<String, dynamic>?> _getJson(
    HttpClient client,
    String host,
    int port,
    bool secure,
    String path,
  ) async {
    final scheme = secure ? 'https' : 'http';
    final request = await client
        .getUrl(Uri.parse('$scheme://$host:$port$path'))
        .timeout(timeout);
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    final response = await request.close().timeout(timeout);
    if (response.statusCode != 200) {
      await response.drain<void>();
      return null;
    }
    final body = await response.transform(utf8.decoder).join().timeout(timeout);
    final decoded = jsonDecode(body);
    return decoded is Map<String, dynamic> ? decoded : null;
  }
}

/// Walks a list of subnets probing each address for kvmd, with bounded
/// concurrency so a `/24` does not open 254 sockets at once.
class DeviceScanner {
  DeviceScanner({this.probe, this.concurrency = 32, this.maxHosts = 4096});

  final KvmdProbe? probe;
  final int concurrency;

  /// Safety cap so a mis-specified `/16` cannot take forever.
  final int maxHosts;

  /// Probes [subnets] and returns every device found. [onFound] fires as soon
  /// as a device answers, so the UI can stream results.
  Future<List<DiscoveredDevice>> scan({
    required Iterable<Subnet> subnets,
    int port = 443,
    bool secure = true,
    void Function(DiscoveredDevice device)? onFound,
    void Function(int scanned, int total)? onProgress,
  }) async {
    final hosts = <String>[];
    for (final subnet in subnets) {
      for (final host in subnet.hosts) {
        hosts.add(host);
        if (hosts.length >= maxHosts) break;
      }
      if (hosts.length >= maxHosts) break;
    }

    final prober = probe ?? KvmdProbe();
    final found = <DiscoveredDevice>[];
    var next = 0;
    var completed = 0;
    Future<void> worker() async {
      while (true) {
        final index = next++;
        if (index >= hosts.length) return;
        final device = await prober.probe(hosts[index], port, secure: secure);
        completed++;
        onProgress?.call(completed, hosts.length);
        if (device != null) {
          found.add(device);
          onFound?.call(device);
        }
      }
    }

    final workers = <Future<void>>[
      for (var i = 0; i < concurrency.clamp(1, hosts.length); i++) worker(),
    ];
    await Future.wait(workers);
    found.sort((a, b) => a.host.compareTo(b.host));
    return found;
  }
}
