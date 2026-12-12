// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'package:flutter/services.dart';
import 'package:kvm_core/kvm_core.dart';
import 'package:material_ui/material_ui.dart';

import 'cloud_page.dart';
import 'discovery_page.dart';
import 'session/session_controller.dart';
import 'session_page.dart';
import 'settings.dart';

/// Entry screen: pick a device host and credentials.
class ConnectPage extends StatefulWidget {
  const ConnectPage({
    super.key,
    this.initialHost,
    this.initialUser,
    this.discoveryRunner,
  });

  /// Overrides the persisted settings; used by tests so a developer's saved
  /// host cannot leak into the run.
  final String? initialHost;
  final String? initialUser;

  /// Overrides local discovery; tests must not touch the network.
  final DiscoveryRunner? discoveryRunner;

  @override
  State<ConnectPage> createState() => _ConnectPageState();
}

class _ConnectPageState extends State<ConnectPage> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _host;
  late final TextEditingController _user;
  final _password = TextEditingController();
  final _twoFactor = TextEditingController();
  bool _obscure = true;

  @override
  void initState() {
    super.initState();
    final settings = (widget.initialHost == null && widget.initialUser == null)
        ? ConnectionSettings.load()
        : ConnectionSettings(
            host: widget.initialHost ?? '',
            user: widget.initialUser ?? 'admin',
          );
    _host = TextEditingController(text: settings.host);
    _user = TextEditingController(text: settings.user);
  }

  @override
  void dispose() {
    _host.dispose();
    _user.dispose();
    _password.dispose();
    _twoFactor.dispose();
    super.dispose();
  }

  /// The device expects the TOTP code appended to the password when 2FA is
  /// enabled (kvmd `glweb.js` concatenates it before POSTing to
  /// `/api/auth/login`).
  String get _effectivePassword =>
      combinePassword(_password.text, _twoFactor.text);

  String? _validateHost(String? value) {
    final raw = value?.trim() ?? '';
    if (raw.isEmpty) return 'Enter the device IP or hostname';
    if (raw.contains(' ')) return 'Host cannot contain spaces';
    return null;
  }

  Uri _normalizeHost(String raw) {
    final trimmed = raw.trim();
    final withScheme = trimmed.startsWith('http')
        ? trimmed
        : 'https://$trimmed';
    final uri = Uri.parse(withScheme);
    if (uri.host.isEmpty) throw const FormatException('Invalid host');
    return Uri.parse(
      '${uri.scheme}://${uri.host}'
      '${uri.hasPort ? ':${uri.port}' : ''}',
    );
  }

  void _connect() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final settings = ConnectionSettings(
      host: _host.text.trim(),
      user: _user.text.trim(),
    );
    settings.save();
    Uri base;
    try {
      base = _normalizeHost(_host.text);
    } on FormatException {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Invalid host')));
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SessionPage(
          baseUri: base,
          user: _user.text.trim(),
          password: _effectivePassword,
        ),
      ),
    );
  }

  Future<void> _discover() async {
    final device = await Navigator.of(context).push<DiscoveredDevice>(
      MaterialPageRoute(
        builder: (_) => DiscoveryPage(runner: widget.discoveryRunner),
      ),
    );
    if (device == null) return;
    setState(() => _host.text = device.baseUri.toString());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Card(
            margin: const EdgeInsets.all(24),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Form(
                key: _formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.desktop_windows_outlined,
                          size: 28,
                          color: theme.colorScheme.primary,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            'GLKVM for Linux',
                            style: theme.textTheme.titleLarge,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Connect directly to a GL.iNet KVM device on your network.',
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 24),
                    TextFormField(
                      key: const Key('host-field'),
                      controller: _host,
                      decoration: const InputDecoration(
                        labelText: 'Device address',
                        hintText: '192.168.1.50',
                        border: OutlineInputBorder(),
                      ),
                      validator: _validateHost,
                      onFieldSubmitted: (_) => _connect(),
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      key: const Key('user-field'),
                      controller: _user,
                      decoration: const InputDecoration(
                        labelText: 'User',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      key: const Key('password-field'),
                      controller: _password,
                      obscureText: _obscure,
                      decoration: InputDecoration(
                        labelText: 'Password',
                        border: const OutlineInputBorder(),
                        suffixIcon: IconButton(
                          icon: Icon(
                            _obscure ? Icons.visibility_off : Icons.visibility,
                          ),
                          onPressed: () => setState(() => _obscure = !_obscure),
                        ),
                      ),
                      onFieldSubmitted: (_) => _connect(),
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      key: const Key('twofa-field'),
                      controller: _twoFactor,
                      keyboardType: TextInputType.number,
                      maxLength: 6,
                      decoration: const InputDecoration(
                        labelText: '2FA code (optional)',
                        hintText: '123456',
                        border: OutlineInputBorder(),
                        counterText: '',
                      ),
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      onFieldSubmitted: (_) => _connect(),
                    ),
                    const SizedBox(height: 24),
                    FilledButton.icon(
                      key: const Key('connect-button'),
                      onPressed: _connect,
                      icon: const Icon(Icons.link),
                      label: const Text('Connect'),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            key: const Key('scan-button'),
                            onPressed: _discover,
                            icon: const Icon(Icons.radar),
                            label: const Text('Scan network'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    TextButton.icon(
                      key: const Key('cloud-button'),
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const CloudPage(),
                        ),
                      ),
                      icon: const Icon(Icons.cloud_outlined),
                      label: const Text('Sign in with GL account'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// kvmd expects `<password><totp>` when 2FA is enabled. An empty code leaves the
/// password untouched.
String combinePassword(String password, String code) => password + code.trim();

/// Builds the controller for a session; overridable for tests.
SessionController buildSessionController({
  required Uri baseUri,
  required String user,
  required String password,
  required void Function(String) onLog,
}) => createLiveSession(baseUri: baseUri, onLog: onLog);
