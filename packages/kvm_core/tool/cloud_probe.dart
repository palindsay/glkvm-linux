// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

// Probes the live GL cloud API with the Dart implementation, to prove the RSA
// encryption and multipart login shape are accepted by production.
//
//   dart run tool/cloud_probe.dart --email you@example.com --password secret
//   dart run tool/cloud_probe.dart --email x --password y   # expect code -2001
import 'dart:io';

import 'package:kvm_core/kvm_core.dart';

Future<void> main(List<String> args) async {
  String? arg(String name) {
    final index = args.indexOf(name);
    if (index < 0 || index + 1 >= args.length) return null;
    return args[index + 1];
  }

  final email = arg('--email') ?? 'nobody@example.com';
  final password = arg('--password') ?? 'wrong-password';
  final client = GlCloudClient();

  try {
    final token = await client.login(email, password);
    stdout.writeln('login ok: token ${token.substring(0, 8)}...');
    final devices = await client.devices();
    stdout.writeln('devices: ${devices.length}');
    for (final device in devices) {
      stdout.writeln(
        '  ${device.name} mac=${device.mac} ddns=${device.ddns} '
        'online=${device.online} model=${device.model}',
      );
    }
  } on GlCloudException catch (error) {
    stdout.writeln('login rejected: code=${error.code} msg=${error.message}');
    exitCode = error.code == -2001 ? 0 : 1;
  } finally {
    client.close();
  }
}
