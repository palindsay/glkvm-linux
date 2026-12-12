// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'package:flutter_test/flutter_test.dart';
import 'package:glkvm/src/session/stream_metrics.dart';

Map<String, dynamic> _inbound({
  required int framesReceived,
  required int framesDecoded,
  required int bytes,
  double decodeTime = 0,
  int lost = 0,
  double jitter = 0.002,
  int dropped = 0,
}) => {
  'id': 'inbound-1',
  'type': 'inbound-rtp',
  'values': {
    'kind': 'video',
    'framesReceived': framesReceived,
    'framesDecoded': framesDecoded,
    'bytesReceived': bytes,
    'totalDecodeTime': decodeTime,
    'packetsLost': lost,
    'jitter': jitter,
    'framesDropped': dropped,
    'frameWidth': 1920,
    'frameHeight': 1080,
    'codec': {'mimeType': 'video/H264'},
  },
};

Map<String, dynamic> _pair(double rtt) => {
  'id': 'pair-1',
  'type': 'candidate-pair',
  'values': {'state': 'succeeded', 'currentRoundTripTime': rtt},
};

void main() {
  test('computes rates from consecutive cumulative reports', () {
    final tracker = StreamMetricsTracker();
    final t0 = DateTime(2026, 1, 1, 0, 0, 0);
    tracker.update([
      _inbound(framesReceived: 1000, framesDecoded: 1000, bytes: 100000),
      _pair(0.02),
    ], t0);

    final metrics = tracker.update([
      _inbound(
        framesReceived: 1060,
        framesDecoded: 1060,
        bytes: 400000,
        decodeTime: 0.48,
      ),
      _pair(0.03),
    ], t0.add(const Duration(seconds: 1)))!;

    expect(metrics.framesPerSecond, closeTo(60, 0.01));
    expect(metrics.bitrateKbps, closeTo(2400, 1));
    expect(metrics.decodeMillisPerFrame, closeTo(8, 0.01));
    expect(metrics.roundTripMillis, closeTo(30, 0.01));
    expect(metrics.jitterMillis, closeTo(2, 0.01));
    expect(metrics.frameWidth, 1920);
    expect(metrics.codec, 'video/H264');
    expect(metrics.healthy, isTrue);
  });

  test('first sample has no rates but still reports geometry', () {
    final tracker = StreamMetricsTracker();
    final metrics = tracker.update([
      _inbound(framesReceived: 10, framesDecoded: 10, bytes: 1000),
    ], DateTime(2026))!;
    expect(metrics.framesPerSecond, isNull);
    expect(metrics.bitrateKbps, isNull);
    expect(metrics.frameWidth, 1920);
  });

  test('flags loss and drops as unhealthy', () {
    final tracker = StreamMetricsTracker();
    final t0 = DateTime(2026);
    tracker.update([
      _inbound(framesReceived: 0, framesDecoded: 0, bytes: 0),
    ], t0);
    final metrics = tracker.update([
      _inbound(
        framesReceived: 30,
        framesDecoded: 25,
        bytes: 50000,
        lost: 4,
        dropped: 5,
      ),
    ], t0.add(const Duration(seconds: 1)))!;
    expect(metrics.packetsLostDelta, 4);
    expect(metrics.framesDroppedDelta, 5);
    expect(metrics.healthy, isFalse);
  });

  test('returns null when there is no video report', () {
    final tracker = StreamMetricsTracker();
    expect(
      tracker.update([
        {'id': 'x', 'type': 'transport', 'values': {}},
      ], DateTime(2026)),
      isNull,
    );
  });

  test('describe renders a single diagnostics line', () {
    final tracker = StreamMetricsTracker();
    const metrics = StreamMetrics(
      framesPerSecond: 59.5,
      bitrateKbps: 8000,
      decodeMillisPerFrame: 3.2,
      roundTripMillis: 12,
      frameWidth: 1920,
      frameHeight: 1080,
    );
    final line = tracker.describe(metrics);
    expect(line, contains('59.5 fps'));
    expect(line, contains('8000 kbps'));
    expect(line, contains('1920x1080'));
    expect(line, isNot(contains('degraded')));
  });

  test('ema smooths and clamps at zero', () {
    final ema = Ema(0.5);
    ema.add(60);
    ema.add(60);
    expect(ema.smoothed, closeTo(60, 1e-9));
    ema.add(0);
    expect(ema.smoothed, closeTo(30, 1e-9));
  });
}
