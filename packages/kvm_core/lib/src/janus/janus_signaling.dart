// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

/// Janus WebRTC signaling for the `janus.plugin.ustreamer` plugin.
///
/// Recovered from the firmware client (`ensureJanus`/`attachJanus`/`sendWatch`/
/// `sendStart` in `usr/share/kvmd/glweb/assets/index-*.js`). The device serves
/// Janus on `wss://<host>/janus/ws?auth_token=...`; the client:
///
/// 1. `{"janus":"create"}` -> session id
/// 2. `{"janus":"attach","plugin":"janus.plugin.ustreamer"}` -> handle id
/// 3. `{"janus":"message","body":{"request":"features"}}`
/// 4. `{"janus":"message","body":{"request":"watch","params":{...}}}`
/// 5. receives an event carrying a JSEP offer
/// 6. `{"janus":"message","body":{"request":"start"},"jsep":<answer>}`
/// 7. trickles ICE candidates, answers keepalives
///
/// The peer connection itself lives in the app layer (libwebrtc); this class
/// only speaks the signaling protocol.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// A parsed signaling event.
sealed class JanusEvent {
  const JanusEvent();
}

/// The plugin offers a stream; answer with [JanusSignaling.sendAnswer].
class JanusOffer extends JanusEvent {
  const JanusOffer(this.jsep);
  final Map<String, dynamic> jsep;

  @override
  String toString() => 'JanusOffer(${jsep['type']})';
}

/// The plugin confirmed the stream is running.
class JanusStarted extends JanusEvent {
  const JanusStarted();
}

/// The plugin reported the stream stopped.
class JanusStopped extends JanusEvent {
  const JanusStopped();
}

/// A remote ICE candidate was trickled to us.
class JanusRemoteCandidate extends JanusEvent {
  const JanusRemoteCandidate(this.candidate);
  final Map<String, dynamic> candidate;
}

/// Fatal signaling error, including plugin `error_code`/`error` payloads.
class JanusError extends JanusEvent {
  const JanusError(this.message, {this.code});
  final String message;
  final int? code;

  @override
  String toString() => 'JanusError($code): $message';
}

/// The session was destroyed or hung up.
class JanusHangup extends JanusEvent {
  const JanusHangup();
}

class JanusSignaling {
  JanusSignaling(
    this.wsUri, {
    this.keepalive = const Duration(seconds: 30),
    this.connectTimeout = const Duration(seconds: 10),
  });

  final Uri wsUri;
  final Duration keepalive;
  final Duration connectTimeout;

  WebSocket? _socket;
  Timer? _keepaliveTimer;
  int? _sessionId;
  int? _handleId;
  int _transaction = 0;
  bool _closed = false;

  final _events = StreamController<JanusEvent>.broadcast();
  final _sessionReady = Completer<void>();
  final _handleReady = Completer<void>();

  Stream<JanusEvent> get events => _events.stream;
  int? get sessionId => _sessionId;
  int? get handleId => _handleId;
  bool get isConnected => _socket != null;

  /// Connects, creates a session and attaches the ustreamer plugin. Completes
  /// when the handle is ready to accept `watch`.
  Future<void> start() async {
    if (_socket != null) return;
    final socket = await WebSocket.connect(
      wsUri.toString(),
    ).timeout(connectTimeout);
    _socket = socket;
    socket.listen(
      _onFrame,
      onDone: _onDone,
      onError: _onError,
      cancelOnError: false,
    );
    _send({'janus': 'create', 'transaction': _nextTransaction()});
    await _sessionReady.future.timeout(connectTimeout);
    _send({
      'janus': 'attach',
      'plugin': 'janus.plugin.ustreamer',
      'opaque_id': 'glkvm-linux-${Random().nextInt(1 << 32)}',
      'transaction': _nextTransaction(),
    });
    await _handleReady.future.timeout(connectTimeout);
    _keepaliveTimer = Timer.periodic(keepalive, (_) => _keepaliveTick());
  }

  /// Requests the plugin's capabilities. Optional; the device does not require
  /// it, but the firmware client sends it and some firmware builds answer with
  /// the supported video formats.
  void sendFeatures() {
    _sendMessage({'request': 'features'});
  }

  /// Starts watching the stream.
  ///
  /// [videoFormat] is 0 for H.264 and 1 for H.265 (the plugin enum in the
  /// firmware client). [orientation] is 0/90/180/270.
  void sendWatch({
    bool video = true,
    bool audio = false,
    bool mic = false,
    bool camera = false,
    int orientation = 0,
    int videoFormat = 0,
  }) {
    _sendMessage({
      'request': 'watch',
      'params': {
        'orientation': orientation,
        'audio': audio,
        'video': video,
        'mic': mic,
        'camera': camera,
        'video_format': videoFormat,
      },
    });
  }

  /// Sends the SDP answer produced by the peer connection after [JanusOffer].
  void sendAnswer(Map<String, dynamic> jsep) {
    _send({
      'janus': 'message',
      'body': {'request': 'start'},
      'jsep': jsep,
      'transaction': _nextTransaction(),
    });
  }

  /// Trickles one local ICE candidate.
  void sendTrickle(Map<String, dynamic> candidate) {
    _send({
      'janus': 'trickle',
      'candidate': candidate,
      'transaction': _nextTransaction(),
    });
  }

  /// Signals end-of-candidates (empty candidate object).
  void sendTrickleComplete() {
    _send({
      'janus': 'trickle',
      'candidate': {'completed': true},
      'transaction': _nextTransaction(),
    });
  }

  /// Stops the stream and hangs up the handle.
  void sendStop() {
    _sendMessage({'request': 'stop'});
    if (_handleId != null) {
      _send({
        'janus': 'hangup',
        'handle_id': _handleId,
        'transaction': _nextTransaction(),
      });
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _keepaliveTimer?.cancel();
    _keepaliveTimer = null;
    final socket = _socket;
    _socket = null;
    try {
      if (_sessionId != null) {
        socket?.add(
          jsonEncode({
            'janus': 'destroy',
            'session_id': _sessionId,
            'transaction': _nextTransaction(),
          }),
        );
        await Future<void>.delayed(const Duration(milliseconds: 30));
      }
    } catch (_) {
      // Socket already gone.
    }
    await socket?.close();
    if (!_events.isClosed) await _events.close();
  }

  // ---------------------------------------------------------------------

  String _nextTransaction() => 'tx${_transaction++}';

  void _sendMessage(Map<String, dynamic> body) {
    _send({
      'janus': 'message',
      'body': body,
      'transaction': _nextTransaction(),
    });
  }

  void _send(Map<String, dynamic> payload) {
    final socket = _socket;
    if (socket == null || socket.readyState != WebSocket.open) return;
    socket.add(jsonEncode(payload));
  }

  void _keepaliveTick() {
    if (_sessionId == null) return;
    _send({
      'janus': 'keepalive',
      'session_id': _sessionId,
      'transaction': _nextTransaction(),
    });
  }

  void _onFrame(dynamic data) {
    if (data is! String) return;
    Map<String, dynamic> json;
    try {
      json = jsonDecode(data) as Map<String, dynamic>;
    } on FormatException {
      return;
    }
    _dispatch(json);
  }

  void _dispatch(Map<String, dynamic> json) {
    final kind = json['janus'];
    switch (kind) {
      case 'success':
        final data = json['data'];
        if (data is Map<String, dynamic> && data['id'] is num) {
          final id = (data['id'] as num).toInt();
          if (!_sessionReady.isCompleted) {
            _sessionId = id;
            _sessionReady.complete();
          } else if (!_handleReady.isCompleted) {
            _handleId = id;
            _handleReady.complete();
          }
        }
      case 'event':
        _handleEvent(json);
      case 'trickle':
        final candidate = json['candidate'];
        if (candidate is Map<String, dynamic> && candidate.isNotEmpty) {
          _emit(JanusRemoteCandidate(candidate));
        }
      case 'webrtcup':
      case 'ack':
      case 'keepalive':
        break;
      case 'hangup':
        _emit(const JanusHangup());
      case 'detached':
        _emit(const JanusHangup());
      case 'error':
        final error = json['error'];
        final code = error is Map ? (error['code'] as num?)?.toInt() : null;
        final reason = error is Map ? '${error['reason']}' : '$error';
        _emit(JanusError(reason, code: code));
      case 'slowlink':
        break;
    }
  }

  void _handleEvent(Map<String, dynamic> json) {
    final jsep = json['jsep'];
    if (jsep is Map<String, dynamic> && jsep['sdp'] is String) {
      _emit(JanusOffer(Map<String, dynamic>.from(jsep)));
      return;
    }
    final pluginData = json['plugindata'];
    final data = pluginData is Map ? pluginData['data'] : null;
    if (data is Map<String, dynamic>) {
      if (data['error_code'] != null || data['error'] != null) {
        _emit(
          JanusError(
            '${data['error'] ?? 'plugin error'}',
            code: (data['error_code'] as num?)?.toInt(),
          ),
        );
        return;
      }
      final result = data['result'];
      if (result is Map && result['status'] == 'started') {
        _emit(const JanusStarted());
      } else if (result is Map && result['status'] == 'stopped') {
        _emit(const JanusStopped());
      }
    }
  }

  void _emit(JanusEvent event) {
    if (!_events.isClosed) _events.add(event);
  }

  void _onDone() {
    _socket = null;
    if (!_sessionReady.isCompleted) {
      _sessionReady.completeError(
        const SocketException('Janus socket closed during setup'),
      );
    }
    if (!_handleReady.isCompleted) {
      _handleReady.completeError(
        const SocketException('Janus socket closed during attach'),
      );
    }
    _emit(const JanusHangup());
  }

  void _onError(Object error, StackTrace stack) {
    if (!_events.isClosed) _events.addError(error, stack);
  }
}
