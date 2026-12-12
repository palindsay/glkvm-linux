// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'mdns.dart';
import 'probe.dart';
import 'subnet.dart';

/// Result of one discovery run.
class DiscoveryResult {
  const DiscoveryResult({required this.devices, required this.scannedHosts});

  final List<DiscoveredDevice> devices;
  final int scannedHosts;
}

/// Finds GLKVM devices on the local network.
///
/// Two independent paths run concurrently:
///
/// 1. mDNS: the firmware ships Apple's `mdnsd` and answers for `glkvm.local`;
///    a Bonjour browse catches devices whose address changes (DHCP) or that
///    live outside the subnet this machine is on.
/// 2. Active scan: every address in the local `/24` is probed on 443 for the
///    kvmd API. This works even when multicast is filtered by the switch or
///    the machine is in a container.
///
/// Every candidate from either path is confirmed with [KvmdProbe], so a random
/// web server on port 443 is not reported as a device.
class DeviceDiscovery {
  DeviceDiscovery({
    KvmdProbe? probe,
    MdnsBrowser? mdns,
    DeviceScanner? scanner,
    this.scanSubnets,
  }) : probe = probe ?? KvmdProbe(),
       mdns = mdns ?? MdnsBrowser(),
       scanner = scanner ?? DeviceScanner(probe: probe ?? KvmdProbe());

  final KvmdProbe probe;
  final MdnsBrowser mdns;
  final DeviceScanner scanner;

  /// Overrides the subnet list; defaults to [localSubnets].
  final List<Subnet>? scanSubnets;

  /// Runs both paths. [onFound] fires per confirmed device. [useMdns] can be
  /// disabled where multicast is known to be unavailable.
  Future<DiscoveryResult> discover({
    bool useMdns = true,
    bool scan = true,
    bool secure = true,
    int port = 443,
    void Function(DiscoveredDevice device)? onFound,
    void Function(int scanned, int total)? onProgress,
  }) async {
    final found = <String, DiscoveredDevice>{};

    void record(DiscoveredDevice device) {
      final existing = found[device.host];
      if (existing == null) {
        found[device.host] = device;
        onFound?.call(device);
        return;
      }
      // Merge: mDNS supplies a hostname, the scan supplies rtt. Keep the richer
      // record without emitting the same host twice.
      found[device.host] = DiscoveredDevice(
        host: device.host,
        port: device.port,
        secure: device.secure,
        model: device.model ?? existing.model,
        firmware: device.firmware ?? existing.firmware,
        hostname: device.hostname ?? existing.hostname,
        serverVersion: device.serverVersion ?? existing.serverVersion,
        rtt: device.rtt ?? existing.rtt,
        source: existing.source == 'mdns' ? existing.source : device.source,
      );
    }

    var scannedHosts = 0;
    final futures = <Future<void>>[];

    if (useMdns) {
      futures.add(() async {
        final services = await mdns.browse();
        for (final service in services) {
          final device = await probe.probe(
            service.host,
            service.port,
            secure: service.serviceType != '_http._tcp.local' && secure,
            source: 'mdns',
          );
          if (device != null) record(device);
        }
      }());
    }

    if (scan) {
      futures.add(() async {
        final subnets = scanSubnets ?? await localSubnets();
        await scanner.scan(
          subnets: subnets,
          port: port,
          secure: secure,
          onFound: record,
          onProgress: (scanned, total) {
            scannedHosts = scanned;
            onProgress?.call(scanned, total);
          },
        );
      }());
    }

    await Future.wait(futures);
    final devices = found.values.toList()
      ..sort((a, b) {
        final byModel = (a.model ?? '').compareTo(b.model ?? '');
        return byModel != 0 ? byModel : a.host.compareTo(b.host);
      });
    return DiscoveryResult(devices: devices, scannedHosts: scannedHosts);
  }
}
