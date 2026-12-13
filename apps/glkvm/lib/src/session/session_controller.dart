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

  /// Target keyboard layout used for typed text (physical keys are unaffected).
  KeyboardLayout keyboardLayout = usLayout;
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

  /// Bad-link mode: send each key press as an immediate press-release pair so
  /// stuck keys cannot repeat on a lossy link.
  bool releaseKeysImmediately = false;

  /// Swap Ctrl and Meta, for macOS targets driven from a PC keyboard.
  bool swapCtrlCmd = false;

  /// The local microphone is published to the target.
  bool microphoneEnabled = false;

  /// Reconnect automatically after the stream drops.
  bool autoReconnect = true;

  /// Reconnect backoff: attempts are capped and each delay doubles.
  int maxReconnectAttempts = 3;
  Duration reconnectBaseDelay = const Duration(seconds: 2);
  int reconnectAttempt = 0;
  Timer? _reconnectTimer;
  bool _userDisconnected = false;
  String? _user;
  String? _password;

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
    _user = user;
    _password = password;
    _userDisconnected = false;
    reconnectAttempt = 0;
    await _connectFlow(user, password);
  }

  Future<void> _connectFlow(String user, String password) async {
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
        onError: (Object e) {
          _fail('Signaling error: $e');
          _scheduleReconnect();
        },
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
        _scheduleReconnect();
      case JanusHangup():
        if (phase != SessionPhase.closed) {
          videoLive = false;
          notifyListeners();
          _scheduleReconnect();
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
    final events = textKeyEvents(
      text,
      layout: keyboardLayout,
      skipped: skipped,
    );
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

  final Set<String> _held = <String>{};

  void sendKey(String code, {required bool state}) {
    final mapped = swapCtrlCmd ? _swapCtrlMeta(code) : code;
    if (state) {
      _held.add(mapped);
    } else {
      _held.remove(mapped);
    }
    _emitKey(mapped, state: state);
    if (releaseKeysImmediately && state) {
      _emitKey(mapped, state: false);
    }
  }

  static String _swapCtrlMeta(String code) {
    return switch (code) {
      'ControlLeft' => 'MetaLeft',
      'ControlRight' => 'MetaRight',
      'MetaLeft' => 'ControlLeft',
      'MetaRight' => 'ControlRight',
      _ => code,
    };
  }

  void _emitKey(String code, {required bool state}) {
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

  /// Publishes or stops the local microphone.
  Future<void> setMicrophoneEnabled(bool enabled) async {
    microphoneEnabled = enabled;
    try {
      await peer.setMicrophoneEnabled(enabled);
      onLog(enabled ? 'Microphone on' : 'Microphone off');
    } catch (error) {
      microphoneEnabled = false;
      onLog('Microphone unavailable: $error');
    }
    notifyListeners();
  }

  /// Uploads a local file to the device's virtual-media storage under its
  /// basename, then refreshes the MSD state. [onProgress] receives bytes sent
  /// and the total size.
  Future<void> uploadMsdImage(
    String localPath, {
    void Function(int sent, int? total)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final file = File(localPath);
    final name = file.uri.pathSegments.last;
    if (name.isEmpty) throw ArgumentError.value(localPath, 'localPath');
    final size = await file.length();
    await client.uploadMsdImageStream(
      name,
      file.openRead().map((chunk) => chunk),
      contentLength: size,
      onProgress: onProgress,
      isCancelled: isCancelled,
    );
    onLog('Uploaded $name ($size bytes)');
    await refreshMsd();
  }

  /// Downloads an image stored on the device into [directory].
  Future<String> downloadMsdImage(String image, String directory) async {
    final bytes = await client.readMsdImage(image);
    final path = '$directory/$image';
    await File(path).writeAsBytes(bytes, flush: true);
    onLog('Downloaded $image (${bytes.length} bytes) to $path');
    return path;
  }

  /// Attaches a remote image by URL through `/api/msd/write_remote`.
  Future<void> mountMsdUrl(String url) async {
    await client.msdWriteRemote(url);
    onLog('Attached remote image $url');
    await refreshMsd();
  }

  /// Runs OCR on the current frame and returns the recognized text.
  Future<String> ocrText({
    String langs = 'eng',
    int? left,
    int? top,
    int? right,
    int? bottom,
  }) async {
    final text = await client.snapshotText(
      langs: langs,
      left: left,
      top: top,
      right: right,
      bottom: bottom,
    );
    onLog('OCR ($langs) returned ${text.trim().length} characters');
    return text;
  }

  /// Changes a streamer parameter (resolution, fps, quality) on the device.
  Future<void> setStreamerParams(Map<String, Object?> params) async {
    await client.setStreamerParams(params);
    onLog('Streamer params: $params');
  }

  /// Releases every key the client currently holds, so a panic action cannot
  /// leave a modifier stuck down on the target.
  void releaseAllKeys() {
    for (final code in [..._held]) {
      _emitKey(code, state: false);
    }
    _held.clear();
    onLog('Released ${_held.isEmpty ? 'all held keys' : 'held keys'}');
    notifyListeners();
  }

  /// Applies a keyboard layout by id; unknown ids fall back to US.
  void setKeyboardLayout(String id) {
    keyboardLayout = layoutById(id);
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

  /// Schedules an automatic reconnect with exponential backoff, unless the
  /// user disconnected or the retry budget is exhausted.
  void _scheduleReconnect() {
    if (!autoReconnect || _disposed || _userDisconnected) return;
    if (reconnectAttempt >= maxReconnectAttempts) {
      onLog('Reconnect gave up after $reconnectAttempt attempts');
      return;
    }
    final delay = reconnectBaseDelay * (1 << reconnectAttempt);
    reconnectAttempt++;
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(delay, () async {
      if (_disposed || _userDisconnected) return;
      final user = _user;
      final password = _password;
      if (user == null || password == null) return;
      onLog('Reconnecting (attempt $reconnectAttempt)');
      await _connectFlow(user, password);
    });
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
    _userDisconnected = true;
    _reconnectTimer?.cancel();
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
