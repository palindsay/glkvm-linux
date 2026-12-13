// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

/// Browses the frame recordings written by the session page and plays them
/// back locally. Recordings are directories of numbered JPEG frames, so
/// playback is a simple timed slideshow with a scrub slider.
class RecordingPlaybackDialog extends StatefulWidget {
  const RecordingPlaybackDialog({super.key, this.root});

  /// Directory holding recording subdirectories. Defaults to
  /// `$HOME/glkvm-recordings`; tests pass a temporary directory.
  final Directory? root;

  @override
  State<RecordingPlaybackDialog> createState() =>
      _RecordingPlaybackDialogState();
}

class _RecordingPlaybackDialogState extends State<RecordingPlaybackDialog> {
  late final Directory _root = widget.root ?? _defaultRoot();
  List<Directory> _recordings = const [];
  Directory? _selected;
  List<File> _frames = const [];
  int _index = 0;
  bool _playing = false;
  Timer? _timer;
  String? _error;

  static Directory _defaultRoot() =>
      Directory('${Platform.environment['HOME'] ?? '.'}/glkvm-recordings');

  @override
  void initState() {
    super.initState();
    _scan();
  }

  void _scan() {
    final recordings = <Directory>[];
    if (_root.existsSync()) {
      for (final entity in _root.listSync()) {
        if (entity is Directory) recordings.add(entity);
      }
    }
    recordings.sort((a, b) => b.path.compareTo(a.path));
    _recordings = recordings;
    if (_recordings.isEmpty) {
      _selected = null;
      _frames = const [];
      _error = 'No recordings yet. Use "Record frames" first.';
    } else {
      _select(_recordings.first);
    }
  }

  void _select(Directory dir) {
    final frames = <File>[];
    for (final entity in dir.listSync()) {
      if (entity is File && entity.path.toLowerCase().endsWith('.jpg')) {
        frames.add(entity);
      }
    }
    frames.sort((a, b) => a.path.compareTo(b.path));
    _timer?.cancel();
    setState(() {
      _selected = dir;
      _frames = frames;
      _index = 0;
      _playing = false;
      _error = frames.isEmpty ? 'Recording has no frames.' : null;
    });
  }

  void _togglePlay() {
    if (_frames.isEmpty) return;
    if (_playing) {
      _timer?.cancel();
      setState(() => _playing = false);
      return;
    }
    setState(() => _playing = true);
    _timer = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (!mounted) return;
      if (_index + 1 >= _frames.length) {
        _timer?.cancel();
        setState(() => _playing = false);
        return;
      }
      setState(() => _index++);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final frame = _frames.isEmpty ? null : _frames[_index];
    return AlertDialog(
      key: const Key('recording-playback-dialog'),
      title: const Text('Recording playback'),
      content: SizedBox(
        width: 640,
        height: 440,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    key: const Key('recording-select'),
                    initialValue: _selected?.path,
                    decoration: const InputDecoration(
                      labelText: 'Recording',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: [
                      for (final dir in _recordings)
                        DropdownMenuItem(
                          value: dir.path,
                          child: Text(dir.path.split('/').last),
                        ),
                    ],
                    onChanged: (path) {
                      for (final dir in _recordings) {
                        if (dir.path == path) {
                          _select(dir);
                          break;
                        }
                      }
                    },
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  key: const Key('recording-play'),
                  tooltip: _playing ? 'Pause' : 'Play',
                  onPressed: _frames.isEmpty ? null : _togglePlay,
                  icon: Icon(_playing ? Icons.pause : Icons.play_arrow),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Expanded(
              child: Container(
                color: const Color(0xFF000000),
                child: frame == null
                    ? Center(
                        child: Text(
                          _error ?? 'No frames',
                          style: theme.textTheme.bodyMedium,
                        ),
                      )
                    : Image.file(
                        frame,
                        fit: BoxFit.contain,
                        errorBuilder: (_, _, _) => Center(
                          child: Text(
                            'Cannot decode ${frame.path.split('/').last}',
                            style: theme.textTheme.bodyMedium,
                          ),
                        ),
                      ),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Slider(
                    key: const Key('recording-slider'),
                    value: _frames.isEmpty ? 0 : _index.toDouble(),
                    min: 0,
                    max: _frames.isEmpty ? 1 : (_frames.length - 1).toDouble(),
                    divisions: _frames.length > 1 ? _frames.length - 1 : null,
                    onChanged: _frames.isEmpty
                        ? null
                        : (value) => setState(() => _index = value.round()),
                  ),
                ),
                Text(
                  _frames.isEmpty
                      ? '0 / 0'
                      : '${_index + 1} / ${_frames.length}',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('recording-close'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
