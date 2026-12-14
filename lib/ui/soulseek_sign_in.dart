// Soulseek sign-in and account creation, used on the Soulseek tab, in
// Settings and in the walkthrough.
//
// Soulseek has no sign-up page: the first sign-in with a username nobody
// has claims it, with that password. There's no password reset either, so
// "Create account" asks for the password twice and Lemon remembers it.

import 'package:flutter/material.dart';

import '../library.dart';
import '../soulseek/client.dart';
import 'widgets.dart';

class SoulseekSignIn extends StatefulWidget {
  const SoulseekSignIn({super.key, required this.client, required this.library, this.compact = false});
  final SoulseekClient client;
  final LibraryStore library;

  /// Leaves out the explanation (for the walkthrough, which has its own).
  final bool compact;

  @override
  State<SoulseekSignIn> createState() => _SoulseekSignInState();
}

class _SoulseekSignInState extends State<SoulseekSignIn> {
  late final _user = TextEditingController(text: widget.library.getSetting('slsk_user') ?? '');
  late final _pass = TextEditingController(text: widget.library.getSetting('slsk_pass') ?? '');
  final _confirm = TextEditingController();
  // People with nothing saved are most likely new to Soulseek.
  late bool _creating = (widget.library.getSetting('slsk_user') ?? '').isEmpty;
  bool _showPass = false;
  String? _problem;

  @override
  void dispose() {
    _user.dispose();
    _pass.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    final user = _user.text.trim();
    final pass = _pass.text;
    final problem = SoulseekClient.usernameProblem(user) ??
        (pass.isEmpty
            ? 'Enter a password.'
            : _creating && pass != _confirm.text
                ? "The two passwords don't match."
                : null);
    setState(() => _problem = problem);
    if (problem != null) return;
    await widget.client.connect(user, pass, creating: _creating);
    if (!mounted) return;
    // Remember the details unless the server refused them, so a typo can't
    // stick, but a network hiccup doesn't lose a new account's password.
    if (widget.client.lastRejection == null) {
      widget.library.setSetting('slsk_user', user);
      widget.library.setSetting('slsk_pass', pass);
    }
    if (widget.client.isConnected) {
      _confirm.clear();
      setState(() => _creating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    const note = TextStyle(fontSize: 12, color: Colors.white54, height: 1.4);
    final client = widget.client;
    return ListenableBuilder(
      listenable: client,
      builder: (context, _) {
        final busy = client.state == SlskState.connecting;
        final connected = client.isConnected;
        final message = _problem ?? (client.state == SlskState.disconnected ? null : client.status);
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('I have an account'), icon: Icon(Icons.login, size: 16)),
              ButtonSegment(value: true, label: Text('Create an account'), icon: Icon(Icons.person_add, size: 16)),
            ],
            selected: {_creating},
            showSelectedIcon: false,
            onSelectionChanged: busy
                ? null
                : (v) => setState(() {
                      _creating = v.first;
                      _problem = null;
                    }),
          ),
          const SizedBox(height: 10),
          if (!widget.compact)
            Text(
              _creating
                  ? 'Pick a username nobody else has and a password. Soulseek creates the account the first time you sign in, '
                      'so there is no email or sign-up form. There is no way to reset a forgotten password; Lemon remembers it for you.'
                  : 'Your Soulseek username and password, the same as in SoulseekQt or Nicotine+. '
                      'Only one app can be signed in at a time, so quit those while Lemon is connected.',
              style: note,
            ),
          const SizedBox(height: 6),
          TextField(
            controller: _user,
            enabled: !busy,
            autocorrect: false,
            maxLength: 30,
            decoration: InputDecoration(
              labelText: _creating ? 'Choose a username' : 'Username',
              isDense: true,
              counterText: '',
            ),
            onSubmitted: (_) => _go(),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _pass,
            enabled: !busy,
            obscureText: !_showPass,
            decoration: InputDecoration(
              labelText: _creating ? 'Choose a password' : 'Password',
              isDense: true,
              suffixIcon: IconButton(
                icon: Icon(_showPass ? Icons.visibility_off : Icons.visibility, size: 18),
                tooltip: _showPass ? 'Hide password' : 'Show password',
                onPressed: () => setState(() => _showPass = !_showPass),
              ),
            ),
            onSubmitted: (_) => _go(),
          ),
          if (_creating) ...[
            const SizedBox(height: 8),
            TextField(
              controller: _confirm,
              enabled: !busy,
              obscureText: !_showPass,
              decoration: const InputDecoration(labelText: 'Type the password again', isDense: true),
              onSubmitted: (_) => _go(),
            ),
          ],
          const SizedBox(height: 12),
          Row(children: [
            if (message != null) ...[
              Icon(Icons.circle,
                  size: 9,
                  color: _problem != null
                      ? Colors.redAccent
                      : switch (client.state) {
                          SlskState.connected => Colors.greenAccent,
                          SlskState.connecting => Colors.amber,
                          SlskState.failed => Colors.redAccent,
                          SlskState.disconnected => Colors.white24,
                        }),
              const SizedBox(width: 6),
              Expanded(child: Text(message, style: note)),
            ] else
              const Spacer(),
            const SizedBox(width: 8),
            if (connected) TextButton(onPressed: () => client.disconnect(), child: const Text('Sign out')),
            const SizedBox(width: 4),
            FilledButton(
              onPressed: busy ? null : _go,
              style: FilledButton.styleFrom(backgroundColor: kLemonColor, foregroundColor: Colors.black),
              child: busy
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(_creating ? 'Create account' : (connected ? 'Sign in again' : 'Sign in')),
            ),
          ]),
        ]);
      },
    );
  }
}
