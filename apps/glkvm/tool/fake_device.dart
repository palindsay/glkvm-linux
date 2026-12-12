// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Minimal fake GLKVM device: kvmd auth/info, `/api/ws` events and a scripted
/// Janus gateway. Used to exercise the real client end-to-end without hardware.
///
///     dart run tool/fake_device.dart --port 8080
///
/// Then connect the app to `http://127.0.0.1:8080` with user `admin` and
/// password `secret`.
Future<void> main(List<String> args) async {
  final port = _arg(args, '--port') ?? '8080';
  final server = await HttpServer.bind(
    InternetAddress.loopbackIPv4,
    int.parse(port),
  );
  stdout.writeln('fake device on http://127.0.0.1:${server.port}');
  final sockets = <WebSocket>[];

  server.listen((request) async {
    final path = request.uri.path;
    if (path == '/api/auth/login') {
      final body = await utf8.decoder.bind(request).join();
      final form = Uri.splitQueryString(body);
      final ok = form['user'] == 'admin' && form['passwd'] == 'secret';
      request.response.statusCode = ok ? 200 : 403;
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode(
          ok
              ? {
                  'ok': true,
                  'result': {'token': 'devtoken', 'expire': 0},
                }
              : {'ok': false, 'error': 'Invalid credentials'},
        ),
      );
      await request.response.close();
      return;
    }
    if (path == '/api/auth/check') {
      _json(request, {
        'ok': true,
        'result': {'authenticated': true},
      });
      return;
    }
    if (path == '/api/streamer/snapshot') {
      // Smallest valid JPEG (1x1, grey) so the screenshot path can be tested.
      request.response.headers.contentType = ContentType('image', 'jpeg');
      request.response.add(_tinyJpeg);
      await request.response.close();
      return;
    }
    if (path == '/api/info') {
      _json(request, {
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
      });
      return;
    }
    if (path == '/api/upgrade/version') {
      _json(request, {
        'ok': true,
        'result': {'version': '1.10.3', 'model': 'RM1'},
      });
      return;
    }
    if (path == '/api/ws' || path == '/janus/ws') {
      final socket = await WebSocketTransformer.upgrade(request);
      sockets.add(socket);
      socket.listen((data) {
        if (data is! String) return;
        final json = jsonDecode(data) as Map<String, dynamic>;
        if (path == '/api/ws') {
          stdout.writeln('ws event: ${json['event_type']}');
          if (json['event_type'] == 'ping') {
            socket.add(
              jsonEncode({'event_type': 'pong', 'event': <String, dynamic>{}}),
            );
          }
          // Echo a HID state event so the UI can show a live state channel.
          if (json['event_type'] == 'key') {
            socket.add(
              jsonEncode({
                'event_type': 'hid',
                'event': {
                  'online': true,
                  'busy': false,
                  'keyboard': {'online': true, 'connected': true},
                  'mouse': {'online': true, 'absolute': true},
                },
              }),
            );
          }
          return;
        }
        _handleJanus(socket, json);
      });
      return;
    }
    _json(request, {'ok': true, 'result': <String, dynamic>{}});
  });

  // Push an initial ATX/HID state to every connected app socket.
  Timer.periodic(const Duration(seconds: 2), (_) {
    for (final socket in sockets.where((s) => s.readyState == WebSocket.open)) {
      socket.add(
        jsonEncode({
          'event_type': 'atx',
          'event': {
            'enabled': true,
            'busy': false,
            'leds': {'power': true},
          },
        }),
      );
    }
  });
}

void _handleJanus(WebSocket socket, Map<String, dynamic> json) {
  switch (json['janus']) {
    case 'create':
      socket.add(
        jsonEncode({
          'janus': 'success',
          'transaction': json['transaction'],
          'data': {'id': 4242},
        }),
      );
    case 'attach':
      socket.add(
        jsonEncode({
          'janus': 'success',
          'transaction': json['transaction'],
          'data': {'id': 5252},
        }),
      );
    case 'message':
      final body = json['body'];
      final request = body is Map ? body['request'] : null;
      if (request == 'watch') {
        socket.add(
          jsonEncode({
            'janus': 'event',
            'plugindata': {
              'plugin': 'janus.plugin.ustreamer',
              'data': {
                'result': {'status': 'starting'},
              },
            },
            'jsep': {'type': 'offer', 'sdp': _offerSdp},
          }),
        );
      } else if (request == 'start') {
        socket.add(
          jsonEncode({
            'janus': 'event',
            'plugindata': {
              'plugin': 'janus.plugin.ustreamer',
              'data': {
                'result': {'status': 'started'},
              },
            },
          }),
        );
        socket.add(
          jsonEncode({'janus': 'webrtcup', 'session_id': 4242, 'sender': 5252}),
        );
      } else if (request == 'stop') {
        socket.add(
          jsonEncode({
            'janus': 'event',
            'plugindata': {
              'data': {
                'result': {'status': 'stopped'},
              },
            },
          }),
        );
      }
    case 'keepalive':
    case 'trickle':
    case 'hangup':
    case 'destroy':
      break;
  }
}

/// A syntactically valid recv-only H.264 offer. DTLS never completes (there is
/// no real media), but libwebrtc accepts the SDP and produces an answer, which
/// is what the client-side protocol path needs to prove.
const _offerSdp =
    'v=0\r\n'
    'o=- 4611731400430051336 2 IN IP4 127.0.0.1\r\n'
    's=-\r\n'
    't=0 0\r\n'
    'a=group:BUNDLE 0\r\n'
    'a=msid-semantic: WMS janus\r\n'
    'm=video 9 UDP/TLS/RTP/SAVPF 96\r\n'
    'c=IN IP4 0.0.0.0\r\n'
    'a=rtcp:9 IN IP4 0.0.0.0\r\n'
    'a=ice-ufrag:abcd\r\n'
    'a=ice-pwd:abcdefghijklmnopqrstuvwx\r\n'
    'a=ice-options:trickle\r\n'
    'a=fingerprint:sha-256 '
    '11:22:33:44:55:66:77:88:99:AA:BB:CC:DD:EE:FF:00:'
    '11:22:33:44:55:66:77:88:99:AA:BB:CC:DD:EE:FF:00\r\n'
    'a=setup:actpass\r\n'
    'a=mid:0\r\n'
    'a=sendonly\r\n'
    'a=rtcp-mux\r\n'
    'a=rtpmap:96 H264/90000\r\n'
    'a=fmtp:96 level-asymmetry-allowed=1;packetization-mode=1;'
    'profile-level-id=42e01f\r\n'
    'a=ssrc:1234 cname:janus\r\n';

void _json(HttpRequest request, Map<String, dynamic> body) async {
  request.response.headers.contentType = ContentType.json;
  request.response.write(jsonEncode(body));
  await request.response.close();
}

String? _arg(List<String> args, String name) {
  final index = args.indexOf(name);
  if (index < 0 || index + 1 >= args.length) return null;
  return args[index + 1];
}

/// 1x1 grey JPEG used by `/api/streamer/snapshot`.
final _tinyJpeg = base64Decode(
  '/9j/4AAQSkZJRgABAQEAYABgAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRof'
  'Hh0aHBwgJC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/wAALCAABAAEBAREA/8QAFAAB'
  'AAAAAAAAAAAAAAAAAAAACf/EABQQAQAAAAAAAAAAAAAAAAAAAAD/2gAIAQEAAD8AKp//2Q==',
);
