// Lemon Party: sign in, add friends, send and receive files.

import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../party/party.dart';
import '../party/party_api.dart';
import 'widgets.dart' show kLemonColor;

String formatBytes(int n) {
  if (n < 1024) return '$n B';
  if (n < 1024 * 1024) return '${(n / 1024).round()} KB';
  return '${(n / (1024 * 1024)).toStringAsFixed(1)} MB';
}

String _when(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'just now';
  if (d.inHours < 1) return '${d.inMinutes} min ago';
  if (d.inDays < 1) return '${d.inHours} h ago';
  if (d.inDays < 7) return '${d.inDays} d ago';
  return '${t.day}/${t.month}/${t.year}';
}

class PartyView extends StatelessWidget {
  const PartyView({super.key, required this.party, this.onReveal});
  final LemonParty party;

  /// Shows a saved song in the library.
  final void Function(String path)? onReveal;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: party,
      builder: (context, _) {
        if (!party.available) {
          return const _Message(
              icon: Icons.celebration,
              title: 'Lemon Party is coming',
              text: "Sharing with friends isn't switched on in this build yet.");
        }
        if (!party.signedIn) return Center(child: SingleChildScrollView(child: AccountForm(party: party)));
        if (party.needsUsername) return Center(child: SingleChildScrollView(child: _UsernameForm(party: party)));
        return _PartyHome(party: party, onReveal: onReveal);
      },
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.title, required this.text});
  final IconData icon;
  final String title, text;
  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 48, color: Colors.white24),
            const SizedBox(height: 10),
            Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Text(text, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white54)),
          ]),
        ),
      );
}

// ---------------------------------------------------------------- signing in

class AccountForm extends StatefulWidget {
  const AccountForm({super.key, required this.party});
  final LemonParty party;
  @override
  State<AccountForm> createState() => _AccountFormState();
}

class _AccountFormState extends State<AccountForm> {
  bool _create = false;
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _username = TextEditingController();
  String? _note;

  LemonParty get party => widget.party;

  Future<void> _submit() async {
    setState(() => _note = null);
    if (_email.text.trim().isEmpty || _password.text.isEmpty) {
      setState(() => _note = 'Fill in your email and password.');
      return;
    }
    if (_create) {
      final msg = await party.signUp(_email.text, _password.text, _username.text.trim());
      if (msg != null && mounted) {
        setState(() {
          _note = msg;
          _create = false;
        });
      }
    } else {
      await party.signIn(_email.text, _password.text);
    }
  }

  Future<void> _forgot() async {
    if (_email.text.trim().isEmpty) {
      setState(() => _note = 'Type your email above first.');
      return;
    }
    await party.resetPassword(_email.text);
    if (mounted && party.error == null) {
      setState(() => _note = 'Sent a link to ${_email.text.trim()} to pick a new password.');
    }
  }

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 380),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: AutofillGroup(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            const Text('🍋', textAlign: TextAlign.center, style: TextStyle(fontSize: 44)),
            const SizedBox(height: 6),
            const Text('Lemon Party',
                textAlign: TextAlign.center, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            const Text('Send songs and files straight to your friends.',
                textAlign: TextAlign.center, style: TextStyle(color: Colors.white54)),
            const SizedBox(height: 20),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('Sign In')),
                ButtonSegment(value: true, label: Text('Create Account')),
              ],
              selected: {_create},
              onSelectionChanged: (s) => setState(() {
                _create = s.first;
                _note = null;
                party.error = null;
              }),
            ),
            const SizedBox(height: 16),
            if (_create) ...[
              TextField(
                controller: _username,
                decoration: const InputDecoration(labelText: 'Username', helperText: 'What friends type to find you'),
                autofillHints: const [AutofillHints.newUsername],
              ),
              const SizedBox(height: 10),
            ],
            TextField(
              controller: _email,
              decoration: const InputDecoration(labelText: 'Email'),
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _password,
              decoration: InputDecoration(labelText: 'Password', helperText: _create ? 'At least 6 characters' : null),
              obscureText: true,
              autofillHints: [_create ? AutofillHints.newPassword : AutofillHints.password],
              onSubmitted: (_) => _submit(),
            ),
            const SizedBox(height: 16),
            if (party.error != null || _note != null) ...[
              Text(party.error ?? _note!,
                  style: TextStyle(color: party.error != null ? Colors.redAccent : Colors.white70)),
              const SizedBox(height: 10),
            ],
            FilledButton(
              onPressed: party.loading ? null : _submit,
              child: party.loading
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(_create ? 'Create Account' : 'Sign In'),
            ),
            if (!_create)
              TextButton(onPressed: party.loading ? null : _forgot, child: const Text('Forgot password?')),
          ]),
        ),
      ),
    );
  }
}

class _UsernameForm extends StatefulWidget {
  const _UsernameForm({required this.party});
  final LemonParty party;
  @override
  State<_UsernameForm> createState() => _UsernameFormState();
}

class _UsernameFormState extends State<_UsernameForm> {
  final _name = TextEditingController();
  @override
  Widget build(BuildContext context) {
    final party = widget.party;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 380),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          const Text('Pick a username', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          const Text('Friends type it to find you.', style: TextStyle(color: Colors.white54)),
          const SizedBox(height: 16),
          TextField(
            controller: _name,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Username'),
            onSubmitted: (v) => party.chooseUsername(v.trim()),
          ),
          const SizedBox(height: 12),
          if (party.error != null) ...[
            Text(party.error!, style: const TextStyle(color: Colors.redAccent)),
            const SizedBox(height: 10),
          ],
          FilledButton(onPressed: party.loading ? null : () => party.chooseUsername(_name.text.trim()), child: const Text('Continue')),
          TextButton(onPressed: party.signOut, child: const Text('Sign Out')),
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------- signed in

class _PartyHome extends StatefulWidget {
  const _PartyHome({required this.party, this.onReveal});
  final LemonParty party;
  final void Function(String path)? onReveal;
  @override
  State<_PartyHome> createState() => _PartyHomeState();
}

class _PartyHomeState extends State<_PartyHome> {
  bool _showSent = false;
  LemonParty get party => widget.party;

  void _say(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _pickAndSend() async {
    final r = await FilePicker.platform.pickFiles(allowMultiple: true, dialogTitle: 'Choose files to send');
    final files = [for (final f in r?.files ?? const <PlatformFile>[]) if (f.path != null) File(f.path!)];
    if (files.isEmpty || !mounted) return;
    await showSendDialog(context, party, files);
  }

  Future<void> _save(PartyFile f) async {
    final where = await party.save(f);
    if (where == null) {
      if (party.error != null) _say(party.error!);
      return;
    }
    if (!mounted) return;
    final inLibrary = party.isMusic(f) && party.library.musicFolder != null;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(inLibrary ? 'Added ${f.name} to your library' : 'Saved ${f.name} to Downloads › Lemon Party'),
      action: inLibrary && widget.onReveal != null
          ? SnackBarAction(label: 'Show', onPressed: () => widget.onReveal!(where))
          : (!inLibrary && (Platform.isMacOS || Platform.isWindows))
              ? SnackBarAction(
                  label: Platform.isMacOS ? 'Show in Finder' : 'Show',
                  onPressed: () => Platform.isMacOS
                      ? Process.run('open', ['-R', where])
                      : Process.run('explorer.exe', ['/select,$where']))
              : null,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 700;
    final header = Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
      child: Row(children: [
        if (wide) ...[
          const Text('Lemon Party', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(width: 10),
        ],
        Flexible(
          child: Text('@${party.username}',
              overflow: TextOverflow.ellipsis, style: const TextStyle(color: kLemonColor, fontWeight: FontWeight.w600)),
        ),
        const Spacer(),
        FilledButton.icon(
          onPressed: party.realFriends.isEmpty ? null : _pickAndSend,
          icon: const Icon(Icons.upload_file, size: 18),
          label: const Text('Send Files'),
        ),
        IconButton(
          tooltip: 'Refresh',
          onPressed: party.loading ? null : party.refresh,
          icon: const Icon(Icons.refresh, size: 20),
        ),
        PopupMenuButton<String>(
          tooltip: 'Account',
          icon: const Icon(Icons.account_circle, size: 22),
          itemBuilder: (_) => [
            PopupMenuItem(enabled: false, child: Text(party.email ?? '', style: const TextStyle(fontSize: 12))),
            const PopupMenuItem(value: 'out', child: Text('Sign Out')),
          ],
          onSelected: (v) {
            if (v == 'out') party.signOut();
          },
        ),
      ]),
    );
    final files = Column(children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(children: [
          SegmentedButton<bool>(
            segments: [
              ButtonSegment(value: false, label: Text(party.newCount > 0 ? 'Received (${party.newCount} new)' : 'Received')),
              const ButtonSegment(value: true, label: Text('Sent')),
            ],
            selected: {_showSent},
            onSelectionChanged: (s) => setState(() => _showSent = s.first),
          ),
        ]),
      ),
      if (party.sending.isNotEmpty) _sendingList(),
      Expanded(child: _showSent ? _sentList() : _inboxList()),
    ]);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      header,
      if (party.loading) const LinearProgressIndicator(minHeight: 2) else const SizedBox(height: 2),
      if (party.error != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
          child: Text(party.error!, style: const TextStyle(color: Colors.redAccent)),
        ),
      const SizedBox(height: 6),
      Expanded(
        child: wide
            ? Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Expanded(child: files),
                const VerticalDivider(width: 1),
                SizedBox(width: 280, child: FriendsPanel(party: party)),
              ])
            : DefaultTabController(
                length: 2,
                child: Column(children: [
                  TabBar(tabs: [
                    const Tab(text: 'Files'),
                    Tab(text: party.requestCount > 0 ? 'Friends (${party.requestCount})' : 'Friends'),
                  ]),
                  Expanded(child: TabBarView(children: [Padding(padding: const EdgeInsets.only(top: 8), child: files), FriendsPanel(party: party)])),
                ]),
              ),
      ),
    ]);
  }

  Widget _sendingList() => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: Column(children: [
          for (final s in party.sending)
            ListTile(
              dense: true,
              leading: Icon(s.error != null ? Icons.error_outline : Icons.upload, color: s.error != null ? Colors.redAccent : null),
              title: Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: s.error != null
                  ? Text(s.error!, style: const TextStyle(color: Colors.redAccent))
                  : LinearProgressIndicator(value: s.progress, minHeight: 3),
              trailing: s.error != null
                  ? IconButton(icon: const Icon(Icons.close, size: 18), onPressed: party.clearFailedSends)
                  : null,
            ),
        ]),
      );

  Widget _inboxList() {
    if (party.inbox.isEmpty) {
      return _Message(
        icon: Icons.inbox,
        title: 'Nothing here yet',
        text: party.realFriends.isEmpty
            ? 'Add a friend by their username, and what they send you shows up here.'
            : 'Files your friends send you show up here.',
      );
    }
    return ListView(padding: const EdgeInsets.symmetric(vertical: 8), children: [
      for (final f in party.inbox)
        ListTile(
          leading: Icon(party.isMusic(f) ? Icons.music_note : Icons.insert_drive_file,
              color: f.saved ? Colors.white38 : kLemonColor),
          title: Text(f.name, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: f.saved ? FontWeight.normal : FontWeight.w600)),
          subtitle: Text([
            'From @${f.senderName}',
            formatBytes(f.size),
            _when(f.sentAt),
            if (f.message.isNotEmpty) '“${f.message}”',
          ].join(' · '), maxLines: 2, overflow: TextOverflow.ellipsis),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            if (party.saving.containsKey(f.id))
              SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, value: party.saving[f.id]))
            else
              TextButton(
                onPressed: () => _save(f),
                child: Text(f.saved
                    ? 'Save Again'
                    : party.isMusic(f) && party.library.musicFolder != null
                        ? 'Add to Library'
                        : 'Save'),
              ),
            IconButton(
              tooltip: 'Remove from list',
              icon: const Icon(Icons.close, size: 18),
              onPressed: () => party.remove(f),
            ),
          ]),
        ),
    ]);
  }

  Widget _sentList() {
    if (party.sent.isEmpty) {
      return const _Message(icon: Icons.outbox, title: 'Nothing sent yet', text: 'Click Send Files, or right-click songs and choose Send to a Friend.');
    }
    return ListView(padding: const EdgeInsets.symmetric(vertical: 8), children: [
      for (final f in party.sent)
        ListTile(
          leading: Icon(party.isMusic(f) ? Icons.music_note : Icons.insert_drive_file, color: Colors.white54),
          title: Text(f.name, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(['To @${f.recipientName}', formatBytes(f.size), _when(f.sentAt), f.saved ? 'Saved' : 'Not saved yet'].join(' · ')),
          trailing: IconButton(
            tooltip: 'Take back',
            icon: const Icon(Icons.undo, size: 18),
            onPressed: () => party.remove(f),
          ),
        ),
    ]);
  }
}

class FriendsPanel extends StatefulWidget {
  const FriendsPanel({super.key, required this.party});
  final LemonParty party;
  @override
  State<FriendsPanel> createState() => _FriendsPanelState();
}

class _FriendsPanelState extends State<FriendsPanel> {
  final _add = TextEditingController();
  String? _note;
  LemonParty get party => widget.party;

  Future<void> _addFriend() async {
    final r = await party.addFriend(_add.text);
    if (!mounted) return;
    setState(() => _note = r);
    if (r != null) _add.clear();
  }

  @override
  Widget build(BuildContext context) {
    const header = TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.white38, letterSpacing: 1);
    final incoming = party.friends.where((f) => f.status == FriendStatus.incoming).toList();
    final outgoing = party.friends.where((f) => f.status == FriendStatus.outgoing).toList();
    final friends = party.realFriends;
    return ListView(padding: const EdgeInsets.all(12), children: [
      const Text('ADD A FRIEND', style: header),
      const SizedBox(height: 6),
      Row(children: [
        Expanded(
          child: TextField(
            controller: _add,
            decoration: const InputDecoration(hintText: 'Their username', isDense: true, prefixText: '@'),
            onSubmitted: (_) => _addFriend(),
          ),
        ),
        IconButton(icon: const Icon(Icons.person_add), tooltip: 'Add', onPressed: party.loading ? null : _addFriend),
      ]),
      if (_note != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(_note!, style: const TextStyle(fontSize: 12, color: Colors.white70))),
      if (incoming.isNotEmpty) ...[
        const SizedBox(height: 16),
        const Text('WANT TO BE FRIENDS', style: header),
        for (final f in incoming)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text('@${f.username}'),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(tooltip: 'Yes', icon: const Icon(Icons.check, color: Colors.greenAccent), onPressed: () => party.acceptFriend(f)),
              IconButton(tooltip: 'No', icon: const Icon(Icons.close), onPressed: () => party.removeFriend(f)),
            ]),
          ),
      ],
      const SizedBox(height: 16),
      Text('FRIENDS (${friends.length})', style: header),
      if (friends.isEmpty)
        const Padding(
          padding: EdgeInsets.only(top: 6),
          child: Text('No friends yet. Ask yours for their Lemon username.', style: TextStyle(fontSize: 12, color: Colors.white54)),
        ),
      for (final f in friends)
        ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: CircleAvatar(
            radius: 14,
            backgroundColor: kLemonColor.withValues(alpha: 0.25),
            child: Text(f.username.characters.first.toUpperCase(), style: const TextStyle(fontSize: 12)),
          ),
          title: Text('@${f.username}'),
          trailing: PopupMenuButton<String>(
            icon: const Icon(Icons.more_horiz, size: 18),
            itemBuilder: (_) => [const PopupMenuItem(value: 'remove', child: Text('Remove Friend'))],
            onSelected: (_) => party.removeFriend(f),
          ),
        ),
      if (outgoing.isNotEmpty) ...[
        const SizedBox(height: 16),
        const Text('WAITING FOR AN ANSWER', style: header),
        for (final f in outgoing)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text('@${f.username}', style: const TextStyle(color: Colors.white54)),
            trailing: TextButton(onPressed: () => party.removeFriend(f), child: const Text('Cancel')),
          ),
      ],
    ]);
  }
}

// ---------------------------------------------------------------- sending

/// Asks which friends get [files], then sends them.
Future<void> showSendDialog(BuildContext context, LemonParty party, List<File> files) async {
  final messenger = ScaffoldMessenger.of(context);
  if (!party.available || !party.signedIn || party.username == null) {
    messenger.showSnackBar(const SnackBar(content: Text('Sign in to Lemon Party first (in the sidebar).')));
    return;
  }
  if (party.realFriends.isEmpty) {
    messenger.showSnackBar(const SnackBar(content: Text('Add a friend in Lemon Party first.')));
    return;
  }
  final tooBig = files.where((f) => f.existsSync() && f.lengthSync() > kPartyMaxBytes).toList();
  final picked = <String>{};
  final message = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: Text(files.length == 1 ? 'Send ${p.basename(files.first.path)}' : 'Send ${files.length} files'),
        content: SizedBox(
          width: 360,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (tooBig.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  '${tooBig.length == 1 ? '1 file is' : '${tooBig.length} files are'} over ${kPartyMaxBytes ~/ (1024 * 1024)} MB and will be left out.',
                  style: const TextStyle(color: Colors.orangeAccent, fontSize: 12),
                ),
              ),
            const Text('To', style: TextStyle(color: Colors.white54)),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 260),
              child: ListView(shrinkWrap: true, children: [
                for (final f in party.realFriends)
                  CheckboxListTile(
                    dense: true,
                    value: picked.contains(f.id),
                    title: Text('@${f.username}'),
                    onChanged: (v) => setState(() => v == true ? picked.add(f.id) : picked.remove(f.id)),
                  ),
              ]),
            ),
            const SizedBox(height: 8),
            TextField(controller: message, maxLength: 500, decoration: const InputDecoration(labelText: 'Message (optional)')),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: picked.isEmpty ? null : () => Navigator.pop(context, true), child: const Text('Send')),
        ],
      ),
    ),
  );
  if (ok != true) return;
  final sendable = files.where((f) => !tooBig.contains(f)).toList();
  if (sendable.isEmpty) return;
  messenger.showSnackBar(SnackBar(content: Text('Sending ${sendable.length == 1 ? p.basename(sendable.first.path) : '${sendable.length} files'}…')));
  final problems = await party.send(sendable, picked.toList(), message: message.text.trim());
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(SnackBar(
      content: Text(problems.isEmpty
          ? 'Sent!'
          : problems.length == 1
              ? problems.first
              : "${problems.length} files couldn't be sent. See Lemon Party for why.")));
}
