// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'package:flutter_test/flutter_test.dart';
import 'package:glkvm/main.dart';

void main() {
  test('parses user:pass@host', () {
    final target = ConnectTarget.parse('admin:secret@192.168.1.50')!;
    expect(target.user, 'admin');
    expect(target.password, 'secret');
    expect(target.baseUri.host, '192.168.1.50');
    expect(target.baseUri.scheme, 'http');
  });

  test('keeps an explicit scheme and port', () {
    final target = ConnectTarget.parse('admin:pw@https://kvm.local:8443')!;
    expect(target.baseUri.toString(), 'https://kvm.local:8443');
  });

  test('keeps a port on a bare host', () {
    final target = ConnectTarget.parse('admin:pw@127.0.0.1:8090')!;
    expect(target.baseUri.host, '127.0.0.1');
    expect(target.baseUri.port, 8090);
  });

  test('allows a colon inside the password', () {
    final target = ConnectTarget.parse('admin:a:b@10.0.0.2')!;
    expect(target.user, 'admin');
    expect(target.password, 'a:b');
  });

  test('rejects malformed values', () {
    expect(ConnectTarget.parse(null), isNull);
    expect(ConnectTarget.parse(''), isNull);
    expect(ConnectTarget.parse('admin@host'), isNull);
    expect(ConnectTarget.parse('admin:pw@'), isNull);
    expect(ConnectTarget.parse('nocolon@host'), isNull);
  });
}
