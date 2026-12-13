// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'dart:io';

import 'package:flutter/services.dart';

import 'package:kvm_core/kvm_core.dart';
import 'package:material_ui/material_ui.dart';

import 'settings.dart';

/// A shortcut offered in the "Send keys" panel. These are the chords a
/// technician reaches for when the target is wedged or in the BIOS; every other
/// KVM web UI (PiKVM, noVNC, GL.iNet) ships the same set.
class ShortcutSpec {
  const ShortcutSpec(this.label, this.combo);

  final String label;
  final String combo;

  List<String> get codes => parseCombo(combo);
}

const List<ShortcutSpec> commonShortcuts = [
  ShortcutSpec('Ctrl+Alt+Del', 'ctrl+alt+del'),
  ShortcutSpec('Ctrl+Alt+F1', 'ctrl+alt+f1'),
  ShortcutSpec('Ctrl+Alt+F2', 'ctrl+alt+f2'),
  ShortcutSpec('Ctrl+Shift+Esc', 'ctrl+shift+esc'),
  ShortcutSpec('Alt+Tab', 'alt+tab'),
  ShortcutSpec('Alt+F4', 'alt+f4'),
  ShortcutSpec('Super (Meta)', 'meta'),
  ShortcutSpec('Escape', 'esc'),
  ShortcutSpec('Ctrl+Alt+Backspace', 'ctrl+alt+backspace'),
];

/// "Send keys" panel: one click per chord, plus a free-form chord entry.
class ShortcutPanel extends StatefulWidget {
  const ShortcutPanel({
    super.key,
    required this.onSend,
    this.onSaved,
    this.settingsDir,
  });

  final void Function(List<String> codes) onSend;

  /// Called when the user saves the free-form chord as a macro.
  final void Function(SavedMacro macro)? onSaved;

  final Directory? settingsDir;

  @override
  State<ShortcutPanel> createState() => _ShortcutPanelState();
}

class _ShortcutPanelState extends State<ShortcutPanel> {
  final _controller = TextEditingController();
  final _nameController = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    _nameController.dispose();
    super.dispose();
  }

  void _sendCustom() {
    final combo = _controller.text.trim();
    try {
      widget.onSend(parseCombo(combo));
      setState(() => _error = null);
    } on FormatException catch (error) {
      setState(() => _error = error.message);
    }
  }

  void _saveMacro() {
    final combo = _controller.text.trim();
    final name = _nameController.text.trim();
    if (name.isEmpty || combo.isEmpty) {
      setState(() => _error = 'Name and shortcut are required');
      return;
    }
    try {
      parseCombo(combo);
    } on FormatException catch (error) {
      setState(() => _error = error.message);
      return;
    }
    widget.onSaved?.call(SavedMacro(name: name, combo: combo));
    setState(() {
      _error = null;
      _nameController.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Send keys'),
      content: SizedBox(
        width: 460,
        height: 460,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Common shortcuts',
                style: Theme.of(context).textTheme.labelLarge,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final shortcut in commonShortcuts)
                    OutlinedButton(
                      key: Key('shortcut-${shortcut.combo}'),
                      onPressed: () => widget.onSend(shortcut.codes),
                      child: Text(shortcut.label),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                'Custom chord',
                style: Theme.of(context).textTheme.labelLarge,
              ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('custom-combo-field'),
                controller: _controller,
                decoration: const InputDecoration(
                  isDense: true,
                  border: OutlineInputBorder(),
                  hintText: 'e.g. ctrl+alt+f5',
                ),
                onSubmitted: (_) => _sendCustom(),
              ),
              if (_error != null) ...[
                const SizedBox(height: 6),
                Text(
                  _error!,
                  style: const TextStyle(color: Colors.redAccent, fontSize: 12),
                ),
              ],
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilledButton(
                    key: const Key('send-custom-button'),
                    onPressed: _sendCustom,
                    child: const Text('Send'),
                  ),
                  if (widget.onSaved != null) ...[
                    SizedBox(
                      width: 140,
                      child: TextField(
                        key: const Key('macro-name-field'),
                        controller: _nameController,
                        decoration: const InputDecoration(
                          isDense: true,
                          border: OutlineInputBorder(),
                          hintText: 'Macro name',
                        ),
                      ),
                    ),
                    OutlinedButton(
                      key: const Key('save-macro-button'),
                      onPressed: _saveMacro,
                      child: const Text('Save as macro'),
                    ),
                  ],
                ],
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
}

/// Paste panel: sends a block of text to the target as keystrokes.
class PasteTextDialog extends StatefulWidget {
  const PasteTextDialog({
    super.key,
    required this.onSend,
    this.clipboardReader,
  });

  final void Function(String text) onSend;

  /// Reads the system clipboard; injectable for tests.
  final Future<String?> Function()? clipboardReader;

  @override
  State<PasteTextDialog> createState() => _PasteTextDialogState();
}

Future<String?> readSystemClipboard() async {
  final data = await Clipboard.getData(Clipboard.kTextPlain);
  return data?.text;
}

class _PasteTextDialogState extends State<PasteTextDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _send() {
    final text = _controller.text;
    if (text.isEmpty) return;
    widget.onSend(text);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Type text on target'),
      content: SizedBox(
        width: 460,
        height: 300,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Hardware KVM: the text is typed as keystrokes, not pasted from a '
              'shared clipboard. Non-ASCII characters are skipped.',
              style: TextStyle(fontSize: 12, color: Colors.white70),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                key: const Key('paste-from-clipboard'),
                onPressed: () async {
                  final text =
                      await (widget.clipboardReader ?? readSystemClipboard)();
                  if (text != null && text.isNotEmpty) {
                    _controller.text = text;
                  }
                },
                icon: const Icon(Icons.content_paste_search),
                label: const Text('Paste from clipboard'),
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: TextField(
                key: const Key('paste-text-field'),
                controller: _controller,
                expands: true,
                maxLines: null,
                textAlignVertical: TextAlignVertical.top,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  hintText: 'Text to type',
                ),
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
        FilledButton(
          key: const Key('paste-send-button'),
          onPressed: _send,
          child: const Text('Type'),
        ),
      ],
    );
  }
}

/// Macro manager: saved chords that can be sent or deleted.
class MacrosDialog extends StatefulWidget {
  const MacrosDialog({
    super.key,
    required this.macros,
    required this.onSend,
    required this.onDelete,
    required this.onAdd,
    required this.onEdit,
    required this.onImport,
    required this.onExport,
  });

  final List<SavedMacro> macros;
  final void Function(List<String> codes) onSend;
  final void Function(SavedMacro macro) onDelete;
  final void Function(SavedMacro macro) onAdd;
  final void Function(SavedMacro macro, SavedMacro updated) onEdit;

  /// Loads macros from the export file and merges them.
  final void Function() onImport;

  /// Writes the current macros to a file and reports the path.
  final void Function() onExport;

  @override
  State<MacrosDialog> createState() => _MacrosDialogState();
}

class _MacrosDialogState extends State<MacrosDialog> {
  final _name = TextEditingController();
  final _combo = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _combo.dispose();
    super.dispose();
  }

  Future<void> _edit(SavedMacro macro) async {
    final name = TextEditingController(text: macro.name);
    final combo = TextEditingController(text: macro.combo);
    String? error;
    final updated = await showDialog<SavedMacro>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text('Edit ${macro.name}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                key: const Key('edit-macro-name'),
                controller: name,
                decoration: const InputDecoration(
                  labelText: 'Name',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('edit-macro-combo'),
                controller: combo,
                decoration: const InputDecoration(
                  labelText: 'Shortcut',
                  border: OutlineInputBorder(),
                ),
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    error!,
                    style: const TextStyle(
                      color: Colors.redAccent,
                      fontSize: 12,
                    ),
                  ),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const Key('save-macro-edit'),
              onPressed: () {
                final newName = name.text.trim();
                final newCombo = combo.text.trim();
                if (newName.isEmpty || newCombo.isEmpty) {
                  setDialogState(
                    () => error = 'Name and shortcut are required',
                  );
                  return;
                }
                try {
                  parseCombo(newCombo);
                } on FormatException catch (e) {
                  setDialogState(() => error = e.message);
                  return;
                }
                Navigator.of(context)
                    .pop(SavedMacro(name: newName, combo: newCombo));
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    name.dispose();
    combo.dispose();
    if (updated != null) widget.onEdit(macro, updated);
  }

  void _add() {
    final name = _name.text.trim();
    final combo = _combo.text.trim();
    if (name.isEmpty || combo.isEmpty) {
      setState(() => _error = 'Name and shortcut are required');
      return;
    }
    try {
      parseCombo(combo);
    } on FormatException catch (error) {
      setState(() => _error = error.message);
      return;
    }
    final macro = SavedMacro(name: name, combo: combo);
    widget.onAdd(macro);
    setState(() {
      _error = null;
      _name.clear();
      _combo.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Macros'),
      content: SizedBox(
        width: 460,
        height: 340,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: widget.macros.isEmpty
                  ? const Center(child: Text('No macros saved yet'))
                  : ListView.builder(
                      itemCount: widget.macros.length,
                      itemBuilder: (context, index) {
                        final macro = widget.macros[index];
                        return ListTile(
                          key: Key('macro-${macro.name}'),
                          dense: true,
                          leading: const Icon(Icons.bolt),
                          title: Text(macro.name),
                          subtitle: Text(macro.combo),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                key: Key('macro-send-${macro.name}'),
                                tooltip: 'Send ${macro.name}',
                                icon: const Icon(Icons.send, size: 18),
                                onPressed: () =>
                                    widget.onSend(parseCombo(macro.combo)),
                              ),
                              IconButton(
                                key: Key('macro-edit-${macro.name}'),
                                tooltip: 'Edit ${macro.name}',
                                icon: const Icon(Icons.edit, size: 18),
                                onPressed: () => _edit(macro),
                              ),
                              IconButton(
                                key: Key('macro-delete-${macro.name}'),
                                tooltip: 'Delete ${macro.name}',
                                icon: const Icon(
                                  Icons.delete_outline,
                                  size: 18,
                                ),
                                onPressed: () => widget.onDelete(macro),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
            const Divider(),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('new-macro-name'),
                    controller: _name,
                    decoration: const InputDecoration(
                      isDense: true,
                      border: OutlineInputBorder(),
                      hintText: 'Name',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    key: const Key('new-macro-combo'),
                    controller: _combo,
                    decoration: const InputDecoration(
                      isDense: true,
                      border: OutlineInputBorder(),
                      hintText: 'ctrl+alt+del',
                    ),
                    onSubmitted: (_) => _add(),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  key: const Key('add-macro-button'),
                  onPressed: _add,
                  child: const Text('Add'),
                ),
              ],
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  _error!,
                  style: const TextStyle(color: Colors.redAccent, fontSize: 12),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton.icon(
          key: const Key('import-macros-button'),
          onPressed: widget.onImport,
          icon: const Icon(Icons.file_open, size: 18),
          label: const Text('Import'),
        ),
        TextButton.icon(
          key: const Key('export-macros-button'),
          onPressed: widget.onExport,
          icon: const Icon(Icons.save_alt, size: 18),
          label: const Text('Export'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

/// Read-only session summary: device, transport and live stream health.
class SessionInfoDialog extends StatelessWidget {
  const SessionInfoDialog({
    super.key,
    required this.host,
    this.model,
    this.firmware,
    this.resolution,
    this.codec,
    this.hidTransport,
    this.fps,
    this.bitrateKbps,
    this.roundTripMillis,
    this.decodeMillis,
  });

  final String host;
  final String? model;
  final String? firmware;
  final String? resolution;
  final String? codec;
  final String? hidTransport;
  final double? fps;
  final double? bitrateKbps;
  final double? roundTripMillis;
  final double? decodeMillis;

  Widget _row(String label, String? value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 150,
            child: Text(label, style: const TextStyle(color: Colors.white70)),
          ),
          Expanded(child: Text(value ?? 'unknown')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Session info'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _row('Device', model == null ? host : '$model ($host)'),
            _row('Firmware', firmware),
            _row('Resolution', resolution),
            _row('Video', codec),
            _row('Input transport', hidTransport),
            _row(
              'Frames',
              fps == null ? null : '${fps!.toStringAsFixed(0)} fps',
            ),
            _row(
              'Bitrate',
              bitrateKbps == null
                  ? null
                  : '${(bitrateKbps! / 1000).toStringAsFixed(1)} Mbps',
            ),
            _row(
              'Round trip',
              roundTripMillis == null
                  ? null
                  : '${roundTripMillis!.toStringAsFixed(0)} ms',
            ),
            _row(
              'Decode',
              decodeMillis == null
                  ? null
                  : '${decodeMillis!.toStringAsFixed(1)} ms/frame',
            ),
          ],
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
}

/// Keyboard behaviour options for the target, mirroring the GL.iNet console:
/// bad-link mode and Ctrl/Cmd swapping.
class KeyboardOptionsDialog extends StatefulWidget {
  const KeyboardOptionsDialog({
    super.key,
    required this.releaseKeysImmediately,
    required this.swapCtrlCmd,
    required this.layoutId,
    required this.onChanged,
  });

  final bool releaseKeysImmediately;
  final bool swapCtrlCmd;
  final String layoutId;
  final void Function({
    required bool releaseKeysImmediately,
    required bool swapCtrlCmd,
    required String layoutId,
  })
  onChanged;

  @override
  State<KeyboardOptionsDialog> createState() => _KeyboardOptionsDialogState();
}

class _KeyboardOptionsDialogState extends State<KeyboardOptionsDialog> {
  late bool _release = widget.releaseKeysImmediately;
  late bool _swap = widget.swapCtrlCmd;
  late String _layout = widget.layoutId;

  void _apply() => widget.onChanged(
    releaseKeysImmediately: _release,
    swapCtrlCmd: _swap,
    layoutId: _layout,
  );

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Keyboard options'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DropdownButtonFormField<String>(
              key: const Key('layout-dropdown'),
              initialValue: keyboardLayouts.containsKey(_layout)
                  ? _layout
                  : 'us',
              decoration: const InputDecoration(
                labelText: 'Target keyboard layout',
                helperText:
                    'Used when typing text; shortcuts send physical keys.',
                border: OutlineInputBorder(),
              ),
              items: [
                for (final layout in keyboardLayouts.values)
                  DropdownMenuItem(value: layout.id, child: Text(layout.label)),
              ],
              onChanged: (value) {
                if (value == null) return;
                setState(() => _layout = value);
                _apply();
              },
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              key: const Key('bad-link-switch'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Bad-link mode'),
              subtitle: const Text(
                'Send each key as an immediate press-release so a lossy link '
                'cannot leave keys stuck down.',
              ),
              value: _release,
              onChanged: (value) {
                setState(() => _release = value);
                _apply();
              },
            ),
            SwitchListTile(
              key: const Key('swap-ctrl-cmd-switch'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Swap Ctrl and Command'),
              subtitle: const Text(
                'For macOS targets driven from a PC keyboard.',
              ),
              value: _swap,
              onChanged: (value) {
                setState(() => _swap = value);
                _apply();
              },
            ),
          ],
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
}
