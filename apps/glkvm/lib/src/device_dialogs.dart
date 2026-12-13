// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'session/session_controller.dart';

/// Runs OCR on the current frame and shows the text with a copy action.
///
/// This is the read direction of clipboard sync: text rendered on the target
/// can be lifted out without retyping it, and the language and crop let a
/// frozen BIOS or installer screen be read precisely.
class OcrDialog extends StatefulWidget {
  const OcrDialog({super.key, required this.controller, this.clipboardWriter});

  final SessionController controller;

  /// Writes to the system clipboard; injectable for tests.
  final Future<void> Function(String text)? clipboardWriter;

  @override
  State<OcrDialog> createState() => _OcrDialogState();
}

class _OcrDialogState extends State<OcrDialog> {
  static const _languages = ['eng', 'deu', 'fra', 'spa', 'ita', 'rus'];

  final _left = TextEditingController();
  final _top = TextEditingController();
  final _right = TextEditingController();
  final _bottom = TextEditingController();
  String _lang = 'eng';
  String? _text;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_left, _top, _right, _bottom]) {
      c.dispose();
    }
    super.dispose();
  }

  int? _int(TextEditingController c) => int.tryParse(c.text.trim());

  Future<void> _recognize() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final text = await widget.controller.ocrText(
        langs: _lang,
        left: _int(_left),
        top: _int(_top),
        right: _int(_right),
        bottom: _int(_bottom),
      );
      if (mounted) setState(() => _text = text.trim());
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copy() async {
    final text = _text;
    if (text == null || text.isEmpty) return;
    final writer = widget.clipboardWriter ?? _writeClipboard;
    await writer(text);
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Recognized text copied')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Recognize text (OCR)'),
      content: SizedBox(
        width: 520,
        height: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    key: const Key('ocr-language'),
                    initialValue: _lang,
                    decoration: const InputDecoration(
                      isDense: true,
                      labelText: 'Language',
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      for (final lang in _languages)
                        DropdownMenuItem(value: lang, child: Text(lang)),
                    ],
                    onChanged: (value) {
                      if (value != null) setState(() => _lang = value);
                    },
                  ),
                ),
                const SizedBox(width: 12),
                FilledButton.icon(
                  key: const Key('ocr-run-button'),
                  onPressed: _busy ? null : _recognize,
                  icon: _busy
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.document_scanner),
                  label: const Text('Recognize'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                for (final entry in {
                  'left': _left,
                  'top': _top,
                  'right': _right,
                  'bottom': _bottom,
                }.entries) ...[
                  Expanded(
                    child: TextField(
                      key: Key('ocr-${entry.key}'),
                      controller: entry.value,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        isDense: true,
                        labelText: entry.key,
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ),
                  if (entry.key != 'bottom') const SizedBox(width: 8),
                ],
              ],
            ),
            const SizedBox(height: 4),
            const Text(
              'Crop bounds in source pixels are optional; leave them empty to '
              'recognize the whole frame.',
              style: TextStyle(fontSize: 11),
            ),
            const SizedBox(height: 8),
            if (_error != null)
              Text(
                _error!,
                style: const TextStyle(color: Colors.redAccent, fontSize: 12),
              ),
            const Divider(),
            Expanded(
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: SingleChildScrollView(
                  child: SelectableText(
                    _text ?? 'No text recognized yet',
                    key: const Key('ocr-text'),
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton.icon(
          key: const Key('ocr-copy-button'),
          onPressed: _text == null || _text!.isEmpty ? null : _copy,
          icon: const Icon(Icons.copy, size: 18),
          label: const Text('Copy'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

Future<void> _writeClipboard(String text) async {
  await Clipboard.setData(ClipboardData(text: text));
}

/// Device settings exposed by kvmd: firmware and model, streamer parameters
/// (resolution, fps, quality) and the HID mouse mode.
///
/// Network, users and firmware updates live in the firmware's own web UI; kvmd
/// only exposes what affects the stream and the input gadget.
class DeviceSettingsDialog extends StatefulWidget {
  const DeviceSettingsDialog({super.key, required this.controller});

  final SessionController controller;

  @override
  State<DeviceSettingsDialog> createState() => _DeviceSettingsDialogState();
}

class _DeviceSettingsDialogState extends State<DeviceSettingsDialog> {
  late final TextEditingController _resolution;
  late final TextEditingController _fps;
  late final TextEditingController _quality;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final streamer = widget.controller.info?.streamer ?? const {};
    final state = widget.controller.streamerState;
    var width = state?.width;
    var height = state?.height;
    if (width == null || height == null) {
      final source = streamer['source'];
      if (source is Map) {
        final res = source['resolution'];
        if (res is Map) {
          width = (res['width'] as num?)?.toInt();
          height = (res['height'] as num?)?.toInt();
        }
      }
    }
    _resolution = TextEditingController(
      text: width != null && height != null ? '${width}x$height' : '',
    );
    final fps = streamer['desired_fps'];
    _fps = TextEditingController(text: fps == null ? '' : '$fps');
    final quality = streamer['quality'];
    _quality = TextEditingController(text: quality == null ? '' : '$quality');
  }

  @override
  void dispose() {
    _resolution.dispose();
    _fps.dispose();
    _quality.dispose();
    super.dispose();
  }

  Future<void> _apply() async {
    final params = <String, Object?>{};
    final resolution = _resolution.text.trim();
    if (RegExp(r'^\d+x\d+$').hasMatch(resolution)) {
      params['resolution'] = resolution;
    } else if (resolution.isNotEmpty) {
      setState(() => _error = 'Resolution must look like 1920x1080');
      return;
    }
    final fps = int.tryParse(_fps.text.trim());
    if (fps != null && fps > 0) params['desired_fps'] = fps;
    final quality = int.tryParse(_quality.text.trim());
    if (quality != null && quality >= 0 && quality <= 100) {
      params['quality'] = quality;
    }
    if (params.isEmpty) {
      setState(() => _error = 'Nothing to change');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.controller.setStreamerParams(params);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Streamer parameters applied')),
        );
      }
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final info = widget.controller.info;
    final hw = info?.hw ?? const {};
    final atx = widget.controller.atxState;
    return AlertDialog(
      title: const Text('Device settings'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _row('Model', info?.model ?? 'unknown'),
              _row('Firmware', info?.serverVersion ?? 'unknown'),
              _row(
                'Target power',
                atx?.power == null ? 'unknown' : (atx!.power! ? 'on' : 'off'),
              ),
              if (hw.isNotEmpty)
                _row(
                  'Hardware',
                  hw.entries.map((e) => '${e.key}=${e.value}').join(', '),
                ),
              const Divider(),
              const Text('Streamer'),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('device-resolution'),
                      controller: _resolution,
                      decoration: const InputDecoration(
                        isDense: true,
                        labelText: 'Resolution',
                        hintText: '1920x1080',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      key: const Key('device-fps'),
                      controller: _fps,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        isDense: true,
                        labelText: 'FPS',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      key: const Key('device-quality'),
                      controller: _quality,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        isDense: true,
                        labelText: 'Quality 0-100',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.icon(
                  key: const Key('device-apply-button'),
                  onPressed: _busy ? null : _apply,
                  icon: const Icon(Icons.check),
                  label: const Text('Apply streamer settings'),
                ),
              ),
              const SizedBox(height: 12),
              const Text('Mouse'),
              const SizedBox(height: 4),
              SwitchListTile(
                key: const Key('device-relative-mouse'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Relative mouse (games)'),
                value: widget.controller.relativeMouse,
                onChanged: (value) => widget.controller.setRelativeMouse(value),
              ),
              if (_error != null)
                Text(
                  _error!,
                  style: const TextStyle(color: Colors.redAccent, fontSize: 12),
                ),
              const Text(
                'Network, users and firmware updates are configured in the '
                'device web UI; kvmd exposes the stream and input parameters '
                'shown here.',
                style: TextStyle(fontSize: 11),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }

  Widget _row(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 110,
            child: Text(label, style: const TextStyle(fontSize: 12)),
          ),
          Expanded(child: Text(value, style: const TextStyle(fontSize: 12))),
        ],
      ),
    );
  }
}
