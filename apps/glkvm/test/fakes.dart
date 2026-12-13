// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'dart:async';
import 'dart:typed_data';

import 'package:glkvm/src/session/video_peer.dart';
import 'package:kvm_core/kvm_core.dart';

/// Test doubles for the session orchestration. Kept in one file so both the
/// controller tests and the widget tests can use them.
class FakeClient implements KvmdClient {
  final calls = <String>[];
  bool failLogin = false;

  @override
  Uri baseUri = Uri.parse('https://device.local');

  @override
  String? token;

  @override
  Future<KvmdAuth> login(String user, String passwd, {int expire = 0}) async {
    calls.add('login:$user');
    if (failLogin) throw KvmdException('bad credentials', statusCode: 403);
    token = 'tok';
    return const KvmdAuth(token: 'tok');
  }

  @override
  Future<KvmdInfo> getInfo() async {
    calls.add('getInfo');
    return KvmdInfo.fromJson({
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
    });
  }

  @override
  Future<void> atxClick(String button) async => calls.add('atxClick:$button');

  @override
  Future<void> atxPower(String action) async => calls.add('atxPower:$action');

  @override
  Future<void> setStreamerParams(Map<String, Object?> params) async =>
      calls.add('streamer:$params');

  @override
  Future<void> setHidParams(Map<String, Object?> params) async =>
      calls.add('hid:$params');

  @override
  Future<void> setMsdConnected(bool connected) async =>
      calls.add('msdConnected:$connected');

  @override
  Future<void> msdWriteRemote(String url) async {
    calls.add('msdWriteRemote:$url');
  }

  bool failMsd = false;

  MsdState msdToReturn = const MsdState(
    enabled: true,
    online: true,
    images: ['debian.iso'],
    image: 'debian.iso',
    cdrom: true,
    connected: true,
    free: 1024,
  );

  @override
  Future<MsdState> getMsdState() async {
    calls.add('getMsdState');
    if (failMsd) throw KvmdException('no msd', statusCode: 501);
    return msdToReturn;
  }

  @override
  Future<void> setMsdParams({String? image, bool? cdrom, bool? rw}) async =>
      calls.add('msdParams:$image:$cdrom:$rw');

  @override
  Future<void> setMsdEnabled(bool enabled) async =>
      calls.add('msdEnabled:$enabled');

  final uploaded = <String, List<int>>{};
  String ocrTextToReturn = 'BIOS Setup Utility';
  final msdImages = <String, List<int>>{
    'debian.iso': [1, 2, 3],
  };

  @override
  Future<List<int>> readMsdImage(String image) async {
    calls.add('readMsdImage:$image');
    return msdImages[image] ?? const [];
  }

  @override
  Future<String> snapshotText({
    String langs = 'eng',
    int? left,
    int? top,
    int? right,
    int? bottom,
  }) async {
    calls.add('ocr:$langs');
    return ocrTextToReturn;
  }

  @override
  Future<void> uploadMsdImageStream(
    String image,
    Stream<List<int>> chunks, {
    int? contentLength,
    void Function(int sent, int? total)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final bytes = <int>[];
    await for (final chunk in chunks) {
      bytes.addAll(chunk);
      onProgress?.call(bytes.length, contentLength);
    }
    uploaded[image] = bytes;
    calls.add('uploadMsdImage:$image');
  }

  @override
  Future<void> uploadMsdImage(String image, List<int> bytes) async {
    uploaded[image] = bytes;
    calls.add('uploadMsdImage:$image');
  }

  @override
  Future<void> msdRemove(String image) async => calls.add('msdRemove:$image');

  @override
  Future<bool> isAuthenticated() async => true;

  @override
  Future<List<int>> snapshot() async {
    calls.add('snapshot');
    return [1, 2, 3];
  }

  @override
  Uri get wsUri => Uri.parse('ws://device.local/api/ws');

  @override
  Uri get janusWsUri => Uri.parse('ws://device.local/janus/ws');

  @override
  void close() {}
}

class FakeEvents implements KvmdEventsClient {
  final controller = StreamController<KvmdEvent>.broadcast();
  final sent = <Map<String, dynamic>>[];
  bool connected = false;

  @override
  Uri wsUri = Uri.parse('ws://device.local/api/ws');

  @override
  Duration heartbeat = const Duration(seconds: 5);

  @override
  Stream<KvmdEvent> get events => controller.stream;

  @override
  bool get isConnected => connected;

  @override
  Future<void> connect() async => connected = true;

  @override
  void send(Map<String, dynamic> payload) => sent.add(payload);

  @override
  void sendHid(Map<String, dynamic> payload) => sent.add(payload);

  @override
  void sendKey(String code, {required bool state}) =>
      sent.add(HidCodec.keyJson(code, state: state));

  @override
  void sendMouseButton(String button, {required bool state}) =>
      sent.add(HidCodec.mouseButtonJson(button, state: state));

  @override
  void sendMouseMove(int x, int y) => sent.add(HidCodec.mouseMoveJson(x, y));

  @override
  void sendMouseRelative(List<(int, int)> deltas, {bool squash = true}) =>
      sent.add(HidCodec.mouseRelativeJson(deltas, squash: squash));

  @override
  void sendMouseWheel(List<(int, int)> deltas, {bool squash = true}) =>
      sent.add(HidCodec.mouseWheelJson(deltas, squash: squash));

  @override
  Future<void> close() async {
    if (!controller.isClosed) await controller.close();
  }
}

class FakeJanus implements JanusSignaling {
  final controller = StreamController<JanusEvent>.broadcast();
  final sent = <String>[];
  final answers = <Map<String, dynamic>>[];
  final watchParams = <Map<String, dynamic>>[];
  final trickles = <Map<String, dynamic>>[];
  bool started = false;

  @override
  Uri wsUri = Uri.parse('ws://device.local/janus/ws');

  @override
  Duration keepalive = const Duration(seconds: 30);

  @override
  Duration connectTimeout = const Duration(seconds: 10);

  @override
  Stream<JanusEvent> get events => controller.stream;

  @override
  int? sessionId = 1;

  @override
  int? handleId = 2;

  @override
  bool get isConnected => started;

  @override
  Future<void> start() async => started = true;

  @override
  void sendFeatures() => sent.add('features');

  @override
  void sendWatch({
    bool video = true,
    bool audio = false,
    bool mic = false,
    bool camera = false,
    int orientation = 0,
    int videoFormat = 0,
  }) {
    watchParams.add({
      'video': video,
      'audio': audio,
      'orientation': orientation,
      'video_format': videoFormat,
    });
  }

  @override
  void sendAnswer(Map<String, dynamic> jsep) => answers.add(jsep);

  @override
  void sendTrickle(Map<String, dynamic> candidate) => trickles.add(candidate);

  @override
  void sendTrickleComplete() {}

  @override
  void sendStop() => sent.add('stop');

  @override
  Future<void> close() async {
    if (!controller.isClosed) await controller.close();
  }
}

class FakePeer implements VideoPeer {
  bool initialized = false;
  bool hidOpen = false;
  final hidFrames = <Uint8List>[];
  List<Map<String, dynamic>> statsReports = const [];
  String? answerSdp;
  void Function(Map<String, dynamic>)? localCandidate;
  void Function()? remoteVideo;
  void Function(bool)? hidStateCb;
  void Function(Uint8List)? hidMessage;

  bool failStats = false;

  @override
  Future<List<Map<String, dynamic>>> stats() async {
    if (failStats) throw StateError('stats unavailable');
    return statsReports;
  }

  @override
  Object? get videoRenderer => 'fake-renderer';

  @override
  Future<void> initialize() async => initialized = true;

  @override
  Future<String> acceptOffer(String sdp) async {
    answerSdp = 'answer:$sdp';
    return answerSdp!;
  }

  @override
  Future<void> addRemoteCandidate(Map<String, dynamic> candidate) async {}

  @override
  void onLocalCandidate(void Function(Map<String, dynamic>) cb) =>
      localCandidate = cb;

  @override
  void onRemoteVideo(void Function() cb) => remoteVideo = cb;

  @override
  Future<void> openHidChannel({
    required void Function(Uint8List) onMessage,
    required void Function(bool) onState,
  }) async {
    hidMessage = onMessage;
    hidStateCb = onState;
  }

  bool audioMuted = false;

  @override
  Future<void> setAudioMuted(bool muted) async => audioMuted = muted;

  bool microphoneEnabled = false;

  @override
  Future<void> setMicrophoneEnabled(bool enabled) async =>
      microphoneEnabled = enabled;

  @override
  bool get hidChannelOpen => hidOpen;

  @override
  void sendHid(Uint8List frame) => hidFrames.add(frame);

  @override
  Future<void> dispose() async {}
}

/// Stand-in for [GlCloudClient] in the cloud page tests.
class FakeCloudClient implements GlCloudClient {
  FakeCloudClient({
    this.devicesToReturn = const [],
    this.loginError,
    this.requiresTwoFactor = false,
  });

  final List<CloudDevice> devicesToReturn;
  final String? loginError;
  final bool requiresTwoFactor;
  String? lastTwoFactorCode;
  final calls = <String>[];
  String? lastEmail;
  String? lastPassword;

  @override
  Uri baseUri = Uri.parse('https://cloud.example');

  @override
  String? token;

  @override
  Future<String> login(String name, String password) async {
    calls.add('login');
    lastEmail = name;
    lastPassword = password;
    if (loginError != null) {
      throw GlCloudException(loginError!);
    }
    if (requiresTwoFactor) {
      throw const CloudTwoFactorRequired(
        pendingToken: 'pending',
        email: 'phil@example.com',
        username: 'phil',
      );
    }
    token = 'fake-token';
    return token!;
  }

  @override
  Future<String> verifyTwoFactor({
    required String pendingToken,
    required String code,
    required String email,
    String? username,
  }) async {
    calls.add('verifyTwoFactor:$code');
    lastTwoFactorCode = code;
    token = 'fake-token-2fa';
    return token!;
  }

  @override
  Future<List<CloudDevice>> devices() async {
    calls.add('devices');
    return devicesToReturn;
  }

  String? relayError;

  @override
  Future<Uri> remoteUrl({required String mac, required String ddns}) async {
    calls.add('remoteUrl:$mac/$ddns');
    if (relayError != null) throw GlCloudException(relayError!);
    return Uri.parse('https://$ddns.relay.example/connect');
  }

  @override
  void close() => calls.add('close');
}
