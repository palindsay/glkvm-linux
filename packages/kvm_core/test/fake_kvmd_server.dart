// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Minimal stand-in for the device's kvmd HTTP API, used by the client tests.
class FakeKvmdServer {
  FakeKvmdServer._(this._server, this.baseUri);

  final HttpServer _server;
  final Uri baseUri;

  final List<RecordedRequest> requests = [];

  /// When true, `/api/info` answers with a non-JSON body.
  bool breakInfo = false;
  final Map<String, dynamic> info = {
    'ok': true,
    'result': {
      'meta': {
        'server': {'version': '1.10.3'},
      },
      'hw': {'model': 'RM1'},
      'streamer': {
        'source': {
          'online': true,
          'resolution': {'width': 1920, 'height': 1080},
        },
      },
      'hid': {
        'mouse': {'absolute': true},
      },
    },
  };

  static Future<FakeKvmdServer> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final fake = FakeKvmdServer._(
      server,
      Uri.parse('http://127.0.0.1:${server.port}'),
    );
    fake._listen();
    return fake;
  }

  Future<void> close() async {
    try {
      await _server.close(force: true);
    } on HttpException {
      // Pending aborted requests can surface here; they are already handled.
    }
  }

  void _listen() {
    _server.listen((request) async {
      final List<int> bytes;
      try {
        bytes = await request.fold<List<int>>(
          <int>[],
          (all, chunk) => all..addAll(chunk),
        );
      } on HttpException {
        // A client that aborts mid-body (cancelled upload) closes the socket
        // before contentLength bytes arrive; that is expected, not an error.
        return;
      }
      final body = utf8.decode(bytes, allowMalformed: true);
      requests.add(
        RecordedRequest(
          method: request.method,
          path: request.uri.path,
          query: request.uri.queryParameters,
          headers: request.headers,
          body: body,
          bytes: bytes,
        ),
      );
      final path = request.uri.path;
      request.response.headers.contentType = ContentType.json;
      if (path == '/api/auth/login') {
        final form = Uri.splitQueryString(body);
        if (form['user'] == 'admin' && form['passwd'] == 'secret') {
          request.response.write(
            jsonEncode({
              'ok': true,
              'result': {'token': 'tok123', 'expire': 0},
            }),
          );
        } else {
          request.response.statusCode = 403;
          request.response.write(
            jsonEncode({'ok': false, 'error': 'Invalid credentials'}),
          );
        }
      } else if (path == '/api/auth/check') {
        request.response.write(
          jsonEncode({
            'ok': true,
            'result': {'authenticated': true, 'user': 'admin'},
          }),
        );
      } else if (path == '/api/info') {
        if (breakInfo) {
          request.response.write('not json');
        } else {
          request.response.write(jsonEncode(info));
        }
      } else if (path == '/api/msd/write') {
        request.response.write(jsonEncode({'ok': true, 'result': {}}));
      } else if (path == '/api/msd') {
        request.response.write(
          jsonEncode({
            'ok': true,
            'result': {
              'enabled': true,
              'online': true,
              'busy': false,
              'storage': {
                'images': {
                  'debian.iso': {'size': 1073741824, 'complete': true},
                  'tools.img': {'size': 52428800, 'complete': false},
                },
                'parts': [],
                'free': 4294967296,
              },
              'drive': {
                'image': 'debian.iso',
                'cdrom': true,
                'rw': false,
                'connected': true,
              },
            },
          }),
        );
      } else if (path == '/api/msd/read') {
        request.response.headers.contentType = ContentType(
          'application',
          'octet-stream',
        );
        request.response.add([1, 2, 3, 4]);
      } else if (path == '/api/streamer/snapshot' &&
          request.uri.queryParameters['ocr'] == '1') {
        request.response.headers.contentType = ContentType.text;
        request.response.write('BIOS Setup Utility');
      } else if (path == '/api/streamer/snapshot') {
        request.response.headers.contentType = ContentType('image', 'jpeg');
        request.response.add([0xff, 0xd8, 0xff, 0xe0]);
      } else if (path == '/api/broken') {
        request.response.write('not json');
      } else {
        request.response.write(jsonEncode({'ok': true, 'result': {}}));
      }
      await request.response.close();
    });
  }
}

class RecordedRequest {
  RecordedRequest({
    required this.method,
    required this.path,
    required this.query,
    required this.headers,
    required this.body,
    this.bytes = const [],
  });

  final String method;
  final String path;
  final Map<String, String> query;
  final HttpHeaders headers;
  final List<int> bytes;
  final String body;
}
