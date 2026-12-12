// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:kvm_core/kvm_core.dart';
import 'package:material_ui/material_ui.dart';

import 'pointer_coalescer.dart';
import 'session/session_controller.dart';
import 'video_rect.dart';

/// Video surface with keyboard and pointer capture.
///
/// Keys are translated from the physical USB HID usage to the
/// `KeyboardEvent.code` vocabulary kvmd expects; pointer positions are mapped
/// through the actual video rectangle (see [normalizeToContent]) into the
/// absolute-mouse protocol range.
///
/// Held keys are released when the surface loses focus or is disposed, so a
/// modifier can never stay stuck on the remote machine after a window switch.
class RemoteInputSurface extends StatefulWidget {
  const RemoteInputSurface({
    super.key,
    required this.controller,
    required this.child,
    this.interactive = true,
    this.contentAspect = 16 / 9,
    this.moveInterval = const Duration(milliseconds: 8),
  });

  final SessionController controller;
  final Widget child;
  final bool interactive;

  /// Aspect ratio (width / height) of the remote video. Used to exclude the
  /// letterbox bars from pointer mapping.
  final double contentAspect;

  /// Minimum spacing between absolute-pointer updates. 8 ms is 125 Hz, above
  /// the rate a device can use and well below one frame of input lag.
  final Duration moveInterval;

  @override
  State<RemoteInputSurface> createState() => _RemoteInputSurfaceState();
}

class _RemoteInputSurfaceState extends State<RemoteInputSurface> {
  final _focus = FocusNode(debugLabel: 'remote-input');
  final _pressed = <String>{};
  Size _size = Size.zero;
  late final PointerCoalescer _coalescer = PointerCoalescer(
    send: widget.controller.sendPointer,
    interval: widget.moveInterval,
  );

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocusChanged);
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocusChanged);
    _releaseAll();
    _coalescer.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (!_focus.hasFocus) _releaseAll();
  }

  /// Sends key-up for every key still held. Safe to call when nothing is held.
  void _releaseAll() {
    if (_pressed.isEmpty) return;
    for (final code in _pressed.toList()) {
      widget.controller.sendKey(code, state: false);
    }
    _pressed.clear();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (!widget.interactive) return KeyEventResult.ignored;
    final code = webCodeForUsbHidUsage(event.physicalKey.usbHidUsage);
    if (code == null) return KeyEventResult.ignored;
    if (event is KeyDownEvent || event is KeyRepeatEvent) {
      _pressed.add(code);
      widget.controller.sendKey(code, state: true);
      return KeyEventResult.handled;
    }
    if (event is KeyUpEvent) {
      _pressed.remove(code);
      widget.controller.sendKey(code, state: false);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _hover(Offset local) {
    if (_size.isEmpty) return;
    final point = normalizeToContent(local, _size, widget.contentAspect);
    _coalescer.submit(point.fx, point.fy);
  }

  /// Sends the pending pointer position right away, so a click lands where the
  /// user pressed rather than where the mouse was 8 ms earlier.
  void _flushPointer() => _coalescer.flushNow();

  String _buttonFor(int button) {
    switch (button) {
      case kSecondaryMouseButton:
        return 'right';
      case kMiddleMouseButton:
        return 'middle';
      default:
        return 'left';
    }
  }

  @override
  Widget build(BuildContext context) {
    return KeyboardListener(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: (event) => _onKey(_focus, event),
      child: LayoutBuilder(
        builder: (context, constraints) {
          _size = Size(constraints.maxWidth, constraints.maxHeight);
          return MouseRegion(
            cursor: widget.interactive
                ? SystemMouseCursors.none
                : MouseCursor.defer,
            onHover: (event) {
              if (widget.interactive) _hover(event.localPosition);
            },
            child: Listener(
              // The surface must receive events even when the video texture
              // itself does not hit-test (no signal, black frame).
              behavior: HitTestBehavior.opaque,
              onPointerDown: (event) {
                FocusScope.of(context).requestFocus(_focus);
                if (!widget.interactive) return;
                _hover(event.localPosition);
                _flushPointer();
                widget.controller.sendMouseButton(
                  _buttonFor(event.buttons),
                  state: true,
                );
              },
              onPointerUp: (event) {
                if (!widget.interactive) return;
                widget.controller.sendMouseButton(
                  _buttonFor(event.buttons),
                  state: false,
                );
              },
              onPointerMove: (event) {
                if (widget.interactive) _hover(event.localPosition);
              },
              onPointerSignal: (event) {
                if (!widget.interactive) return;
                if (event is PointerScrollEvent) {
                  widget.controller.sendWheel(
                    event.scrollDelta.dx.sign,
                    event.scrollDelta.dy.sign,
                  );
                }
              },
              child: widget.child,
            ),
          );
        },
      ),
    );
  }
}
