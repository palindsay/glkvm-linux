// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'dart:io';

import 'package:kvm_core/kvm_core.dart';
import 'package:material_ui/material_ui.dart';

/// Runs local discovery. Overridable so widget tests do not need a network.
typedef DiscoveryRunner = Future<DiscoveryResult> Function({
  void Function(DiscoveredDevice device)? onFound,
  void Function(int scanned, int total)? onProgress,
});

/// Finds GLKVM devices on the local network.
///
/// The list fills in as devices answer: mDNS browse and a subnet scan run
/// together, and each confirmed kvmd endpoint is appended immediately. Tapping
/// a device returns it to the caller, which prefills the connect form.
class DiscoveryPage extends StatefulWidget {
  const DiscoveryPage({super.key, this.runner});

  final DiscoveryRunner? runner;

  @override
  State<DiscoveryPage> createState() => _DiscoveryPageState();
}

class _DiscoveryPageState extends State<DiscoveryPage> {
  final List<DiscoveredDevice> _devices = [];
  int _scanned = 0;
  int _total = 0;
  bool _done = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    final runner = widget.runner ?? _runDiscovery;
    try {
      await runner(
        onFound: (device) {
          if (!mounted) return;
          setState(() => _devices.add(device));
        },
        onProgress: (scanned, total) {
          if (!mounted) return;
          setState(() {
            _scanned = scanned;
            _total = total;
          });
        },
      );
      if (!mounted) return;
      setState(() => _done = true);
    } on Exception catch (error) {
      if (!mounted) return;
      setState(() {
        _error = 'Discovery failed: $error';
        _done = true;
      });
    }
  }

  /// Environment overrides for unusual networks:
  ///
  /// * `GLKVM_SCAN_PORT` - probe a non-standard port
  /// * `GLKVM_SCAN_HTTP=1` - plain HTTP instead of HTTPS
  /// * `GLKVM_SCAN_SUBNETS` - comma-separated CIDRs instead of local /24s
  static Future<DiscoveryResult> _runDiscovery({
    void Function(DiscoveredDevice device)? onFound,
    void Function(int scanned, int total)? onProgress,
  }) {
    final env = Platform.environment;
    final port = int.tryParse(env['GLKVM_SCAN_PORT'] ?? '') ?? 443;
    final secure = env['GLKVM_SCAN_HTTP'] != '1';
    final subnets = (env['GLKVM_SCAN_SUBNETS'] ?? '')
        .split(',')
        .map((value) => value.trim())
        .where((value) => value.isNotEmpty)
        .map(Subnet.parse)
        .toList();
    return DeviceDiscovery(scanSubnets: subnets.isEmpty ? null : subnets)
        .discover(
          port: port,
          secure: secure,
          onFound: onFound,
          onProgress: onProgress,
        );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final progress = _total == 0 ? null : _scanned / _total;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Devices on this network'),
        actions: [
          IconButton(
            key: const Key('discovery-refresh'),
            tooltip: 'Scan again',
            icon: const Icon(Icons.refresh),
            onPressed: () {
              setState(() {
                _devices.clear();
                _scanned = 0;
                _total = 0;
                _done = false;
                _error = null;
              });
              _start();
            },
          ),
        ],
      ),
      body: Column(
        children: [
          if (!_done)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _total == 0
                        ? 'Browsing mDNS and starting scan...'
                        : 'Scanned $_scanned of $_total addresses',
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  LinearProgressIndicator(value: progress),
                ],
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Text(
                _total == 0
                    ? 'Scan finished · ${_devices.length} found'
                    : 'Scanned $_total addresses · ${_devices.length} found',
                style: theme.textTheme.bodySmall,
              ),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                _error!,
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ),
          Expanded(
            child: _devices.isEmpty
                ? Center(
                    child: Text(
                      _done
                          ? 'No devices found. Check that the device is on the '
                                'same network, or enter its address manually.'
                          : 'Looking for devices...',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium,
                    ),
                  )
                : ListView.separated(
                    itemCount: _devices.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, index) {
                      final device = _devices[index];
                      return ListTile(
                        key: Key('device-${device.host}'),
                        leading: const Icon(Icons.dvr),
                        title: Text(device.label),
                        subtitle: Text(
                          [
                            device.baseUri.toString(),
                            if (device.rtt != null)
                              '${device.rtt!.inMilliseconds} ms',
                            device.source,
                          ].join(' · '),
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => Navigator.of(context).pop(device),
                      );
                    },
                  ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              'Devices are confirmed by querying the kvmd API, so unrelated '
              'servers on port 443 are not listed.',
              style: theme.textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
  }
}
