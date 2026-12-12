// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'dart:io';

/// An IPv4 subnet expressed as a network address and a prefix length.
///
/// The device firmware has no service announcement the vendor app uses (its
/// desktop build discovers through the GL cloud), so the client offers two
/// local paths: mDNS browse for kvmd's Bonjour hostname/services, and a direct
/// probe of every address in the local subnet. [Subnet] is the unit the probe
/// walker works on.
class Subnet {
  Subnet(this.network, this.prefix) {
    if (prefix < 0 || prefix > 32) {
      throw ArgumentError.value(prefix, 'prefix', 'must be 0..32');
    }
    final mask = prefix == 0 ? 0 : (0xFFFFFFFF << (32 - prefix)) & 0xFFFFFFFF;
    _network = network & mask;
  }

  /// Network address as an unsigned 32-bit integer.
  final int network;
  final int prefix;

  late final int _network;

  /// Parses `a.b.c.d/len` or `a.b.c.d` (treated as `/32`).
  factory Subnet.parse(String text) {
    final parts = text.trim().split('/');
    if (parts.length > 2) throw FormatException('Bad subnet: $text');
    final octets = parts.first.split('.');
    if (octets.length != 4) throw FormatException('Bad IPv4: $text');
    var address = 0;
    for (final octet in octets) {
      final value = int.tryParse(octet);
      if (value == null || value < 0 || value > 255) {
        throw FormatException('Bad IPv4: $text');
      }
      address = (address << 8) | value;
    }
    final prefix = parts.length == 2 ? int.parse(parts[1]) : 32;
    return Subnet(address, prefix);
  }

  /// Number of addresses the subnet covers, including network and broadcast.
  int get size => prefix >= 32 ? 1 : (1 << (32 - prefix));

  /// Addresses worth probing: everything except network and broadcast on
  /// prefixes shorter than /31.
  Iterable<String> get hosts sync* {
    if (prefix >= 31) {
      for (var i = 0; i < size; i++) {
        yield _format(_network + i);
      }
      return;
    }
    for (var i = 1; i < size - 1; i++) {
      yield _format(_network + i);
    }
  }

  @override
  String toString() => '${_format(_network)}/$prefix';

  static String _format(int address) =>
      '${(address >> 24) & 0xFF}.${(address >> 16) & 0xFF}.'
      '${(address >> 8) & 0xFF}.${address & 0xFF}';
}

/// Best-effort list of the subnets this machine is attached to.
///
/// `dart:io` does not expose the netmask, so each non-loopback IPv4 address is
/// treated as a `/24`, which is what consumer LANs and the device's default
/// configuration use. Callers can always pass explicit subnets instead.
Future<List<Subnet>> localSubnets() async {
  final interfaces = await NetworkInterface.list(
    type: InternetAddressType.IPv4,
    includeLoopback: false,
  );
  return subnetsFromAddresses([
    for (final interface in interfaces) ...interface.addresses,
  ]);
}

/// Derives `/24` subnets from a list of addresses.
///
/// Split out from [localSubnets] so the conversion is testable without touching
/// the network stack. Non-IPv4 addresses are skipped.
List<Subnet> subnetsFromAddresses(
  Iterable<InternetAddress> addresses, {
  int prefix = 24,
}) {
  final subnets = <Subnet>{};
  for (final address in addresses) {
    final raw = address.rawAddress;
    if (raw.length != 4) continue;
    var value = 0;
    for (final byte in raw) {
      value = (value << 8) | byte;
    }
    subnets.add(Subnet(value, prefix));
  }
  return subnets.toList();
}
