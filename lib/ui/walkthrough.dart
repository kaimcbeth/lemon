import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../library.dart';
import '../soulseek/client.dart';
import 'widgets.dart';

/// First-launch setup, one step at a time. Can be replayed from Settings.
Future<void> showWalkthrough(BuildContext context, LibraryStore library, SoulseekClient client,
    {required Future<void> Function() onSharesChanged, int initialStep = 0}) {
  return showDialog(
    context: context,
    barrierDismissible: false,
    builder: (_) =>
        _Walkthrough(library: library, client: client, onSharesChanged: onSharesChanged, initialStep: initialStep),
  ).whenComplete(() => library.setSetting('onboarded', '1'));
}

class _Walkthrough extends StatefulWidget {
  const _Walkthrough(
      {required this.library, required this.client, required this.onSharesChanged, this.initialStep = 0});
  final int initialStep;
  final LibraryStore library;
  final SoulseekClient client;
  final Future<void> Function() onSharesChanged;

  @override
  State<_Walkthrough> createState() => _WalkthroughState();
}

class _WalkthroughState extends State<_Walkthrough> {
  late int _step = widget.initialStep;
  double? _tryRating = 7.5;
  late final _user = TextEditingController(text: widget.library.getSetting('slsk_user') ?? '');
  late final _pass = TextEditingController(text: widget.library.getSetting('slsk_pass') ?? '');
  late List<String> _shared = widget.library.sharedFolders;

  static const _count = 6;

  @override
  void dispose() {
    _user.dispose();
    _pass.dispose();
    super.dispose();
  }

  Future<void> _chooseMusic() async {
    final path = await FilePicker.platform.getDirectoryPath(dialogTitle: 'Choose your music folder');
    if (path == null) return;
    widget.library.setMusicFolder(path); // scans in the background
    setState(() {});
  }

  Future<void> _addShare() async {
    final path = await FilePicker.platform.getDirectoryPath(dialogTitle: 'Choose a folder to share');
    if (path == null || _shared.contains(path)) return;
    setState(() => _shared = [..._shared, path]);
    widget.library.sharedFolders = _shared;
    await widget.onSharesChanged();
  }

  void _connect() {
    if (_user.text.trim().isEmpty || _pass.text.isEmpty) return;
    widget.library.setSetting('slsk_user', _user.text.trim());
    widget.library.setSetting('slsk_pass', _pass.text);
    widget.client.connect(_user.text.trim(), _pass.text);
  }

  Widget _page() {
    const body = TextStyle(fontSize: 14, color: Colors.white70, height: 1.4);
    const small = TextStyle(fontSize: 12, color: Colors.white38, height: 1.4);
    switch (_step) {
      case 0:
        return Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('🍋', style: TextStyle(fontSize: 72)),
          const SizedBox(height: 8),
          const Text('Welcome to Lemon', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700)),
          const SizedBox(height: 10),
          const Text(
            'A music player that finds music on Soulseek, keeps it as tidy 128 kbps MP3s, '
            'and lets you rate every song out of 10.\n\nThis takes about a minute.',
            textAlign: TextAlign.center,
            style: body,
          ),
        ]);
      case 1:
        return _Step(
          icon: Icons.folder_open,
          title: 'Where does your music live?',
          text: 'Pick the folder with your MP3s. Lemon reads everything inside it, including sub-folders. '
              'New songs from Soulseek go into a "Soulseek" folder in there too.',
          child: Column(children: [
            FilledButton.icon(onPressed: _chooseMusic, icon: const Icon(Icons.folder), label: const Text('Choose Music Folder…')),
            const SizedBox(height: 8),
            Text(widget.library.musicFolder ?? 'Nothing chosen yet', style: small, textAlign: TextAlign.center),
          ]),
        );
      case 2:
        return _Step(
          icon: Icons.star_rounded,
          title: 'Rating songs',
          text: 'Every song gets a score out of 10, in half points. Press on the number and drag up or down, '
              'then let go. Try it here:',
          child: Column(children: [
            SizedBox(
              width: 110,
              height: 64,
              child: DragRating(
                rating: _tryRating,
                fontSize: 44,
                align: Alignment.center,
                onCommit: (v) => setState(() => _tryRating = v),
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Keyboard: select a song and press 1–9 (0 = 10), then . for a half point.\n'
              'Ratings are saved inside the MP3 file itself, so they go wherever the file goes.',
              textAlign: TextAlign.center,
              style: small,
            ),
          ]),
        );
      case 3:
        return _Step(
          icon: Icons.travel_explore,
          title: 'Sign in to Soulseek',
          text: 'Use your existing Soulseek username and password (the one from SoulseekQt). '
              'Only one app can be signed in at a time, so quit SoulseekQt while using Lemon. You can skip this and do it later in Settings.',
          child: ListenableBuilder(
            listenable: widget.client,
            builder: (context, _) => Column(children: [
              TextField(controller: _user, decoration: const InputDecoration(labelText: 'Username', isDense: true)),
              const SizedBox(height: 8),
              TextField(
                  controller: _pass, obscureText: true, decoration: const InputDecoration(labelText: 'Password', isDense: true)),
              const SizedBox(height: 10),
              Row(children: [
                Icon(Icons.circle,
                    size: 9,
                    color: switch (widget.client.state) {
                      SlskState.connected => Colors.greenAccent,
                      SlskState.connecting => Colors.amber,
                      SlskState.failed => Colors.redAccent,
                      _ => Colors.white24,
                    }),
                const SizedBox(width: 6),
                Expanded(child: Text(widget.client.status, style: small)),
                FilledButton.tonal(
                  onPressed: widget.client.state == SlskState.connecting ? null : _connect,
                  child: const Text('Sign in'),
                ),
              ]),
            ]),
          ),
        );
      case 4:
        return _Step(
          icon: Icons.folder_shared,
          title: 'Share something back',
          text: 'Soulseek works because people share. Some people won\'t send files to users who share nothing. '
              'Pick folders to share; Lemon removes your ratings from every file it sends.',
          child: Column(children: [
            for (final s in _shared)
              Row(children: [
                const Icon(Icons.folder_shared, size: 16, color: Colors.white54),
                const SizedBox(width: 6),
                Expanded(child: Text(s, style: const TextStyle(fontSize: 12), overflow: TextOverflow.ellipsis)),
              ]),
            const SizedBox(height: 6),
            OutlinedButton.icon(onPressed: _addShare, icon: const Icon(Icons.add), label: const Text('Share a folder…')),
            const SizedBox(height: 6),
            const Text('Optional. You can change this any time in Settings.', style: small),
          ]),
        );
      default:
        return _Step(
          icon: Icons.celebration,
          title: 'You\'re all set',
          text: 'A few things to try:',
          child: const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _Tip(Icons.travel_explore, 'Soulseek → Search, then “Add to Library” on an album.'),
            _Tip(Icons.auto_awesome, 'Playlists → + → New Smart Playlist, e.g. everything rated 8 or more.'),
            _Tip(Icons.edit, 'Right-click songs → Edit Info to fix names and artwork.'),
            _Tip(Icons.blur_on, 'The visualiser button in the top bar, for maximum 2003.'),
            _Tip(Icons.content_copy, 'Duplicates finds songs you have more than once.'),
          ]),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final last = _step == _count - 1;
    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      child: SizedBox(
        width: 560,
        height: 520,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(28, 24, 28, 18),
          child: Column(children: [
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              for (var i = 0; i < _count; i++)
                AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  width: i == _step ? 22 : 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: i <= _step ? kLemonColor : Colors.white24,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
            ]),
            Expanded(child: Center(child: SingleChildScrollView(child: _page()))),
            Row(children: [
              if (!last)
                TextButton(onPressed: () => Navigator.pop(context), child: const Text('Skip setup')),
              const Spacer(),
              if (_step > 0) TextButton(onPressed: () => setState(() => _step--), child: const Text('Back')),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: () => last ? Navigator.pop(context) : setState(() => _step++),
                child: Text(last ? 'Start listening' : (_step == 0 ? 'Let\'s go' : 'Next')),
              ),
            ]),
          ]),
        ),
      ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({required this.icon, required this.title, required this.text, required this.child});
  final IconData icon;
  final String title, text;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(icon, size: 44, color: kLemonColor),
      const SizedBox(height: 10),
      Text(title, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700), textAlign: TextAlign.center),
      const SizedBox(height: 10),
      Text(text, textAlign: TextAlign.center, style: const TextStyle(fontSize: 14, color: Colors.white70, height: 1.4)),
      const SizedBox(height: 18),
      child,
    ]);
  }
}

class _Tip extends StatelessWidget {
  const _Tip(this.icon, this.text);
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(children: [
          Icon(icon, size: 18, color: kLemonColor),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 13))),
        ]),
      );
}
