// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:kvm_core/kvm_core.dart';
import 'package:test/test.dart';

/// Test keypair (255-bit) generated once so decryption can verify the padding:
/// n, e public, d private. Never used for anything but these tests.
final _testN = BigInt.parse(
  '6746d5693e9a024ae4b0cc22b2d777eb7f39a9cdeef6ee6ace5c0d6c0ee70217',
  radix: 16,
);
final _testD = BigInt.parse(
  '26d1cf42020fedb0ad096f91d35b7e6d82193c5d8956b80b5889f36d9a790e01',
  radix: 16,
);
final _testKey = RsaPublicKey(modulus: _testN, exponent: BigInt.from(65537));

/// Deterministic "random" source so the padding is reproducible in tests.
class _FixedRandom implements Random {
  _FixedRandom(this._values);
  final List<int> _values;
  int _index = 0;

  @override
  int nextInt(int max) {
    final value = _values[_index % _values.length];
    _index++;
    return value % max;
  }

  @override
  double nextDouble() => 0.5;

  @override
  bool nextBool() => true;
}

List<int> _decrypt(Uint8List cipher) {
  var value = BigInt.zero;
  for (final byte in cipher) {
    value = (value << 8) | BigInt.from(byte);
  }
  final message = value.modPow(_testD, _testN);
  final k = cipher.length;
  final out = List<int>.filled(k, 0);
  var remaining = message;
  for (var i = k - 1; i >= 0; i--) {
    out[i] = (remaining & BigInt.from(0xff)).toInt();
    remaining = remaining >> 8;
  }
  return out;
}

void main() {
  group('cloud public key parsing', () {
    test('extracts the 512-bit modulus and exponent from the vendor SPKI', () {
      final key = RsaPublicKey.fromSubjectPublicKeyInfo(glKvmCloudPublicKey);
      expect(key.modulus.bitLength, 512);
      expect(key.exponent, BigInt.from(65537));
      expect(key.modulusBytes, 64);
      expect(
        key.modulus.toRadixString(16),
        '8b6847c96b059fd96896775efbe03fc237d4899a4f06c43f33c496621901ab16'
        'a00cf0dc89ea315c9e2fbad39454b74c5cf71cc2819eb165af8eb706ed7d4f3d',
      );
    });

    test('rejects malformed DER', () {
      expect(
        () => RsaPublicKey.fromSubjectPublicKeyInfo('AAAA'),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('PKCS#1 v1.5 encryption', () {
    test('produces ciphertext that decrypts to a valid padded block', () {
      final plaintext = utf8.encode('hunter2');
      final cipher = _testKey.encryptPkcs1(
        plaintext,
        random: _FixedRandom(List.generate(40, (i) => i + 1)),
      );
      expect(cipher.length, 32);
      final block = _decrypt(cipher);
      expect(block[0], 0);
      expect(block[1], 2);
      final separator = block.indexOf(0, 2);
      expect(separator, greaterThan(2));
      expect(block.sublist(separator + 1), plaintext);
      // Padding bytes must be non-zero by construction.
      expect(block.sublist(2, separator), everyElement(isNot(0)));
    });

    test('is randomized: same input encrypts differently', () {
      final a = _testKey.encryptPkcs1(utf8.encode('x'));
      final b = _testKey.encryptPkcs1(utf8.encode('x'));
      expect(a, isNot(equals(b)));
    });

    test('rejects messages longer than k-11', () {
      expect(
        () => _testKey.encryptPkcs1(List.filled(22, 65)),
        throwsArgumentError,
      );
    });

    test('base64 output matches the shape the cloud expects', () {
      final key = RsaPublicKey.fromSubjectPublicKeyInfo(glKvmCloudPublicKey);
      final encoded = key.encryptToBase64('secret');
      final bytes = base64Decode(encoded);
      expect(bytes.length, 64);
      expect(encoded.length, 88); // base64 of 64 bytes
    });
  });
}
