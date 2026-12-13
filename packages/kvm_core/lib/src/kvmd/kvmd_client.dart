// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

/// HTTP client for the device's `kvmd` REST API.
///
/// Endpoints and payloads were recovered from the firmware web client
/// (`usr/share/kvmd/glweb/assets/index-*.js`, wrapper `dl`/`hs` and the axios
/// interceptor that unwraps `{"ok": true, "result": ...}`) and the upstream
/// PiKVM web UI (`usr/share/kvmd/web/share/js/login/main.js`). See
/// `docs/PROTOCOL.md`.
///
/// The client talks to a device on the LAN (or a relay host) over HTTPS with a
/// self-signed certificate, so certificate validation is relaxed by default.
library;

import 'dart:convert';
import 'dart:io';

import '../model/kvmd_models.dart';

/// Result of a successful `/api/auth/login`.
/// Thrown when the caller aborts a virtual-media upload.
class MsdUploadCancelled implements Exception {
  const MsdUploadCancelled();

  @override
  String toString() => 'Upload cancelled';
}

class KvmdAuth {
  const KvmdAuth({required this.token, this.expire});

  final String token;

  /// Seconds until the token expires; 0 means "until logout".
  final int? expire;

  @override
  String toString() => 'KvmdAuth(expire: $expire)';
}

class KvmdClient {
  KvmdClient(
    this.baseUri, {
    bool allowSelfSigned = true,
    Duration timeout = const Duration(seconds: 15),
  }) : _allowSelfSigned = allowSelfSigned,
       _timeout = timeout;

  /// Base device URI, e.g. `https://192.168.1.50` or the relay origin.
  final Uri baseUri;

  final bool _allowSelfSigned;
  final Duration _timeout;
  HttpClient? _http;
  String? _token;

  /// Current auth token, if logged in.
  String? get token => _token;

  HttpClient get _client {
    final existing = _http;
    if (existing != null) return existing;
    final client = HttpClient()
      ..connectionTimeout = _timeout
      ..userAgent = 'glkvm-linux/0.1';
    if (_allowSelfSigned) {
      client.badCertificateCallback = (cert, host, port) => true;
    }
    _http = client;
    return client;
  }

  /// Logs in with the device credentials. kvmd expects a form-encoded body
  /// (`user`, `passwd`, `expire`) and answers with a token in `result.token`;
  /// it also sets the `auth_token` cookie.
  Future<KvmdAuth> login(String user, String passwd, {int expire = 0}) async {
    final body = Uri(
      queryParameters: {'user': user, 'passwd': passwd, 'expire': '$expire'},
    ).query;
    final json = await _request(
      'POST',
      '/api/auth/login',
      body: body,
      contentType: ContentType('application', 'x-www-form-urlencoded'),
      authenticated: false,
    );
    final result = _unwrap(json);
    final token = result['token'];
    if (token is! String || token.isEmpty) {
      throw KvmdException(
        'Login succeeded but no token was returned',
        statusCode: 200,
      );
    }
    _token = token;
    return KvmdAuth(token: token, expire: (result['expire'] as num?)?.toInt());
  }

  /// `/api/auth/check` - cheap probe that also reports the authenticated user.
  Future<bool> isAuthenticated() async {
    final json = await _request('GET', '/api/auth/check');
    final result = _unwrap(json);
    return result['authenticated'] == true;
  }

  /// `/api/info` - device metadata, hardware, streamer and HID capabilities.
  Future<KvmdInfo> getInfo() async {
    final json = await _request('GET', '/api/info');
    return KvmdInfo.fromJson(_unwrap(json));
  }

  /// `/api/atx/click?button=power|power_long|reset`.
  Future<void> atxClick(String button) async {
    await _request('POST', '/api/atx/click', query: {'button': button});
  }

  /// `/api/atx/power?action=on|off|off_hard|reset_hard`.
  Future<void> atxPower(String action) async {
    await _request('POST', '/api/atx/power', query: {'action': action});
  }

  /// `/api/msd/set_connected?connected=0|1`.
  Future<void> setMsdConnected(bool connected) async {
    await _request(
      'POST',
      '/api/msd/set_connected',
      query: {'connected': connected ? '1' : '0'},
    );
  }

  /// `/api/msd` - virtual media state: enabled/online flags, stored images,
  /// current drive and free space.
  Future<MsdState> getMsdState() async {
    final json = await _request('GET', '/api/msd');
    return MsdState.fromJson(_unwrap(json));
  }

  /// `/api/msd/set_params` - select an image and its presentation.
  Future<void> setMsdParams({String? image, bool? cdrom, bool? rw}) async {
    final query = <String, String>{
      if (image != null) 'image': image,
      if (cdrom != null) 'cdrom': cdrom ? '1' : '0',
      if (rw != null) 'rw': rw ? '1' : '0',
    };
    await _request('POST', '/api/msd/set_params', query: query);
  }

  /// `/api/msd/set_enabled?enabled=0|1`.
  Future<void> setMsdEnabled(bool enabled) async {
    await _request(
      'POST',
      '/api/msd/set_enabled',
      query: {'enabled': enabled ? '1' : '0'},
    );
  }

  /// `/api/msd/remove?image=<name>`.
  Future<void> msdRemove(String image) async {
    await _request('POST', '/api/msd/remove', query: {'image': image});
  }

  /// `/api/msd/write?image=<name>` - upload raw image bytes to the device's
  /// storage. kvmd expects the body as a binary stream, not multipart.
  Future<void> uploadMsdImage(String image, List<int> bytes) async {
    final response = await _send(
      'POST',
      '/api/msd/write',
      query: {'image': image},
      rawBody: bytes,
      contentType: ContentType('application', 'octet-stream'),
      authenticated: true,
      accept: 'application/json',
    );
    final text = utf8.decode(await _readBody(response));
    Map<String, dynamic> json;
    try {
      json = jsonDecode(text) as Map<String, dynamic>;
    } on FormatException {
      throw KvmdException(
        'Malformed response from /api/msd/write',
        statusCode: response.statusCode,
      );
    }
    if (json['ok'] != true) {
      final error = json['error'];
      throw KvmdException(
        error is String ? error : 'Upload failed',
        statusCode: response.statusCode,
      );
    }
  }

  /// `/api/msd/write?image=<name>` streaming variant: reports upload progress
  /// as chunks are written, so a multi-gigabyte ISO shows real movement.
  Future<void> uploadMsdImageStream(
    String image,
    Stream<List<int>> chunks, {
    int? contentLength,
    void Function(int sent, int? total)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final uri = baseUri.replace(
      path: '/api/msd/write',
      queryParameters: {
        'image': image,
        if (_token != null) 'auth_token': _token!,
      },
    );
    final request = await _client.openUrl('POST', uri);
    request.headers.set(
      HttpHeaders.contentTypeHeader,
      'application/octet-stream',
    );
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    if (_token != null) {
      request.headers.set(HttpHeaders.cookieHeader, 'auth_token=$_token');
      request.headers.set('token', _token!);
    }
    if (contentLength != null) request.contentLength = contentLength;
    var sent = 0;
    await for (final chunk in chunks) {
      if (isCancelled?.call() ?? false) {
        request.abort();
        throw const MsdUploadCancelled();
      }
      request.add(chunk);
      sent += chunk.length;
      onProgress?.call(sent, contentLength);
    }
    final response = await request.close();
    final text = utf8.decode(await _readBody(response));
    Map<String, dynamic> json;
    try {
      json = jsonDecode(text) as Map<String, dynamic>;
    } on FormatException {
      throw KvmdException(
        'Malformed response from /api/msd/write',
        statusCode: response.statusCode,
      );
    }
    if (json['ok'] != true) {
      final error = json['error'];
      throw KvmdException(
        error is String ? error : 'Upload failed',
        statusCode: response.statusCode,
      );
    }
  }

  /// `/api/msd/read?image=<name>` - downloads an image stored on the device.
  Future<List<int>> readMsdImage(String image) async {
    final response = await _send(
      'GET',
      '/api/msd/read',
      query: {'image': image},
      authenticated: true,
      accept: 'application/octet-stream',
    );
    final bytes = await _readBody(response);
    if (response.statusCode != 200) {
      throw KvmdException('Download failed', statusCode: response.statusCode);
    }
    return bytes;
  }

  /// `/api/msd/write_remote?url=<url>` - attach a remote image by URL.
  Future<void> msdWriteRemote(String url) async {
    await _request('POST', '/api/msd/write_remote', query: {'url': url});
  }

  /// `/api/streamer/set_params` - e.g. `video_format` (0 = H.264, 1 = H.265).
  Future<void> setStreamerParams(Map<String, Object?> params) async {
    await _request(
      'POST',
      '/api/streamer/set_params',
      query: params.map((k, v) => MapEntry(k, '$v')),
    );
  }

  /// `/api/hid/set_params` - keymap, mouse output and jiggler settings.
  Future<void> setHidParams(Map<String, Object?> params) async {
    await _request(
      'POST',
      '/api/hid/set_params',
      query: params.map((k, v) => MapEntry(k, '$v')),
    );
  }

  /// `/api/streamer/snapshot` - one JPEG frame, useful for device thumbnails
  /// and for proving the stream works without WebRTC.
  Future<List<int>> snapshot() async {
    final response = await _send(
      'GET',
      '/api/streamer/snapshot',
      authenticated: true,
      accept: 'image/jpeg',
    );
    final bytes = await _readBody(response);
    if (response.statusCode != 200) {
      throw KvmdException('Snapshot failed', statusCode: response.statusCode);
    }
    return bytes;
  }

  /// `/api/streamer/snapshot?ocr=1` - runs OCR on the current frame and
  /// returns the recognized text. Crop bounds are in source pixels.
  Future<String> snapshotText({
    String langs = 'eng',
    int? left,
    int? top,
    int? right,
    int? bottom,
  }) async {
    final response = await _send(
      'GET',
      '/api/streamer/snapshot',
      query: {
        'ocr': '1',
        'ocr_langs': langs,
        if (left != null) 'ocr_left': '$left',
        if (top != null) 'ocr_top': '$top',
        if (right != null) 'ocr_right': '$right',
        if (bottom != null) 'ocr_bottom': '$bottom',
      },
      authenticated: true,
      accept: 'text/plain',
    );
    final text = utf8.decode(await _readBody(response));
    if (response.statusCode != 200) {
      throw KvmdException('OCR failed', statusCode: response.statusCode);
    }
    return text;
  }

  /// Absolute URL of the event WebSocket for [KvmdEventsClient].
  Uri get wsUri {
    final scheme = baseUri.scheme == 'https' ? 'wss' : 'ws';
    return baseUri.replace(
      scheme: scheme,
      path: '/api/ws',
      queryParameters: {if (_token != null) 'auth_token': _token!},
    );
  }

  /// Absolute URL of the Janus signaling WebSocket.
  Uri get janusWsUri {
    final scheme = baseUri.scheme == 'https' ? 'wss' : 'ws';
    return baseUri.replace(
      scheme: scheme,
      path: '/janus/ws',
      queryParameters: {if (_token != null) 'auth_token': _token!},
    );
  }

  /// Releases the underlying HTTP connection pool.
  void close() {
    _http?.close(force: true);
    _http = null;
  }

  // ---------------------------------------------------------------------

  Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    Map<String, String>? query,
    String? body,
    ContentType? contentType,
    bool authenticated = true,
  }) async {
    final response = await _send(
      method,
      path,
      query: query,
      body: body,
      contentType: contentType,
      authenticated: authenticated,
      accept: 'application/json',
    );
    final text = utf8.decode(await _readBody(response));
    Map<String, dynamic> json;
    try {
      json = jsonDecode(text) as Map<String, dynamic>;
    } on FormatException {
      throw KvmdException(
        'Malformed response from $path',
        statusCode: response.statusCode,
      );
    }
    if (json['ok'] != true) {
      final error = json['error'];
      final message = error is String ? error : 'Request failed';
      throw KvmdException(
        message,
        statusCode: response.statusCode,
        error: error is String ? error : null,
      );
    }
    return json;
  }

  Map<String, dynamic> _unwrap(Map<String, dynamic> json) {
    final result = json['result'];
    return result is Map<String, dynamic> ? result : <String, dynamic>{};
  }

  Future<HttpClientResponse> _send(
    String method,
    String path, {
    Map<String, String>? query,
    String? body,
    List<int>? rawBody,
    ContentType? contentType,
    required bool authenticated,
    String? accept,
  }) async {
    final uri = baseUri.replace(
      path: path,
      queryParameters: {
        ...?query,
        if (authenticated && _token != null) 'auth_token': _token,
      },
    );
    final request = await _client.openUrl(method, uri);
    request.followRedirects = true;
    if (contentType != null) {
      request.headers.set(HttpHeaders.contentTypeHeader, contentType.mimeType);
    }
    if (accept != null) {
      request.headers.set(HttpHeaders.acceptHeader, accept);
    }
    if (authenticated && _token != null) {
      request.headers.set(HttpHeaders.cookieHeader, 'auth_token=$_token');
      // The desktop client also sends the token as a plain header; kvmd
      // accepts both forms.
      request.headers.set('token', _token!);
    }
    if (rawBody != null) {
      request.contentLength = rawBody.length;
      request.add(rawBody);
    } else if (body != null) {
      final bytes = utf8.encode(body);
      request.contentLength = bytes.length;
      request.add(bytes);
    }
    return request.close();
  }

  Future<List<int>> _readBody(HttpClientResponse response) async {
    final chunks = <int>[];
    await for (final chunk in response) {
      chunks.addAll(chunk);
    }
    return chunks;
  }
}
