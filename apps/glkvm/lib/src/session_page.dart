// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'dart:async';
import 'dart:io';

import 'package:flutter/scheduler.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:kvm_core/kvm_core.dart';
import 'package:material_ui/material_ui.dart';

import 'connect_page.dart';
import 'input_surface.dart';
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
  });

  final Uri baseUri;
  final String user;
  final String password;

  /// Optional pre-built controller, used by tests.
  final SessionController? controller;

  /// Builds a fresh controller when the user retries after a failure. Defaults
  /// to a live controller against [baseUri].
  final SessionController Function()? rebuild;

  @override
  State<SessionPage> createState() => _SessionPageState();
}

class _SessionPageState extends State<SessionPage> {
  late SessionController _controller;
  final List<String> _log = [];
  final List<double> _frameTimes = [];
  bool _immersive = false;
  bool _showLog = false;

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

  void _onControllerChanged() {
    if (mounted) setState(() {});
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
    _controller.removeListener(_onControllerChanged);
    _controller.dispose();
    super.dispose();
  }

  Widget _videoArea() {
    final renderer = _controller.peer.videoRenderer;
    final Widget content = renderer is RTCVideoRenderer
        ? RTCVideoView(
            renderer,
            objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
            mirror: false,
          )
        : const Center(child: CircularProgressIndicator());
    final streamer = _controller.streamerState;
    final aspect =
        streamer?.width != null &&
            streamer?.height != null &&
            streamer!.height! > 0
        ? streamer.width! / streamer.height!
        : 16 / 9;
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
    return Container(
      height: 48,
      color: const Color(0xFF1B1D21),
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            IconButton(
              tooltip: 'Disconnect',
              icon: const Icon(Icons.arrow_back),
              onPressed: () => Navigator.of(context).maybePop(),
            ),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 260),
              child: Text(
                info?.model == null
                    ? widget.baseUri.host
                    : '${info!.model} · ${widget.baseUri.host}',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            const SizedBox(width: 16),
            _toolbarButton(
              'Power on',
              Icons.power_settings_new,
              () => _controller.atxPower('on'),
            ),
            _toolbarButton(
              'Power off',
              Icons.power_off,
              () => _controller.atxPower('off'),
            ),
            _toolbarButton(
              'Reset',
              Icons.restart_alt,
              () => _controller.atxClick('reset'),
            ),
            const SizedBox(width: 8),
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
          if (!_immersive) _toolbar(),
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(child: _videoArea()),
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

  @override
  Widget build(BuildContext context) {
    final state = _state;
    return AlertDialog(
      title: const Text('Virtual media'),
      content: SizedBox(
        width: 420,
        height: 320,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
            ? Center(child: Text(_error!))
            : state == null
            ? const Center(child: Text('No state'))
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    state.connected == true
                        ? 'Attached: ${state.image ?? 'none'}'
                        : 'Not attached',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 8),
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
                  Expanded(
                    child: state.images.isEmpty
                        ? const Center(child: Text('No images on the device'))
                        : ListView.builder(
                            itemCount: state.images.length,
                            itemBuilder: (context, index) {
                              final image = state.images[index];
                              return ListTile(
                                key: Key('msd-image-$image'),
                                dense: true,
                                leading: const Icon(Icons.insert_drive_file),
                                title: Text(image),
                                trailing: image == state.image
                                    ? const Icon(Icons.check)
                                    : TextButton(
                                        onPressed: () => _mount(image),
                                        child: const Text('Mount'),
                                      ),
                              );
                            },
                          ),
                  ),
                ],
              ),
      ),
      actions: [
        TextButton(
          key: const Key('msd-close'),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
