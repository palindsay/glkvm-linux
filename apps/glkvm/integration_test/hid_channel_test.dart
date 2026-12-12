// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

// Runs on the real Linux desktop engine (flutter test integration_test -d linux).
//
// The fake gateway cannot complete ICE/DTLS, so the SCTP datachannel path is
// exercised here with two loopback peer connections using exactly the same
// channel parameters as WebRtcVideoPeer: pre-negotiated, id 1, ordered.
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('negotiated datachannel id 1 carries binary HID frames', (
    tester,
  ) async {
    final a = await createPeerConnection({
      'iceServers': <Map<String, dynamic>>[],
    });
    final b = await createPeerConnection({
      'iceServers': <Map<String, dynamic>>[],
    });
    addTearDown(() async {
      await a.close();
      await b.close();
    });

    final init = RTCDataChannelInit()
      ..negotiated = true
      ..id = 1
      ..ordered = true;
    final ca = await a.createDataChannel('hid', init);
    final cb = await b.createDataChannel('hid', init);

    final received = <Uint8List>[];
    final opened = Completer<void>();
    cb.onMessage = (message) {
      if (message.isBinary) received.add(message.binary);
    };
    cb.onDataChannelState = (state) {
      if (state == RTCDataChannelState.RTCDataChannelOpen &&
          !opened.isCompleted) {
        opened.complete();
      }
    };

    a.onIceCandidate = (candidate) => b.addCandidate(candidate);
    b.onIceCandidate = (candidate) => a.addCandidate(candidate);

    final offer = await a.createOffer();
    await a.setLocalDescription(offer);
    await b.setRemoteDescription(offer);
    final answer = await b.createAnswer();
    await b.setLocalDescription(answer);
    await a.setRemoteDescription(answer);

    await opened.future.timeout(
      const Duration(seconds: 20),
      onTimeout: () => fail('datachannel did not open'),
    );
    expect(ca.state, RTCDataChannelState.RTCDataChannelOpen);

    // Key frame: [0x01, state, 0x04, 0x00, 0x00, 0x00, 0x00] (KeyA down).
    final frame = Uint8List.fromList([0x01, 1, 0x04, 0, 0, 0, 0]);
    ca.send(RTCDataChannelMessage.fromBinary(frame));
    final wheel = Uint8List.fromList([0x04, 0, 120]);
    ca.send(RTCDataChannelMessage.fromBinary(wheel));

    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (received.length < 2 && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(received, hasLength(2));
    expect(received[0], frame);
    expect(received[1], wheel);
  });
}
