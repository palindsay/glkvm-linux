// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

/// GL.iNet cloud API client: account login, device list and relay URL issuance.
///
/// Recovered from the GLKVM 1.6.0 desktop renderer
/// (`useGoogle-CRXMa5X_f.js`, `useDeviceImages-*.js`) and documented in
/// `docs/CLOUD_API.md`. The cloud only tells a client *where* the device is; all
/// KVM traffic then goes to the relay origin using the same kvmd protocol as a
/// LAN connection.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'rsa.dart';

/// A device bound to the account.
class CloudDevice {
  const CloudDevice({
    required this.raw,
    this.id,
    this.mac,
    this.ddns,
    this.name,
    this.model,
    this.version,
    this.online,
  });

  final Map<String, dynamic> raw;
  final String? id;
  final String? mac;
  final String? ddns;
  final String? name;
  final String? model;
  final String? version;
  final bool? online;

  /// Best-effort parse: the cloud has changed field names across versions, so
  /// several spellings are accepted and nothing is invented.
  factory CloudDevice.fromJson(Map<String, dynamic> json) {
    String? str(List<String> keys) {
      for (final key in keys) {
        final value = json[key];
        if (value is String && value.isNotEmpty) return value;
      }
      return null;
    }

    bool? flag(List<String> keys) {
      for (final key in keys) {
        final value = json[key];
        if (value is bool) return value;
        if (value is num) return value != 0;
        if (value is String) {
          if (value == 'online') return true;
          if (value == 'offline') return false;
        }
      }
      return null;
    }

    return CloudDevice(
      raw: json,
      id: str(['id', 'deviceId']),
      mac: str(['mac', 'macAddress']),
      ddns: str(['ddns', 'deviceKey']),
      name: str(['name', 'deviceName', 'alias']),
      model: str(['model', 'deviceModel']),
      version: str(['version', 'firmwareVersion']),
      online: flag(['online', 'status', 'isOnline']),
    );
  }

  @override
  String toString() => 'CloudDevice($name, mac: $mac, online: $online)';
}

class GlCloudException implements Exception {
  GlCloudException(this.message, {this.code});

  final String message;
  final int? code;

  @override
  String toString() => 'GlCloudException($code): $message';
}

/// The account requires a second factor: the password was accepted, but the
/// cloud needs a six-digit code from `/cloud-basic/cloud/v2/user/check`.
///
/// Recovered from the vendor renderer (`usegoogle.js:43446-43479`): code `-2010`
/// carries the pending token in `info` and `{username,email}` JSON in `msg`.
class CloudTwoFactorRequired implements Exception {
  const CloudTwoFactorRequired({
    required this.pendingToken,
    this.email,
    this.username,
  });

  final String pendingToken;
  final String? email;
  final String? username;

  @override
  String toString() => 'CloudTwoFactorRequired($username, $email)';
}

class GlCloudClient {
  GlCloudClient({
    Uri? baseUri,
    String? deviceId,
    Duration timeout = const Duration(seconds: 30),
    Random? random,
  }) : baseUri = baseUri ?? Uri.parse('https://m-kvm-api.astrowarp.net'),
       _deviceId = deviceId ?? _defaultDeviceId(),
       _timeout = timeout,
       _random = random;

  /// Cloud API origin. `release` is the default; CN/pre/dev hosts are documented
  /// in `docs/CLOUD_API.md`.
  final Uri baseUri;
  final String _deviceId;
  final Duration _timeout;
  final Random? _random;
  HttpClient? _http;

  /// Account token returned by [login]; sent as the `token` header afterwards.
  String? token;

  HttpClient get _client {
    final existing = _http;
    if (existing != null) return existing;
    final client = HttpClient()
      ..connectionTimeout = _timeout
      ..userAgent = 'glkvm-linux/0.1';
    _http = client;
    return client;
  }

  /// Returns the account token. Two-factor accounts throw
  /// [CloudTwoFactorRequired] carrying a pending token; finish with
  /// [verifyTwoFactor].
  Future<String> login(String name, String password) async {
    final key = RsaPublicKey.fromSubjectPublicKeyInfo(glKvmCloudPublicKey);
    final encrypted = key.encryptToBase64(password, random: _random);
    final body = _multipart({
      'name': name,
      'password': encrypted,
      'loginType': 'kvmDesktop',
      'deviceId': _deviceId,
    });
    final json = await _request(
      'POST',
      '/cloud-basic/cloud/v2/auth/login',
      body: body.bytes,
      contentType: ContentType(
        'multipart',
        'form-data',
        parameters: {'boundary': body.boundary},
      ),
      authenticated: false,
    );
    dynamic info;
    try {
      info = _ok(json);
    } on GlCloudException catch (error) {
      if (error.code == -2010) {
        final pending = json['info'];
        final message = json['msg'];
        String? email;
        String? username;
        if (message is String) {
          try {
            final decoded = jsonDecode(message);
            if (decoded is Map) {
              email = decoded['email'] as String?;
              username = decoded['username'] as String?;
            }
          } on FormatException {
            // The vendor only sends JSON here; tolerate anything else.
          }
        }
        throw CloudTwoFactorRequired(
          pendingToken: pending is String ? pending : '',
          email: email,
          username: username,
        );
      }
      rethrow;
    }
    final value = info is String ? info : (info is Map ? info['token'] : null);
    if (value is! String || value.isEmpty) {
      throw GlCloudException('Login succeeded but no token was returned');
    }
    token = value;
    return value;
  }

  /// Completes a two-factor login started by [login].
  ///
  /// `POST /cloud-basic/cloud/v2/user/check` with the pending token, the
  /// six-digit code, `deviceInfo.name` (the host name, as the vendor does),
  /// `email`, `phone`, `flag` and `loginDevice: "app"`. Returns the account
  /// token.
  Future<String> verifyTwoFactor({
    required String pendingToken,
    required String code,
    required String email,
    String? username,
  }) async {
    if (!RegExp(r'^\d{6}$').hasMatch(code)) {
      throw GlCloudException('Two-factor code must be six digits');
    }
    final body = jsonEncode({
      'token': pendingToken,
      'code': code,
      'deviceInfo': {'name': Platform.localHostname},
      'email': email,
      'phone': '',
      'flag': true,
      'loginDevice': 'app',
    });
    final json = await _request(
      'POST',
      '/cloud-basic/cloud/v2/user/check',
      body: utf8.encode(body),
      contentType: ContentType.json,
      authenticated: false,
    );
    final info = _ok(json);
    final value = info is String ? info : (info is Map ? info['token'] : null);
    if (value is! String || value.isEmpty) {
      throw GlCloudException('Two-factor check returned no token');
    }
    token = value;
    return value;
  }

  /// Devices bound to the account.
  Future<List<CloudDevice>> devices() async {
    final json = await _request('GET', '/sdwan/m-kvm/v4/device');
    final info = _ok(json);
    final list = _findList(info);
    return [
      for (final item in list)
        if (item is Map<String, dynamic>) CloudDevice.fromJson(item),
    ];
  }

  /// Asks the cloud for the relay URL of an online device.
  ///
  /// The returned origin speaks the normal kvmd API; connect to it with the
  /// device's own credentials.
  Future<Uri> remoteUrl({required String mac, required String ddns}) async {
    final json = await _request(
      'GET',
      '/sdwan/m-kvm/device/access',
      query: {'mac': mac, 'ddns': ddns},
    );
    final info = _ok(json);
    String? url;
    if (info is Map) {
      final value = info['url'] ?? info['baseUrl'] ?? info['address'];
      if (value is String) url = value;
    }
    if (url == null || url.isEmpty) {
      throw GlCloudException('Cloud returned no relay URL for $mac');
    }
    return Uri.parse(url.startsWith('http') ? url : 'https://$url');
  }

  void close() {
    _http?.close(force: true);
    _http = null;
  }

  // ---------------------------------------------------------------------

  Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    Map<String, String>? query,
    List<int>? body,
    ContentType? contentType,
    bool authenticated = true,
  }) async {
    final uri = baseUri.replace(path: path, queryParameters: query);
    final request = await _client.openUrl(method, uri);
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    if (contentType != null) {
      request.headers.set(
        HttpHeaders.contentTypeHeader,
        contentType.mimeType +
            (contentType.parameters.isEmpty
                ? ''
                : '; boundary=${contentType.parameters['boundary']}'),
      );
    }
    if (authenticated && token != null) {
      request.headers.set('token', token!);
    }
    if (body != null) {
      request.contentLength = body.length;
      request.add(body);
    }
    final response = await request.close();
    final text = utf8.decode(await _readBody(response));
    Map<String, dynamic> json;
    try {
      json = jsonDecode(text) as Map<String, dynamic>;
    } on FormatException {
      throw GlCloudException(
        'Malformed response from $path',
        code: response.statusCode,
      );
    }
    return json;
  }

  /// The cloud envelope is `{code, msg, info}`; code 0 means success.
  dynamic _ok(Map<String, dynamic> json) {
    final code = json['code'];
    if (code == 0 || code == '0') return json['info'];
    final message = '${json['msg'] ?? 'request failed'}';
    throw GlCloudException(message.trim(), code: (code as num?)?.toInt());
  }

  /// The device list has appeared as a bare list, `info.list`, `info.data.list`
  /// or `info.records`; accept any of those shapes.
  List<dynamic> _findList(dynamic info) {
    if (info is List) return info;
    if (info is Map) {
      for (final key in ['list', 'records', 'devices', 'items']) {
        final value = info[key];
        if (value is List) return value;
      }
      final data = info['data'];
      if (data is List) return data;
      if (data is Map) {
        for (final key in ['list', 'records', 'devices', 'items']) {
          final value = data[key];
          if (value is List) return value;
        }
      }
    }
    return const [];
  }

  Future<List<int>> _readBody(HttpClientResponse response) async {
    final chunks = <int>[];
    await for (final chunk in response) {
      chunks.addAll(chunk);
    }
    return chunks;
  }

  static String _defaultDeviceId() {
    final host = Platform.localHostname;
    // Stable per-machine identifier; the cloud uses it to remember trusted
    // devices, so it only has to stay constant between runs.
    var hash = 0xcbf29ce484222325;
    for (final unit in utf8.encode(host)) {
      hash = (hash ^ unit) * 0x100000001b3;
    }
    return hash.toUnsigned(64).toRadixString(16).padLeft(16, '0') * 4;
  }
}

class _MultipartBody {
  _MultipartBody(this.boundary, this.bytes);
  final String boundary;
  final List<int> bytes;
}

_MultipartBody _multipart(Map<String, String> fields) {
  final boundary =
      '----glkvm${DateTime.now().microsecondsSinceEpoch.toRadixString(16)}';
  final buffer = BytesBuilder();
  fields.forEach((name, value) {
    buffer.add(
      utf8.encode(
        '--$boundary\r\n'
        'Content-Disposition: form-data; name="$name"\r\n\r\n'
        '$value\r\n',
      ),
    );
  });
  buffer.add(utf8.encode('--$boundary--\r\n'));
  return _MultipartBody(boundary, buffer.toBytes());
}
