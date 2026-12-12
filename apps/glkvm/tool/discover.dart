// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

// Local discovery smoke check.
//
//   dart run tool/discover.dart                      # mDNS + scan of local /24
//   dart run tool/discover.dart --subnet 192.168.8.0/24
//   dart run tool/discover.dart --http --port 8090 --subnet 127.0.0.1/32
//
// The last form is what CI uses against `tool/fake_device.dart`.
import 'dart:io';

import 'package:kvm_core/kvm_core.dart';

Future<void> main(List<String> args) async {
  final subnetArg = _arg(args, '--subnet');
  final port = int.tryParse(_arg(args, '--port') ?? '') ?? 443;
  final http = args.contains('--http');
  final noMdns = args.contains('--no-mdns');

  final discovery = DeviceDiscovery(
    scanSubnets: subnetArg == null ? null : [Subnet.parse(subnetArg)],
  );
  final started = DateTime.now();
  final result = await discovery.discover(
    useMdns: !noMdns,
    port: port,
    secure: !http,
    onFound: (device) {
      stdout.writeln(
        'found: ${device.label} at ${device.baseUri} '
        '(${device.source})',
      );
    },
    onProgress: (scanned, total) {
      if (scanned % 32 == 0 || scanned == total) {
        stdout.writeln('scanned $scanned/$total');
      }
    },
  );
  final elapsed = DateTime.now().difference(started);
  stdout.writeln(
    'done: ${result.devices.length} device(s), '
    '${result.scannedHosts} hosts in ${elapsed.inMilliseconds} ms',
  );
  exit(result.devices.isEmpty ? 1 : 0);
}

String? _arg(List<String> args, String name) {
  final index = args.indexOf(name);
  if (index < 0 || index + 1 >= args.length) return null;
  return args[index + 1];
}
