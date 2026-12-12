// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'dart:async';

/// Coalesces high-frequency pointer motion into at most one update per
/// [interval].
///
/// A 1000 Hz mouse produces far more `PointerMoveEvent`s than the remote device
/// can use, and each one costs a HID frame plus a data-channel packet. Sending
/// every event adds latency without adding information, so the latest position
/// is kept and flushed on a timer instead. Button presses and wheel ticks are
/// never delayed: [flushNow] sends the pending position immediately.
class PointerCoalescer {
  PointerCoalescer({
    required this.send,
    this.interval = const Duration(milliseconds: 8),
  });

  /// Invoked with the latest position (normalized 0..1) when a flush happens.
  final void Function(double fx, double fy) send;
  final Duration interval;

  double? _fx;
  double? _fy;
  Timer? _timer;

  /// Records a position. If a flush is already scheduled the older position is
  /// replaced, which is what makes this a coalescer rather than a queue.
  void submit(double fx, double fy) {
    _fx = fx;
    _fy = fy;
    _timer ??= Timer(interval, flush);
  }

  /// Sends the pending position now, if any, and clears the timer.
  void flushNow() {
    _timer?.cancel();
    _timer = null;
    flush();
  }

  /// Sends the pending position, if any. Safe to call when nothing is pending.
  void flush() {
    _timer?.cancel();
    _timer = null;
    final fx = _fx;
    final fy = _fy;
    _fx = null;
    _fy = null;
    if (fx == null || fy == null) return;
    send(fx, fy);
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
    _fx = null;
    _fy = null;
  }
}
