// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

// Micro-benchmarks for the input hot path.
//
//   dart run tool/bench.dart
//
// These measure the per-event cost of the pieces this client runs for every
// pointer move and key press, so regressions are visible without a device.
import 'dart:convert';
import 'dart:typed_data';

import 'package:kvm_core/kvm_core.dart';

void _bench(String name, int iterations, void Function() body) {
  // Warm up so the JIT has compiled the hot path.
  for (var i = 0; i < iterations ~/ 10; i++) {
    body();
  }
  final watch = Stopwatch()..start();
  for (var i = 0; i < iterations; i++) {
    body();
  }
  watch.stop();
  final perOp = watch.elapsedMicroseconds / iterations;
  final opsPerSecond = 1e6 / perOp;
  print(
    '$name: ${perOp.toStringAsFixed(3)} us/op, '
    '${opsPerSecond.toStringAsFixed(0)} ops/s',
  );
}

void main() {
  final keyFrame = HidCodec.key('KeyA', state: true);
  final moveFrame = HidCodec.mouseMove(-32768, 32767);
  final wheelFrame = HidCodec.mouseWheel([(0, 120)]);
  final moveMap = {
    'event_type': 'mouse_move',
    'event': {
      'to': {'x': 100, 'y': 200},
    },
  };
  final keyMap = {
    'event_type': 'key',
    'event': {'key': 'ControlLeft', 'state': true},
  };
  final buffer = Uint8List(64);

  _bench(
    'hid key frame encode',
    200000,
    () => HidCodec.key('KeyA', state: true),
  );
  _bench('hid absolute move encode', 200000, () => HidCodec.mouseMove(1, 2));
  _bench('hid wheel encode', 200000, () => HidCodec.mouseWheel([(0, 120)]));
  _bench('json mouse move encode', 200000, () => jsonEncode(moveMap));
  _bench('json key encode', 200000, () => jsonEncode(keyMap));
  _bench(
    'normalized->absolute',
    500000,
    () => HidCodec.normalizedToAbsolute(0.5),
  );
  _bench('web code lookup', 500000, () => webCodeForUsbHidUsage(0x00070004));
  var sink = 0;
  _bench('checksum over frame', 200000, () {
    var sum = 0;
    for (var i = 0; i < buffer.length; i++) {
      sum += buffer[i];
    }
    sink = sum;
  });
  print('sink=$sink');
  print(
    'reference frames: key=${keyFrame.length}B '
    'move=${moveFrame.length}B wheel=${wheelFrame.length}B',
  );
}
