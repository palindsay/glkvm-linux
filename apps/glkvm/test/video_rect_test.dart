// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'package:flutter_test/flutter_test.dart';
import 'package:glkvm/src/video_rect.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('contentRectFor', () {
    test('pillarboxes when the surface is wider than the stream', () {
      final rect = contentRectFor(const Size(2000, 1000), 16 / 9);
      expect(rect.height, 1000);
      expect(rect.width, closeTo(1777.78, 0.01));
      expect(rect.left, closeTo(111.11, 0.01));
      expect(rect.top, 0);
    });

    test('letterboxes when the surface is taller than the stream', () {
      final rect = contentRectFor(const Size(900, 900), 16 / 9);
      expect(rect.width, 900);
      expect(rect.height, closeTo(506.25, 0.01));
      expect(rect.top, closeTo(196.875, 0.01));
      expect(rect.left, 0);
    });

    test('returns the surface when the aspect matches', () {
      final rect = contentRectFor(const Size(1600, 900), 16 / 9);
      expect(rect, const Rect.fromLTWH(0, 0, 1600, 900));
    });

    test('falls back to the surface for degenerate input', () {
      expect(contentRectFor(const Size(0, 0), 16 / 9), Rect.zero);
      expect(
        contentRectFor(const Size(100, 50), 0),
        const Rect.fromLTWH(0, 0, 100, 50),
      );
    });
  });

  group('normalizeToContent', () {
    test('maps the video corners to the protocol extremes', () {
      final surface = const Size(900, 900);
      final topLeft = normalizeToContent(
        const Offset(0, 196.875),
        surface,
        16 / 9,
      );
      expect(topLeft.fx, 0);
      expect(topLeft.fy, 0);
      final bottomRight = normalizeToContent(
        const Offset(900, 703.125),
        surface,
        16 / 9,
      );
      expect(bottomRight.fx, 1);
      expect(bottomRight.fy, 1);
    });

    test('clamps pointer positions in the letterbox bars to the edge', () {
      final surface = const Size(900, 900);
      final inTopBar = normalizeToContent(
        const Offset(450, 10),
        surface,
        16 / 9,
      );
      expect(inTopBar.fx, closeTo(0.5, 1e-9));
      expect(inTopBar.fy, 0);
      final inSideBar = normalizeToContent(
        const Offset(10, 450),
        const Size(2000, 1000),
        16 / 9,
      );
      expect(inSideBar.fx, 0);
      expect(inSideBar.fy, closeTo(0.45, 1e-9));
    });

    test('center of the surface is the center of the video', () {
      final point = normalizeToContent(
        const Offset(450, 450),
        const Size(900, 900),
        16 / 9,
      );
      expect(point.fx, closeTo(0.5, 1e-9));
      expect(point.fy, closeTo(0.5, 1e-9));
    });
  });
}
