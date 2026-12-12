// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'dart:typed_data';

import 'package:flutter_webrtc/flutter_webrtc.dart';

import 'video_peer.dart';

/// libwebrtc-backed peer used by the running app.
///
/// The device's Janus gateway is the offerer, so this class never calls
/// `createOffer`: it applies the remote offer, produces the answer, and lets
/// libwebrtc handle ICE/DTLS/SRTP. The HID channel is pre-negotiated on SCTP
/// stream id 1, matching the firmware client and the `gl-pion` relay.
/// Maps a local ICE candidate to the JSON shape Janus expects.
///
/// Returns null for end-of-candidates, which Janus must not receive as a
/// trickle entry.
Map<String, dynamic>? iceCandidatePayload(RTCIceCandidate candidate) {
  if (candidate.candidate == null) return null;
  return {
    'candidate': candidate.candidate,
    'sdpMid': candidate.sdpMid,
    'sdpMLineIndex': candidate.sdpMLineIndex,
  };
}

/// Converts `getStats()` reports into plain maps for the metrics tracker.
List<Map<String, dynamic>> statsReportPayloads(Iterable<StatsReport> reports) {
  return [
    for (final report in reports)
      {
        'id': report.id,
        'type': report.type,
        'timestamp': report.timestamp,
        'values': report.values,
      },
  ];
}

class WebRtcVideoPeer implements VideoPeer {
  final RTCVideoRenderer renderer = RTCVideoRenderer();
  RTCPeerConnection? _pc;
  RTCDataChannel? _hid;
  void Function(Map<String, dynamic>)? _localCandidate;
  void Function()? _remoteVideo;
  void Function(bool)? _hidState;
  bool _disposed = false;
  MediaStream? _micStream;
  MediaStreamTrack? _micTrack;

  @override
  Object? get videoRenderer => renderer;

  @override
  Future<List<Map<String, dynamic>>> stats() async {
    final pc = _pc;
    if (pc == null) return const [];
    return statsReportPayloads(await pc.getStats());
  }

  @override
  Future<void> initialize() async {
    await renderer.initialize();
    _pc = await createPeerConnection({
      'iceServers': <Map<String, dynamic>>[],
      'bundlePolicy': 'max-bundle',
      'sdpSemantics': 'unified-plan',
    });
    final pc = _pc!;
    pc.onIceCandidate = (candidate) {
      if (_disposed) return;
      final cb = _localCandidate;
      if (cb == null) return;
      final payload = iceCandidatePayload(candidate);
      if (payload == null) return;
      cb(payload);
    };
    pc.onTrack = (event) {
      if (_disposed || event.streams.isEmpty) return;
      renderer.srcObject = event.streams.first;
      _remoteVideo?.call();
    };
    // The gateway sends its own candidates as trickle messages; nothing to do
    // here beyond registering, kept for completeness.
    pc.onConnectionState = (state) {
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
        _hidState?.call(false);
      }
    };
  }

  @override
  Future<String> acceptOffer(String sdp) async {
    final pc = _pc;
    if (pc == null) throw StateError('peer not initialized');
    await pc.setRemoteDescription(RTCSessionDescription(sdp, 'offer'));
    final answer = await pc.createAnswer();
    await pc.setLocalDescription(answer);
    return answer.sdp ?? '';
  }

  @override
  Future<void> addRemoteCandidate(Map<String, dynamic> candidate) async {
    final pc = _pc;
    final value = candidate['candidate'];
    if (pc == null || value is! String || value.isEmpty) return;
    await pc.addCandidate(
      RTCIceCandidate(
        value,
        candidate['sdpMid'] as String?,
        (candidate['sdpMLineIndex'] as num?)?.toInt(),
      ),
    );
  }

  @override
  void onLocalCandidate(void Function(Map<String, dynamic> candidate) cb) {
    _localCandidate = cb;
  }

  @override
  void onRemoteVideo(void Function() cb) {
    _remoteVideo = cb;
  }

  @override
  Future<void> openHidChannel({
    required void Function(Uint8List data) onMessage,
    required void Function(bool open) onState,
  }) async {
    final pc = _pc;
    if (pc == null) throw StateError('peer not initialized');
    _hidState = onState;
    final init = RTCDataChannelInit()
      ..negotiated = true
      ..id = 1
      ..ordered = true;
    final channel = await pc.createDataChannel('hid', init);
    _hid = channel;
    channel.onMessage = (message) {
      if (message.isBinary) onMessage(message.binary);
    };
    channel.onDataChannelState = (state) {
      final open = state == RTCDataChannelState.RTCDataChannelOpen;
      onState(open);
    };
  }

  @override
  Future<void> setAudioMuted(bool muted) async {
    final pc = _pc;
    if (pc == null) return;
    for (final receiver in await pc.getReceivers()) {
      final track = receiver.track;
      if (track != null && track.kind == 'audio') {
        track.enabled = !muted;
      }
    }
  }

  @override
  Future<void> setMicrophoneEnabled(bool enabled) async {
    final pc = _pc;
    if (pc == null) return;
    if (enabled) {
      _micStream ??= await navigator.mediaDevices.getUserMedia({
        'audio': true,
        'video': false,
      });
      final track = _micStream?.getAudioTracks().firstOrNull;
      if (track == null) return;
      if (_micTrack == null) {
        await pc.addTrack(track, _micStream!);
        _micTrack = track;
      }
      track.enabled = true;
    } else {
      _micTrack?.enabled = false;
    }
  }

  @override
  bool get hidChannelOpen =>
      _hid?.state == RTCDataChannelState.RTCDataChannelOpen;

  @override
  void sendHid(Uint8List frame) {
    final channel = _hid;
    if (channel == null ||
        channel.state != RTCDataChannelState.RTCDataChannelOpen) {
      return;
    }
    channel.send(RTCDataChannelMessage.fromBinary(frame));
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    await _micStream?.dispose();
    _micStream = null;
    _micTrack = null;
    await _hid?.close();
    _hid = null;
    await _pc?.close();
    _pc = null;
    await renderer.dispose();
  }
}
