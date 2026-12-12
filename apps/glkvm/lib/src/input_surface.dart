import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:kvm_core/kvm_core.dart';

import 'session/session_controller.dart';

/// Video surface with keyboard and pointer capture.
///
/// Keys are translated from the physical USB HID usage to the
/// `KeyboardEvent.code` vocabulary kvmd expects; pointer positions are
/// normalized into the absolute-mouse protocol range.
class RemoteInputSurface extends StatefulWidget {
  const RemoteInputSurface({
    super.key,
    required this.controller,
    required this.child,
    this.interactive = true,
  });

  final SessionController controller;
  final Widget child;
  final bool interactive;

  @override
  State<RemoteInputSurface> createState() => _RemoteInputSurfaceState();
}

class _RemoteInputSurfaceState extends State<RemoteInputSurface> {
  final _focus = FocusNode(debugLabel: 'remote-input');
  Size _size = Size.zero;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (!widget.interactive) return KeyEventResult.ignored;
    final code = webCodeForUsbHidUsage(event.physicalKey.usbHidUsage);
    if (code == null) return KeyEventResult.ignored;
    if (event is KeyDownEvent || event is KeyRepeatEvent) {
      widget.controller.sendKey(code, state: true);
      return KeyEventResult.handled;
    }
    if (event is KeyUpEvent) {
      widget.controller.sendKey(code, state: false);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _hover(Offset local) {
    if (_size.isEmpty) return;
    widget.controller.sendPointer(
      (local.dx / _size.width).clamp(0.0, 1.0),
      (local.dy / _size.height).clamp(0.0, 1.0),
    );
  }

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
              onPointerDown: (event) {
                FocusScope.of(context).requestFocus(_focus);
                if (!widget.interactive) return;
                _hover(event.localPosition);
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
