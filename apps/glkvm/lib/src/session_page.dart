// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:kvm_core/kvm_core.dart';
import 'package:material_ui/material_ui.dart';

import 'connect_page.dart';
import 'device_dialogs.dart';
import 'input_surface.dart';
import 'keyboard_dialogs.dart';
import 'recording_dialogs.dart';
import 'settings.dart';
import 'session/session_controller.dart';

/// Live session screen: stream, input capture, power controls and diagnostics.
class SessionPage extends StatefulWidget {
  const SessionPage({
    super.key,
    required this.baseUri,
    required this.user,
    required this.password,
    this.controller,
    this.rebuild,
    this.settingsDir,
    this.clipboardReader,
    this.clipboardWriter,
  });

  final Uri baseUri;
  final String user;
  final String password;

  /// Optional pre-built controller, used by tests.
  final SessionController? controller;

  /// Builds a fresh controller when the user retries after a failure. Defaults
  /// to a live controller against [baseUri].
  final SessionController Function()? rebuild;

  /// Directory used to persist macros; defaults to the user config dir.
  final Directory? settingsDir;

  /// Reads the system clipboard; injectable for tests.
  final Future<String?> Function()? clipboardReader;

  /// Writes to the system clipboard; injectable for tests.
  final Future<void> Function(String text)? clipboardWriter;

  @override
  State<SessionPage> createState() => _SessionPageState();
}

class _SessionPageState extends State<SessionPage> {
  late SessionController _controller;
  final List<String> _log = [];
  final List<double> _frameTimes = [];
  bool _immersive = false;
  bool _showLog = false;
  bool _collapsed = false;
  bool _jiggler = false;
  Timer? _jigglerTimer;
  bool _recording = false;
  Timer? _recordTimer;
  int _recordedFrames = 0;
  String? _recordDir;
  bool _showHud = false;
  String _fitMode = 'contain';
  Timer? _hudTimer;
  List<SavedMacro> _macros = const [];
  ConnectionSettings _settings = const ConnectionSettings();

  SessionController _build() {
    final rebuild = widget.rebuild;
    if (rebuild != null) return rebuild();
    return buildSessionController(
      baseUri: widget.baseUri,
      user: widget.user,
      password: widget.password,
      onLog: _addLog,
    );
  }

  void _addLog(String message) {
    if (!mounted) return;
    setState(() {
      _log.add(message);
      if (_log.length > 200) _log.removeAt(0);
    });
  }

  @override
  void initState() {
    super.initState();
    _controller = widget.controller ?? _build();
    _controller.onLog = _addLog;
    _controller.addListener(_onControllerChanged);
    if (widget.controller == null) {
      _controller.connect(widget.user, widget.password);
    }
    _settings = ConnectionSettings.load(dir: widget.settingsDir);
    _macros = _settings.macros;
    _controller.releaseKeysImmediately = _settings.releaseKeysImmediately;
    _controller.swapCtrlCmd = _settings.swapCtrlCmd;
    _controller.setKeyboardLayout(_settings.keyboardLayout);
    _showHud = _settings.showHud;
    if (_showHud) _startHud();
    HardwareKeyboard.instance.addHandler(_onGlobalKey);
    SchedulerBinding.instance.addTimingsCallback(_onFrameTimings);
    _frameReportTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _reportFrameTimings(),
    );
  }

  Timer? _frameReportTimer;

  /// Frame build/raster times prove the GPU pipeline is keeping up; they are
  /// reported to the diagnostics log every few seconds.
  void _onFrameTimings(List<FrameTiming> timings) {
    for (final timing in timings) {
      final total = timing.buildDuration + timing.rasterDuration;
      _frameTimes.add(total.inMicroseconds / 1000);
      if (_frameTimes.length > 240) _frameTimes.removeAt(0);
    }
  }

  void _reportFrameTimings() {
    if (_frameTimes.isEmpty) return;
    final sorted = [..._frameTimes]..sort();
    final p50 = sorted[sorted.length ~/ 2].toStringAsFixed(1);
    final p99 =
        sorted[(sorted.length * 0.99).floor().clamp(0, sorted.length - 1)]
            .toStringAsFixed(1);
    final line = 'frame p50 $p50 ms, p99 $p99 ms over ${sorted.length} frames';
    _addLog(line);
    debugPrint(line);
    _frameTimes.clear();
  }

  /// Ctrl+Alt+Shift+R releases every held key even when the remote input
  /// surface does not have focus, so a stuck modifier can always be cleared.
  bool _onGlobalKey(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isControlPressed &&
        keyboard.isAltPressed &&
        keyboard.isShiftPressed &&
        event.logicalKey == LogicalKeyboardKey.keyR) {
      _controller.releaseAllKeys();
      _addLog('Released all keys (Ctrl+Alt+Shift+R)');
      return true;
    }
    return false;
  }

  Future<void> _openPlayback() async {
    await showDialog<void>(
      context: context,
      builder: (_) => const RecordingPlaybackDialog(),
    );
  }

  bool _errorNotified = false;

  void _onControllerChanged() {
    if (!mounted) return;
    setState(() {});
    final failed = _controller.phase == SessionPhase.error;
    if (failed && !_errorNotified) {
      _errorNotified = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _controller.errorMessage ?? 'Session connection failed',
            ),
          ),
        );
      });
    } else if (!failed) {
      _errorNotified = false;
    }
  }

  /// Tears the failed session down and starts a fresh one with the same
  /// credentials.
  void _reconnect() {
    _controller.removeListener(_onControllerChanged);
    _controller.dispose();
    setState(() {
      _log.clear();
      _controller = _build();
    });
    _controller.addListener(_onControllerChanged);
    _controller.connect(widget.user, widget.password);
  }

  @override
  void dispose() {
    SchedulerBinding.instance.removeTimingsCallback(_onFrameTimings);
    _frameReportTimer?.cancel();
    _jigglerTimer?.cancel();
    _recordTimer?.cancel();
    _hudTimer?.cancel();
    HardwareKeyboard.instance.removeHandler(_onGlobalKey);
    _controller.removeListener(_onControllerChanged);
    _controller.dispose();
    super.dispose();
  }

  Widget _videoArea() {
    final renderer = _controller.peer.videoRenderer;
    final fit = _fitMode == 'cover'
        ? RTCVideoViewObjectFit.RTCVideoViewObjectFitCover
        : RTCVideoViewObjectFit.RTCVideoViewObjectFitContain;
    final Widget content = renderer is RTCVideoRenderer
        ? RTCVideoView(renderer, objectFit: fit, mirror: false)
        : const Center(child: CircularProgressIndicator());
    final streamer = _controller.streamerState;
    final metrics = _controller.metrics;
    final nativeWidth = metrics?.frameWidth ?? streamer?.width;
    final nativeHeight = metrics?.frameHeight ?? streamer?.height;
    final aspect =
        nativeWidth != null && nativeHeight != null && nativeHeight > 0
        ? nativeWidth / nativeHeight
        : 16 / 9;
    if (_fitMode == 'native' && nativeWidth != null && nativeHeight != null) {
      // 1:1 pixels: no scaling, so a 640x480 console stays legible on a
      // 4K monitor instead of being stretched across it.
      return RemoteInputSurface(
        controller: _controller,
        interactive: _controller.isStreaming,
        contentAspect: aspect,
        child: ColoredBox(
          color: Colors.black,
          child: Center(
            child: SizedBox(
              width: nativeWidth.toDouble(),
              height: nativeHeight.toDouble(),
              child: content,
            ),
          ),
        ),
      );
    }
    return RemoteInputSurface(
      controller: _controller,
      interactive: _controller.isStreaming,
      contentAspect: aspect,
      child: ColoredBox(
        color: Colors.black,
        child: Center(
          child: AspectRatio(aspectRatio: aspect, child: content),
        ),
      ),
    );
  }

  Widget _statusChip(String label, IconData icon, {bool good = true}) {
    final color = good ? Colors.greenAccent : Colors.orangeAccent;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 4),
          Text(label, style: TextStyle(fontSize: 12, color: color)),
        ],
      ),
    );
  }

  Widget _toolbar() {
    final info = _controller.info;
    final device = info?.model == null
        ? widget.baseUri.host
        : '${info!.model} · ${widget.baseUri.host}';
    return Container(
      height: 48,
      color: const Color(0xFF1B1D21),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            IconButton(
              key: const Key('collapse-toolbar-button'),
              tooltip: 'Collapse toolbar',
              icon: const Icon(Icons.chevron_left),
              onPressed: () => setState(() => _collapsed = true),
            ),
            IconButton(
              tooltip: 'Disconnect',
              icon: const Icon(Icons.arrow_back),
              onPressed: () => Navigator.of(context).maybePop(),
            ),
            const SizedBox(width: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 240),
              child: Text(
                device,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            const SizedBox(width: 12),
            _toolbarButton(
              'Power on',
              Icons.power_settings_new,
              () => _controller.atxPower('on'),
            ),
            _toolbarButton(
              'Power off',
              Icons.power_off,
              () => _confirmPower('off', 'Power off the target?'),
              key: const Key('power-off-button'),
            ),
            _toolbarButton(
              'Reset',
              Icons.restart_alt,
              () => _confirmPower('reset', 'Reset the target?'),
              key: const Key('reset-button'),
            ),
            _toolsMenu(),
            const _ToolbarDivider(),
            DropdownButton<int>(
              value: _controller.videoFormat,
              underline: const SizedBox.shrink(),
              items: const [
                DropdownMenuItem(value: 0, child: Text('H.264')),
                DropdownMenuItem(value: 1, child: Text('H.265')),
              ],
              onChanged: (value) {
                if (value != null) _controller.setVideoFormat(value);
              },
            ),
            _toolbarButton(
              'Refresh keyframe',
              Icons.refresh,
              () => _controller.requestKeyframe(),
            ),
            _toolbarButton('Screenshot', Icons.photo_camera, _screenshot),
            _toolbarButton(
              _immersive ? 'Exit immersive' : 'Immersive',
              _immersive ? Icons.fullscreen_exit : Icons.fullscreen,
              () => setState(() => _immersive = !_immersive),
            ),
            const _ToolbarDivider(),
            _toolbarButton(
              _controller.audioMuted ? 'Unmute audio' : 'Mute audio',
              _controller.audioMuted ? Icons.volume_off : Icons.volume_up,
              () => _controller.setAudioMuted(!_controller.audioMuted),
              key: const Key('mute-button'),
            ),
            _toolbarButton(
              _controller.relativeMouse
                  ? 'Absolute mouse'
                  : 'Relative mouse (games)',
              _controller.relativeMouse ? Icons.mouse : Icons.mouse_outlined,
              () => _controller.setRelativeMouse(!_controller.relativeMouse),
              key: const Key('mouse-mode-button'),
            ),
            _toolbarButton(
              _controller.microphoneEnabled
                  ? 'Mute microphone'
                  : 'Microphone (press to speak)',
              _controller.microphoneEnabled ? Icons.mic_off : Icons.mic,
              () => _controller.setMicrophoneEnabled(
                !_controller.microphoneEnabled,
              ),
              key: const Key('mic-button'),
            ),
            _toolbarButton(
              'Virtual media',
              Icons.album,
              _openMsd,
              key: const Key('msd-button'),
            ),
            _toolbarButton(
              'Logs',
              Icons.terminal,
              () => setState(() => _showLog = !_showLog),
            ),
          ],
        ),
      ),
    );
  }

  Widget _toolsMenu() {
    return PopupMenuButton<String>(
      key: const Key('tools-menu'),
      tooltip: 'Tools',
      icon: const Icon(Icons.build, size: 20),
      onSelected: (value) {
        switch (value) {
          case 'keys':
            _openShortcuts();
          case 'macros':
            _openMacros();
          case 'paste':
            _openPaste();
          case 'jiggler':
            _toggleJiggler();
          case 'ocr':
            _openOcr();
          case 'device':
            _openDeviceSettings();
          case 'hud':
            _toggleHud();
          case 'fit':
            _cycleFit();
          case 'panic':
            _controller.releaseAllKeys();
          case 'keyboard':
            _openKeyboardOptions();
          case 'record':
            _toggleRecording();
          case 'playback':
            _openPlayback();
          case 'info':
            _openInfo();
        }
      },
      itemBuilder: (context) => [
        const PopupMenuItem(
          value: 'keys',
          child: ListTile(
            dense: true,
            leading: Icon(Icons.keyboard_alt_outlined),
            title: Text('Send keys'),
          ),
        ),
        const PopupMenuItem(
          value: 'macros',
          child: ListTile(
            dense: true,
            leading: Icon(Icons.bolt),
            title: Text('Macros'),
          ),
        ),
        const PopupMenuItem(
          value: 'paste',
          child: ListTile(
            dense: true,
            leading: Icon(Icons.content_paste),
            title: Text('Type text'),
          ),
        ),
        PopupMenuItem(
          value: 'jiggler',
          child: ListTile(
            dense: true,
            leading: Icon(_jiggler ? Icons.mouse : Icons.mouse_outlined),
            title: Text(
              _jiggler ? 'Stop mouse jiggler' : 'Start mouse jiggler',
            ),
          ),
        ),
        const PopupMenuItem(
          value: 'keyboard',
          child: ListTile(
            dense: true,
            leading: Icon(Icons.keyboard),
            title: Text('Keyboard options'),
          ),
        ),
        PopupMenuItem(
          value: 'record',
          child: ListTile(
            dense: true,
            leading: Icon(
              _recording ? Icons.stop_circle : Icons.fiber_manual_record,
            ),
            title: Text(_recording ? 'Stop frame recording' : 'Record frames'),
          ),
        ),
        const PopupMenuItem(
          value: 'ocr',
          child: ListTile(
            dense: true,
            leading: Icon(Icons.document_scanner),
            title: Text('Recognize text (OCR)'),
          ),
        ),
        const PopupMenuItem(
          value: 'device',
          child: ListTile(
            dense: true,
            leading: Icon(Icons.settings_ethernet),
            title: Text('Device settings'),
          ),
        ),
        PopupMenuItem(
          value: 'hud',
          child: ListTile(
            dense: true,
            leading: Icon(_showHud ? Icons.visibility_off : Icons.visibility),
            title: Text(_showHud ? 'Hide stream HUD' : 'Show stream HUD'),
          ),
        ),
        PopupMenuItem(
          value: 'fit',
          child: ListTile(
            dense: true,
            leading: const Icon(Icons.fit_screen),
            title: Text(
              'Scaling: ${_fitMode == 'contain'
                  ? 'fit'
                  : _fitMode == 'cover'
                  ? 'fill'
                  : '1:1'}',
            ),
          ),
        ),
        const PopupMenuItem(
          value: 'panic',
          child: ListTile(
            dense: true,
            leading: Icon(Icons.back_hand),
            title: Text('Release all keys'),
          ),
        ),
        const PopupMenuItem(
          value: 'playback',
          child: ListTile(
            dense: true,
            leading: Icon(Icons.video_library_outlined),
            title: Text('Play recordings'),
          ),
        ),
        const PopupMenuItem(
          value: 'info',
          child: ListTile(
            dense: true,
            leading: Icon(Icons.info_outline),
            title: Text('Session info'),
          ),
        ),
      ],
    );
  }

  Widget _collapsedToolbar() {
    return Container(
      height: 28,
      color: const Color(0xFF1B1D21),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          IconButton(
            key: const Key('expand-toolbar-button'),
            tooltip: 'Expand toolbar',
            icon: const Icon(Icons.chevron_right, size: 18),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 40, minHeight: 28),
            onPressed: () => setState(() => _collapsed = false),
          ),
          const SizedBox(width: 4),
          Text(
            '${_controller.info?.model ?? widget.baseUri.host}'
            '${_jiggler ? ' · jiggler on' : ''}',
            style: const TextStyle(fontSize: 12, color: Colors.white70),
          ),
        ],
      ),
    );
  }

  /// Power off and reset are destructive, so ask first, the way every KVM web
  /// console does.
  Future<void> _confirmPower(String action, String question) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(question),
        content: const Text(
          'The target may lose unsaved work. The KVM itself stays online.',
        ),
        actions: [
          TextButton(
            key: const Key('power-cancel'),
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('power-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    if (action == 'reset') {
      await _controller.atxClick('reset');
    } else {
      await _controller.atxPower(action);
    }
  }

  Future<void> _openShortcuts() async {
    await showDialog<void>(
      context: context,
      builder: (_) => ShortcutPanel(
        onSend: _controller.sendCombo,
        onSaved: (macro) {
          _addMacro(macro);
        },
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _openPaste() async {
    await showDialog<void>(
      context: context,
      builder: (_) => PasteTextDialog(
        onSend: _controller.typeText,
        clipboardReader: widget.clipboardReader ?? readSystemClipboard,
      ),
    );
  }

  Future<void> _openMacros() async {
    await showDialog<void>(
      context: context,
      builder: (_) => StatefulBuilder(
        builder: (context, setDialogState) => MacrosDialog(
          macros: _macros,
          onSend: _controller.sendCombo,
          onDelete: (macro) {
            setState(() {
              _macros = [..._macros]..removeWhere((m) => m.name == macro.name);
            });
            _persistMacros();
            setDialogState(() {});
          },
          onAdd: (macro) {
            _addMacro(macro);
            setDialogState(() {});
          },
          onEdit: (macro, updated) {
            setState(() {
              _macros = [
                for (final existing in _macros)
                  if (existing.name == macro.name) updated else existing,
              ];
            });
            _persistMacros();
            setDialogState(() {});
          },
          onImport: () async {
            final imported = await _importMacros();
            if (!mounted) return;
            if (imported != null) {
              setState(() {
                for (final macro in imported) {
                  _macros = [
                    for (final existing in _macros)
                      if (existing.name != macro.name) existing,
                    macro,
                  ];
                }
              });
              _persistMacros();
              setDialogState(() {});
            }
          },
          onExport: () => _exportMacros(),
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  void _addMacro(SavedMacro macro) {
    setState(() {
      _macros = [
        for (final existing in _macros)
          if (existing.name != macro.name) existing,
        macro,
      ];
    });
    _persistMacros();
  }

  String get _macroFile =>
      '${Platform.environment['HOME'] ?? '.'}/glkvm-macros.json';

  /// Reads a macro export and returns the valid entries, or null on failure.
  Future<List<SavedMacro>?> _importMacros() async {
    final pathController = TextEditingController(text: _macroFile);
    final path = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Import macros'),
        content: TextField(
          key: const Key('macro-import-path'),
          controller: pathController,
          decoration: const InputDecoration(
            labelText: 'JSON file',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('macro-import-confirm'),
            onPressed: () =>
                Navigator.of(context).pop(pathController.text.trim()),
            child: const Text('Import'),
          ),
        ],
      ),
    );
    pathController.dispose();
    if (path == null || path.isEmpty) return null;
    try {
      final raw = await File(path).readAsString();
      final json = jsonDecode(raw);
      if (json is! List) throw const FormatException('expected a list');
      final macros = <SavedMacro>[];
      for (final entry in json) {
        final macro = SavedMacro.fromJson(entry);
        if (macro != null) macros.add(macro);
      }
      if (macros.isEmpty) throw const FormatException('no valid macros');
      _controller.onLog('Imported ${macros.length} macros from $path');
      return macros;
    } catch (error) {
      _controller.onLog('Macro import failed: $error');
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Macro import failed: $error')));
      }
      return null;
    }
  }

  Future<void> _exportMacros() async {
    try {
      await File(_macroFile).writeAsString(
        jsonEncode([for (final macro in _macros) macro.toJson()]),
        flush: true,
      );
      _controller.onLog('Exported ${_macros.length} macros to $_macroFile');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Macros exported to $_macroFile')),
        );
      }
    } catch (error) {
      _controller.onLog('Macro export failed: $error');
    }
  }

  void _persistMacros() {
    _settings = _settings.copyWith(macros: _macros);
    _settings.save(dir: widget.settingsDir);
  }

  Future<void> _openKeyboardOptions() async {
    await showDialog<void>(
      context: context,
      builder: (_) => KeyboardOptionsDialog(
        releaseKeysImmediately: _controller.releaseKeysImmediately,
        swapCtrlCmd: _controller.swapCtrlCmd,
        layoutId: _settings.keyboardLayout,
        onChanged:
            ({
              required releaseKeysImmediately,
              required swapCtrlCmd,
              required layoutId,
            }) {
              setState(() {
                _controller.releaseKeysImmediately = releaseKeysImmediately;
                _controller.swapCtrlCmd = swapCtrlCmd;
                _controller.setKeyboardLayout(layoutId);
              });
              _settings = _settings.copyWith(
                releaseKeysImmediately: releaseKeysImmediately,
                swapCtrlCmd: swapCtrlCmd,
                keyboardLayout: layoutId,
              );
              _settings.save(dir: widget.settingsDir);
            },
      ),
    );
  }

  /// Captures one JPEG every [frameRecordInterval] into a session folder, so a
  /// remote boot or BIOS session can be reviewed afterwards.
  void _toggleRecording() {
    if (_recording) {
      _recordTimer?.cancel();
      _hudTimer?.cancel();
      setState(() => _recording = false);
      _controller.onLog('Frame recording stopped: $_recordedFrames frames');
      return;
    }
    final home = Platform.environment['HOME'] ?? '.';
    final stamp = DateTime.now()
        .toIso8601String()
        .replaceAll(RegExp(r'[:.]'), '-')
        .substring(0, 19);
    _recordDir = '$home/glkvm-recordings/$stamp';
    _recordedFrames = 0;
    setState(() => _recording = true);
    try {
      Directory(_recordDir!).createSync(recursive: true);
    } catch (error) {
      _controller.onLog('Recording folder unavailable: $error');
    }
    _controller.onLog('Frame recording started: $_recordDir');
    _recordTimer?.cancel();
    _hudTimer?.cancel();
    _recordTimer = Timer.periodic(frameRecordInterval, (_) async {
      try {
        _recordedFrames++;
        await _controller.saveScreenshot(
          '$_recordDir/frame-${_recordedFrames.toString().padLeft(4, '0')}.jpg',
        );
        if (mounted) setState(() {});
      } catch (error) {
        _controller.onLog('Frame capture failed: $error');
      }
    });
  }

  Future<void> _openOcr() async {
    await showDialog<void>(
      context: context,
      builder: (_) => OcrDialog(
        controller: _controller,
        clipboardWriter: widget.clipboardWriter,
      ),
    );
  }

  Future<void> _openDeviceSettings() async {
    await showDialog<void>(
      context: context,
      builder: (_) => DeviceSettingsDialog(controller: _controller),
    );
    if (mounted) setState(() {});
  }

  void _toggleHud() {
    setState(() => _showHud = !_showHud);
    if (_showHud) {
      _startHud();
    } else {
      _hudTimer?.cancel();
    }
    _settings = _settings.copyWith(showHud: _showHud);
    _settings.save(dir: widget.settingsDir);
  }

  void _cycleFit() {
    setState(() {
      _fitMode = switch (_fitMode) {
        'contain' => 'cover',
        'cover' => 'native',
        _ => 'contain',
      };
    });
    _controller.onLog('Video scaling: $_fitMode');
  }

  Widget _hud() {
    final metrics = _controller.metrics;
    String fmt(double? value, String unit) =>
        value == null ? '--' : '${value.toStringAsFixed(0)}$unit';
    return Positioned(
      left: 12,
      bottom: 12,
      child: IgnorePointer(
        child: Container(
          key: const Key('stream-hud'),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.7),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${fmt(metrics?.framesPerSecond, ' fps')}  '
                '${fmt(metrics?.bitrateKbps, ' kbps')}  '
                '${fmt(metrics?.roundTripMillis, ' ms RTT')}',
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 11,
                  color: Colors.white,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Polls stream statistics while the HUD is visible.
  void _startHud() {
    _hudTimer?.cancel();
    _hudTimer = Timer.periodic(const Duration(seconds: 2), (_) async {
      try {
        await _controller.pollMetrics();
      } catch (_) {
        // Metrics are advisory; a failed poll must not disturb the session.
      }
    });
  }

  /// Snapshot interval for frame recording; tests shorten it.
  Duration frameRecordInterval = const Duration(seconds: 5);

  Future<void> _openInfo() async {
    final info = _controller.info;
    final streamer = _controller.streamerState;
    final metrics = _controller.metrics;
    await showDialog<void>(
      context: context,
      builder: (_) => SessionInfoDialog(
        host: widget.baseUri.host,
        model: info?.model,
        firmware: info?.serverVersion,
        resolution: streamer?.width != null && streamer?.height != null
            ? '${streamer!.width}x${streamer.height}'
            : info?.resolution,
        codec: _controller.videoFormat == 1
            ? 'H.265 (WebRTC)'
            : 'H.264 (WebRTC)',
        hidTransport: _controller.hidOverDataChannel
            ? 'datachannel'
            : 'kvmd websocket',
        fps: metrics?.framesPerSecond,
        bitrateKbps: metrics?.bitrateKbps,
        roundTripMillis: metrics?.roundTripMillis,
        decodeMillis: metrics?.decodeMillisPerFrame,
      ),
    );
  }

  /// Moves the pointer a few pixels every 30 seconds so the target does not
  /// idle-lock during long installs, mirroring JetKVM's mouse jiggler.
  void _toggleJiggler() {
    setState(() => _jiggler = !_jiggler);
    _jigglerTimer?.cancel();
    _recordTimer?.cancel();
    _hudTimer?.cancel();
    if (!_jiggler) return;
    _controller.onLog('Mouse jiggler started');
    _jigglerTimer = Timer.periodic(jigglerInterval, (_) {
      _controller.sendRelative(3, 2);
      _controller.sendRelative(-3, -2);
    });
  }

  /// How often the jiggler nudges the pointer; tests shorten it.
  Duration jigglerInterval = const Duration(seconds: 30);

  Widget _toolbarButton(
    String tooltip,
    IconData icon,
    VoidCallback onTap, {
    Key? key,
  }) {
    return IconButton(
      key: key,
      tooltip: tooltip,
      icon: Icon(icon, size: 20),
      onPressed: onTap,
    );
  }

  Future<void> _openMsd() async {
    await showDialog<bool>(
      context: context,
      builder: (_) => _MsdDialog(controller: _controller),
    );
    if (mounted) setState(() {});
  }

  Future<void> _screenshot() async {
    final home = Platform.environment['HOME'] ?? '.';
    final stamp = DateTime.now()
        .toIso8601String()
        .replaceAll(RegExp(r'[:.]'), '-')
        .substring(0, 19);
    final path = '$home/Pictures/glkvm-$stamp.jpg';
    try {
      await Directory('$home/Pictures').create(recursive: true);
      await _controller.saveScreenshot(path);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Saved $path')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Screenshot failed: $error')));
    }
  }

  Widget _statusBar() {
    final streamer = _controller.streamerState;
    final resolution = streamer?.width != null && streamer?.height != null
        ? '${streamer!.width}x${streamer.height}'
        : (_controller.info?.resolution ?? 'no signal');
    return Container(
      height: 28,
      color: const Color(0xFF15171A),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _statusChip(
                    _controller.phase.name,
                    Icons.link,
                    good: _controller.isStreaming,
                  ),
                  _statusChip(
                    _controller.hidOverDataChannel
                        ? 'HID: datachannel'
                        : 'HID: ws',
                    Icons.keyboard,
                    good: _controller.hidState?.usable ?? false,
                  ),
                  _statusChip(
                    resolution,
                    Icons.monitor,
                    good: resolution != 'no signal',
                  ),
                  if (streamer?.fps != null)
                    _statusChip('${streamer!.fps} fps', Icons.speed),
                  if (_controller.metrics case final metrics?) ...[
                    _statusChip(
                      '${metrics.framesPerSecond?.toStringAsFixed(0) ?? '?'} fps',
                      Icons.videocam,
                      good: (metrics.framesPerSecond ?? 0) >= 20,
                    ),
                    _statusChip(
                      '${((metrics.bitrateKbps ?? 0) / 1000).toStringAsFixed(1)} Mbps',
                      Icons.network_check,
                      good: (metrics.bitrateKbps ?? 0) >= 1000,
                    ),
                    _statusChip(
                      'rtt ${metrics.roundTripMillis?.toStringAsFixed(0) ?? '?'} ms',
                      Icons.timer,
                      good: (metrics.roundTripMillis ?? 0) <= 80,
                    ),
                    _statusChip(
                      'dec ${metrics.decodeMillisPerFrame?.toStringAsFixed(1) ?? '?'} ms',
                      Icons.memory,
                      good: (metrics.decodeMillisPerFrame ?? 99) <= 16,
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (_controller.errorMessage != null)
            Flexible(
              child: Text(
                _controller.errorMessage!,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: Colors.redAccent),
              ),
            ),
        ],
      ),
    );
  }

  Widget _logPanel() {
    return Container(
      height: 160,
      color: const Color(0xFF101215),
      padding: const EdgeInsets.all(8),
      child: ListView.builder(
        itemCount: _log.length,
        itemBuilder: (context, index) => Text(
          _log[index],
          style: const TextStyle(
            fontFamily: 'monospace',
            fontSize: 11,
            color: Colors.white70,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final failed = _controller.phase == SessionPhase.error;
    return Scaffold(
      backgroundColor: const Color(0xFF101215),
      body: Column(
        children: [
          if (!_immersive) _collapsed ? _collapsedToolbar() : _toolbar(),
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(child: _videoArea()),
                if (_showHud) _hud(),
                // Immersive mode hides the toolbar, so keep a floating exit
                // affordance; otherwise there is no way back.
                if (_immersive)
                  Positioned(
                    top: 12,
                    right: 12,
                    child: Material(
                      color: Colors.black45,
                      shape: const CircleBorder(),
                      child: IconButton(
                        key: const Key('exit-immersive-button'),
                        tooltip: 'Exit immersive',
                        icon: const Icon(Icons.fullscreen_exit),
                        onPressed: () => setState(() => _immersive = false),
                      ),
                    ),
                  ),
                if (failed)
                  Positioned.fill(
                    child: ColoredBox(
                      color: Colors.black54,
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.error_outline,
                              size: 42,
                              color: Colors.redAccent,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              _controller.errorMessage ?? 'Connection failed',
                              style: const TextStyle(color: Colors.white),
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 16),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                OutlinedButton(
                                  key: const Key('reconnect-button'),
                                  onPressed: _reconnect,
                                  child: const Text('Reconnect'),
                                ),
                                const SizedBox(width: 12),
                                FilledButton(
                                  onPressed: () =>
                                      Navigator.of(context).maybePop(),
                                  child: const Text('Back'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (_showLog) _logPanel(),
          if (!_immersive) _statusBar(),
        ],
      ),
    );
  }
}

/// Thin vertical separator between toolbar groups.
class _ToolbarDivider extends StatelessWidget {
  const _ToolbarDivider();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 1,
      height: 22,
      margin: const EdgeInsets.symmetric(horizontal: 8),
      color: Colors.white24,
    );
  }
}

/// Virtual-media panel: lists stored images on the device and lets the user
/// present one to the target or detach it.
class _MsdDialog extends StatefulWidget {
  const _MsdDialog({required this.controller});

  final SessionController controller;

  @override
  State<_MsdDialog> createState() => _MsdDialogState();
}

class _MsdDialogState extends State<_MsdDialog> {
  MsdState? _state;
  bool _loading = true;
  String? _error;
  final _uploadPath = TextEditingController();
  final _remoteUrl = TextEditingController();
  bool _uploading = false;
  bool _uploadCancelRequested = false;
  double? _uploadProgress;
  String? _uploadError;
  String? _downloading;
  String? _remoteError;

  @override
  void dispose() {
    _uploadPath.dispose();
    _remoteUrl.dispose();
    super.dispose();
  }

  Future<void> _upload() async {
    final path = _uploadPath.text.trim();
    if (path.isEmpty) return;
    setState(() {
      _uploading = true;
      _uploadCancelRequested = false;
      _uploadProgress = 0;
      _uploadError = null;
    });
    try {
      await widget.controller.uploadMsdImage(
        path,
        isCancelled: () => _uploadCancelRequested,
        onProgress: (sent, total) {
          if (!mounted) return;
          setState(() {
            _uploadProgress = total == null || total == 0
                ? null
                : (sent / total).clamp(0.0, 1.0);
          });
        },
      );
      await _load();
      if (mounted) setState(() => _uploadPath.clear());
    } catch (error) {
      if (mounted) {
        setState(() {
          _uploadError = error is MsdUploadCancelled ? null : '$error';
        });
      }
      if (error is MsdUploadCancelled) {
        widget.controller.onLog('Upload of ${path.split('/').last} cancelled');
      }
    } finally {
      if (mounted) {
        setState(() {
          _uploading = false;
          _uploadCancelRequested = false;
          _uploadProgress = null;
        });
      }
    }
  }

  Future<void> _pickPath() async {
    final picked = await showDialog<String>(
      context: context,
      builder: (_) => _PathPickerDialog(start: _uploadPath.text.trim()),
    );
    if (picked != null && mounted) {
      setState(() => _uploadPath.text = picked);
    }
  }

  Future<void> _download(String image) async {
    setState(() => _downloading = image);
    try {
      final home = Platform.environment['HOME'] ?? '.';
      final dir = Directory('$home/glkvm-downloads')
        ..createSync(recursive: true);
      final path = await widget.controller.downloadMsdImage(image, dir.path);
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Downloaded $image to $path')));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Download failed: $error')));
      }
    } finally {
      if (mounted) setState(() => _downloading = null);
    }
  }

  Future<void> _mountUrl() async {
    final url = _remoteUrl.text.trim();
    if (url.isEmpty) return;
    setState(() => _remoteError = null);
    try {
      await widget.controller.mountMsdUrl(url);
      await _load();
      if (mounted) setState(() => _remoteUrl.clear());
    } catch (error) {
      if (mounted) setState(() => _remoteError = '$error');
    }
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final state = await widget.controller.refreshMsd();
    if (!mounted) return;
    setState(() {
      _state = state;
      _loading = false;
      if (state == null) {
        _error = 'Virtual media is not available on this device';
      }
    });
  }

  Future<void> _mount(String image) async {
    await widget.controller.mountMsd(image);
    await _load();
  }

  Future<void> _unmount() async {
    await widget.controller.unmountMsd();
    await _load();
  }

  String _size(int? bytes) {
    if (bytes == null) return 'unknown';
    const units = ['B', 'KB', 'MB', 'GB', 'TB'];
    var value = bytes.toDouble();
    var unit = 0;
    while (value >= 1024 && unit < units.length - 1) {
      value /= 1024;
      unit++;
    }
    return '${value.toStringAsFixed(value >= 10 ? 0 : 1)} ${units[unit]}';
  }

  @override
  Widget build(BuildContext context) {
    final state = _state;
    return AlertDialog(
      title: const Text('Virtual media'),
      content: SizedBox(
        width: 560,
        height: 560,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
            ? Center(child: Text(_error!))
            : state == null
            ? const Center(child: Text('No state'))
            : SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            state.connected == true
                                ? 'Attached: ${state.image ?? 'none'}'
                                : 'Not attached',
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                        ),
                        Text(
                          'Free ${_size(state.free)}',
                          style: const TextStyle(fontSize: 11),
                        ),
                      ],
                    ),
                    if (state.connected == true)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          key: const Key('msd-detach'),
                          onPressed: _unmount,
                          icon: const Icon(Icons.eject),
                          label: const Text('Detach'),
                        ),
                      ),
                    const Divider(),
                    const Text('Images on the device'),
                    if (state.images.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: Text('No images stored'),
                      )
                    else
                      for (final image in state.images)
                        ListTile(
                          key: Key('msd-image-$image'),
                          dense: true,
                          leading: Icon(
                            image == state.image
                                ? Icons.album
                                : Icons.album_outlined,
                          ),
                          title: Text(image),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                key: Key('msd-mount-$image'),
                                tooltip: 'Attach $image as read-only CD-ROM',
                                icon: const Icon(Icons.play_circle_outline),
                                onPressed: () => _mount(image),
                              ),
                              IconButton(
                                key: Key('msd-download-$image'),
                                tooltip: 'Download $image',
                                icon: _downloading == image
                                    ? const SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(Icons.download),
                                onPressed: _downloading == null
                                    ? () => _download(image)
                                    : null,
                              ),
                            ],
                          ),
                        ),
                    const Divider(),
                    const Text('Upload a local image'),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            key: const Key('msd-upload-path'),
                            controller: _uploadPath,
                            decoration: const InputDecoration(
                              isDense: true,
                              border: OutlineInputBorder(),
                              hintText: 'Path to an ISO/IMG',
                            ),
                            onSubmitted: (_) => _upload(),
                          ),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton(
                          key: const Key('msd-browse-button'),
                          onPressed: _uploading ? null : _pickPath,
                          child: const Text('Browse'),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.icon(
                          key: const Key('msd-upload-button'),
                          onPressed: _uploading ? null : _upload,
                          icon: const Icon(Icons.upload_file, size: 18),
                          label: const Text('Upload'),
                        ),
                        if (_uploading) ...[
                          const SizedBox(width: 8),
                          TextButton(
                            key: const Key('msd-upload-cancel'),
                            onPressed: _uploadCancelRequested
                                ? null
                                : () => setState(
                                    () => _uploadCancelRequested = true,
                                  ),
                            child: const Text('Cancel'),
                          ),
                        ],
                      ],
                    ),
                    if (_uploadProgress != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: LinearProgressIndicator(value: _uploadProgress),
                      )
                    else if (_uploading)
                      const Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: LinearProgressIndicator(),
                      ),
                    if (_uploadError != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          _uploadError!,
                          style: const TextStyle(
                            color: Colors.redAccent,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    const SizedBox(height: 12),
                    const Text('Attach a remote image by URL'),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            key: const Key('msd-remote-url'),
                            controller: _remoteUrl,
                            decoration: const InputDecoration(
                              isDense: true,
                              border: OutlineInputBorder(),
                              hintText: 'https://example.org/debian.iso',
                            ),
                            onSubmitted: (_) => _mountUrl(),
                          ),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton.icon(
                          key: const Key('msd-remote-button'),
                          onPressed: _mountUrl,
                          icon: const Icon(Icons.link),
                          label: const Text('Attach'),
                        ),
                      ],
                    ),
                    if (_remoteError != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          _remoteError!,
                          style: const TextStyle(
                            color: Colors.redAccent,
                            fontSize: 12,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
      ),
      actions: [
        TextButton(
          key: const Key('msd-close'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

/// Minimal local file browser for picking an image to upload.
class _PathPickerDialog extends StatefulWidget {
  const _PathPickerDialog({required this.start});

  final String start;

  @override
  State<_PathPickerDialog> createState() => _PathPickerDialogState();
}

class _PathPickerDialogState extends State<_PathPickerDialog> {
  late Directory _dir;
  String? _error;

  @override
  void initState() {
    super.initState();
    final home = Platform.environment['HOME'] ?? '.';
    var start = widget.start;
    if (start.isEmpty) start = home;
    if (start.endsWith('/')) start = start.substring(0, start.length - 1);
    final dir = Directory(start);
    _dir = dir.existsSync() ? dir : Directory(home);
  }

  void _go(Directory dir) {
    setState(() {
      _dir = dir;
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    List<FileSystemEntity> entries;
    try {
      entries = _dir.listSync()..sort((a, b) => a.path.compareTo(b.path));
    } catch (error) {
      entries = const [];
      _error = '$error';
    }
    return AlertDialog(
      title: Text(_dir.path),
      content: SizedBox(
        width: 560,
        height: 380,
        child: Column(
          children: [
            if (_error != null)
              Text(
                _error!,
                style: const TextStyle(color: Colors.redAccent, fontSize: 12),
              ),
            Expanded(
              child: ListView(
                children: [
                  ListTile(
                    key: const Key('picker-up'),
                    dense: true,
                    leading: const Icon(Icons.arrow_upward),
                    title: const Text('..'),
                    onTap: () => _go(_dir.parent),
                  ),
                  for (final entry in entries)
                    if (entry is Directory)
                      ListTile(
                        dense: true,
                        leading: const Icon(Icons.folder),
                        title: Text(entry.path.split('/').last),
                        onTap: () => _go(entry),
                      ),
                  for (final entry in entries)
                    if (entry is File)
                      ListTile(
                        key: Key('picker-file-${entry.path}'),
                        dense: true,
                        leading: const Icon(Icons.insert_drive_file),
                        title: Text(entry.path.split('/').last),
                        subtitle: Text('${entry.lengthSync()} bytes'),
                        onTap: () => Navigator.of(context).pop(entry.path),
                      ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}
