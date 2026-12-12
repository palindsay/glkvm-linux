// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'dart:math' as math;

/// One sample of live stream health, derived from WebRTC `getStats()` reports.
///
/// Deltas are computed against the previous sample, so [framesPerSecond] and
/// [bitrateKbps] are rates over the interval, not lifetime averages.
class StreamMetrics {
  const StreamMetrics({
    this.framesPerSecond,
    this.bitrateKbps,
    this.decodeMillisPerFrame,
    this.jitterMillis,
    this.packetsLostDelta,
    this.roundTripMillis,
    this.frameWidth,
    this.frameHeight,
    this.codec,
    this.framesDroppedDelta,
  });

  final double? framesPerSecond;
  final double? bitrateKbps;
  final double? decodeMillisPerFrame;
  final double? jitterMillis;
  final int? packetsLostDelta;
  final double? roundTripMillis;
  final int? frameWidth;
  final int? frameHeight;
  final String? codec;
  final int? framesDroppedDelta;

  /// True when the stream looks healthy for interactive work: at least 20 fps,
  /// low decode cost and no meaningful loss.
  bool get healthy =>
      (framesPerSecond ?? 0) >= 20 &&
      (decodeMillisPerFrame ?? 0) <= 16 &&
      (packetsLostDelta ?? 0) == 0;

  @override
  String toString() =>
      'StreamMetrics(fps: $framesPerSecond, kbps: $bitrateKbps, '
      'decodeMs: $decodeMillisPerFrame, rttMs: $roundTripMillis, '
      'lost: $packetsLostDelta, ${frameWidth}x$frameHeight, $codec)';
}

/// Stateful parser: WebRTC reports are cumulative counters, so rates need a
/// previous snapshot. Feed it every poll and it returns the delta since the
/// last one.
class StreamMetricsTracker {
  Map<String, double>? _previous;
  DateTime? _previousAt;

  /// Consumes raw `getStats()` reports (each `{id, type, values}`) and returns
  /// metrics for the interval since the previous call, or null when no video
  /// report is present.
  StreamMetrics? update(List<Map<String, dynamic>> reports, DateTime now) {
    Map<String, dynamic>? inbound;
    Map<String, dynamic>? pair;
    for (final report in reports) {
      final type = report['type'];
      final values = report['values'];
      if (values is! Map) continue;
      if (type == 'inbound-rtp') {
        final kind = values['kind'] ?? values['mediaType'];
        if (kind == 'video') inbound = Map<String, dynamic>.from(values);
      } else if (type == 'candidate-pair') {
        if (values['state'] == 'succeeded' || pair == null) {
          pair = Map<String, dynamic>.from(values);
        }
      }
    }
    if (inbound == null) return null;

    double? num_(Object? value) => value is num ? value.toDouble() : null;

    final counters = <String, double>{
      for (final key in [
        'framesReceived',
        'framesDecoded',
        'framesDropped',
        'bytesReceived',
        'packetsLost',
        'totalDecodeTime',
        'jitter',
      ])
        if (num_(inbound[key]) != null) key: num_(inbound[key])!,
    };

    final frameWidth = (num_(inbound['frameWidth']))?.toInt();
    final frameHeight = (num_(inbound['frameHeight']))?.toInt();
    final codec = inbound['codec'] is Map
        ? (inbound['codec'] as Map)['mimeType'] as String?
        : inbound['codecId'] as String?;

    final previous = _previous;
    final previousAt = _previousAt;
    final elapsedMs = previousAt == null
        ? null
        : now.difference(previousAt).inMilliseconds.toDouble();
    _previous = counters;
    _previousAt = now;

    double? rate(String key, {double scale = 1}) {
      final current = counters[key];
      final before = previous?[key];
      if (current == null ||
          before == null ||
          elapsedMs == null ||
          elapsedMs <= 0) {
        return null;
      }
      return (current - before) / elapsedMs * 1000 * scale;
    }

    final decodeFrames = rate('framesDecoded');
    final decodeTime = rate('totalDecodeTime');
    final decodeMillis =
        decodeFrames != null && decodeFrames > 0 && decodeTime != null
        ? decodeTime / decodeFrames * 1000
        : null;

    final jitterSeconds = num_(inbound['jitter']);
    final rttSeconds = pair == null ? null : num_(pair['currentRoundTripTime']);

    return StreamMetrics(
      framesPerSecond: rate('framesReceived'),
      bitrateKbps: rate('bytesReceived', scale: 8 / 1000),
      decodeMillisPerFrame: decodeMillis,
      jitterMillis: jitterSeconds == null ? null : jitterSeconds * 1000,
      packetsLostDelta: rate('packetsLost')?.round(),
      framesDroppedDelta: rate('framesDropped')?.round(),
      roundTripMillis: rttSeconds == null ? null : rttSeconds * 1000,
      frameWidth: frameWidth,
      frameHeight: frameHeight,
      codec: codec,
    );
  }

  /// Rolling summary for the diagnostics log.
  String describe(StreamMetrics metrics) {
    final fps = metrics.framesPerSecond?.toStringAsFixed(1) ?? '?';
    final kbps = metrics.bitrateKbps?.toStringAsFixed(0) ?? '?';
    final decode = metrics.decodeMillisPerFrame?.toStringAsFixed(1) ?? '?';
    final rtt = metrics.roundTripMillis?.toStringAsFixed(1) ?? '?';
    final lost = metrics.packetsLostDelta ?? 0;
    final dropped = metrics.framesDroppedDelta ?? 0;
    final size = metrics.frameWidth != null && metrics.frameHeight != null
        ? '${metrics.frameWidth}x${metrics.frameHeight}'
        : '?';
    return 'stream $fps fps, $kbps kbps, decode $decode ms, rtt $rtt ms, '
        'lost $lost, dropped $dropped, $size'
        '${metrics.healthy ? '' : ' (degraded)'}';
  }
}

/// Exponential moving average, used to smooth the fps chip so it does not
/// flicker on every poll.
class Ema {
  Ema(this.alpha);

  final double alpha;
  double? value;

  void add(double sample) {
    final current = value;
    value = current == null ? sample : current + alpha * (sample - current);
  }

  double? get smoothed => value == null ? null : math.max(0, value!);
}
