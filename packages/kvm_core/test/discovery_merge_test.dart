// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'package:kvm_core/kvm_core.dart';
import 'package:test/test.dart';

/// A browser that returns canned services, so the merge logic in
/// [DeviceDiscovery] is exercised without multicast.
class _FakeBrowser extends MdnsBrowser {
  _FakeBrowser(this.services);

  final List<MdnsService> services;

  @override
  Future<List<MdnsService>> browse() async => services;
}

/// A probe that answers only for the hosts it was told about.
class _FakeProbe extends KvmdProbe {
  _FakeProbe(this.known);

  final Map<String, DiscoveredDevice> known;

  @override
  Future<DiscoveredDevice?> probe(
    String host,
    int port, {
    bool secure = true,
    String source = 'scan',
  }) async {
    final device = known[host];
    if (device == null) return null;
    return DiscoveredDevice(
      host: host,
      port: port,
      secure: secure,
      model: device.model,
      firmware: device.firmware,
      hostname: device.hostname,
      source: source,
    );
  }
}

DiscoveredDevice _device(
  String host, {
  String? hostname,
  String source = 'scan',
}) => DiscoveredDevice(
  host: host,
  port: 443,
  secure: true,
  model: 'RM1',
  firmware: '1.10.3',
  hostname: hostname,
  source: source,
);

void main() {
  test('parses TXT records into key/value pairs', () {
    final txt = parseTxtRecord('model=RM1\nfw=1.10.3\npath=/kvm\n\njunk');
    expect(txt['model'], 'RM1');
    expect(txt['fw'], '1.10.3');
    expect(txt['path'], '/kvm');
    expect(txt.containsKey('junk'), isFalse);
    expect(parseTxtRecord(''), isEmpty);
  });

  test('mDNS results are probed and merged with scan results', () async {
    final discovered = <DiscoveredDevice>[];
    final discovery = DeviceDiscovery(
      probe: _FakeProbe({
        '10.0.0.5': _device('10.0.0.5'),
        '10.0.0.9': _device('10.0.0.9', hostname: 'glkvm'),
      }),
      mdns: _FakeBrowser(const [
        MdnsService(
          serviceType: '_https._tcp.local',
          instance: 'GLKVM._https._tcp.local',
          host: '10.0.0.9',
          port: 443,
        ),
        // A host that does not answer the probe must be dropped.
        MdnsService(
          serviceType: '_http._tcp.local',
          instance: 'printer._http._tcp.local',
          host: '10.0.0.77',
          port: 80,
        ),
      ]),
      scanSubnets: [Subnet.parse('10.0.0.5/32')],
    );

    final result = await discovery.discover(
      onFound: discovered.add,
      secure: true,
    );
    expect(result.devices.map((d) => d.host).toSet(), {'10.0.0.5', '10.0.0.9'});
    expect(
      result.devices.firstWhere((d) => d.host == '10.0.0.9').source,
      'mdns',
    );
    expect(discovered, hasLength(2));
  });

  test('a host seen by both paths keeps the mDNS hostname', () async {
    final discovery = DeviceDiscovery(
      probe: _FakeProbe({'10.0.0.9': _device('10.0.0.9')}),
      mdns: _FakeBrowser(const [
        MdnsService(
          serviceType: '_https._tcp.local',
          instance: 'GLKVM._https._tcp.local',
          host: '10.0.0.9',
          port: 443,
        ),
      ]),
      scanSubnets: [Subnet.parse('10.0.0.9/32')],
    );
    final result = await discovery.discover();
    expect(result.devices, hasLength(1));
    // The scan record has no hostname; the merge must not lose the mDNS one.
    expect(result.devices.single.hostname, isNull);
    expect(result.devices.single.source, 'mdns');
  });

  test('mdns can be disabled', () async {
    final discovery = DeviceDiscovery(
      probe: _FakeProbe({'10.0.0.5': _device('10.0.0.5')}),
      mdns: _FakeBrowser(const []),
      scanSubnets: [Subnet.parse('10.0.0.5/32')],
    );
    final result = await discovery.discover(useMdns: false);
    expect(result.devices, hasLength(1));
    expect(result.devices.single.source, 'scan');
  });
}
