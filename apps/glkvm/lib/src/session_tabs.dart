// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'session_page.dart';

/// One open session tab: credentials plus the page that renders it.
class SessionTab {
  const SessionTab({
    required this.id,
    required this.baseUri,
    required this.user,
    required this.password,
    required this.label,
  });

  final int id;
  final Uri baseUri;
  final String user;
  final String password;
  final String label;
}

/// Hosts several sessions at once with a tab strip, so a rack of machines can
/// be worked on from one window instead of switching through the connect page.
class SessionTabsPage extends StatefulWidget {
  const SessionTabsPage({
    super.key,
    required this.baseUri,
    required this.user,
    required this.password,
    this.settingsDir,
  });

  final Uri baseUri;
  final String user;
  final String password;
  final Directory? settingsDir;

  @override
  State<SessionTabsPage> createState() => _SessionTabsPageState();
}

class _SessionTabsPageState extends State<SessionTabsPage> {
  late List<SessionTab> _tabs;
  int _active = 0;
  int _nextId = 1;

  @override
  void initState() {
    super.initState();
    _tabs = [
      SessionTab(
        id: 0,
        baseUri: widget.baseUri,
        user: widget.user,
        password: widget.password,
        label: widget.baseUri.host,
      ),
    ];
  }

  Future<void> _addTab() async {
    final host = TextEditingController();
    final user = TextEditingController(text: widget.user);
    final password = TextEditingController();
    final added = await showDialog<SessionTab>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('New session'),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                key: const Key('tab-host'),
                controller: host,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Device address',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('tab-user'),
                controller: user,
                decoration: const InputDecoration(
                  labelText: 'User',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('tab-password'),
                controller: password,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Password',
                  border: OutlineInputBorder(),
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
            key: const Key('tab-open-button'),
            onPressed: () {
              final address = host.text.trim();
              if (address.isEmpty) return;
              final uri = Uri.parse(
                address.contains('://') ? address : 'https://$address',
              );
              Navigator.of(context).pop(
                SessionTab(
                  id: _nextId++,
                  baseUri: uri,
                  user: user.text.trim(),
                  password: password.text,
                  label: uri.host,
                ),
              );
            },
            child: const Text('Open'),
          ),
        ],
      ),
    );
    if (added != null && mounted) {
      setState(() {
        _tabs = [..._tabs, added];
        _active = _tabs.length - 1;
      });
    }
  }

  void _closeTab(int index) {
    setState(() {
      _tabs = [..._tabs]..removeAt(index);
      if (_active >= _tabs.length) _active = _tabs.length - 1;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF101215),
      body: Column(
        children: [
          Container(
            height: 40,
            color: const Color(0xFF171A1F),
            child: Row(
              children: [
                Expanded(
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      for (var i = 0; i < _tabs.length; i++)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          child: InkWell(
                            key: Key('session-tab-${_tabs[i].id}'),
                            onTap: () => setState(() => _active = i),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                              decoration: BoxDecoration(
                                color: i == _active
                                    ? const Color(0xFF2A3038)
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Row(
                                children: [
                                  Text(
                                    _tabs[i].label,
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                  const SizedBox(width: 6),
                                  InkWell(
                                    key: Key('close-tab-${_tabs[i].id}'),
                                    onTap: () => _closeTab(i),
                                    child: const Icon(Icons.close, size: 14),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                IconButton(
                  key: const Key('add-tab-button'),
                  tooltip: 'New session tab',
                  icon: const Icon(Icons.add, size: 18),
                  onPressed: _addTab,
                ),
              ],
            ),
          ),
          Expanded(
            child: IndexedStack(
              index: _active,
              children: [
                for (final tab in _tabs)
                  SessionPage(
                    key: ValueKey('session-${tab.id}'),
                    baseUri: tab.baseUri,
                    user: tab.user,
                    password: tab.password,
                    settingsDir: widget.settingsDir,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
