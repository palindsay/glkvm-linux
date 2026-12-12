// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kvm_core/kvm_core.dart';

import 'session_page.dart';

/// GL account flow: log in, list bound devices, resolve the relay URL, then
/// open a session against the device's own credentials.
class CloudPage extends StatefulWidget {
  const CloudPage({super.key, this.client, this.initialEmail, this.onOpen});

  /// Injectable for tests.
  final GlCloudClient? client;
  final String? initialEmail;

  /// Overrides navigation so tests can observe the chosen target.
  final void Function(
    BuildContext context,
    Uri baseUri,
    String user,
    String password,
  )?
  onOpen;

  @override
  State<CloudPage> createState() => _CloudPageState();
}

class _CloudPageState extends State<CloudPage> {
  late final GlCloudClient _client;
  late final TextEditingController _email;
  final _password = TextEditingController();
  final _devicePassword = TextEditingController(text: '');

  List<CloudDevice> _devices = const [];
  bool _busy = false;
  String? _error;
  bool _loggedIn = false;

  @override
  void initState() {
    super.initState();
    _client = widget.client ?? GlCloudClient();
    _email = TextEditingController(text: widget.initialEmail ?? '');
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _devicePassword.dispose();
    _client.close();
    super.dispose();
  }

  Future<void> _login() async {
    if (_email.text.trim().isEmpty || _password.text.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _client.login(_email.text.trim(), _password.text);
      await _loadDevices();
    } on CloudTwoFactorRequired catch (challenge) {
      await _completeTwoFactor(challenge);
    } on GlCloudException catch (error) {
      setState(() => _error = error.message);
    } catch (error) {
      setState(() => _error = 'Cloud request failed: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _loadDevices() async {
    final devices = await _client.devices();
    if (!mounted) return;
    setState(() {
      _devices = devices;
      _loggedIn = true;
    });
  }

  /// Prompts for the six-digit code and finishes the login.
  ///
  /// The cloud returns `-2010` with a pending token and `{username,email}` for
  /// two-factor accounts; the vendor client then posts the code to
  /// `/user/check` (docs/CLOUD_API.md §3.3).
  Future<void> _completeTwoFactor(CloudTwoFactorRequired challenge) async {
    final code = await showDialog<String>(
      context: context,
      builder: (context) =>
          _TwoFactorDialog(email: challenge.email ?? _email.text.trim()),
    );
    if (code == null) {
      if (!mounted) return;
      setState(() => _error = 'Two-factor sign-in cancelled');
      return;
    }
    await _client.verifyTwoFactor(
      pendingToken: challenge.pendingToken,
      code: code,
      email: challenge.email ?? _email.text.trim(),
      username: challenge.username,
    );
    await _loadDevices();
  }

  Future<void> _connect(CloudDevice device) async {
    if (device.mac == null || device.ddns == null) {
      setState(() => _error = 'Device record is missing mac/ddns');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final baseUri = await _client.remoteUrl(
        mac: device.mac!,
        ddns: device.ddns!,
      );
      if (!mounted) return;
      setState(() => _busy = false);
      await _askDevicePassword(baseUri);
    } on GlCloudException catch (error) {
      setState(() {
        _error = error.message;
        _busy = false;
      });
    } catch (error) {
      setState(() {
        _error = 'Relay lookup failed: $error';
        _busy = false;
      });
    }
  }

  Future<void> _askDevicePassword(Uri baseUri) async {
    final password = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Device credentials'),
        content: TextField(
          key: const Key('device-password-field'),
          controller: _devicePassword,
          obscureText: true,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Device password',
            border: OutlineInputBorder(),
          ),
          onSubmitted: (value) => Navigator.of(context).pop(value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(_devicePassword.text),
            child: const Text('Connect'),
          ),
        ],
      ),
    );
    if (password == null || !mounted) return;
    final open = widget.onOpen;
    if (open != null) {
      open(context, baseUri, 'admin', password);
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            SessionPage(baseUri: baseUri, user: 'admin', password: password),
      ),
    );
  }

  Widget _loginForm() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('GL account', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(
          'Sign in to list your bound devices and reach them through the relay.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 20),
        TextField(
          key: const Key('cloud-email-field'),
          controller: _email,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Email',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          key: const Key('cloud-password-field'),
          controller: _password,
          obscureText: true,
          decoration: const InputDecoration(
            labelText: 'Password',
            border: OutlineInputBorder(),
          ),
          onSubmitted: (_) => _login(),
        ),
        const SizedBox(height: 20),
        FilledButton.icon(
          key: const Key('cloud-login-button'),
          onPressed: _busy ? null : _login,
          icon: _busy
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.cloud_outlined),
          label: const Text('Sign in'),
        ),
      ],
    );
  }

  Widget _deviceList() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Devices',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            TextButton(
              key: const Key('cloud-refresh-button'),
              onPressed: _busy
                  ? null
                  : () async {
                      setState(() => _busy = true);
                      try {
                        final devices = await _client.devices();
                        setState(() => _devices = devices);
                      } on GlCloudException catch (error) {
                        setState(() => _error = error.message);
                      } catch (error) {
                        setState(() => _error = 'Refresh failed: $error');
                      } finally {
                        setState(() => _busy = false);
                      }
                    },
              child: const Text('Refresh'),
            ),
          ],
        ),
        if (_devices.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Text('No devices bound to this account.'),
          )
        else
          for (final device in _devices)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                device.online == true
                    ? Icons.desktop_windows
                    : Icons.desktop_windows_outlined,
                color: device.online == true
                    ? Colors.greenAccent
                    : Colors.white38,
              ),
              title: Text(device.name ?? device.mac ?? 'Device'),
              subtitle: Text(
                [
                  if (device.model != null) device.model,
                  if (device.version != null) 'fw ${device.version}',
                  if (device.mac != null) device.mac,
                  device.online == true ? 'online' : 'offline',
                ].join(' · '),
              ),
              trailing: const Icon(Icons.chevron_right),
              enabled: device.online == true,
              onTap: () => _connect(device),
            ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('GLKVM — GL account')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Card(
            margin: const EdgeInsets.all(24),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _loggedIn ? _deviceList() : _loginForm(),
                  if (_error != null) ...[
                    const SizedBox(height: 16),
                    Text(
                      _error!,
                      key: const Key('cloud-error'),
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Six-digit code entry for two-factor accounts.
class _TwoFactorDialog extends StatefulWidget {
  const _TwoFactorDialog({required this.email});

  final String email;

  @override
  State<_TwoFactorDialog> createState() => _TwoFactorDialogState();
}

class _TwoFactorDialogState extends State<_TwoFactorDialog> {
  final _code = TextEditingController();

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  void _submit() {
    final value = _code.text.trim();
    if (value.length != 6) return;
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Two-factor code'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Enter the six-digit code sent to ${widget.email}.',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('cloud-2fa-field'),
            controller: _code,
            autofocus: true,
            keyboardType: TextInputType.number,
            maxLength: 6,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(6),
            ],
            decoration: const InputDecoration(
              labelText: 'Code',
              counterText: '',
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('cloud-2fa-submit'),
          onPressed: _code.text.trim().length == 6 ? _submit : null,
          child: const Text('Verify'),
        ),
      ],
    );
  }
}
