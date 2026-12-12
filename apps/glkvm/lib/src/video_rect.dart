// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'dart:ui';

/// Rectangle actually occupied by the remote video inside [surface] when the
/// stream has [aspect] (width / height) and is letterboxed.
///
/// Pointer positions must be mapped through this rectangle: the video is drawn
/// with `BoxFit.contain`, so the black bars are not part of the remote screen
/// and mapping the full surface would send coordinates that drift by half the
/// bar width on each axis.
Rect contentRectFor(Size surface, double aspect) {
  if (surface.isEmpty || aspect <= 0) return Offset.zero & surface;
  final surfaceAspect = surface.width / surface.height;
  if (surfaceAspect > aspect) {
    final width = surface.height * aspect;
    final left = (surface.width - width) / 2;
    return Rect.fromLTWH(left, 0, width, surface.height);
  }
  final height = surface.width / aspect;
  final top = (surface.height - height) / 2;
  return Rect.fromLTWH(0, top, surface.width, height);
}

/// Normalizes a pointer position inside [surface] to 0..1 within the video
/// content rect. Positions in the letterbox bars clamp to the nearest edge,
/// which is what a user expects when the cursor touches a bar.
({double fx, double fy}) normalizeToContent(
  Offset local,
  Size surface,
  double aspect,
) {
  final rect = contentRectFor(surface, aspect);
  final fx = ((local.dx - rect.left) / rect.width).clamp(0.0, 1.0);
  final fy = ((local.dy - rect.top) / rect.height).clamp(0.0, 1.0);
  return (fx: fx, fy: fy);
}
