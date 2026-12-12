// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:kvm_core/kvm_core.dart';

import 'stream_metrics.dart';
import 'video_peer.dart';

/// Connection phases surfaced to the UI.
enum SessionPhase { idle, loggingIn, connecting, streaming, error, closed }

/// Drives a KVM session: auth, state channel, Janus signaling, WebRTC media and
/// HID input.
///
/// Everything external is injected so the orchestration can be tested without a
/// device or the native WebRTC plugin.
class SessionController extends ChangeNotifier {
  SessionController({
    required this.client,
    required this.events,
    required this.janus,
    required this.peer,
    this.videoFormat = 0,
    this.orientation = 0,
    this.onLog = _noop,
  });

  final KvmdClient client;
  final KvmdEventsClient events;
  final JanusSignaling janus;
  final VideoPeer peer;

  /// Diagnostics sink. The session page replaces this with its own log panel
  /// when a controller is injected.
  void Function(String message) onLog;

  int videoFormat;
  int orientation;

  SessionPhase phase = SessionPhase.idle;
  String? errorMessage;
  KvmdInfo? info;
  HidState? hidState;
  AtxState? atxState;
  StreamerState? streamerState;
  bool videoLive = false;
  bool hidOverDataChannel = false;

  /// Remote audio playback is muted by the user.
  bool audioMuted = false;

  /// HID mouse output is relative (`usb_rel`) instead of absolute.
  bool relativeMouse = false;

  /// Last virtual-media state read from the device, if any.
  MsdState? msdState;

  StreamSubscription<JanusEvent>? _janusSub;
  StreamSubscription<KvmdEvent>? _eventSub;
  bool _disposed = false;
  int _lastKeyFrameAt = 0;

  /// Live stream health, refreshed once per second while streaming.
  StreamMetrics? metrics;
  final _metricsTracker = StreamMetricsTracker();
  Timer? _metricsTimer;

  /// Poll interval for [metrics]; tests call [pollMetrics] directly instead of
  /// waiting on the timer.
  Duration metricsInterval = const Duration(seconds: 1);

  bool get isStreaming => phase == SessionPhase.streaming;

  /// Pulls `getStats()` from the peer and refreshes [metrics]. Safe to call at
  /// any time; a peer that is not connected returns null and nothing changes.
  Future<StreamMetrics?> pollMetrics() async {
    if (_disposed) return null;
    try {
      final reports = await peer.stats();
      final next = _metricsTracker.update(reports, DateTime.now());
      if (next == null) return null;
      metrics = next;
      notifyListeners();
      return next;
    } catch (error) {
      onLog('Metrics poll failed: $error');
      return null;
    }
  }

  void _startMetricsPolling() {
    _metricsTimer?.cancel();
    _metricsTimer = Timer.periodic(metricsInterval, (_) => pollMetrics());
  }

  /// Logs in, loads device info, opens the state channel and negotiates media.
  Future<void> connect(String user, String password) async {
    _setPhase(SessionPhase.loggingIn);
    try {
      await client.login(user, password);
      onLog('Authenticated with device');
      info = await client.getInfo();
      onLog(
        'Device ${info?.model ?? 'unknown'} firmware '
        '${info?.serverVersion ?? '?'}',
      );
      _setPhase(SessionPhase.connecting);
      await _openStateChannel();
      await peer.initialize();
      await peer.openHidChannel(
        onMessage: (data) => onLog('HID channel data: ${data.length} bytes'),
        onState: (open) {
          hidOverDataChannel = open;
          notifyListeners();
        },
      );
      peer.onLocalCandidate((candidate) => janus.sendTrickle(candidate));
      peer.onRemoteVideo(() {
        videoLive = true;
        _setPhase(SessionPhase.streaming);
      });
      _janusSub = janus.events.listen(
        _onJanusEvent,
        onError: (Object e) => _fail('Signaling error: $e'),
      );
      await janus.start();
      janus.sendFeatures();
      janus.sendWatch(
        videoFormat: videoFormat,
        orientation: orientation,
        audio: true,
      );
      onLog('Watching stream (format ${videoFormat == 1 ? 'H.265' : 'H.264'})');
      _setPhase(SessionPhase.streaming);
      _startMetricsPolling();
    } catch (error) {
      _fail('$error');
    }
  }

  Future<void> _openStateChannel() async {
    _eventSub = events.events.listen(
      _onDeviceEvent,
      onError: (Object e) => onLog('State channel error: $e'),
    );
    await events.connect();
    onLog('State channel open');
  }

  void _onDeviceEvent(KvmdEvent event) {
    switch (event.type) {
      case 'hid':
        hidState = HidState.fromJson(event.payload);
        break;
      case 'atx':
        atxState = AtxState.fromJson(event.payload);
        break;
      case 'streamer':
        streamerState = StreamerState.fromJson(event.payload);
        break;
      default:
        return;
    }
    notifyListeners();
  }

  Future<void> _onJanusEvent(JanusEvent event) async {
    switch (event) {
      case JanusOffer(:final jsep):
        try {
          final answer = await peer.acceptOffer(jsep['sdp'] as String);
          janus.sendAnswer({'type': 'answer', 'sdp': answer});
          onLog('Answered offer');
        } catch (error) {
          _fail('Failed to answer offer: $error');
        }
      case JanusRemoteCandidate(:final candidate):
        await peer.addRemoteCandidate(candidate);
      case JanusStarted():
        onLog('Stream started');
      case JanusStopped():
        videoLive = false;
        notifyListeners();
      case JanusError(:final message):
        _fail('Gateway error: $message');
      case JanusHangup():
        if (phase != SessionPhase.closed) {
          videoLive = false;
          notifyListeners();
        }
    }
  }

  // ---------------------------------------------------------------------
  // Input

  /// Delay between keystrokes when typing a pasted string. Tests set this to
  /// zero so the whole string is delivered synchronously.
  Duration typingInterval = const Duration(milliseconds: 12);

  /// Presses a key chord (e.g. `Ctrl+Alt+Del`) as one combination: modifiers
  /// stay down until the final key has been pressed.
  void sendCombo(List<String> codes) {
    for (final event in comboEvents(codes)) {
      sendKey(event.code, state: event.state);
    }
  }

  /// Types [text] into the target one character at a time. Characters the
  /// client cannot map (non-ASCII) are skipped and reported in the log.
  Future<void> typeText(String text) async {
    final skipped = <String>[];
    final events = textKeyEvents(text, skipped: skipped);
    if (skipped.isNotEmpty) {
      onLog('Typed text skipped unsupported characters: ${skipped.join()}');
    }
    for (final event in events) {
      sendKey(event.code, state: event.state);
      if (typingInterval > Duration.zero) {
        await Future<void>.delayed(typingInterval);
      }
    }
    onLog('Typed ${text.length} characters');
  }

  void sendKey(String code, {required bool state}) {
    if (hidOverDataChannel) {
      peer.sendHid(HidCodec.key(code, state: state));
    } else {
      events.sendKey(code, state: state);
    }
  }

  /// Absolute pointer move. [fx]/[fy] are 0..1 inside the remote screen.
  void sendPointer(double fx, double fy, {bool pressed = false}) {
    final x = HidCodec.normalizedToAbsolute(fx);
    final y = HidCodec.normalizedToAbsolute(fy);
    if (hidOverDataChannel) {
      peer.sendHid(HidCodec.mouseMove(x, y));
    } else {
      events.sendMouseMove(x, y);
    }
  }

  void sendMouseButton(String button, {required bool state}) {
    if (hidOverDataChannel) {
      peer.sendHid(HidCodec.mouseButton(button, state: state));
    } else {
      events.sendMouseButton(button, state: state);
    }
  }

  void sendWheel(double dx, double dy) {
    final deltas = <(int, int)>[(dx.round(), dy.round())];
    if (hidOverDataChannel) {
      peer.sendHid(HidCodec.mouseWheel(deltas));
    } else {
      events.sendMouseWheel(deltas);
    }
  }

  void sendRelative(int dx, int dy) {
    if (hidOverDataChannel) {
      peer.sendHid(HidCodec.mouseRelative([(dx, dy)]));
    } else {
      events.sendMouseRelative([(dx, dy)]);
    }
  }

  /// Requests a keyframe by asking the plugin to restart the watch.
  Future<void> requestKeyframe() async {
    if (_lastKeyFrameAt != 0 &&
        DateTime.now().millisecondsSinceEpoch - _lastKeyFrameAt < 500) {
      return;
    }
    _lastKeyFrameAt = DateTime.now().millisecondsSinceEpoch;
    janus.sendWatch(videoFormat: videoFormat, orientation: orientation);
  }

  // ---------------------------------------------------------------------
  // Device actions

  Future<void> atxClick(String button) async {
    await client.atxClick(button);
    onLog('ATX $button');
  }

  Future<void> atxPower(String action) async {
    await client.atxPower(action);
    onLog('ATX power $action');
  }

  Future<void> setVideoFormat(int format) async {
    videoFormat = format;
    await client.setStreamerParams({'video_format': format});
    janus.sendWatch(videoFormat: format, orientation: orientation);
    notifyListeners();
  }

  /// Mutes or unmutes the remote machine's audio.
  Future<void> setAudioMuted(bool muted) async {
    audioMuted = muted;
    await peer.setAudioMuted(muted);
    onLog(muted ? 'Audio muted' : 'Audio unmuted');
    notifyListeners();
  }

  /// Switches the device's mouse gadget between absolute and relative output.
  ///
  /// Relative mode is what games and some legacy OSes need; absolute is the
  /// default for desktop control.
  Future<void> setRelativeMouse(bool relative) async {
    relativeMouse = relative;
    await client.setHidParams({'mouse_output': relative ? 'usb_rel' : 'usb'});
    onLog('Mouse output: ${relative ? 'relative' : 'absolute'}');
    notifyListeners();
  }

  /// Reads `/api/msd` and stores the result.
  Future<MsdState?> refreshMsd() async {
    try {
      msdState = await client.getMsdState();
      notifyListeners();
      return msdState;
    } on KvmdException catch (error) {
      onLog('Virtual media unavailable: ${error.message}');
      return null;
    }
  }

  /// Selects a stored image as the presented drive.
  Future<void> mountMsd(String image, {bool cdrom = false}) async {
    await client.setMsdParams(image: image, cdrom: cdrom, rw: false);
    await client.setMsdConnected(true);
    onLog('Mounted $image');
    await refreshMsd();
  }

  /// Detaches the presented drive from the target.
  Future<void> unmountMsd() async {
    await client.setMsdConnected(false);
    onLog('Virtual media detached');
    await refreshMsd();
  }

  /// Grabs one JPEG frame from the device and writes it to [path].
  Future<String> saveScreenshot(String path) async {
    final bytes = await client.snapshot();
    await File(path).writeAsBytes(bytes, flush: true);
    onLog('Screenshot saved to $path');
    return path;
  }

  void _setPhase(SessionPhase value) {
    phase = value;
    notifyListeners();
  }

  void _fail(String message) {
    errorMessage = message;
    phase = SessionPhase.error;
    onLog(message);
    notifyListeners();
  }

  Future<void> disconnect() async {
    if (_disposed) return;
    _disposed = true;
    _metricsTimer?.cancel();
    _metricsTimer = null;
    _setPhase(SessionPhase.closed);
    await _janusSub?.cancel();
    await _eventSub?.cancel();
    janus.sendStop();
    await janus.close();
    await events.close();
    await peer.dispose();
    client.close();
  }

  @override
  void dispose() {
    unawaited(disconnect());
    super.dispose();
  }
}

/// Convenience factory used by the UI.
SessionController createLiveSession({
  required Uri baseUri,
  required void Function(String message) onLog,
}) {
  final client = KvmdClient(baseUri);
  return SessionController(
    client: client,
    events: KvmdEventsClient(client.wsUri),
    janus: JanusSignaling(client.janusWsUri),
    peer: _peerFactory(),
    onLog: onLog,
  );
}

/// Overridden at startup with the real libwebrtc peer; kept as a function so
/// tests can import this file without touching the plugin.
VideoPeer Function() _peerFactory = () =>
    throw StateError('peer factory not configured');

void configurePeerFactory(VideoPeer Function() factory) {
  _peerFactory = factory;
}

void _noop(String message) {}
