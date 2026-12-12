// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

/// Minimal RSA public-key encryption for the GL cloud login.
///
/// The desktop client embeds a 512-bit RSA public key and encrypts the account
/// password with PKCS#1 v1.5 before posting it
/// (`RSAEncrypt` in `useGoogle-CRXMa5X_f.js`, key literal on the same file).
/// There is no private key on the client side, so only encryption is needed and
/// no crypto dependency is required: modular exponentiation on [BigInt] plus a
/// hand-rolled DER reader for the SubjectPublicKeyInfo blob.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

/// The public key shipped in the GLKVM 1.6.0 renderer bundle, verbatim.
const String glKvmCloudPublicKey =
    'MFwwDQYJKoZIhvcNAQEBBQADSwAwSAJBAItoR8lrBZ/ZaJZ3XvvgP8I31ImaTwbEPzPElmIZ'
    'AasWoAzw3InqMVyeL7rTlFS3TFz3HMKBnrFlr463Bu19Tz0CAwEAAQ==';

/// An RSA public key extracted from a DER SubjectPublicKeyInfo structure.
class RsaPublicKey {
  const RsaPublicKey({required this.modulus, required this.exponent});

  final BigInt modulus;
  final BigInt exponent;

  int get modulusBytes => (modulus.bitLength + 7) ~/ 8;

  /// Parses a base64-encoded `SubjectPublicKeyInfo` (what
  /// `JSEncrypt.setPublicKey` accepts).
  factory RsaPublicKey.fromSubjectPublicKeyInfo(String base64Der) {
    final der = base64Decode(base64Der.replaceAll(RegExp(r'\s'), ''));
    final reader = _DerReader(der);
    final outer = reader.readConstructed(0x30);
    final algorithm = outer.readConstructed(0x30);
    algorithm.readPrimitive(0x06); // OID rsaEncryption
    final bitString = outer.readPrimitive(0x03);
    if (bitString.isEmpty || bitString[0] != 0x00) {
      throw const FormatException('Unexpected BIT STRING padding');
    }
    final keyReader = _DerReader(Uint8List.sublistView(bitString, 1));
    final keySeq = keyReader.readConstructed(0x30);
    final modulus = keySeq.readInteger();
    final exponent = keySeq.readInteger();
    return RsaPublicKey(modulus: modulus, exponent: exponent);
  }

  /// Encrypts [message] with PKCS#1 v1.5 padding and returns the ciphertext.
  Uint8List encryptPkcs1(List<int> message, {Random? random}) {
    final k = modulusBytes;
    if (message.length > k - 11) {
      throw ArgumentError.value(
        message.length,
        'message',
        'too long for a $k-byte RSA key',
      );
    }
    final source = random ?? Random.secure();
    final paddingLength = k - 3 - message.length;
    final block = Uint8List(k);
    block[0] = 0x00;
    block[1] = 0x02;
    for (var i = 0; i < paddingLength; i++) {
      int value;
      do {
        value = source.nextInt(256);
      } while (value == 0);
      block[2 + i] = value;
    }
    block[2 + paddingLength] = 0x00;
    block.setRange(3 + paddingLength, k, message);

    final m = _bytesToBigInt(block);
    final c = m.modPow(exponent, modulus);
    return _bigIntToBytes(c, k);
  }

  /// Convenience: encrypt a UTF-8 string and base64 the ciphertext, exactly as
  /// `JSEncrypt.encrypt()` returns it.
  String encryptToBase64(String plaintext, {Random? random}) {
    final cipher = encryptPkcs1(utf8.encode(plaintext), random: random);
    return base64Encode(cipher);
  }
}

BigInt _bytesToBigInt(List<int> bytes) {
  var value = BigInt.zero;
  for (final byte in bytes) {
    value = (value << 8) | BigInt.from(byte);
  }
  return value;
}

Uint8List _bigIntToBytes(BigInt value, int length) {
  final out = Uint8List(length);
  var remaining = value;
  for (var i = length - 1; i >= 0; i--) {
    out[i] = (remaining & BigInt.from(0xff)).toInt();
    remaining = remaining >> 8;
  }
  if (remaining != BigInt.zero) {
    throw StateError('RSA result does not fit in $length bytes');
  }
  return out;
}

/// Just enough DER to walk the key structure; rejects anything unexpected.
class _DerReader {
  _DerReader(this._data);

  final Uint8List _data;
  int _offset = 0;

  _DerReader readConstructed(int expectedTag) {
    final value = _readValue(expectedTag);
    return _DerReader(value);
  }

  Uint8List readPrimitive(int expectedTag) => _readValue(expectedTag);

  BigInt readInteger() {
    final bytes = _readValue(0x02);
    if (bytes.isEmpty) throw const FormatException('Empty INTEGER');
    return _bytesToBigInt(bytes);
  }

  Uint8List _readValue(int expectedTag) {
    if (_offset + 2 > _data.length) {
      throw const FormatException('Truncated DER');
    }
    final tag = _data[_offset];
    if (tag != expectedTag) {
      throw FormatException(
        'Expected tag 0x${expectedTag.toRadixString(16)}, '
        'got 0x${tag.toRadixString(16)}',
      );
    }
    _offset += 1;
    var length = _data[_offset];
    _offset += 1;
    if (length & 0x80 != 0) {
      final count = length & 0x7f;
      if (count == 0 || count > 4 || _offset + count > _data.length) {
        throw const FormatException('Bad DER length');
      }
      length = 0;
      for (var i = 0; i < count; i++) {
        length = (length << 8) | _data[_offset + i];
      }
      _offset += count;
    }
    if (_offset + length > _data.length) {
      throw const FormatException('DER value exceeds buffer');
    }
    final value = Uint8List.sublistView(_data, _offset, _offset + length);
    _offset += length;
    return value;
  }
}
