// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glkvm/src/pointer_coalescer.dart';

void main() {
  test('collapses a burst of moves into one send', () {
    fakeAsync((async) {
      final sent = <(double, double)>[];
      final coalescer = PointerCoalescer(
        send: (x, y) => sent.add((x, y)),
        interval: const Duration(milliseconds: 8),
      );
      for (var i = 0; i < 50; i++) {
        coalescer.submit(i / 100, 0.5);
      }
      async.elapse(const Duration(milliseconds: 8));
      expect(sent, hasLength(1));
      expect(sent.single.$1, closeTo(0.49, 1e-9));
    });
  });

  test('flushes at most once per interval across a long burst', () {
    fakeAsync((async) {
      final sent = <(double, double)>[];
      final coalescer = PointerCoalescer(
        send: (x, y) => sent.add((x, y)),
        interval: const Duration(milliseconds: 8),
      );
      for (var frame = 0; frame < 5; frame++) {
        for (var i = 0; i < 20; i++) {
          coalescer.submit(frame / 10, i / 100);
        }
        async.elapse(const Duration(milliseconds: 8));
      }
      expect(sent, hasLength(5));
    });
  });

  test('flushNow delivers the pending position immediately', () {
    fakeAsync((async) {
      final sent = <(double, double)>[];
      final coalescer = PointerCoalescer(
        send: (x, y) => sent.add((x, y)),
        interval: const Duration(seconds: 1),
      );
      coalescer.submit(0.25, 0.75);
      coalescer.flushNow();
      expect(sent, [(0.25, 0.75)]);
      async.elapse(const Duration(seconds: 2));
      expect(sent, hasLength(1));
    });
  });

  test('dispose drops the pending position', () {
    fakeAsync((async) {
      final sent = <(double, double)>[];
      final coalescer = PointerCoalescer(
        send: (x, y) => sent.add((x, y)),
        interval: const Duration(milliseconds: 8),
      );
      coalescer.submit(0.1, 0.2);
      coalescer.dispose();
      async.elapse(const Duration(milliseconds: 50));
      expect(sent, isEmpty);
    });
  });
}
