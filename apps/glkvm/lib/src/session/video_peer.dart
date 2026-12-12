// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'dart:typed_data';

/// Transport-agnostic peer connection used by [SessionController].
///
/// The production implementation is [WebRtcVideoPeer]; tests inject a fake so
/// the controller logic can be exercised without the native plugin.
abstract class VideoPeer {
  /// Prepares the renderer and peer connection.
  Future<void> initialize();

  /// Applies the Janus offer and returns the local SDP answer.
  Future<String> acceptOffer(String sdp);

  /// Adds a remote ICE candidate trickled by the gateway.
  Future<void> addRemoteCandidate(Map<String, dynamic> candidate);

  /// Registers a callback for local ICE candidates that must be trickled.
  void onLocalCandidate(void Function(Map<String, dynamic> candidate) cb);

  /// Registers a callback fired when the first remote video track arrives.
  void onRemoteVideo(void Function() cb);

  /// Creates the pre-negotiated HID data channel (SCTP stream id 1).
  Future<void> openHidChannel({
    required void Function(Uint8List data) onMessage,
    required void Function(bool open) onState,
  });

  /// Enables or disables playback of the remote machine's audio.
  ///
  /// Implementations flip the `enabled` flag on received audio tracks; the
  /// gateway keeps sending, so unmuting does not need a new negotiation.
  Future<void> setAudioMuted(bool muted);

  /// Enables or disables publishing the local microphone to the target.
  ///
  /// Implementations capture an audio-only stream and add its track to the peer
  /// connection; the gateway must support renegotiation for the track to reach
  /// the target.
  Future<void> setMicrophoneEnabled(bool enabled);

  /// Whether the HID data channel is currently open.
  bool get hidChannelOpen;

  /// Sends a binary HID frame over the data channel.
  void sendHid(Uint8List frame);

  /// Raw `getStats()` reports as plain maps (`{id, type, values}`), used for
  /// live stream metrics.
  Future<List<Map<String, dynamic>>> stats();

  /// The renderer object consumed by `RTCVideoView`.
  Object? get videoRenderer;

  Future<void> dispose();
}
