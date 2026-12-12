// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

/// `/api/ws` event channel.
///
/// The firmware client opens `wss://<host>/api/ws?auth_token=...`, sends
/// `{"event_type":"ping","event":{}}` on a timer and consumes state events
/// (`hid`, `atx`, `msd`, `streamer`, `hid_keymaps`, ...). The same socket is the
/// fallback HID transport when the WebRTC data channel is unavailable; the JSON
/// payloads come from [HidCodec].
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../hid/hid_codec.dart';

/// A single server event.
class KvmdEvent {
  const KvmdEvent(this.type, this.payload);

  final String type;
  final Map<String, dynamic> payload;

  factory KvmdEvent.fromJson(Map<String, dynamic> json) {
    final event = json['event'];
    return KvmdEvent(
      json['event_type'] as String? ?? 'unknown',
      event is Map<String, dynamic> ? event : <String, dynamic>{},
    );
  }

  @override
  String toString() => 'KvmdEvent($type)';
}

class KvmdEventsClient {
  KvmdEventsClient(this.wsUri, {this.heartbeat = const Duration(seconds: 5)});

  final Uri wsUri;

  /// Interval between `ping` messages. The device drops idle sockets.
  final Duration heartbeat;

  WebSocket? _socket;
  Timer? _pingTimer;
  final _events = StreamController<KvmdEvent>.broadcast();
  bool _closed = false;

  Stream<KvmdEvent> get events => _events.stream;
  bool get isConnected => _socket != null;

  Future<void> connect() async {
    if (_socket != null) return;
    final socket = await WebSocket.connect(wsUri.toString());
    _socket = socket;
    socket.listen(
      (data) {
        if (data is! String) return;
        try {
          final json = jsonDecode(data);
          if (json is Map<String, dynamic>) {
            _events.add(KvmdEvent.fromJson(json));
          }
        } on FormatException {
          // Ignore non-JSON frames.
        }
      },
      onDone: _handleDone,
      onError: (Object error, StackTrace stack) {
        if (!_events.isClosed) _events.addError(error, stack);
        _handleDone();
      },
      cancelOnError: false,
    );
    _startHeartbeat();
  }

  /// Sends a JSON HID event over the socket (fallback transport).
  void sendHid(Map<String, dynamic> payload) => send(payload);

  /// Convenience wrappers around [HidCodec] JSON payloads.
  void sendKey(String code, {required bool state}) =>
      sendHid(HidCodec.keyJson(code, state: state));

  void sendMouseButton(String button, {required bool state}) =>
      sendHid(HidCodec.mouseButtonJson(button, state: state));

  void sendMouseMove(int x, int y) => sendHid(HidCodec.mouseMoveJson(x, y));

  void sendMouseRelative(List<(int, int)> deltas, {bool squash = true}) =>
      sendHid(HidCodec.mouseRelativeJson(deltas, squash: squash));

  void sendMouseWheel(List<(int, int)> deltas, {bool squash = true}) =>
      sendHid(HidCodec.mouseWheelJson(deltas, squash: squash));

  void send(Map<String, dynamic> payload) {
    final socket = _socket;
    if (socket == null || socket.readyState != WebSocket.open) return;
    socket.add(jsonEncode(payload));
  }

  Future<void> close() async {
    _closed = true;
    _pingTimer?.cancel();
    _pingTimer = null;
    final socket = _socket;
    _socket = null;
    await socket?.close();
    await _events.close();
  }

  void _startHeartbeat() {
    _pingTimer?.cancel();
    _pingTimer = Timer.periodic(heartbeat, (_) {
      send(const {'event_type': 'ping', 'event': <String, dynamic>{}});
    });
  }

  void _handleDone() {
    _pingTimer?.cancel();
    _pingTimer = null;
    _socket = null;
    if (!_closed && !_events.isClosed) {
      _events.addError(const SocketException('kvmd event socket closed'));
    }
  }
}
